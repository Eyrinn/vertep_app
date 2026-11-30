// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import LocalStore
import Synchronization
import Testing
@testable import Vertep

/// The state of the search on Home: the debounce, the cancellation of a search a newer
/// query replaced, the "+" and the "✓", and the state each search error shows.
@MainActor
@Suite struct SearchModelTests {
    @Test func aSearchRuns300MillisecondsAfterTheLastEditAndShowsItsResults() async throws {
        let film = try FolderFixtures.result(movie: 1, title: "Synthetic Film")
        let search = ScriptedTitleSearch { _ in .success([film]) }
        let sleeper = ManualSleeper()
        let model = try SearchFixtures.model(search: search, sleep: { try await sleeper.sleep(for: $0) })

        model.query = "Sy"
        model.query = "Syn"
        model.query = "Synthetic"
        let task = model.searchTask
        // Each edit scheduled a search; the two it replaced end when their wait does.
        await sleeper.waitForSleeps(3)

        // Nothing is sent before the wait has passed.
        #expect(await search.queries.isEmpty)
        #expect(model.state == .idle)

        await sleeper.releaseAll()
        await task?.value

        #expect(await search.queries == ["Synthetic"])
        #expect(await sleeper.requested == Array(repeating: .milliseconds(300), count: 3))
        #expect(model.state == .results([film]))
    }

    @Test func aQueryShorterThanTwoCharactersSendsNothing() async throws {
        let search = ScriptedTitleSearch { _ in .success([]) }
        let model = try SearchFixtures.model(search: search)

        model.query = " a "
        #expect(model.searchTask == nil)
        model.submit()
        #expect(model.searchTask == nil)

        #expect(await search.queries.isEmpty)
        #expect(model.state == .idle)
    }

    @Test func returnSearchesAtOnceWithoutTheWait() async throws {
        let search = ScriptedTitleSearch { _ in .success([]) }
        // The wait never ends by itself in this test.
        let model = try SearchFixtures.model(search: search, sleep: { _ in try await Task.sleep(for: .seconds(3_600)) })

        model.query = "Synthetic"
        model.submit()
        await model.searchTask?.value

        #expect(await search.queries == ["Synthetic"])
        #expect(model.state == .noResults)
    }

    @Test func anEditDuringASearchCancelsItAndItsResultsNeverShow() async throws {
        let first = try FolderFixtures.result(movie: 1, title: "First Synthetic Film")
        let second = try FolderFixtures.result(movie: 2, title: "Second Synthetic Film")
        let search = GatedTitleSearch()
        let model = try SearchFixtures.model(search: search)

        model.query = "First"
        let firstTask = model.searchTask
        await search.waitForQueries(1)
        #expect(model.state == .searching)

        model.query = "Second"
        await search.waitForQueries(2)
        // The first search answers after it was replaced.
        await search.answer(0, with: .success([first]))
        await firstTask?.value
        #expect(model.state == .searching)

        await search.answer(1, with: .success([second]))
        await model.searchTask?.value

        #expect(await search.queries == ["First", "Second"])
        #expect(model.state == .results([second]))
    }

    @Test func clearingTheQueryDuringASearchShowsThePromptAndNotItsResults() async throws {
        let film = try FolderFixtures.result(movie: 1)
        let search = GatedTitleSearch()
        let model = try SearchFixtures.model(search: search)

        model.query = "Synthetic"
        let task = model.searchTask
        await search.waitForQueries(1)

        model.query = ""
        #expect(model.state == .idle)
        await search.answer(0, with: .success([film]))
        await task?.value

        #expect(model.state == .idle)
    }

    @Test func tappingPlusAddsTheTitleWithItsMetadataAndShowsTheCheck() async throws {
        let film = try FolderFixtures.result(movie: 1, title: "Synthetic Film")
        let store = try LocalDatabase.inMemory().folderStore
        let model = SearchFixtures.model(
            search: ScriptedTitleSearch { _ in .success([film]) },
            store: store,
            now: FolderFixtures.date(5_000)
        )
        model.query = "Synthetic"
        model.submit()
        await model.searchTask?.value
        #expect(model.addedIDs.isEmpty)

        await model.add(film)

        #expect(model.addedIDs == [film.id])
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        let items = try await store.items(in: folder.id)
        #expect(items.map(\.titleID) == [film.id])
        #expect(items.first?.addedAt == FolderFixtures.date(5_000))
        let metadata = try #require(try await store.metadata(for: [film.id], preferring: .en)[film.id])
        #expect(metadata.title == "Synthetic Film")
        #expect(metadata.fetchedAt == FolderFixtures.date(5_000))
    }

    @Test func aResultForATitleInTheFolderShowsTheCheck() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await FolderFixtures.addTitles(1...1, to: store)
        let inFolder = try FolderFixtures.result(movie: 1)
        let notInFolder = try FolderFixtures.result(movie: 2)
        let model = SearchFixtures.model(
            search: ScriptedTitleSearch { _ in .success([inFolder, notInFolder]) },
            store: store
        )

        model.query = "Synthetic"
        model.submit()
        await model.searchTask?.value

