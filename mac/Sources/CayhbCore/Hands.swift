import Foundation

public struct Flags: OptionSet, Equatable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let shift = Flags(rawValue: 1)
    public static let control = Flags(rawValue: 2)
    public static let option = Flags(rawValue: 4)
    public static let command = Flags(rawValue: 8)
    /// What a keyboard adds to its arrows by itself. Shortcuts such as control + arrow need it.
    static let arrow = Flags(rawValue: 16 | 64)
}

public enum Button { case left, right }

/// The parts that touch the real Mac.
public protocol Machine: AnyObject {
    /// Do not go to sleep, so that a phone can take control. The display may.
    func stayReachable(_ on: Bool)
    /// A phone takes control: capture the screen, stay awake, use a plain keyboard layout.
    func begin()
    /// The phone is gone: undo all of that.
    func end()

    func key(_ code: UInt16, down: Bool, flags: Flags)
    func type(_ units: [UInt16])
    /// A keystroke that comes with text like the others, but no app does anything with it.
    func decoy()
    /// Whether a password field has the keyboard.
    var secret: Bool { get }
    /// Whether a menu or a list of suggestions is open, in any app.
    var listIsOpen: Bool { get }
    /// How many characters are selected where the keyboard types. nil if the app there does not say.
    var selection: Int? { get }
    func move(x: Double, y: Double, holding: Button?)
    func button(_ button: Button, down: Bool, x: Double, y: Double, clicks: Int, flags: Flags)
    func scroll(x: Double, y: Double)

    /// 0 means: no pictures until another number comes.
    func encode(kbps: Int)
    func keyFrame()
}

/// Turns the phone's actions into keystrokes and clicks, and remembers what is held down.
/// Asks the lock before every single one.
final class Hands {
    private static let delete: UInt16 = 51
    private static let arrows: ClosedRange<UInt16> = 123...126
    private static let modifiers: [(flag: Flags, code: UInt16)] = [(.shift, 56), (.control, 59), (.option, 58), (.command, 55)]
    private static let atOnce = 40.0 // keystrokes
    private static let keyTime = 0.01 // for an app to work one off
    private static let catchUp = 0.25 // for a browser to tell macOS what it holds now
    private static let leaving = 0.1 // for the passwords to go away
    private static let clickTime = 0.5
    private static let ownersTurn = 2.0 // after the last movement
    private static let clickDistance = 0.005 // of the screen

    private let machine: Machine
    private let lock: Lock
    private let now: () -> Double
    private let rest: (Double) -> Void

    private var keys: [UInt16] = []
    private var flags: Flags = []
    private var busy = -Double.infinity // until then an app has something to do
    private var taken = -Double.infinity // from then on an app has taken in the text for sure
    private var letters = false // the field with the keyboard takes them
    private var passwords = false // macOS may still offer some
    private var button: Button?
    private var x = -1.0, y = -1.0 // unknown
    private var clicks = 0
    private var clicked = (button: Button.left, time: -Double.infinity, x: 0.0, y: 0.0)

    private let guarded = NSLock()
    private var owner = -Double.infinity // when somebody last pointed at something at this Mac

    init(machine: Machine, lock: Lock, now: @escaping () -> Double, rest: @escaping (Double) -> Void) {
        (self.machine, self.lock, self.now, self.rest) = (machine, lock, now, rest)
    }

    func act(_ input: Input) {
        guard input.valid else { return }
        if machine.secret { passwords = true }
        if giveWay(), ["move", "down", "up", "wheel"].contains(input.t) { return }
        if input.t == "down" || input.t == "key" { letters = false } // from here on it may be another field
        switch input.t {
        case "move":
            move(input.x, input.y)
        case "down" where button == nil:
            reach(input.x, input.y)
            press(input.b == 1 ? .right : .left, Flags(rawValue: input.f))
        case "up":
            guard let held = button else { return }
            reach(input.x, input.y)
            if lock.act({ machine.button(held, down: false, x: x, y: y, clicks: clicks, flags: Flags(rawValue: input.f)) }) { button = nil }
        case "wheel":
            lock.act { machine.scroll(x: input.x, y: input.y) }
        case "key" where input.down:
            hold(UInt16(input.k), Flags(rawValue: input.f))
        case "key":
            release(UInt16(input.k))
        case "text":
            // macOS makes a full stop of a second space, and asks the app what stands in front of it.
            // Chrome could still answer with what was there before the last word.
            if input.s.hasPrefix(" "), lock.controlling { wait(until: busy + Self.catchUp) }
            for units in keystrokes(input.s) {
                sendPasswordsAway()
                guard strike({ machine.type(units) }) else { return }
            }
            taken = busy + Self.catchUp
            if input.s.contains(where: \.isLetter) { letters = true }
        case "erase":
            var count = input.n
            if !machine.secret {
                sendPasswordsAway()
                // A suggestion behind the caret is selected and swallows the first Delete.
                switch selection() {
                case .some(let selected): if selected > 0 { count += 1 }
                case nil where letters:
                    // The empty character makes it go away. A field for a number or a code would not take
                    // that, and then one Delete would be too many.
                    guard strike({ machine.type([0x202F]) }) else { return }
                    count += 1
                case nil: break
                }
            }
            for _ in 0..<count {
                guard strike({
                    machine.key(Self.delete, down: true, flags: [])
                    machine.key(Self.delete, down: false, flags: [])
                }) else { return }
            }
        case "reset":
            letGo()
        default:
            break
        }
    }

