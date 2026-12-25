import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit.pwr_mgt
import XCTest
@testable import CayhbCore
@testable import CayhbMac

/// These use the real screen, keyboard and pointer of the Mac they run on. So they run only where
/// CAYHB_LIVE is set, which is on GitHub's Macs, never on one that somebody works with.
final class LiveTests: XCTestCase {
    private static let enabled = ProcessInfo.processInfo.environment["CAYHB_LIVE"] == "1"
    private static var window: NSWindow!
    private static let pad = Pad()
    private static let text = NSTextView()
    private static let combo = NSComboBox()
    private static let password = NSSecureTextField()

    private var pad: Pad { Self.pad }
    private var text: NSTextView { Self.text }
    private var mac: ThisMac!
    private var hands: Hands!
    private var struck: NSEvent? // the last key that arrived

    override class func setUp() {
        guard enabled else { return }
        NSApplication.shared.setActivationPolicy(.regular)
        NSApp.mainMenu = editMenu()
        NSApp.finishLaunching()
        window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 800, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = window.contentView!
        text.frame = NSRect(x: 0, y: 250, width: 800, height: 250)
        combo.frame = NSRect(x: 10, y: 210, width: 380, height: 26)
        password.frame = NSRect(x: 410, y: 210, width: 380, height: 26)
        pad.frame = NSRect(x: 0, y: 0, width: 800, height: 200)
        text.isRichText = false
        combo.completes = true
        combo.addItem(withObjectValue: "thời tiết hôm nay")
        for view in [text, combo, password, pad] { content.addSubview(view) }
        window.makeKeyAndOrderFront(nil)
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(Self.enabled, "would take over the keyboard and the pointer")
        for permission in Permission.allCases { XCTAssertTrue(permission.granted, "\(permission) is not allowed here") }
        mac = ThisMac { _ in }
        let lock = Lock()
        XCTAssertTrue(lock.session(round: lock.turnOn(), on: true))
        hands = Hands(machine: mac, lock: lock, now: { ProcessInfo.processInfo.systemUptime }, rest: { [unowned self] in pump($0) })
        // A click brings the window to the front, as it does for a person.
        pump(5) { Self.window.occlusionState.contains(.visible) }
        pad.notes = []
        click(in: pad)
        pump(3) { pad.notes.count == 2 && NSApp.isActive && Self.window.isKeyWindow }
        XCTAssertTrue(NSApp.isActive && Self.window.isKeyWindow, "keystrokes would go somewhere else")
        Self.window.makeFirstResponder(text)
        text.string = ""
        pad.notes = []
    }

    // Typing

    func testTypesVietnamese() throws {
        types(try sentences().joined(separator: " ") + " 👨‍👩‍👧‍👦🇻🇳 1️⃣")
    }

    /// Word by word as a person types, and in long pieces as the page sends a paste.
    private func types(_ all: String) {
        for parts in [words(all), pieces(all)] {
            text.string = ""
            let start = Date()
            for part in parts { hands.act(Input(t: "text", s: part)) }
            pump(10) { text.string == all }
            print("\(all.count) characters in \(parts.count) parts took \(Int(Date().timeIntervalSince(start) * 1000)) ms")
            XCTAssertEqual(text.string, all)
        }
    }

    func testErasesWhole() {
        hands.act(Input(t: "text", s: "Việt 👨‍👩‍👧‍👦🇻🇳"))
        hands.act(Input(t: "erase", n: 3))
        pump(2) { text.string == "Việ" + "t" }
        XCTAssertEqual(text.string, "Việt")
        hands.act(Input(t: "erase", n: 2))
        hands.act(Input(t: "text", s: "ên"))
        pump(2) { text.string == "Viên" }
        XCTAssertEqual(text.string, "Viên")
    }

    func testCorrects() throws {
        try corrects()
    }

    private func corrects() throws {
        text.string = ""
        let all = try sentences().suffix(10).joined(separator: " ")
        correct(all)
        pump(10) { text.string == all }
        XCTAssertEqual(text.string, all)
    }

