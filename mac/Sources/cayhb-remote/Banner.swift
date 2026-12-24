import AppKit

/// Says that somebody controls this Mac, above everything else, with a button that ends it.
final class Banner: NSPanel {
    private let text = NSTextField(labelWithString: "")
    private let stop: () -> Void

    init(stop: @escaping () -> Void) {
        self.stop = stop
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .darkAqua)

        text.font = .systemFont(ofSize: 13, weight: .medium)
        text.textColor = .white
        text.lineBreakMode = .byTruncatingTail
        text.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true
        let button = NSButton(title: "Dừng", target: self, action: #selector(press))
        button.bezelStyle = .rounded
        let row = NSStackView(views: [text, button])
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 8)
        row.wantsLayer = true
        row.layer?.backgroundColor = NSColor(srgbRed: 0.75, green: 0.1, blue: 0.1, alpha: 1).cgColor
        row.layer?.cornerRadius = 10
        contentView = row
    }

    func show(_ name: String) {
        text.stringValue = "“\(name)” đang điều khiển máy này"
        guard !isVisible, let screen = NSScreen.screens.first, let row = contentView else { return }
        setContentSize(row.fittingSize)
        setFrameOrigin(NSPoint(x: screen.frame.midX - frame.width / 2, y: screen.visibleFrame.maxY - frame.height - 6))
        orderFrontRegardless()
    }

    @objc private func press() { stop() }
}
