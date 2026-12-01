// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import Testing

@Suite struct FolderFileTests {
    private let folderID = UUID()

    @Test func exportWritesTheFormatTheVersionAndEveryTitleThatIsNotRemoved() throws {
        let watched = try item("tmdb:movie:603", watched: true, addedAt: 1_000.123)
        let unwatched = try item("tmdb:tv:1399", watched: false, addedAt: 2_000)
        var removed = try item("tmdb:movie:604", watched: false, addedAt: 3_000)
        removed.deletedAt = Date(timeIntervalSince1970: 4_000)

        let data = try FolderFile.encode([unwatched, removed, watched], exportedAt: Date(timeIntervalSince1970: 5_000))

        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["format"] as? String == "vertep.folder")
        #expect(json["version"] as? Int == 1)
        #expect(json["exportedAt"] as? String == "1970-01-01T01:23:20.000Z")
        let items = try #require(json["items"] as? [[String: Any]])
        #expect(items.map { $0["id"] as? String } == ["tmdb:movie:603", "tmdb:tv:1399"])
        #expect(items.map { $0["watched"] as? Bool } == [true, false])
        #expect(items.map { $0["addedAt"] as? String } == ["1970-01-01T00:16:40.123Z", "1970-01-01T00:33:20.000Z"])
    }

    @Test func aFileReadsBackAsTheTitlesItWasWrittenFrom() throws {
        let items = [
            try item("tmdb:movie:603", watched: true, addedAt: 1_000.5),
            try item("tmdb:tv:1399", watched: false, addedAt: 2_000.456),
        ]
        let exportedAt = Date(timeIntervalSince1970: 5_000)
        let file = try FolderFile.encode(items, exportedAt: exportedAt)

        let contents = try FolderFile.decode(file)

        #expect(contents.skippedCount == 0)
        #expect(contents.items.map(\.titleID) == items.map(\.titleID))
        #expect(contents.items.map(\.isWatched) == items.map(\.isWatched))
        #expect(contents.items.map(\.addedAt) == [Date(timeIntervalSince1970: 1_000.5), Date(timeIntervalSince1970: 2_000.456)])
        // Written again, the dates name the same milliseconds.
        let again = contents.items.map {
            FolderItem(
                folderID: folderID, titleID: $0.titleID, isWatched: $0.isWatched,
                watchedUpdatedAt: $0.addedAt, addedAt: $0.addedAt, updatedAt: $0.addedAt
            )
        }
        #expect(try FolderFile.encode(again, exportedAt: exportedAt) == file)
    }

    @Test func aDateIsWrittenAsItsNearestMillisecond() throws {
        let items = [
            try item("tmdb:movie:1", watched: false, addedAt: 1_000.4567),
            try item("tmdb:movie:2", watched: false, addedAt: -1.5),
        ]

        let data = try FolderFile.encode(items, exportedAt: Date(timeIntervalSince1970: 0))

        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let written = try #require(json["items"] as? [[String: Any]]).map { $0["addedAt"] as? String }
        #expect(written == ["1969-12-31T23:59:58.500Z", "1970-01-01T00:16:40.457Z"])
    }

    @Test func itemsWithAnInvalidIDOrAnUnreadableFieldAreSkippedAndCounted() throws {
        let data = Data("""
            {"format": "vertep.folder", "version": 1, "exportedAt": "2026-12-01T10:00:00Z",
             "items": [
               {"id": "tmdb:movie:603", "watched": true, "addedAt": "2026-11-30T10:00:00Z"},
               {"id": "tmdb:person:1", "watched": false, "addedAt": "2026-11-30T10:00:00Z"},
               {"id": "tmdb:movie:007", "watched": false, "addedAt": "2026-11-30T10:00:00Z"},
               {"id": 603, "watched": false, "addedAt": "2026-11-30T10:00:00Z"},
               {"id": "tmdb:tv:1399", "watched": "yes", "addedAt": "2026-11-30T10:00:00Z"},
               {"id": "tmdb:tv:1400", "watched": false, "addedAt": "yesterday"},
               {"id": "tmdb:tv:1401", "watched": false},
               "tmdb:tv:1402"
             ]}
            """.utf8)

        let contents = try FolderFile.decode(data)

        #expect(contents.items.map(\.titleID.rawValue) == ["tmdb:movie:603"])
        #expect(contents.items.first?.isWatched == true)
        #expect(contents.skippedCount == 7)
    }

    @Test(arguments: [
        #"{"format": "other.app", "version": 1, "items": []}"#,
        #"{"version": 1, "items": []}"#,
        #"{"format": "vertep.folder", "items": []}"#,
        #"[{"id": "tmdb:movie:603"}]"#,
        "Heat (1995)\nAlien",
        "",
    ])
    func aFileOfAnotherFormatIsRefused(text: String) {
        #expect(throws: FolderFileError.otherFormat) {
            try FolderFile.decode(Data(text.utf8))
        }
    }

    @Test func aFileOfAnUnknownVersionIsRefused() {
        let data = Data(#"{"format": "vertep.folder", "version": 2, "items": []}"#.utf8)

        #expect(throws: FolderFileError.unknownVersion(2)) {
            try FolderFile.decode(data)
        }
    }

    @Test func aFileWithNoListOfItemsIsRefused() {
        let data = Data(#"{"format": "vertep.folder", "version": 1, "items": {}}"#.utf8)

        #expect(throws: FolderFileError.damaged) {
            try FolderFile.decode(data)
        }
    }

    @Test func datesWithoutFractionalSecondsOrWithAnOffsetAreRead() throws {
        let data = Data("""
            {"format": "vertep.folder", "version": 1, "items": [
              {"id": "tmdb:movie:1", "watched": false, "addedAt": "1970-01-01T00:16:40Z"},
              {"id": "tmdb:movie:2", "watched": false, "addedAt": "1970-01-01T02:16:40+02:00"}
            ]}
            """.utf8)

        let contents = try FolderFile.decode(data)

        #expect(contents.items.map(\.addedAt) == [Date(timeIntervalSince1970: 1_000), Date(timeIntervalSince1970: 1_000)])
    }

    @Test func theFileNameIsTheCalendarDateOfTheExport() throws {
        let date = Date(timeIntervalSince1970: 1_764_633_600) // 2025-12-02T00:00:00Z
        let utc = try #require(TimeZone(identifier: "UTC"))
        let newYork = try #require(TimeZone(identifier: "America/New_York"))

        #expect(FolderFile.fileName(exportedAt: date, timeZone: utc) == "vertep-folder-2025-12-02.json")
        #expect(FolderFile.fileName(exportedAt: date, timeZone: newYork) == "vertep-folder-2025-12-01.json")
    }

    private func item(_ rawID: String, watched: Bool, addedAt seconds: TimeInterval) throws -> FolderItem {
        let addedAt = Date(timeIntervalSince1970: seconds)
        return FolderItem(
            folderID: folderID,
            titleID: try #require(TitleID(rawValue: rawID)),
            isWatched: watched,
            watchedUpdatedAt: addedAt,
            addedAt: addedAt,
            updatedAt: addedAt
        )
    }
}
