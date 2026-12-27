import Foundation

/// The last lock. No picture leaves this Mac and nothing is typed or clicked unless it is open.
/// Control opens it for whoever may come in, but only in the round that the owner turned on last,
/// and Stop closes it before anything else happens.
public final class Lock {
    private let lock = NSLock()
    // A long text takes the lock again and again, and NSLock does not serve in order. act has to
    // pass this door first, so whoever holds it goes next.
    private let door = NSLock()

    private var round: UInt64 = 0
    private var on = false
    private var open = false

    public init() {}

    /// Allows sessions again and returns the number of the new round.
    public func turnOn() -> UInt64 {
        next {
            round += 1
            (on, open) = (true, false)
            return round
        }
    }

    /// Once this returns, nothing that act runs is still going on or will start.
    public func turnOff() {
        next { (on, open) = (false, false) }
    }

    /// A session started or ended. Returns false if it does not belong to this round.
    public func session(round: UInt64, on opens: Bool) -> Bool {
        next {
            guard on, round == self.round else { return false }
            open = opens
            return true
        }
    }

    /// Does something for the phone, if it is in control. It must be short, because Stop waits for it.
    @discardableResult
    public func act(_ body: () -> Void) -> Bool {
        door.lock()
        door.unlock()
        lock.lock()
        defer { lock.unlock() }
        guard open else { return false }
        body()
        return true
    }

    public var controlling: Bool { next { open } }
    /// The number of this round. nil while nobody may come in.
    var turn: UInt64? { next { on ? round : nil } }

    private func next<T>(_ body: () -> T) -> T {
        door.lock()
        lock.lock()
        defer {
            lock.unlock()
            door.unlock()
        }
        return body()
    }
}
