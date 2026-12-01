// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import DesignSystem
import LocalStore
import SwiftUI

/// Home, the screen the app starts on: the search field at the bottom, as the design's
/// composer, and above it the design's prompt, the results of a title search, or the
/// state of the search. A tap on a result row opens the title sheet of its title.
struct HomeView: View {
    @Bindable var model: SearchModel
    /// Opens the title sheet of a search result.
    let open: (TitleSearchResult) -> Void
    @FocusState private var fieldFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            SearchField(
                query: $model.query,
                focused: $fieldFocused,
                isSearching: model.state == .searching,
                submit: model.submit
            )
            .padding(.horizontal, Primitives.Space._24)
            .padding(.top, Primitives.Space._8)
            // With the keyboard down, the field sits 40 points above the bottom edge of
            // the screen, clear of the home indicator, as the design puts it; with it up,
            // the field sits just above the keyboard.
            .padding(.bottom, fieldFocused ? Primitives.Space._8 : Primitives.Space._40)
        }
        // The page measures the field from the bottom edge of the screen, not from the
        // home indicator's area. The keyboard still pushes the field up.
        .ignoresSafeArea(.container, edges: .bottom)
        .animation(.easeInOut(duration: Primitives.Duration.fast), value: model.state)
        .background(theme.bgCanvas)
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle:
            HomePrompt()
        case .searching:
            // The design shows the search running in the field itself.
            Color.clear
        case .results(let results):
            SearchResultsCard(
                results: results,
                addedIDs: model.addedIDs,
                add: { result in Task { await model.add(result) } },
                open: open
            )
        case .noResults:
            // The design has no frame for this state; it is the empty-state component.
            stateCard {
                EmptyStateCard(
                    icon: Image("IconSearch12"),
                    title: Text("Nothing found", comment: "Title of the card on Home when a title search finds nothing."),
                    hint: Text("Try another title", comment: "Hint on the card on Home when a title search finds nothing."),
                    kind: .offline
                )
            }
        case .unavailable:
            stateCard {
                EmptyStateCard(
                    icon: Image("IconWifiSlash28"),
                    title: Text("Search is unavailable", comment: "Title of the card on Home when there is no connection or the search service cannot answer."),
                    hint: Text("The folder and random pick still work", comment: "Hint on the card on Home when there is no connection or the search service cannot answer."),
                    kind: .offline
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

/// The results of a title search: the design's card above the field, with the section
/// label and one row per result. The card sits right above the field and scrolls when the
/// results do not fit.
private struct SearchResultsCard: View {
    let results: [TitleSearchResult]
    let addedIDs: Set<TitleID>
    let add: (TitleSearchResult) -> Void
    let open: (TitleSearchResult) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: Primitives.Space._4) {
                        Text("Title matches", comment: "Label above the results of a title search on Home.")
                            .font(.system(size: 12, weight: .semibold))
                            .tracking(DesignValues.sectionLabelTracking)
                            .textCase(.uppercase)
                            .foregroundStyle(theme.textTertiary)
                            .padding(.vertical, Primitives.Space._4)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(results) { result in
                            SearchResultRowView(
                                result: result,
                                isAdded: addedIDs.contains(result.id),
                                add: { add(result) },
                                open: { open(result) }
                            )
                        }
                    }
                    .padding(.top, Primitives.Space._16)
                    .padding(.horizontal, Primitives.Space._16)
                    .padding(.bottom, Primitives.Space._20)
                    .background(
                        theme.bgElevated,
                        in: RoundedRectangle(cornerRadius: Primitives.Radius._24, style: .continuous)
                    )
                }
                .padding(.horizontal, Primitives.Space._24)
                .padding(.bottom, Primitives.Space._8)
                .frame(minHeight: proxy.size.height, alignment: .bottom)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            // The card sits right above the field, as the design shows it.
            .defaultScrollAnchor(.bottom)
        }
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

/// The search field at the bottom of Home, as the design's composer: the search icon, the
/// query, and the clear button, or the loading dots while a search runs.
private struct SearchField: View {
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    let isSearching: Bool
    let submit: () -> Void
    @Environment(\.colorScheme) private var scheme

    /// The clear button is 32 points wide in a 44 point hit target.
    private static let clearInset: CGFloat = (44 - 32) / 2

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        let showsClear = !isSearching && !query.isEmpty
        HStack(spacing: DesignValues.composerSpacing) {
            DesignIcon(name: "IconSearch12", size: 12)
                .foregroundStyle(theme.textSecondary)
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
            .tint(theme.accentFill)
            .focused(focused)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .onSubmit(submit)
            if isSearching {
                DesignValues.loadingGradient(scheme)
                    .frame(width: 16, height: 16)
                    .mask(DesignIcon(name: "IconLoading16", size: 16))
                    .accessibilityElement()
                    .accessibilityLabel(Text("Searching…", comment: "Shown on Home while a title search runs."))
            } else if showsClear {
                Button {
                    query = ""
                } label: {
                    DesignIcon(name: "Close", size: 8)
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(theme.chipFill, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, -Self.clearInset)
                .accessibilityLabel(Text("Clear", comment: "Button in the search field on Home that clears the query."))
            }
        }
        .padding(.leading, DesignValues.composerLeading(scheme))
        .padding(
            .trailing,
            showsClear ? DesignValues.composerTrailing(scheme) - Self.clearInset : Primitives.Space._16
        )
        .frame(height: 52)
        .background(theme.materialChrome, in: Capsule())
        .overlay(Capsule().strokeBorder(theme.materialChromeStroke, lineWidth: 1))
        .shadow(color: DesignValues.composerShadow(scheme), radius: 12, x: 0, y: 8)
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
        .font(.system(size: 13))
        .foregroundStyle(theme.textSecondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(Primitives.Space._16)
        // The plain card of the search states.
        .background(theme.bgElevated, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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

#Preview {
    HomeView(model: .preview(), open: { _ in })
}
#endif
