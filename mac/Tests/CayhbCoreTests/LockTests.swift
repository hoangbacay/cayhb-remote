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
    }

    func testNothingHappensOnceTurnOffReturned() {
        let lock = Lock()
        for _ in 0..<200 {
            XCTAssertTrue(lock.session(round: lock.turnOn(), on: true))
            let stopped = Flag()
            let done = DispatchGroup()
            for _ in 0..<4 {
                DispatchQueue.global().async(group: done) {
                    while lock.act({ if stopped.value { XCTFail("acted after Stop") } }) {}
                }
            }
            lock.turnOff()
            stopped.value = true
            done.wait()
        }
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

/// A flag for several threads.
final class Flag {
    private let lock = NSLock()
    private var set = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return set }
        set { lock.lock(); defer { lock.unlock() }; set = newValue }
    }
}
