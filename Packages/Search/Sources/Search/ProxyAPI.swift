// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation

/// The search and titles responses of `docs/search-api.md`, as they travel. The session
/// requests and the error responses are `APISession`'s.
enum ProxyAPI {
    struct SearchResponse: Decodable {
        let results: [Result]
    }

    struct Result: Decodable {
        let id: String
        let type: String
        let title: String
        let originalTitle: String
        let year: Int?
        let posterPath: String?
        let director: String?
        let creator: String?

        /// The result as Core declares it, or nil when its id is not a TMDB id or does not
        /// agree with its type. A director is kept only for a movie and a creator only for
        /// a series.
        var titleSearchResult: TitleSearchResult? {
            guard let id = TitleID(rawValue: id), id.mediaType.rawValue == type else { return nil }
            return TitleSearchResult(
                id: id,
                title: title,
                originalTitle: originalTitle,
                year: year,
                posterPath: posterPath,
                director: id.mediaType == .movie ? director : nil,
                creator: id.mediaType == .tv ? creator : nil
            )
        }
    }

    struct DetailsResponse: Decodable {
        let results: [DetailsResult]
        let notFound: [String]
    }

    struct DetailsResult: Decodable {
        struct Genre: Decodable {
            let id: Int
            let name: String
        }

        let id: String
        let type: String
        let title: String
        let originalTitle: String
        let year: Int?
        let posterPath: String?
        let director: String?
        let creator: String?
        let cast: [String]
        let overview: String?
        let overviewLanguage: String?
        let genres: [Genre]
        let runtime: Int?

        /// The details as Core declares them, or nil when the id is not a TMDB id or does
        /// not agree with its type. A director is kept only for a movie and a creator only
        /// for a series. An overview language other than `uk` or `en` leaves the overview
        /// without a language, and an empty overview has none. For the default cast size
        /// the cast is cut to `TitleDetails.castCount` names; the full cast keeps every
        /// name.
        func titleDetails(castSize: TitleCastSize) -> TitleDetails? {
            guard let id = TitleID(rawValue: id), id.mediaType.rawValue == type else { return nil }
            let overview = overview.flatMap { $0.isEmpty ? nil : $0 }
            return TitleDetails(
                id: id,
                title: title,
                originalTitle: originalTitle,
                year: year,
                posterPath: posterPath,
                director: id.mediaType == .movie ? director : nil,
                creator: id.mediaType == .tv ? creator : nil,
                cast: castSize == .full ? cast : Array(cast.prefix(TitleDetails.castCount)),
                overview: overview,
                overviewLanguage: overview == nil ? nil : overviewLanguage.flatMap(SearchLanguage.init(rawValue:)),
                genres: genres.map { TitleGenre(id: $0.id, name: $0.name) },
                runtime: runtime
            )
        }
    }
}
