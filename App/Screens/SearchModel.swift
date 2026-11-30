// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import Observation
import os

/// What the search on Home shows above the field.
enum SearchState: Equatable {
    /// No query is long enough to send. Home shows its prompt.
    case idle
    /// A search runs now.
    case searching
    /// The results of the latest query, at most `TitleSearchResult.maximumCount`.
    case results([TitleSearchResult])
    /// The latest query found nothing.
    case noResults
    /// There is no connection, or the search service could not answer.
    case unavailable
    /// This build has no search configured.
    case notConfigured
}

/// The state of the search on Home: the query, the live title search with its debounce
/// and its cancellation, and the "+" that adds a result to the personal folder.
@MainActor
@Observable
final class SearchModel {
    /// How long the query has to stay unchanged before a search starts.
    static let debounce: Duration = .milliseconds(300)

    /// The text in the search field. Each change schedules a new search and cancels the
    /// one that is scheduled or running.
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            scheduleSearch()
        }
    }

    private(set) var state: SearchState = .idle
    /// The titles that are in the personal folder. Their rows show "✓" instead of "+".
    private(set) var addedIDs: Set<TitleID> = []

    @ObservationIgnored let search: any TitleSearch
    @ObservationIgnored let store: any FolderStore
    @ObservationIgnored let language: SearchLanguage
    @ObservationIgnored private let personalFolderName: String
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var folderID: UUID?
    /// The search that is scheduled or running, if one is. Only this one may change
    /// `state`.
    @ObservationIgnored private(set) var searchTask: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "app.vertep.ios", category: "SearchModel")

    /// - Parameters:
    ///   - search: finds titles by name.
    ///   - store: holds the personal folder that "+" adds to.
    ///   - language: the language of the app, which titles are searched and stored in.
    ///   - personalFolderName: the name the personal folder gets if the model has to
    ///     create it.
    ///   - now: the current time, which an added title is stored with.
    ///   - sleep: waits for a duration; a scheduled search starts when it returns.
    init(
        search: any TitleSearch,
        store: any FolderStore,
        language: SearchLanguage,
        personalFolderName: String,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.search = search
        self.store = store
        self.language = language
        self.personalFolderName = personalFolderName
        self.now = now
        self.sleep = sleep
    }

    /// Return in the search field: searches the current query at once, without the
    /// debounce. A query shorter than `SearchQuery.minimumLength` sends nothing.
    func submit() {
        guard let searchQuery = SearchQuery(query) else { return }
        start(searchQuery, after: nil)
    }

    /// Searches the current query again, for example after the search was unavailable.
    func retry() {
        submit()
    }

    /// Home appeared: reads which titles the personal folder holds, since the folder
    /// screen may have removed some.
    func screenAppeared() async {
        await reloadAddedIDs()
    }

    /// Adds the title of a result to the personal folder, with the result's fields as its
    /// metadata, and shows "✓" on its row. A title that is in the folder already stays as
    /// it is.
    func add(_ result: TitleSearchResult) async {
        do {
            let folderID = try await personalFolderID()
            try await store.add(result, language: language, to: folderID, at: now())
            addedIDs.insert(result.id)
        } catch {
            logger.error("Could not add a title to the folder: \(String(describing: error), privacy: .public)")
        }
    }

    private func scheduleSearch() {
        guard let searchQuery = SearchQuery(query) else {
            searchTask?.cancel()
            searchTask = nil
            state = .idle
            return
        }
        start(searchQuery, after: Self.debounce)
    }

    /// Cancels the search that is scheduled or running, and starts one for `searchQuery`
    /// after `delay`, or at once when `delay` is nil.
    private func start(_ searchQuery: SearchQuery, after delay: Duration?) {
        searchTask?.cancel()
        let sleep = self.sleep
        searchTask = Task { [weak self] in
            if let delay {
                do {
                    try await sleep(delay)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            await self?.run(searchQuery)
        }
    }

    private func run(_ searchQuery: SearchQuery) async {
        state = .searching
        let next: SearchState
        do {
            let results = try await search.search(searchQuery.text, language: language)
            next = results.isEmpty ? .noResults : .results(results)
        } catch {
            switch error {
            case .notConfigured: next = .notConfigured
            // A request that failed for good says as little to a person as one that got
            // no answer: in both, search cannot answer now.
            case .unavailable, .failed: next = .unavailable
            }
        }
        // A cancelled search was replaced by a newer query, or the query became too short.
        // Its answer is never shown.
        guard !Task.isCancelled else { return }
        if case .results = next {
            await reloadAddedIDs()
            guard !Task.isCancelled else { return }
        }
        state = next
    }

    private func reloadAddedIDs() async {
        do {
            let folderID = try await personalFolderID()
            addedIDs = Set(try await store.items(in: folderID).map(\.titleID))
        } catch {
            logger.error("Could not read the folder: \(String(describing: error), privacy: .public)")
        }
    }

    /// The id of the personal folder. The model creates the folder when it does not
    /// exist yet.
    private func personalFolderID() async throws -> UUID {
        if let folderID { return folderID }
        let folder = try await store.ensurePersonalFolder(defaultName: personalFolderName)
        folderID = folder.id
        return folder.id
    }
}
