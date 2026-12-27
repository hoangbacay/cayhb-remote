import Foundation

/// What the key of a device signed when Face ID or Windows Hello had recognised the person. The
/// network part checks it before the phone hears anything, and passes it on.
/// internal/passkey explains the format.
public struct Proof: Codable, Equatable {
    public var clientData, authData, signature: Data

    public init(clientData: Data, authData: Data, signature: Data) {
        (self.clientData, self.authData, self.signature) = (clientData, authData, signature)
    }

    private struct Client: Decodable { var type, challenge: String }

    /// Whether it is a sign-in that answers this question. Whose key it was is for the signature to say.
    func answers(_ question: Data) -> Bool {
        guard authData.count >= 37, authData[authData.startIndex + 32] & 5 == 5, // somebody was there and recognised
              let client = try? JSONDecoder().decode(Client.self, from: clientData)
        else { return false }
        return client.type == "webauthn.get" && client.challenge == Self.text(question)
    }

    /// Base64 as browsers write it there.
    private static func text(_ question: Data) -> String {
        question.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// Nobody can know it before.
    static func question() -> Data { Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }) }
}
