import Foundation
import Security

/// The one network part that this app was built with.
///
/// macOS ties what the owner allowed to the main program of the app, not to what lies beside it. A
/// program that took the place of the network part would get the screen and every typed word.
public struct Seal {
    /// The files of the app are not those that were built.
    public struct Broken: Error {}

    private let requirement: SecRequirement

    /// Of the app that runs here.
    public init() throws {
        var app: SecCode?, files: SecStaticCode?
        guard SecCodeCopySelf([], &app) == errSecSuccess, let app,
              // The files are still those of the program that runs, with the description that it was signed with.
              SecCodeCheckValidity(app, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(app, [], &files) == errSecSuccess, let files else { throw Broken() }
        try self.init(files)
    }

    /// Of an app on the disk. sign.sh has put the hash into its description.
    init(_ app: SecStaticCode) throws {
        var facts: CFDictionary?
        guard SecCodeCopySigningInformation(app, [], &facts) == errSecSuccess,
              let description = (facts as? [CFString: Any])?[kSecCodeInfoPList] as? [String: Any],
              let hash = description["CayhbHelper"] as? String else { throw Broken() }
        try self.init(hash: hash)
    }

    init(hash: String) throws {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("cdhash H\"\(hash)\"" as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw Broken() }
        self.requirement = requirement
    }

    func fits(_ file: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    func fits(_ process: pid_t) -> Bool {
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: process] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
