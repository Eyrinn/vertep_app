// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoKit
import Foundation

/// Seals a folder's JSON with its folder key, and opens it again.
///
/// The format is in `docs/crypto.md`, "Folder envelope":
///
///     0x01 ‖ key_version ‖ nonce ‖ ciphertext ‖ tag
///
/// The plaintext is the length of the compressed JSON, the JSON compressed with raw
/// DEFLATE, and zero bytes that make the whole envelope a multiple of 4096 bytes. So an
/// envelope tells only roughly how large a folder is.
public enum FolderEnvelope {
    /// The first byte of every envelope this package writes.
    public static let formatVersion: UInt8 = 0x01
    /// Every envelope is a multiple of this many bytes.
    public static let blockSize = 4096

    static let domain = Data("vertep/folder/v1".utf8)
    /// The format byte and the key version.
    static let headerSize = 1 + 4
    /// The nonce and the tag of AES-GCM.
    static let sealOverhead = 12 + 16
    /// The length of the compressed JSON, at the start of the plaintext.
    static let lengthSize = 4

    /// Seals `json` for the folder `folderID` with `key`.
    public static func seal(_ json: Data, folderID: UUID, key: FolderKey) throws -> Data {
        try seal(json, folderID: folderID, key: key, nonce: AES.GCM.Nonce())
    }

    /// Seals with the given nonce, so that a test can reproduce a test vector. Every other
    /// caller must pass a fresh random nonce: a nonce used twice with one key breaks AES-GCM.
    static func seal(_ json: Data, folderID: UUID, key: FolderKey, nonce: AES.GCM.Nonce) throws -> Data {
        let compressed = try compress(json)
        guard let length = UInt32(exactly: compressed.count) else { throw CryptoCoreError.compression }
        var plaintext = Data.bigEndian(length) + compressed
        let unpadded = headerSize + sealOverhead + plaintext.count
        let padded = (unpadded + blockSize - 1) / blockSize * blockSize
        plaintext.append(Data(count: padded - unpadded))

        let box = try AES.GCM.seal(
            plaintext,
            using: key.key,
            nonce: nonce,
            authenticating: associatedData(folderID: folderID, keyVersion: key.version)
        )
        guard let combined = box.combined else { throw CryptoCoreError.malformed }
        return header(keyVersion: key.version) + combined
    }

    /// The folder key version an envelope was sealed with, read from its header, so that
    /// the caller can pick the key to open it with. The header is not checked until the
    /// envelope is opened.
    public static func keyVersion(of envelope: Data) throws -> UInt32 {
        guard envelope.count >= headerSize else { throw CryptoCoreError.malformed }
        return envelope.bigEndianUInt32(at: 1)
    }

    /// Opens an envelope of the folder `folderID` with `key`, and returns the folder's JSON.
    ///
    /// It fails for another folder id, another key, another key version or any changed byte.
    public static func open(_ envelope: Data, folderID: UUID, key: FolderKey) throws -> Data {
        guard envelope.count >= blockSize, envelope.count % blockSize == 0 else {
            throw CryptoCoreError.malformed
        }
        let version = envelope[envelope.startIndex]
        guard version == formatVersion else { throw CryptoCoreError.unsupportedVersion(version) }
        guard try keyVersion(of: envelope) == key.version else { throw CryptoCoreError.wrongKeyVersion }

        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(combined: envelope.dropFirst(headerSize))
            plaintext = try AES.GCM.open(
                box,
                using: key.key,
                authenticating: associatedData(folderID: folderID, keyVersion: key.version)
            )
        } catch {
            throw CryptoCoreError.authenticationFailed
        }

        let plain = Data(plaintext)
        let length = Int(plain.bigEndianUInt32(at: 0))
        guard length <= plain.count - lengthSize else { throw CryptoCoreError.malformed }
        let compressed = plain[lengthSize..<lengthSize + length]
        guard plain[(lengthSize + length)...].allSatisfy({ $0 == 0 }) else { throw CryptoCoreError.malformed }
        return try decompress(Data(compressed))
    }

    static func header(keyVersion: UInt32) -> Data {
        Data([formatVersion]) + Data.bigEndian(keyVersion)
    }

    static func associatedData(folderID: UUID, keyVersion: UInt32) -> Data {
        domain + Data.uuid(folderID) + Data.bigEndian(keyVersion)
    }

    /// Raw DEFLATE (RFC 1951), with no zlib header: Foundation's `.zlib` algorithm.
    static func compress(_ data: Data) throws -> Data {
        guard !data.isEmpty else { return Data() }
        do {
            return try (data as NSData).compressed(using: .zlib) as Data
        } catch {
            throw CryptoCoreError.compression
        }
    }

    static func decompress(_ data: Data) throws -> Data {
        guard !data.isEmpty else { return Data() }
        do {
            return try (data as NSData).decompressed(using: .zlib) as Data
        } catch {
            throw CryptoCoreError.compression
        }
    }
}
