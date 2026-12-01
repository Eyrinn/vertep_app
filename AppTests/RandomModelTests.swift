// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import LocalStore
import Synchronization
import Testing
@testable import Vertep

/// The random screen's state on an in-memory database: the pick, the filters with their
/// counts, the session of the card, and the automatic watched mark with its undo.
@MainActor
@Suite struct RandomModelTests {
    // MARK: Pick

    @Test func withThreeUnwatchedAndOneWatchedTheCardShowsAnUnwatchedTitle() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await RandomFixtures.addMovies([1, 2, 3, 4], to: store)
        try await RandomFixtures.setWatched(ids[3], in: store)

        for seed in UInt64(1)...20 {
            let model = RandomFixtures.model(store: store, seed: seed)
            await model.reload()
            #expect(model.passingCount == 3)

            model.pick()

            let card = try #require(model.card)
            #expect(Array(ids[0...2]).contains(card.titleID))
        }
    }

    @Test func theCardShowsTheStoredFieldsOfItsTitle() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store, genres: [RandomFixtures.drama], runtime: 112)
        let model = RandomFixtures.model(store: store)
        await model.reload()

        model.pick()

        let card = try #require(model.card)
        #expect(card.title == "Synthetic Film 1")
        #expect(card.detailsLine.hasPrefix("1994 · Drama · "))
        #expect(card.detailsLine.hasSuffix(" · Ada Example"))
        #expect(card.overview == "A synthetic overview.")
        #expect(card.posterURL == URL(string: "https://image.tmdb.org/t/p/w500/poster-1.jpg"))
    }

    @Test func whenEveryTitleIsWatchedTheScreenShowsNothingToRandomize() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await RandomFixtures.addMovies([1, 2], to: store)
        for id in ids {
            try await RandomFixtures.setWatched(id, in: store)
        }
        let model = RandomFixtures.model(store: store)
        #expect(model.showsNothingToRandomize == false)

        await model.reload()

        #expect(model.showsNothingToRandomize)
        #expect(model.canPick == false)
        #expect(model.hasUnwatchedTitles == false)
        model.pick()
        #expect(model.card == nil)
    }

    @Test func filtersThatNoTitlePassesShowNothingToRandomize() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store)
        let model = RandomFixtures.model(store: store)
        await model.reload()

        model.toggleType(.tv)

        #expect(model.hasUnwatchedTitles)
        #expect(model.showsNothingToRandomize)
        #expect(model.canPick == false)
    }

    // MARK: Filters

    @Test func withDramaChosenEveryPickIsADrama() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let dramas = try await RandomFixtures.addMovies([1, 2], to: store, genres: [RandomFixtures.drama])
        _ = try await RandomFixtures.addMovies([3, 4], to: store, genres: [RandomFixtures.comedy])
        for seed in UInt64(1)...20 {
            let model = RandomFixtures.model(store: store, seed: seed)
            await model.reload()
            model.toggleGenre(18)
            #expect(model.passingCount == 2)

            model.pick()
            let first = try #require(model.card?.titleID)
            model.again()
            let second = try #require(model.card?.titleID)

            #expect(dramas.contains(first))
            #expect(dramas.contains(second))
        }
    }

    @Test func theChosenDecadeIsStillChosenAfterARestart() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store)
        let defaults = UserDefaults.emptyForTests()
        let model = RandomFixtures.model(store: store, defaults: defaults)
        await model.reload()

        model.toggleDecade(1990)

        let restarted = RandomFixtures.model(store: store, defaults: defaults)
        await restarted.reload()
        #expect(restarted.filters.decades == [1990])
        #expect(restarted.decadeOptions.first { $0.value == 1990 }?.isSelected == true)
    }

    @Test func withBothTypesAndUpTo90AHundredMinuteMovieIsNeverPickedAndASeriesCanBe() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let long = try await RandomFixtures.addMovies([1], to: store, runtime: 100)
        let show = try await RandomFixtures.addSeries([2], to: store, runtime: 50)
        var picked: Set<TitleID> = []
        for seed in UInt64(1)...20 {
            let model = RandomFixtures.model(store: store, seed: seed)
            await model.reload()
            model.toggleType(.movie)
            model.toggleType(.tv)
            model.chooseRuntime(.movieUpTo90)

            model.pick()
            picked.insert(try #require(model.card?.titleID))
        }
        #expect(!picked.contains(long[0]))
        #expect(picked == [show[0]])
    }

    @Test func withOnlySeriesAndUpTo30OnlyShortEpisodesArePicked() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let short = try await RandomFixtures.addSeries([1, 2], to: store, runtime: 25)
        _ = try await RandomFixtures.addSeries([3], to: store, runtime: 45)
        _ = try await RandomFixtures.addMovies([4], to: store, runtime: 20)
        let model = RandomFixtures.model(store: store)
        await model.reload()
        model.toggleType(.tv)

        #expect(model.runtimeOptions.map(\.value) == [.episodeUpTo30, .episodeUpTo60, .episodeLongerThan60])
        model.chooseRuntime(.episodeUpTo30)

        #expect(Set(model.passing.map(\.id)) == Set(short))
    }

    @Test func aTypeSwitchThatRemovesTheChosenRuntimeClearsIt() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addSeries([1], to: store)
        let defaults = UserDefaults.emptyForTests()
        let model = RandomFixtures.model(store: store, defaults: defaults)
        await model.reload()
        model.toggleType(.tv)
        model.chooseRuntime(.episodeUpTo60)

        model.toggleType(.movie)

        #expect(model.filters.runtime == nil)
        #expect(model.runtimeOptions.map(\.value) == [.movieUpTo90, .movieUpTo120, .movieLongerThan120])
        #expect(RandomSettings(defaults: defaults).filters.runtime == nil)
    }

    @Test func aTitleWithNoStoredGenreDoesNotPassTheGenreFilter() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let withGenre = try await RandomFixtures.addMovies([1], to: store, genres: [RandomFixtures.drama])
        // A title added from a search result has no details, so no genre and no runtime.
        _ = try await RandomFixtures.addMovies([2], to: store, details: false)
        let model = RandomFixtures.model(store: store)
        await model.reload()
        #expect(model.passingCount == 2)

        model.toggleGenre(18)
        #expect(model.passing.map(\.id) == withGenre)

        model.clearGenres()
        model.chooseRuntime(.movieUpTo120)
        #expect(model.passing.map(\.id) == withGenre)
    }

    // MARK: Counts

    @Test func aDecadeNoUnwatchedTitleIsFromIsDisabled() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store, year: 1994)
        let watched = try await RandomFixtures.addMovies([2], to: store, year: 1975)
        try await RandomFixtures.setWatched(watched[0], in: store)
        let model = RandomFixtures.model(store: store)
        await model.reload()

        let seventies = try #require(model.decadeOptions.first { $0.value == 1970 })
        let nineties = try #require(model.decadeOptions.first { $0.value == 1990 })
        #expect(seventies.count == 0)
        #expect(seventies.isDisabled)
        #expect(nineties.count == 1)
        #expect(nineties.isDisabled == false)
    }

    @Test func theDecadeMenuRunsFromTodayToTheTwenties() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store, year: 1994)
        // 2026-12-01.
        let model = RandomFixtures.model(store: store, now: { Date(timeIntervalSince1970: 1_796_083_200) })
        await model.reload()

        let decades: [Int] = Array(stride(from: 2020, through: 1920, by: -10))
        #expect(model.decadeOptions.map(\.value) == decades)
    }

    @Test func eachOptionCountsWithTheOtherFiltersAndTheCaptionCountsAll() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1, 2], to: store, genres: [RandomFixtures.drama])
        _ = try await RandomFixtures.addMovies([3], to: store, genres: [RandomFixtures.comedy])
        _ = try await RandomFixtures.addSeries([4], to: store, genres: [RandomFixtures.comedy])
        let model = RandomFixtures.model(store: store)
        await model.reload()
        #expect(model.passingCount == 4)
        #expect(model.genreOptions.map(\.value.name) == ["Comedy", "Drama"])

        model.toggleType(.movie)

        #expect(model.passingCount == 3)
        #expect(model.genreOptions.map(\.count) == [1, 2])
        model.toggleGenre(35)
        #expect(model.passingCount == 1)
        // The genre menu leaves the chosen genre out of its own counts.
        #expect(model.genreOptions.map(\.count) == [1, 2])
        #expect(model.genreOptions.map(\.isSelected) == [true, false])
    }

    @Test func aChosenGenreNoTitleHasAnyMoreIsDropped() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let drama = try await RandomFixtures.addMovies([1], to: store, genres: [RandomFixtures.drama])
        _ = try await RandomFixtures.addMovies([2], to: store, genres: [RandomFixtures.comedy])
        let model = RandomFixtures.model(store: store)
        await model.reload()
        model.toggleGenre(18)

        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await store.remove(drama[0], from: folder.id, at: FolderFixtures.date(20_000))
        await model.reload()

        #expect(model.filters.genreIDs.isEmpty)
    }

    // MARK: Session

    @Test func withThreePassingTitlesTwoSwipesDownShowThreeDifferentTitles() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1, 2, 3], to: store)
        for seed in UInt64(1)...20 {
            let model = RandomFixtures.model(store: store, seed: seed)
            await model.reload()

            model.pick()
            let first = try #require(model.card?.titleID)
            model.again()
            let second = try #require(model.card?.titleID)
            model.again()
            let third = try #require(model.card?.titleID)

            #expect(Set([first, second, third]).count == 3)
        }
    }

    @Test func afterEveryPassingTitleIsRejectedTheNextSwipeDownShowsOneAgain() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await RandomFixtures.addMovies([1, 2], to: store)
        let model = RandomFixtures.model(store: store)
        await model.reload()
        model.pick()
        model.again()
        #expect(model.session.rejected.count == 1)

        model.again()

        #expect(ids.contains(try #require(model.card?.titleID)))
        #expect(model.session.rejected.isEmpty)
    }

    @Test func leavingTheScreenEndsTheSession() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1, 2], to: store)
        let model = RandomFixtures.model(store: store)
        await model.reload()
        model.pick()
        model.again()

        model.screenLeft()

        #expect(model.session.rejected.isEmpty)
        #expect(model.card != nil)
    }

    @Test func closingTheCardEndsTheSession() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1, 2, 3], to: store)
        let model = RandomFixtures.model(store: store, marks: false)
        await model.reload()
        model.pick()
        model.again()

        await model.close()

        #expect(model.session.rejected.isEmpty)
        #expect(model.card == nil)
    }

    // MARK: Watched mark

    @Test func swipeUpMarksTheTitleWatchedAndOffersUndoFor5Seconds() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store)
        let sleeper = RandomSleeper()
        let model = RandomFixtures.model(store: store, sleep: { try await sleeper.sleep(for: $0) })
        await model.reload()
        model.pick()
        let titleID = try #require(model.card?.titleID)

        await model.close()

        #expect(model.card == nil)
        #expect(try await RandomFixtures.isWatched(titleID, in: store))
        #expect(model.showsNothingToRandomize)
        // The sleeper returns at once, so the toast may already be gone here.
        await model.undoTimer?.value
        #expect(await sleeper.requested == [.seconds(5)])
        #expect(model.pendingMark == nil)
    }

    @Test func undoMakesTheMarkedTitleUnwatchedAgain() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store)
        let model = RandomFixtures.model(store: store, sleep: { _ in try await Task.sleep(for: .seconds(3_600)) })
        await model.reload()
        model.pick()
        let titleID = try #require(model.card?.titleID)
        await model.close()
        #expect(model.pendingMark?.titleID == titleID)

        await model.undoMark()

        #expect(try await RandomFixtures.isWatched(titleID, in: store) == false)
        #expect(model.pendingMark == nil)
        #expect(model.passingCount == 1)
    }

    @Test func theMarkIsOfTheTitleOnTheCardAfterRerolls() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await RandomFixtures.addMovies([1, 2, 3], to: store)
        let model = RandomFixtures.model(store: store)
        await model.reload()
        model.pick()
        model.again()
        let shown = try #require(model.card?.titleID)

        await model.close()

        for id in ids {
            #expect(try await RandomFixtures.isWatched(id, in: store) == (id == shown))
        }
    }

    @Test func withTheSettingOffClosingTheCardLeavesTheTitleUnwatched() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store)
        let model = RandomFixtures.model(store: store, marks: false)
        await model.reload()
        model.pick()
        let titleID = try #require(model.card?.titleID)

        await model.close()

        #expect(model.card == nil)
        #expect(try await RandomFixtures.isWatched(titleID, in: store) == false)
        #expect(model.pendingMark == nil)
    }

    @Test func aReturnAfter61SecondsInTheBackgroundWithTheCardOpenMarksTheTitle() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store)
        let clock = RandomClock(FolderFixtures.date(10_000))
        let model = RandomFixtures.model(store: store, now: { clock.now }, sleep: { _ in try await Task.sleep(for: .seconds(3_600)) })
        await model.reload()
        model.pick()
        let titleID = try #require(model.card?.titleID)

        model.enteredBackground()
        clock.advance(by: 61)
        await model.enteredForeground()

        #expect(model.card == nil)
        #expect(try await RandomFixtures.isWatched(titleID, in: store))
        #expect(model.pendingMark?.titleID == titleID)
    }

    @Test func aReturnAfter60SecondsKeepsTheCardOpen() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store)
        let clock = RandomClock(FolderFixtures.date(10_000))
        let model = RandomFixtures.model(store: store, now: { clock.now })
        await model.reload()
        model.pick()
        let titleID = try #require(model.card?.titleID)

        model.enteredBackground()
        clock.advance(by: 60)
        await model.enteredForeground()

        #expect(model.card?.titleID == titleID)
        #expect(try await RandomFixtures.isWatched(titleID, in: store) == false)
    }

    @Test func aLongBackgroundWithTheSettingOffLeavesTheTitleUnwatched() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store)
        let clock = RandomClock(FolderFixtures.date(10_000))
        let model = RandomFixtures.model(store: store, marks: false, now: { clock.now })
        await model.reload()
        model.pick()
        let titleID = try #require(model.card?.titleID)

        model.enteredBackground()
        clock.advance(by: 600)
        await model.enteredForeground()

        #expect(model.card?.titleID == titleID)
        #expect(try await RandomFixtures.isWatched(titleID, in: store) == false)
    }

    @Test func aLongBackgroundWithNoCardMarksNothing() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        let ids = try await RandomFixtures.addMovies([1], to: store)
        let clock = RandomClock(FolderFixtures.date(10_000))
        let model = RandomFixtures.model(store: store, now: { clock.now })
        await model.reload()

        model.enteredBackground()
        clock.advance(by: 600)
        await model.enteredForeground()

        #expect(try await RandomFixtures.isWatched(ids[0], in: store) == false)
        #expect(model.pendingMark == nil)
    }
}