    /// Each word first without its marks and then right, as the keyboard of a phone may do it.
    private func correct(_ all: String) {
        for word in words(all) {
            let plain = String(word.map { ["đ": "d", "Đ": "D"][$0] ?? Character(String($0).folding(options: .diacriticInsensitive, locale: nil)) })
            hands.act(Input(t: "text", s: plain))
            let same = zip(plain, word).prefix { $0 == $1 }.count
            guard same < word.count else { continue }
            hands.act(Input(t: "erase", n: word.count - same))
            hands.act(Input(t: "text", s: String(word.dropFirst(same))))
        }
    }

    func testCorrectsWhereAFieldSuggests() {
        correctsSuggestion()
    }

    private func correctsSuggestion() {
        let combo = Self.combo
        combo.stringValue = ""
        Self.window.makeFirstResponder(combo)
        hands.act(Input(t: "text", s: "thờ"))
        pump(2) { combo.currentEditor()?.string == "thời tiết hôm nay" }
        XCTAssertEqual(combo.currentEditor()?.string, "thời tiết hôm nay", "no suggestion, so this shows nothing")
        hands.act(Input(t: "erase", n: 1))
        hands.act(Input(t: "text", s: "ơm "))
        pump(2) { combo.currentEditor()?.string == "thơm " }
        XCTAssertEqual(combo.currentEditor()?.string, "thơm ")
    }

    func testTypesAPassword() {
        Self.password.stringValue = ""
        Self.window.makeFirstResponder(Self.password)
        for word in words("Mat-khau 2027!") { hands.act(Input(t: "text", s: word)) }
        pump(2) { Self.password.stringValue == "Mat-khau 2027!" }
        XCTAssertEqual(Self.password.stringValue, "Mat-khau 2027!")
    }

