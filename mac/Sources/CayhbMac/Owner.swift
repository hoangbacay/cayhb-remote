import CayhbCore
import Foundation
import Security

/// The list of remembered devices lies where only an administrator of this Mac can write, and macOS
/// itself asks for the password. Another program of the same user can read the list, which is of no
/// use to it, but not put in a device of its own.
public final class Owner: Vault {
    public struct Damaged: Error {}

    private let folder: String
    private var file: String { "\(folder)/\(getuid()).json" }

    public convenience init() { self.init(folder: "/Library/Application Support/cayhb-remote") }
    init(folder: String) { self.folder = folder }

    /// The list from the disk. Throws Damaged if somebody else could have written it.
    public func devices() throws -> [Device] {
        var facts = stat()
        guard lstat(folder, &facts) == 0 else { return try nothingYet() }
        guard facts.st_mode & S_IFMT == S_IFDIR, Self.safe(facts) else { throw Damaged() }
        let descriptor = open(file, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { return try nothingYet() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard fstat(descriptor, &facts) == 0, facts.st_mode & S_IFMT == S_IFREG, Self.safe(facts),
              let data = try? handle.readToEnd(), let list = try? Device.list(data) else { throw Damaged() }
        return list
    }

    private func nothingYet() throws -> [Device] {
        guard errno == ENOENT else { throw Damaged() }
        return []
    }
    private static func safe(_ facts: stat) -> Bool { facts.st_uid == 0 && facts.st_mode & (S_IWGRP | S_IWOTH) == 0 }

    public func unlock(_ reason: String, then: @escaping (Permit?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var session: AuthorizationRef?
            guard AuthorizationCreate(nil, nil, [], &session) == errAuthorizationSuccess, let session else { return then(nil) }
            guard Self.ask(session, reason) else {
                AuthorizationFree(session, [.destroyRights])
                return then(nil)
            }
            then(Opened(owner: self, session: session))
        }
    }

    /// Returns when the owner has typed the password or given up.
    private static func ask(_ session: AuthorizationRef, _ reason: String) -> Bool {
        kAuthorizationRightExecute.withCString { right in
            kAuthorizationEnvironmentPrompt.withCString { prompt in
                reason.withCString { text in
                    var right = AuthorizationItem(name: right, valueLength: 0, value: nil, flags: 0)
                    var prompt = AuthorizationItem(name: prompt, valueLength: strlen(text), value: UnsafeMutableRawPointer(mutating: text), flags: 0)
                    return withUnsafeMutablePointer(to: &right) { right in
                        withUnsafeMutablePointer(to: &prompt) { prompt in
                            var rights = AuthorizationRights(count: 1, items: right)
                            var environment = AuthorizationEnvironment(count: 1, items: prompt)
                            return AuthorizationCopyRights(session, &rights, &environment, [.interactionAllowed, .extendRights, .preAuthorize], nil)
                                == errAuthorizationSuccess
                        }
                    }
                }
            }
        }
    }

    private struct Opened: Permit {
        let owner: Owner
        let session: AuthorizationRef

        func keep(_ devices: [Device]) -> Bool {
            let data = Device.file(devices)
            Self.run(session, Owner.write(size: data.count, folder: owner.folder), data)
            return (try? owner.devices()) == devices
        }
        func drop() { AuthorizationFree(session, [.destroyRights]) }

        private typealias Execute = @convention(c) (
            AuthorizationRef, UnsafePointer<CChar>, UInt32, UnsafePointer<UnsafeMutablePointer<CChar>?>,
            UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>?
        ) -> OSStatus

        /// Runs a program as root and gives it the data. The function of macOS for that is no longer in
        /// the headers for Swift. What came after it wants an app that Apple has signed.
        private static func run(_ session: AuthorizationRef, _ command: [String], _ data: Data) {
            guard let found = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AuthorizationExecuteWithPrivileges") else { return }
            let execute = unsafeBitCast(found, to: Execute.self)
            let arguments = command.dropFirst().map { strdup($0) } + [nil]
            defer { arguments.forEach { free($0) } }
            var pipe: UnsafeMutablePointer<FILE>?
            guard execute(session, command[0], 0, arguments, &pipe) == errAuthorizationSuccess, let pipe else { return }
            let handle = FileHandle(fileDescriptor: fileno(pipe), closeOnDealloc: false)
            try? handle.write(contentsOf: data)
            shutdown(fileno(pipe), SHUT_WR) // nothing more comes
            _ = try? handle.readToEnd() // until it is done
            fclose(pipe)
        }
    }

    /// Writes what it gets into the file of this user, who may read it. Half of it is not taken.
    static func write(size: Int, folder: String) -> [String] {
        ["/bin/sh", "-p", "-c", script, folder, "\(getuid())", NSUserName(), "\(size)"]
    }
    private static let script = """
        set -e
        umask 077
        /bin/mkdir -p "$0"
        /bin/chmod 755 "$0"
        /bin/rm -f "$0/$1.new"
        /bin/cat > "$0/$1.new"
        test "$(/usr/bin/stat -f %z "$0/$1.new")" = "$3"
        /bin/chmod +a "user:$2 allow read" "$0/$1.new"
        /bin/mv -f "$0/$1.new" "$0/$1.json"
        """
}
