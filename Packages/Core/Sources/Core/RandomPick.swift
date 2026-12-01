// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// A title the random pick can choose: an unwatched title of the folder, with the stored
/// fields the filters read.
public struct RandomCandidate: Sendable, Hashable, Identifiable {
    public var id: TitleID
    /// The year of the first release or the first air date, or nil when it is not known.
    public var year: Int?
    /// TMDB's ids of the title's genres, or nil when they are not known. An empty set
    /// also means that no genre is known.
    public var genreIDs: Set<Int>?
    /// The runtime in minutes, for a series the runtime of one episode, or nil when it is
    /// not known.
    public var runtime: Int?

    public var mediaType: MediaType { id.mediaType }

    public init(id: TitleID, year: Int?, genreIDs: Set<Int>?, runtime: Int?) {
        self.id = id
        self.year = year
        self.genreIDs = genreIDs
        self.runtime = runtime
    }

    /// The candidate of a folder title, with the fields of its stored metadata. A title
    /// with no stored metadata has no value for any field.
    public init(id: TitleID, metadata: TitleMetadata?) {
        self.init(
            id: id,
            year: metadata?.year,
            genreIDs: metadata?.genres.map { Set($0.map(\.id)) },
            runtime: metadata?.runtime
        )
    }
}

/// Which runtime options the runtime filter offers: per movie, or per episode of a
/// series.
public enum RuntimeOptionSet: String, Sendable, Hashable, CaseIterable, Codable {
    case movie
    case episode
}

/// One option of the runtime filter.
public enum RuntimeOption: String, Sendable, Hashable, CaseIterable, Codable {
    case movieUpTo90
    case movieUpTo120
    case movieLongerThan120
    case episodeUpTo30
    case episodeUpTo60
    case episodeLongerThan60

    /// The options of one set, shortest first.
    public static func options(in set: RuntimeOptionSet) -> [RuntimeOption] {
        allCases.filter { $0.set == set }
    }

    /// The set the option belongs to.
    public var set: RuntimeOptionSet {
        switch self {
        case .movieUpTo90, .movieUpTo120, .movieLongerThan120: .movie
        case .episodeUpTo30, .episodeUpTo60, .episodeLongerThan60: .episode
        }
    }

    /// The kind of title the option measures. A title of the other kind always passes
    /// the option.
    public var mediaType: MediaType {
        switch set {
        case .movie: .movie
        case .episode: .tv
        }
    }

    /// The option's bound in minutes: the most runtime an "up to" option admits, and the
    /// runtime a "longer than" option has to exceed.
    public var minutes: Int {
        switch self {
        case .movieUpTo90: 90
        case .movieUpTo120, .movieLongerThan120: 120
        case .episodeUpTo30: 30
        case .episodeUpTo60, .episodeLongerThan60: 60
        }
    }

    /// Whether the option admits only runtimes longer than `minutes`.
    public var isLongerThan: Bool {
        self == .movieLongerThan120 || self == .episodeLongerThan60
    }

    /// Whether a runtime in minutes is within the option.
    public func admits(minutes runtime: Int) -> Bool {
        isLongerThan ? runtime > minutes : runtime <= minutes
    }
}

/// The filters of the random pick. A filter with no choice admits every title.
///
/// The type filter is two toggles: none on, or both on, means any type. Genre and decade
/// allow several choices, and a title passes when it matches one of them. Runtime allows
/// one choice, from the options of `runtimeOptionSet`. A title with no value for the field
/// of an active filter does not pass that filter.
public struct PickFilters: Sendable, Hashable, Codable {
    /// The types that are on.
    public private(set) var types: Set<MediaType>
    /// TMDB's ids of the chosen genres.
    public var genreIDs: Set<Int>
    /// The chosen decades, each as its first year: 1990 for the 1990s.
    public var decades: Set<Int>
    /// The chosen runtime option. It is always one of `runtimeOptionSet`'s options.
    public private(set) var runtime: RuntimeOption?

    /// Every filter off.
    public static let none = PickFilters()

    public init(
        types: Set<MediaType> = [],
        genreIDs: Set<Int> = [],
        decades: Set<Int> = [],
        runtime: RuntimeOption? = nil
    ) {
        self.types = types
        self.genreIDs = genreIDs
        self.decades = decades
        self.runtime = nil
        setRuntime(runtime)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A runtime option that does not belong to the stored types is dropped, as a type
        // change would drop it.
        self.init(
            types: try container.decode(Set<MediaType>.self, forKey: .types),
            genreIDs: try container.decode(Set<Int>.self, forKey: .genreIDs),
            decades: try container.decode(Set<Int>.self, forKey: .decades),
            runtime: try container.decodeIfPresent(RuntimeOption.self, forKey: .runtime)
        )
    }

    /// The runtime options the filter offers: per episode when only Series is on, and
    /// per movie in every other case.
    public var runtimeOptionSet: RuntimeOptionSet {
        types == [.tv] ? .episode : .movie
    }

    /// Whether any filter is active.
    public var isActive: Bool {
        isTypeActive || !genreIDs.isEmpty || !decades.isEmpty || runtime != nil
    }

