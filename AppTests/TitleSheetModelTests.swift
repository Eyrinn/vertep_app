// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import LocalStore
import Testing
@testable import Vertep

/// The state of the title sheet on an in-memory database: what it shows from each input,
/// the full cast, the offline fallback, and the "Add" and "Watched" buttons.
@MainActor
@Suite struct TitleSheetModelTests {
    @Test func aFolderMovieShowsItsStoredFieldsDirectorAndOverviewBeforeAnyRequest() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let row = try await SheetFixtures.folderRow(movie: 1, in: store)
        let details = ScriptedTitleDetails { _ in .failure(.unavailable) }
        let model = SheetFixtures.model(.folder(row), store: store, details: details)

        // Nothing has been requested yet: the sheet shows what the folder stored.
        #expect(model.title == "Synthetic Film 1")
        #expect(model.year == 2000)
        #expect(model.genre == "Drama")
        #expect(model.runtime == .movie(minutes: 120))
        #expect(model.director == "Ada Example")
        #expect(model.creator == nil)
        #expect(model.overview == "A synthetic overview of the second film.")
        #expect(model.cast == ["Ann Sample", "Bo Sample"])
        #expect(await details.requests.isEmpty)
    }

    @Test func aSeriesShowsItsCreatorAndItsRuntimePerEpisode() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let series = try SheetFixtures.result(series: 3)
        let details = ScriptedTitleDetails { _ in .success([SheetFixtures.details(of: series, castCount: 2, runtime: 47)]) }
        let model = SheetFixtures.model(.search(series), store: store, details: details)

        await model.load()

        #expect(model.creator == "Cy Example")
        #expect(model.director == nil)
        #expect(model.runtime == .episode(minutes: 47))
    }

    @Test func theSheetRequestsTheFullCastAndShowsEveryNameButStoresNone() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let row = try await SheetFixtures.folderRow(movie: 1, in: store)
        let film = try FolderFixtures.result(movie: 1)
        let details = ScriptedTitleDetails { _ in .success([SheetFixtures.details(of: film, castCount: 40)]) }
        let model = SheetFixtures.model(.folder(row), store: store, details: details)

        await model.load()

        let request = try #require(await details.requests.first)
        #expect(request.castSize == .full)
        #expect(request.ids == [film.id])
        #expect(model.cast.count == 40)
        // The folder row keeps its stored names.
        let folder = FolderFixtures.model(store: store, network: FakeNetworkStatus(online: false))
        await folder.reload()
        #expect(folder.rows.first?.castLine == "Ann Sample, Bo Sample")
    }

    @Test func offlineAFolderTitleShowsItsStoredCastAndEveryStoredField() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let row = try await SheetFixtures.folderRow(movie: 1, in: store)
        let details = ScriptedTitleDetails { _ in .failure(.unavailable) }
        let model = SheetFixtures.model(.folder(row), store: store, details: details, online: false)

        await model.load()

        #expect(await details.requests.isEmpty)
        #expect(model.cast == ["Ann Sample", "Bo Sample"])
        #expect(model.title == "Synthetic Film 1")
        #expect(model.genre == "Drama")
        #expect(model.runtime == .movie(minutes: 120))
        #expect(model.overview == "A synthetic overview of the second film.")
        #expect(model.showsNoConnection == false)
        #expect(model.isInFolder)
    }

    @Test func aFailedRequestForAFolderTitleShowsItsStoredCast() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let row = try await SheetFixtures.folderRow(movie: 1, in: store)
        let details = ScriptedTitleDetails { _ in .failure(.unavailable) }
        let model = SheetFixtures.model(.folder(row), store: store, details: details)

        await model.load()

        #expect(await details.requests.count == 1)
        #expect(model.cast == ["Ann Sample", "Bo Sample"])
    }

    @Test func aSearchTitleShowsItsDetailsWhenTheyArriveAndTheFolderStaysUnchanged() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let film = try FolderFixtures.result(movie: 4, title: "Searched Synthetic Film")
        let details = ScriptedTitleDetails { _ in .success([SheetFixtures.details(of: film, castCount: 12)]) }
        let model = SheetFixtures.model(.search(film), store: store, details: details)

        // The result's fields show at once.
        #expect(model.title == "Searched Synthetic Film")
        #expect(model.year == 2003)
        #expect(model.overview == nil)

        await model.load()

        #expect(model.overview == SheetFixtures.overview)
        #expect(model.genre == "Thriller")
        #expect(model.runtime == .movie(minutes: 101))
        #expect(model.cast.count == 12)
        #expect(model.isInFolder == false)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        #expect(try await store.items(in: folder.id).isEmpty)
        #expect(try await store.metadata(for: [film.id], preferring: .en).isEmpty)
    }

    @Test func offlineASearchTitleShowsItsResultFieldsAndTheNoConnectionText() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let film = try FolderFixtures.result(movie: 4, title: "Searched Synthetic Film")
        let details = ScriptedTitleDetails { _ in .failure(.unavailable) }
        let model = SheetFixtures.model(.search(film), store: store, details: details, online: false)

        await model.load()

        #expect(await details.requests.isEmpty)
        #expect(model.title == "Searched Synthetic Film")
        #expect(model.year == 2003)
        #expect(model.director == "Ada Example")
        #expect(model.showsNoConnection)
        #expect(model.isInFolder == false)
    }

    @Test func aServiceThatCannotAnswerShowsTheNoConnectionTextForASearchTitle() async throws {
        let film = try FolderFixtures.result(movie: 4)
        let model = SheetFixtures.model(
            .search(film),
            store: try LocalDatabase.inMemory().folderStore,
            details: ScriptedTitleDetails { _ in .failure(.unavailable) }
        )

        await model.load()

        #expect(model.showsNoConnection)
    }

    @Test func addOnASearchTitleWithDetailsStoresItsOverviewAndCastAndShowsInFolder() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let film = try FolderFixtures.result(movie: 4, title: "Searched Synthetic Film")
        let details = ScriptedTitleDetails { _ in .success([SheetFixtures.details(of: film, castCount: 40)]) }
        let model = SheetFixtures.model(.search(film), store: store, details: details, now: FolderFixtures.date(7_000))
        await model.load()

        await model.add()

        #expect(model.isInFolder)
        #expect(model.isWatched == false)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        let items = try await store.items(in: folder.id)
        #expect(items.map(\.titleID) == [film.id])
        #expect(items.first?.addedAt == FolderFixtures.date(7_000))
        let metadata = try #require(try await store.metadata(for: [film.id], preferring: .en)[film.id])
        #expect(metadata.overview == SheetFixtures.overview)
        // The app stores the default cast size; the sheet keeps showing the full cast.
        #expect(metadata.cast == (1...TitleDetails.castCount).map { "Cast Sample \($0)" })
        #expect(metadata.hasDetails)
        #expect(model.cast.count == 40)
    }

    @Test func addOfflineStoresTheKnownFields() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let film = try FolderFixtures.result(movie: 4, title: "Searched Synthetic Film")
        let model = SheetFixtures.model(
            .search(film),
            store: store,
            details: ScriptedTitleDetails { _ in .failure(.unavailable) },
            online: false
        )
        await model.load()

        await model.add()

        #expect(model.isInFolder)
        let metadata = try #require(try await store.metadata(for: [film.id], preferring: .en)[film.id])
        #expect(metadata.title == "Searched Synthetic Film")
        #expect(metadata.director == "Ada Example")
        #expect(metadata.hasDetails == false)
    }

    @Test func watchedOnATitleOutsideTheFolderAddsItAsWatched() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let film = try FolderFixtures.result(movie: 4)
        let model = SheetFixtures.model(
            .search(film),
            store: store,
            details: ScriptedTitleDetails { _ in .failure(.unavailable) },
            now: FolderFixtures.date(8_000)
        )
        await model.load()

        await model.toggleWatched()

        #expect(model.isInFolder)
        #expect(model.isWatched)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        let item = try #require(try await store.items(in: folder.id).first)
        #expect(item.titleID == film.id)
        #expect(item.isWatched)
        #expect(item.watchedUpdatedAt == FolderFixtures.date(8_000))
    }

    @Test func watchedTogglesTheFlagOfAFolderTitle() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let row = try await SheetFixtures.folderRow(movie: 1, in: store)
        let model = SheetFixtures.model(.folder(row), store: store, details: ScriptedTitleDetails { _ in .failure(.unavailable) })
        await model.load()
        #expect(model.isWatched == false)

        await model.toggleWatched()
        #expect(model.isWatched)

        await model.toggleWatched()
        #expect(model.isWatched == false)
        #expect(model.isInFolder)
    }

    @Test func aSearchResultAlreadyInTheFolderOpensInFolderWithItsStoredCast() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await SheetFixtures.folderRow(movie: 1, in: store)
        let film = try FolderFixtures.result(movie: 1)
        let model = SheetFixtures.model(
            .search(film),
            store: store,
            details: ScriptedTitleDetails { _ in .failure(.unavailable) },
            online: false
        )

        await model.load()

        #expect(model.isInFolder)
        #expect(model.cast == ["Ann Sample", "Bo Sample"])
        #expect(model.showsNoConnection == false)
    }

    @Test func folderAndSearchRowsShowTheChangeAfterTheSheet() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let film = try FolderFixtures.result(movie: 4)
        let folder = FolderFixtures.model(store: store, network: FakeNetworkStatus(online: false))
        let search = SearchFixtures.model(search: ScriptedTitleSearch { _ in .success([film]) }, store: store)
        await folder.reload()
        await search.screenAppeared()
        let model = SheetFixtures.model(.search(film), store: store, details: ScriptedTitleDetails { _ in .failure(.unavailable) })
        await model.load()

        await model.toggleWatched()
        // What the app root does when the sheet closes.
        await folder.reload()
        await search.screenAppeared()

        #expect(folder.rows.map(\.id) == [film.id])
        #expect(folder.rows.first?.isWatched == true)
        #expect(search.addedIDs == [film.id])
    }
}

