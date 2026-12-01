// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoKit
import Foundation

/// HPKE auth mode with DHKEM(X25519, HKDF-SHA256), HKDF-SHA256 and ChaCha20-Poly1305, as
/// RFC 9180 defines it (AuthEncap and the key schedule in mode_auth), with an ephemeral key
/// the caller gives.
///
/// CryptoKit's `HPKE.Sender` always makes a new ephemeral key, so it cannot reproduce a
/// test vector. Only the tests use this type, to seal the share vector from fixed inputs.
/// The vector test then opens the result with CryptoKit's `HPKE.Recipient`, which checks
/// this type against CryptoKit.
enum FixedHPKE {
    private static let kemSuiteID = Data("KEM".utf8) + Data([0x00, 0x20])
    private static let hpkeSuiteID = Data("HPKE".utf8) + Data([0x00, 0x20, 0x00, 0x01, 0x00, 0x03])
    private static let version = Data("HPKE-v1".utf8)

    /// Returns `enc ‖ ciphertext ‖ tag`, sealed for `recipient` by `sender` with no
    /// associated data.
    static func seal(
        _ plaintext: Data,
        info: Data,
        recipient: Curve25519.KeyAgreement.PublicKey,
        sender: Curve25519.KeyAgreement.PrivateKey,
        ephemeral: Curve25519.KeyAgreement.PrivateKey
    ) throws -> Data {
        let enc = ephemeral.publicKey.rawRepresentation
        // AuthEncap: dh = DH(skE, pkR) ‖ DH(skS, pkR).
        let dh = try ephemeral.sharedSecretFromKeyAgreement(with: recipient).withUnsafeBytes { Data($0) }
            + sender.sharedSecretFromKeyAgreement(with: recipient).withUnsafeBytes { Data($0) }

        // ExtractAndExpand(dh, enc ‖ pkRm ‖ pkSm).
        let kemContext = enc + recipient.rawRepresentation + sender.publicKey.rawRepresentation
        let eaePRK = labeledExtract(salt: Data(), label: "eae_prk", ikm: dh, suiteID: kemSuiteID)
        let sharedSecret = labeledExpand(
            prk: eaePRK, label: "shared_secret", info: kemContext, length: 32, suiteID: kemSuiteID
        )

        // KeySchedule in mode_auth (0x02), with an empty PSK and PSK id.
        let pskIDHash = labeledExtract(salt: Data(), label: "psk_id_hash", ikm: Data(), suiteID: hpkeSuiteID)
        let infoHash = labeledExtract(salt: Data(), label: "info_hash", ikm: info, suiteID: hpkeSuiteID)
        let context = Data([0x02]) + pskIDHash + infoHash
        let secret = labeledExtract(salt: sharedSecret, label: "secret", ikm: Data(), suiteID: hpkeSuiteID)
        let key = labeledExpand(prk: secret, label: "key", info: context, length: 32, suiteID: hpkeSuiteID)
        let baseNonce = labeledExpand(prk: secret, label: "base_nonce", info: context, length: 12, suiteID: hpkeSuiteID)

        // The first message uses the base nonce itself (sequence number 0).
        let box = try ChaChaPoly.seal(
            plaintext, using: SymmetricKey(data: key), nonce: ChaChaPoly.Nonce(data: baseNonce)
        )
        return enc + box.ciphertext + box.tag
    }

    private static func labeledExtract(salt: Data, label: String, ikm: Data, suiteID: Data) -> Data {
        let labeledIKM = version + suiteID + Data(label.utf8) + ikm
        let prk = HKDF<SHA256>.extract(inputKeyMaterial: SymmetricKey(data: labeledIKM), salt: salt)
        return Data(prk)
    }

    private static func labeledExpand(prk: Data, label: String, info: Data, length: UInt16, suiteID: Data) -> Data {
        let labeledInfo = Data([UInt8(length >> 8), UInt8(length & 0xFF)]) + version + suiteID + Data(label.utf8) + info
        let output = HKDF<SHA256>.expand(pseudoRandomKey: prk, info: labeledInfo, outputByteCount: Int(length))
        return output.withUnsafeBytes { Data($0) }
    }
}
