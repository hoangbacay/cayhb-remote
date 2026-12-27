// The owner's hand in story.mjs. It presses and reads the real menu and windows of the app, types
// on the keyboard, and shows a window with a text field for the phone to type into.
import AppKit
import ApplicationServices

func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var found: CFTypeRef?
    AXUIElementCopyAttributeValue(element, name as CFString, &found)
    return found
}

func elements(_ element: AXUIElement, _ name: String = kAXChildrenAttribute) -> [AXUIElement] {
    value(element, name) as? [AXUIElement] ?? []
}

func texts(_ element: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].compactMap { value(element, $0) as? String }.filter { !$0.isEmpty }
}

func all(_ element: AXUIElement) -> [AXUIElement] { [element] + elements(element).flatMap(all) }

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// Looks again and again for up to twenty seconds, because a busy Mac is slow.
func look<T>(_ find: () -> T?) -> T? {
    let end = Date() + 20
    repeat {
        if let found = find() { return found }
        usleep(50_000)
    } while Date() < end
    return nil
}

func wait<T>(for what: String, _ find: () -> T?) -> T {
    guard let found = look(find) else { fail("not there: \(what)") }
    return found
}

func press(_ element: AXUIElement) { AXUIElementPerformAction(element, kAXPressAction as CFString) }

func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], _ unit: UInt16? = nil) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        if let unit { event?.keyboardSetUnicodeString(stringLength: 1, unicodeString: [unit]) }
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }
    usleep(10_000)
}

func type(_ text: String) { for unit in text.utf16 { key(0, [], unit) } }

/// Whether macOS shows its window for the password.
var passwordIsAsked: Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return windows.contains { $0[kCGWindowOwnerName as String] as? String == "SecurityAgent" }
}

/// Something with a pointer of its own.
final class Patch: NSView {
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

final class Field: NSObject, NSTextViewDelegate, NSTextFieldDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 40, y: 60, width: 420, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
    private let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
    private let password = NSSecureTextField(frame: NSRect(x: 20, y: 240, width: 380, height: 30))
    private let patch = NSView(frame: NSRect(x: 0, y: 320, width: 420, height: 100))
    private let colors: [NSColor] = [(208, 32, 32), (32, 160, 32), (32, 64, 208), (128, 128, 128)]
        .map { NSColor(srgbRed: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255, alpha: 1) }

    func run() {
        window.title = "Ô nhận chữ"
        window.level = .floating
        window.contentView?.addSubview(text)
        window.contentView?.addSubview(patch)
        text.delegate = self
        password.delegate = self
        text.font = .systemFont(ofSize: 14)
        for (i, color) in colors.enumerated() {
            let view = Patch(frame: NSRect(x: 105 * i, y: 0, width: 105, height: 100))
            view.wantsLayer = true
            view.layer?.backgroundColor = color.cgColor
            patch.addSubview(view)
        }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        NSApp.activate(ignoringOtherApps: true)
        Thread.detachNewThread {
            while let line = readLine() { DispatchQueue.main.async { self.obey(line) } }
            exit(0)
        }
        NSApp.run()
    }

    private func obey(_ command: String) {
        switch command {
        case "clear":
            text.string = ""
            say(["text": ""])
            say(["clear": true])
        case "password": // the caret is in a field for a password now
            password.stringValue = ""
            window.contentView?.addSubview(password)
            window.makeFirstResponder(password)
            say(["text": ""])
            say(["password": true])
        case "text": // and here in the usual one
            password.removeFromSuperview()
            window.makeFirstResponder(text)
            say(["text": text.string])
            say(["password": false])
        case "flip": // the first patch shows another colour, to see how long that takes to the phone
            let layer = patch.subviews[0].layer
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.backgroundColor = (layer?.backgroundColor == colors[0].cgColor ? NSColor.white : colors[0]).cgColor
            CATransaction.commit()
            say(["flipped": Date().timeIntervalSince1970 * 1000])
        case "where": // the middle of each patch and of the text, in points from the top left corner of the screen
            let screen = NSScreen.screens[0].frame
            func middle(_ view: NSView) -> [Double] {
                let place = window.convertPoint(toScreen: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil))
                return [place.x, screen.height - place.y]
            }
            say(["patches": patch.subviews.map(middle), "field": middle(text), "screen": [screen.width, screen.height], "active": NSApp.isActive])
        default:
            fail("unknown: \(command)")
        }
    }

    func textDidChange(_ notification: Notification) { say(["text": text.string]) }
    func controlTextDidChange(_ notification: Notification) { say(["text": password.stringValue]) }

    private func say(_ message: [String: Any]) {
        FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    }
}