/// Synthetic titles and the models the title sheet tests build.
enum SheetFixtures {
    static let overview = "A synthetic overview from the full details."

    @MainActor
    static func model(
        _ input: TitleSheetInput,
        store: any FolderStore,
        details: any TitleDetailsProvider,
        online: Bool = true,
        now: Date = FolderFixtures.date(10_000)
    ) -> TitleSheetModel {
        TitleSheetModel(
            input: input,
            store: store,
            details: details,
            network: FakeNetworkStatus(online: online),
            language: .en,
            personalFolderName: FolderFixtures.folderName,
            now: { now }
        )
    }

    /// Adds a synthetic movie with stored details to the folder, and returns its row as
    /// the folder screen shows it.
    @MainActor
    static func folderRow(movie number: Int, in store: any FolderStore) async throws -> FolderRow {
        let film = try FolderFixtures.result(movie: number)
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await store.add(film, language: .en, to: folder.id, at: FolderFixtures.date(1_000))
        try await store.write([FolderFixtures.details(of: film, fetchedAt: FolderFixtures.date(1_000))])
        let model = FolderFixtures.model(store: store, network: FakeNetworkStatus(online: false))
        await model.reload()
        return try #require(model.rows.first { $0.id == film.id })
    }

    static func result(series number: Int) throws -> TitleSearchResult {
        let id = try #require(TitleID(mediaType: .tv, tmdbID: number))
        return TitleSearchResult(
            id: id,
            title: "Synthetic Series \(number)",
            originalTitle: "Synthetic Series \(number)",
            year: 2010,
            posterPath: nil,
            director: nil,
            creator: "Cy Example"
        )
    }

