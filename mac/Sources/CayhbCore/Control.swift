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
        case password(id: String, name: String) // macOS asks for it in its own window
        case failed(String)
    }

    /// What the owner allowed with the password, for one question.
    private struct Grant {
        let id, name: String
        let keep: Bool
        let permit: Permit
        var until: Double
    }
    private static let patience = 125.0 // seconds; the network part gives the phone 120

    /// Called on any thread after something below has changed.
    public var changed: () -> Void = {}
    /// Called with the ID of a remembered device that comes in.
    public var visited: (String) -> Void = { _ in }

    private let machine: Machine
    private let vault: Vault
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
    private var grant: Grant?
    private var asking = false // one password at a time
    private var list: [Device] = []

    /// send and show pass things on to the network part. show returns false if it dropped the picture.
    public init(
        machine: Machine, vault: Vault, now: @escaping () -> Double, rest: @escaping (Double) -> Void = { Thread.sleep(forTimeInterval: $0) },
        send: @escaping (Message) -> Void, show: @escaping (VideoFrame) -> Bool
    ) {
        (self.machine, self.vault, self.now, self.send, self.show) = (machine, vault, now, send, show)
        hands = Hands(machine: machine, lock: lock, now: now, rest: rest)
    }

    public var state: State {
        if lock.controlling { return .controlled(by: read { name }) }
        return lock.allowed ? .waiting : .off
    }
    public var pairing: Pairing { read { question } }
    public var devices: [Device] { read { list } }

    /// These are the devices that the owner allowed earlier.
    public func start(devices: [Device]) {
        set { list = devices }
        send(Message("devices", devices: devices))
    }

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

    /// Lets the device in that shows these digits, once macOS has seen the password.
    public func answer(digits: String, keep: Bool) {
        guard case .ask(let id, let name, let wrong) = pairing else { return }
        let answer = Message("pair-answer", id: id, digits: digits, allow: true, keep: keep)
        let opened = read {
            guard let old = grant, old.id == id, old.keep == keep else { return false }
            grant?.until = now() + Self.patience
            return true
        }
        if opened { return send(answer) } // the password was right already, only the digits were not

        let asked = Pairing.password(id: id, name: name)
        unlock(keep ? "để nhớ “\(name)”" : "để cho “\(name)” vào một lần", meanwhile: asked) { permit in
            var fits = false
            self.set {
                fits = self.question == asked // nobody took it back meanwhile
                guard fits else { return }
                self.question = .ask(id: id, name: name, wrong: wrong)
                guard let permit else { return }
                self.revoke()
                self.grant = Grant(id: id, name: name, keep: keep, permit: permit, until: self.now() + Self.patience)
            }
            if !fits { permit?.drop() } else if permit != nil { self.send(answer) }
        }
    }

    public func refuse() {
        switch pairing {
        case .ask(let id, _, _), .password(let id, _): send(Message("pair-answer", id: id))
        case .code: send(Message("pair-close"))
        case .none, .failed: break
        }
        set { settled() }
    }

    public func forget(_ id: String) {
        if case .controlled = state { return } // this could be the remote hand
        guard let device = devices.first(where: { $0.id == id }) else { return }
        unlock("để xóa “\(device.name)”") { permit in
            guard let permit else { return }
            defer { permit.drop() }
            if !self.save(self.devices.filter { $0.id != id }, permit) { self.set { self.question = .failed("forget") } }
        }
    }

    /// Asks for the password, one at a time. then comes on the desk.
    private func unlock(_ reason: String, meanwhile: Pairing? = nil, then: @escaping (Permit?) -> Void) {
        let free = read {
            defer { asking = true }
            return !asking
        }
        guard free else { return }
        if let meanwhile { set { question = meanwhile } }
        vault.unlock("Nhập mật khẩu máy này \(reason).") { permit in
            self.desk.async {
                self.read { self.asking = false }
                then(permit)
            }
        }
    }

    private func save(_ list: [Device], _ permit: Permit) -> Bool {
        guard permit.keep(list) else { return false }
        set { self.list = list }
        send(Message("devices", devices: list))
        return true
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
        set { settled() }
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
        case "pair-key":
            remember(m)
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
            settled()
        }
        if let id = m.id { visited(id) }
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
            set {
                settled()
                question = .code(m.code ?? "", until: now() + Double(m.seconds ?? 0))
            }
        case ("pair-ask", _):
            if busy { return send(Message("pair-answer", id: m.id)) }
            set {
                settled()
                question = .ask(id: m.id ?? "", name: m.name ?? "", wrong: 0)
            }
        case ("pair-wrong", .ask(let id, let name, let wrong)) where id == m.id:
            set { question = .ask(id: id, name: name, wrong: wrong + 1) }
        case ("pair-done", .ask(let id, _, _)) where id == m.id, ("pair-done", .password(let id, _)) where id == m.id:
            set {
                question = .none
                if m.allow != true || grant?.keep != true { revoke() } // otherwise its key comes next
            }
        case ("pair-done", _):
            read { if grant?.id == m.id { revoke() } }
        case ("error", _):
            set { question = .failed(m.error ?? "") }
        default:
            break
        }
    }

    /// The device has made its key, and the network part knows how to recognise it.
    private func remember(_ m: Message) {
        let grant = read {
            defer { self.grant = nil } // it is for one device
            return self.grant
        }
        defer { grant?.permit.drop() }
        guard let grant, let device = m.device, state == .waiting, now() < grant.until,
              grant.id == m.id, grant.name == device.name, grant.keep, device.valid,
              devices.count < Device.most, !devices.contains(where: { $0.id == device.id })
        else { return send(Message("pair-kept", id: m.id)) }
        let kept = save(devices + [device], grant.permit)
        if !kept { set { question = .failed("keep") } }
        send(Message("pair-kept", id: m.id, allow: kept ? true : nil))
    }

    // Only inside set and read

    private func settled() {
        question = .none
        revoke()
    }
    private func revoke() {
        grant?.permit.drop()
        grant = nil
    }

    @discardableResult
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
