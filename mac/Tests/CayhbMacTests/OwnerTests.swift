import CayhbCore
import XCTest
@testable import CayhbMac

/// Without the window for the password, which story.mjs goes through. sudo takes its place.
final class OwnerTests: XCTestCase {
    private var folder = ""
    private var file: String { "\(folder)/\(getuid()).json" }
    private var owner: Owner { Owner(folder: folder) }
    private let phone = """
        [{"id":"d1","name":"iPhone “của” tôi","keyId":"AQ==","key":"Ag==","cookieHash":"\(Data(count: 32).base64EncodedString())","added":1}]
        """

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["CAYHB_LIVE"] == "1", try run("/usr/bin/sudo", "-n", "/usr/bin/true") else {
            throw XCTSkip("needs a Mac where sudo asks for nothing")
        }
        folder = "/private/tmp/owner \(UUID().uuidString)"
    }
    override func tearDownWithError() throws {
        if !folder.isEmpty { try root("/bin/rm", "-rf", folder) }
    }

    func testRemembersWhatRootWrote() throws {
        XCTAssertEqual(try owner.devices(), [])
        try write(phone)
        XCTAssertEqual(try owner.devices().map(\.name), ["iPhone “của” tôi"])
        try write("[]") // and once more in the same place
        XCTAssertEqual(try owner.devices(), [])

        let facts = try FileManager.default.attributesOfItem(atPath: file)
        XCTAssertEqual(facts[.ownerAccountID] as? Int, 0)
        XCTAssertEqual(facts[.posixPermissions] as? Int, 0o600)
        XCTAssertFalse(try run("/usr/bin/sudo", "-n", "-u", "nobody", "/bin/cat", file), "others can read it")
        XCTAssertNil(FileHandle(forWritingAtPath: file))
        XCTAssertFalse(FileManager.default.createFile(atPath: folder + "/new", contents: nil))
    }

    func testHalfAListIsNotTaken() throws {
        try write(phone)
        XCTAssertFalse(try run("/usr/bin/sudo", ["-n"] + Owner.write(size: 500, folder: folder), "[]"))
        XCTAssertEqual(try owner.devices().count, 1)
    }

    func testSomebodyElseCouldHaveWrittenIt() throws {
        let before = { try self.write(self.phone) }
        let cases: [(String, () throws -> Void)] = [
            ("the file is mine", { try self.root("/usr/sbin/chown", "\(getuid())", self.file) }),
            ("everybody may write", { try self.root("/bin/chmod", "666", self.file) }),
            ("the folder is mine", { try self.root("/usr/sbin/chown", "\(getuid())", self.folder) }),
            ("the group may write into the folder", { try self.root("/bin/chmod", "775", self.folder) }),
            ("a link", {
                try self.root("/bin/mv", self.file, self.folder + "/real")
                try self.root("/bin/ln", "-s", self.folder + "/real", self.file)
            }),
            ("I may not read it", { try self.root("/bin/chmod", "-N", self.file) }),
            ("damaged", { try self.write("[{}]") }),
        ]
        for (name, spoil) in cases {
            try root("/bin/rm", "-rf", folder)
            try before()
            XCTAssertEqual(try owner.devices().count, 1)
            try spoil()
            XCTAssertThrowsError(try owner.devices(), name) { XCTAssertTrue($0 is Owner.Damaged) }
        }
    }

    private func write(_ text: String) throws {
        XCTAssertTrue(try run("/usr/bin/sudo", ["-n"] + Owner.write(size: text.utf8.count, folder: folder), text))
    }
    private func root(_ command: String...) throws { XCTAssertTrue(try run("/usr/bin/sudo", ["-n"] + command)) }
    private func run(_ program: String, _ arguments: String...) throws -> Bool { try run(program, arguments) }

    private func run(_ program: String, _ arguments: [String], _ input: String = "") throws -> Bool {
        let (process, pipe) = (Process(), Pipe())
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        try? pipe.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try? pipe.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
