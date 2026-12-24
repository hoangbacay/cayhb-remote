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

/// Looks again and again for up to five seconds.
func wait<T>(for what: String, _ look: () -> T?) -> T {
    for _ in 0..<100 {
        if let found = look() { return found }
        usleep(50_000)
    }
    fail("not there: \(what)")
}

func frame(_ element: AXUIElement) -> CGRect? {
    guard let place = value(element, kAXPositionAttribute), let size = value(element, kAXSizeAttribute) else { return nil }
    var frame = CGRect.zero
    AXValueGetValue(place as! AXValue, .cgPoint, &frame.origin)
    AXValueGetValue(size as! AXValue, .cgSize, &frame.size)
    return frame
}

func press(_ element: AXUIElement) { AXUIElementPerformAction(element, kAXPressAction as CFString) }

final class Field: NSObject, NSTextViewDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 40, y: 60, width: 420, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
    private let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
    private let patch = NSView(frame: NSRect(x: 0, y: 320, width: 420, height: 100))
    private let colors: [NSColor] = [(208, 32, 32), (32, 160, 32), (32, 64, 208), (128, 128, 128)]
        .map { NSColor(srgbRed: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255, alpha: 1) }

    func run() {
        window.title = "Ô nhận chữ"
        window.level = .floating
        window.contentView?.addSubview(text)
        window.contentView?.addSubview(patch)
        text.delegate = self
        text.font = .systemFont(ofSize: 14)
        for (i, color) in colors.enumerated() {
            let view = NSView(frame: NSRect(x: 105 * i, y: 0, width: 105, height: 100))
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

    private func say(_ message: [String: Any]) {
        FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    }
}

let arguments = CommandLine.arguments.dropFirst()
switch (arguments.first, arguments.dropFirst().first, arguments.dropFirst(2).first) {
case ("menu", let pid?, let title?):
    let app = AXUIElementCreateApplication(Int32(pid)!)
    AXUIElementSetMessagingTimeout(app, 1)
    let icon = wait(for: "icon in the menu bar") {
        (value(app, "AXExtrasMenuBar") as! AXUIElement?).flatMap { elements($0).first }
    }
    press(icon)
    press(wait(for: title) { all(icon).first { texts($0).contains(title) } })
case ("press", let pid?, let title?):
    let app = AXUIElementCreateApplication(Int32(pid)!)
    press(wait(for: title) { elements(app, kAXWindowsAttribute).flatMap(all).first { texts($0).contains(title) } })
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
case ("tree", let pid?, nil): // TEMP
    let app = AXUIElementCreateApplication(Int32(pid)!)
    for element in elements(app, kAXWindowsAttribute).flatMap(all).prefix(400) {
        print(value(element, kAXRoleAttribute) as? String ?? "?", frame(element).map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-", texts(element))
    }
case ("tap", let pid?, let title?): // with the pointer
    let app = AXUIElementCreateApplication(Int32(pid)!)
    let place = wait(for: title) { elements(app, kAXWindowsAttribute).flatMap(all).first { texts($0).contains(title) }.flatMap(frame) }
    for kind in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: CGPoint(x: place.midX, y: place.midY), mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(40_000)
    }
case ("type", let text?, nil):
    for unit in text.utf16 {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
            event?.keyboardSetUnicodeString(stringLength: 1, unicodeString: [unit])
            event?.post(tap: .cghidEventTap)
        }
        usleep(10_000)
    }
case ("field", nil, nil):
    NSApplication.shared.setActivationPolicy(.regular) // before the first window
    Field().run()
default:
    fail("unknown command")
}
