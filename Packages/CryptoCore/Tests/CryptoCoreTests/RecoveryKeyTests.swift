// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import CryptoCore
import Foundation
import Testing

@Suite struct RecoveryKeyTests {
    private static let alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

    @Test func aNewKeyHas128Bits() {
        #expect(RecoveryKey().rawRepresentation.count == 16)
        #expect(RecoveryKey() != RecoveryKey())
    }

    @Test func theTextIs7GroupsOf4() {
        let text = RecoveryKey().text
        let groups = text.split(separator: "-")

        #expect(text.count == 34)
        #expect(groups.count == 7)
        #expect(groups.allSatisfy { $0.count == 4 })
        #expect(text.replacingOccurrences(of: "-", with: "").allSatisfy { Self.alphabet.contains($0) })
    }

    @Test func theTextParsesBackToTheSameKey() throws {
        for _ in 0..<200 {
            let key = RecoveryKey()
            #expect(try RecoveryKey(text: key.text) == key)
        }
    }

    @Test func knownBytesHaveKnownText() throws {
        let zero = try RecoveryKey(rawRepresentation: Data(count: 16))
        let ones = try RecoveryKey(rawRepresentation: Data(repeating: 0xFF, count: 16))

        #expect(zero.text == "0000-0000-0000-0000-0000-0000-0000")
        // 25 characters of 31 ("Z"), then 3 bits set and 2 zero bits, which is 28 ("W"). The
        // checksum is (31 × (1 + … + 25) + 28 × 26) mod 1021 = 593 = 18 × 32 + 17 ("J", "H").
        #expect(ones.text == "ZZZZ-ZZZZ-ZZZZ-ZZZZ-ZZZZ-ZZZZ-ZWJH")
    }

    @Test func lowerCaseNoDashesAndOForZeroParseToTheSameKey() throws {
        let key = try recoveryKeyWithZeroAndOne()
        let typed = key.text
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "0", with: "O")
            .lowercased()

        #expect(typed.contains("o"))
        #expect(try RecoveryKey(text: typed) == key)
    }

    @Test func iAndLReadAsOne() throws {
        let key = try recoveryKeyWithZeroAndOne()

        #expect(key.text.contains("1"))
        #expect(try RecoveryKey(text: key.text.replacingOccurrences(of: "1", with: "I")) == key)
        #expect(try RecoveryKey(text: key.text.replacingOccurrences(of: "1", with: "l")) == key)
    }

    @Test func everySingleWrongCharacterIsABadChecksum() throws {
        let key = RecoveryKey()
        let characters = Array(key.text.replacingOccurrences(of: "-", with: ""))

        for position in characters.indices {
            for replacement in Self.alphabet where replacement != characters[position] {
                var typo = characters
                typo[position] = replacement
                #expect(throws: CryptoCoreError.badChecksum) {
                    try RecoveryKey(text: String(typo))
                }
            }
        }
    }

    @Test func everySwapOfNeighboursIsABadChecksum() throws {
        let key = RecoveryKey()
        let characters = Array(key.text.replacingOccurrences(of: "-", with: ""))

        for position in 0..<characters.count - 1 where characters[position] != characters[position + 1] {
            var swapped = characters
            swapped.swapAt(position, position + 1)
            #expect(throws: CryptoCoreError.badChecksum) {
                try RecoveryKey(text: String(swapped))
            }
        }
    }

    @Test(arguments: ["", "0000-0000-0000", "0000-0000-0000-0000-0000-0000-00000", "0000-0000-0000-0000-0000-0000-00U0"])
    func textOfTheWrongLengthOrAlphabetIsInvalid(text: String) {
        #expect(throws: CryptoCoreError.invalidRecoveryKey) {
            try RecoveryKey(text: text)
        }
    }

    @Test func nonZeroPaddingBitsAreInvalid() throws {
        // A last key character of 1 sets a padding bit. The checksum is made to match.
        var values = Array(repeating: 0, count: 26)
        values[25] = 1
        let checksum = RecoveryKey.checksum(values)
        let text = String((values + [checksum >> 5, checksum & 31]).map { RecoveryKey.alphabet[$0] })

        #expect(throws: CryptoCoreError.invalidRecoveryKey) {
            try RecoveryKey(text: text)
        }
    }
}

/// A recovery key whose text has both a `0` and a `1` among its key characters.
func recoveryKeyWithZeroAndOne() throws -> RecoveryKey {
    try RecoveryKey(rawRepresentation: Data([
        0x00, 0x44, 0x32, 0x14, 0xC7, 0x42, 0x54, 0xB6,
        0x35, 0xCF, 0x84, 0x65, 0x3A, 0x56, 0xD7, 0xC6,
    ]))
}
