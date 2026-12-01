// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// One title of a folder file: the title id, the watched flag and the added date.
public struct FolderFileItem: Sendable, Hashable {
    public var titleID: TitleID
    public var isWatched: Bool
    public var addedAt: Date

    public init(titleID: TitleID, isWatched: Bool, addedAt: Date) {
        self.titleID = titleID
        self.isWatched = isWatched
        self.addedAt = addedAt
    }
}

/// What the app read from a folder file.
public struct FolderFileContents: Sendable, Hashable {
    /// The titles the app could read, in the order of the file.
    public var items: [FolderFileItem]
    /// How many items of the file the app skipped, because their id is not a valid title
    /// id or a field of the item cannot be read.
    public var skippedCount: Int

    public init(items: [FolderFileItem], skippedCount: Int) {
        self.items = items
        self.skippedCount = skippedCount
    }
}

/// Why the app cannot read a folder file. The app changes nothing for such a file.
public enum FolderFileError: Error, Equatable, Sendable {
    /// The file is not JSON, or not a folder file of this app.
    case otherFormat
    /// The file is a folder file of a version this app does not know.
    case unknownVersion(Int)
    /// The file says it is a folder file of a known version, but it has no list of items.
    case damaged
}

/// The folder file: the titles of a folder as a JSON file, which the app exports and
/// imports. `docs/export-format.md` describes the format.
public enum FolderFile {
    /// The value of the file's `format` field.
    public static let format = "vertep.folder"
    /// The version of the format that this app writes and reads.
    public static let version = 1

    /// Encodes the folder items that are not removed, oldest added first, with
    /// `exportedAt` as the export date.
    public static func encode(_ items: [FolderItem], exportedAt: Date) throws -> Data {
        let fileItems = items
            .filter { $0.deletedAt == nil }
            .sorted { ($0.addedAt, $0.titleID.rawValue) < ($1.addedAt, $1.titleID.rawValue) }
            .map {
                EncodedItem(id: $0.titleID.rawValue, watched: $0.isWatched, addedAt: DateText.format($0.addedAt))
            }
        let file = EncodedFile(
            format: format,
            version: version,
            exportedAt: DateText.format(exportedAt),
            items: fileItems
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(file)
    }

    /// Reads a folder file. An item whose id is not a valid title id, or whose fields
    /// cannot be read, is skipped and counted.
    public static func decode(_ data: Data) throws(FolderFileError) -> FolderFileContents {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data),
              header.format == format,
              let fileVersion = header.version
        else {
            throw .otherFormat
        }
        guard fileVersion == version else { throw .unknownVersion(fileVersion) }
        guard let body = try? decoder.decode(Body.self, from: data) else { throw .damaged }
        var items: [FolderFileItem] = []
        var skippedCount = 0
        for item in body.items {
            guard let rawID = item.id, let titleID = TitleID(rawValue: rawID),
                  let isWatched = item.watched,
                  let addedText = item.addedAt, let addedAt = DateText.parse(addedText)
            else {
                skippedCount += 1
                continue
            }
            items.append(FolderFileItem(titleID: titleID, isWatched: isWatched, addedAt: addedAt))
        }
        return FolderFileContents(items: items, skippedCount: skippedCount)
    }

    /// The name of the file exported at `date`: `vertep-folder-YYYY-MM-DD.json`, with the
    /// date as a calendar date in `timeZone`.
    public static func fileName(exportedAt date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "vertep-folder-\(day).json"
    }

    private struct EncodedFile: Encodable {
        let format: String
        let version: Int
        let exportedAt: String
        let items: [EncodedItem]
    }

    private struct EncodedItem: Encodable {
        let id: String
        let watched: Bool
        let addedAt: String
    }

    /// The fields that say which format and version a file has. A field of another type
    /// reads as missing.
    private struct Header: Decodable {
        let format: String?
        let version: Int?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            format = try? container.decode(String.self, forKey: .format)
            version = try? container.decode(Int.self, forKey: .version)
        }

        private enum CodingKeys: String, CodingKey {
            case format, version
        }
    }

    private struct Body: Decodable {
        let items: [LenientItem]
    }

    /// One item of the file. A field that is missing or of another type reads as nil,
    /// so that one bad item does not make the whole file unreadable.
    private struct LenientItem: Decodable {
        let id: String?
        let watched: Bool?
        let addedAt: String?

        init(from decoder: any Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            id = try? container?.decode(String.self, forKey: .id)
            watched = try? container?.decode(Bool.self, forKey: .watched)
            addedAt = try? container?.decode(String.self, forKey: .addedAt)
        }

        private enum CodingKeys: String, CodingKey {
            case id, watched, addedAt
        }
    }
}

/// Dates in a folder file: ISO 8601 in UTC, with milliseconds, the precision the local
/// database keeps.
///
/// A date is written as its nearest millisecond, as the local database stores it, and read
/// back as that millisecond. The milliseconds are written from a whole number rather than
/// by a date formatter: a date stored exactly on a millisecond can be a little less than it
/// once it is a binary number, and a formatter that cuts the fraction down would write the
/// millisecond before.
private enum DateText {
    static func format(_ date: Date) -> String {
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        let seconds = (milliseconds / 1000).rounded(.down)
        let fraction = Int(milliseconds - seconds * 1000)
        let whole = Date(timeIntervalSince1970: seconds).formatted(Date.ISO8601FormatStyle())
        // The whole-second form ends in "Z"; the milliseconds go before it.
        return whole.dropLast() + String(format: ".%03dZ", fraction)
    }

    /// Reads a date with or without fractional seconds, and with any UTC offset.
    static func parse(_ text: String) -> Date? {
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        guard let date = (try? fractional.parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text)) else {
            return nil
        }
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }
}
