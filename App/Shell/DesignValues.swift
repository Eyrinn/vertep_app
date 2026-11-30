// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import DesignSystem
import SwiftUI

/// Values the design uses that no design system token holds. Each color names the Figma
/// variable it is made from.
enum DesignValues {
    /// The inner border of a watched folder row: `status/watched` at 28% in light, and
    /// at 30% in dark.
    static func watchedRowBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Primitives.Color.sage300.opacity(0.3)
            : Primitives.Color.sage700.opacity(0.28)
    }

    /// The fill of the toast: `color/paper/50` in light, and `color/ink/800` at 92% in
    /// dark.
    static func toastFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Primitives.Color.ink800.opacity(0.92)
            : Primitives.Color.paper50
    }

    /// The drop shadow of the toast: `color/ink/950` at 12% in light, and at 35% in dark.
    static func toastShadow(_ scheme: ColorScheme) -> Color {
        Primitives.Color.ink950.opacity(scheme == .dark ? 0.35 : 0.12)
    }

    /// The folder icon on the empty folder card: `color/paper/50` in light, and
    /// `color/paper/100` in dark.
    static func emptyFolderIcon(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Primitives.Color.paper100 : Primitives.Color.paper50
    }

    /// The height of the fade at the bottom of the folder list.
    static let listFadeHeight: CGFloat = 60

    /// The drop shadow of the search field on Home: `color/ink/950` at 12% in light, and
    /// at 35% in dark, the same as the toast's.
    static func composerShadow(_ scheme: ColorScheme) -> Color {
        toastShadow(scheme)
    }

    /// The space before the icon of the search field on Home: 18 in light, and 16 in
    /// dark.
    static func composerLeading(_ scheme: ColorScheme) -> CGFloat {
        scheme == .dark ? 16 : 18
    }

    /// The space after the last control of the search field on Home: 6 in light, and 4 in
    /// dark.
    static func composerTrailing(_ scheme: ColorScheme) -> CGFloat {
        scheme == .dark ? 4 : 6
    }

    /// The space between the items of the search field on Home.
    static let composerSpacing: CGFloat = 10

    /// The gradient of the loading dots in the search field: from `color/candle/700` to
    /// `color/candle/700` at 30% in light, and from `color/candle/300` to
    /// `color/candle/100` at 20% in dark.
    static func loadingGradient(_ scheme: ColorScheme) -> LinearGradient {
        let stops = scheme == .dark
            ? [Primitives.Color.candle300, Primitives.Color.candle100.opacity(0.2)]
            : [Primitives.Color.candle700, Primitives.Color.candle700.opacity(0.3)]
        return LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)
    }

    /// The ring of the "+" of a search result row: `color/paper/300` in light; the dark
    /// design has none.
    static func addButtonRing(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .clear : Primitives.Color.paper300
    }

    /// The letter spacing of the section label above the search results: 4% of its 12 pt.
    static let sectionLabelTracking: CGFloat = 0.48

    /// The space beside the text of the search state card: 80 in light, and 32 in dark.
    static func stateCardHorizontalPadding(_ scheme: ColorScheme) -> CGFloat {
        scheme == .dark ? 32 : 80
    }
}