    /// macOS corrects some words without accents and changes -- and " there, as its own settings say.
    func testTypesInTextEdit() throws {
        let note = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).rtf")
        try Data("{\\rtf1\\ansi }".utf8).write(to: note)
        let app = try open(note, in: "com.apple.TextEdit", [])
        pump(20) { text(in: app) == "" }
        let all = try sentences().joined(separator: " ")
        for word in words(all) { hands.act(Input(t: "text", s: word)) }
        pump(20) { text(in: app) == all }
        XCTAssertEqual(text(in: app), all)
    }

    func testKeysAndShortcuts() {
        hands.act(Input(t: "text", s: "một hai"))
        press(kVK_LeftArrow)
        pump(2) { struck?.keyCode == UInt16(kVK_LeftArrow) }
        XCTAssertEqual(struck?.modifierFlags.intersection(.deviceIndependentFlagsMask), [.numericPad, .function], "a real arrow looks like this")
        press(kVK_Delete)
        pump(2) { text.string == "một hi" }
        XCTAssertEqual(text.string, "một hi")
        press(kVK_Delete, [.option]) // the word in front
        pump(2) { text.string == "một i" }
        XCTAssertEqual(text.string, "một i")
        press(kVK_ANSI_A, [.command])
        pump(2) { text.selectedRange().length == 5 }
        XCTAssertEqual(text.selectedRange().length, 5)
        NSPasteboard.general.clearContents()
        press(kVK_ANSI_C, [.command])
        pump(2) { NSPasteboard.general.string(forType: .string) == "một i" }
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "một i")
        press(kVK_RightArrow)
        press(kVK_Return)
        press(kVK_ANSI_V, [.command])
        pump(2) { text.string == "một i\nmột i" }
        XCTAssertEqual(text.string, "một i\nmột i")
        XCTAssertEqual(struck?.modifierFlags.intersection(.deviceIndependentFlagsMask), [.command], "something of the arrow is left")
        press(kVK_LeftArrow, [.shift, .command])
        press(kVK_Delete)
        pump(2) { text.string == "một i\n" }
        XCTAssertEqual(text.string, "một i\n")
        XCTAssertEqual(NSEvent.modifierFlags.intersection([.command, .shift, .option, .control]), [], "a key is stuck")
    }

    // Web pages. Zalo and many other apps take text the way Chrome does.

    func testTypesOnWebPages() throws {
        try typesOnWebPages()
    }

    private func typesOnWebPages() throws {
        try typesOnAPage(in: "com.apple.Safari", [])
        try typesOnAPage(in: "com.google.Chrome", chrome())
    }

    private func chrome() -> [String] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        return ["--user-data-dir=\(folder)", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain"]
    }

    /// Three times into each kind of field: word by word, in long pieces, and with words corrected.
    /// The page says in its title how often the whole text was there.
    private func typesOnAPage(in browser: String, _ arguments: [String]) throws {
        let all = try sentences().prefix(10).joined(separator: " ")
        let name = "Page \(UUID().uuidString.prefix(8))"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).html")
        let known = String(decoding: try JSONEncoder().encode([name, all]), as: UTF8.self)
        try Data("""
            <!doctype html><html lang="en" translate="no"><meta charset="utf-8">
            <style>html, body, body * { width: 100%; height: 100%; margin: 0; box-sizing: border-box }</style>
            <body><script>
            const [name, all] = \(known)
            let right = 0
            let field
            let last
            const text = () => (field.value ?? field.innerText).replaceAll('\\u00a0', ' ')
            function next() {
              field = document.createElement(['textarea', 'input', 'div', 'p'][Math.floor(right / 3)])
              if (field.tagName === 'DIV') field.contentEditable = true
              field.oninput = () => { if (text() === all) { right++; next() } }
              document.body.replaceChildren(field)
              field.focus()
              document.title = `${name}: ${right} right`
            }
            addEventListener('click', () => {
              next()
              setInterval(() => {
                const now = text()
                let at = 0
                while (at < now.length && now[at] === all[at]) at++
                if (now && now === last) document.title = `${name}: ${right} right, then “${now.slice(Math.max(0, at - 20), at + 20)}” at ${at}`
                last = now
              }, 1000)
            }, { once: true })
            document.title = name
            </script>
            """.utf8).write(to: file)
        try open(file, in: browser, arguments)
        pump(60) { window(name) != nil }
        let frame = try XCTUnwrap(window(name)?.frame, "\(browser) shows no page")
        let screen = CGDisplayBounds(CGMainDisplayID())
        // Chrome throws keys and clicks away until it has drawn a page, whoever presses them.
        pump(20) {
            click(x: frame.midX / screen.width, y: frame.midY / screen.height)
            pump(1) { window(name)?.title.contains("0 right") == true }
            return window(name)?.title.contains("0 right") == true
        }
        for round in 1...9 {
            switch round % 3 {
            case 1: for word in words(all) { hands.act(Input(t: "text", s: word)) }
            case 2: for piece in pieces(all) { hands.act(Input(t: "text", s: piece)) }
            default: correct(all)
            }
            pump(20) { window(name)?.title.contains("\(round) right") == true }
            guard let title = window(name)?.title, title.contains("\(round) right") else {
                return XCTFail("\(browser), round \(round): \(window(name)?.title ?? "no window")")
            }
        }
    }

    // TEMP: does Chrome lose keys only until it has drawn the page?
    func testEarly() throws {
        guard let place = ProcessInfo.processInfo.environment["CAYHB_EARLY"] else { throw XCTSkip("only for a trial") }
        let folder = URL(fileURLWithPath: place)
        let all = try sentences().prefix(10).joined(separator: " ")
        let screen = CGDisplayBounds(CGMainDisplayID())
        for round in 1...4 {
            for web in [false, true] {
                for (way, arguments, waits) in [("at once", [], false), ("at once, throwing away switched off", ["--allow-pre-commit-input"], false), ("once a click has arrived", [], true)] as [(String, [String], Bool)] {
                    let name = "Early-\(UUID().uuidString.prefix(8))"
                    let file = folder.appendingPathComponent("\(name).html")
                    try Data("""
                        <!doctype html><html lang="en" translate="no"><meta charset="utf-8">
                        <style>html, body, textarea { width: 100%; height: 100%; margin: 0; box-sizing: border-box }</style>
                        <body><script>
                        const field = document.createElement('textarea')
                        const events = []
                        let last = performance.now() + 5000
                        for (const type of ['click', 'keydown', 'keypress', 'input']) field.addEventListener(type, e => {
                          last = performance.now()
                          if (type === 'click') document.title = '\(name) clicked'
                          events.push(Math.round(last) + (type === 'keydown' ? e.keyCode === 229 ? 'k' : 'K' : type === 'keypress' ? 'p' : type === 'input' ? 'i' : 'CLICK'))
                        })
                        let drawn = 0
                        requestAnimationFrame(() => requestAnimationFrame(() => { drawn = Math.round(performance.now()) }))
                        document.body.replaceChildren(field)
                        field.focus()
                        document.title = '\(name) here'
                        const wait = setInterval(() => {
                          if (performance.now() < last + 1500) return
                          clearInterval(wait)
                          const paints = performance.getEntriesByType('paint').map(p => p.name + ' ' + Math.round(p.startTime))
                          field.value += '§' + JSON.stringify([field.value.length, 'second frame ' + drawn, ...paints, events.slice(0, 60).join(' ')])
                          document.title = '\(name) done'
                        }, 100)
                        </script>
                        """.utf8).write(to: file)
                    let app = try open(web ? URL(string: "http://127.0.0.1:9876/\(name).html")! : file, in: "com.google.Chrome", chrome() + arguments)
                    pump(60) { window(name) != nil } // also while it shows only the name of the file, as the failing test did
                    guard let frame = window(name)?.frame else { return XCTFail("no page") }
                    pump(waits ? 20 : 0.01) {
                        click(x: frame.midX / screen.width, y: frame.midY / screen.height)
                        if waits { pump(1) { window("\(name) clicked") != nil } }
                        return !waits || window("\(name) clicked") != nil
                    }
                    for word in words(all) { hands.act(Input(t: "text", s: word)) }
                    pump(30) { window("\(name) done") != nil }
                    NSPasteboard.general.clearContents()
                    press(kVK_ANSI_A, [.command])
                    press(kVK_ANSI_C, [.command])
                    pump(5) { NSPasteboard.general.string(forType: .string) != nil }
                    let parts = (NSPasteboard.general.string(forType: .string) ?? "nothing").split(separator: "§", omittingEmptySubsequences: false).map(String.init)
                    FileHandle.standardError.write(Data("EARLY \(web ? "http" : "file"), \(way), round \(round) | \(parts[0] == all ? "right" : "“\(parts[0])”") | \(parts.dropFirst().joined())\n".utf8))
                    app.terminate()
                    pump(5) { app.isTerminated }
                    app.forceTerminate()
                    pump(5) { app.isTerminated }
                }
            }
        }
    }

    // The Mac's own Vietnamese input method

    func testTypesWhileTelexIsOn() throws {
        let method = "com.apple.inputmethod.VietnameseIM"
        let telex = try XCTUnwrap(source("\(method).VietnameseTelex"), "no Telex here")
        let before = current()
        for source in [try XCTUnwrap(source(method)), telex] {
            XCTAssertEqual(TISEnableInputSource(source), noErr)
            pump(1)
        }
        XCTAssertEqual(TISSelectInputSource(telex), noErr)
        pump(1) { name(current()) == name(telex) }
        XCTAssertEqual(name(current()), name(telex))
        defer { TISSelectInputSource(before) }

        let inputSource = InputSource()
        inputSource.usePlain()
        pump(1)
        XCTAssertNotEqual(name(current()), name(telex))
        TISSelectInputSource(telex) // as the system does when another app comes to the front
        pump(1)
        XCTAssertNotEqual(name(current()), name(telex), "Telex came back during the session")

        types(try sentences().prefix(10).joined(separator: " "))

        inputSource.restore()
        pump(1) { name(current()) == name(telex) }
        XCTAssertEqual(name(current()), name(telex), "the owner's choice is lost")
    }

    // OpenKey, which many Macs in Vietnam use. The test Mac builds it from its source.

    func testTypesWhileOpenKeyRuns() throws {
        try startOpenKey()
        types(try sentences().joined(separator: " "))
        try corrects()
        correctsSuggestion()
        try typesOnWebPages()
    }

    private func startOpenKey() throws {
        guard let path = ProcessInfo.processInfo.environment["CAYHB_OPENKEY"] else { throw XCTSkip("OpenKey is not here") }
        let openKey = Process()
        openKey.executableURL = URL(fileURLWithPath: path)
        try openKey.run()
        addTeardownBlock {
            openKey.terminate()
            openKey.waitUntilExit()
        }
        // What the owner types shows whether it works at all.
        pump(20) {
            text.string = ""
            for code in [kVK_ANSI_T, kVK_ANSI_I, kVK_ANSI_E, kVK_ANSI_E, kVK_ANSI_N, kVK_ANSI_G, kVK_ANSI_S, kVK_Space] {
                for down in [true, false] {
                    CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)?.post(tap: .cghidEventTap)
                }
            }
            pump(1) { text.string == "tiếng " }
            return text.string == "tiếng "
        }
        XCTAssertEqual(text.string, "tiếng ", "OpenKey does nothing here, so this shows nothing")
    }

    // Pointer

    func testPointer() {
        let a = point(in: pad, 0.25, 0.5), b = point(in: pad, 0.75, 0.25)
        hands.act(Input(t: "down", x: a.x, y: a.y))
        hands.act(Input(t: "move", x: b.x, y: b.y))
        hands.act(Input(t: "up", x: b.x, y: b.y))
        pump(2) { pad.notes.last?.kind == .leftMouseUp }
        XCTAssertEqual(pad.notes.map(\.kind), [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        for (note, place) in zip(pad.notes, [a, b, b]) {
            XCTAssertEqual(note.x, place.x, accuracy: 0.001)
            XCTAssertEqual(note.y, place.y, accuracy: 0.001)
            XCTAssertTrue(note.injected)
        }
        XCTAssertEqual(Pointer().place.x, b.x, accuracy: 0.001)
        XCTAssertEqual(Pointer().place.y, b.y, accuracy: 0.001)

        pad.notes = []
        hands.act(Input(t: "down", x: a.x, y: a.y, b: 1, f: 8))
        hands.act(Input(t: "up", x: a.x, y: a.y, b: 1, f: 8))
        for _ in 0..<2 {
            hands.act(Input(t: "down", x: b.x, y: b.y))
            hands.act(Input(t: "up", x: b.x, y: b.y))
        }
        pump(2) { pad.notes.count == 6 }
        XCTAssertEqual(pad.notes.map(\.kind), [.rightMouseDown, .rightMouseUp, .leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp])
        XCTAssertEqual(pad.notes.map(\.clicks), [1, 1, 1, 1, 2, 2])
        XCTAssertEqual(pad.notes.map(\.command), [true, true, false, false, false, false])

        pad.notes = []
        for _ in 0..<10 { hands.act(Input(t: "wheel", x: 0, y: 2.5)) }
        pump(2) { pad.notes.reduce(0) { $0 + $1.scroll } <= -25 }
        XCTAssertEqual(pad.notes.reduce(0) { $0 + $1.scroll }, -25, accuracy: 0.01, "shows what is further down")

        pad.notes = []
        for t in ["down", "up"] { hands.act(Input(t: t, x: b.x, y: b.y, f: 8)) }
        hands.act(Input(t: "wheel", x: 0, y: 20))
        pump(2) { pad.notes.last?.kind == .scrollWheel }
        XCTAssertEqual(pad.notes.map(\.command), [true, true, false], "Command and scrolling would zoom")
    }

    func testTheOwnersOwnClicksAreNotMistaken() {
        let a = point(in: pad, 0.5, 0.5)
        let screen = CGDisplayBounds(CGMainDisplayID())
        for kind in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: CGPoint(x: a.x * screen.width, y: a.y * screen.height), mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
        pump(2) { pad.notes.count == 2 }
        XCTAssertEqual(pad.notes.map(\.injected), [false, false])
    }

    // Screen

    func testCapturesOnlyBetweenBeginAndEnd() {
        let pictures = Shared<[VideoFrame]>([])
        mac.connect(show: { picture in pictures.change { $0.append(picture) } }, stopped: { XCTFail("nobody stopped it") })
        pump(0.5)
        XCTAssertEqual(pictures.value.count, 0)

        mac.begin()
        mac.encode(kbps: 4000)
        XCTAssertTrue(keepsAwake())
        let start = Date()
        pump(10) { !pictures.value.isEmpty }
        print("first picture after \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        XCTAssertEqual(pictures.value.first?.key, true)
        let count = pictures.value.count
        let moving = Date()
        while Date() < moving + 10, pictures.value.count < count + 30 {
            pad.shade.toggle()
            pump(0.01)
        }
        print("\(pictures.value.count - count) more pictures in \(Int(Date().timeIntervalSince(moving) * 1000)) ms")
        XCTAssertGreaterThanOrEqual(pictures.value.count, count + 30, "the picture does not follow")

        mac.end()
        pump(0.5)
        let last = pictures.value.count
        for _ in 0..<20 {
            pad.shade.toggle()
            pump(0.02)
        }
        XCTAssertEqual(pictures.value.count, last, "still captures after the end")
        XCTAssertFalse(keepsAwake())

        mac.begin()
        mac.end() // before the capture has started
        mac.encode(kbps: 4000)
        pump(2)
        XCTAssertEqual(pictures.value.count, last, "a capture that nobody wants")
    }

    // Helpers

    private func press(_ code: Int, _ flags: Flags = []) {
        hands.act(Input(t: "key", k: code, f: flags.rawValue, down: true))
        hands.act(Input(t: "key", k: code, f: flags.rawValue))
    }

    private func click(in view: NSView) {
        let place = point(in: view, 0.5, 0.5)
        click(x: place.x, y: place.y)
    }

    private func click(x: Double, y: Double) {
        for t in ["down", "up"] { hands.act(Input(t: t, x: x, y: y)) }
    }

    /// Opens a file in another app and waits until that is in front. It is closed after the test.
    @discardableResult
    private func open(_ file: URL, in id: String, _ arguments: [String]) throws -> NSRunningApplication {
        let app = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), "no \(id) here")
        let options = NSWorkspace.OpenConfiguration()
        options.arguments = arguments
        let opened = Shared<NSRunningApplication?>(nil)
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: options) { running, error in
            if let error { print(error) }
            opened.change { $0 = running }
        }
        pump(60) { opened.value != nil && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id }
        let running = try XCTUnwrap(opened.value, "\(id) does not start")
        addTeardownBlock {
            running.terminate()
            self.pump(5) { running.isTerminated }
            running.forceTerminate()
        }
        return running
    }

    /// The window on the screen with this in its title.
    private func window(_ name: String) -> (title: String, frame: CGRect)? {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in all {
            if let title = window[kCGWindowName as String] as? String, title.contains(name),
               let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) {
                return (title, frame)
            }
        }
        return nil
    }

    /// What stands in the field where another app is typing.
    private func text(in app: NSRunningApplication) -> String? {
        var focused: CFTypeRef?
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute as CFString, &focused)
        guard let focused else { return nil }
        AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXValueAttribute as CFString, &value)
        return value as? String
    }

    /// A place in a view as a fraction of the screen, from its top left corner.
    private func point(in view: NSView, _ x: Double, _ y: Double) -> (x: Double, y: Double) {
        let inside = NSPoint(x: view.bounds.width * x, y: view.isFlipped ? view.bounds.height * y : view.bounds.height * (1 - y))
        let onScreen = Self.window.convertPoint(toScreen: view.convert(inside, to: nil))
        let screen = NSScreen.screens[0].frame
        return (onScreen.x / (screen.width - 1), (screen.height - onScreen.y) / (screen.height - 1))
    }

    private func pump(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date() + seconds
        while Date() < end, !done() {
            if let event = NSApp.nextEvent(matching: .any, until: Date() + 0.01, inMode: .default, dequeue: true) {
                if event.type == .keyDown { struck = event }
                NSApp.sendEvent(event)
            }
        }
    }

    private func sentences() throws -> [String] {
        var folder = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { folder.deleteLastPathComponent() }
        let lines = try String(contentsOf: folder.appendingPathComponent("test/sentences.txt"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 30)
        return lines.map { $0.precomposedStringWithCanonicalMapping }
    }

    /// What the page makes of a long text that somebody pastes.
    private func pieces(_ text: String) -> [String] {
        stride(from: 0, to: text.count, by: 200).map { String(text.dropFirst($0).prefix(200)) }
    }

    /// What the page makes of a text while somebody types it.
    private func words(_ text: String) -> [String] {
        var words = [""]
        for character in text {
            words[words.count - 1].append(character)
            if !character.isLetter { words.append("") }
        }
        return words.filter { !$0.isEmpty }
    }

    private func source(_ id: String) -> TISInputSource? {
        let list = TISCreateInputSourceList([kTISPropertyInputSourceID as String: id] as CFDictionary, true)?.takeRetainedValue()
        return (list as? [TISInputSource])?.first
    }

    private func current() -> TISInputSource { TISCopyCurrentKeyboardInputSource().takeRetainedValue() }

    private func name(_ source: TISInputSource) -> String {
        let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)!
        return Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String
    }

    private func keepsAwake() -> Bool {
        var all: Unmanaged<CFDictionary>?
        IOPMCopyAssertionsByProcess(&all)
        let mine = (all?.takeRetainedValue() as? [NSNumber: [[String: Any]]])?[NSNumber(value: getpid())] ?? []
        return mine.contains { $0[kIOPMAssertionTypeKey] as? String == kIOPMAssertionTypePreventUserIdleDisplaySleep }
    }

    private static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let bar = NSMenu()
        bar.addItem(withTitle: "App", action: nil, keyEquivalent: "").submenu = NSMenu()
        bar.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return bar
    }
}

