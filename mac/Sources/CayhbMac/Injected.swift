import CayhbCore
import CoreGraphics

/// Keystrokes and clicks that come from the phone.
public enum Injected {
    /// Marks them, so that this app can tell them from the owner's own.
    private static let mark: Int64 = 0x63_6179_6862

    public static func made(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == mark
    }

    static func source() -> CGEventSource? {
        let source = CGEventSource(stateID: .privateState)
        source?.userData = mark
        // Otherwise the owner's mouse and keyboard would be dead while the phone moves the pointer.
        source?.localEventsSuppressionInterval = 0
        for state in [CGEventSuppressionState.eventSuppressionStateSuppressionInterval, .eventSuppressionStateRemoteMouseDrag] {
            source?.setLocalEventsFilterDuringSuppressionState(
                [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: state)
        }
        return source
    }

    static func post(_ event: CGEvent?) {
        event?.post(tap: .cghidEventTap)
    }
}

extension CGEventFlags {
    init(_ flags: Flags) { self.init(rawValue: UInt64(flags.rawValue) << 17) }
}
