// Throwaway: which pointer does the system show, seen from a program in the background?
import AppKit
_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)
func png(_ c: NSCursor) -> Data {
    let size = c.image.size
    let (w, h) = (Int((size.width * 2).rounded(.up)), Int((size.height * 2).rounded(.up)))
    guard w > 0, h > 0, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return Data() }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    c.image.draw(in: NSRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:]) ?? Data()
}
var seen: [Data: Int] = [:]
var last = -1
var (count, spent, drawn) = (0, 0.0, 0.0)
let screen = CGDisplayBounds(CGMainDisplayID())
let steps = 24
for i in 0..<(steps * steps) {
    let p = CGPoint(x: (Double(i % steps) + 0.5) / Double(steps) * screen.width, y: (Double(i / steps) + 0.5) / Double(steps) * screen.height)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    RunLoop.current.run(until: Date() + 0.04)
    let begin = Date()
    guard let c = NSCursor.currentSystem else { print("none at", p); continue }
    spent += Date().timeIntervalSince(begin)
    let again = Date()
    let data = png(c)
    drawn += Date().timeIntervalSince(again)
    count += 1
    if seen[data] == nil {
        seen[data] = seen.count
        print("POINTER \(seen[data]!) size \(c.image.size) spot \(c.hotSpot) reps \(c.image.representations.map { "\($0.pixelsWide)x\($0.pixelsHigh)" }) png \(data.count) \(data.base64EncodedString())")
    }
    if seen[data]! != last { last = seen[data]!; print("at", Int(p.x), Int(p.y), "pointer", last) }
}
print("reading \(spent / Double(count) * 1000) ms, drawing \(drawn / Double(count) * 1000) ms")
