import CayhbCore
import CoreGraphics

/// The pointer on the main display. Positions are fractions of it.
final class Pointer {
    private let source = Injected.source()
    private var rest = (x: 0.0, y: 0.0) // of a scroll, less than a pixel

    private var area: CGRect { CGDisplayBounds(CGMainDisplayID()) }

    var place: (x: Double, y: Double) {
        let (area, now) = (area, CGEvent(source: nil)?.location ?? .zero)
        func part(_ value: CGFloat, _ from: CGFloat, _ size: CGFloat) -> Double { min(max((value - from) / (size - 1), 0), 1) }
        return (part(now.x, area.minX, area.width), part(now.y, area.minY, area.height))
    }

    func move(x: Double, y: Double, holding: Button?) {
        let kind: CGEventType
        switch holding {
        case nil: kind = .mouseMoved
        case .left: kind = .leftMouseDragged
        case .right: kind = .rightMouseDragged
        }
        Injected.post(event(kind, x, y, holding ?? .left))
    }

    func button(_ button: Button, down: Bool, x: Double, y: Double, clicks: Int, flags: Flags) {
        let kind: CGEventType = button == .left ? (down ? .leftMouseDown : .leftMouseUp) : (down ? .rightMouseDown : .rightMouseUp)
        let event = event(kind, x, y, button)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        event?.flags = CGEventFlags(flags)
        Injected.post(event)
    }

    /// Positive y shows what is further down.
    func scroll(x: Double, y: Double) {
        rest = (rest.x - x, rest.y - y)
        let whole = (x: rest.x.rounded(.towardZero), y: rest.y.rounded(.towardZero))
        guard whole != (0, 0) else { return }
        rest = (rest.x - whole.x, rest.y - whole.y)
        let event = CGEvent(
            scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(whole.y), wheel2: Int32(whole.x), wheel3: 0)
        event?.flags = [] // a new event still has some of the click before, and Command would zoom
        Injected.post(event)
    }

    private func event(_ kind: CGEventType, _ x: Double, _ y: Double, _ button: Button) -> CGEvent? {
        let area = area
        let point = CGPoint(x: area.minX + x * (area.width - 1), y: area.minY + y * (area.height - 1))
        let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: point, mouseButton: button == .left ? .left : .right)
        event?.flags = []
        return event
    }
}
