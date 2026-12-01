// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import CryptoCore
import CryptoKit
import Foundation
import Testing

/// The test vectors in `docs/crypto-vectors.json`: every vector opens, and every vector
/// sealed again from its inputs gives the same bytes.
///
/// To write the file again from the fixed inputs below, run
/// `VERTEP_WRITE_CRYPTO_VECTORS=1 swift test --package-path Packages/CryptoCore --filter writeVectors`.
@Suite struct VectorTests {
    static let vectorsURL = URL(filePath: #filePath)
        .deletingLastPathComponent() // CryptoCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // CryptoCore
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent()
        .appending(path: "docs/crypto-vectors.json")

    private func vectors() throws -> CryptoVectors {
        try JSONDecoder().decode(CryptoVectors.self, from: Data(contentsOf: Self.vectorsURL))
    }

    @Test func theFileHoldsAVectorOfEachFormat() throws {
        let vectors = try vectors()

        #expect(vectors.folderEnvelope.count >= 1)
        #expect(vectors.folderKeyWrap.count >= 1)
        #expect(vectors.identityKeyWrap.count >= 1)
        #expect(vectors.accountKeyWrap.count >= 1)
        #expect(vectors.folderKeyShare.count >= 1)
    }

    @Test func theFileIsWhatTheFixedInputsGive() throws {
        let written = try Data(contentsOf: Self.vectorsURL)

        #expect(written == (try Self.encode(Self.generate())))
    }

    @Test func everyFolderEnvelopeOpensAndReseals() throws {
        for vector in try vectors().folderEnvelope {
            let key = try FolderKey(rawRepresentation: hex(vector.folderKey), version: vector.keyVersion)
            let folderID = try #require(UUID(uuidString: vector.folderID))
            let envelope = try hex(vector.envelope)

            #expect(try FolderEnvelope.open(envelope, folderID: folderID, key: key) == Data(vector.json.utf8))
            #expect(FolderEnvelope.associatedData(folderID: folderID, keyVersion: vector.keyVersion)
                == (try hex(vector.associatedData)))
            let resealed = try FolderEnvelope.seal(
                Data(vector.json.utf8), folderID: folderID, key: key, nonce: AES.GCM.Nonce(data: hex(vector.nonce))
            )
            #expect(resealed == envelope, "\(vector.name)")
        }
    }

