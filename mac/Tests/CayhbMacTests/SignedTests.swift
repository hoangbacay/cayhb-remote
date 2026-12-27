@testable import CayhbCore
import Foundation
import XCTest
@testable import CayhbMac

/// The answers come from the tests of the network part, which checks them with other code.
final class SignedTests: XCTestCase {
    private struct Answer: Decodable {
        var kind: String
        var challenge, key, keyId, clientData, authData, signature: Data
        var proof: Proof { Proof(clientData: clientData, authData: authData, signature: signature) }
    }

    func testOnlyTheKeyOfTheDeviceSigns() throws {
        let file = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../internal/passkey/testdata/signed.json").standardized
        let answers = try JSONDecoder().decode([Answer].self, from: Data(contentsOf: file))
        XCTAssertEqual(answers.map(\.kind), ["ES256", "RS256"])
        for (answer, other) in zip(answers, answers.reversed()) {
            XCTAssertTrue(answer.proof.answers(answer.challenge), answer.kind)
            XCTAssertTrue(signed(answer.proof, by: answer.key), answer.kind)

            XCTAssertFalse(signed(answer.proof, by: other.key))
            XCTAssertFalse(signed(answer.proof, by: Data()))
            XCTAssertFalse(signed(answer.proof, by: spoiled(answer.key)))
            for part in [\Proof.clientData, \.authData, \.signature] {
                var proof = answer.proof
                proof[keyPath: part] = spoiled(proof[keyPath: part])
                XCTAssertFalse(signed(proof, by: answer.key), "\(answer.kind) \(part)")
                proof[keyPath: part] = Data()
                XCTAssertFalse(signed(proof, by: answer.key), "\(answer.kind) \(part)")
            }
        }
    }

    private func spoiled(_ data: Data) -> Data {
        var data = data
        data[data.endIndex - 1] ^= 1
        return data
    }
}
