import Foundation
import XCTest
@testable import CayhbCore

final class LockTests: XCTestCase {
    func testClosedUntilASessionOfThisRound() {
        let lock = Lock()
        XCTAssertFalse(lock.controlling)
        XCTAssertFalse(lock.session(round: 0, on: true), "off")
        XCTAssertFalse(lock.session(round: 1, on: true), "off")

        let first = lock.turnOn()
        XCTAssertFalse(lock.controlling, "on, but nobody is in")
        XCTAssertFalse(lock.act { XCTFail("acted without a session") })
        XCTAssertFalse(lock.session(round: first + 1, on: true), "a round that never was")
        XCTAssertTrue(lock.session(round: first, on: true))
        XCTAssertTrue(lock.controlling)

        lock.turnOff()
        XCTAssertFalse(lock.controlling)
        XCTAssertFalse(lock.session(round: first, on: true), "stopped")

        let second = lock.turnOn()
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(lock.controlling, "turning on again does not bring the session back")
        XCTAssertFalse(lock.session(round: first, on: true), "a sign-in from before Stop")
        XCTAssertTrue(lock.session(round: second, on: true))
        XCTAssertFalse(lock.session(round: first, on: false), "an old goodbye")
        XCTAssertTrue(lock.controlling)
        XCTAssertTrue(lock.session(round: second, on: false))
        XCTAssertFalse(lock.controlling)

        XCTAssertTrue(lock.session(round: second, on: true))
        _ = lock.turnOn()
        XCTAssertFalse(lock.controlling, "a new round starts empty")
    }

    func testStopWaitsForWhatIsGoingOn() {
        let lock = Lock()
        XCTAssertTrue(lock.session(round: lock.turnOn(), on: true))
        let inside = DispatchSemaphore(value: 0)
        let finished = Shared(false)
        DispatchQueue.global().async {
            lock.act {
                inside.signal()
                Thread.sleep(forTimeInterval: 0.05)
                finished.change { $0 = true }
            }
        }
        inside.wait()
        lock.turnOff()
        XCTAssertTrue(finished.value, "something still went on after Stop")
        XCTAssertFalse(lock.act { XCTFail("acted after Stop") })
    }

    func testNobodyWaitsBehindALongText() {
        let lock = Lock()
        XCTAssertTrue(lock.session(round: lock.turnOn(), on: true))
        let typing = DispatchGroup()
        DispatchQueue.global().async(group: typing) { while lock.act({ Thread.sleep(forTimeInterval: 0.01) }) {} }
        Thread.sleep(forTimeInterval: 0.05)
        func seconds(_ body: () -> Void) -> Double {
            let start = Date()
            body()
            return Date().timeIntervalSince(start)
        }
        for _ in 0..<5 { XCTAssertLessThan(seconds { _ = lock.controlling }, 0.1, "the menu hangs") }
        XCTAssertLessThan(seconds { lock.turnOff() }, 0.1, "Stop hangs")
        typing.wait()
    }
}

/// A value for several threads.
final class Shared<T> {
    private let lock = NSLock()
    private var held: T
    init(_ value: T) { held = value }
    var value: T { lock.lock(); defer { lock.unlock() }; return held }
    func change(_ body: (inout T) -> Void) { lock.lock(); defer { lock.unlock() }; body(&held) }
}
