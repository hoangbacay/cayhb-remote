import Foundation
import IOKit.pwr_mgt

/// Keeps this Mac awake, from begin to end and never otherwise.
final class Awake {
    private static let reason = "cayhb remote: đang được điều khiển từ xa" as CFString
    private var assertion: IOPMAssertionID?

    func begin() {
        var new = IOPMAssertionID(0)
        // Also turns the display on, if it was off.
        IOPMAssertionDeclareUserActivity(Self.reason, kIOPMUserActiveRemote, &new)
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), Self.reason, &new)
        if status == kIOReturnSuccess { assertion = new }
    }

    func end() {
        if let assertion { IOPMAssertionRelease(assertion) }
        assertion = nil
    }
}
