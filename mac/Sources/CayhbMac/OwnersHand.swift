import CoreGraphics
import Foundation

/// Notices from begin to end when somebody uses the mouse or the trackpad of this Mac itself. Sees
/// what goes to the windows of this app as well. Only for the main thread.
final class OwnersHand {
    private static let kinds: [CGEventType] = [
        .mouseMoved, .leftMouseDown, .leftMouseDragged, .rightMouseDown, .rightMouseDragged, .otherMouseDown, .otherMouseDragged, .scrollWheel,
    ]
    private static let every = 0.1

    var seen: () -> Void = {}
    private var tap: CFMachPort?
    private var told = 0.0

    /// Needs the same permission as clicking.
    func begin() {
        end()
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: Self.kinds.reduce(0) { $0 | 1 << $1.rawValue },
            callback: { _, kind, event, me in
                if let me { Unmanaged<OwnersHand>.fromOpaque(me).takeUnretainedValue().look(kind, event) }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes) // also while a menu is open
    }

    func end() {
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
    }

    private func look(_ kind: CGEventType, _ event: CGEvent) {
        if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput { // the main thread was busy
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard !Injected.made(event), now >= told + Self.every else { return }
        told = now
        seen()
    }
}