        #expect(model.state == .results([inFolder, notInFolder]))
        #expect(model.addedIDs == Set(ids))
        #expect(!model.addedIDs.contains(notInFolder.id))
    }

    @Test func aTitleRemovedFromTheFolderShowsThePlusAgainWhenHomeAppears() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await FolderFixtures.addTitles(1...1, to: store)
        let model = SearchFixtures.model(search: ScriptedTitleSearch { _ in .success([]) }, store: store)
        await model.screenAppeared()
        #expect(model.addedIDs == Set(ids))

        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await store.remove(ids[0], from: folder.id, at: FolderFixtures.date(6_000))
        await model.screenAppeared()

        #expect(model.addedIDs.isEmpty)
    }

    @Test(arguments: [
        (TitleSearchError.notConfigured, SearchState.notConfigured),
        (TitleSearchError.unavailable, SearchState.unavailable),
        (TitleSearchError.failed, SearchState.unavailable),
    ])
    func eachSearchErrorShowsItsState(error: TitleSearchError, expected: SearchState) async throws {
        let model = try SearchFixtures.model(search: ScriptedTitleSearch { _ in .failure(error) })

        model.query = "Synthetic"
        model.submit()
        await model.searchTask?.value

        #expect(model.state == expected)
    }

    @Test func aSearchWithNoMatchShowsNoResults() async throws {
        let model = try SearchFixtures.model(search: ScriptedTitleSearch { _ in .success([]) })

        model.query = "Synthetic"
        model.submit()
        await model.searchTask?.value

        #expect(model.state == .noResults)
    }

    @Test func tryAgainAfterAnUnavailableSearchShowsTheResults() async throws {
        let film = try FolderFixtures.result(movie: 1)
        let answers = AnswerQueue([.failure(.unavailable), .success([film])])
        let model = try SearchFixtures.model(search: ScriptedTitleSearch { _ in answers.next() })

        model.query = "Synthetic"
        model.submit()
        await model.searchTask?.value
        #expect(model.state == .unavailable)

        model.retry()
        await model.searchTask?.value

        #expect(model.state == .results([film]))
    }
}

/// The models the search tests build.
enum SearchFixtures {
    @MainActor
    static func model(
        search: any TitleSearch,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in }
    ) throws -> SearchModel {
        model(search: search, store: try LocalDatabase.inMemory().folderStore, sleep: sleep)
    }

    @MainActor
    static func model(
        search: any TitleSearch,
        store: any FolderStore,
        now: Date = FolderFixtures.date(10_000),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in }
    ) -> SearchModel {
        SearchModel(
            search: search,
            store: store,
            language: .en,
            personalFolderName: FolderFixtures.folderName,
            now: { now },
            sleep: sleep
        )
    }
}

/// A title search that answers each query at once with what `answer` gives, and records
/// the queries it was asked.
actor ScriptedTitleSearch: TitleSearch {
    private let answer: @Sendable (String) -> Result<[TitleSearchResult], TitleSearchError>
    private(set) var queries: [String] = []

    init(answer: @escaping @Sendable (String) -> Result<[TitleSearchResult], TitleSearchError>) {
        self.answer = answer
    }

    func search(_ query: String, language: SearchLanguage) async throws(TitleSearchError) -> [TitleSearchResult] {
        queries.append(query)
        return try answer(query).get()
    }
}

/// Answers in the order they were given, one per call.
final class AnswerQueue: Sendable {
    private let answers: Mutex<[Result<[TitleSearchResult], TitleSearchError>]>

    init(_ answers: [Result<[TitleSearchResult], TitleSearchError>]) {
        self.answers = Mutex(answers)
    }

    func next() -> Result<[TitleSearchResult], TitleSearchError> {
        answers.withLock { $0.removeFirst() }
    }
}

/// A title search that holds each query until the test answers it, as a slow network
/// would. It ignores cancellation, as a server that already got the request does.
actor GatedTitleSearch: TitleSearch {
    private(set) var queries: [String] = []
    private var pending: [Int: CheckedContinuation<Result<[TitleSearchResult], TitleSearchError>, Never>] = [:]
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func search(_ query: String, language: SearchLanguage) async throws(TitleSearchError) -> [TitleSearchResult] {
        let index = queries.count
        let result = await withCheckedContinuation { continuation in
            queries.append(query)
            pending[index] = continuation
            let ready = waiters.filter { $0.count <= queries.count }
            waiters.removeAll { $0.count <= queries.count }
            for waiter in ready {
                waiter.continuation.resume()
            }
        }
        return try result.get()
    }

    /// Returns once the search was asked at least `count` queries.
    func waitForQueries(_ count: Int) async {
        guard queries.count < count else { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }

    /// Answers the query asked at `index`, counting from 0.
    func answer(_ index: Int, with result: Result<[TitleSearchResult], TitleSearchError>) {
        pending.removeValue(forKey: index)?.resume(returning: result)
    }
}

/// Holds every wait it is asked for until the test releases them.
actor ManualSleeper {
    private(set) var requested: [Duration] = []
    private var sleeping: [CheckedContinuation<Void, Never>] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func sleep(for duration: Duration) async throws {
        requested.append(duration)
        await withCheckedContinuation { continuation in
            sleeping.append(continuation)
            let ready = waiters.filter { $0.count <= requested.count }
            waiters.removeAll { $0.count <= requested.count }
            for waiter in ready {
                waiter.continuation.resume()
            }
        }
    }

    /// Returns once at least `count` waits were asked for.
    func waitForSleeps(_ count: Int) async {
        guard requested.count < count else { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }

    /// Ends every wait that is held now.
    func releaseAll() {
        let held = sleeping
        sleeping = []
        for continuation in held {
            continuation.resume()
        }
    }
}