    /// Lets go of everything. This may also happen when the lock is closed already.
    func letGo() {
        for code in keys.reversed() { machine.key(code, down: false, flags: marked(code)) }
        keys = []
        lift()
        drop()
    }

    /// Somebody uses the mouse or the trackpad of this Mac itself. On any thread.
    func ownerPoints() {
        guarded.lock()
        owner = now()
        guarded.unlock()
    }

    /// Their hand goes first, so that nothing keeps it from Stop. Whether it is their turn.
    @discardableResult
    func giveWay() -> Bool {
        guarded.lock()
        let theirs = now() < owner + Self.ownersTurn
        guarded.unlock()
        guard theirs else { return false }
        drop()
        (x, y) = (-1, -1)
        return true
    }

    private func drop() {
        if let held = button { machine.button(held, down: false, x: x, y: y, clicks: clicks, flags: []) }
        button = nil
    }

    /// Right after some text the app may still tell of the time before.
    private func selection() -> Int? {
        guard lock.controlling, let selected = machine.selection else { return nil }
        guard now() < taken else { return selected }
        wait(until: taken)
        return lock.controlling ? machine.selection : nil
    }

    /// One keystroke. What still waits in a slow app arrives even after Stop, so no long row may
    /// build up there.
    private func strike(_ body: () -> Void) -> Bool {
        guard lock.controlling else { return false }
        busy = max(busy, now()) + Self.keyTime
        wait(until: busy - Self.atOnce * Self.keyTime)
        return lock.act(body)
    }

    /// Below a password field macOS offers passwords in a list. It may still do so when another field
    /// has the keyboard, and takes the next keystroke that comes with text. This one may get lost.
    private func sendPasswordsAway() {
        guard passwords, !machine.secret, machine.listIsOpen else { return }
        guard strike({ machine.decoy() }) else { return }
        passwords = false
        rest(Self.leaving)
    }

    private func wait(until time: Double) {
        let left = time - now()
        if left > 0 { rest(left) }
    }

    private func move(_ x: Double, _ y: Double) {
        if lock.act({ machine.move(x: x, y: y, holding: button) }) { (self.x, self.y) = (x, y) }
    }

    /// Apps want to see the pointer arrive before it clicks.
    private func reach(_ x: Double, _ y: Double) {
        if (x, y) != (self.x, self.y) { move(x, y) }
    }

    private func press(_ button: Button, _ flags: Flags) {
        let time = now()
        let again = button == clicked.button && time - clicked.time < Self.clickTime
            && abs(x - clicked.x) < Self.clickDistance && abs(y - clicked.y) < Self.clickDistance
        clicks = again ? clicks + 1 : 1
        clicked = (button, time, x, y)
        if lock.act({ machine.button(button, down: true, x: x, y: y, clicks: clicks, flags: flags) }) { self.button = button }
    }

    private func hold(_ code: UInt16, _ wanted: Flags) {
        // The app switcher and others watch the modifier keys themselves.
        for m in Self.modifiers where wanted.contains(m.flag) && !flags.contains(m.flag) {
            let more = flags.union(m.flag)
            guard lock.act({ machine.key(m.code, down: true, flags: more) }) else { return }
            flags = more
        }
        if strike({ machine.key(code, down: true, flags: marked(code)) }), !keys.contains(code) { keys.append(code) }
    }

    private func marked(_ code: UInt16) -> Flags { Self.arrows.contains(code) ? flags.union(.arrow) : flags }

    private func release(_ code: UInt16) {
        guard let i = keys.firstIndex(of: code), lock.act({ machine.key(code, down: false, flags: marked(code)) }) else { return }
        keys.remove(at: i)
        if keys.isEmpty { lift() }
    }

    private func lift() {
        for m in Self.modifiers.reversed() where flags.contains(m.flag) {
            flags.remove(m.flag)
            machine.key(m.code, down: false, flags: flags)
        }
    }
}
