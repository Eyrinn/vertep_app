// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import DesignSystem
import SwiftUI

/// The near-full-screen card of the picked title: the poster, the title, the line of
/// details, and the overview cut to fit. Swipe down picks again and swipe up closes the
/// card; VoiceOver offers the same two as the actions "Again" and "Close". A tap does
/// nothing.
struct RandomCardView: View {
    /// How far the card has to be dragged before it picks again or closes.
    static let swipeDistance: CGFloat = 120

    let card: RandomCard
    let again: () -> Void
    let close: () -> Void
    @State private var dragOffset: CGFloat = 0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        VStack(spacing: Primitives.Space._16) {
            Poster(url: card.posterURL, width: 200)
            VStack(spacing: Primitives.Space._8) {
                Group {
                    if let title = card.title {
                        Text(verbatim: title)
                    } else {
                        Text("Unknown title", comment: "Title of a folder row while the app has stored nothing about the title.")
                    }
                }
                .font(.system(size: 28, weight: .semibold, design: .serif))
                .foregroundStyle(theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
                if !card.detailsLine.isEmpty {
                    Text(verbatim: card.detailsLine)
                        .font(.system(size: 14))
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .multilineTextAlignment(.center)
            if let overview = card.overview {
                // The overview takes the room that is left, and is cut at its end.
                Text(verbatim: overview)
                    .font(.system(size: 15))
                    .foregroundStyle(theme.textPrimary)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                Spacer(minLength: 0)
            }
            Text(
                "Swipe down for another · Swipe up to close",
                comment: "Hint at the bottom of the random card: what the two swipes do."
            )
            .font(.system(size: 12))
            .foregroundStyle(theme.textTertiary)
            .multilineTextAlignment(.center)
            .accessibilityHidden(true)
        }
        .padding(Primitives.Space._24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bgElevated, in: RoundedRectangle(cornerRadius: Primitives.Radius._32, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Primitives.Radius._32, style: .continuous)
                .strokeBorder(theme.borderSubtle, lineWidth: 1)
        )
        .padding(.vertical, Primitives.Space._16)
        .offset(y: dragOffset)
        .gesture(swipe)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Again", comment: "VoiceOver action on the random card. It picks another title, as a swipe down does.")) {
            again()
        }
        .accessibilityAction(named: Text("Close", comment: "VoiceOver action on the random card. It closes the card, as a swipe up does.")) {
            close()
        }
    }

    /// The vertical swipe: down past `swipeDistance` picks again, up past it closes, and a
    /// shorter drag springs back.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: Primitives.Space._16)
            .onChanged { value in
                dragOffset = value.translation.height
            }
            .onEnded { value in
                let distance = value.translation.height
                withAnimation(.spring(duration: Primitives.Duration.base)) {
                    dragOffset = 0
                }
                if distance > Self.swipeDistance {
                    again()
                } else if distance < -Self.swipeDistance {
                    close()
                }
            }
    }
}
