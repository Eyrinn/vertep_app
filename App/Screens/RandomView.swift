// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import DesignSystem
import LocalStore
import SwiftUI

/// The random pick screen, one swipe left of Home: the filter chips with the number of
/// titles they give, the random button, and the card of the picked title. While no title
/// passes, it shows the design's nothing-to-randomize state: the curtain in the light
/// theme and the put-out candle in the dark theme. An automatic watched mark shows a
/// toast that can undo it.
struct RandomView: View {
    let model: RandomModel
    let goHome: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        ZStack {
            VStack(spacing: 0) {
                if model.hasUnwatchedTitles {
                    RandomFilterBar(model: model)
                        .padding(.top, Primitives.Space._16)
                }
                if model.showsNothingToRandomize {
                    NothingToRandomize(
                        hasUnwatchedTitles: model.hasUnwatchedTitles,
                        goHome: goHome
                    )
                    .padding(.horizontal, Primitives.Space._24)
                } else if model.hasLoaded {
                    Spacer(minLength: 0)
                    AccentButton(
                        title: Text("Pick for me", comment: "The random button. It picks a title at random from the titles that pass the filters."),
                        action: model.pick
                    )
                    .disabled(!model.canPick)
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The screen under the card is hidden from VoiceOver while the card is open.
            .accessibilityHidden(model.card != nil)

            if let card = model.card {
                // The card covers the screen under it, the chips included.
                ZStack {
                    theme.bgCanvas
                    RandomCardView(
                        card: card,
                        again: model.again,
                        close: { Task { await model.close() } }
                    )
                    .padding(.horizontal, Primitives.Space._24)
                }
                .id(card.id)
                // Until the design's transitions arrive, the card fades in and out.
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .overlay(alignment: .bottom) {
            if model.pendingMark != nil {
                Toast(
                    message: Text("Marked as watched", comment: "Toast after the random screen marks the title on the card watched."),
                    icon: "IconCheck12",
                    actionTitle: Text("Undo", comment: "Button on a toast. It undoes what the toast reports."),
                    action: { Task { await model.undoMark() } }
                )
                .padding(.horizontal, Primitives.Space._24)
                // The design sets the toast 40 pt above the bottom edge of the screen.
                .padding(.bottom, Primitives.Space._40)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .ignoresSafeArea(.container, edges: .bottom)
            }
        }
        .animation(.easeInOut(duration: Primitives.Duration.base), value: model.card?.id)
        .animation(.easeInOut(duration: Primitives.Duration.base), value: model.pendingMark)
        // The haptic plays whenever a card appears: the first pick and every swipe down.
        .sensoryFeedback(trigger: model.card?.id) { _, new in
            new == nil ? nil : .impact(weight: .medium)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bgCanvas)
    }
}

/// The design's nothing-to-randomize state. Its hint says why no title passes: every
/// title is watched, or the filters leave none.
private struct NothingToRandomize: View {
    let hasUnwatchedTitles: Bool
    let goHome: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        let folderName = String(
            localized: "My folder",
            comment: "Name of the personal folder the app creates on its first launch."
        )
        VStack(spacing: Primitives.Space._4) {
            Spacer(minLength: 0)
            Image(scheme == .dark ? "EmptyRandomCandle" : "EmptyRandomCurtain")
                .padding(.bottom, Primitives.Space._16)
                .accessibilityHidden(true)
            Text("Nothing to randomize", comment: "Title of the random screen when no title can be picked.")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Group {
                if hasUnwatchedTitles {
                    Text(
                        "No unwatched title passes the filters",
                        comment: "Hint on the random screen when the folder has unwatched titles, and the filters leave none of them."
                    )
                } else {
                    Text(
                        "Everything in “\(folderName)” is already watched",
                        comment: "Hint on the random screen when no title can be picked. The argument is the folder name."
                    )
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(theme.textSecondary)
            if !hasUnwatchedTitles {
                AccentButton(
                    title: Text("Find a film", comment: "Button on the random screen. It goes to Home, where search starts."),
                    action: goHome
                )
                .padding(.top, Primitives.Space._32)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

#if DEBUG
extension RandomModel {
    /// A model on an empty in-memory database with its own settings, for previews.
    static func preview() -> RandomModel {
        RandomModel(
            store: try! LocalDatabase.inMemory().folderStore,
            settings: RandomSettings(defaults: UserDefaults(suiteName: "random-preview")!),
            language: .en,
            personalFolderName: "My folder"
        )
    }
}

#Preview {
    let model = RandomModel.preview()
    RandomView(model: model, goHome: {})
        .task { await model.reload() }
}
#endif
