// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import DesignSystem
import Foundation
import Observation
import os

/// One option of a filter menu: what it shows, how many titles it gives with the other
/// filters, and whether it is chosen.
struct FilterOption<Value: Hashable>: Identifiable, Hashable {
    let value: Value
    /// How many unwatched titles the option gives with the other filters.
    let count: Int
    let isSelected: Bool

    var id: Value { value }

    /// An option that gives no title is disabled, unless it is chosen: a chosen option
    /// can always be turned off.
    var isDisabled: Bool { count == 0 && !isSelected }
}

/// A genre option: TMDB's id and the name the folder's metadata gives it.
struct GenreChoice: Hashable {
    let id: Int
    let name: String
}

/// The title on the random card.
struct RandomCard: Identifiable, Equatable {
    /// Tells two picks apart, the same title picked twice included.
    let id = UUID()
    let titleID: TitleID
    /// Nil when the app stored nothing about the title.
    let metadata: TitleMetadata?

    var title: String? { metadata?.title }

    /// The line under the title: the year, the first genre, the runtime, and the director
    /// of a movie or the creator of a series, each one only when it is known.
    var detailsLine: String {
        [
            metadata?.year.map { String($0) },
            metadata?.genres?.first?.name,
            metadata?.runtime.flatMap(Self.runtimeText),
            metadata?.director ?? metadata?.creator,
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    var overview: String? { metadata?.overview }

    /// The poster on TMDB's image service, at the size the card shows it.
    var posterURL: URL? {
        TMDBImage.posterURL(path: metadata?.posterPath, width: .large)
    }

    /// A runtime in minutes, in hours and minutes in the language of the app.
    private static func runtimeText(_ minutes: Int) -> String? {
        guard minutes > 0 else { return nil }
        return Duration.seconds(minutes * 60)
            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

/// A watched mark the random screen set, while it can still be undone.
struct PendingMark: Equatable {
    /// Tells two marks of the same title apart.
    let id = UUID()
    let titleID: TitleID
}

/// The state of the random screen: the unwatched titles of the personal folder, the
/// filters with their counts, the card with its session of picks, and the automatic
/// watched mark with its undo.
@MainActor
@Observable
final class RandomModel {
    /// How long a watched mark can be undone. The design holds a toast this long.
    static let undoDuration: Duration = .seconds(Primitives.Duration.hold)
    /// How long the app has to stay in the background with the card open before its
    /// return marks the title watched. Exactly this long does not mark it.
    static let backgroundMarkDelay: TimeInterval = 60
    /// The oldest decade the decade menu offers when no title is older.
    static let oldestListedDecade = 1920

    /// The unwatched titles of the folder, with the fields the filters read.
    private(set) var candidates: [RandomCandidate] = []
    /// The chosen filters. They are stored on the device whenever they change.
    private(set) var filters: PickFilters
    /// Every genre the folder's stored metadata names, by name.
    private(set) var genres: [GenreChoice] = []
    /// Whether the folder was read at least once.
    private(set) var hasLoaded = false
    /// The card, while it is open.
    private(set) var card: RandomCard?
    /// The last automatic watched mark, while it can still be undone.
    private(set) var pendingMark: PendingMark?
    /// The titles rejected since the session started.
    private(set) var session = PickSession()

    /// The titles that pass the filters.
    var passing: [RandomCandidate] { filters.passing(candidates) }
    /// How many unwatched titles the filters give. The caption under the chips shows it.
    var passingCount: Int { passing.count }
    /// Whether the folder holds any unwatched title, whatever the filters.
    var hasUnwatchedTitles: Bool { !candidates.isEmpty }
    /// Whether the random button can pick: some title passes the filters.
    var canPick: Bool { hasLoaded && passingCount > 0 }
    /// Whether the screen shows the nothing-to-randomize state: the folder was read and
    /// no title passes.
    var showsNothingToRandomize: Bool { hasLoaded && passingCount == 0 }

    /// The genre menu: every genre of the folder, with what each gives.
    var genreOptions: [FilterOption<GenreChoice>] {
        genres.map { genre in
            FilterOption(
                value: genre,
                count: filters.count(genre: genre.id, in: candidates),
                isSelected: filters.genreIDs.contains(genre.id)
            )
        }
    }

    /// The decade menu, newest first: every decade from the 1920s, or from an older
    /// title's decade, to the decade of today.
    var decadeOptions: [FilterOption<Int>] {
        let known = candidates.compactMap(\.year).map(PickFilters.decade(of:)) + Array(filters.decades)
        let currentYear = Calendar(identifier: .gregorian).component(.year, from: now())
        let newest = max(PickFilters.decade(of: currentYear), known.max() ?? .min)
        let oldest = min(Self.oldestListedDecade, known.min() ?? .max)
        return stride(from: newest, through: oldest, by: -10).map { decade in
            FilterOption(
                value: decade,
                count: filters.count(decade: decade, in: candidates),
                isSelected: filters.decades.contains(decade)
            )
        }
    }

    /// The runtime menu: the options of the set the types offer, shortest first.
    var runtimeOptions: [FilterOption<RuntimeOption>] {
        RuntimeOption.options(in: filters.runtimeOptionSet).map { option in
            FilterOption(
                value: option,
                count: filters.count(runtime: option, in: candidates),
                isSelected: filters.runtime == option
            )
        }
    }

    @ObservationIgnored let store: any FolderStore
    @ObservationIgnored let settings: RandomSettings
    @ObservationIgnored let language: SearchLanguage
    @ObservationIgnored private let personalFolderName: String
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var generator: any RandomNumberGenerator
    @ObservationIgnored private var folderID: UUID?
    /// When the app went to the background with the card open.
    @ObservationIgnored private var backgroundedAt: Date?
    /// Ends the undo of `pendingMark` once `undoDuration` has passed.
    @ObservationIgnored private(set) var undoTimer: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "app.vertep.ios", category: "RandomModel")

    /// - Parameters:
    ///   - settings: the stored filters and the automatic mark flag.
    ///   - language: the language of the app, which the card is shown in.
    ///   - personalFolderName: the name the personal folder gets if the model has to
    ///     create it.
    ///   - now: the current time, which every mark is stored with.
    ///   - sleep: waits for a duration; the undo of a mark ends when it returns.
    ///   - generator: the source of the random picks.
    init(
        store: any FolderStore,
        settings: RandomSettings,
        language: SearchLanguage,
        personalFolderName: String,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        generator: any RandomNumberGenerator = SystemRandomNumberGenerator()
    ) {
        self.store = store
        self.settings = settings
        self.language = language
        self.personalFolderName = personalFolderName
        self.now = now
        self.sleep = sleep
        self.generator = generator
        filters = settings.filters
    }

    // MARK: Folder

    /// Reads the unwatched titles of the folder and the stored metadata of every title
    /// again. A chosen genre that no title of the folder has any more is dropped, since
    /// the genre menu could no longer show it.
    func reload() async {
        do {
            let folderID = try await personalFolderID()
            let items = try await store.items(in: folderID)
            let metadata = try await store.metadata(for: items.map(\.titleID), preferring: language)
            candidates = items
                .filter { !$0.isWatched }
                .map { RandomCandidate(id: $0.titleID, metadata: metadata[$0.titleID]) }
            var names: [Int: String] = [:]
            for genre in items.compactMap({ metadata[$0.titleID]?.genres }).joined() where names[genre.id] == nil {
                names[genre.id] = genre.name
            }
            metadataByID = metadata
            genres = names
                .map { GenreChoice(id: $0.key, name: $0.value) }
                .sorted { lhs, rhs in
                    let order = lhs.name.localizedStandardCompare(rhs.name)
                    return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
                }
            let knownGenres = filters.genreIDs.filter { names[$0] != nil }
            if knownGenres != filters.genreIDs {
                updateFilters { $0.genreIDs = knownGenres }
            }
            hasLoaded = true
        } catch {
            logger.error("Could not read the folder: \(String(describing: error), privacy: .public)")
        }
    }

    /// The random screen became the shown page.
    func screenAppeared() async {
        await reload()
    }

    /// The person left the random screen: the session ends, and every rejection is
    /// forgotten. The card stays as it is.
    func screenLeft() {
        session.end()
    }

    // MARK: Filters

    /// Turns the Movies or the Series chip on or off.
    func toggleType(_ type: MediaType) {
        updateFilters { $0.setType(type, isOn: !$0.types.contains(type)) }
    }

    /// Chooses a genre, or takes it out of the choice.
    func toggleGenre(_ id: Int) {
        updateFilters { $0.genreIDs.formSymmetricDifference([id]) }
    }

    /// Chooses a decade, or takes it out of the choice.
    func toggleDecade(_ decade: Int) {
        updateFilters { $0.decades.formSymmetricDifference([decade]) }
    }

    /// Chooses a runtime option, or clears the runtime filter with nil.
    func chooseRuntime(_ option: RuntimeOption?) {
        updateFilters { $0.setRuntime(option) }
    }

    /// Clears the genre filter.
    func clearGenres() {
        updateFilters { $0.genreIDs = [] }
    }

    /// Clears the decade filter.
    func clearDecades() {
        updateFilters { $0.decades = [] }
    }

    private func updateFilters(_ change: (inout PickFilters) -> Void) {
        var next = filters
        change(&next)
        guard next != filters else { return }
        filters = next
        settings.filters = next
    }

    // MARK: Card

    /// The random button: opens the card on a title picked at random from the titles
    /// that pass the filters. Does nothing while the card is open or no title passes.
    func pick() {
        guard card == nil, let titleID = session.pick(from: passing.map(\.id), using: &generator) else { return }
        card = RandomCard(titleID: titleID, metadata: metadata(of: titleID))
    }

    /// Swipe down on the card: rejects its title for the rest of the session and shows
    /// another title that passes. When every title that passes has been rejected, the
    /// session forgets the rejections and picks among all of them.
    func again() {
        guard let card else { return }
        session.reject(card.titleID)
        guard let titleID = session.pick(from: passing.map(\.id), using: &generator) else {
            // No title passes any more: the card closes, and nothing is marked.
            self.card = nil
            session.end()
            return
        }
        self.card = RandomCard(titleID: titleID, metadata: metadata(of: titleID))
    }

    /// Swipe up on the card: closes it and ends the session. While the automatic mark is
    /// on, the title on the card is marked watched, and the mark can be undone for
    /// `undoDuration`.
    func close() async {
        guard let card else { return }
        self.card = nil
        session.end()
        backgroundedAt = nil
        guard settings.marksWatchedAutomatically else { return }
        await markWatched(card.titleID)
    }

    // MARK: Background

    /// The app went to the background. With the card open, the time is kept, so that the
    /// return can tell how long the app was away.
    func enteredBackground() {
        backgroundedAt = card == nil ? nil : now()
    }

    /// The app returned to the foreground. After more than `backgroundMarkDelay` seconds
    /// in the background with the card open, and while the automatic mark is on, the card
    /// closes and its title is marked watched, as a swipe up would. The folder is read
    /// again in every case.
    func enteredForeground() async {
        let since = backgroundedAt
        backgroundedAt = nil
        if let since, card != nil, settings.marksWatchedAutomatically,
           now().timeIntervalSince(since) > Self.backgroundMarkDelay {
            await close()
        } else {
            await reload()
        }
    }

    // MARK: Watched mark

    /// Puts the title of the last mark back to unwatched.
    func undoMark() async {
        guard let mark = pendingMark else { return }
        endUndo()
        do {
            let folderID = try await personalFolderID()
            try await store.setWatched(false, for: mark.titleID, in: folderID, at: now())
        } catch {
            logger.error("Could not undo the watched mark: \(String(describing: error), privacy: .public)")
        }
        await reload()
    }

    /// Marks the title watched and offers the undo, but only when the title is unwatched
    /// in the folder now. The person can mark the title watched themselves while its card
    /// stays open. That mark is theirs: this screen sets no mark of its own over it, and so
    /// offers no undo that would clear it.
    private func markWatched(_ titleID: TitleID) async {
        do {
            let folderID = try await personalFolderID()
            let item = try await store.items(in: folderID).first { $0.titleID == titleID }
            guard let item, !item.isWatched,
                  try await store.setWatched(true, for: titleID, in: folderID, at: now()) else {
                await reload()
                return
            }
        } catch {
            logger.error("Could not mark the title watched: \(String(describing: error), privacy: .public)")
            await reload()
            return
        }
        await reload()
        let mark = PendingMark(titleID: titleID)
        pendingMark = mark
        startUndoTimer(for: mark)
    }

    private func startUndoTimer(for mark: PendingMark) {
        undoTimer?.cancel()
        let sleep = self.sleep
        undoTimer = Task { [weak self] in
            do {
                try await sleep(Self.undoDuration)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.pendingMark == mark else { return }
            self.pendingMark = nil
            self.undoTimer = nil
        }
    }

    private func endUndo() {
        undoTimer?.cancel()
        undoTimer = nil
        pendingMark = nil
    }

    // MARK: Helpers

    /// The stored metadata of a title, read from the last reload.
    private func metadata(of titleID: TitleID) -> TitleMetadata? {
        metadataByID[titleID]
    }

    @ObservationIgnored private var metadataByID: [TitleID: TitleMetadata] = [:]

    /// The id of the personal folder. The model creates the folder when it does not
    /// exist yet.
    private func personalFolderID() async throws -> UUID {
        if let folderID { return folderID }
        let folder = try await store.ensurePersonalFolder(defaultName: personalFolderName)
        folderID = folder.id
        return folder.id
    }
}
