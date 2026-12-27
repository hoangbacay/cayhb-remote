import Foundation
import XCTest
@testable import CayhbCore

final class LinkTests: XCTestCase {
    /// Files that internal/link writes and reads in its own tests.
    private func shared(_ name: String) throws -> Data {
        var folder = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { folder.deleteLastPathComponent() }
        return try Data(contentsOf: folder.appendingPathComponent("internal/link/testdata/\(name)"))
    }

    private func pipe(_ bytes: Data) throws -> FrameReader {
        let pipe = Pipe()
        DispatchQueue.global().async {
            try? pipe.fileHandleForWriting.write(contentsOf: bytes)
            try? pipe.fileHandleForWriting.close()
        }
        kept.append(pipe)
        return FrameReader(pipe.fileHandleForReading)
    }
    private var kept: [Pipe] = []
    private let phone = Device(id: "d1", name: "iPhone", keyId: Data([1, 0xfe]), key: Data([4, 0xff]), cookieHash: Data([0xfb, 0xff]), added: 1_800_000_000)

    func testReadsWhatTheNetworkPartWrites() throws {
        let reader = try pipe(shared("to-mac.bin"))
        var got: [Message] = []
        while let m = try reader.next() { got.append(m) }
        XCTAssertEqual(got, [
            Message("ready"),
            Message("pair-code", code: "0123456789", seconds: 120),
            Message("pair-ask", id: "abc", name: "iPhone của tôi"),
            Message("pair-done", id: "abc", allow: true),
            Message("pair-key", id: "abc", device: phone),
            Message("session", on: true, round: 3, id: "d1", name: "iPhone", proof: Proof(clientData: Data([0x7b, 0xfe]), authData: Data([0xff]), signature: Data([0x30, 0xfb]))),
            Message("session", on: true, round: 3, name: "iPad"),
            Message("input", input: Input(t: "text", s: "Tiếng Việt 👨‍👩‍👧‍👦 \"/\\ ", q: 1)),
            Message("input", input: Input(t: "key", k: 36, f: 9, down: true, q: 2)),
            Message("input", input: Input(t: "move", x: 0.25, y: 1, n: 7, q: 2)),
            Message("bitrate", kbps: 4000),
            Message("session", round: 3),
        ])
    }

    func testWritesWhatTheNetworkPartReads() throws {
        var out = Data()
        for m in [
            Message("access", on: true, round: 3, challenge: Data([0xfb, 0xff, 0])),
            Message("challenge", round: 3, challenge: Data([0xfe, 1])),
            Message("pair-open"),
            Message("pair-answer", id: "abc", digits: "001234", allow: true, keep: true),
            Message("devices", devices: [phone]),
            Message("devices"),
            Message("pair-kept", id: "abc", allow: true),
            Message("screen", w: 1440, h: 900),
            Message("pointer", x: 0.5, y: 0.25),
            Message("cursor", x: 4, y: 8.5, w: 17, h: 23, png: Data([0x89, 0x50, 0xff, 0])),
            Message("secret", on: true),
            Message("access"),
        ] { out.append(try frame(m)) }
        out.append(frame(VideoFrame(key: true, micros: 1_234_567, data: Data([0, 0, 0, 1, 0x65, 0xff]))))
        out.append(frame(VideoFrame(key: false, micros: 1_267_900, data: Data([0, 0, 0, 1, 0x41, 0x00]))))
        XCTAssertEqual(out, try shared("from-mac.bin"))
    }

