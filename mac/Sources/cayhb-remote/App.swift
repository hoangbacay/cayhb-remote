import AppKit
import CayhbCore
import CayhbMac

final class App: NSApplication {
    /// The remote hand may press Stop. It may not touch anything else of this app, such as the
    /// question whether to let another device in.
    override func sendEvent(_ event: NSEvent) {
        if let source = event.cgEvent, Injected.made(source), !(event.window is Banner) { return }
        super.sendEvent(event)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    private let owner = Owner()
    private let control: Control
    private let helper: Helper
    private let menu: Menu
    private let pairing: PairingWindow
    private let banner: Banner

    override init() {
        let helper = Helper()
        let mac = ThisMac(tell: helper.send)
        let control = Control(machine: mac, vault: owner, signed: signed, now: { ProcessInfo.processInfo.systemUptime }, send: helper.send, show: helper.send)
        mac.connect(show: control.picture, stopped: { control.stop() }, ownerPoints: control.ownerPoints)
        (self.control, self.helper) = (control, helper)
        menu = Menu(control)
        pairing = PairingWindow(control)
        banner = Banner { control.stop() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        control.changed = { DispatchQueue.main.async { self.refresh() } }
        control.visited = Visits.note
        do {
            let devices = try owner.devices()
            try helper.run(program: Self.program, seal: Seal(), receive: control.receive) { [control] in
                control.lost()
                DispatchQueue.main.async { self.menu.trouble = .stopped }
            }
            control.start(devices: devices)
        } catch is Owner.Damaged {
            menu.trouble = .list
        } catch {
            menu.trouble = error is Seal.Broken ? .changed : .stopped
        }
        refresh()
    }

    /// Lets go of keys and brings the input method back before the app is gone.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        control.stop { DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) } }
        return .terminateLater
    }

    private func refresh() {
        menu.refresh()
        pairing.refresh()
        if case .controlled(let name) = control.state { banner.show(name) } else { banner.orderOut(nil) }
    }

    private static let program = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/cayhb-helper")
}

/// When each device came last. Only for the owner to see, so it needs no password.
enum Visits {
    private static let name = "visits"

    static func note(_ id: String) { UserDefaults.standard.set(all.merging([id: Date()]) { $1 }, forKey: name) }
    static func last(_ id: String) -> Date? { all[id] }

    private static var all: [String: Date] { UserDefaults.standard.dictionary(forKey: name) as? [String: Date] ?? [:] }
}
