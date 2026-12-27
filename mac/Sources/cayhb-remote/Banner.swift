import AppKit

/// Says that somebody controls this Mac, above everything else, with a button that ends it.
final class Banner: NSPanel {
    private let text = NSTextField(labelWithString: "")
    private let button = NSButton(title: "Dừng", target: nil, action: nil)
    private let stop: () -> Void
    private var grip = NSPoint.zero // where a hand holds it

    init(stop: @escaping () -> Void) {
        self.stop = stop
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        canHide = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .darkAqua)

        text.font = .systemFont(ofSize: 13, weight: .medium)
        text.textColor = .white
        text.lineBreakMode = .byTruncatingTail
        text.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true
        button.target = self
        button.action = #selector(press)
        button.bezelStyle = .rounded
        let row = NSStackView(views: [text, button])
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 6, left: 16, bottom: 6, right: 8)
        row.wantsLayer = true
        row.layer?.backgroundColor = NSColor(srgbRed: 0.75, green: 0.1, blue: 0.1, alpha: 1).cgColor
        row.layer?.cornerRadius = 10
        contentView = row
        NotificationCenter.default.addObserver(
            self, selector: #selector(stay), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func show(_ name: String) {
        text.stringValue = "“\(name)” đang điều khiển máy này"
        guard !isVisible, let screen = NSScreen.screens.first, let row = contentView else { return }
        setContentSize(row.fittingSize)
        place(at: NSPoint(x: screen.frame.midX - frame.width / 2, y: screen.visibleFrame.maxY - frame.height - 6))
        orderFrontRegardless()
    }

    override func sendEvent(_ event: NSEvent) {
        // At once, and also while the remote hand holds down a key that would change the click.
        if [.leftMouseDown, .rightMouseDown].contains(event.type), button.convert(button.bounds, to: nil).contains(event.locationInWindow) {
            return press()
        }
        if event.type == .leftMouseDown { grip = event.locationInWindow }
        if event.type == .leftMouseDragged {
            place(at: NSPoint(x: NSEvent.mouseLocation.x - grip.x, y: NSEvent.mouseLocation.y - grip.y))
        }
        super.sendEvent(event)
    }

    /// The remote hand may move this out of its way, but not out of the owner's sight.
    private func place(at point: NSPoint) {
        guard let area = NSScreen.screens.first?.frame else { return }
        setFrameOrigin(NSPoint(
            x: min(max(point.x, area.minX), area.maxX - frame.width), y: min(max(point.y, area.minY), area.maxY - frame.height)))
    }

    @objc private func stay() { place(at: frame.origin) }

    @objc private func press() { stop() }
}