    func testRefusesABrokenPipe() throws {
        let whole = try frame(Message("ready"))
        XCTAssertThrowsError(try pipe(whole.dropLast()).next(), "cut in the body")
        XCTAssertThrowsError(try pipe(whole.prefix(3)).next(), "cut in the head")
        XCTAssertNil(try pipe(Data()).next())
        XCTAssertThrowsError(try pipe(Data([0x56, 0, 0, 0, 13]) + Data(#"{"t":"ready"}"#.utf8)).next(), "a picture for the Mac")
        // The biggest message is fine, one byte more is not.
        func padded(_ size: Int) -> Data { Data([0x4a]) + bigEndian(UInt32(size)) + Data(#"{"t":"ready"}"#.utf8) + Data(repeating: 0x20, count: size - 13) }
        XCTAssertEqual(try pipe(padded(8 << 20)).next(), Message("ready"))
        XCTAssertThrowsError(try pipe(padded(8 << 20 + 1)).next(), "too big")
        XCTAssertThrowsError(try pipe(Data([0x4a, 0, 0, 0, 2]) + Data("{}".utf8)).next(), "no type")
    }

    func testInputOutOfRangeIsNotValid() {
        for ok in [
            Input(t: "move", x: 0, y: 1), Input(t: "down", x: 0.5, y: 0.5, b: 1, f: 15), Input(t: "up", x: 0.5, y: 0.5),
            Input(t: "wheel", x: -1000, y: 1000), Input(t: "key", k: 126, down: true), Input(t: "text", s: "ế"),
            Input(t: "erase", n: 200), Input(t: "reset"),
        ] { XCTAssertTrue(ok.valid, "\(ok)") }
        for bad in [
            Input(t: "move", x: 1.01), Input(t: "move", x: .nan), Input(t: "down", y: -0.1), Input(t: "down", b: 2), Input(t: "up", f: 16),
            Input(t: "wheel", x: 1001), Input(t: "wheel", y: .infinity), Input(t: "key", k: 127), Input(t: "key", k: -1), Input(t: "key", f: -1),
            Input(t: "text"), Input(t: "text", s: ""), Input(t: "text", s: "a\nb"), Input(t: "text", s: "\u{85}"),
            Input(t: "text", s: String(repeating: "a", count: 2001)), Input(t: "erase"), Input(t: "erase", n: 201), Input(t: "run"),
        ] { XCTAssertFalse(bad.valid, "\(bad)") }
    }

    func testOutboxNeverMakesTheCameraWait() throws {
        let pipe = Pipe() // nobody reads
        let outbox = Outbox(pipe.fileHandleForWriting) {}
        let big = VideoFrame(key: false, micros: 0, data: Data(count: 1 << 20))
        let start = Date()
        var taken = 0
        for _ in 0..<50 where outbox.send(big) { taken += 1 }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        XCTAssertGreaterThan(taken, 0)
        XCTAssertLessThan(taken, 10, "pictures pile up")
        outbox.send(Message("access")) // messages are never dropped

        let reader = FrameSkipper(handle: pipe.fileHandleForReading)
        XCTAssertEqual(try reader.messagesAfter(pictures: taken), [Message("access")])
        XCTAssertTrue(outbox.send(big), "takes pictures again")
    }

    func testOutboxTellsOnceWhenTheNetworkPartIsGone() throws {
        let pipe = Pipe()
        try pipe.fileHandleForReading.close()
        let calls = Shared(0)
        let outbox = Outbox(pipe.fileHandleForWriting) { calls.change { $0 += 1 } }
        for _ in 0..<3 { outbox.send(Message("access")) }
        let end = Date() + 5
        while calls.value == 0 && Date() < end { Thread.sleep(forTimeInterval: 0.01) }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(calls.value, 1)
    }
}

/// Reads frames without looking into pictures.
private struct FrameSkipper {
    let handle: FileHandle

    func messagesAfter(pictures: Int) throws -> [Message] {
        for i in 0...pictures {
            let head = try XCTUnwrap(handle.read(upToCount: 5))
            let size = head.dropFirst().reduce(0) { $0 << 8 | Int($1) }
            let body = try XCTUnwrap(handle.read(upToCount: size))
            if head.first == UInt8(ascii: "J") {
                XCTAssertEqual(i, pictures)
                return [try JSONDecoder().decode(Message.self, from: body)]
            }
        }
        return []
    }
}
