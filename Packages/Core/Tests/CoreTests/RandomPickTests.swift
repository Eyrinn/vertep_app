// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import Testing

/// The filters of the random pick, their option counts, and the session of picks.
@Suite struct RandomPickTests {
    // MARK: Type

    @Test func noTypeOrBothTypesAdmitEveryType() throws {
        let titles = [try movie(1), try series(2)]
        var filters = PickFilters()
        #expect(filters.passing(titles).count == 2)

        filters.setType(.movie, isOn: true)
        filters.setType(.tv, isOn: true)
        #expect(filters.passing(titles).count == 2)
        #expect(filters.isTypeActive == false)
    }

    @Test func oneTypeAdmitsOnlyThatType() throws {
        let titles = [try movie(1), try series(2)]
        var filters = PickFilters()
        filters.setType(.tv, isOn: true)
        #expect(filters.passing(titles).map(\.id) == [titles[1].id])

        filters.setType(.tv, isOn: false)
        filters.setType(.movie, isOn: true)
        #expect(filters.passing(titles).map(\.id) == [titles[0].id])
    }

    // MARK: Genre and decade

    @Test func everyTitleTheDramaGenreAdmitsHasDrama() throws {
        let titles = [
            try movie(1, genres: [Genre.drama]),
            try movie(2, genres: [Genre.comedy]),
            try movie(3, genres: [Genre.comedy, Genre.drama]),
        ]
        let filters = PickFilters(genreIDs: [Genre.drama])
        #expect(filters.passing(titles).map(\.id) == [titles[0].id, titles[2].id])
    }

    @Test func severalGenresAdmitATitleWithAnyOfThem() throws {
        let titles = [
            try movie(1, genres: [Genre.drama]),
            try movie(2, genres: [Genre.comedy]),
            try movie(3, genres: [Genre.horror]),
        ]
        let filters = PickFilters(genreIDs: [Genre.drama, Genre.comedy])
        #expect(filters.passing(titles).map(\.id) == [titles[0].id, titles[1].id])
    }

    @Test func aDecadeAdmitsEveryYearOfIt() throws {
        let titles = [
            try movie(1, year: 1989),
            try movie(2, year: 1990),
            try movie(3, year: 1999),
            try movie(4, year: 2000),
        ]
        let filters = PickFilters(decades: [1990])
        #expect(filters.passing(titles).map(\.id) == [titles[1].id, titles[2].id])
        #expect(PickFilters.decade(of: 1997) == 1990)
        #expect(PickFilters.decade(of: 2000) == 2000)
    }

    @Test func aTitleWithoutAValueDoesNotPassAnActiveFilterOfThatField() throws {
        let unknown = try movie(1, year: nil, genres: nil, runtime: nil)
        let noGenre = try movie(2, genres: [])
        #expect(PickFilters().admits(unknown))
        #expect(!PickFilters(genreIDs: [Genre.drama]).admits(unknown))
        #expect(!PickFilters(genreIDs: [Genre.drama]).admits(noGenre))
        #expect(!PickFilters(decades: [1990]).admits(unknown))
        #expect(!PickFilters(runtime: .movieLongerThan120).admits(unknown))
        #expect(!PickFilters(runtime: .movieUpTo90).admits(try movie(3, runtime: 0)))
    }

    @Test func aTitleWithNoStoredMetadataHasNoValueForAnyField() throws {
        let id = try #require(TitleID(mediaType: .movie, tmdbID: 7))
        let candidate = RandomCandidate(id: id, metadata: nil)
        #expect(candidate.year == nil)
        #expect(candidate.genreIDs == nil)
        #expect(candidate.runtime == nil)
    }

    // MARK: Runtime

    @Test func withBothTypesAndUpTo90AHundredMinuteMovieFailsAndASeriesPasses() throws {
        let long = try movie(1, runtime: 100)
        let short = try movie(2, runtime: 90)
        let show = try series(3, runtime: 200)
        var filters = PickFilters(types: [.movie, .tv])
        filters.setRuntime(.movieUpTo90)
        #expect(filters.runtime == .movieUpTo90)
        #expect(filters.passing([long, short, show]).map(\.id) == [short.id, show.id])
    }

    @Test func aSeriesWithoutARuntimePassesAMovieOption() throws {
        let show = try series(1, runtime: nil)
        #expect(PickFilters(runtime: .movieUpTo90).admits(show))
    }