/// Builds the random screen's model and its folder for the tests.
@MainActor
enum RandomFixtures {
    static let drama = TitleGenre(id: 18, name: "Drama")
    static let comedy = TitleGenre(id: 35, name: "Comedy")

    static func model(
        store: any FolderStore,
        defaults: UserDefaults = .emptyForTests(),
        marks: Bool = true,
        now: @escaping @Sendable () -> Date = { FolderFixtures.date(10_000) },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
        seed: UInt64 = 1
    ) -> RandomModel {
        let settings = RandomSettings(defaults: defaults)
        if !marks {
            settings.marksWatchedAutomatically = false
        }
        return RandomModel(
            store: store,
            settings: settings,
            language: .en,
            personalFolderName: FolderFixtures.folderName,
            now: now,
            sleep: sleep,
            generator: TestGenerator(seed: seed)
        )
    }

    static func addMovies(
        _ numbers: [Int],
        to store: any FolderStore,
        year: Int = 1994,
        genres: [TitleGenre] = [drama],
        runtime: Int = 100,
        details: Bool = true
    ) async throws -> [TitleID] {
        try await add(.movie, numbers, to: store, year: year, genres: genres, runtime: runtime, details: details)
    }

    static func addSeries(
        _ numbers: [Int],
        to store: any FolderStore,
        year: Int = 2004,
        genres: [TitleGenre] = [drama],
        runtime: Int = 30
    ) async throws -> [TitleID] {
        try await add(.tv, numbers, to: store, year: year, genres: genres, runtime: runtime, details: true)
    }

