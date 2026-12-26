import CayhbCore
import CoreMedia
import VideoToolbox
import XCTest
@testable import CayhbMac

final class EncoderTests: XCTestCase {
    private let queue = DispatchQueue(label: "test")
    private var encoder: Encoder!
    private var pictures: [VideoFrame] = [] // only on the queue

    override func setUp() {
        pictures = []
        encoder = Encoder(queue: queue) { [unowned self] in pictures.append($0) }
    }

    override func tearDown() {
        queue.sync { encoder.stop() }
    }

    /// A gray screen with a bright square.
    private func pixels(at x: Int, width: Int = 640, height: Int = 400) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        let pixels = made!
        CVPixelBufferLockBaseAddress(pixels, [])
        for plane in 0..<2 {
            let stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, plane)
            let bytes = CVPixelBufferGetBaseAddressOfPlane(pixels, plane)!.assumingMemoryBound(to: UInt8.self)
            for row in 0..<CVPixelBufferGetHeightOfPlane(pixels, plane) {
                for column in 0..<stride {
                    let inside = plane == 0 && (x..<x + 100).contains(column) && (100..<200).contains(row)
                    bytes[row * stride + column] = inside ? 220 : 128
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        return pixels
    }

    /// Kinds of the units in a picture: 7 and 8 describe the video, 5 is a whole picture, 1 builds on earlier ones.
    private func kinds(_ picture: VideoFrame) -> [UInt8] {
        let bytes = [UInt8](picture.data)
        return bytes.indices.dropFirst(4).filter { bytes[$0 - 4..<$0].elementsEqual([0, 0, 0, 1]) }.map { bytes[$0] & 31 }
    }

    private func wait(for count: Int, _ line: UInt = #line) -> [VideoFrame] {
        let end = Date() + 5
        while queue.sync(execute: { pictures.count }) < count && Date() < end { Thread.sleep(forTimeInterval: 0.005) }
        let got = queue.sync { pictures }
        XCTAssertGreaterThanOrEqual(got.count, count, line: line)
        return got
    }

    func testFirstPictureIsWholeAndTheOthersAreSmall() {
        queue.sync { encoder.bitrate(4000) }
        for i in 0..<20 {
            queue.sync { encoder.show(pixels(at: i * 8)) }
            _ = wait(for: i + 1)
        }
        let got = wait(for: 20)
        XCTAssertTrue(got[0].key)
        XCTAssertEqual(kinds(got[0]).filter { $0 != 6 }.prefix(3), [7, 8, 5])
        for (before, picture) in zip(got, got.dropFirst()) {
            XCTAssertFalse(picture.key)
            XCTAssertTrue(kinds(picture).allSatisfy { $0 == 1 || $0 == 6 }, "\(kinds(picture))")
            XCTAssertGreaterThan(picture.micros, before.micros)
        }
    }

    func testNothingWithoutABitrate() {
        queue.sync { encoder.show(pixels(at: 0)) }
        Thread.sleep(forTimeInterval: 0.5)
        queue.sync { XCTAssertEqual(pictures.count, 0) }
        queue.sync { encoder.bitrate(1000) }
        XCTAssertTrue(wait(for: 1)[0].key, "the last picture comes as soon as it may")
        queue.sync { encoder.bitrate(0) }
        Thread.sleep(forTimeInterval: 0.1)
        let count = queue.sync { pictures.count }
        queue.sync { encoder.show(pixels(at: 50)) }
        Thread.sleep(forTimeInterval: 0.5)
        queue.sync { XCTAssertEqual(pictures.count, count) }
    }

    func testAStillScreenGetsSharperAndThenRests() {
        queue.sync {
            encoder.bitrate(500)
            encoder.show(pixels(at: 0))
        }
        Thread.sleep(forTimeInterval: 2)
        let count = queue.sync { pictures.count }
        XCTAssertEqual(count, 6)
        queue.sync { encoder.keyFrame() }
        let got = wait(for: count + 1)
        XCTAssertTrue(got[count].key, "a whole picture although the screen stands still")
    }

    func testAnotherSizeStartsWithAWholePicture() {
        queue.sync {
            encoder.bitrate(2000)
            encoder.show(pixels(at: 0))
        }
        let count = wait(for: 1).count
        queue.sync { encoder.show(pixels(at: 0, width: 800, height: 600)) }
        let end = Date() + 5
        while queue.sync(execute: { !pictures.dropFirst(count).contains { $0.key } }) && Date() < end { Thread.sleep(forTimeInterval: 0.01) }
        queue.sync { XCTAssertTrue(pictures.dropFirst(count).contains { $0.key }) }
    }

    /// With this profile the encoder of the system keeps more pictures than may be inside. The one in
    /// an older Mac may do so with every profile.
    func testPicturesComeOutOfAnEncoderThatKeepsSome() {
        encoder = Encoder(queue: queue, profile: kVTProfileLevel_H264_High_AutoLevel) { [unowned self] in pictures.append($0) }
        queue.sync { encoder.bitrate(4000) }
        for i in 0..<10 {
            queue.sync { encoder.show(pixels(at: i * 8)) }
            _ = wait(for: i + 1)
        }
    }

    /// Such an encoder is pushed after 100 ms. Once that is known, no picture may wait for it any more.
    func testAnEncoderThatKeepsSomeIsFastToo() {
        var waits: [Int] = [] // of the pictures inside, in ms, only on the queue
        encoder = Encoder(queue: queue, profile: kVTProfileLevel_H264_High_AutoLevel) {
            waits.append(Int(CMClockGetTime(CMClockGetHostTimeClock()).seconds * 1000) - Int($0.micros / 1000))
        }
        let screen = (0..<10).map { pixels(at: $0 * 60, width: 1440, height: 900) }
        queue.sync {
            encoder.bitrate(4000)
            encoder.show(screen[0])
        }
        let limit = Date() + 10
        while queue.sync(execute: { waits.isEmpty }) && Date() < limit { Thread.sleep(forTimeInterval: 0.01) }
        queue.sync { waits = [] } // of a start, which is slow anywhere
        let start = Date()
        for i in 0..<60 { // two seconds
            queue.async { self.encoder.show(screen[i % 10]) }
            Thread.sleep(until: start + Double(i + 1) / 30)
        }
        let got = queue.sync { waits }
        print("\(got.count) of 60 pictures came out, after \(got) ms")
        XCTAssertLessThan(got.sorted()[got.count / 2], 100)
    }

    func testPicturesDoNotWaitInTheEncoder() {
        queue.sync { encoder.bitrate(4000) }
        var times: [Int] = []
        for i in 0..<30 {
            let pixels = pixels(at: i * 8, width: 1440, height: 900)
            let start = Date()
            queue.sync { encoder.show(pixels) }
            _ = wait(for: i + 1)
            times.append(Int(Date().timeIntervalSince(start) * 1000))
        }
        print("pictures took \(times) ms")
        // One that waits comes out with the next one, 200 ms later. A busy Mac makes only a few slow.
        XCTAssertLessThan(times.sorted()[15], 100)
    }
}
