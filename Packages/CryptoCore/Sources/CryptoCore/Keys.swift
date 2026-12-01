// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoKit
import Foundation

/// Why a CryptoCore operation failed.
///
/// Opening an envelope reports `wrongKeyVersion` when the folder key's version is not the
/// key version in the envelope's header, and decrypts nothing. Otherwise opening and
/// unwrapping report `authenticationFailed` for every case that AES-GCM or HPKE rejects:
/// another key, another folder id, another key version given to an unwrap, another kind of
/// wrap or a changed byte. They do not say which one it was.
public enum CryptoCoreError: Error, Equatable, Sendable {
    /// The bytes do not have the length or the layout of the format.
    case malformed
    /// The envelope starts with a format version this package does not read.
    case unsupportedVersion(UInt8)
    /// The envelope was sealed with another version of the folder key than the one given.
    case wrongKeyVersion
    /// The authentication tag does not match.
    case authenticationFailed
    /// The folder JSON could not be compressed or decompressed.
    case compression
    /// The recovery key text has a character that is not in the alphabet, or a wrong length.
    case invalidRecoveryKey
    /// The recovery key text has a checksum that does not match its characters.
    case badChecksum
}

/// The account key: 256 bits that wrap the folder keys and the identity key.
///
/// `version` goes up when the account key is replaced. The recovery key wrap binds it.
public struct AccountKey: Sendable {
    public let key: SymmetricKey
    public let version: UInt32

    /// A new random account key.
    public init(version: UInt32) {
        self.key = SymmetricKey(size: .bits256)
        self.version = version
    }

    /// The account key with the given 32 bytes.
    public init(rawRepresentation: some ContiguousBytes, version: UInt32) throws {
        self.key = try symmetricKey256(rawRepresentation)
        self.version = version
    }

    /// The 32 bytes of the key.
    public var rawRepresentation: Data { key.withUnsafeBytes { Data($0) } }
}

/// A folder key: 256 bits that seal one folder.
///
/// `version` goes up when the folder key is replaced. The envelope and every folder key
/// wrap bind it.
public struct FolderKey: Sendable {
    public let key: SymmetricKey
    public let version: UInt32

    /// A new random folder key.
    public init(version: UInt32) {
        self.key = SymmetricKey(size: .bits256)
        self.version = version
    }

    /// The folder key with the given 32 bytes.
    public init(rawRepresentation: some ContiguousBytes, version: UInt32) throws {
        self.key = try symmetricKey256(rawRepresentation)
        self.version = version
    }

    /// The 32 bytes of the key.
    public var rawRepresentation: Data { key.withUnsafeBytes { Data($0) } }
}

private func symmetricKey256(_ bytes: some ContiguousBytes) throws -> SymmetricKey {
    let data = bytes.withUnsafeBytes { Data($0) }
    guard data.count == 32 else { throw CryptoCoreError.malformed }
    return SymmetricKey(data: data)
}

extension Data {
    /// The value as 4 bytes, most significant byte first.
    static func bigEndian(_ value: UInt32) -> Data {
        Swift.withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    /// The UUID's 16 bytes, in the order of its text form.
    static func uuid(_ id: UUID) -> Data {
        Swift.withUnsafeBytes(of: id.uuid) { Data($0) }
    }

    /// Reads 4 bytes at `offset`, most significant byte first.
    func bigEndianUInt32(at offset: Int) -> UInt32 {
        let start = startIndex + offset
        return self[start..<start + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }
}
