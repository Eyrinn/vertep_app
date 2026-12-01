// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import CryptoCore
import Foundation
import Testing

@Suite struct FolderEnvelopeTests {
    private let folderID = UUID(uuidString: "6F1C2A3B-4D5E-4F60-8172-93A4B5C6D7E8")!
    private let otherFolderID = UUID(uuidString: "0A1B2C3D-4E5F-4061-8273-A4B5C6D7E8F9")!

    @Test func aSealedFolderOpensToTheSameJSON() throws {
        let key = FolderKey(version: 1)
        let json = folderJSON(titles: 3)

        let envelope = try FolderEnvelope.seal(json, folderID: folderID, key: key)

        #expect(try FolderEnvelope.open(envelope, folderID: folderID, key: key) == json)
    }

    @Test func anEnvelopeStartsWithTheFormatAndTheKeyVersion() throws {
        let key = FolderKey(version: 0x0102_0304)

        let envelope = try FolderEnvelope.seal(folderJSON(titles: 1), folderID: folderID, key: key)

        #expect(Array(envelope.prefix(5)) == [0x01, 0x01, 0x02, 0x03, 0x04])
        #expect(try FolderEnvelope.keyVersion(of: envelope) == 0x0102_0304)
    }

    @Test func anEnvelopeForOneFolderDoesNotOpenForAnother() throws {
        let key = FolderKey(version: 1)
        let envelope = try FolderEnvelope.seal(folderJSON(titles: 3), folderID: folderID, key: key)

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try FolderEnvelope.open(envelope, folderID: otherFolderID, key: key)
        }
    }

    @Test func anEnvelopeDoesNotOpenWithAnotherKey() throws {
        let envelope = try FolderEnvelope.seal(folderJSON(titles: 3), folderID: folderID, key: FolderKey(version: 1))

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try FolderEnvelope.open(envelope, folderID: folderID, key: FolderKey(version: 1))
        }
    }

    @Test func anEnvelopeDoesNotOpenWithAnotherKeyVersion() throws {
        let key = FolderKey(version: 1)
        let envelope = try FolderEnvelope.seal(folderJSON(titles: 3), folderID: folderID, key: key)
        let sameBytesOtherVersion = try FolderKey(rawRepresentation: key.rawRepresentation, version: 2)

        #expect(throws: CryptoCoreError.wrongKeyVersion) {
            try FolderEnvelope.open(envelope, folderID: folderID, key: sameBytesOtherVersion)
        }
    }

    @Test func aChangedKeyVersionInTheHeaderDoesNotOpen() throws {
        let key = FolderKey(version: 1)
        var envelope = try FolderEnvelope.seal(folderJSON(titles: 3), folderID: folderID, key: key)
        envelope[4] = 2
        let sameBytesVersion2 = try FolderKey(rawRepresentation: key.rawRepresentation, version: 2)

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try FolderEnvelope.open(envelope, folderID: folderID, key: sameBytesVersion2)
        }
    }

    @Test func everyChangedByteMakesOpeningFail() throws {
        let key = FolderKey(version: 1)
        let envelope = try FolderEnvelope.seal(folderJSON(titles: 3), folderID: folderID, key: key)

        // The format byte, the key version, the nonce, the ciphertext, the padding and the tag.
        for index in [0, 1, 4, 5, 16, 17, 40, 2000, envelope.count - 17, envelope.count - 1] {
            var changed = envelope
            changed[index] ^= 0x01
            #expect(throws: CryptoCoreError.self) {
                try FolderEnvelope.open(changed, folderID: folderID, key: key)
            }
        }
    }

    @Test func anUnknownFormatVersionIsReported() throws {
        let key = FolderKey(version: 1)
        var envelope = try FolderEnvelope.seal(folderJSON(titles: 3), folderID: folderID, key: key)
        envelope[0] = 0x02

        #expect(throws: CryptoCoreError.unsupportedVersion(0x02)) {
            try FolderEnvelope.open(envelope, folderID: folderID, key: key)
        }
    }

    @Test func aTruncatedEnvelopeIsMalformed() throws {
        let key = FolderKey(version: 1)
        let envelope = try FolderEnvelope.seal(folderJSON(titles: 3), folderID: folderID, key: key)

        #expect(throws: CryptoCoreError.malformed) {
            try FolderEnvelope.open(envelope.dropLast(), folderID: folderID, key: key)
        }
        #expect(throws: CryptoCoreError.malformed) {
            try FolderEnvelope.keyVersion(of: envelope.prefix(4))
        }
    }

    @Test func foldersOf3And30TitlesSealTo4096Bytes() throws {
        let key = FolderKey(version: 1)

        let small = try FolderEnvelope.seal(folderJSON(titles: 3), folderID: folderID, key: key)
        let large = try FolderEnvelope.seal(folderJSON(titles: 30), folderID: folderID, key: key)

        #expect(small.count == 4096)
        #expect(large.count == 4096)
    }

    @Test(arguments: [0, 1, 4059, 4060, 8155, 8156, 20000])
    func everyEnvelopeIsAMultipleOf4096Bytes(randomBytes: Int) throws {
        // Random bytes do not compress, so these sizes land near the edges of one and of
        // two blocks.
        let key = FolderKey(version: 1)
        let json = Data((0..<randomBytes).map { _ in UInt8.random(in: 0...255) })

        let envelope = try FolderEnvelope.seal(json, folderID: folderID, key: key)

        #expect(envelope.count % 4096 == 0)
        #expect(envelope.count >= 4096)
        #expect(try FolderEnvelope.open(envelope, folderID: folderID, key: key) == json)
    }

    @Test func thePaddingIsAsSmallAsTheBlockAllows() throws {
        let key = FolderKey(version: 1)
        let fitsOneBlock = try FolderEnvelope.seal(folderJSON(titles: 3), folderID: folderID, key: key)
        let noise = Data((0..<5000).map { _ in UInt8.random(in: 0...255) })

        let twoBlocks = try FolderEnvelope.seal(noise, folderID: folderID, key: key)

        #expect(fitsOneBlock.count == 4096)
        #expect(twoBlocks.count == 8192)
    }
}

/// A synthetic folder of `titles` titles, in the shape a folder's JSON could have.
func folderJSON(titles: Int) -> Data {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let formatter = ISO8601DateFormatter()
    func timestamp(month: Int, day: Int, hour: Int, minute: Int) -> String {
        let components = DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)
        return formatter.string(from: calendar.date(from: components)!)
    }

    let items = (0..<titles).map { index in
        """
        {"titleID":"tmdb:movie:\(100_000 + index * 7919)","isWatched":\(index % 3 == 0),\
        "addedAt":"\(timestamp(month: 1, day: index % 28 + 1, hour: 10, minute: 0))",\
        "updatedAt":"\(timestamp(month: 2, day: index % 28 + 1, hour: 12, minute: 30))"}
        """
    }
    let json = """
    {"name":"Example folder","items":[\(items.joined(separator: ","))]}
    """
    return Data(json.utf8)
}
