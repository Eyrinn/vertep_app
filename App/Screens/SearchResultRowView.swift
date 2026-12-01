// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import DesignSystem
import SwiftUI

/// The design's search result row: the poster, the title, and the line with the year, the
/// type and the director or creator, with the add button. The button shows "+" until the
/// title is in the personal folder, and "✓" once it is. A tap on the row outside the
/// button opens the title sheet.
struct SearchResultRowView: View {
    let result: TitleSearchResult
    let isAdded: Bool
    let add: () -> Void
    /// Opens the title sheet of the result's title.
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        VStack(spacing: 0) {
            content(theme)
                .padding(.top, Primitives.Space._8)
                // The design leaves 9 pt above the line under the row.
                .padding(.bottom, Primitives.Space._8 + 1)
            Rectangle()
                .fill(theme.borderSubtle)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private func content(_ theme: ThemeTokens) -> some View {
        HStack(spacing: Primitives.Space._12) {
            Poster(url: TMDBImage.posterURL(path: result.posterPath), width: 40)
            VStack(alignment: .leading, spacing: Primitives.Space._2) {
                Text(verbatim: result.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    // The design wraps a long title onto a second line.
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(verbatim: detailsLine)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text("Opens the title", comment: "VoiceOver hint of a folder row or a search result row. It opens the title sheet."))
            .accessibilityAction(.default, open)
            AddButton(title: result.title, isAdded: isAdded, action: add)
        }
        // The whole row opens the sheet; the add button keeps its own tap.
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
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
        Button {
            // The title is in the folder already: the "✓" only shows it.
            guard !isAdded else { return }
            action()
        } label: {
            DesignIcon(name: isAdded ? "IconCheck12" : "IconPlus12", size: 12)
                .foregroundStyle(isAdded ? theme.statusWatched : theme.textAccent)
                .frame(width: 34, height: 34)
                .background(isAdded ? theme.statusWatchedTint : theme.accentTint, in: Circle())
                .overlay {
                    if !isAdded {
                        Circle().strokeBorder(DesignValues.addButtonRing(scheme), lineWidth: 1)
                    }
                }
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
