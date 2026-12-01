// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import Observation
import os

/// What the screen that opens the title sheet already knows about the title: the metadata
/// the app stored for a folder title, or the fields of a search result.
struct TitleSheetInput: Hashable, Identifiable {
    let titleID: TitleID
    /// The metadata stored for the title, or nil when none is stored.
    let metadata: TitleMetadata?
    /// The search result the sheet was opened from, or nil for a folder title.
    let result: TitleSearchResult?
    /// Whether the screen that opens the sheet knows the title is in the folder.
    let isInFolder: Bool
    /// Whether the screen that opens the sheet knows the title is marked watched.
    let isWatched: Bool

    var id: TitleID { titleID }

    /// A title of the folder, with what the app stored about it and its watched flag.
    static func folder(_ row: FolderRow) -> TitleSheetInput {
        TitleSheetInput(titleID: row.id, metadata: row.metadata, result: nil, isInFolder: true, isWatched: row.isWatched)
    }

    /// A search result. It may or may not be in the folder; the sheet reads the folder
    /// when it opens.
    static func search(_ result: TitleSearchResult) -> TitleSheetInput {
        TitleSheetInput(titleID: result.id, metadata: nil, result: result, isInFolder: false, isWatched: false)
    }
}

/// The runtime as the sheet shows it.
enum TitleSheetRuntime: Hashable {
    /// The runtime of a movie, in minutes.
    case movie(minutes: Int)
    /// The runtime of one episode of a series, in minutes.
    case episode(minutes: Int)
}

/// The state of the title sheet: what it shows of one title, the details request with the
/// full cast, and the "Add" and "Watched" buttons.
///
/// The sheet shows what the caller knew at once, and fills in the rest when the details
/// arrive. The full cast lives only in this state: the app keeps storing the default cast
/// size, which the folder rows show. Nothing is stored for a title that is not in the
/// folder until "Add" or "Watched".
@MainActor
@Observable
final class TitleSheetModel: Identifiable {
    let titleID: TitleID

    /// The metadata stored for the title, if any. A title in the folder reads it again
    /// when the sheet opens.
    private(set) var stored: TitleMetadata?
    /// The search result the sheet was opened from, if any.
    private(set) var result: TitleSearchResult?
    /// The details with the full cast, once they arrived.
    private(set) var details: TitleDetails?
    /// Whether the details request could not be answered: the device is offline, or the
    /// service failed.
    private(set) var detailsUnavailable = false
    /// Whether the details request is still running.
    private(set) var isLoadingDetails = false
    /// Whether the personal folder holds the title. It starts as what the opening screen
    /// knew, so the buttons show the right state before the sheet reads the folder.
    private(set) var isInFolder: Bool
    /// Whether the title is in the folder and marked watched. It starts as what the
    /// opening screen knew.
    private(set) var isWatched: Bool

    @ObservationIgnored let store: any FolderStore
    @ObservationIgnored let detailsProvider: any TitleDetailsProvider
    @ObservationIgnored let network: any NetworkStatus
    @ObservationIgnored let language: SearchLanguage
    @ObservationIgnored private let personalFolderName: String
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var folderID: UUID?
    @ObservationIgnored private let logger = Logger(subsystem: "app.vertep.ios", category: "TitleSheetModel")

    /// - Parameters:
    ///   - input: what the screen that opens the sheet knows about the title.
    ///   - store: holds the personal folder, which "Add" and "Watched" change.
    ///   - details: gets the details of the title with the full cast.
    ///   - network: tells whether the details request can be sent.
    ///   - language: the language of the app, which details are asked and stored in.
    ///   - personalFolderName: the name the personal folder gets if the model has to
    ///     create it.
    ///   - now: the current time, which every change is stored with.
    init(
        input: TitleSheetInput,
        store: any FolderStore,
        details: any TitleDetailsProvider,
        network: any NetworkStatus,
        language: SearchLanguage,
        personalFolderName: String,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        titleID = input.titleID
        stored = input.metadata
        result = input.result
        isInFolder = input.isInFolder
        isWatched = input.isInFolder && input.isWatched
        self.store = store
        detailsProvider = details
        self.network = network
        self.language = language
        self.personalFolderName = personalFolderName
        self.now = now
    }

    var mediaType: MediaType { titleID.mediaType }

    /// The title, or nil while nothing about it is known.
    var title: String? { details?.title ?? stored?.title ?? result?.title }

    var year: Int? { details?.year ?? stored?.year ?? result?.year }

    var posterPath: String? { details?.posterPath ?? stored?.posterPath ?? result?.posterPath }

    /// The first genre, or nil when none is known.
    var genre: String? { (details?.genres ?? stored?.genres)?.first?.name }

