import Foundation
import IOKit.pwr_mgt

/// Keeps this Mac from going to sleep.
final class Awake {
    private var reachable: IOPMAssertionID?
    private var controlled: IOPMAssertionID?

    /// So that a phone can come. The display may still turn off. The system ignores this on battery:
    /// better asleep than empty.
    func stayReachable(_ on: Bool) {
        if on, reachable == nil {
            reachable = Self.assert(kIOPMAssertionTypePreventSystemSleep, "cayhb remote: đang chờ thiết bị từ xa")
        } else if !on {
            Self.release(&reachable)
        }
    }

    /// The display stays on too, from begin to end and never otherwise.
    func begin() {
        let reason = "cayhb remote: đang được điều khiển từ xa"
        // Also turns the display on, if it was off.
        var once = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity(reason as CFString, kIOPMUserActiveRemote, &once)
        controlled = Self.assert(kIOPMAssertionTypePreventUserIdleDisplaySleep, reason)
    }

    func end() { Self.release(&controlled) }

    private static func assert(_ kind: String, _ reason: String) -> IOPMAssertionID? {
        var new = IOPMAssertionID(0)
        let status = IOPMAssertionCreateWithName(kind as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &new)
        return status == kIOReturnSuccess ? new : nil
    }

    private static func release(_ assertion: inout IOPMAssertionID?) {
        if let assertion { IOPMAssertionRelease(assertion) }
        assertion = nil
    }
}