    /// Whether the type filter limits the type: exactly one type is on.
    public var isTypeActive: Bool { types.count == 1 }

    /// Turns a type on or off. A runtime option that the new types no longer offer is
    /// cleared.
    public mutating func setType(_ type: MediaType, isOn: Bool) {
        if isOn {
            types.insert(type)
        } else {
            types.remove(type)
        }
        if let runtime, runtime.set != runtimeOptionSet {
            self.runtime = nil
        }
    }

    /// Chooses a runtime option, or clears the filter with nil. An option of the set the
    /// types do not offer clears the filter too.
    public mutating func setRuntime(_ option: RuntimeOption?) {
        runtime = option.flatMap { $0.set == runtimeOptionSet ? $0 : nil }
    }

    /// The decade of a year, as its first year: 1990 for 1997.
    public static func decade(of year: Int) -> Int {
        year - ((year % 10) + 10) % 10
    }

    /// Whether a candidate passes every filter.
    public func admits(_ candidate: RandomCandidate) -> Bool {
        admitsType(candidate) && admitsGenre(candidate) && admitsDecade(candidate) && admitsRuntime(candidate)
    }

    /// The candidates that pass every filter, in their order.
    public func passing(_ candidates: [RandomCandidate]) -> [RandomCandidate] {
        candidates.filter(admits)
    }

    /// How many candidates the genre option gives with the other filters.
    public func count(genre id: Int, in candidates: [RandomCandidate]) -> Int {
        candidates.count { candidate in
            admitsType(candidate) && admitsDecade(candidate) && admitsRuntime(candidate)
                && candidate.knownGenreIDs?.contains(id) == true
        }
    }

    /// How many candidates the decade option gives with the other filters.
    public func count(decade: Int, in candidates: [RandomCandidate]) -> Int {
        candidates.count { candidate in
            admitsType(candidate) && admitsGenre(candidate) && admitsRuntime(candidate)
                && candidate.year.map(Self.decade(of:)) == decade
        }
    }

    /// How many candidates the runtime option gives with the other filters.
    public func count(runtime option: RuntimeOption, in candidates: [RandomCandidate]) -> Int {
        candidates.count { candidate in
            admitsType(candidate) && admitsGenre(candidate) && admitsDecade(candidate)
                && Self.admits(candidate, runtime: option)
        }
    }

    private func admitsType(_ candidate: RandomCandidate) -> Bool {
        !isTypeActive || types.contains(candidate.mediaType)
    }

    private func admitsGenre(_ candidate: RandomCandidate) -> Bool {
        guard !genreIDs.isEmpty else { return true }
        guard let known = candidate.knownGenreIDs else { return false }
        return !known.isDisjoint(with: genreIDs)
    }

    private func admitsDecade(_ candidate: RandomCandidate) -> Bool {
        guard !decades.isEmpty else { return true }
        guard let year = candidate.year else { return false }
        return decades.contains(Self.decade(of: year))
    }

    private func admitsRuntime(_ candidate: RandomCandidate) -> Bool {
        guard let runtime else { return true }
        return Self.admits(candidate, runtime: runtime)
    }

    private static func admits(_ candidate: RandomCandidate, runtime option: RuntimeOption) -> Bool {
        // Movie options measure movies, and episode options measure series: a title of
        // the other kind passes.
        guard candidate.mediaType == option.mediaType else { return true }
        guard let minutes = candidate.knownRuntime else { return false }
        return option.admits(minutes: minutes)
    }
}

extension RandomCandidate {
    /// The genre ids, or nil when none is known.
    fileprivate var knownGenreIDs: Set<Int>? {
        guard let genreIDs, !genreIDs.isEmpty else { return nil }
        return genreIDs
    }

    /// The runtime, or nil when it is not known. A runtime that is not positive is not
    /// known.
    fileprivate var knownRuntime: Int? {
        guard let runtime, runtime > 0 else { return nil }
        return runtime
    }
}

/// One session of picks on the random screen: the titles rejected since it started.
///
/// A rejected title is not picked again in the same session. When every title that
/// passes has been rejected, the session forgets the rejections and picks among all of
/// them again.
public struct PickSession: Sendable, Hashable {
    /// The titles rejected in this session.
    public private(set) var rejected: Set<TitleID> = []

    public init() {}

    /// Records that the person rejected a title.
    public mutating func reject(_ id: TitleID) {
        rejected.insert(id)
    }

    /// Ends the session: every rejection is forgotten.
    public mutating func end() {
        rejected = []
    }

    /// Picks one title uniformly at random from `passing`, leaving out the rejected ones.
    /// When `passing` holds only rejected titles, the session forgets its rejections first.
    /// Returns nil when `passing` is empty.
    public mutating func pick(
        from passing: [TitleID],
        using generator: inout some RandomNumberGenerator
    ) -> TitleID? {
        guard !passing.isEmpty else { return nil }
        var open = passing.filter { !rejected.contains($0) }
        if open.isEmpty {
            end()
            open = passing
        }
        return open.randomElement(using: &generator)
    }
}