    @Test func withOnlySeriesTheOptionsArePerEpisode() throws {
        var filters = PickFilters()
        #expect(filters.runtimeOptionSet == .movie)
        filters.setType(.movie, isOn: true)
        #expect(filters.runtimeOptionSet == .movie)
        filters.setType(.tv, isOn: true)
        #expect(filters.runtimeOptionSet == .movie)
        filters.setType(.movie, isOn: false)
        #expect(filters.runtimeOptionSet == .episode)
        #expect(RuntimeOption.options(in: .episode) == [.episodeUpTo30, .episodeUpTo60, .episodeLongerThan60])
        #expect(RuntimeOption.options(in: .movie) == [.movieUpTo90, .movieUpTo120, .movieLongerThan120])
    }

    @Test func withOnlySeriesAndUpTo30OnlyEpisodesOf30MinutesOrLessPass() throws {
        let titles = [
            try series(1, runtime: 25),
            try series(2, runtime: 30),
            try series(3, runtime: 45),
            try series(4, runtime: nil),
            try movie(5, runtime: 20),
        ]
        var filters = PickFilters(types: [.tv])
        filters.setRuntime(.episodeUpTo30)
        #expect(filters.passing(titles).map(\.id) == [titles[0].id, titles[1].id])
    }

    @Test(arguments: [
        (RuntimeOption.movieUpTo90, 90, true), (.movieUpTo90, 91, false),
        (.movieUpTo120, 120, true), (.movieUpTo120, 121, false),
        (.movieLongerThan120, 120, false), (.movieLongerThan120, 121, true),
        (.episodeUpTo30, 30, true), (.episodeUpTo30, 31, false),
        (.episodeUpTo60, 60, true), (.episodeUpTo60, 61, false),
        (.episodeLongerThan60, 60, false), (.episodeLongerThan60, 61, true),
    ])
    func eachOptionHasItsBound(option: RuntimeOption, minutes: Int, admitted: Bool) {
        #expect(option.admits(minutes: minutes) == admitted)
    }

    @Test func aTypeChangeThatRemovesTheChosenOptionClearsTheRuntime() {
        var filters = PickFilters(types: [.tv], runtime: .episodeUpTo30)
        #expect(filters.runtime == .episodeUpTo30)

        filters.setType(.movie, isOn: true)
        #expect(filters.runtime == nil)

        filters.setRuntime(.movieUpTo120)
        filters.setType(.movie, isOn: false)
        #expect(filters.runtime == nil)
    }

    @Test func aTypeChangeThatKeepsTheSetKeepsTheRuntime() {
        var filters = PickFilters(runtime: .movieUpTo90)
        filters.setType(.movie, isOn: true)
        filters.setType(.tv, isOn: true)
        #expect(filters.runtime == .movieUpTo90)
    }

    @Test func anOptionOfTheOtherSetIsNotChosen() {
        var filters = PickFilters()
        filters.setRuntime(.episodeUpTo30)
        #expect(filters.runtime == nil)
        #expect(PickFilters(types: [.movie], runtime: .episodeUpTo60).runtime == nil)
    }

    // MARK: Counts

    @Test func eachOptionCountsWithTheOtherFilters() throws {
        let titles = [
            try movie(1, year: 1994, genres: [Genre.drama], runtime: 80),
            try movie(2, year: 1996, genres: [Genre.comedy], runtime: 130),
            try movie(3, year: 2004, genres: [Genre.drama], runtime: 100),
            try series(4, year: 1998, genres: [Genre.drama], runtime: 40),
        ]
        let filters = PickFilters(genreIDs: [Genre.drama], decades: [1990])
        #expect(filters.passing(titles).map(\.id) == [titles[0].id, titles[3].id])
        // The genre count leaves the chosen genres out, and keeps the decade.
        #expect(filters.count(genre: Genre.comedy, in: titles) == 1)
        #expect(filters.count(genre: Genre.drama, in: titles) == 2)
        // The decade count leaves the chosen decades out, and keeps the genre.
        #expect(filters.count(decade: 2000, in: titles) == 1)
        #expect(filters.count(decade: 1970, in: titles) == 0)
        // A movie option counts the series too, since series pass it.
        #expect(filters.count(runtime: .movieUpTo90, in: titles) == 2)
        #expect(filters.count(runtime: .movieLongerThan120, in: titles) == 1)
    }

    @Test func aDecadeNoTitleIsFromCountsZero() throws {
        let titles = [try movie(1, year: 1985), try movie(2, year: 2011)]
        #expect(PickFilters().count(decade: 1970, in: titles) == 0)
        #expect(PickFilters().count(decade: 1980, in: titles) == 1)
    }

