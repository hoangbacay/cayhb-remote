import AppKit
import CayhbCore

/// Asks the owner whether a new device may come in.
final class PairingWindow: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let control: Control
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let heading = NSTextField(wrappingLabelWithString: "")
    private let code = NSTextField(labelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let digits = NSTextField()
    private lazy var remember = NSButton(title: "Nhớ thiết bị này", target: self, action: #selector(allowAlways))
    private lazy var once = NSButton(title: "Chỉ lần này", target: self, action: #selector(allowOnce))
    private lazy var refuse = NSButton(title: "Từ chối", target: self, action: #selector(close))
    private lazy var renew = NSButton(title: "Lấy mã mới", target: self, action: #selector(newCode))
    private var shown = Control.Pairing.none
    private var asked = ("", 0) // the question that the digits are for, and the wrong tries
    private var timer: Timer?
    private var end = 0.0 // of the code

    init(_ control: Control) {
        self.control = control
        super.init()
        window.title = "Thêm thiết bị"
        window.delegate = self
        window.isReleasedWhenClosed = false

        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        code.font = .monospacedDigitSystemFont(ofSize: 40, weight: .medium)
        code.isSelectable = false
        note.textColor = .secondaryLabelColor
        digits.font = .monospacedDigitSystemFont(ofSize: 28, weight: .medium)
        digits.alignment = .center
        digits.placeholderString = "6 số"
        digits.setAccessibilityLabel("6 số trên thiết bị")
        digits.delegate = self
        remember.keyEquivalent = "\r"

        let buttons = NSStackView(views: [refuse, NSView(), renew, once, remember])
        let column = NSStackView(views: [heading, code, digits, note, buttons])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 14
        column.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        for view in [heading, digits, note, buttons] {
            view.widthAnchor.constraint(equalToConstant: 400).isActive = true
        }
        window.contentView = column
    }

    func refresh() {
        let pairing = control.pairing
        guard pairing != shown else { return }
        shown = pairing
        timer?.invalidate()
        for view in [code, digits, remember, once, renew] { view.isHidden = true }
        digits.isEnabled = true
        note.textColor = .secondaryLabelColor
        refuse.title = "Đóng"
        switch pairing {
        case .none:
            return window.orderOut(nil)
        case .code(let text, let end):
            self.end = end
            heading.stringValue = "Mở \(address) trên thiết bị mới rồi nhập mã này"
            code.stringValue = [text.prefix(3), text.dropFirst(3).prefix(3), text.dropFirst(6)].joined(separator: " ")
            code.isHidden = false
            count()
            let timer = Timer(timeInterval: 1, target: self, selector: #selector(count), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        case .ask(let id, let name, let wrong):
            for view in [digits, remember, once] { view.isHidden = false }
            refuse.title = "Từ chối"
            heading.stringValue = "“\(name)” muốn điều khiển máy này"
            note.stringValue = wrong > 0
                ? "Số chưa đúng. Xem lại 6 số trên thiết bị đó."
                : "Gõ 6 số đang hiện trên thiết bị đó. Chỉ cho phép nếu bạn đang cầm nó trong tay."
            if wrong > 0 { note.textColor = .systemRed }
            if asked != (id, wrong) { digits.stringValue = "" } // otherwise the owner gave no password
            asked = (id, wrong)
            checkDigits()
        case .password(_, let name):
            digits.isHidden = false
            digits.isEnabled = false
            refuse.title = "Từ chối"
            heading.stringValue = "“\(name)” muốn điều khiển máy này"
            note.stringValue = "Nhập mật khẩu của máy này trong cửa sổ của macOS."
            return // that window is in front
        case .failed(let reason):
            heading.stringValue = reason == "forget" ? "Chưa xóa được thiết bị" : "Chưa thêm được thiết bị"
            note.stringValue = Self.explain(reason)
        }
        window.setContentSize(window.contentView?.fittingSize ?? .zero)
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if !digits.isHidden { window.makeFirstResponder(digits) }
    }

    private static func explain(_ reason: String) -> String {
        switch reason {
        case "full": return "Đã nhớ tối đa số thiết bị. Xóa bớt một thiết bị rồi thử lại."
        case "busy": return "Đang có thiết bị điều khiển máy này. Dừng lại rồi thử."
        case "off": return "Điều khiển từ xa đang tắt."
        case "keep", "forget": return "Máy này không ghi được danh sách thiết bị. Thử lại sau ít phút."
        default: return "Có lỗi khi tạo mã. Thử lại sau ít phút."
        }
    }

    @objc private func count() {
        let left = Int((end - ProcessInfo.processInfo.systemUptime).rounded(.up))
        renew.isHidden = left > 0
        if left > 0 {
            note.stringValue = "Mã hết hạn sau \(left) giây."
        } else {
            timer?.invalidate()
            code.stringValue = "Hết hạn"
            note.stringValue = "Mã này không dùng được nữa."
        }
    }

    private func checkDigits() {
        let full = digits.stringValue.count == 6
        remember.isEnabled = full
        once.isEnabled = full
    }

    func controlTextDidChange(_ notification: Notification) {
        digits.stringValue = String(digits.stringValue.filter { ("0"..."9").contains($0) }.prefix(6))
        checkDigits()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        control.refuse()
        return false // it goes when the question goes
    }

    @objc private func close() { control.refuse() }
    @objc private func newCode() { control.addDevice() }
    @objc private func allowAlways() { control.answer(digits: digits.stringValue, keep: true) }
    @objc private func allowOnce() { control.answer(digits: digits.stringValue, keep: false) }
}
