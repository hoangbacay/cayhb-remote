import Foundation
import XCTest
@testable import CayhbCore

/// Stands for the parts that touch the real Mac and notes what they were told.
private final class FakeMachine: Machine {
    private let lock = NSLock()
    private var notes: [String] = []
    var onType: (() -> Void)?
    var secret = false
    var listIsOpen = false
    private(set) var reachable = false // only read after settle

    private func note(_ s: String) { lock.lock(); notes.append(s); lock.unlock() }
    /// Everything since the last call.
    func take() -> [String] { lock.lock(); defer { notes = []; lock.unlock() }; return notes }

    func stayReachable(_ on: Bool) { reachable = on }
    func begin() { note("begin") }
    func end() { note("end") }
    func key(_ code: UInt16, down: Bool, flags: Flags) { note("\(down ? "+" : "-")\(code)\(flags.isEmpty ? "" : "/\(flags.rawValue)")") }
    func decoy() { note("decoy") }
    func type(_ units: [UInt16]) { note("'\(String(decoding: units, as: UTF16.self))'"); onType?() }
    func move(x: Double, y: Double, holding: Button?) { note("move \(x) \(y)\(holding.map { " \($0)" } ?? "")") }
    func button(_ button: Button, down: Bool, x: Double, y: Double, clicks: Int, flags: Flags) {
        note("\(down ? "+" : "-")\(button) \(x) \(y) x\(clicks)\(flags.isEmpty ? "" : "/\(flags.rawValue)")")
    }
    func scroll(x: Double, y: Double) { note("scroll \(x) \(y)") }
    func encode(kbps: Int) { note("\(kbps) kbps") }
    func keyFrame() { note("key frame") }
}

final class ControlTests: XCTestCase {
    private var machine = FakeMachine()
    private var sent: [Message] = []
    private var pictures: [VideoFrame] = []
    private var time = 100.0
    private var rested = 0.0
    private var onRest: (() -> Void)?
    private var control: Control!

    override func setUp() {
        machine = FakeMachine()
        sent = []
        pictures = []
        rested = 0
        onRest = nil
        let rest: (Double) -> Void = { [unowned self] in
            time += $0
            rested += $0
            onRest?()
        }
        control = Control(machine: machine, now: { [unowned self] in time }, rest: rest, send: { [unowned self] in sent.append($0) }, show: { [unowned self] in pictures.append($0); return true })
    }

    private func receive(_ messages: Message...) {
        for m in messages { control.receive(m) }
        control.settle()
    }
    private func input(_ inputs: Input...) {
        for i in inputs { control.receive(Message("input", input: i)) }
        control.settle()
    }
    /// Turns access on and lets a phone in.
    private func openSession() {
        control.turnOn()
        receive(Message("session", on: true, round: sent.last!.round!, name: "iPhone"))
        XCTAssertEqual(control.state, .controlled(by: "iPhone"))
        XCTAssertEqual(machine.take(), ["begin"])
        sent = []
    }

    func testNothingWorksWithoutASession() {
        let picture = VideoFrame(key: true, micros: 1, data: Data([1]))
        let everything: [Message] = [
            Message("input", input: Input(t: "text", s: "a")), Message("input", input: Input(t: "down", x: 0.1, y: 0.1)),
            Message("input", input: Input(t: "key", k: 36, down: true)), Message("input", input: Input(t: "erase", n: 3)),
            Message("bitrate", kbps: 4000), Message("keyframe"),
        ]
        for prepare in [{}, { self.control.turnOn() }, { self.receive(Message("session", on: true, round: 99, name: "x")) }] {
            prepare()
            for m in everything { receive(m) }
            control.picture(picture)
            XCTAssertEqual(machine.take(), [])
            XCTAssertTrue(pictures.isEmpty)
        }
        XCTAssertEqual(control.state, .waiting)
    }

    func testStopEndsEverythingAtOnce() {
        openSession()
        input(Input(t: "key", k: 0, f: 8, down: true), Input(t: "down", x: 0.5, y: 0.5))
        _ = machine.take()
        control.stop()
        XCTAssertEqual(control.state, .off)
        XCTAssertEqual(sent, [Message("access")])
        control.picture(VideoFrame(key: true, micros: 1, data: Data([1])))
        XCTAssertTrue(pictures.isEmpty)
        control.settle()
        XCTAssertEqual(machine.take(), ["-0/8", "-55", "-left 0.5 0.5 x1", "end"], "lets go of keys and buttons")
        input(Input(t: "text", s: "a"), Input(t: "reset"))
        receive(Message("session", round: 1), Message("session", on: true, round: 1, name: "iPhone"))
        XCTAssertEqual(machine.take(), [])
        XCTAssertEqual(control.state, .off)
    }