    @Test func everyFolderKeyWrapOpensAndReseals() throws {
        for vector in try vectors().folderKeyWrap {
            let accountKey = try AccountKey(rawRepresentation: hex(vector.accountKey), version: vector.accountKeyVersion)
            let folderID = try #require(UUID(uuidString: vector.folderID))
            let wrapped = try hex(vector.wrapped)

            let folderKey = try KeyWrap.unwrapFolderKey(wrapped, folderID: folderID, keyVersion: vector.keyVersion, with: accountKey)
            #expect(folderKey.rawRepresentation == (try hex(vector.folderKey)))
            #expect(KeyWrap.folderKeyAssociatedData(folderID: folderID, keyVersion: vector.keyVersion)
                == (try hex(vector.associatedData)))
            let resealed = try KeyWrap.wrapFolderKey(
                folderKey, folderID: folderID, with: accountKey, nonce: AES.GCM.Nonce(data: hex(vector.nonce))
            )
            #expect(resealed == wrapped)
        }
    }

    @Test func everyIdentityKeyWrapOpensAndReseals() throws {
        for vector in try vectors().identityKeyWrap {
            let accountKey = try AccountKey(rawRepresentation: hex(vector.accountKey), version: vector.accountKeyVersion)
            let wrapped = try hex(vector.wrapped)

            let identityKey = try KeyWrap.unwrapIdentityKey(wrapped, with: accountKey)
            #expect(identityKey.rawRepresentation == (try hex(vector.identityPrivateKey)))
            #expect(KeyWrap.identityKeyDomain == (try hex(vector.associatedData)))
            let resealed = try KeyWrap.wrapIdentityKey(
                identityKey, with: accountKey, nonce: AES.GCM.Nonce(data: hex(vector.nonce))
            )
            #expect(resealed == wrapped)
        }
    }

    @Test func everyAccountKeyWrapOpensAndReseals() throws {
        for vector in try vectors().accountKeyWrap {
            let recoveryKey = try RecoveryKey(text: vector.recoveryText)
            let wrapped = try hex(vector.wrapped)

            #expect(recoveryKey.rawRepresentation == (try hex(vector.recoveryKey)))
            #expect(KeyWrap.recoveryWrapKey(recoveryKey).withUnsafeBytes { Data($0) } == (try hex(vector.hkdfOutput)))
            #expect(KeyWrap.accountKeyAssociatedData(version: vector.accountKeyVersion) == (try hex(vector.associatedData)))
            let accountKey = try KeyWrap.unwrapAccountKey(wrapped, version: vector.accountKeyVersion, with: recoveryKey)
            #expect(accountKey.rawRepresentation == (try hex(vector.accountKey)))
            let resealed = try KeyWrap.wrapAccountKey(
                accountKey, with: recoveryKey, nonce: AES.GCM.Nonce(data: hex(vector.nonce))
            )
            #expect(resealed == wrapped)
        }
    }

    @Test func everyFolderKeyShareOpensAndReseals() throws {
        for vector in try vectors().folderKeyShare {
            let member = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hex(vector.memberPrivateKey))
            let sharer = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hex(vector.sharerPrivateKey))
            let ephemeral = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hex(vector.ephemeralPrivateKey))
            let folderID = try #require(UUID(uuidString: vector.folderID))
            let wrapped = try hex(vector.wrapped)

            #expect(member.publicKey.rawRepresentation == (try hex(vector.memberPublicKey)))
            #expect(sharer.publicKey.rawRepresentation == (try hex(vector.sharerPublicKey)))
            #expect(KeyWrap.shareInfo(folderID: folderID, keyVersion: vector.keyVersion) == (try hex(vector.info)))
            let folderKey = try KeyWrap.openSharedFolderKey(
                wrapped, folderID: folderID, keyVersion: vector.keyVersion, with: member, from: sharer.publicKey
            )
            #expect(folderKey.rawRepresentation == (try hex(vector.folderKey)))
            let resealed = try FixedHPKE.seal(
                folderKey.rawRepresentation,
                info: KeyWrap.shareInfo(folderID: folderID, keyVersion: vector.keyVersion),
                recipient: member.publicKey,
                sender: sharer,
                ephemeral: ephemeral
            )
            #expect(resealed == wrapped)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VERTEP_WRITE_CRYPTO_VECTORS"] == "1"))
    func writeVectors() throws {
        try Self.encode(Self.generate()).write(to: Self.vectorsURL, options: .atomic)
    }

    // MARK: - The fixed inputs

    /// Synthetic keys and nonces: each is a run of counting bytes, so nobody mistakes them
    /// for real keys.
    static func generate() throws -> CryptoVectors {
        let folderID = UUID(uuidString: "6F1C2A3B-4D5E-4F60-8172-93A4B5C6D7E8")!
        let accountKey = try AccountKey(rawRepresentation: counting(from: 0x00, count: 32), version: 1)
        let folderKey = try FolderKey(rawRepresentation: counting(from: 0x20, count: 32), version: 7)
        let identityKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: counting(from: 0x40, count: 32))
        let ephemeralKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: counting(from: 0x60, count: 32))
        let recoveryKey = try RecoveryKey(rawRepresentation: counting(from: 0x80, count: 16))
        let sharerKey = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: counting(from: 0x90, count: 32))
        func nonce(_ first: UInt8) throws -> AES.GCM.Nonce { try AES.GCM.Nonce(data: counting(from: first, count: 12)) }

        let envelopes = try [(3, 0xA0), (30, 0xB0)].map { titles, first -> EnvelopeVector in
            let json = folderJSON(titles: titles)
            let nonce = try nonce(UInt8(first))
            return EnvelopeVector(
                name: "a folder of \(titles) titles",
                folderKey: folderKey.rawRepresentation.hex,
                keyVersion: folderKey.version,
                folderID: folderID.uuidString,
                nonce: Data(nonce).hex,
                associatedData: FolderEnvelope.associatedData(folderID: folderID, keyVersion: folderKey.version).hex,
                json: String(decoding: json, as: UTF8.self),
                envelope: try FolderEnvelope.seal(json, folderID: folderID, key: folderKey, nonce: nonce).hex
            )
        }

        let folderKeyNonce = try nonce(0xC0)
        let folderKeyWrap = FolderKeyWrapVector(
            accountKey: accountKey.rawRepresentation.hex,
            accountKeyVersion: accountKey.version,
            folderKey: folderKey.rawRepresentation.hex,
            keyVersion: folderKey.version,
            folderID: folderID.uuidString,
            nonce: Data(folderKeyNonce).hex,
            associatedData: KeyWrap.folderKeyAssociatedData(folderID: folderID, keyVersion: folderKey.version).hex,
            wrapped: try KeyWrap.wrapFolderKey(folderKey, folderID: folderID, with: accountKey, nonce: folderKeyNonce).hex
        )

        let identityNonce = try nonce(0xD0)
        let identityKeyWrap = IdentityKeyWrapVector(
            accountKey: accountKey.rawRepresentation.hex,
            accountKeyVersion: accountKey.version,
            identityPrivateKey: identityKey.rawRepresentation.hex,
            nonce: Data(identityNonce).hex,
            associatedData: KeyWrap.identityKeyDomain.hex,
            wrapped: try KeyWrap.wrapIdentityKey(identityKey, with: accountKey, nonce: identityNonce).hex
        )

        let accountNonce = try nonce(0xE0)
        let accountKeyWrap = AccountKeyWrapVector(
            recoveryKey: recoveryKey.rawRepresentation.hex,
            recoveryText: recoveryKey.text,
            hkdfOutput: KeyWrap.recoveryWrapKey(recoveryKey).withUnsafeBytes { Data($0) }.hex,
            accountKey: accountKey.rawRepresentation.hex,
            accountKeyVersion: accountKey.version,
            nonce: Data(accountNonce).hex,
            associatedData: KeyWrap.accountKeyAssociatedData(version: accountKey.version).hex,
            wrapped: try KeyWrap.wrapAccountKey(accountKey, with: recoveryKey, nonce: accountNonce).hex
        )

        let info = KeyWrap.shareInfo(folderID: folderID, keyVersion: folderKey.version)
        let share = FolderKeyShareVector(
            memberPrivateKey: identityKey.rawRepresentation.hex,
            memberPublicKey: identityKey.publicKey.rawRepresentation.hex,
            sharerPrivateKey: sharerKey.rawRepresentation.hex,
            sharerPublicKey: sharerKey.publicKey.rawRepresentation.hex,
            ephemeralPrivateKey: ephemeralKey.rawRepresentation.hex,
            folderKey: folderKey.rawRepresentation.hex,
            keyVersion: folderKey.version,
            folderID: folderID.uuidString,
            info: info.hex,
            wrapped: try FixedHPKE.seal(
                folderKey.rawRepresentation,
                info: info,
                recipient: identityKey.publicKey,
                sender: sharerKey,
                ephemeral: ephemeralKey
            ).hex
        )

        return CryptoVectors(
            description: "Test vectors for docs/crypto.md. Every byte string is lower-case hex. "
                + "The keys and nonces are synthetic and protect nothing.",
            folderEnvelope: envelopes,
            folderKeyWrap: [folderKeyWrap],
            identityKeyWrap: [identityKeyWrap],
            accountKeyWrap: [accountKeyWrap],
            folderKeyShare: [share]
        )
    }

    static func encode(_ vectors: CryptoVectors) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(vectors) + Data("\n".utf8)
    }

    private static func counting(from first: UInt8, count: Int) -> Data {
        Data((0..<count).map { first &+ UInt8($0) })
    }
}

