import Foundation

// The private pipe to the network part. Each frame is one byte of kind, four bytes of big-endian
// length and the body. internal/link has the other end in Go.

let maxFrame = 8 << 20
private let jsonKind = UInt8(ascii: "J")
private let pictureKind = UInt8(ascii: "V")

public enum LinkError: Error { case broken }

/// Every message in either direction. t names it; each message uses only some fields.
public struct Message: Codable, Equatable {
    public var t: String
    public var on: Bool?
    public var round: UInt64?
    public var id, name, code, digits, error: String?
    public var seconds, kbps, w, h: Int?
    public var allow, keep: Bool?
    public var x, y: Double?
    public var png: Data? // the pointer as this Mac draws it
    public var challenge: Data? // what the keys of devices have to sign now
    public var proof: Proof?
    public var device: Device?
    public var devices: [Device]?
    public var input: Input?

    public init(
        _ t: String, on: Bool? = nil, round: UInt64? = nil, id: String? = nil, name: String? = nil, code: String? = nil,
        seconds: Int? = nil, digits: String? = nil, allow: Bool? = nil, keep: Bool? = nil, kbps: Int? = nil,
        x: Double? = nil, y: Double? = nil, w: Int? = nil, h: Int? = nil, png: Data? = nil, error: String? = nil,
        challenge: Data? = nil, proof: Proof? = nil, device: Device? = nil, devices: [Device]? = nil, input: Input? = nil
    ) {
        (self.t, self.on, self.round, self.id, self.name, self.code) = (t, on, round, id, name, code)
        (self.seconds, self.digits, self.allow, self.keep, self.kbps) = (seconds, digits, allow, keep, kbps)
        (self.x, self.y, self.w, self.h, self.png, self.error) = (x, y, w, h, png, error)
        (self.challenge, self.proof, self.device, self.devices, self.input) = (challenge, proof, device, devices, input)
    }
}

/// One action on the phone. Positions are fractions of the screen.
public struct Input: Codable, Equatable {
    public var t: String
    public var x = 0.0, y = 0.0
    public var b = 0 // 0 left, 1 right
    public var k = 0 // virtual key code
    public var f = 0 // Flags
    public var n = 0 // characters to erase
    public var down = false
    public var s = ""
    public var q: UInt64 = 0

    public init(t: String, x: Double = 0, y: Double = 0, b: Int = 0, k: Int = 0, f: Int = 0, n: Int = 0, down: Bool = false, s: String = "", q: UInt64 = 0) {
        (self.t, self.x, self.y, self.b, self.k, self.f, self.n, self.down, self.s, self.q) = (t, x, y, b, k, f, n, down, s, q)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        t = try c.decode(String.self, forKey: .t)
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        b = try c.decodeIfPresent(Int.self, forKey: .b) ?? 0
        k = try c.decodeIfPresent(Int.self, forKey: .k) ?? 0
        f = try c.decodeIfPresent(Int.self, forKey: .f) ?? 0
        n = try c.decodeIfPresent(Int.self, forKey: .n) ?? 0
        down = try c.decodeIfPresent(Bool.self, forKey: .down) ?? false
        s = try c.decodeIfPresent(String.self, forKey: .s) ?? ""
        q = try c.decodeIfPresent(UInt64.self, forKey: .q) ?? 0
    }

    /// The network part checks the same, but this Mac does not rely on it.
    var valid: Bool {
        let onScreen = (0...1).contains(x) && (0...1).contains(y)
        switch t {
        case "move": return onScreen
        case "down", "up": return onScreen && (0...1).contains(b) && (0...15).contains(f)
        case "wheel": return (-1000...1000).contains(x) && (-1000...1000).contains(y)
        case "key": return (0...126).contains(k) && (0...15).contains(f)
        case "text":
            return (1...2000).contains(s.utf8.count) && !s.unicodeScalars.contains { $0.properties.generalCategory == .control }
        case "erase": return (1...200).contains(n)
        case "reset": return true
        default: return false
        }
    }
}

/// One encoded picture with start codes. micros is when the screen was captured.
public struct VideoFrame: Equatable {
    public var key: Bool
    public var micros: UInt64
    public var data: Data

    public init(key: Bool, micros: UInt64, data: Data) {
        (self.key, self.micros, self.data) = (key, micros, data)
    }
}

#if canImport(Darwin)
private let systemWrite = Darwin.write
#else
private let systemWrite = Glibc.write
#endif

func bigEndian<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }

func frame(_ message: Message) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let body = try encoder.encode(message)
    return Data([jsonKind]) + bigEndian(UInt32(body.count)) + body
}

func frame(_ picture: VideoFrame) -> Data {
    var out = Data(capacity: 14 + picture.data.count)
    out.append(pictureKind)
    out.append(bigEndian(UInt32(9 + picture.data.count)))
    out.append(picture.key ? 1 : 0)
    out.append(bigEndian(picture.micros))
    out.append(picture.data)
    return out
}

/// Reads what the network part says. Only one thread may use it.
public final class FrameReader {
    private let handle: FileHandle // keeps the pipe open

    public init(_ handle: FileHandle) { self.handle = handle }

    /// Waits for the next message. nil means that the network part has closed the pipe.
    public func next() throws -> Message? {
        guard let head = try take(5, mayEnd: true) else { return nil }
        let size = head.dropFirst().reduce(0) { $0 << 8 | Int($1) }
        guard head[0] == jsonKind, size <= maxFrame, let body = try take(size, mayEnd: false) else { throw LinkError.broken }
        return try JSONDecoder().decode(Message.self, from: body)
    }

    private func take(_ count: Int, mayEnd: Bool) throws -> Data? {
        var bytes = [UInt8](repeating: 0, count: count)
        var have = 0
        while have < count {
            let n = bytes.withUnsafeMutableBytes { read(handle.fileDescriptor, $0.baseAddress! + have, count - have) }
            if n < 0 && errno == EINTR { continue }
            if n == 0 && have == 0 && mayEnd { return nil }
            guard n > 0 else { throw LinkError.broken }
            have += n
        }
        return Data(bytes)
    }
}

/// Writes to the network part on its own thread, so that nobody has to wait for the pipe.
public final class Outbox {
    private static let mostPictures = 3

    private let handle: FileHandle // keeps the pipe open
    private let failed: () -> Void
    private let queue = DispatchQueue(label: "cayhb.outbox", qos: .userInteractive)
    private let lock = NSLock()
    private var pictures = 0 // not written yet
    private var broken = false // only on the queue

    /// failed is called once, when the network part is gone.
    public init(_ handle: FileHandle, failed: @escaping () -> Void) {
        self.handle = handle
        self.failed = failed
        signal(SIGPIPE, SIG_IGN) // a closed pipe is an error to handle, not a reason to die
    }

    public func send(_ message: Message) {
        guard let bytes = try? frame(message) else { return }
        queue.async { self.write(bytes) }
    }

    /// Returns false if the picture was dropped, because too many are waiting.
    public func send(_ picture: VideoFrame) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard pictures < Self.mostPictures else { return false }
        pictures += 1
        queue.async {
            self.write(frame(picture))
            self.lock.lock()
            self.pictures -= 1
            self.lock.unlock()
        }
        return true
    }

    private func write(_ bytes: Data) {
        guard !broken else { return }
        var rest = bytes[...]
        while !rest.isEmpty {
            let n = rest.withUnsafeBytes { systemWrite(handle.fileDescriptor, $0.baseAddress!, $0.count) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else {
                broken = true
                failed()
                return
            }
            rest = rest.dropFirst(n)
        }
    }
}
