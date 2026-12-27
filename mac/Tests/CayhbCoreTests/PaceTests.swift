import XCTest
@testable import CayhbCore

final class PaceTests: XCTestCase {
    private var pace = Pace()
    private var now = 100.0
    private var seen: [Int] = [] // the rate after each second

    override func setUp() {
        (pace, now, seen) = (Pace(), 100, [])
        pace.network(kbps: 8000)
    }

    /// Something moves on the screen for so many seconds, and the encoder needs so long for a picture.
    /// Every so many pictures there is no room for one.
    private func move(_ seconds: Double, took: Double = 0.006, lateEvery: Int = .max, most: Int = 60, hot: Bool = false) {
        for i in 0..<Int(seconds.rounded(.up)) {
            let end = now + min(1, seconds - Double(i))
            var count = 0
            while now < end {
                count += 1
                pace.came(now, hot: hot)
                if count % lateEvery == 0 { pace.late(now) } else { pace.done(now + took, took: took) }
                now += 1 / Double(min(pace.rate, most))
            }
            seen.append(pace.rate)
        }
    }

    func testGoesFastWhileSomethingMoves() {
        move(0.9)
        XCTAssertEqual(pace.rate, 30, "it has to see a whole second first")
        move(0.3)
        XCTAssertEqual(pace.rate, 60)
        move(100)
        XCTAssertEqual(Set(seen.dropFirst()), [60])
    }

    func testStaysSlowWhereItWouldNotKeepUp() {
        move(60, took: 0.02)
        XCTAssertEqual(Set(seen), [30], "the encoder is too slow")
        setUp()
        move(60, lateEvery: 25)
        XCTAssertEqual(Set(seen), [30], "there is no room for some already")
        setUp()
        move(60, hot: true)
        XCTAssertEqual(Set(seen), [30], "it is hot")
        setUp()
        pace.network(kbps: 2500)
        move(60)
        XCTAssertEqual(Set(seen), [30], "the network is slow")
        setUp()
        move(60, most: 12)
        XCTAssertEqual(Set(seen), [30], "little moves")
    }

    func testComesBackAtOnce() {
        for (why, trouble) in [
            ("no room", { self.move(1, lateEvery: 8) }), ("slow", { self.move(1, took: 0.03) }), ("hot", { self.move(1, hot: true) }),
            ("network", { self.pace.network(kbps: 1500); self.move(1) }),
        ] {
            setUp()
            move(5)
            XCTAssertEqual(pace.rate, 60)
            trouble()
            XCTAssertEqual(pace.rate, 30, why)
        }
    }

    func testAHiccupIsNoTrouble() {
        move(5)
        for _ in 0..<20 {
            pace.late(now)
            move(1)
        }
        XCTAssertEqual(Set(seen.dropFirst()), [60])
        pace.network(kbps: 2500) // enough to go on, not to start
        move(5)
        XCTAssertEqual(pace.rate, 60)
    }

    /// A Mac that never keeps up is asked less and less often.
    func testTriesAgainLessAndLessOften() {
        var tries: [Double] = []
        while now < 2000 {
            let before = pace.rate
            pace.came(now, hot: false)
            let took = pace.rate == 60 ? 0.04 : 0.01
            pace.done(now, took: took)
            if pace.rate == 60, before == 30 { tries.append(now) }
            now += 1 / Double(pace.rate)
        }
        let gaps = zip(tries, tries.dropFirst()).map { $1 - $0 }
        XCTAssertGreaterThan(gaps.count, 8)
        for (i, gap) in gaps.enumerated() { XCTAssertEqual(gap, min(5 * Double(1 << i), 120), accuracy: 2.5) }
    }

    /// No part of an old Mac says that it is late, but fewer pictures come than before.
    func testGoesBackWhereItGainsNothing() {
        for most in [22, 28, 32] {
            setUp()
            move(4, most: most)
            XCTAssertEqual(pace.rate, 30, "it had only \(most) a second")
            move(596, most: most)
            XCTAssertLessThan(seen.filter { $0 == 60 }.count, 25, "it keeps trying")
        }
    }

    func testAScrollThatEndsSaysNothing() {
        for _ in 0..<30 {
            move(2.4)
            move(1.1, most: 20)
            now += 4
        }
        XCTAssertEqual(Set(seen.dropFirst(2)), [60])
    }

    func testForgetsOldTrouble() {
        for _ in 0..<4 {
            move(1, took: 0.04)
            move(45) // comes back after at most 40, then all is well for a while
        }
        move(60)
        XCTAssertEqual(pace.rate, 60)
        move(1, took: 0.04)
        XCTAssertEqual(pace.rate, 30)
        move(8)
        XCTAssertEqual(pace.rate, 60, "it was fine for long, so it need not wait long")
    }

    func testAStillScreenChangesNothing() {
        move(5)
        now += 600
        pace.came(now, hot: false)
        pace.done(now, took: 0.006)
        XCTAssertEqual(pace.rate, 60)
        setUp()
        for _ in 0..<100 { // half a second of something every ten seconds
            for _ in 0..<15 {
                pace.came(now, hot: false)
                pace.done(now, took: 0.006)
                now += 1 / 30.0
            }
            now += 9.5
        }
        XCTAssertEqual(pace.rate, 30)
    }
}
