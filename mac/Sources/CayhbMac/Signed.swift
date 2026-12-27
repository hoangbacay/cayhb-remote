import CayhbCore
import CryptoKit
import Foundation
import Security

/// Whether this key of a device in the list has signed the answer. The network part checks the same,
/// but this app does not take its word for it.
public func signed(_ proof: Proof, by key: Data) -> Bool {
    // 65 bytes are a point on the curve P-256, 256 bytes the modulus of an RSA key, which gets the
    // usual frame and exponent.
    let curve = key.count == 65
    guard curve || key.count == 256 else { return false }
    let data = curve ? key : Data([0x30, 0x82, 0x01, 0x0A, 0x02, 0x82, 0x01, 0x01, 0x00]) + key + Data([0x02, 0x03, 0x01, 0x00, 0x01])
    let kind: [CFString: Any] = [
        kSecAttrKeyType: curve ? kSecAttrKeyTypeECSECPrimeRandom : kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic,
    ]
    guard let key = SecKeyCreateWithData(data as CFData, kind as CFDictionary, nil) else { return false }
    return SecKeyVerifySignature(
        key, curve ? .ecdsaSignatureMessageX962SHA256 : .rsaSignatureMessagePKCS1v15SHA256,
        (proof.authData + Data(SHA256.hash(data: proof.clientData))) as CFData, proof.signature as CFData, nil)
}
