// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import LocalStore
import Testing

@Suite struct FolderMergeTests {
    private let name = "Test folder"

    @Test func aTitleTheFolderDoesNotStoreIsAddedWithTheFileFields() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let folder = try await store.ensurePersonalFolder(defaultName: name)
        let fileItem = try self.fileItem("tmdb:movie:603", watched: true, addedAt: 1_000)

        #expect(try await store.merge([fileItem], into: folder.id, at: Date(timeIntervalSince1970: 5_000)) == 1)

        let item = try #require(try await store.items(in: folder.id).first)
        #expect(item.titleID == fileItem.titleID)
        #expect(item.isWatched)
        #expect(item.addedAt == Date(timeIntervalSince1970: 1_000))
        #expect(item.watchedUpdatedAt == Date(timeIntervalSince1970: 5_000))
        #expect(item.updatedAt == Date(timeIntervalSince1970: 5_000))
        // The metadata comes from the folder refresh, not from the file.
        #expect(try await store.metadata(for: [item.titleID], preferring: .en).isEmpty)
    }

    @Test func aTitleWatchedInTheFileAndUnwatchedInTheFolderIsThereOnceWatched() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let folder = try await store.ensurePersonalFolder(defaultName: name)
        let titleID = try #require(TitleID(rawValue: "tmdb:movie:603"))
        try await store.insert(item(in: folder, titleID, watched: false, at: 1_000))

        try await store.merge(
            [try fileItem("tmdb:movie:603", watched: true, addedAt: 2_000)],
            into: folder.id,
            at: Date(timeIntervalSince1970: 5_000)
        )

        let items = try await store.items(in: folder.id)
        #expect(items.count == 1)
        #expect(items.first?.isWatched == true)
        #expect(items.first?.watchedUpdatedAt == Date(timeIntervalSince1970: 5_000))
        #expect(items.first?.updatedAt == Date(timeIntervalSince1970: 5_000))
    }

    @Test func aTitleWatchedInTheFolderStaysWatchedAndKeepsTheEarlierAddedDate() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let folder = try await store.ensurePersonalFolder(defaultName: name)
        let early = try #require(TitleID(rawValue: "tmdb:movie:603"))
        let late = try #require(TitleID(rawValue: "tmdb:tv:1399"))
        try await store.insert(item(in: folder, early, watched: true, at: 1_000))
        try await store.insert(item(in: folder, late, watched: false, at: 3_000))

        try await store.merge(
            [
                try fileItem("tmdb:movie:603", watched: false, addedAt: 2_000),
                try fileItem("tmdb:tv:1399", watched: false, addedAt: 2_000),
            ],
            into: folder.id,
            at: Date(timeIntervalSince1970: 5_000)
        )

        let items = try await store.items(in: folder.id)
        #expect(items.map(\.titleID) == [early, late])
        #expect(items.map(\.isWatched) == [true, false])
        #expect(items.map(\.addedAt) == [Date(timeIntervalSince1970: 1_000), Date(timeIntervalSince1970: 2_000)])
        // The title whose fields did not change keeps its update dates.
        #expect(items.first?.updatedAt == Date(timeIntervalSince1970: 1_000))
        #expect(items.last?.updatedAt == Date(timeIntervalSince1970: 5_000))
        #expect(items.last?.watchedUpdatedAt == Date(timeIntervalSince1970: 3_000))
    }

    @Test func aRemovedTitleIsRestored() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let folder = try await store.ensurePersonalFolder(defaultName: name)
        let titleID = try #require(TitleID(rawValue: "tmdb:movie:603"))
        try await store.insert(item(in: folder, titleID, watched: true, at: 1_000))
        try await store.remove(titleID, from: folder.id, at: Date(timeIntervalSince1970: 2_000))

        try await store.merge(
            [try fileItem("tmdb:movie:603", watched: false, addedAt: 1_500)],
            into: folder.id,
            at: Date(timeIntervalSince1970: 5_000)
        )

        let item = try #require(try await store.items(in: folder.id).first)
        #expect(item.titleID == titleID)
        #expect(item.deletedAt == nil)
        #expect(item.isWatched)
        #expect(item.addedAt == Date(timeIntervalSince1970: 1_000))
    }

    @Test func aTitleTwiceInTheFileIsMergedOnce() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let folder = try await store.ensurePersonalFolder(defaultName: name)

        let count = try await store.merge(
            [
                try fileItem("tmdb:movie:603", watched: true, addedAt: 2_000),
                try fileItem("tmdb:movie:603", watched: false, addedAt: 1_000),
            ],
            into: folder.id,
            at: Date(timeIntervalSince1970: 5_000)
        )

        #expect(count == 1)
        let items = try await store.items(in: folder.id)
        #expect(items.count == 1)
        #expect(items.first?.isWatched == true)
        #expect(items.first?.addedAt == Date(timeIntervalSince1970: 1_000))
    }

    @Test func aFolderThatDoesNotExistGetsNoneOfTheFile() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let folder = try await store.ensurePersonalFolder(defaultName: name)

        await #expect(throws: (any Error).self) {
            try await store.merge(
                [try fileItem("tmdb:movie:603", watched: false, addedAt: 1_000)],
                into: UUID(),
                at: Date(timeIntervalSince1970: 5_000)
            )
        }
        #expect(try await store.items(in: folder.id).isEmpty)
    }

    @Test func anExportedFileRestoresTheTitlesAfterEveryTitleWasRemoved() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let folder = try await store.ensurePersonalFolder(defaultName: name)
        try await store.add(try searchResult("tmdb:movie:603"), language: .en, to: folder.id, at: Date(timeIntervalSince1970: 1_000.123))
        try await store.add(try searchResult("tmdb:tv:1399"), language: .en, to: folder.id, at: Date(timeIntervalSince1970: 2_000.456))
        let watchedID = try #require(TitleID(rawValue: "tmdb:movie:603"))
        try await store.setWatched(true, for: watchedID, in: folder.id, at: Date(timeIntervalSince1970: 3_000))
        let before = try await store.items(in: folder.id)
        let file = try FolderFile.encode(before, exportedAt: Date(timeIntervalSince1970: 4_000))
        for item in before {
            try await store.remove(item.titleID, from: folder.id, at: Date(timeIntervalSince1970: 5_000))
        }
        #expect(try await store.items(in: folder.id).isEmpty)

        let contents = try FolderFile.decode(file)
        try await store.merge(contents.items, into: folder.id, at: Date(timeIntervalSince1970: 6_000))

        let after = try await store.items(in: folder.id)
        #expect(after.map(\.titleID) == before.map(\.titleID))
        #expect(after.map(\.isWatched) == before.map(\.isWatched))
        #expect(after.map(\.addedAt) == before.map(\.addedAt))
    }

    @Test func anExportedFileFillsTheEmptyFolderOfAnotherDatabase() async throws {
        let source = try LocalDatabase.inMemory().folderStore
        let sourceFolder = try await source.ensurePersonalFolder(defaultName: name)
        try await source.add(try searchResult("tmdb:movie:603"), language: .en, to: sourceFolder.id, at: Date(timeIntervalSince1970: 1_000.123))
        try await source.add(try searchResult("tmdb:tv:1399"), language: .en, to: sourceFolder.id, at: Date(timeIntervalSince1970: 2_000.456))
        try await source.setWatched(true, for: try #require(TitleID(rawValue: "tmdb:tv:1399")), in: sourceFolder.id, at: Date(timeIntervalSince1970: 3_000))
        let exported = try await source.items(in: sourceFolder.id)
        let file = try FolderFile.encode(exported, exportedAt: Date(timeIntervalSince1970: 4_000))

        let target = try LocalDatabase.inMemory().folderStore
        let targetFolder = try await target.ensurePersonalFolder(defaultName: name)
        try await target.merge(try FolderFile.decode(file).items, into: targetFolder.id, at: Date(timeIntervalSince1970: 5_000))

        let imported = try await target.items(in: targetFolder.id)
        #expect(imported.map(\.titleID) == exported.map(\.titleID))
        #expect(imported.map(\.isWatched) == exported.map(\.isWatched))
        #expect(imported.map(\.addedAt) == exported.map(\.addedAt))
    }

    private func fileItem(_ rawID: String, watched: Bool, addedAt seconds: TimeInterval) throws -> FolderFileItem {
        FolderFileItem(
            titleID: try #require(TitleID(rawValue: rawID)),
            isWatched: watched,
            addedAt: Date(timeIntervalSince1970: seconds)
        )
    }

    private func item(in folder: Folder, _ titleID: TitleID, watched: Bool, at seconds: TimeInterval) -> FolderItem {
        let date = Date(timeIntervalSince1970: seconds)
        return FolderItem(
            folderID: folder.id,
            titleID: titleID,
            isWatched: watched,
            watchedUpdatedAt: date,
            addedAt: date,
            updatedAt: date
        )
    }

    private func searchResult(_ rawID: String) throws -> TitleSearchResult {
        let id = try #require(TitleID(rawValue: rawID))
        return TitleSearchResult(
            id: id,
            title: "Example title \(id.tmdbID)",
            originalTitle: "Example title \(id.tmdbID)",
            year: 1999,
            posterPath: nil,
            director: nil,
            creator: nil
        )
    }
}
