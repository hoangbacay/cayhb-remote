import Foundation

/// A remembered device. It holds public keys and hashes, so reading it is not enough to sign in.
/// internal/device has the same in Go.
public struct Device: Codable, Equatable {
    public var id, name: String
    var keyId, key, cookieHash: Data
    public var added: Int64 // Unix seconds

    static let most = 20

    var valid: Bool { !id.isEmpty && !name.isEmpty && !keyId.isEmpty && !key.isEmpty && cookieHash.count == 32 }

    /// The list as it is on the disk.
    public static func file(_ list: [Device]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try! encoder.encode(list) // nothing in it can fail
    }

    /// Throws if anything is wrong with it: starting with an empty list would silently forget every device.
    public static func list(_ file: Data) throws -> [Device] {
        let list = try JSONDecoder().decode([Device].self, from: file)
        guard list.count <= most, list.allSatisfy(\.valid), Set(list.map(\.id)).count == list.count else { throw LinkError.broken }
        return list
    }
}

/// Keeps the list where only an administrator of this Mac can change it.
public protocol Vault {
    /// Has macOS ask for the password, which may take the owner a while. then comes on any thread,
    /// with nil if there was no right password. reason is shown to the owner.
    func unlock(_ reason: String, then: @escaping (Permit?) -> Void)
}

/// The owner has typed the password.
public protocol Permit {
    /// Replaces the list on the disk. Returns false if the old one is still there.
    func keep(_ devices: [Device]) -> Bool
    func drop()
}
