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
    var selected: Int?
    var onSelected: (() -> Void)?
    var selection: Int? { onSelected?(); return selected }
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

/// Stands for the window in which macOS asks for the password, and for the list behind it.
private final class FakeVault: Vault {
    private(set) var questions: [String] = []
    private(set) var kept: [[Device]] = []
    private(set) var open = 0 // permits that nobody has dropped yet
    var works = true
    private var then: ((Permit?) -> Void)?

    func unlock(_ reason: String, then: @escaping (Permit?) -> Void) {
        questions.append(reason)
        self.then = then
    }
    func password(right: Bool) {
        if right { open += 1 }
        then?(right ? Opened(vault: self) : nil)
        then = nil
    }

    private struct Opened: Permit {
        let vault: FakeVault
        func keep(_ devices: [Device]) -> Bool {
            if vault.works { vault.kept.append(devices) }
            return vault.works
        }
        func drop() { vault.open -= 1 }
    }
}

private func device(_ id: String, _ name: String) -> Device {
    Device(id: id, name: name, keyId: Data([1]), key: Data(id.utf8), cookieHash: Data(count: 32), added: 1)
}

/// What the key of a device answers. The signature that fits is the key itself here.
private func proof(_ question: Data, key: String = "d1", type: String = "webauthn.get", flags: UInt8 = 5) -> Proof {
    let text = question.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    return Proof(
        clientData: Data(#"{"type":"\#(type)","challenge":"\#(text)","origin":"http://localhost:8787"}"#.utf8),
        authData: Data(count: 32) + [flags, 0, 0, 0, 0], signature: Data(key.utf8))
}

final class ControlTests: XCTestCase {
    private var machine = FakeMachine()
    private var vault = FakeVault()
    private var sent: [Message] = []
    private var round: UInt64 = 0 // the last one
    private var question = Data() // the last one too
    private var pictures: [VideoFrame] = []
    private var time = 100.0
    private var rested = 0.0
    private var onRest: (() -> Void)?
    private var control: Control!

    override func setUp() {
        machine = FakeMachine()
        vault = FakeVault()
        sent = []
        pictures = []
        rested = 0
        onRest = nil
        let rest: (Double) -> Void = { [unowned self] in
            time += $0
            rested += $0
            onRest?()
        }
        control = Control(machine: machine, vault: vault, signed: { $0.signature == $1 }, now: { [unowned self] in time }, rest: rest, send: { [unowned self] in note($0) }, show: { [unowned self] in pictures.append($0); return true })
    }

    private func note(_ m: Message) {
        sent.append(m)
        round = m.round ?? round
        question = m.challenge ?? question
    }
    private func receive(_ messages: Message...) {
        for m in messages { control.receive(m) }
        control.settle()
    }
    private func input(_ inputs: Input...) {
        for i in inputs { control.receive(Message("input", input: i)) }
        control.settle()
    }
    /// A remembered device has signed in.
    private func comes(_ id: String = "d1") -> Message {
        Message("session", on: true, round: round, id: id, name: "x", proof: proof(question, key: id))
    }
    /// Turns access on and lets a phone in.
    private func openSession() {
        control.start(devices: [device("d1", "iPhone"), device("d2", "iPad")])
        control.turnOn()
        receive(comes())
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
        for prepare in [{}, { self.control.turnOn() }, { self.receive(self.comes()) }] {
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
        receive(Message("session", round: 1), comes())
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
        XCTAssertEqual(machine.take(), ["+48", "-48", "decoy", "+51", "-51"])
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
        control = Control(machine: machine, vault: vault, signed: { _, _ in true }, now: { 0 }, send: { [unowned self] in note($0) }, show: { _ in false })
        openSession()
        control.picture(VideoFrame(key: false, micros: 1, data: Data([1])))
        XCTAssertEqual(machine.take(), ["key frame"])
    }

    func testTextAndErasing() {
        openSession()
        input(Input(t: "text", s: "Việt "))
        XCTAssertEqual(machine.take(), ["'Việt '"])
        machine.selected = 0
        input(Input(t: "erase", n: 2))
        XCTAssertEqual(machine.take(), ["+51", "-51", "+51", "-51"])
        // A suggestion behind the caret is selected and takes the first Delete.
        machine.selected = 14
        input(Input(t: "erase", n: 1))
        XCTAssertEqual(machine.take(), ["+51", "-51", "+51", "-51"])
    }

    /// Chrome says nothing about its pages. An empty character makes a suggestion go away there, but
    /// a field for a number or a code does not take it, and one Delete too many would follow.
    func testErasingWhereTheAppDoesNotSay() {
        openSession()
        let one = ["+51", "-51"], emptied = ["'\u{202F}'", "+51", "-51", "+51", "-51"]
        input(Input(t: "erase", n: 1))
        XCTAssertEqual(machine.take(), one, "nobody knows what this field takes")
        input(Input(t: "text", s: "+84 912"), Input(t: "erase", n: 1))
        XCTAssertEqual(machine.take(), ["'+84 912'"] + one)
        input(Input(t: "text", s: "thờ"), Input(t: "text", s: " 12"), Input(t: "erase", n: 1))
        XCTAssertEqual(machine.take(), ["'thờ'", "' 12'"] + emptied)
        for next in [[Input(t: "key", k: 48, down: true), Input(t: "key", k: 48)], [Input(t: "down", x: 0.5, y: 0.5), Input(t: "up", x: 0.5, y: 0.5)]] {
            input(Input(t: "text", s: "a"))
            for i in next { input(i) }
            _ = machine.take()
            input(Input(t: "erase", n: 1))
            XCTAssertEqual(machine.take(), one, "this may be another field")
        }
    }

    /// What the app says about its selection may still be from before the last word.
    func testErasingAsksAgainWhenTheAppHasTakenInTheText() {
        openSession()
        machine.selected = 0
        onRest = { [unowned self] in machine.selected = 3 }
        input(Input(t: "text", s: "th"), Input(t: "erase", n: 1))
        XCTAssertEqual(rested, 0.26, accuracy: 0.001)
        XCTAssertEqual(machine.take(), ["'th'", "+51", "-51", "+51", "-51"])
        for _ in 0..<5 { input(Input(t: "erase", n: 1)) }
        XCTAssertEqual(rested, 0.26, accuracy: 0.001, "a held Backspace gets slow")
        machine.selected = nil
        input(Input(t: "text", s: "th"), Input(t: "erase", n: 1))
        XCTAssertEqual(rested, 0.26, accuracy: 0.001, "waits for an app that says nothing")
    }

    func testStopWhileTheAppSaysWhatIsSelected() {
        openSession()
        machine.onSelected = { [unowned self] in control.stop() }
        input(Input(t: "erase", n: 1))
        XCTAssertEqual(machine.take(), ["end"])
        machine.onSelected = { XCTFail("asks although nobody controls this Mac") }
        input(Input(t: "erase", n: 1))
    }

    /// Whoever sits at this Mac must reach Stop, whatever comes from the other side.
    func testTheOwnersHandGoesFirst() {
        openSession()
        input(Input(t: "down", x: 0.5, y: 0.5))
        XCTAssertEqual(machine.take(), ["move 0.5 0.5", "+left 0.5 0.5 x1"])
        ownerPoints()
        XCTAssertEqual(machine.take(), ["-left 0.5 0.5 x1"])
        input(
            Input(t: "move", x: 0.1, y: 0.1), Input(t: "up", x: 0.1, y: 0.1), Input(t: "wheel", x: 0, y: 5),
            Input(t: "down", x: 0.1, y: 0.1), Input(t: "up", x: 0.1, y: 0.1))
        XCTAssertEqual(machine.take(), [])
        input(Input(t: "text", s: "a"), Input(t: "key", k: 36, down: true), Input(t: "key", k: 36))
        XCTAssertEqual(machine.take(), ["'a'", "+36", "-36"], "nothing that somebody types gets lost")
        time += 1.9
        ownerPoints()
        time += 1.9
        input(Input(t: "move", x: 0.1, y: 0.1))
        XCTAssertEqual(machine.take(), [])
        time += 0.2
        input(Input(t: "move", x: 0.2, y: 0.2))
        XCTAssertEqual(machine.take(), ["move 0.2 0.2"])
        ownerPoints()
        time += 2.1
        input(Input(t: "down", x: 0.2, y: 0.2))
        XCTAssertEqual(machine.take(), ["move 0.2 0.2", "+left 0.2 0.2 x1"], "the pointer may be somewhere else now")
    }

    /// Also while a long text is on its way, with movements behind it.
    func testTheOwnersHandDoesNotWaitForAText() {
        openSession()
        input(Input(t: "down", x: 0.5, y: 0.5))
        _ = machine.take()
        onRest = { [unowned self] in if rested > 0.001 { control.ownerPoints() } }
        input(forty, forty, Input(t: "move", x: 0.1, y: 0.1), forty)
        let done = machine.take()
        XCTAssertEqual(done.filter { $0.hasPrefix("'") }.count, 120)
        XCTAssertFalse(done.contains("move 0.1 0.1"))
        XCTAssertEqual(done.firstIndex(of: "-left 0.5 0.5 x1"), 80, "held on until all of the text was there")
    }

    private func ownerPoints() {
        control.ownerPoints()
        control.settle()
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
        receive(Message("session", round: 1), comes())
        XCTAssertEqual(machine.take(), ["end", "begin"])
        receive(comes("d2"))
        XCTAssertEqual(machine.take(), ["end", "begin"], "a new one replaces the old one")
        XCTAssertEqual(control.state, .controlled(by: "iPad"))
    }

    private func password(right: Bool = true) {
        vault.password(right: right)
        control.settle()
    }
    /// A phone knew the code and waits for the owner.
    private func phoneAsks(_ id: String = "q1", _ name: String = "iPhone") {
        if control.state == .off { control.turnOn() }
        control.addDevice()
        receive(Message("pair-ask", id: id, name: name))
        sent = []
    }
    /// The owner has allowed that it is remembered, and it is making its key.
    private func phoneMakesAKey() {
        phoneAsks()
        control.answer(digits: "123456", keep: true)
        password()
        receive(Message("pair-done", id: "q1", allow: true))
        sent = []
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
        sent = []
        control.answer(digits: "000000", keep: true)
        control.settle()
        XCTAssertEqual(control.pairing, .password(id: "q1", name: "iPhone"))
        XCTAssertEqual(sent, [], "nobody comes in before the password")
        password()
        XCTAssertEqual(sent, [Message("pair-answer", id: "q1", digits: "000000", allow: true, keep: true)])
        receive(Message("pair-wrong", id: "q0"))
        XCTAssertEqual(control.pairing, .ask(id: "q1", name: "iPhone", wrong: 0), "about an older question")
        receive(Message("pair-wrong", id: "q1"))
        XCTAssertEqual(control.pairing, .ask(id: "q1", name: "iPhone", wrong: 1))
        control.answer(digits: "000001", keep: true)
        XCTAssertEqual(sent.last?.digits, "000001", "the password was right already")
        receive(Message("pair-wrong", id: "q1"))
        XCTAssertEqual(control.pairing, .ask(id: "q1", name: "iPhone", wrong: 2), "the window has to notice")
        control.answer(digits: "123456", keep: true)
        receive(Message("pair-done", id: "q0"))
        XCTAssertNotEqual(control.pairing, .none)
        receive(Message("pair-done", id: "q1", allow: true))
        XCTAssertEqual(control.pairing, .none)
        XCTAssertEqual(vault.kept, [], "it has no key yet")
        sent = []
        receive(Message("pair-key", id: "q1", device: device("d1", "iPhone")))
        XCTAssertEqual(vault.kept, [[device("d1", "iPhone")]])
        XCTAssertEqual(sent, [Message("devices", devices: vault.kept[0]), Message("pair-kept", id: "q1", allow: true)])
        XCTAssertEqual(control.devices, vault.kept[0])
        XCTAssertEqual(vault.questions, ["Nhập mật khẩu máy này để nhớ “iPhone”."])
        XCTAssertEqual(vault.open, 0)
    }

    func testAllowingOnceNeedsThePasswordToo() {
        phoneAsks()
        control.answer(digits: "123456", keep: false)
        XCTAssertEqual(vault.questions, ["Nhập mật khẩu máy này để cho “iPhone” vào một lần."])
        password()
        XCTAssertEqual(sent, [Message("pair-answer", id: "q1", digits: "123456", allow: true, keep: false)])
        XCTAssertEqual(vault.open, 1)
        receive(Message("pair-wrong", id: "q1"))
        control.answer(digits: "123456", keep: true)
        XCTAssertEqual(vault.questions.count, 2, "the password was for less")
        password(right: false)
        XCTAssertEqual(sent.count, 1)
        control.answer(digits: "123456", keep: false)
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(vault.questions.count, 2, "but still for this")
        receive(Message("pair-done", id: "q1"))
        XCTAssertEqual(vault.open, 0)
        receive(Message("pair-key", id: "q1", device: device("d1", "iPhone")))
        XCTAssertEqual(vault.kept, [])
    }

    func testWithoutThePasswordTheQuestionStays() {
        phoneAsks()
        receive(Message("pair-wrong", id: "q1"))
        control.answer(digits: "123456", keep: true)
        control.answer(digits: "123456", keep: true) // a second click
        XCTAssertEqual(vault.questions.count, 1)
        password(right: false)
        XCTAssertEqual(control.pairing, .ask(id: "q1", name: "iPhone", wrong: 1))
        XCTAssertEqual(sent, [])
        control.refuse()
        XCTAssertEqual(sent, [Message("pair-answer", id: "q1")])
        XCTAssertEqual(control.pairing, .none)
    }

    /// The window of macOS stays open whatever happens meanwhile.
    func testAPasswordThatComesTooLateLetsNobodyIn() {
        let meanwhile: [() -> Void] = [
            { self.control.stop() },
            { self.control.stop(); self.control.turnOn() },
            { self.control.lost() },
            { self.control.refuse() },
            { self.receive(Message("pair-done", id: "q1")) },
            { self.receive(Message("pair-ask", id: "q2", name: "iPhone")) },
            { self.receive(self.comes()) },
            { self.receive(Message("session", on: true, round: self.round, name: "x")) },
        ]
        for (i, happens) in meanwhile.enumerated() {
            setUp()
            control.start(devices: [device("d1", "iPad")])
            phoneAsks()
            control.answer(digits: "123456", keep: true)
            happens()
            password()
            XCTAssertFalse(sent.contains { $0.t == "pair-answer" && $0.allow == true }, "\(i)")
            XCTAssertEqual(vault.open, 0, "\(i)")
            if case .password = control.pairing { XCTFail("\(i): the window waits for ever") }
        }
    }

    func testRemembersOnlyWhatTheOwnerAllowed() {
        let phone = device("d1", "iPhone")
        var broken = phone, strange = phone
        broken.cookieHash = Data([1])
        strange.name = "khác"
        let cases: [(String, () -> Void, Message)] = [
            ("no question", { self.control.turnOn() }, Message("pair-key", id: "q1", device: phone)),
            ("no answer", { self.phoneAsks() }, Message("pair-key", id: "q1", device: phone)),
            ("another question", phoneMakesAKey, Message("pair-key", id: "q2", device: phone)),
            ("another name", phoneMakesAKey, Message("pair-key", id: "q1", device: strange)),
            ("no key", phoneMakesAKey, Message("pair-key", id: "q1")),
            ("half a device", phoneMakesAKey, Message("pair-key", id: "q1", device: broken)),
            ("too late", { self.phoneMakesAKey(); self.time += 200 }, Message("pair-key", id: "q1", device: phone)),
            ("given up", { self.phoneMakesAKey(); self.receive(Message("pair-done", id: "q1")) }, Message("pair-key", id: "q1", device: phone)),
            ("stopped", { self.phoneMakesAKey(); self.control.stop() }, Message("pair-key", id: "q1", device: phone)),
            ("on again", { self.phoneMakesAKey(); self.control.stop(); self.control.turnOn() }, Message("pair-key", id: "q1", device: phone)),
            ("only once", { self.phoneAsks(); self.control.answer(digits: "123456", keep: false); self.password() }, Message("pair-key", id: "q1", device: phone)),
            ("known", { self.control.start(devices: [phone]); self.phoneMakesAKey() }, Message("pair-key", id: "q1", device: phone)),
            ("full", { self.control.start(devices: (0..<20).map { device("x\($0)", "x") }); self.phoneMakesAKey() }, Message("pair-key", id: "q1", device: phone)),
        ]
        for (why, prepare, message) in cases {
            setUp()
            prepare()
            sent = []
            receive(message)
            XCTAssertEqual(vault.kept, [], why)
            XCTAssertEqual(sent, [Message("pair-kept", id: message.id)], why)
            XCTAssertEqual(vault.open, 0, why)
        }
    }

    func testOnePasswordRemembersOneDevice() {
        phoneMakesAKey()
        receive(Message("pair-key", id: "q1", device: device("d1", "iPhone")))
        sent = []
        receive(Message("pair-key", id: "q1", device: device("d2", "iPhone")))
        XCTAssertEqual(vault.kept, [[device("d1", "iPhone")]])
        XCTAssertEqual(sent, [Message("pair-kept", id: "q1")])
        XCTAssertEqual(vault.open, 0)
    }

    func testRefusingWhileMacOSAsks() {
        phoneAsks()
        control.answer(digits: "123456", keep: true)
        control.refuse()
        XCTAssertEqual(sent, [Message("pair-answer", id: "q1")])
        XCTAssertEqual(control.pairing, .none)
    }

    func testTheListCannotBeWritten() {
        phoneMakesAKey()
        vault.works = false
        receive(Message("pair-key", id: "q1", device: device("d1", "iPhone")))
        XCTAssertEqual(sent, [Message("pair-kept", id: "q1")])
        XCTAssertEqual(control.devices, [])
        XCTAssertEqual(control.pairing, .failed("keep"))
        XCTAssertEqual(vault.open, 0)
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
        control.start(devices: [device("d1", "iPhone")])
        control.turnOn()
        control.addDevice()
        receive(Message("pair-ask", id: "q1", name: "iPhone"))
        receive(comes())
        XCTAssertEqual(control.pairing, .none, "the question is gone before the remote hands work")
        sent = []
        control.addDevice()
        control.answer(digits: "123456", keep: true)
        XCTAssertEqual(sent, [])
        receive(Message("pair-code", code: "0123456789", seconds: 120), Message("pair-ask", id: "q2", name: "x"))
        XCTAssertEqual(control.pairing, .none)
        XCTAssertEqual(sent, [Message("pair-close"), Message("pair-answer", id: "q2")])
        XCTAssertEqual(vault.questions, [])
    }

    func testRememberedDevices() {
        let (phone, pc) = (device("d1", "iPhone"), device("d2", "PC"))
        control.start(devices: [phone, pc])
        XCTAssertEqual(sent, [Message("devices", devices: [phone, pc])])
        XCTAssertEqual(control.devices, [phone, pc])
        control.forget("d3")
        XCTAssertEqual(vault.questions, [])

        control.forget("d1")
        control.forget("d2") // the window is still open
        XCTAssertEqual(vault.questions, ["Nhập mật khẩu máy này để xóa “iPhone”."])
        password(right: false)
        XCTAssertEqual(control.devices, [phone, pc])
        control.forget("d1")
        password()
        XCTAssertEqual(vault.kept, [[pc]])
        XCTAssertEqual(control.devices, [pc])
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.last, Message("devices", devices: [pc]))
        XCTAssertEqual(vault.open, 0)

        vault.works = false
        control.forget("d2")
        password()
        XCTAssertEqual(control.devices, [pc])
        XCTAssertEqual(control.pairing, .failed("forget"))
        XCTAssertEqual(vault.open, 0)
    }

    func testRemoteHandsCannotForgetDevices() {
        openSession()
        control.forget("d1")
        XCTAssertEqual(sent, [])
        XCTAssertEqual(vault.questions, [])
    }

    func testNotesWhichDeviceCame() {
        var came: [String] = []
        control.visited = { came.append($0) }
        openSession()
        receive(Message("session", round: 1), comes("d2"), Message("session", on: true, round: 9, id: "d1", proof: proof(question)))
        XCTAssertEqual(came, ["d1", "d2"])
    }

    // The network part says who comes in, and this Mac does not believe it.

    /// Nobody came in with that, and the network part has to start over.
    private func refused(_ why: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(control.state, .waiting, why, file: file, line: line)
        XCTAssertEqual(machine.take(), [], why, file: file, line: line)
        XCTAssertEqual(sent, [Message("access", on: true, round: round, challenge: question)], why, file: file, line: line)
        sent = []
        input(Input(t: "text", s: "rm"))
        XCTAssertEqual(machine.take(), [], why, file: file, line: line)
    }

    func testComesInOnlyWithAnAnswerOfItsOwnKey() {
        func says(_ id: String?, _ proof: Proof?) -> () -> Message { { Message("session", on: true, round: self.round, id: id, name: "iPhone", proof: proof) } }
        func signs(_ id: String = "d1", key: String = "d1", type: String = "webauthn.get", flags: UInt8 = 5) -> () -> Message {
            { says(id, proof(self.question, key: key, type: type, flags: flags))() }
        }
        let bad: [(String, () -> Message)] = [
            ("nobody", says(nil, nil)), ("no device", { says(nil, proof(self.question))() }), ("no answer", says("d1", nil)),
            ("unknown", signs("d3", key: "d3")), ("the key of another device", signs(key: "d2")),
            ("another question", says("d1", proof(Data(count: 32)))), ("no question", says("d1", proof(Data()))),
            ("a new key", signs(type: "webauthn.create")), ("nobody was recognised", signs(flags: 1)), ("nobody was there", signs(flags: 4)),
            ("half an answer", { var half = proof(self.question); half.authData = half.authData.prefix(32); return says("d1", half)() }),
        ]
        for (why, message) in bad {
            setUp()
            control.start(devices: [device("d1", "iPhone"), device("d2", "iPad")])
            control.turnOn()
            sent = []
            receive(message())
            refused(why)
            receive(comes())
            XCTAssertEqual(control.state, .controlled(by: "iPhone"), "the owner is kept out: \(why)")
        }
    }

    func testAnAnswerWorksOnce() {
        control.start(devices: [device("d1", "iPhone")])
        control.turnOn()
        let answer = comes()
        receive(answer)
        XCTAssertEqual(control.state, .controlled(by: "iPhone"))
        XCTAssertNotEqual(comes(), answer, "no new question")
        receive(Message("session", round: 1))
        _ = machine.take()
        sent = []
        receive(answer)
        refused("the same answer again")
    }

    func testAnAnswerIsWorthNothingLater() {
        control.start(devices: [device("d1", "iPhone")])
        control.turnOn()
        let first = comes()
        for _ in 0..<2 { control.renew() }
        XCTAssertEqual(question.count, 32)
        receive(first)
        XCTAssertEqual(control.state, .controlled(by: "iPhone"), "too fast for a person")
        receive(Message("session", round: 1))
        let second = comes()
        for _ in 0..<3 { control.renew() }
        _ = machine.take()
        sent = []
        receive(second)
        refused("minutes later")
        let third = comes()
        control.stop()
        control.turnOn()
        control.settle()
        _ = machine.take()
        sent = []
        receive({ var m = third; m.round = round; return m }())
        refused("after Stop")
        control.stop()
        sent = []
        control.renew()
        XCTAssertEqual(sent, [], "a question while access is off")
    }

    func testAllowedOnceComesInOnce() {
        let comes = Message("session", on: true, round: 1, name: "Hệ thống")
        func allow(keep: Bool = false) {
            setUp()
            phoneAsks()
            control.answer(digits: "123456", keep: keep)
            password()
            sent = []
        }
        allow()
        receive(comes)
        XCTAssertEqual(control.state, .controlled(by: "iPhone"), "the owner knows it by this name")
        XCTAssertEqual(machine.take(), ["begin"])
        XCTAssertEqual(vault.open, 0)
        receive(Message("pair-done", id: "q1"), Message("session", round: 1))
        _ = machine.take()
        sent = []
        receive(comes)
        refused("a second time")

        allow()
        time += 200
        receive(comes)
        refused("too late")
        allow(keep: true)
        receive(comes)
        refused("it was to be remembered")
        phoneAsks()
        receive(comes)
        refused("without the password")
    }

    func testARememberedDeviceComesInAtOnce() {
        let comes = Message("session", on: true, round: 1, id: "d1", name: "iPhone")
        func remember() {
            setUp()
            control.start(devices: [device("d2", "iPad")])
            phoneMakesAKey()
            receive(Message("pair-key", id: "q1", device: device("d1", "iPhone")))
            sent = []
        }
        remember()
        receive(comes)
        XCTAssertEqual(control.state, .controlled(by: "iPhone"))
        receive(Message("session", round: 1))
        _ = machine.take()
        sent = []
        receive(comes)
        refused("a second time without its key")

        remember()
        time += 30
        receive(comes)
        refused("later without its key")
        remember()
        receive(Message("session", on: true, round: 1, id: "d2", name: "iPhone"))
        refused("another one")
        remember()
        control.stop()
        control.turnOn()
        control.settle()
        sent = []
        receive({ var m = comes; m.round = 2; return m }())
        refused("after Stop")
    }

    func testStrangeNames() {
        control.turnOn()
        for name in ["", "iPhone\n\nNhập mật khẩu", "a\u{2028}b", "a\u{202e}b", "a\u{0}", String(repeating: "a", count: 41)] {
            control.addDevice()
            sent = []
            receive(Message("pair-ask", id: "q1", name: name))
            XCTAssertEqual(control.pairing, .none, name)
            XCTAssertEqual(sent, [Message("pair-answer", id: "q1")], name)
        }
        for name in ["iPhone của tôi 📱", String(repeating: "ệ", count: 40)] {
            receive(Message("pair-ask", id: "q1", name: name))
            XCTAssertEqual(control.pairing, .ask(id: "q1", name: name, wrong: 0))
        }
    }

    func testStrangeNumbers() {
        control.turnOn()
        for (seconds, until) in [(Int.max, 220.0), (-5, 100), (60, 160)] {
            control.addDevice()
            receive(Message("pair-code", code: "0123456789", seconds: seconds))
            XCTAssertEqual(control.pairing, .code("0123456789", until: until))
        }
        openSession()
        for (kbps, fits) in [(Int.max, 50_000), (-1, 0), (4000, 4000)] {
            receive(Message("bitrate", kbps: kbps))
            XCTAssertEqual(machine.take(), ["\(fits) kbps"])
        }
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
