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

    /// folder is where it keeps the remembered devices. receive is called for each message in turn,
    /// lost once when the network part is gone. Both come on a thread of their own.
    public func run(program: URL, folder: URL, receive: @escaping (Message) -> Void, lost: @escaping () -> Void) throws {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-p", Self.rules, "-D", "PROGRAM=\(program.path)", "-D", "FOLDER=\(folder.path)", program.path, "-dir", folder.path]
        process.environment = [:]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        try process.run()
        Thread.detachNewThread { [process, output] in
            let reader = FrameReader(output.fileHandleForReading)
            while let message = try? reader.next() { receive(message) }
            process.terminate()
            lost()
        }
    }

    public func send(_ message: Message) { outbox.send(message) }
    /// Returns false if the picture was dropped.
    public func send(_ picture: VideoFrame) -> Bool { outbox.send(picture) }

    /// The system refuses everything else: other files, other programs, the screen, the keyboard.
    /// Without this it could do whatever the owner allowed this app to do.
    static let rules = """
        (version 1)
        (deny default)
        (import "system.sb")
        (allow process-exec (literal (param "PROGRAM")))
        (allow file-read* (literal (param "PROGRAM")))
        (allow file-read* file-write* (subpath (param "FOLDER")))
        (allow sysctl-read)
        (allow network-bind network-inbound (local ip "localhost:8787"))
        (allow network-bind network-inbound (local udp "*:*"))
        (allow network-outbound (remote udp "*:*"))
        """
}
