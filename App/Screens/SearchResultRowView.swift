// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import DesignSystem
import SwiftUI

/// The design's search result row: the poster, the title, and the line with the year, the
/// type and the director or creator, with the add button. The button shows "+" until the
/// title is in the personal folder, and "✓" once it is.
struct SearchResultRowView: View {
    let result: TitleSearchResult
    let isAdded: Bool
    let add: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        HStack(spacing: Primitives.Space._12) {
            Poster(url: TMDBImage.posterURL(path: result.posterPath), width: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: result.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(verbatim: detailsLine)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            AddButton(title: result.title, isAdded: isAdded, action: add)
        }
        .padding(.vertical, Primitives.Space._8)
        .padding(.horizontal, Primitives.Space._12)
    }

    /// The year, the type, and the director of a movie or the creator of a series, each
    /// one only when it is known.
    private var detailsLine: String {
        [
            result.year.map { String($0) },
            typeName,
            result.director ?? result.creator,
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    private var typeName: String {
        switch result.mediaType {
        case .movie: String(localized: "Film", comment: "Type of a movie in a search result row on Home.")
        case .tv: String(localized: "Series", comment: "Type of a TV series in a search result row on Home.")
        }
    }
}

/// The add button of a search result row: "+" adds the title to the personal folder, and
/// "✓" shows that the folder holds it.
private struct AddButton: View {
    let title: String
    let isAdded: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        // The "✓" takes the other theme's primary text color, as the watched toggle does.
        let inverse = ThemeTokens.forScheme(scheme == .dark ? .light : .dark)
        Button {
            // The title is in the folder already: the "✓" only shows it.
            guard !isAdded else { return }
            action()
        } label: {
            Image(systemName: isAdded ? "checkmark" : "plus")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isAdded ? inverse.textPrimary : theme.textOnAccent)
                .frame(width: 32, height: 32)
                .background(isAdded ? theme.statusWatched : theme.accentFill, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .animation(.easeInOut(duration: Primitives.Duration.fast), value: isAdded)
        }
        .buttonStyle(.plain)
        // A disabled button would dim the "✓"; it is not a control, so VoiceOver does not
        // read it as one.
        .allowsHitTesting(!isAdded)
        .accessibilityRemoveTraits(isAdded ? [.isButton] : [])
        .accessibilityLabel(
            isAdded
                ? Text("“\(title)” is in the folder", comment: "VoiceOver label of the check on a search result row. The argument is the title.")
                : Text("Add “\(title)” to the folder", comment: "VoiceOver label of the plus button on a search result row. The argument is the title.")
        )
    }
}