    static func setWatched(_ id: TitleID, in store: any FolderStore) async throws {
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        try await store.setWatched(true, for: id, in: folder.id, at: FolderFixtures.date(5_000))
    }

    static func isWatched(_ id: TitleID, in store: any FolderStore) async throws -> Bool {
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        return try await store.items(in: folder.id).first { $0.titleID == id }?.isWatched == true
    }

    private static func add(
        _ mediaType: MediaType,
        _ numbers: [Int],
        to store: any FolderStore,
        year: Int,
        genres: [TitleGenre],
        runtime: Int,
        details: Bool
    ) async throws -> [TitleID] {
        let folder = try await store.ensurePersonalFolder(defaultName: FolderFixtures.folderName)
        var ids: [TitleID] = []
        for number in numbers {
            let id = try #require(TitleID(mediaType: mediaType, tmdbID: number))
            let name = mediaType == .movie ? "Synthetic Film \(number)" : "Synthetic Series \(number)"
            let result = TitleSearchResult(
                id: id,
                title: name,
                originalTitle: name,
                year: year,
                posterPath: "/poster-\(number).jpg",
                director: mediaType == .movie ? "Ada Example" : nil,
                creator: mediaType == .tv ? "Bo Example" : nil
            )
            try await store.add(result, language: .en, to: folder.id, at: FolderFixtures.date(TimeInterval(number) * 1_000))
            if details {
                try await store.write([
                    TitleMetadata(
                        titleID: id,
                        language: .en,
                        title: name,
                        originalTitle: name,
                        year: year,
                        posterPath: result.posterPath,
                        director: result.director,
                        creator: result.creator,
                        cast: ["Ann Sample"],
                        overview: "A synthetic overview.",
                        overviewLanguage: .en,
                        genres: genres,
                        runtime: runtime,
                        fetchedAt: FolderFixtures.date(TimeInterval(number) * 1_000)
                    ),
                ])
            }
            ids.append(id)
        }
        return ids
    }
}

/// A clock a test moves by hand.
final class RandomClock: Sendable {
    private let date: Mutex<Date>

    init(_ start: Date) {
        date = Mutex(start)
    }

    var now: Date { date.withLock { $0 } }

    func advance(by seconds: TimeInterval) {
        date.withLock { $0 += seconds }
    }
}

/// Records each duration the model asks to sleep for, and returns at once.
actor RandomSleeper {
    private(set) var requested: [Duration] = []

    func sleep(for duration: Duration) async throws {
        requested.append(duration)
    }
}

/// A random number generator that gives the same numbers for the same seed
/// (SplitMix64), so a test of random picks repeats exactly.
struct TestGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
