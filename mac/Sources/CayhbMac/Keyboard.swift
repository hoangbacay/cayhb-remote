import CayhbCore
import CoreGraphics

final class Keyboard {
    // Vietnamese input methods watch the key codes. They leave text alone that comes with the space bar's.
    private static let space: CGKeyCode = 49

    private let source = Injected.source()

    func key(_ code: UInt16, down: Bool, flags: Flags) {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        // The system itself marks arrows and the like, and some shortcuts need that.
        let own = event?.flags.intersection([.maskNumericPad, .maskSecondaryFn]) ?? []
        event?.flags = own.union(CGEventFlags(flags))
        Injected.post(event)
    }

    /// One keystroke that carries this text, whatever the layout.
    func type(_ units: [UInt16]) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: Self.space, keyDown: down)
            event?.flags = []
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            Injected.post(event)
        }
    }
}