    func testQuittingCanWaitUntilEverythingIsUndone() {
        openSession()
        let done = expectation(description: "done")
        control.stop {
            XCTAssertEqual(self.machine.take(), ["end"])
            XCTAssertFalse(self.machine.reachable)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    /// Nobody gets into a sleeping Mac. But it sleeps as always when nobody may come.
    func testStaysReachableWhileAccessIsOn() {
        control.settle()
        XCTAssertFalse(machine.reachable)
        openSession()
        XCTAssertTrue(machine.reachable)
        receive(Message("session", round: 1))
        XCTAssertEqual(control.state, .waiting)
        XCTAssertTrue(machine.reachable, "the phone may come back")
        control.stop()
        control.settle()
        XCTAssertFalse(machine.reachable)
        control.turnOn()
        control.settle()
        XCTAssertTrue(machine.reachable)
        control.lost()
        control.settle()
        XCTAssertFalse(machine.reachable)
        for _ in 0..<100 {
            control.turnOn()
            control.stop()
        }
        control.settle()
        XCTAssertFalse(machine.reachable)
    }

    func testStopInTheMiddleOfALongText() {
        openSession()
        var count = 0
        machine.onType = { [unowned self] in
            count += 1
            if count == 3 { DispatchQueue.global().async { self.control.stop() } }
            Thread.sleep(forTimeInterval: 0.01)
        }
        input(Input(t: "text", s: String(repeating: "a", count: 500)))
        let typed = machine.take().filter { $0.hasPrefix("'a") }.count
        XCTAssertTrue((3...10).contains(typed), "\(typed) of 25 keystrokes")
        control.settle()
        XCTAssertEqual(control.state, .off)
    }

    /// Text that takes forty keystrokes.
    private let forty = Input(t: "text", s: String(repeating: String(repeating: "a", count: 19) + " ", count: 40))

    /// Whatever waits in a slow app still arrives after Stop.
    func testNoLongRowOfKeystrokesWaitsInASlowApp() {
        openSession()
        input(forty)
        XCTAssertEqual(rested, 0, accuracy: 0.001, "a few words go out at once")
        input(forty)
        XCTAssertEqual(rested, 0.4, accuracy: 0.001)
        time += 1
        input(forty)
        XCTAssertEqual(rested, 0.4, accuracy: 0.001, "the app has caught up")
        input(Input(t: "erase", n: 39))
        XCTAssertEqual(rested, 0.81, accuracy: 0.001)
        for _ in 0..<40 { input(Input(t: "key", k: 0, down: true)) }
        XCTAssertEqual(rested, 1.21, accuracy: 0.001)
        control.stop()
        input(forty, forty, Input(t: "erase", n: 39))
        XCTAssertEqual(rested, 1.21, accuracy: 0.001, "waits although nothing is typed any more")
    }

    /// macOS may still offer its passwords when the next field has the keyboard, and take the first text.
    func testADecoyGoesFirstAfterAPasswordField() {
        openSession()
        machine.secret = true
        machine.listIsOpen = true
        input(Input(t: "text", s: "a"))
        XCTAssertEqual(machine.take(), ["'a'"], "passwords come with real keys")
        machine.secret = false
        input(Input(t: "text", s: "b"), Input(t: "text", s: "c"))
        XCTAssertEqual(machine.take(), ["decoy", "'b'", "'c'"])

        machine.secret = true
        input(Input(t: "key", k: 48, down: true), Input(t: "key", k: 48))
        machine.secret = false
        input(Input(t: "erase", n: 1))
        XCTAssertEqual(machine.take(), ["+48", "-48", "decoy", "'\u{202F}'", "+51", "-51", "+51", "-51"])
    }

    func testOtherListsGetNothingButTheText() {
        openSession()
        machine.listIsOpen = true
        input(Input(t: "text", s: "a"))
        machine.listIsOpen = false
        machine.secret = true
        input(Input(t: "text", s: "b"))
        machine.secret = false
        input(Input(t: "text", s: "c"))
        XCTAssertEqual(machine.take(), ["'a'", "'b'", "'c'"])
    }

    func testStopWhileThePasswordsGoAway() {
        openSession()
        machine.secret = true
        input(Input(t: "down", x: 0.5, y: 0.5), Input(t: "up", x: 0.5, y: 0.5))
        _ = machine.take()
        machine.secret = false
        machine.listIsOpen = true
        onRest = { [unowned self] in if rested > 0.001 { control.stop() } }
        input(Input(t: "text", s: "a"))
        XCTAssertEqual(machine.take(), ["decoy", "end"])
    }

    func testStopBeforeThePasswordsGoAway() {
        openSession()
        input(forty)
        machine.secret = true
        input(Input(t: "move", x: 0.5, y: 0.5))
        _ = machine.take()
        machine.secret = false
        machine.listIsOpen = true
        onRest = { [unowned self] in control.stop() }
        input(Input(t: "text", s: "a"))
        XCTAssertEqual(machine.take(), ["end"])
    }

    /// Nothing is suggested in a password field, and macOS could take the character that is for that.
    func testErasesInAPasswordFieldWithRealKeysOnly() {
        openSession()
        machine.secret = true
        input(Input(t: "erase", n: 2))
        XCTAssertEqual(machine.take(), ["+51", "-51", "+51", "-51"])
    }

    func testStopWhileAKeystrokeWaits() {
        openSession()
        onRest = { [unowned self] in if rested > 0.001 { control.stop() } }
        input(forty, forty)
        XCTAssertEqual(machine.take().filter { $0.hasPrefix("'") }.count, 40)
    }

    func testSlowingDownDoesNotWaitForALongText() throws {
        openSession()
        machine.onType = { Thread.sleep(forTimeInterval: 0.01) }
        for _ in 0..<5 { control.receive(Message("input", input: Input(t: "text", s: String(repeating: "a", count: 400)))) }
        control.receive(Message("bitrate", kbps: 300))
        control.receive(Message("session", round: 1))
        control.settle()
        let done = machine.take()
        let keystrokes = done.indices.filter { done[$0].hasPrefix("'") }
        XCTAssertEqual(keystrokes.count, 100)
        XCTAssertLessThan(try XCTUnwrap(done.firstIndex(of: "300 kbps")), keystrokes[99])
        XCTAssertEqual(done.last, "end", "the phone said goodbye after the text, so the text comes first")
    }

    func testPicturesOnlyDuringTheSession() {
        openSession()
        let picture = VideoFrame(key: true, micros: 1, data: Data([1]))
        control.picture(picture)
        XCTAssertEqual(pictures, [picture])
        receive(Message("bitrate", kbps: 4000), Message("keyframe"), Message("bitrate"))
        XCTAssertEqual(machine.take(), ["4000 kbps", "key frame", "0 kbps"])
        receive(Message("session", round: 1))
        XCTAssertEqual(machine.take(), ["end"])
        control.picture(picture)
        XCTAssertEqual(pictures.count, 1)
        XCTAssertEqual(control.state, .waiting)
    }

    func testADroppedPictureAsksForAWholeOne() {
        control = Control(machine: machine, now: { 0 }, send: { [unowned self] in sent.append($0) }, show: { _ in false })
        openSession()
        control.picture(VideoFrame(key: false, micros: 1, data: Data([1])))
        XCTAssertEqual(machine.take(), ["key frame"])
    }

    func testTextAndErasing() {
        openSession()
        input(Input(t: "text", s: "Việt "))
        XCTAssertEqual(machine.take(), ["'Việt '"])
        // The empty character first makes an inline suggestion go away, which would take the first Delete.
        input(Input(t: "erase", n: 2))
        XCTAssertEqual(machine.take(), ["'\u{202f}'", "+51", "-51", "+51", "-51", "+51", "-51"])
    }

    /// macOS makes a full stop of two spaces and asks the app whether there is one already. An app
    /// that has not taken in "Huệ." yet would show it the one before.
    func testASpaceWaitsUntilTheAppHasTakenInTheWord() {
        openSession()
        input(Input(t: "text", s: "Nguyễn "), Input(t: "text", s: "Huệ."))
        XCTAssertEqual(rested, 0)
        input(Input(t: "text", s: " "))
        XCTAssertEqual(rested, 0.27, accuracy: 0.001)
        XCTAssertEqual(machine.take(), ["'Nguyễn '", "'Huệ.'", "' '"])
        time += 1
        input(Input(t: "text", s: " "), Input(t: "text", s: "Anh "))
        XCTAssertEqual(rested, 0.27, accuracy: 0.001, "the app has caught up")
        control.stop()
        input(Input(t: "text", s: " "))
        XCTAssertEqual(rested, 0.27, accuracy: 0.001, "waits although nothing is typed any more")
    }

    func testShortcutsHoldTheRealModifierKeys() {
        openSession()
        input(Input(t: "key", k: 48, f: 8, down: true), Input(t: "key", k: 48, f: 8))
        XCTAssertEqual(machine.take(), ["+55/8", "+48/8", "-48/8", "-55"])
        input(Input(t: "key", k: 123, f: 5, down: true), Input(t: "key", k: 123, f: 5))
        XCTAssertEqual(machine.take(), ["+56/1", "+58/5", "+123/85", "-123/85", "-58/1", "-56"]) // a keyboard adds 80 to its arrows
        for arrow in 123...126 {
            input(Input(t: "key", k: arrow, down: true), Input(t: "reset"))
            XCTAssertEqual(machine.take(), ["+\(arrow)/80", "-\(arrow)/80"])
        }
        input(Input(t: "key", k: 36, down: true), Input(t: "key", k: 36))
        XCTAssertEqual(machine.take(), ["+36", "-36"])
    }

    func testPointer() {
        openSession()
        input(Input(t: "move", x: 0.1, y: 0.2))
        XCTAssertEqual(machine.take(), ["move 0.1 0.2"])
        input(Input(t: "down", x: 0.1, y: 0.2), Input(t: "move", x: 0.3, y: 0.2), Input(t: "up", x: 0.4, y: 0.2))
        XCTAssertEqual(machine.take(), ["+left 0.1 0.2 x1", "move 0.3 0.2 left", "move 0.4 0.2 left", "-left 0.4 0.2 x1"])
        input(Input(t: "down", x: 0.5, y: 0.5, b: 1, f: 8), Input(t: "up", x: 0.5, y: 0.5, b: 1, f: 8))
        XCTAssertEqual(machine.take(), ["move 0.5 0.5", "+right 0.5 0.5 x1/8", "-right 0.5 0.5 x1/8"], "the pointer arrives before the click")
        input(Input(t: "up", x: 0.5, y: 0.5), Input(t: "wheel", x: 1, y: -20))
        XCTAssertEqual(machine.take(), ["scroll 1.0 -20.0"], "no button was held")
    }

    func testDoubleClick() {
        openSession()
        let click = [Input(t: "down", x: 0.5, y: 0.5), Input(t: "up", x: 0.5, y: 0.5)]
        func clicks(after seconds: Double, at x: Double = 0.5, button: Int = 0) -> [String] {
            time += seconds
            for var i in click { (i.x, i.b) = (x, button); input(i) }
            return machine.take().filter { $0.hasPrefix("+") }
        }
        XCTAssertEqual(clicks(after: 1), ["+left 0.5 0.5 x1"])
        XCTAssertEqual(clicks(after: 0.2), ["+left 0.5 0.5 x2"])
        XCTAssertEqual(clicks(after: 0.2), ["+left 0.5 0.5 x3"])
        XCTAssertEqual(clicks(after: 0.8), ["+left 0.5 0.5 x1"], "too late")
        XCTAssertEqual(clicks(after: 0.2, at: 0.6), ["+left 0.6 0.5 x1"], "too far")
        XCTAssertEqual(clicks(after: 0.2, at: 0.6, button: 1), ["+right 0.6 0.5 x1"], "another button")
    }

    func testResetLetsGo() {
        openSession()
        input(Input(t: "key", k: 0, f: 1, down: true), Input(t: "down", x: 0.5, y: 0.5, b: 1), Input(t: "reset"))
        XCTAssertEqual(machine.take(), ["+56/1", "+0/1", "move 0.5 0.5", "+right 0.5 0.5 x1", "-0/1", "-56", "-right 0.5 0.5 x1"])
        input(Input(t: "reset"))
        XCTAssertEqual(machine.take(), [])
    }

    func testInvalidInputIsIgnored() {
        openSession()
        input(Input(t: "text", s: "a\u{1b}[A"), Input(t: "key", k: 300, down: true), Input(t: "move", x: 7), Input(t: "run", s: "rm"))
        XCTAssertEqual(machine.take(), [])
    }

    func testTheSamePhoneComesBack() {
        openSession()
        receive(Message("session", round: 1), Message("session", on: true, round: 1, name: "iPhone"))
        XCTAssertEqual(machine.take(), ["end", "begin"])
        receive(Message("session", on: true, round: 1, name: "iPad"))
        XCTAssertEqual(machine.take(), ["end", "begin"], "a new one replaces the old one")
        XCTAssertEqual(control.state, .controlled(by: "iPad"))
    }

    func testAddingADevice() {
        control.addDevice()
        XCTAssertEqual(control.pairing, .none, "access is off")
        control.turnOn()
        control.addDevice()
        XCTAssertEqual(sent.last, Message("pair-open"))
        receive(Message("pair-code", code: "0123456789", seconds: 120))
        XCTAssertEqual(control.pairing, .code("0123456789", until: 220))
        receive(Message("pair-ask", id: "q1", name: "iPhone"))
        XCTAssertEqual(control.pairing, .ask(id: "q1", name: "iPhone", wrong: 0))
        control.answer(digits: "000000", keep: true)
        XCTAssertEqual(sent.last, Message("pair-answer", id: "q1", digits: "000000", allow: true, keep: true))
        receive(Message("pair-wrong", id: "q0"))
        XCTAssertEqual(control.pairing, .ask(id: "q1", name: "iPhone", wrong: 0), "about an older question")
        receive(Message("pair-wrong", id: "q1"))
        XCTAssertEqual(control.pairing, .ask(id: "q1", name: "iPhone", wrong: 1))
        receive(Message("pair-wrong", id: "q1"))
        XCTAssertEqual(control.pairing, .ask(id: "q1", name: "iPhone", wrong: 2), "the window has to notice")
        receive(Message("pair-done", id: "q0"))
        XCTAssertNotEqual(control.pairing, .none)
        control.refuse()
        XCTAssertEqual(sent.last, Message("pair-answer", id: "q1"))
        XCTAssertEqual(control.pairing, .none)
    }

    func testClosingTheWindowTakesTheCodeBack() {
        control.turnOn()
        control.addDevice()
        receive(Message("pair-code", code: "0123456789", seconds: 120))
        control.refuse()
        XCTAssertEqual(sent.last, Message("pair-close"))
        XCTAssertEqual(control.pairing, .none)
        control.addDevice()
        receive(Message("error", error: "full"))
        XCTAssertEqual(control.pairing, .failed("full"))
    }

    func testNobodyIsAddedDuringASession() {
        control.turnOn()
        control.addDevice()
        receive(Message("pair-ask", id: "q1", name: "iPhone"))
        receive(Message("session", on: true, round: 1, name: "iPhone"))
        XCTAssertEqual(control.pairing, .none, "the question is gone before the remote hands work")
        sent = []
        control.addDevice()
        control.answer(digits: "123456", keep: true)
        XCTAssertEqual(sent, [])
        receive(Message("pair-code", code: "0123456789", seconds: 120), Message("pair-ask", id: "q2", name: "x"))
        XCTAssertEqual(control.pairing, .none)
        XCTAssertEqual(sent, [Message("pair-close"), Message("pair-answer", id: "q2")])
    }

    func testRememberedDevices() {
        let phone = Device(id: "d1", name: "iPhone", added: 1, seen: 2)
        receive(Message("devices", devices: [phone]))
        XCTAssertEqual(control.devices, [phone])
        control.forget("d1")
        XCTAssertEqual(sent.last, Message("forget", id: "d1"))
        receive(Message("devices"))
        XCTAssertEqual(control.devices, [])
    }

    func testRemoteHandsCannotForgetDevices() {
        openSession()
        control.forget("d1")
        XCTAssertEqual(sent, [])
    }

    func testTheNetworkPartIsGone() {
        openSession()
        control.lost()
        control.settle()
        XCTAssertEqual(machine.take(), ["end"])
        XCTAssertEqual(control.state, .off)
        XCTAssertEqual(sent, [], "nobody to tell")
    }
}