let arguments = CommandLine.arguments.dropFirst()
switch (arguments.first, arguments.dropFirst().first, arguments.dropFirst(2).first) {
case ("menu", let pid?, let title?):
    let app = AXUIElementCreateApplication(Int32(pid)!)
    let icon = wait(for: "icon in the menu bar") {
        (value(app, "AXExtrasMenuBar") as! AXUIElement?).flatMap { elements($0).first }
    }
    AXUIElementSetMessagingTimeout(icon, 1) // it answers a press only when its menu closes again
    for _ in 0..<3 { // a menu that did not open gets another click, as from a person
        press(icon)
        if let item = look({ all(icon).first { texts($0).contains(title) } }) {
            press(item)
            exit(0)
        }
    }
    fail("not there: \(title)")
case ("press", let pid?, let title?):
    let app = AXUIElementCreateApplication(Int32(pid)!)
    press(wait(for: title) { elements(app, kAXWindowsAttribute).flatMap(all).first { texts($0).contains(title) } })
case ("reach", let pid?, let click): // Stop with the mouse, watching where the pointer is as a person does
    let button = wait(for: "Dừng") {
        elements(AXUIElementCreateApplication(Int32(pid)!), kAXWindowsAttribute).flatMap(all).first { texts($0).contains("Dừng") }
    }
    var corner = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(value(button, kAXPositionAttribute) as! AXValue, .cgPoint, &corner)
    AXValueGetValue(value(button, kAXSizeAttribute) as! AXValue, .cgSize, &size)
    let end = Date() + 5
    while Date() < end {
        let place = CGEvent(source: nil)?.location ?? .zero
        let way = CGVector(dx: corner.x + size.width / 2 - place.x, dy: corner.y + size.height / 2 - place.y)
        let far = hypot(way.dx, way.dy)
        if far < 4 {
            for kind in click == nil ? [] : [CGEventType.leftMouseDown, .leftMouseUp] {
                let event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: place, mouseButton: .left)
                event?.flags = .maskControl // as if the other side held that key
                event?.post(tap: .cghidEventTap)
            }
            exit(0)
        }
        let step = min(1, 12 / far)
        let next = CGPoint(x: place.x + way.dx * step, y: place.y + way.dy * step)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: next, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(10_000)
    }
    fail("the pointer does not get to Dừng")
case ("texts", let pid?, nil):
    print(elements(AXUIElementCreateApplication(Int32(pid)!), kAXWindowsAttribute).flatMap(all).flatMap(texts).joined(separator: "\n"))
case ("bar", let pid?, nil): // where the red bar is on the screen: x, y, width, height, then the size of the screen
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let bar = windows.first {
        $0[kCGWindowOwnerPID as String] as? Int == Int(pid) && $0[kCGWindowLayer as String] as? Int == NSWindow.Level.screenSaver.rawValue
    }
    guard let bounds = bar?[kCGWindowBounds as String] as! CFDictionary?, let place = CGRect(dictionaryRepresentation: bounds) else {
        print("gone")
        break
    }
    let screen = CGDisplayBounds(CGMainDisplayID())
    print([place.minX, place.minY, place.width, place.height, screen.width, screen.height].map { "\($0)" }.joined(separator: " "))
case ("pointer", nil, nil): // where it is, in points from the top left corner of the main screen
    let place = CGEvent(source: nil)?.location ?? .zero
    print(place.x, place.y)
case ("front", nil, nil): // which app is in front
    print(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")
case ("type", let text?, nil):
    type(text)
case ("password", let name, let word): // into the window of macOS, or Escape
    wait(for: "the window for the password") { passwordIsAsked ? true : nil }
    sleep(2) // it takes keys only a moment later
    if let name, let word {
        key(48, .maskShift) // the field for the name is before the one for the password
        type(name)
        key(48)
        type(word)
        key(36)
    } else {
        key(53)
    }
    wait(for: "the end of the window for the password") { passwordIsAsked ? nil : true }
case ("field", nil, nil):
    NSApplication.shared.setActivationPolicy(.regular) // before the first window
    Field().run()
default:
    fail("unknown command")
}
