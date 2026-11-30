// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import DesignSystem
import LocalStore
import SwiftUI

/// Home, the screen the app starts on: the search field at the bottom, as the design's
/// composer, and above it the design's prompt, the results of a title search, or the
/// state of the search.
struct HomeView: View {
    @Bindable var model: SearchModel
    @FocusState private var fieldFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            SearchField(query: $model.query, focused: $fieldFocused, submit: model.submit)
                .padding(.horizontal, Primitives.Space._24)
                .padding(.top, Primitives.Space._8)
                // The pages reach the bottom edge of the screen. With the keyboard down,
                // the field keeps clear of the home indicator; with it up, the field sits
                // just above the keyboard.
                .padding(.bottom, fieldFocused ? Primitives.Space._8 : Primitives.Space._40)
        }
        .animation(.easeInOut(duration: Primitives.Duration.fast), value: model.state)
        .background(theme.bgCanvas)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle:
            HomePrompt()
        case .searching:
            SearchingIndicator()
        case .results(let results):
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results) { result in
                        SearchResultRowView(
                            result: result,
                            isAdded: model.addedIDs.contains(result.id),
                            add: { Task { await model.add(result) } }
                        )
                    }
                }
                .padding(.horizontal, Primitives.Space._24 - Primitives.Space._12)
                .padding(.vertical, Primitives.Space._8)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            // The rows sit right above the field, as the design shows them.
            .defaultScrollAnchor(.bottom)
        case .noResults:
            stateCard {
                EmptyStateCard(
                    icon: Image(systemName: "magnifyingglass"),
                    title: Text("Nothing found", comment: "Title of the card on Home when a title search finds nothing."),
                    hint: Text("Try another title", comment: "Hint on the card on Home when a title search finds nothing.")
                )
            }
        case .unavailable:
            stateCard {
                EmptyStateCard(
                    icon: Image(systemName: "wifi.slash"),
                    title: Text("Search is unavailable", comment: "Title of the card on Home when there is no connection or the search service cannot answer."),
                    hint: Text("Check the connection and try again", comment: "Hint on the card on Home when there is no connection or the search service cannot answer."),
                    actionTitle: Text("Try again", comment: "Button on the search unavailable card on Home. It runs the search again."),
                    action: model.retry
                )
            }
        case .notConfigured:
            stateCard {
                SearchNotConfiguredMessage()
            }
        }
    }

    /// A card of the search state, at the bottom of the space above the field.
    private func stateCard(@ViewBuilder _ card: () -> some View) -> some View {
        VStack {
            Spacer(minLength: 0)
            card()
        }
        .padding(.horizontal, Primitives.Space._24)
        .padding(.bottom, Primitives.Space._8)
    }
}

/// The design's prompt on Home while nothing has been searched.
private struct HomePrompt: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        VStack(spacing: Primitives.Space._12) {
            Image("Logo")
                .accessibilityHidden(true)
            Text("What shall we watch?", comment: "The prompt on Home while nothing has been searched.")
                .font(.system(size: 28, weight: .semibold, design: .serif))
                .foregroundStyle(theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(
                "A title, an actor or a mood, by text or by voice",
                comment: "The hint under the prompt on Home."
            )
            .font(.system(size: 15))
            .lineSpacing(Primitives.Space._2)
            .foregroundStyle(theme.textSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, Primitives.Space._24 + Primitives.Space._24)
    }
}

/// The search field at the bottom of Home, as the design's composer.
private struct SearchField: View {
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    let submit: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        HStack(spacing: Primitives.Space._8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17))
                .foregroundStyle(theme.textTertiary)
                .accessibilityHidden(true)
            TextField(
                text: $query,
                prompt: Text("Title of a film or series", comment: "Placeholder of the search field on Home.")
                    .foregroundStyle(theme.textTertiary)
            ) {
                Text("Search", comment: "VoiceOver label of the search field on Home.")
            }
            .font(.system(size: 17))
            .foregroundStyle(theme.textPrimary)
            .tint(theme.textAccent)
            .focused(focused)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .onSubmit(submit)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(theme.textTertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear", comment: "Button in the search field on Home that clears the query."))
            }
        }
        .padding(.leading, Primitives.Space._16)
        .padding(.trailing, query.isEmpty ? Primitives.Space._16 : 0)
        .frame(height: 52)
        .background(theme.materialChrome, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.materialChromeStroke, lineWidth: 1))
    }
}

/// The state while a search runs.
private struct SearchingIndicator: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        VStack(spacing: Primitives.Space._8) {
            Spacer(minLength: 0)
            ProgressView()
                .tint(theme.textSecondary)
            Text("Searching…", comment: "Shown on Home while a title search runs.")
                .font(.system(size: 13))
                .foregroundStyle(theme.textSecondary)
        }
        .padding(.bottom, Primitives.Space._24)
        .accessibilityElement(children: .combine)
    }
}

/// The message on Home in a build where search is not configured.
private struct SearchNotConfiguredMessage: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        Text(
            "Search is not configured in this build",
            comment: "Shown on Home when a title search runs in a build where search is not configured."
        )
        .font(.system(size: 15))
        .foregroundStyle(theme.textSecondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(Primitives.Space._16)
        .background(theme.bgElevated, in: RoundedRectangle(cornerRadius: Primitives.Radius._16, style: .continuous))
    }
}

#if DEBUG
extension SearchModel {
    /// A model on an empty in-memory database with a search that is not configured, for
    /// previews.
    static func preview() -> SearchModel {
        SearchModel(
            search: NotConfiguredTitleSearch(),
            store: try! LocalDatabase.inMemory().folderStore,
            language: .en,
            personalFolderName: "My folder"
        )
    }
}
#endif

#Preview {
    HomeView(model: .preview())
}
