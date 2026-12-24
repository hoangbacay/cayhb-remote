import AppKit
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
        combo.frame = NSRect(x: 10, y: 210, width: 780, height: 26)
        pad.frame = NSRect(x: 0, y: 0, width: 800, height: 200)
        text.isRichText = false
        combo.completes = true
        combo.addItem(withObjectValue: "thời tiết hôm nay")
        for view in [text, combo, pad] { content.addSubview(view) }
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

    // TEMP: a picture of GitHub's Mac when something fails
    override func record(_ issue: XCTIssue) {
        super.record(issue)
        let file = NSTemporaryDirectory() + "fail.jpg"
        for (tool, arguments) in [("/usr/sbin/screencapture", ["-x", "-t", "jpg", file]), ("/usr/bin/sips", ["-Z", "1000", "-s", "formatOptions", "50", file])] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
        print("SHOT \(name.filter(\.isLetter))-\(issue.sourceCodeContext.location?.lineNumber ?? 0) \((try? Data(contentsOf: URL(fileURLWithPath: file)))?.base64EncodedString() ?? "")")
    }

    // Typing

    func testTypesVietnamese() throws {
        types(try sentences().joined(separator: " ") + " 👨‍👩‍👧‍👦🇻🇳 1️⃣")
    }

    /// Word by word as a person types, and in long pieces as the page sends a paste.
    private func types(_ all: String) {
        let pieces = stride(from: 0, to: all.count, by: 200).map { String(all.dropFirst($0).prefix(200)) }
        for parts in [words(all), pieces] {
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

    /// Each word first without its marks and then right, as the keyboard of a phone may do it.
    private func corrects() throws {
        text.string = ""
        let all = try sentences().suffix(10).joined(separator: " ")
        for word in words(all) {
            let plain = String(word.map { ["đ": "d", "Đ": "D"][$0] ?? Character(String($0).folding(options: .diacriticInsensitive, locale: nil)) })
            hands.act(Input(t: "text", s: plain))
            let same = zip(plain, word).prefix { $0 == $1 }.count
            guard same < word.count else { continue }
            hands.act(Input(t: "erase", n: word.count - same))
            hands.act(Input(t: "text", s: String(word.dropFirst(same))))
        }
        pump(10) { text.string == all }
        XCTAssertEqual(text.string, all)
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
        guard let path = ProcessInfo.processInfo.environment["CAYHB_OPENKEY"] else { throw XCTSkip("OpenKey is not here") }
        let openKey = Process()
        openKey.executableURL = URL(fileURLWithPath: path)
        try openKey.run()
        defer {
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

        types(try sentences().joined(separator: " "))
        try corrects()
        correctsSuggestion()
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
        while Date() < moving + 2 {
            pad.shade.toggle()
            pump(0.01)
        }
        let more = pictures.value.count - count
        print("\(more) pictures in 2 s, \(pictures.value.map(\.data.count).reduce(0, +) / 1000) KB so far")
        XCTAssertGreaterThan(more, 10)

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
        hands.act(Input(t: "down", x: place.x, y: place.y))
        hands.act(Input(t: "up", x: place.x, y: place.y))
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

    /// Cuts after each space, as the page does.
    private func words(_ text: String) -> [String] {
        var words = [""]
        for character in text {
            words[words.count - 1].append(character)
            if character == " " { words.append("") }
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
