// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoKit
import Foundation

/// Wraps keys with other keys, each kind in its own format and domain, as `docs/crypto.md`
/// describes under "Key wraps".
///
/// Every kind binds its own domain string, so a wrap of one kind never opens as another.
public enum KeyWrap {
    static let folderKeyDomain = Data("vertep/fk-wrap/v1".utf8)
    static let identityKeyDomain = Data("vertep/ik-wrap/v1".utf8)
    static let accountKeyDomain = Data("vertep/ak-wrap/v1".utf8)
    static let folderKeyShareDomain = Data("vertep/fk-share/v1".utf8)

    /// The share ciphersuite: X25519, HKDF-SHA256 and ChaCha20-Poly1305 (RFC 9180).
    static let shareCiphersuite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly

    /// A nonce, a 32-byte key and a tag.
    static let symmetricWrapSize = 12 + 32 + 16
    /// The X25519 encapsulated key, a 32-byte key and a tag.
    static let shareSize = 32 + 32 + 16

    // MARK: - Folder key by account key

    /// Wraps the folder key of `folderID` with the account key.
    public static func wrapFolderKey(_ folderKey: FolderKey, folderID: UUID, with accountKey: AccountKey) throws -> Data {
        try wrapFolderKey(folderKey, folderID: folderID, with: accountKey, nonce: AES.GCM.Nonce())
    }

    static func wrapFolderKey(
        _ folderKey: FolderKey, folderID: UUID, with accountKey: AccountKey, nonce: AES.GCM.Nonce
    ) throws -> Data {
        try seal(
            folderKey.rawRepresentation,
            key: accountKey.key,
            nonce: nonce,
            associatedData: folderKeyAssociatedData(folderID: folderID, keyVersion: folderKey.version)
        )
    }

    /// Unwraps the folder key of `folderID` with the version `keyVersion`.
    public static func unwrapFolderKey(
        _ wrapped: Data, folderID: UUID, keyVersion: UInt32, with accountKey: AccountKey
    ) throws -> FolderKey {
        let raw = try open(
            wrapped,
            key: accountKey.key,
            associatedData: folderKeyAssociatedData(folderID: folderID, keyVersion: keyVersion)
        )
        return try FolderKey(rawRepresentation: raw, version: keyVersion)
    }

    static func folderKeyAssociatedData(folderID: UUID, keyVersion: UInt32) -> Data {
        folderKeyDomain + Data.uuid(folderID) + Data.bigEndian(keyVersion)
    }

    // MARK: - Identity key by account key

    /// Wraps the identity private key with the account key.
    public static func wrapIdentityKey(_ identityKey: Curve25519.KeyAgreement.PrivateKey, with accountKey: AccountKey) throws -> Data {
        try wrapIdentityKey(identityKey, with: accountKey, nonce: AES.GCM.Nonce())
    }

    static func wrapIdentityKey(_ identityKey: Curve25519.KeyAgreement.PrivateKey, with accountKey: AccountKey, nonce: AES.GCM.Nonce) throws -> Data {
        try seal(identityKey.rawRepresentation, key: accountKey.key, nonce: nonce, associatedData: identityKeyDomain)
    }

