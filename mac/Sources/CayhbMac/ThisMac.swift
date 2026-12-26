import AppKit
import Carbon.HIToolbox
import CayhbCore

/// This Mac, as a phone uses it.
public final class ThisMac: Machine {
    private let tell: (Message) -> Void
    private let awake = Awake()
    private let inputSource = InputSource()
    private let keyboard = Keyboard()
    private let pointer = Pointer()
    private let screen = Screen()
    private let watch: Watch

    /// tell reaches the phone. Only for the main thread.
    public init(tell: @escaping (Message) -> Void) {
        self.tell = tell
        watch = Watch(tell: tell)
        keyboard.learn()
        inputSource.changed = { [keyboard] in keyboard.learn() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil) { [weak self] _ in
            self?.tellSize()
            self?.screen.changed()
        }
    }

    /// show gets the pictures. stopped is called when the owner ends the capture with a button of
    /// the system.
    public func connect(show: @escaping (VideoFrame) -> Void, stopped: @escaping () -> Void) {
        screen.connect(show: show, stopped: stopped)
    }

    public func stayReachable(_ on: Bool) { awake.stayReachable(on) }

    public func begin() {
        awake.begin()
        DispatchQueue.main.async {
            self.inputSource.usePlain()
            self.watch.begin()
        }
        tellSize()
        let (x, y) = pointer.place
        tell(Message("pointer", x: x, y: y))
        screen.begin()
    }

    public func end() {
        screen.end()
        DispatchQueue.main.async {
            self.watch.end()
            self.inputSource.restore()
        }
        awake.end()
    }

    public func key(_ code: UInt16, down: Bool, flags: Flags) {
        keyboard.key(code, down: down, flags: flags)
        watch.stir()
    }
    public func type(_ units: [UInt16]) { keyboard.type(units) }
    public func decoy() { keyboard.decoy() }
    public var secret: Bool { IsSecureEventInputEnabled() }
    public var listIsOpen: Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return windows.contains { $0[kCGWindowLayer] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow)) }
    }
    public func move(x: Double, y: Double, holding: Button?) {
        pointer.move(x: x, y: y, holding: holding)
        watch.stir()
    }
    public func button(_ button: Button, down: Bool, x: Double, y: Double, clicks: Int, flags: Flags) {
        pointer.button(button, down: down, x: x, y: y, clicks: clicks, flags: flags)
        watch.stir()
    }
    public func scroll(x: Double, y: Double) {
        pointer.scroll(x: x, y: y)
        watch.stir()
    }
    public func encode(kbps: Int) { screen.bitrate(kbps) }
    public func keyFrame() { screen.keyFrame() }

    private func tellSize() {
        let size = CGDisplayBounds(CGMainDisplayID()).size
        tell(Message("screen", w: Int(size.width), h: Int(size.height)))
    }
}
