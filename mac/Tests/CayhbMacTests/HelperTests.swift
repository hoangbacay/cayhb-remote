import CayhbCore
import XCTest
@testable import CayhbMac

final class HelperTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cayhb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("own"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testTheNetworkPartRunsInItsBox() throws {
        let (program, seal) = try built()
        let (codes, ready, lost) = (expectation(description: "code"), expectation(description: "ready"), expectation(description: "lost"))
        let helper = Helper()
        try helper.run(program: program, seal: seal, folder: folder.appendingPathComponent("own"), receive: { message in
            if message.t == "ready" { ready.fulfill() }
            if message.t == "pair-code", message.code?.count == 10 { codes.fulfill() }
        }, lost: { lost.fulfill() })
        wait(for: [ready], timeout: 10)

        let page = expectation(description: "page")
        URLSession.shared.dataTask(with: URL(string: "http://localhost:8787/")!) { data, answer, _ in
            XCTAssertEqual((answer as? HTTPURLResponse)?.statusCode, 200)
            XCTAssertTrue(String(decoding: data ?? Data(), as: UTF8.self).contains("app.js"))
            page.fulfill()
        }.resume()
        wait(for: [page], timeout: 10)

        helper.send(Message("access", on: true, round: 1))
        helper.send(Message("pair-open"))
        wait(for: [codes], timeout: 10)

        _ = try run("/usr/bin/pkill", ["-KILL", "-P", "\(getpid())"]) // as if it had crashed
        wait(for: [lost], timeout: 10)
    }

    func testAnotherProgramIsNotHeard() throws {
        let (_, seal) = try built()
        let (source, own) = (folder.appendingPathComponent("other.c"), folder.appendingPathComponent("own"))
        let other = own.appendingPathComponent("other")
        // It is signed and says what the network part says first.
        try #"""
            #include <stdio.h>
            #include <unistd.h>
            int main(void) { fwrite("J\0\0\0\015{\"t\":\"ready\"}", 1, 18, stdout); fflush(stdout); pause(); }
            """#.write(to: source, atomically: true, encoding: .utf8)
        _ = try run("/usr/bin/cc", ["-o", other.path, source.path])
        _ = try run("/usr/bin/codesign", ["--force", "--sign", "-", other.path])

        XCTAssertThrowsError(try Helper().run(program: other, seal: seal, folder: own, receive: { _ in }, lost: {}))
        for (seal, heard) in [(seal, false), (try Seal(hash: hash(of: other)), true)] {
            // As if it had taken the place of the real one just after the look at the file.
            let end = expectation(description: "heard: \(heard)")
            end.assertForOverFulfill = false
            try Helper().start(program: other, seal: seal, folder: own, receive: { message in
                XCTAssertTrue(heard && message.t == "ready")
                end.fulfill()
            }, lost: { if !heard { end.fulfill() } })
            wait(for: [end], timeout: 10)
        }
    }

    /// The network part in the app that build.sh has made.
    private func built() throws -> (program: URL, seal: Seal) {
        guard let path = ProcessInfo.processInfo.environment["CAYHB_HELPER"] else { throw XCTSkip("the app is not built") }
        let program = URL(fileURLWithPath: path)
        return (program, try Seal(code(program.appendingPathComponent("../../..").standardized)))
    }

    private func code(_ file: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        XCTAssertEqual(SecStaticCodeCreateWithPath(file as CFURL, [], &code), errSecSuccess)
        return try XCTUnwrap(code)
    }

    private func hash(of file: URL) throws -> String {
        var facts: CFDictionary?
        XCTAssertEqual(SecCodeCopySigningInformation(try code(file), [], &facts), errSecSuccess)
        let hash = try XCTUnwrap((facts as? [CFString: Any])?[kSecCodeInfoUnique] as? Data)
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    func testTheBoxRefusesEverythingElse() throws {
        let own = folder.appendingPathComponent("own/file").path
        let other = folder.appendingPathComponent("other").path
        for path in [own, other] { try "secret".write(toFile: path, atomically: true, encoding: .utf8) }

        XCTAssertEqual(try box("/bin/cat", own), "secret", "the box is broken, so this shows nothing")
        for (program, arguments) in [
            ("/bin/cat", [other]),
            ("/bin/ls", [NSHomeDirectory()]),
            ("/bin/sh", ["-c", "/bin/cat \(own)"]), // another program
            ("/usr/bin/curl", ["-s", "http://captive.apple.com"]),
        ] {
            XCTAssertNotEqual(try run(program, arguments), "", "\(program) does nothing here, so this shows nothing")
            XCTAssertEqual(try box(program, arguments), "", "\(program) \(arguments)")
        }

        // It inherits what the owner allowed this app to do, such as seeing the screen.
        let (free, boxed) = (folder.appendingPathComponent("own/free.png").path, folder.appendingPathComponent("own/boxed.png").path)
        _ = try run("/usr/sbin/screencapture", ["-x", free])
        _ = try box("/usr/sbin/screencapture", ["-x", boxed])
        if !FileManager.default.fileExists(atPath: free) { print("this Mac does not allow pictures of the screen at all") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: boxed), "it can see the screen")
    }

    private func box(_ program: String, _ arguments: String...) throws -> String { try box(program, arguments) }

    /// What the program writes when it runs in the box of the network part.
    private func box(_ program: String, _ arguments: [String]) throws -> String {
        try run("/usr/bin/sandbox-exec", Helper.box(program: program, folder: folder.appendingPathComponent("own").path) + arguments)
    }

    private func run(_ program: String, _ arguments: [String]) throws -> String {
        let (process, output) = (Process(), Pipe())
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