// MARK: - The file's layout

struct CryptoVectors: Codable {
    var description: String
    var folderEnvelope: [EnvelopeVector]
    var folderKeyWrap: [FolderKeyWrapVector]
    var identityKeyWrap: [IdentityKeyWrapVector]
    var accountKeyWrap: [AccountKeyWrapVector]
    var folderKeyShare: [FolderKeyShareVector]
}

struct EnvelopeVector: Codable {
    var name: String
    var folderKey: String
    var keyVersion: UInt32
    var folderID: String
    var nonce: String
    var associatedData: String
    var json: String
    var envelope: String
}

struct FolderKeyWrapVector: Codable {
    var accountKey: String
    var accountKeyVersion: UInt32
    var folderKey: String
    var keyVersion: UInt32
    var folderID: String
    var nonce: String
    var associatedData: String
    var wrapped: String
}

struct IdentityKeyWrapVector: Codable {
    var accountKey: String
    var accountKeyVersion: UInt32
    var identityPrivateKey: String
    var nonce: String
    var associatedData: String
    var wrapped: String
}

struct AccountKeyWrapVector: Codable {
    var recoveryKey: String
    var recoveryText: String
    var hkdfOutput: String
    var accountKey: String
    var accountKeyVersion: UInt32
    var nonce: String
    var associatedData: String
    var wrapped: String
}

struct FolderKeyShareVector: Codable {
    var memberPrivateKey: String
    var memberPublicKey: String
    var sharerPrivateKey: String
    var sharerPublicKey: String
    var ephemeralPrivateKey: String
    var folderKey: String
    var keyVersion: UInt32
    var folderID: String
    var info: String
    var wrapped: String
}

// MARK: - Hex

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

struct InvalidHex: Error {}

func hex(_ text: String) throws -> Data {
    let digits = Array(text.utf8)
    guard digits.count.isMultiple(of: 2) else { throw InvalidHex() }
    var data = Data(capacity: digits.count / 2)
    for index in stride(from: 0, to: digits.count, by: 2) {
        guard let byte = UInt8(String(decoding: digits[index..<index + 2], as: UTF8.self), radix: 16) else {
            throw InvalidHex()
        }
        data.append(byte)
    }
    return data
}
