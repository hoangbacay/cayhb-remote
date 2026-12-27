import CayhbCore
import CoreMedia
import Foundation
import VideoToolbox

/// Turns pictures of the screen into H.264. Everything happens on the queue that it gets.
final class Encoder {
    /// Pictures a second that it can take now.
    var rate: Int { pace.rate }

    private static let atOnce = 2 // pictures inside the encoder; more would only wait there
    private static let patience = 0.1 // seconds for a picture to come out again
    private static let repeats = 5 // a still picture is sent again, sharper each time
    private static let pause = 0.2 // seconds between those

    private let queue: DispatchQueue
    private let profile: CFString
    private let deliver: (VideoFrame) -> Void

    private var session: VTCompressionSession?
    private var number = 0 // of the session, to ignore what comes out of an old one
    private var width = 0, height = 0
    private var kbps = 0
    private var last: CVPixelBuffer?
    private var whole = true // the next picture must not build on earlier ones
    private var inside: [Int: Double] = [:] // since when, by turn
    private var pace = Pace()
    private var expected = 0 // pictures a second, as the session knows it
    private var late = false // there was no room for the last picture
    private var came = false // a picture has come out of this session
    private var keeps = false // this encoder gives a picture back only when it is pushed
    private var turn = 0
    private var left = 0 // repeats
    private var clock = CMTime.zero

    /// Every browser can show the baseline profile.
    init(queue: DispatchQueue, profile: CFString = kVTProfileLevel_H264_Baseline_AutoLevel, deliver: @escaping (VideoFrame) -> Void) {
        self.queue = queue
        self.profile = profile
        self.deliver = deliver
    }

    /// The screen looks different now.
    func show(_ pixels: CVPixelBuffer) {
        let system = ProcessInfo.processInfo
        let hot = system.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue || system.isLowPowerModeEnabled
        pace.came(system.systemUptime, hot: hot)
        last = pixels
        left = Self.repeats
        encode()
    }

    /// Sends the whole picture, also if the screen stands still.
    func keyFrame() {
        whole = true
        left = Self.repeats
        encode()
    }

    /// 0 means: no pictures until another number comes.
    func bitrate(_ kbps: Int) {
        let paused = self.kbps == 0
        self.kbps = kbps
        pace.network(kbps: kbps)
        if kbps > 0, let session { limit(session) }
        if paused { keyFrame() }
    }

    func stop() {
        close()
        kbps = 0
        last = nil
        pace = Pace()
    }

    private func encode() {
        guard kbps > 0, let last else { return }
        guard inside.count < Self.atOnce else {
            late = true
            pace.late(ProcessInfo.processInfo.systemUptime)
            return
        }
        late = false
        guard let session = session(for: last) else { return }
        let time = max(CMClockGetTime(CMClockGetHostTimeClock()), clock + CMTime(value: 1, timescale: 1000))
        clock = time
        let options = whole ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        whole = false
        turn += 1
        inside[turn] = ProcessInfo.processInfo.systemUptime
        let (number, turn) = (number, turn)
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: last, presentationTimeStamp: time, duration: .invalid, frameProperties: options, infoFlagsOut: nil
        ) { status, _, sample in
            self.queue.async { self.finished(number, turn, status, sample) }
        }
        if status != noErr { finished(number, turn, status, nil) }

        if keeps {
            push(number, turn)
        } else {
            queue.asyncAfter(deadline: .now() + Self.patience) { [weak self] in self?.push(number, turn) }
        }
        queue.asyncAfter(deadline: .now() + Self.pause) { [weak self] in
            guard let self, turn == self.turn, self.left > 0 else { return }
            self.left -= 1
            self.encode()
        }
    }

    /// Some encoders keep a few pictures until more come. None may come: the screen stands still, or
    /// there is no more room inside. Waiting for them would make each picture late, so once an encoder
    /// is known to do that, it is pushed at once. The first picture of a session is slow anywhere.
    private func push(_ number: Int, _ turn: Int) {
        guard number == self.number, inside[turn] != nil, let session else { return }
        keeps = keeps || came
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    }

    private func finished(_ number: Int, _ turn: Int, _ status: OSStatus, _ sample: CMSampleBuffer?) {
        guard number == self.number else { return }
        let since = inside.removeValue(forKey: turn)
        guard status == noErr else { return close() } // the next picture starts a new session
        let now = ProcessInfo.processInfo.systemUptime
        pace.done(now, took: now - (since ?? now))
        came = true
        if let sample, let picture = Self.picture(sample) { deliver(picture) }
        if late { encode() }
    }

    private func session(for pixels: CVPixelBuffer) -> VTCompressionSession? {
        let (w, h) = (CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels))
        if let session, (w, h) == (width, height) {
            if expected != rate { expect(session) }
            return session
        }
        close()
        var made: VTCompressionSession?
        VTCompressionSessionCreate(
            allocator: nil, width: Int32(w), height: Int32(h), codecType: kCMVideoCodecType_H264,
            encoderSpecification: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true] as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &made)
        guard let made else { return nil }
        for (key, value) in [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_ProfileLevel: profile,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            // Whole pictures are big. The phone asks for one when it needs it.
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 7200,
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 240,
            kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_sRGB,
            kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
        ] as [CFString: Any] {
            VTSessionSetProperty(made, key: key, value: value as CFTypeRef)
        }
        // Keep as few pictures inside as this encoder can do with. Some refuse all of these.
        _ = (0...2).first { VTSessionSetProperty(made, key: kVTCompressionPropertyKey_MaxFrameDelayCount, value: $0 as CFNumber) == noErr }
        limit(made)
        expect(made)
        (session, width, height, whole) = (made, w, h, true)
        return made
    }

    private func limit(_ session: VTCompressionSession) {
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: kbps * 1000 as CFNumber)
        let bytes = kbps * 1000 / 8 * 3 / 2 // in any second
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits, value: [bytes, 1] as CFArray)
    }

    private func expect(_ session: VTCompressionSession) {
        expected = rate
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: expected as CFNumber)
    }

    private func close() {
        if let session { VTCompressionSessionInvalidate(session) }
        session = nil
        number += 1
        (inside, late, came, whole) = ([:], false, false, true)
    }

    private static func picture(_ sample: CMSampleBuffer) -> VideoFrame? {
        guard let format = CMSampleBufferGetFormatDescription(sample),
              let units = try? CMSampleBufferGetDataBuffer(sample)?.dataBytes() else { return nil }
        let notes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let whole = notes?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
        guard let data = annexB(units, before: whole ? parameterSets(format) : []) else { return nil }
        let time = CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(sample), timescale: 1_000_000, method: .default)
        return VideoFrame(key: whole, micros: UInt64(time.value), data: data)
    }

    private static func parameterSets(_ format: CMFormatDescription) -> [Data] {
        var sets: [Data] = []
        var count = 1
        while sets.count < count {
            var start: UnsafePointer<UInt8>?
            var size = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: sets.count, parameterSetPointerOut: &start, parameterSetSizeOut: &size,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
            guard status == noErr, let start else { return [] }
            sets.append(Data(bytes: start, count: size))
        }
        return sets
    }
}