/// Notes what the mouse does over it.
private final class Pad: NSView {
    struct Note {
        var kind: NSEvent.EventType
        var x, y: Double // fractions of the screen
        var clicks = 0
        var scroll = 0.0
        var command: Bool
        var injected: Bool
    }

    var notes: [Note] = []
    var shade = false { didSet { needsDisplay = true } }

    private func note(_ event: NSEvent) {
        guard let source = event.cgEvent else { return }
        let screen = CGDisplayBounds(CGMainDisplayID())
        var note = Note(
            kind: event.type, x: source.location.x / (screen.width - 1), y: source.location.y / (screen.height - 1),
            command: event.modifierFlags.contains(.command), injected: Injected.made(source))
        if event.type == .scrollWheel { note.scroll = event.scrollingDeltaY } else { note.clicks = event.clickCount }
        notes.append(note)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { note(event) }
    override func mouseDragged(with event: NSEvent) { note(event) }
    override func mouseUp(with event: NSEvent) { note(event) }
    override func rightMouseDown(with event: NSEvent) { note(event) }
    override func rightMouseUp(with event: NSEvent) { note(event) }
    override func scrollWheel(with event: NSEvent) { note(event) }
    override func draw(_ dirty: NSRect) {
        (shade ? NSColor.white : NSColor.black).setFill()
        dirty.fill()
    }
}

/// A value for several threads.
private final class Shared<T> {
    private let lock = NSLock()
    private var held: T
    init(_ value: T) { held = value }
    var value: T { lock.lock(); defer { lock.unlock() }; return held }
    func change(_ body: (inout T) -> Void) { lock.lock(); defer { lock.unlock() }; body(&held) }
}
