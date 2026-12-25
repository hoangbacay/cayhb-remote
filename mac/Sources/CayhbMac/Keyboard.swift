import CayhbCore
import CoreGraphics
import Foundation

final class Keyboard {
    // Vietnamese input methods watch the key codes. They leave text alone that comes with the space bar's.
    private static let space: CGKeyCode = 49
    // They leave this one alone too, but Chrome tells a web page about it.
    private static let backslash: CGKeyCode = 42

    private let source = Injected.source()

    func key(_ code: UInt16, down: Bool, flags: Flags) {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        event?.flags = CGEventFlags(flags) // a new event still has some of the key before
        Injected.post(event)
    }

    /// Whether a menu or a list of suggestions is open, in any app.
    static var listIsOpen: Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return windows.contains { $0[kCGWindowLayer] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow)) }
    }

    /// One keystroke that carries this text, whatever the layout.
    func type(_ units: [UInt16]) {
        // The space bar chooses from a list. macOS offers its passwords in one below a password field,
        // and would open them instead of taking the text.
        var code = Self.listIsOpen ? Self.backslash : Self.space
        if let temp = ProcessInfo.processInfo.environment["CAYHB_TEMP_CODE"].flatMap(CGKeyCode.init) { code = temp } // TEMP
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = []
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            Injected.post(event)
        }
    }
}
