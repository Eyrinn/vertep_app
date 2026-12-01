// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoKit
import Foundation

/// The recovery key: 128 random bits that the person writes down, and that wrap the
/// account key.
///
/// Its text is 26 Crockford base32 characters of the key and 2 characters of a checksum,
/// in 7 groups of 4 joined by dashes: `XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX`.
/// `docs/crypto.md`, "Recovery key", describes the encoding and the checksum.
public struct RecoveryKey: Sendable, Equatable {
    /// The 16 bytes of the key.
    public let rawRepresentation: Data

    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static let keyCharacters = 26
    static let checksumCharacters = 2
    static let groupSize = 4
    /// A prime above 31, so that changing any one character, or swapping two neighbours,
    /// always changes the checksum.
    static let checksumModulus = 1021

    /// A new random recovery key.
    public init() {
        self.rawRepresentation = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    }

    /// The recovery key with the given 16 bytes.
    public init(rawRepresentation: Data) throws {
        guard rawRepresentation.count == 16 else { throw CryptoCoreError.malformed }
        self.rawRepresentation = Data(rawRepresentation)
    }

    /// Parses the text the person typed.
    ///
    /// It ignores case and dashes, reads `O` as `0` and `I` and `L` as `1`, and checks the
    /// checksum before it returns, so a mistyped key never reaches a decryption.
    public init(text: String) throws {
        var values: [Int] = []
        for character in text.uppercased() where character != "-" {
            let normalised: Character = switch character {
            case "O": "0"
            case "I", "L": "1"
            default: character
            }
            guard let value = Self.alphabet.firstIndex(of: normalised) else {
                throw CryptoCoreError.invalidRecoveryKey
            }
            values.append(value)
        }
        guard values.count == Self.keyCharacters + Self.checksumCharacters else {
            throw CryptoCoreError.invalidRecoveryKey
        }
        let keyValues = Array(values.prefix(Self.keyCharacters))
        let checksum = values[Self.keyCharacters] << 5 | values[Self.keyCharacters + 1]
        guard checksum == Self.checksum(keyValues) else { throw CryptoCoreError.badChecksum }

        // 26 characters carry 130 bits. The last 2 are zero in every key this type writes.
        guard keyValues[Self.keyCharacters - 1] & 0b11 == 0 else { throw CryptoCoreError.invalidRecoveryKey }
        var bytes = Data()
        var buffer = 0
        var bits = 0
        for value in keyValues {
            buffer = buffer << 5 | value
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8(truncatingIfNeeded: buffer >> bits))
                buffer &= (1 << bits) - 1
            }
        }
        self.rawRepresentation = bytes
    }

    /// The text to show the person: 7 groups of 4 characters joined by dashes.
    public var text: String {
        var values: [Int] = []
        var buffer = 0
        var bits = 0
        for byte in rawRepresentation {
            buffer = buffer << 8 | Int(byte)
            bits += 8
            while bits >= 5 {
                bits -= 5
                values.append(buffer >> bits & 0b11111)
            }
            buffer &= (1 << bits) - 1
        }
        values.append(buffer << (5 - bits))
        let checksum = Self.checksum(values)
        values += [checksum >> 5, checksum & 0b11111]

        let characters = values.map { Self.alphabet[$0] }
        return stride(from: 0, to: characters.count, by: Self.groupSize)
            .map { String(characters[$0..<$0 + Self.groupSize]) }
            .joined(separator: "-")
    }

    /// The sum of each character's value times its position, counted from 1, modulo 1021.
    static func checksum(_ values: [Int]) -> Int {
        values.enumerated().reduce(0) { ($0 + ($1.offset + 1) * $1.element) % checksumModulus }
    }
}
