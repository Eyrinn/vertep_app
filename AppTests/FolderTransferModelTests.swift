// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import LocalStore
import Testing
@testable import Vertep

/// The export and import of the personal folder in the settings, on an in-memory database:
/// the file an export writes, what an import merges, and the result or the error it shows.
@MainActor
@Suite struct FolderTransferModelTests {
    /// 2026-12-01T10:15:30Z.
    private let exportDate = Date(timeIntervalSince1970: 1_796_120_130)

    @Test func exportWritesBothTitlesOneWatchedWithTheirAddedDatesUnderTheDatedName() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await FolderFixtures.addTitles(1...2, to: store)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await store.setWatched(true, for: ids[0], in: folder.id, at: FolderFixtures.date(5_000))
        let model = model(store: store)

        await model.export()

        let file = try #require(model.exportedFile)
        #expect(file.url.lastPathComponent == "vertep-folder-2026-12-01.json")
        let contents = try FolderFile.decode(try Data(contentsOf: file.url))
        #expect(contents.items == [
            FolderFileItem(titleID: ids[0], isWatched: true, addedAt: FolderFixtures.date(1_000)),
            FolderFileItem(titleID: ids[1], isWatched: false, addedAt: FolderFixtures.date(2_000)),
        ])
        #expect(model.exportFailed == false)
    }

    @Test func exportLeavesOutARemovedTitle() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await FolderFixtures.addTitles(1...2, to: store)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await store.remove(ids[1], from: folder.id, at: FolderFixtures.date(5_000))
        let model = model(store: store)

        await model.export()

        let file = try #require(model.exportedFile)
        let contents = try FolderFile.decode(try Data(contentsOf: file.url))
        #expect(contents.items.map(\.titleID) == [ids[0]])
    }

    @Test func theExportedFileIsDeletedWhenTheShareSheetCloses() async throws {
        let model = model(store: try LocalDatabase.inMemory().folderStore)
        await model.export()
        let file = try #require(model.exportedFile)
        #expect(FileManager.default.fileExists(atPath: file.url.path))

        model.exportClosed(file)

        #expect(FileManager.default.fileExists(atPath: file.url.path) == false)
    }

    @Test func importOfAWatchedTitleTheFolderHoldsUnwatchedLeavesItOnceWatched() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await FolderFixtures.addTitles(1...1, to: store)
        let model = model(store: store)

        await model.importFile(file(items: [item(ids[0], watched: true, addedAt: "1970-01-01T00:16:40.000Z")]))

        let items = try await personalItems(store)
        #expect(items.map(\.titleID) == [ids[0]])
        #expect(items.map(\.isWatched) == [true])
        #expect(model.importResult?.importedCount == 1)
        #expect(model.importResult?.skippedCount == 0)
        #expect(model.importFailure == nil)
    }

    @Test func importRestoresARemovedTitleWithItsEarlierAddedDate() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await FolderFixtures.addTitles(1...1, to: store)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await store.remove(ids[0], from: folder.id, at: FolderFixtures.date(5_000))
        let model = model(store: store)

        await model.importFile(file(items: [item(ids[0], watched: false, addedAt: "1970-01-01T00:33:20.000Z")]))

        let items = try await personalItems(store)
        #expect(items.map(\.titleID) == [ids[0]])
        #expect(items.first?.addedAt == FolderFixtures.date(1_000))
    }

    @Test func itemsWithAnInvalidIDAreSkippedAndCountedInTheResult() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let model = model(store: store)

        await model.importFile(file(items: [
            #"{"id": "tmdb:movie:603", "watched": false, "addedAt": "2026-11-20T18:02:11.125Z"}"#,
            #"{"id": "tmdb:movie:0", "watched": false, "addedAt": "2026-11-20T18:02:11.125Z"}"#,
            #"{"id": "imdb:tt0133093", "watched": true, "addedAt": "2026-11-20T18:02:11.125Z"}"#,
        ]))

        let items = try await personalItems(store)
        #expect(items.map(\.titleID.rawValue) == ["tmdb:movie:603"])
        #expect(model.importResult?.importedCount == 1)
        #expect(model.importResult?.skippedCount == 2)
    }

    @Test(arguments: [
        (#"{"format": "other.app", "version": 1, "items": []}"#, FolderImportFailure.otherFormat),
        (#"not json"#, FolderImportFailure.otherFormat),
        (#"{"format": "vertep.folder", "version": 2, "items": []}"#, FolderImportFailure.unknownVersion),
        (#"{"format": "vertep.folder", "version": 1}"#, FolderImportFailure.damaged),
    ])
    func aFileTheAppCannotReadChangesNothingAndShowsAnError(text: String, failure: FolderImportFailure) async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await FolderFixtures.addTitles(1...1, to: store)
        let before = try await personalItems(store)
        let imports = ImportCounter()
        let model = model(store: store, imported: { imports.count += 1 })

        await model.importFile(Data(text.utf8))

        #expect(model.importFailure == failure)
        #expect(model.importResult == nil)
        #expect(try await personalItems(store) == before)
        #expect(before.map(\.titleID) == ids)
        #expect(imports.count == 0)
    }

    @Test func aFileWithVersion2ChangesNothingEvenWithValidItems() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let model = model(store: store)

        await model.importFile(file(version: 2, items: [
            #"{"id": "tmdb:movie:603", "watched": true, "addedAt": "2026-11-20T18:02:11.125Z"}"#,
        ]))

        #expect(model.importFailure == .unknownVersion)
        #expect(try await personalItems(store).isEmpty)
    }

    @Test func aFileThatCannotBeOpenedShowsAnError() async throws {
        let model = model(store: try LocalDatabase.inMemory().folderStore)
        let missing = FileManager.default.temporaryDirectory.appending(path: "missing-\(UUID().uuidString).json")

        await model.importFile(at: missing)

        #expect(model.importFailure == .unreadable)
    }

    @Test func exportDeleteEveryTitleAndImportRestoreTheSameTitlesFlagsAndDates() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await FolderFixtures.addTitles(1...3, to: store)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await store.setWatched(true, for: ids[1], in: folder.id, at: FolderFixtures.date(5_000))
        let before = try await personalItems(store)
        let model = model(store: store)
        await model.export()
        let file = try #require(model.exportedFile)
        for id in ids {
            try await store.remove(id, from: folder.id, at: FolderFixtures.date(6_000))
        }
        #expect(try await personalItems(store).isEmpty)

        await model.importFile(at: file.url)

        let after = try await personalItems(store)
        #expect(after.map(\.titleID) == before.map(\.titleID))
        #expect(after.map(\.isWatched) == before.map(\.isWatched))
        #expect(after.map(\.addedAt) == before.map(\.addedAt))
        #expect(model.importResult?.importedCount == 3)
    }

    @Test func anImportIntoAnEmptyDatabaseRestoresTheTitlesAndTheirWatchedFlags() async throws {
        let source = try LocalDatabase.inMemory().folderStore
        let ids = try await FolderFixtures.addTitles(1...2, to: source)
        let sourceFolder = try await source.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await source.setWatched(true, for: ids[1], in: sourceFolder.id, at: FolderFixtures.date(5_000))
        let exporter = model(store: source)
        await exporter.export()
        let file = try #require(exporter.exportedFile)
        let target = try LocalDatabase.inMemory().folderStore
        let importer = model(store: target)

        await importer.importFile(at: file.url)

        let items = try await personalItems(target)
        #expect(items.map(\.titleID) == ids)
        #expect(items.map(\.isWatched) == [false, true])
    }

    @Test func aChangingImportTellsTheScreensToReadTheFolderAgain() async throws {
        let imports = ImportCounter()
        let model = model(store: try LocalDatabase.inMemory().folderStore, imported: { imports.count += 1 })

        await model.importFile(file(items: [
            #"{"id": "tmdb:tv:1399", "watched": false, "addedAt": "2026-11-28T09:40:00.000Z"}"#,
        ]))

        #expect(imports.count == 1)
    }

    @Test func theResultOfAnImportHidesOnlyItsOwnToast() async throws {
        let model = model(store: try LocalDatabase.inMemory().folderStore)
        await model.importFile(file(items: []))
        let first = try #require(model.importResult)
        await model.importFile(file(items: []))
        let second = try #require(model.importResult)

        model.dismissResult(first)
        #expect(model.importResult == second)

        model.dismissResult(second)
        #expect(model.importResult == nil)
    }

    // MARK: - Helpers

    private func model(
        store: any FolderStore,
        imported: @escaping @MainActor () async -> Void = {}
    ) -> FolderTransferModel {
        FolderTransferModel(
            store: store,
            personalFolderName: FolderFixtures.folderName,
            directory: FileManager.default.temporaryDirectory.appending(path: "FolderTransferTests-\(UUID().uuidString)"),
            timeZone: TimeZone(identifier: "UTC")!,
            now: { [exportDate] in exportDate },
            imported: imported
        )
    }

    private func personalItems(_ store: any FolderStore) async throws -> [FolderItem] {
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        return try await store.items(in: folder.id)
    }

    private func item(_ id: TitleID, watched: Bool, addedAt: String) -> String {
        #"{"id": "\#(id.rawValue)", "watched": \#(watched), "addedAt": "\#(addedAt)"}"#
    }

    private func file(version: Int = 1, items: [String]) -> Data {
        let text = #"{"format": "vertep.folder", "version": \#(version), "exportedAt": "2026-12-01T10:15:30.000Z", "items": [\#(items.joined(separator: ", "))]}"#
        return Data(text.utf8)
    }
}

/// Counts the calls of the closure a model runs after an import.
@MainActor
private final class ImportCounter {
    var count = 0
}
