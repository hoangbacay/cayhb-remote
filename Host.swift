import AppKit
import ScreenCaptureKit
import CoreImage
import CoreMedia

let out = FileHandle.standardOutput
func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
let queue = DispatchQueue(label: "cayhb.frames")
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    let ci = CIContext()
    var active = false
    var ready = false
    var dirty = false
    var latest: CVPixelBuffer?
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        log(error.localizedDescription); exit(1)
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        latest = pixel; dirty = true
        send()
    }
    func send() {
        guard active, ready, dirty, let pixel = latest else { return }
        let source = CIImage(cvPixelBuffer: pixel)
        let scale = min(1, 1440 / source.extent.width)
        let image = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let data = ci.jpegRepresentation(of: image, colorSpace: CGColorSpaceCreateDeviceRGB(),
          options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.65]) else { return }
        dirty = false; ready = false
        var n = UInt32(data.count).bigEndian
        out.write(Data(bytes: &n, count: 4)); out.write(data)
    }
}
let capture = Capture()
struct Input: Decodable {
    let t: String
    var x,y: Double?
    var b,k,f: Int?
    var down: Bool?
    var s: String?
}
var held = Set<CGKeyCode>()
var button: Int?
var point = CGPoint.zero
var lastClick = Date.distantPast
var lastPoint = CGPoint.zero
var clicks = 0
func key(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
    let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
    e?.flags = flags; e?.post(tap: .cghidEventTap)
    if down { held.insert(code) } else { held.remove(code) }
}
func mouse(_ kind: CGEventType, _ right: Bool, _ flags: CGEventFlags) {
    let e = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point,
                    mouseButton: right ? .right : .left)
    e?.flags = flags
    if kind != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks)) }
    e?.post(tap: .cghidEventTap)
}
func handle(_ m: Input) {
    let flags = CGEventFlags(rawValue: UInt64((m.f ?? 0) & 15) << 17)
    switch m.t {
    case "start","ack","stop":
        queue.async {
            if m.t == "start" { capture.dirty = true }
            capture.active = m.t != "stop"; capture.ready = true; capture.send()
        }
        if m.t != "stop" { return }
        fallthrough
    case "reset":
        for k in Array(held) { key(k,false,[]) }
        if let b = button { mouse(b == 1 ? .rightMouseUp : .leftMouseUp,b == 1,[]); button = nil }
    case "key":
        if let k = m.k, (0...126).contains(k) { key(UInt16(k),m.down == true,flags) }
    case "text":
        for c in (m.s ?? "").precomposedStringWithCanonicalMapping {
            let u = Array(String(c).utf16)
            guard u.count <= 20 else { continue }
            for d in [true,false] {
                let e = CGEvent(keyboardEventSource: nil,virtualKey: 0,keyDown: d)
                e?.flags = []; e?.keyboardSetUnicodeString(stringLength: u.count,unicodeString: u)
                e?.post(tap: .cghidEventTap)
            }
        }
    case "wheel":
        func delta(_ v: Double?) -> Int32 { Int32(max(-1000,min(1000,-(v ?? 0)))) }
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                wheel1: delta(m.y),wheel2: delta(m.x),wheel3: 0)?.post(tap: .cghidEventTap)
    case "move","down","up":
        guard let x = m.x, let y = m.y, (0...1).contains(x), (0...1).contains(y) else { return }
        let r = CGDisplayBounds(CGMainDisplayID())
        point = CGPoint(x: x*(r.width-1),y: y*(r.height-1))
        if m.t == "down", button == nil {
            button = m.b == 1 ? 1 : 0
            clicks = Date().timeIntervalSince(lastClick) < 0.45 && hypot(point.x-lastPoint.x,point.y-lastPoint.y) < 5 ? clicks+1 : 1
            lastClick = Date(); lastPoint = point
            mouse(button == 1 ? .rightMouseDown : .leftMouseDown,button == 1,flags)
        } else if m.t == "up", let b = button {
            mouse(b == 1 ? .rightMouseUp : .leftMouseUp,b == 1,flags); button = nil
        } else if m.t == "move" {
            mouse(button == nil ? .mouseMoved : (button == 1 ? .rightMouseDragged : .leftMouseDragged),button == 1,flags)
        }
    default: break
    }
}
var stream: SCStream?
Task { @MainActor in
    guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess(),
          AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary)
    else { log("Allow Screen Recording and Accessibility, then restart the host."); exit(1) }
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { exit(1) }
        let config = SCStreamConfiguration()
        config.width = display.width; config.height = display.height
        config.minimumFrameInterval = CMTime(value: 1,timescale: 30)
        config.queueDepth = 3; config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let s = SCStream(filter: SCContentFilter(display: display,excludingWindows: []),configuration: config,delegate: capture)
        stream = s
        try s.addStreamOutput(capture,type: .screen,sampleHandlerQueue: queue)
        try await s.startCapture()
        log("Capture ready")
        DispatchQueue.global().async {
            while let line = readLine() {
                if let m = try? JSONDecoder().decode(Input.self,from: Data(line.utf8)) { handle(m) }
            }
            handle(Input(t:"reset")); exit(0)
        }
    } catch { log(error.localizedDescription); exit(1) }
}
RunLoop.main.run()
