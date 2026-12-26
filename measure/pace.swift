// Throwaway: how does the capture behave when its rate changes while it runs?
import AppKit
import ScreenCaptureKit

final class Moving: NSView {
    var x = 0.0
    override func draw(_ r: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        NSColor.black.setFill(); NSRect(x: x, y: 0, width: 60, height: bounds.height).fill()
    }
}
final class Out: NSObject, SCStreamOutput {
    var times: [Double] = []
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let n = CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]], n.first?[.status] as? Int == 0 else { return }
        times.append(ProcessInfo.processInfo.systemUptime)
    }
}
func settings(_ d: SCDisplay, _ fps: Int32) -> SCStreamConfiguration {
    let s = SCStreamConfiguration()
    (s.width, s.height) = (d.width & ~1, d.height & ~1)
    s.minimumFrameInterval = CMTime(value: 1, timescale: fps)
    s.queueDepth = 5
    s.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    s.showsCursor = false
    return s
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 800, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
let view = Moving()
window.contentView = view
window.level = .floating
window.makeKeyAndOrderFront(nil)
var drawn = 0
let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in view.x = (view.x + 7).truncatingRemainder(dividingBy: 740); view.needsDisplay = true; drawn += 1 }
RunLoop.main.add(timer, forMode: .common)
Task {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    let display = content.displays[0]
    let out = Out()
    let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: settings(display, 30), delegate: nil)
    let queue = DispatchQueue(label: "out", qos: .userInteractive)
    try stream.addStreamOutput(out, type: .screen, sampleHandlerQueue: queue)
    try await stream.startCapture()
    try await Task.sleep(nanoseconds: 1_500_000_000)
    for fps in [30, 60, 30, 60, 30] as [Int32] {
        let before = queue.sync { out.times.count }
        let begin = ProcessInfo.processInfo.systemUptime
        try await stream.updateConfiguration(settings(display, fps))
        let took = ProcessInfo.processInfo.systemUptime - begin
        let first = drawn
        try await Task.sleep(nanoseconds: 3_000_000_000)
        let times = queue.sync { Array(out.times[max(0, before - 1)...]) }
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        let half = times.filter { $0 > begin + 1 && $0 < begin + 3 }.count
        print("rate \(fps): change took \(Int(took * 1000)) ms, pictures/s \(half / 2), drawn/s \((drawn - first) / 3), gaps right after \(gaps.prefix(12).map { Int($0 * 1000) }), longest later \(Int((gaps.dropFirst(12).max() ?? 0) * 1000))")
    }
    exit(0)
}
app.run()