    // MARK: Storage

    @Test func filtersSurviveEncoding() throws {
        var filters = PickFilters(genreIDs: [Genre.drama], decades: [1990])
        filters.setType(.tv, isOn: true)
        filters.setRuntime(.episodeUpTo60)
        let decoded = try JSONDecoder().decode(PickFilters.self, from: JSONEncoder().encode(filters))
        #expect(decoded == filters)
    }

    @Test func aStoredOptionOfTheOtherSetIsDropped() throws {
        let json = Data(#"{"types":["movie"],"genreIDs":[],"decades":[],"runtime":"episodeUpTo30"}"#.utf8)
        let decoded = try JSONDecoder().decode(PickFilters.self, from: json)
        #expect(decoded.types == [.movie])
        #expect(decoded.runtime == nil)
    }

    // MARK: Session

    @Test func threePassingTitlesGiveThreeDifferentPicksBeforeARepeat() throws {
        let ids = try (1...3).map { try #require(TitleID(mediaType: .movie, tmdbID: $0)) }
        for seed in UInt64(1)...50 {
            var generator = SeededGenerator(seed: seed)
            var session = PickSession()
            var shown: [TitleID] = []
            for _ in 0..<3 {
                let picked = try #require(session.pick(from: ids, using: &generator))
                shown.append(picked)
                session.reject(picked)
            }
            #expect(Set(shown).count == 3)
        }
    }

    @Test func afterEveryTitleIsRejectedTheSessionPicksAmongAllAgain() throws {
        let ids = try (1...2).map { try #require(TitleID(mediaType: .movie, tmdbID: $0)) }
        var generator = SeededGenerator(seed: 7)
        var session = PickSession()
        session.reject(ids[0])
        session.reject(ids[1])

        let picked = try #require(session.pick(from: ids, using: &generator))
        #expect(ids.contains(picked))
        #expect(session.rejected.isEmpty)
    }

    @Test func aRejectionThatNoLongerPassesDoesNotBlockThePick() throws {
        let ids = try (1...2).map { try #require(TitleID(mediaType: .movie, tmdbID: $0)) }
        var generator = SeededGenerator(seed: 3)
        var session = PickSession()
        session.reject(ids[0])
        #expect(session.pick(from: [ids[1]], using: &generator) == ids[1])
        #expect(session.rejected == [ids[0]])
    }

    @Test func nothingPassingPicksNothing() {
        var generator = SeededGenerator(seed: 1)
        var session = PickSession()
        #expect(session.pick(from: [], using: &generator) == nil)
    }

    @Test func thePickIsUniform() throws {
        let ids = try (1...4).map { try #require(TitleID(mediaType: .movie, tmdbID: $0)) }
        var generator = SeededGenerator(seed: 11)
        var session = PickSession()
        var counts: [TitleID: Int] = [:]
        for _ in 0..<4_000 {
            counts[try #require(session.pick(from: ids, using: &generator)), default: 0] += 1
        }
        for id in ids {
            // Each of four titles is expected 1,000 times; 850 is far below any likely draw.
            #expect((counts[id] ?? 0) > 850)
        }
    }

    @Test func endForgetsTheRejections() throws {
        var session = PickSession()
        session.reject(try #require(TitleID(mediaType: .tv, tmdbID: 1)))
        session.end()
        #expect(session.rejected.isEmpty)
    }

    // MARK: Fixtures

    private enum Genre {
        static let drama = 18
        static let comedy = 35
        static let horror = 27
    }

    private func movie(_ number: Int, year: Int? = 2000, genres: Set<Int>? = [18], runtime: Int? = 100) throws -> RandomCandidate {
        RandomCandidate(
            id: try #require(TitleID(mediaType: .movie, tmdbID: number)),
            year: year,
            genreIDs: genres,
            runtime: runtime
        )
    }

    private func series(_ number: Int, year: Int? = 2000, genres: Set<Int>? = [18], runtime: Int? = 30) throws -> RandomCandidate {
        RandomCandidate(
            id: try #require(TitleID(mediaType: .tv, tmdbID: number)),
            year: year,
            genreIDs: genres,
            runtime: runtime
        )
    }
}

/// A random number generator that gives the same numbers for the same seed
/// (SplitMix64), so a test of random picks repeats exactly.
struct SeededGenerator: RandomNumberGenerator {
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
