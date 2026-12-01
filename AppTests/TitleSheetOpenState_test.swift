// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import LocalStore
import Testing
@testable import Vertep

/// The "Add" and "Watched" buttons of a sheet opened from a folder row, before the sheet
/// has read the folder again.
@MainActor
@Suite struct TitleSheetOpenStateTests {
    @Test func aWatchedFolderTitleOpensInFolderAndWatchedBeforeTheFolderIsRead() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let row = try await Self.watchedFolderRow(movie: 1, in: store)

        let model = SheetFixtures.model(.folder(row), store: store, details: ScriptedTitleDetails { _ in .failure(.unavailable) })

        #expect(model.isInFolder)
        #expect(model.isWatched)
    }

    @Test func watchedBeforeTheFolderIsReadUnmarksAWatchedFolderTitle() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let row = try await Self.watchedFolderRow(movie: 1, in: store)
        let model = SheetFixtures.model(.folder(row), store: store, details: ScriptedTitleDetails { _ in .failure(.unavailable) })

        // The user taps "Watched" before `load()` has read the folder.
        await model.toggleWatched()

        #expect(model.isWatched == false)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        let item = try #require(try await store.items(in: folder.id).first)
        #expect(item.isWatched == false)
    }

    /// Adds a synthetic movie to the folder, marks it watched, and returns its row as the
    /// folder screen shows it.
    private static func watchedFolderRow(movie number: Int, in store: any FolderStore) async throws -> FolderRow {
        let added = try await SheetFixtures.folderRow(movie: number, in: store)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await store.setWatched(true, for: added.id, in: folder.id, at: FolderFixtures.date(2_000))
        let model = FolderFixtures.model(store: store, network: FakeNetworkStatus(online: false))
        await model.reload()
        let row = try #require(model.rows.first { $0.id == added.id })
        #expect(row.isWatched)
        return row
    }
}
