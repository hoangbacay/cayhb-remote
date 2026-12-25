import Foundation

/// Decides what happens on this Mac. The menu and the windows ask it, the network part only
/// suggests, and the lock has the last word.
public final class Control {
    public enum State: Equatable { case off, waiting, controlled(by: String) }

    /// What the window for adding a device shows.
    public enum Pairing: Equatable {
        case none
        case code(String, until: Double)
        case ask(id: String, name: String, wrong: Int) // so many times
        case failed(String)
    }

    /// Called on any thread after something below has changed.
    public var changed: () -> Void = {}

    private let machine: Machine
    private let now: () -> Double
    private let send: (Message) -> Void
    private let show: (VideoFrame) -> Bool
    private let lock = Lock()
    private let hands: Hands

    // Messages are handled in order. Typing has its own queue, so that a long text does not hold up
    // the rest, but a goodbye waits for the text that came before it.
    private let desk = DispatchQueue(label: "cayhb.desk", qos: .userInteractive)
    private let typing = DispatchQueue(label: "cayhb.typing", qos: .userInteractive)
    private var began = false // only on the desk

    private let guarded = NSLock()
    private var name = ""
    private var question = Pairing.none
    private var list: [Device] = []

    /// send and show pass things on to the network part. show returns false if it dropped the picture.
    public init(
        machine: Machine, now: @escaping () -> Double, rest: @escaping (Double) -> Void = { Thread.sleep(forTimeInterval: $0) },
        send: @escaping (Message) -> Void, show: @escaping (VideoFrame) -> Bool
    ) {
        (self.machine, self.now, self.send, self.show) = (machine, now, send, show)
        hands = Hands(machine: machine, lock: lock, now: now, rest: rest)
    }

    public var state: State {
        if lock.controlling { return .controlled(by: read { name }) }
        return lock.allowed ? .waiting : .off
    }
    public var pairing: Pairing { read { question } }
    public var devices: [Device] { read { list } }

    // The owner, sitting at this Mac

    public func turnOn() {
        guard state == .off else { return }
        send(Message("access", on: true, round: lock.turnOn()))
        desk.async { self.stay() }
        changed()
    }

    /// Once this returns, nothing is typed any more and no picture of what comes next leaves this Mac.
    /// done follows when everything that the session needed is undone.
    public func stop(done: @escaping () -> Void = {}) {
        lock.turnOff()
        send(Message("access"))
        close(done)
    }

    public func addDevice() {
        if state == .waiting { send(Message("pair-open")) }
    }

    /// Lets the device in that shows these digits.
    public func answer(digits: String, keep: Bool) {
        guard case .ask(let id, _, _) = pairing else { return }
        send(Message("pair-answer", id: id, digits: digits, allow: true, keep: keep))
    }

    public func refuse() {
        switch pairing {
        case .ask(let id, _, _): send(Message("pair-answer", id: id))
        case .code: send(Message("pair-close"))
        case .none, .failed: break
        }
        set { question = .none }
    }

    public func forget(_ id: String) {
        if case .controlled = state { return } // this could be the remote hand
        send(Message("forget", id: id))
    }

    // The network part

    public func receive(_ m: Message) {
        desk.async { self.handle(m) }
    }

    /// The network part is gone.
    public func lost() {
        lock.turnOff()
        close()
    }

    // The camera

    public func picture(_ picture: VideoFrame) {
        var dropped = false
        lock.act { dropped = !show(picture) }
        if dropped { lock.act { machine.keyFrame() } } // those that follow would build on the missing one
    }

    /// Waits until everything received so far is done. For tests.
    func settle() {
        desk.sync {}
        typing.sync {}
        desk.sync {}
    }

    private func close(_ done: @escaping () -> Void = {}) {
        set { question = .none }
        desk.async {
            self.finish()
            self.stay()
            done()
        }
    }

    /// Asks for the state only now: Stop may have come right after turning on.
    private func stay() { machine.stayReachable(state != .off) }

    private func handle(_ m: Message) {
        switch m.t {
        case "session":
            session(m)
        case "input":
            if let input = m.input { typing.async { self.hands.act(input) } }
        case "bitrate":
            lock.act { machine.encode(kbps: m.kbps ?? 0) }
        case "keyframe":
            lock.act { machine.keyFrame() }
        case "devices":
            set { list = m.devices ?? [] }
        default:
            pair(m)
        }
    }

    private func session(_ m: Message) {
        typing.sync {} // what the phone did before
        guard lock.session(round: m.round ?? 0, on: false) else { return }
        finish()
        guard m.on == true else { return }
        set {
            name = m.name ?? ""
            question = .none
        }
        began = true
        machine.begin()
        if !lock.session(round: m.round ?? 0, on: true) { finish() } // stopped meanwhile
        changed()
    }

    private func finish() {
        if began {
            began = false
            typing.sync { hands.letGo() }
            machine.end()
        }
        changed()
    }

    private func pair(_ m: Message) {
        let busy = state != .waiting
        switch (m.t, pairing) {
        case ("pair-code", _):
            if busy { return send(Message("pair-close")) }
            set { question = .code(m.code ?? "", until: now() + Double(m.seconds ?? 0)) }
        case ("pair-ask", _):
            if busy { return send(Message("pair-answer", id: m.id)) }
            set { question = .ask(id: m.id ?? "", name: m.name ?? "", wrong: 0) }
        case ("pair-wrong", .ask(let id, let name, let wrong)) where id == m.id:
            set { question = .ask(id: id, name: name, wrong: wrong + 1) }
        case ("pair-done", .ask(let id, _, _)) where id == m.id:
            set { question = .none }
        case ("error", _):
            set { question = .failed(m.error ?? "") }
        default:
            break
        }
    }

    private func read<T>(_ body: () -> T) -> T {
        guarded.lock()
        defer { guarded.unlock() }
        return body()
    }

    private func set(_ body: () -> Void) {
        guarded.lock()
        body()
        guarded.unlock()
        changed()
    }
}
