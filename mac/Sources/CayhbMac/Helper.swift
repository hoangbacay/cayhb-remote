import CayhbCore
import Foundation

/// The network part: a child process that may do little else than talk to the phone.
public final class Helper {
    private let process = Process()
    private let output = Pipe()
    private let outbox: Outbox

    public init() {
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = output
        outbox = Outbox(input.fileHandleForWriting) { [process] in process.terminate() }
    }

    /// receive is called for each message in turn, lost once when the network part is gone. Both come on
    /// a thread of their own. Throws Seal.Broken if this is not the program that belongs to the app.
    public func run(program: URL, seal: Seal, receive: @escaping (Message) -> Void, lost: @escaping () -> Void) throws {
        guard seal.fits(program) else { throw Seal.Broken() }
        try start(program: program, seal: seal, receive: receive, lost: lost)
    }

    func start(program: URL, seal: Seal, receive: @escaping (Message) -> Void, lost: @escaping () -> Void) throws {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = Self.box(program: program.path)
        process.environment = [:]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        try process.run()
        Thread.detachNewThread { [process, output] in
            let reader = FrameReader(output.fileHandleForReading)
            // Another file may have taken its place just before it started. Once it speaks, the
            // program that runs can be asked for, and the box lets it become no other one.
            var known = false
            while let message = try? reader.next() {
                known = known || seal.fits(process.processIdentifier)
                guard known else { break }
                receive(message)
            }
            process.terminate()
            lost()
        }
    }

    public func send(_ message: Message) { outbox.send(message) }
    /// Returns false if the picture was dropped.
    public func send(_ picture: VideoFrame) -> Bool { outbox.send(picture) }

    /// How to start a program in a box. The system refuses everything that the rules do not name:
    /// other files, other programs, the screen, the keyboard. Without the box the network part could
    /// do whatever the owner allowed this app to do.
    static func box(program: String) -> [String] {
        let real = realpath(program, nil) // the rules compare paths without links
        defer { free(real) }
        let program = real.map { String(cString: $0) } ?? program
        return ["-p", rules, "-D", "PROGRAM=\(program)", program]
    }

    private static let rules = """
        (version 1)
        (deny default)
        (import "system.sb")
        (allow process-exec (literal (param "PROGRAM")))
        (allow file-read* (literal (param "PROGRAM")))
        (allow sysctl-read)
        (allow network-bind network-inbound (local ip "localhost:8787"))
        (allow network-bind network-inbound (local udp "*:*"))
        (allow network-outbound (remote udp "*:*"))
        """
}
