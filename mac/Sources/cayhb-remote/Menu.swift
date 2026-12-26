import AppKit
import CayhbCore
import CayhbMac

let address = "http://localhost:8787"

/// The icon at the top of the screen and what opens below it.
final class Menu: NSObject, NSMenuDelegate {
    /// Why the network part does not run.
    enum Trouble: String {
        case stopped = "Phần mạng không chạy. Thoát rồi mở lại ứng dụng."
        case changed = "Tệp của ứng dụng đã bị thay đổi nên không chạy. Dựng lại rồi mở."
    }
    var trouble: Trouble? { didSet { refresh() } }

    private let control: Control
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

    init(_ control: Control) {
        self.control = control
        super.init()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
    }

    func refresh() {
        let (symbol, text): (String, String)
        switch control.state {
        case _ where trouble != nil: (symbol, text) = ("exclamationmark.triangle", "Phần mạng không chạy")
        case .off: (symbol, text) = ("display", "Điều khiển từ xa đang tắt")
        case .waiting: (symbol, text) = ("display.and.arrow.down", "Điều khiển từ xa đang bật")
        case .controlled: (symbol, text) = ("record.circle.fill", "Máy này đang được điều khiển từ xa")
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
        item.button?.image = image
        item.button?.toolTip = text
        item.button?.contentTintColor = control.state == .off || control.state == .waiting ? nil : .systemRed
    }

    /// The menu is made anew each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let trouble {
            menu.addItem(line(trouble.rawValue))
        } else {
            addSwitch(to: menu)
        }
        menu.addItem(.separator())
        menu.addItem(devices())
        menu.addItem(.separator())
        menu.addItem(choice("Thoát", #selector(NSApplication.terminate(_:)), NSApp))
    }

    private func addSwitch(to menu: NSMenu) {
        switch control.state {
        case .off:
            menu.addItem(line("Đang tắt, không thiết bị nào vào được"))
            menu.addItem(choice("Bật điều khiển từ xa", #selector(turnOn)))
        case .waiting:
            menu.addItem(line("Đang bật tại \(address)"))
            menu.addItem(line("Cắm sạc và để mở nắp. Máy ngủ thì không vào được"))
            menu.addItem(choice("Thêm thiết bị…", #selector(addDevice)))
            menu.addItem(choice("Tắt điều khiển từ xa", #selector(stop)))
        case .controlled(let name):
            menu.addItem(line("“\(name)” đang điều khiển máy này"))
            menu.addItem(choice("Dừng và tắt điều khiển từ xa", #selector(stop)))
        }
    }

    private func devices() -> NSMenuItem {
        let item = line("Thiết bị đã nhớ")
        let list = control.devices
        guard !list.isEmpty else {
            item.title = "Chưa nhớ thiết bị nào"
            return item
        }
        item.isEnabled = true
        item.submenu = NSMenu()
        item.submenu?.autoenablesItems = false
        for device in list {
            let entry = line(device.name)
            entry.isEnabled = true
            entry.submenu = NSMenu()
            entry.submenu?.autoenablesItems = false
            entry.submenu?.addItem(line("Vào lần cuối \(Self.day(device.seen))"))
            let forget = choice("Xóa thiết bị này…", #selector(forget(_:)))
            forget.representedObject = device
            forget.isEnabled = control.state == .off || control.state == .waiting
            entry.submenu?.addItem(forget)
            item.submenu?.addItem(entry)
        }
        return item
    }

    private static func day(_ seconds: Int64) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "vi_VN")
        format.dateStyle = .short
        format.timeStyle = .short
        return format.string(from: Date(timeIntervalSince1970: TimeInterval(seconds)))
    }

    private func line(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func choice(_ title: String, _ action: Selector, _ target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target ?? self
        return item
    }

    @objc private func turnOn() {
        let missing = Permission.allCases.filter { !$0.granted }
        guard !missing.isEmpty else { return control.turnOn() }
        for permission in missing { permission.request() }
        let alert = NSAlert()
        alert.messageText = "macOS chưa cho phép ứng dụng này"
        alert.informativeText = "Mở Cài đặt hệ thống, mục Quyền riêng tư & Bảo mật, rồi bật cayhb remote ở:\n\n"
            + missing.map { $0 == .see ? "• Ghi màn hình, để thiết bị ở xa thấy được màn hình" : "• Trợ năng, để thiết bị ở xa bấm và gõ được" }.joined(separator: "\n")
            + "\n\nSau đó thoát và mở lại ứng dụng."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func stop() { control.stop() }
    @objc private func addDevice() { control.addDevice() }

    @objc private func forget(_ sender: NSMenuItem) {
        guard let device = sender.representedObject as? Device else { return }
        let alert = NSAlert()
        alert.messageText = "Xóa “\(device.name)”?"
        alert.informativeText = "Thiết bị này sẽ không vào được nữa, trừ khi được duyệt lại trên máy này."
        alert.addButton(withTitle: "Xóa").hasDestructiveAction = true
        alert.addButton(withTitle: "Giữ lại")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { control.forget(device.id) }
    }
}