    /// The runtime of a movie, or of one episode of a series, when it is known.
    var runtime: TitleSheetRuntime? {
        guard let minutes = details?.runtime ?? stored?.runtime else { return nil }
        return mediaType == .tv ? .episode(minutes: minutes) : .movie(minutes: minutes)
    }

    /// The director of a movie, or nil when none is known.
    var director: String? {
        guard mediaType == .movie else { return nil }
        return details?.director ?? stored?.director ?? result?.director
    }

    /// The creator of a series, or nil when none is known.
    var creator: String? {
        guard mediaType == .tv else { return nil }
        return details?.creator ?? stored?.creator ?? result?.creator
    }

    /// The cast in billing order: every name of the details once they arrived, and the
    /// stored names until then or when they do not arrive.
    var cast: [String] { details?.cast ?? stored?.cast ?? [] }

    /// The full overview, or nil when none is known.
    var overview: String? { details?.overview ?? stored?.overview }

    /// Whether the sheet shows the "no connection" text in place of the overview: the
    /// details did not arrive and no overview is known.
    var showsNoConnection: Bool { detailsUnavailable && overview == nil }

    /// The sheet opened: reads whether the folder holds the title, and requests its
    /// details with the full cast. Sends nothing while the device is offline.
    func load() async {
        await readFolderState()
        await requestDetails()
    }

    /// Adds the title to the personal folder with the best metadata the sheet has: the
    /// details when they arrived, with the cast cut to the size the app stores, and
    /// otherwise the fields it knows. Does nothing for a title in the folder.
    func add() async {
        guard !isInFolder else { return }
        do {
            try await addToFolder()
        } catch {
            logger.error("Could not add a title to the folder: \(String(describing: error), privacy: .public)")
        }
        await readFolderState()
    }

    /// Turns the watched flag of the title on or off. A title that is not in the folder
    /// is added to it as watched.
    func toggleWatched() async {
        do {
            let folderID = try await personalFolderID()
            let watched = isInFolder ? !isWatched : true
            if !isInFolder {
                try await addToFolder()
            }
            try await store.setWatched(watched, for: titleID, in: folderID, at: now())
        } catch {
            logger.error("Could not change the watched flag: \(String(describing: error), privacy: .public)")
        }
        await readFolderState()
    }

    private func addToFolder() async throws {
        let folderID = try await personalFolderID()
        let date = now()
        try await store.add(searchFields, language: language, to: folderID, at: date)
        if var details {
            // The stored cast is the default size: the folder row shows it, and the full
            // cast is only the sheet's.
            details.cast = Array(details.cast.prefix(TitleDetails.castCount))
            try await store.write([TitleMetadata(details, language: language, fetchedAt: date)])
        }
    }

    /// The fields a search result carries, from the best source the sheet has.
    private var searchFields: TitleSearchResult {
        TitleSearchResult(
            id: titleID,
            title: title ?? "",
            originalTitle: details?.originalTitle ?? stored?.originalTitle ?? result?.originalTitle ?? title ?? "",
            year: year,
            posterPath: posterPath,
            director: director,
            creator: creator
        )
    }

    private func readFolderState() async {
        do {
            let folderID = try await personalFolderID()
            let item = try await store.items(in: folderID).first { $0.titleID == titleID }
            isInFolder = item != nil
            isWatched = item?.isWatched ?? false
            if item != nil, let metadata = try await store.metadata(for: [titleID], preferring: language)[titleID] {
                stored = metadata
            }
        } catch {
            logger.error("Could not read the folder: \(String(describing: error), privacy: .public)")
        }
    }

    private func requestDetails() async {
        guard let request = TitleDetailsRequest(ids: [titleID], language: language, castSize: .full) else { return }
        isLoadingDetails = true
        defer { isLoadingDetails = false }
        guard await network.isOnline() else {
            detailsUnavailable = true
            return
        }
        do {
            let response = try await detailsProvider.details(request)
            details = response.results.first { $0.id == titleID }
        } catch {
            logger.info("Title details are not available now: \(String(describing: error), privacy: .public)")
            // A build with no details source has no connection to miss.
            detailsUnavailable = error != .notConfigured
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

/// What every title sheet is built from. The app root holds one and builds a model for
/// each sheet it opens.
struct TitleSheetFactory {
    let store: any FolderStore
    let details: any TitleDetailsProvider
    let network: any NetworkStatus
    let language: SearchLanguage
    let personalFolderName: String

    @MainActor
    func model(for input: TitleSheetInput) -> TitleSheetModel {
        TitleSheetModel(
            input: input,
            store: store,
            details: details,
            network: network,
            language: language,
            personalFolderName: personalFolderName
        )
    }
}
