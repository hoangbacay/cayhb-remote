import AppKit
import Carbon.HIToolbox
import CayhbCore

/// Tells the phone what the pointer looks like, and whether this Mac hides what is typed, as in a
/// password field. The system says neither by itself, so this keeps looking from begin to end.
final class Watch {
    private static let every = 0.1
    private static let after = 0.5 // an action may take so long to change the pointer
    private static let atLeast = 1.0 // it also changes by itself, when a window opens

    private let tell: (Message) -> Void
    private var timer: Timer?
    private var hidden: Bool?
    private var shape: Shape?
    private var looked = 0.0

    private let guarded = NSLock()
    private var acted = 0.0

    init(tell: @escaping (Message) -> Void) { self.tell = tell }

    /// The phone did something. On any thread; the rest is only for the main thread.
    func stir() {
        guarded.lock()
        acted = ProcessInfo.processInfo.systemUptime
        guarded.unlock()
    }

    func begin() {
        end()
        (hidden, shape, looked) = (nil, nil, 0)
        let timer = Timer(timeInterval: Self.every, repeats: true) { [weak self] _ in self?.look() }
        RunLoop.main.add(timer, forMode: .common) // also while a menu is open
        self.timer = timer
        look()
    }

    func end() {
        timer?.invalidate()
        timer = nil
    }

    private func look() {
        let hidden = IsSecureEventInputEnabled()
        if hidden != self.hidden {
            self.hidden = hidden
            tell(Message("secret", on: hidden ? true : nil))
        }
        let now = ProcessInfo.processInfo.systemUptime
        guarded.lock()
        let last = acted
        guarded.unlock()
        guard now < last + Self.after || now >= looked + Self.atLeast else { return }
        looked = now
        let shape = Shape.now()
        guard shape != self.shape else { return }
        self.shape = shape
        guard let png = shape.png() else { return tell(Message("cursor")) }
        tell(Message("cursor", x: shape.tip.x, y: shape.tip.y, w: shape.wide, h: shape.high, png: png))
    }
}

/// The pointer as the system draws it, in points and with twice as many pixels.
private struct Shape: Equatable {
    private static let most = 128 // points. A pointer made very large in the settings gets fewer pixels
    private static let mostBytes = 40_000 // what a phone takes in one message

    var tip = CGPoint.zero
    var wide = 0, high = 0
    private var across = 0, down = 0 // pixels
    private var pixels = Data()

    /// Empty if there is no pointer or if one cannot see it. Whoever holds the phone still has to.
    static func now() -> Shape {
        var shape = Shape()
        guard let cursor = NSCursor.currentSystem else { return shape }
        let size = cursor.image.size
        guard size.width >= 1, size.height >= 1 else { return shape }
        let scale = min(2, 2 * Double(most) / max(size.width, size.height))
        (shape.across, shape.down) = (Int((size.width * scale).rounded(.up)), Int((size.height * scale).rounded(.up)))
        guard let canvas = shape.canvas(), let bytes = canvas.bitmapData else { return Shape() }
        canvas.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: canvas)
        cursor.image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        shape.pixels = Data(bytes: bytes, count: canvas.bytesPerPlane)
        guard stride(from: 3, to: shape.pixels.count, by: 4).contains(where: { shape.pixels[$0] > 0 }) else { return Shape() }
        (shape.wide, shape.high, shape.tip) = (Int(size.width.rounded()), Int(size.height.rounded()), cursor.hotSpot)
        return shape
    }

    func png() -> Data? {
        guard !pixels.isEmpty, let canvas = canvas(), let bytes = canvas.bitmapData else { return nil }
        pixels.copyBytes(to: bytes, count: pixels.count)
        guard let png = canvas.representation(using: .png, properties: [:]), png.count <= Self.mostBytes else { return nil }
        return png
    }

    private func canvas() -> NSBitmapImageRep? {
        let canvas = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: across, pixelsHigh: down, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4 * across, bitsPerPixel: 32)
        if let canvas, let bytes = canvas.bitmapData { memset(bytes, 0, canvas.bytesPerPlane) }
        return canvas
    }
}