    /// The details of a title with `castCount` synthetic cast names.
    static func details(of result: TitleSearchResult, castCount: Int, runtime: Int = 101) -> TitleDetails {
        TitleDetails(
            id: result.id,
            title: result.title,
            originalTitle: result.originalTitle,
            year: result.year,
            posterPath: result.posterPath,
            director: result.director,
            creator: result.creator,
            cast: (1...castCount).map { "Cast Sample \($0)" },
            overview: overview,
            overviewLanguage: .en,
            genres: [TitleGenre(id: 53, name: "Thriller")],
            runtime: runtime
        )
    }
}

/// A details provider that answers each request with what `answer` gives, and records
/// each request.
actor ScriptedTitleDetails: TitleDetailsProvider {
    private let answer: @Sendable (TitleDetailsRequest) -> Result<[TitleDetails], TitleDetailsError>
    private(set) var requests: [TitleDetailsRequest] = []

    init(answer: @escaping @Sendable (TitleDetailsRequest) -> Result<[TitleDetails], TitleDetailsError>) {
        self.answer = answer
    }

    func details(_ request: TitleDetailsRequest) async throws(TitleDetailsError) -> TitleDetailsResponse {
        requests.append(request)
        let results = try answer(request).get()
        let found = Set(results.map(\.id))
        return TitleDetailsResponse(results: results, notFound: request.ids.filter { !found.contains($0) })
    }
}
