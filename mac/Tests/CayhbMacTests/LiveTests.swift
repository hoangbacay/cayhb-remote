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
    private let told = Shared<[Message]>([])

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
        mac = ThisMac { [told] message in told.change { $0.append(message) } }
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
        pump(10) { text.string == "Việt" }
        XCTAssertEqual(text.string, "Việt")
        hands.act(Input(t: "erase", n: 2))
        hands.act(Input(t: "text", s: "ên"))
        pump(10) { text.string == "Viên" }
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

    private static let secret = "Vidu-khaus 2027!" // Telex would make "kháu" of it

    func testTypesAPassword() throws {
        typesAPassword()
        for (browser, arguments) in [("com.apple.Safari", []), ("com.google.Chrome", chrome())] {
            try onAPage(in: browser, arguments, Self.secret, times: 2, fields: ["password"]) { _ in
                for word in words(Self.secret) {
                    hands.act(Input(t: "text", s: word))
                    pump(1.5)
                }
            }
        }
    }

    /// macOS offers its passwords below the field after a moment. The next text must not get lost there.
    private func typesAPassword() {
        for rest in [false, true] {
            Self.window.makeFirstResponder(text)
            pump(1)
            Self.password.stringValue = ""
            Self.window.makeFirstResponder(Self.password)
            if rest {
                pump(3) { mac.listIsOpen }
                print("passwords are offered: \(mac.listIsOpen)") // not every time
            }
            hands.act(Input(t: "text", s: "Vidx"))
            hands.act(Input(t: "erase", n: 1))
            if rest { pump(1.5) }
            for word in words("u-khaus 2027!") { hands.act(Input(t: "text", s: word)) }
            pump(2) { Self.password.stringValue == Self.secret }
            XCTAssertEqual(Self.password.stringValue, Self.secret, "rest: \(rest)")
        }
    }

    /// They may also show up when another field has the keyboard already.
    func testTypesAfterAPasswordField() {
        typesAfterAPasswordField()
    }

    private func typesAfterAPasswordField() {
        for start in ["", "hai từ"] {
            leaveThePasswordField()
            text.string = start
            if !start.isEmpty { hands.act(Input(t: "erase", n: 1)) }
            for word in words("ừ đúng ") { hands.act(Input(t: "text", s: word)) }
            let all = String(start.dropLast()) + "ừ đúng "
            pump(2) { text.string == all }
            XCTAssertEqual(text.string, all)
        }
    }

    /// Goes on to the next field so soon that macOS offers its passwords only there. After other tests
    /// it may not do so any more, so this one also runs alone.
    private func leaveThePasswordField() {
        var tries = 0
        repeat {
            tries += 1
            Self.window.makeFirstResponder(text)
            pump(1)
            Self.password.stringValue = ""
            Self.window.makeFirstResponder(Self.password)
            hands.act(Input(t: "text", s: "Vidu"))
            pump(2) { Self.password.stringValue == "Vidu" }
            Self.window.makeFirstResponder(text)
            pump(3) { mac.listIsOpen }
        } while !mac.listIsOpen && tries < 3
        print("passwords are offered: \(mac.listIsOpen)")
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
        let all = try sentences().prefix(10).joined(separator: " ")
        try onWebPages(all, times: 3) { round in
            switch round % 3 {
            case 1: for word in words(all) { hands.act(Input(t: "text", s: word)) }
            case 2: for piece in pieces(all) { hands.act(Input(t: "text", s: piece)) }
            default: correct(all)
            }
        }
    }

    /// On a PC a word goes out unfinished when the person rests for a second.
    func testTypesHalfWords() throws {
        let all = try sentences().prefix(4).joined(separator: " ")
        halt(all)
        pump(5) { text.string == all }
        XCTAssertEqual(text.string, all)
        try onWebPages(all, times: 1) { _ in halt(all) }
    }

    /// Rests now in the middle of a word, now before the space after it.
    private func halt(_ all: String) {
        for (i, word) in words(all).enumerated() {
            let end = [1: max(word.count / 2, 1), 3: max(word.count - 1, 1)][i % 4] ?? word.count
            hands.act(Input(t: "text", s: String(word.prefix(end))))
            guard end < word.count else { continue }
            pump(1)
            hands.act(Input(t: "text", s: String(word.dropFirst(end))))
        }
    }

    private func onWebPages(_ all: String, times: Int, type: (Int) -> Void) throws {
        try onAPage(in: "com.apple.Safari", [], all, times: times, type: type)
        try onAPage(in: "com.google.Chrome", chrome(), all, times: times, type: type)
    }

    private func chrome() -> [String] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        return ["--user-data-dir=\(folder)", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain"]
    }

    /// So many times into each kind of field. The page says in its title how often the
    /// whole text was there.
    private func onAPage(in browser: String, _ arguments: [String], _ all: String, times: Int, fields: [String] = ["textarea", "input", "div"], type: (Int) -> Void) throws {
        let name = "Page \(UUID().uuidString.prefix(8))"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).html")
        let known = String(decoding: try JSONEncoder().encode([[name, all], fields + ["p"]]), as: UTF8.self)
        try Data("""
            <!doctype html><html lang="en" translate="no"><meta charset="utf-8">
            <style>html, body, body * { width: 100%; height: 100%; margin: 0; box-sizing: border-box }</style>
            <body><script>
            const [[name, all], fields] = \(known)
            let right = 0
            let field
            let last
            const text = () => (field.value ?? field.innerText).replaceAll('\\u00a0', ' ')
            function next() {
              const kind = fields[Math.floor(right / \(times))]
              field = document.createElement(kind === 'password' ? 'input' : kind)
              if (kind === 'password') field.type = kind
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
        for round in 1...fields.count * times {
            type(round)
            pump(20) { window(name)?.title.contains("\(round) right") == true }
            guard let title = window(name)?.title, title.contains("\(round) right") else {
                return XCTFail("\(browser), round \(round): \(window(name)?.title ?? "no window")")
            }
        }
    }

    // TEMP
    func testMeasureErasing() throws {
        func ask(_ wide: Bool) -> String {
            let start = Date()
            let top = wide ? AXUIElementCreateSystemWide() : AXUIElementCreateApplication(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0)
            AXUIElementSetMessagingTimeout(top, 0.5)
            var focused: CFTypeRef?, role: CFTypeRef?, range: CFTypeRef?, count: CFTypeRef?
            let found = AXUIElementCopyAttributeValue(top, kAXFocusedUIElementAttribute as CFString, &focused)
            func ms() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
            guard let focused else { return "\(wide ? "wide" : "app") no focus \(found.rawValue) \(ms()) ms" }
            let field = focused as! AXUIElement
            AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &role)
            let answer = AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &range)
            AXUIElementCopyAttributeValue(field, kAXNumberOfCharactersAttribute as CFString, &count)
            var place = CFRange(location: -1, length: -1)
            if let range { AXValueGetValue(range as! AXValue, .cfRange, &place) }
            return "\(wide ? "wide" : "app") \(role as? String ?? "?") \(answer.rawValue) at \(place.location)+\(place.length) of \(count as? Int ?? -1) \(ms()) ms"
        }
        for (field, name, words) in [(Self.combo as NSView, "combo", "thờ"), (text, "text", "tho")] {
            Self.window.makeFirstResponder(field)
            hands.act(Input(t: "text", s: words))
            print("MEASURE own \(name) at once: \(ask(true))")
            pump(0.4)
            print("MEASURE own \(name) later: \(ask(true)) | \(ask(false))")
        }
        let kinds = ["plain", "number", "max", "filter", "keypress", "suggest", "suggestdiv", "textarea"]
        for (browser, arguments) in [("com.apple.Safari", []), ("com.google.Chrome", chrome())] {
            let name = "Page \(UUID().uuidString.prefix(8))"
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).html")
            try Data("""
                <!doctype html><meta charset="utf-8"><body style="margin:0;height:100vh"><script>
                const name = '\(name)', kinds = \(kinds)
                let at = -1, field
                function next() {
                  const kind = kinds[++at]
                  if (!kind) return
                  field = document.createElement(kind === 'textarea' ? kind : kind === 'suggestdiv' ? 'div' : 'input')
                  field.style = 'width:90vw;height:40vh;font-size:30px'
                  if (kind === 'number') field.type = kind
                  if (kind === 'max') field.maxLength = 4
                  if (kind === 'suggestdiv') field.contentEditable = true
                  field.oninput = e => {
                    if (kind === 'filter') field.value = field.value.replace(/\\D/g, '')
                    if (kind.startsWith('suggest') && e.inputType.startsWith('insert')) {
                      const all = 'thời tiết hôm nay', now = field.value ?? field.textContent
                      if (!all.startsWith(now) || now === all) return
                      if (kind === 'suggest') { field.value = all; field.setSelectionRange(now.length, all.length) }
                      else { field.textContent = all; getSelection().setBaseAndExtent(field.firstChild, now.length, field.firstChild, all.length) }
                    }
                  }
                  if (kind === 'keypress') field.onkeypress = e => /\\d/.test(e.key)
                  document.body.replaceChildren(field)
                  field.focus()
                }
                addEventListener('click', () => { if (at < 0) next() })
                addEventListener('keydown', e => { if (e.key === 'F5') { e.preventDefault(); next() } })
                setInterval(() => { document.title = `${name}: ${kinds[at]} “${field?.value ?? field?.textContent}” ${getSelection().toString().length}` }, 50)
                </script>
                """.utf8).write(to: file)
            try open(file, in: browser, arguments)
            pump(60) { window(name) != nil }
            let frame = try XCTUnwrap(window(name)?.frame)
            let screen = CGDisplayBounds(CGMainDisplayID())
            pump(20) {
                click(x: frame.midX / screen.width, y: frame.midY / screen.height)
                pump(1) { window(name)?.title.contains("plain") == true }
                return window(name)?.title.contains("plain") == true
            }
            func title() -> String { String(window(name)?.title.split(separator: ":").last ?? "?") }
            for kind in kinds {
                hands.act(Input(t: "text", s: kind.hasPrefix("suggest") ? "thờ" : "1234"))
                let first = ask(true)
                pump(0.6)
                print("MEASURE \(browser) \(title()) at once: \(first) | later: \(ask(true)) | \(ask(false))")
                hands.act(Input(t: "erase", n: 1))
                pump(0.6)
                print("MEASURE \(browser) after one erase \(title())")
                press(kVK_F5)
                pump(0.6)
            }
            // The address field
            press(kVK_ANSI_L, [.command])
            hands.act(Input(t: "text", s: browser.contains("Chrome") ? "chrome://versio" : "loca"))
            pump(1)
            print("MEASURE \(browser) address: \(ask(true)) | \(ask(false))")

            // Whose pointer is it?
            press(kVK_Escape)
            var seen: [String] = []
            let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged]) { event in
                let source = event.cgEvent
                seen.append("\(event.type.rawValue) \(source.map(Injected.made) ?? false) pid \(source?.getIntegerValueField(.eventSourceUnixProcessID) ?? -1) by \(Int(event.deltaX)),\(Int(event.deltaY))")
            }
            func idle(_ state: CGEventSourceStateID) -> Double { CGEventSource.secondsSinceLastEventType(state, eventType: .mouseMoved) }
            for step in 0..<4 {
                hands.act(Input(t: "move", x: 0.4 + Double(step) / 50, y: 0.5))
                pump(0.1)
            }
            click(x: 0.5, y: 0.5)
            pump(0.5)
            print("MEASURE \(browser) the phone: \(seen) hid \(idle(.hidSystemState)) both \(idle(.combinedSessionState))")
            seen = []
            for step in 0..<3 {
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 400 + step * 10, y: 400), mouseButton: .left)?.post(tap: .cghidEventTap)
                pump(0.1)
            }
            pump(0.5)
            print("MEASURE \(browser) the owner: \(seen) hid \(idle(.hidSystemState)) both \(idle(.combinedSessionState))")
            seen = []
            pump(3)
            print("MEASURE \(browser) nobody: \(seen)")
            NSEvent.removeMonitor(monitor!)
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
        typesAPassword()
        typesAfterAPasswordField()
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

    func testTellsHowThePointerLooks() throws {
        func looks() -> [Message] { told.value.filter { $0.t == "cursor" } }
        /// Moves there and returns what the phone was told then.
        func look(at view: NSView, _ x: Double, _ y: Double) -> Message? {
            let (before, start) = (looks().count, Date())
            let place = point(in: view, x, y)
            hands.act(Input(t: "move", x: place.x, y: place.y))
            pump(3) { looks().count > before }
            print("told after \(Int(Date().timeIntervalSince(start) * 1000)) ms")
            return looks().last
        }
        hands.act(Input(t: "move", x: point(in: pad, 0.5, 0.5).x, y: point(in: pad, 0.5, 0.5).y))
        pump(1)
        XCTAssertEqual(looks(), [], "nobody controls this Mac")
        mac.begin()
        defer { mac.end() }
        pump(3) { !looks().isEmpty }
        let arrow = try XCTUnwrap(looks().last, "the phone was told nothing")
        let beam = try XCTUnwrap(look(at: text, 0.5, 0.5))
        XCTAssertNotEqual(arrow, beam, "over text it looks the same")
        XCTAssertEqual(look(at: pad, 0.5, 0.5), arrow)
        for shape in [arrow, beam] {
            let (w, h) = try (XCTUnwrap(shape.w), XCTUnwrap(shape.h))
            let picture = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(shape.png)))
            XCTAssertEqual([picture.pixelsWide, picture.pixelsHigh], [2 * w, 2 * h])
            XCTAssertTrue((0...Double(w)).contains(shape.x ?? -1) && (0...Double(h)).contains(shape.y ?? -1), "the tip is outside")
            let seen = (0..<4 * w * h).filter { (picture.colorAt(x: $0 % (2 * w), y: $0 / (2 * w))?.alphaComponent ?? 0) > 0.5 }.count
            XCTAssertTrue((20..<4 * w * h).contains(seen), "\(seen) of \(4 * w * h) pixels can be seen")
            print("\(w) by \(h), tip at \(shape.x ?? -1) \(shape.y ?? -1), \(shape.png?.count ?? 0) bytes")
        }
        let count = looks().count
        pump(2)
        XCTAssertEqual(looks().count, count, "told again although nothing has changed")
        mac.end()
        pump(0.5)
        _ = look(at: text, 0.5, 0.5)
        XCTAssertEqual(looks().count, count, "still looks after the end")
        mac.begin()
        pump(3) { looks().count > count }
        XCTAssertEqual(looks().last, beam, "the next phone has to know too")
    }

    func testTellsWhetherAPasswordIsWanted() {
        func hidden() -> [Bool] { told.value.filter { $0.t == "secret" }.map { $0.on == true } }
        mac.begin()
        defer { mac.end() }
        pump(3) { !hidden().isEmpty }
        XCTAssertEqual(hidden(), [false])
        Self.window.makeFirstResponder(Self.password)
        pump(3) { hidden().count == 2 }
        XCTAssertEqual(hidden(), [false, true])
        Self.window.makeFirstResponder(text)
        pump(3) { hidden().count == 3 }
        XCTAssertEqual(hidden(), [false, true, false])
        pump(1)
        XCTAssertEqual(hidden().count, 3, "told again although nothing has changed")
    }

    // Screen

    func testCapturesOnlyBetweenBeginAndEnd() {
        let pictures = Shared<[VideoFrame]>([])
        mac.connect(show: { picture in pictures.change { $0.append(picture) } }, stopped: { XCTFail("nobody stopped it") })
        pump(0.5)
        XCTAssertEqual(pictures.value.count, 0)

        mac.begin()
        mac.encode(kbps: 4000)
        XCTAssertTrue(keeps(kIOPMAssertionTypePreventUserIdleDisplaySleep))
        let start = Date()
        pump(30) { !pictures.value.isEmpty }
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
        XCTAssertFalse(keeps(kIOPMAssertionTypePreventUserIdleDisplaySleep))

        mac.begin()
        mac.end() // before the capture has started
        mac.encode(kbps: 4000)
        pump(2)
        XCTAssertEqual(pictures.value.count, last, "a capture that nobody wants")
    }

    /// It starts with 30 a second and changes to 60 where the screen and the encoder can do that. Where
    /// they cannot, it has to go back.
    /// A virtual Mac is slow at times. So the pictures are held against what really changed on the screen.
    func testFollowsMovementWithoutAGap() {
        let pictures = Shared<[Double]>([])
        var changes: [Double] = []
        func move(_ seconds: Double, until done: () -> Bool = { false }) {
            let end = ProcessInfo.processInfo.systemUptime + seconds
            while ProcessInfo.processInfo.systemUptime < end, !done() {
                pad.shade.toggle()
                changes.append(ProcessInfo.processInfo.systemUptime)
                pump(0.005)
            }
        }
        mac.connect(show: { _ in pictures.change { $0.append(ProcessInfo.processInfo.systemUptime) } }, stopped: { XCTFail("nobody stopped it") })
        mac.begin()
        defer { mac.end() }
        mac.encode(kbps: 8000)
        move(30) { pictures.value.count >= 10 }
        let start = ProcessInfo.processInfo.systemUptime
        move(10)
        func each(_ times: [Double]) -> [Int] { (0..<10).map { second in times.filter { $0 >= start && Int($0 - start) == second }.count } }
        func gap(_ times: [Double]) -> Double {
            let times = times.filter { $0 >= start }
            return zip(times, times.dropFirst()).map { $1 - $0 }.max() ?? .infinity
        }
        let (got, moved) = (each(pictures.value), each(changes))
        print("pictures in each second: \(got), the longest gap \(Int(gap(pictures.value) * 1000)) ms")
        print("changes in each second: \(moved), the longest gap \(Int(gap(changes) * 1000)) ms")
        let possible = moved.suffix(4).map { min($0, Pace.slow) }.reduce(0, +)
        XCTAssertGreaterThan(got.suffix(4).reduce(0, +), possible / 2)
        XCTAssertLessThan(gap(pictures.value), gap(changes) + 0.5)
    }

    /// The kind that the system ignores on battery.
    func testStaysReachableOnlyWhenToldTo() {
        XCTAssertFalse(keeps(kIOPMAssertionTypePreventSystemSleep))
        mac.stayReachable(true)
        mac.stayReachable(true)
        XCTAssertTrue(keeps(kIOPMAssertionTypePreventSystemSleep))
        XCTAssertFalse(keeps(kIOPMAssertionTypePreventUserIdleDisplaySleep), "the display may turn off")
        mac.begin()
        mac.end()
        XCTAssertTrue(keeps(kIOPMAssertionTypePreventSystemSleep), "the phone may come back")
        mac.stayReachable(false)
        XCTAssertFalse(keeps(kIOPMAssertionTypePreventSystemSleep))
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

    private func keeps(_ kind: String) -> Bool {
        var all: Unmanaged<CFDictionary>?
        IOPMCopyAssertionsByProcess(&all)
        let mine = (all?.takeRetainedValue() as? [NSNumber: [[String: Any]]])?[NSNumber(value: getpid())] ?? []
        return mine.contains { $0[kIOPMAssertionTypeKey] as? String == kind }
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
