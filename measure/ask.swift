// Throwaway: does the system's password window work for an app signed like ours, and does it hold?
import AppKit
import Security

typealias Execute = @convention(c) (AuthorizationRef, UnsafePointer<CChar>, UInt32, UnsafePointer<UnsafeMutablePointer<CChar>?>, UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>?) -> OSStatus
let execute = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AuthorizationExecuteWithPrivileges"), to: Execute.self)

func say(_ s: String) { print(s); fflush(stdout) }

func permit(_ text: String) -> (OSStatus, AuthorizationRef?) {
    var ref: AuthorizationRef?
    AuthorizationCreate(nil, nil, [], &ref)
    let begin = Date()
    let status = "system.privilege.admin".withCString { name in
        "prompt".withCString { prompt in
            text.withCString { words in
                var right = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
                var line = AuthorizationItem(name: prompt, valueLength: strlen(words), value: UnsafeMutableRawPointer(mutating: words), flags: 0)
                return withUnsafeMutablePointer(to: &right) { r in
                    withUnsafeMutablePointer(to: &line) { l in
                        var rights = AuthorizationRights(count: 1, items: r)
                        var environment = AuthorizationEnvironment(count: 1, items: l)
                        return AuthorizationCopyRights(ref!, &rights, &environment, [.interactionAllowed, .extendRights, .preAuthorize], nil)
                    }
                }
            }
        }
    }
    say("status \(status) after \(Int(Date().timeIntervalSince(begin) * 1000)) ms")
    return (status, ref)
}

func write(_ ref: AuthorizationRef, _ shell: [String], _ text: String) {
    let script = """
        set -e; umask 077; echo "uid $(id -u) real $(id -ru)"
        d="/Library/Application Support/cayhb-remote"
        /bin/mkdir -p "$d"; /bin/chmod 755 "$d"
        /bin/cat > "$d/$1.new"; /bin/chmod +a "user:$2 allow read" "$d/$1.new"; /bin/mv -f "$d/$1.new" "$d/$1.json"
        echo done
        """
    var arguments: [UnsafeMutablePointer<CChar>?] = (Array(shell.dropFirst()) + ["-c", script, "sh", "\(getuid())", NSUserName()]).map { strdup($0) } + [nil]
    var pipe: UnsafeMutablePointer<FILE>?
    let begin = Date()
    let status = execute(ref, shell[0], 0, &arguments, &pipe)
    guard status == 0, let pipe else { return say("execute \(status)") }
    fputs(text, pipe)
    fflush(pipe)
    shutdown(fileno(pipe), SHUT_WR)
    var line = [CChar](repeating: 0, count: 500)
    while fgets(&line, 500, pipe) != nil { say("root says: " + String(cString: line).trimmingCharacters(in: .newlines)) }
    fclose(pipe)
    say("written after \(Int(Date().timeIntervalSince(begin) * 1000)) ms")
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.global().async {
            say("ask 1")
            let (first, ref) = permit("Nhập mật khẩu máy này để nhớ “iPhone của Lan”.")
            if first == 0 {
                sleep(3)
                write(ref!, ["/bin/sh"], "plain\n")
                write(ref!, ["/bin/sh", "-p"], "[{\"name\":\"một “hai”\"}]\n")
                AuthorizationFree(ref!, [.destroyRights])
            }
            say("ask 2")
            let (second, other) = permit("Nhập mật khẩu máy này để xóa “iPhone của Lan”.")
            AuthorizationFree(other!, [.destroyRights])
            say("second \(second)")
            exit(0)
        }
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Delegate()
app.delegate = delegate
app.run()
