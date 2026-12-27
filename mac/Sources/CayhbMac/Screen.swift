import CayhbCore
import CoreMedia
import Foundation
import ScreenCaptureKit

/// Captures the main display, from begin to end and never otherwise.
final class Screen: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "cayhb.screen", qos: .userInteractive)
    private lazy var encoder = Encoder(queue: queue) { [unowned self] in show($0) }
    private var show: (VideoFrame) -> Void = { _ in }
    private var stopped: () -> Void = {}
    private var number = 0 // of the capture, to notice that it is not wanted any more
    private var running = false
    private var stream: SCStream?
    private var settings = SCStreamConfiguration()
    private var rate = 0 // pictures a second, as the stream knows it

    /// stopped is called when the owner ends the capture with a button of the system.
    func connect(show: @escaping (VideoFrame) -> Void, stopped: @escaping () -> Void) {
        queue.sync { (self.show, self.stopped) = (show, stopped) }
    }

    func begin() {
        queue.async {
            self.running = true
            self.open()
        }
    }

    func end() {
        queue.async {
            self.running = false
            self.close()
            self.encoder.stop()
        }
    }

    func bitrate(_ kbps: Int) { queue.async { self.encoder.bitrate(kbps) } }
    func keyFrame() { queue.async { self.encoder.keyFrame() } }

    /// The display has another size now, or another display is the main one.
    func changed() {
        queue.async {
            guard self.running else { return }
            self.close()
            self.open()
        }
    }

    private func open() {
        number += 1
        let number = number
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
            self.queue.async {
                guard self.running, number == self.number else { return }
                guard let display = content?.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { return self.again() }
                self.start(display)
            }
        }
    }

    private func start(_ display: SCDisplay) {
        settings = SCStreamConfiguration()
        settings.width = display.width & ~1 // the encoder needs even numbers
        settings.height = display.height & ~1
        follow()
        settings.queueDepth = 5 // the encoder keeps the last one and may hold two more
        settings.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        settings.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        settings.colorSpaceName = CGColorSpace.sRGB
        settings.showsCursor = false // the phone draws it, without waiting for the network

        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: settings, delegate: self)
        self.stream = stream
        do { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue) } catch { return again() }
        stream.startCapture { error in
            self.queue.async {
                if self.stream !== stream {
                    stream.stopCapture { _ in } // it ended while it was starting
                } else if let error {
                    self.failed(error)
                }
            }
        }
    }

    /// Asks for as many pictures as the encoder can take now.
    private func follow() {
        rate = encoder.rate
        settings.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(rate))
    }

    private func close() {
        number += 1
        stream?.stopCapture { _ in }
        stream = nil
    }

    private func failed(_ error: Error) {
        if (error as? SCStreamError)?.code == .userStopped {
            running = false
            close()
            stopped()
        } else {
            again()
        }
    }

    private func again() {
        close()
        let number = number
        queue.asyncAfter(deadline: .now() + 1) {
            if self.running, number == self.number { self.open() }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async {
            if self.stream === stream { self.failed(error) }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard running, self.stream === stream, type == .screen,
              let notes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = notes.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue, // others mean: nothing new
              let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        encoder.show(pixels)
        guard rate != encoder.rate else { return }
        follow()
        stream.updateConfiguration(settings) { _ in }
    }
}