    /// Unwraps the identity private key.
    public static func unwrapIdentityKey(_ wrapped: Data, with accountKey: AccountKey) throws -> Curve25519.KeyAgreement.PrivateKey {
        let raw = try open(wrapped, key: accountKey.key, associatedData: identityKeyDomain)
        return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw)
    }

    // MARK: - Account key by recovery key

    /// Wraps the account key with the recovery key.
    public static func wrapAccountKey(_ accountKey: AccountKey, with recoveryKey: RecoveryKey) throws -> Data {
        try wrapAccountKey(accountKey, with: recoveryKey, nonce: AES.GCM.Nonce())
    }

    static func wrapAccountKey(_ accountKey: AccountKey, with recoveryKey: RecoveryKey, nonce: AES.GCM.Nonce) throws -> Data {
        try seal(
            accountKey.rawRepresentation,
            key: recoveryWrapKey(recoveryKey),
            nonce: nonce,
            associatedData: accountKeyAssociatedData(version: accountKey.version)
        )
    }

    /// Unwraps the account key with the version `version`.
    public static func unwrapAccountKey(_ wrapped: Data, version: UInt32, with recoveryKey: RecoveryKey) throws -> AccountKey {
        let raw = try open(
            wrapped,
            key: recoveryWrapKey(recoveryKey),
            associatedData: accountKeyAssociatedData(version: version)
        )
        return try AccountKey(rawRepresentation: raw, version: version)
    }

    /// HKDF-SHA256 of the recovery key, with no salt and the domain as info.
    static func recoveryWrapKey(_ recoveryKey: RecoveryKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: recoveryKey.rawRepresentation),
            info: accountKeyDomain,
            outputByteCount: 32
        )
    }

    static func accountKeyAssociatedData(version: UInt32) -> Data {
        accountKeyDomain + Data.bigEndian(version)
    }

    // MARK: - Folder key for a member

    /// Wraps the folder key of `folderID` for a member's identity public key, with HPKE in
    /// auth mode, sealed with `sharer`, the identity private key of the person who shares.
    /// Only the member's identity private key unwraps it, and only together with the
    /// sharer's identity public key.
    public static func shareFolderKey(
        _ folderKey: FolderKey,
        folderID: UUID,
        with memberKey: Curve25519.KeyAgreement.PublicKey,
        from sharer: Curve25519.KeyAgreement.PrivateKey
    ) throws -> Data {
        var sender = try HPKE.Sender(
            recipientKey: memberKey,
            ciphersuite: shareCiphersuite,
            info: shareInfo(folderID: folderID, keyVersion: folderKey.version),
            authenticatedBy: sharer
        )
        let ciphertext = try sender.seal(folderKey.rawRepresentation)
        return sender.encapsulatedKey + ciphertext
    }

    /// Unwraps a folder key that another member wrapped for the public key of `identity`, this
    /// person's identity private key. `sharerKey` is the identity public key of the member
    /// expected to have shared it: a wrap sealed with any other identity key fails to open.
    public static func openSharedFolderKey(
        _ wrapped: Data,
        folderID: UUID,
        keyVersion: UInt32,
        with identity: Curve25519.KeyAgreement.PrivateKey,
        from sharerKey: Curve25519.KeyAgreement.PublicKey
    ) throws -> FolderKey {
        guard wrapped.count == shareSize else { throw CryptoCoreError.malformed }
        let raw: Data
        do {
            var recipient = try HPKE.Recipient(
                privateKey: identity,
                ciphersuite: shareCiphersuite,
                info: shareInfo(folderID: folderID, keyVersion: keyVersion),
                encapsulatedKey: wrapped.prefix(32),
                authenticatedBy: sharerKey
            )
            raw = try recipient.open(wrapped.dropFirst(32))
        } catch {
            throw CryptoCoreError.authenticationFailed
        }
        return try FolderKey(rawRepresentation: raw, version: keyVersion)
    }

    static func shareInfo(folderID: UUID, keyVersion: UInt32) -> Data {
        folderKeyShareDomain + Data.uuid(folderID) + Data.bigEndian(keyVersion)
    }

    // MARK: - AES-GCM

    private static func seal(_ plaintext: Data, key: SymmetricKey, nonce: AES.GCM.Nonce, associatedData: Data) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: associatedData)
        guard let combined = box.combined else { throw CryptoCoreError.malformed }
        return combined
    }

    private static func open(_ wrapped: Data, key: SymmetricKey, associatedData: Data) throws -> Data {
        guard wrapped.count == symmetricWrapSize else { throw CryptoCoreError.malformed }
        do {
            let box = try AES.GCM.SealedBox(combined: wrapped)
            return try AES.GCM.open(box, using: key, authenticating: associatedData)
        } catch {
            throw CryptoCoreError.authenticationFailed
        }
    }
}
