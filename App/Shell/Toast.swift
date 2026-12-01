// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import DesignSystem
import SwiftUI

/// The design's toast: a capsule at the bottom of the screen with an icon from the asset
/// catalog, a short message and at most one action.
struct Toast: View {
    let message: Text
    var icon: String?
    var actionTitle: Text?
    var action: (() -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        HStack(spacing: Primitives.Space._12) {
            if let icon {
                DesignIcon(name: icon, size: 16)
                    .foregroundStyle(theme.textSecondary)
                    .accessibilityHidden(true)
            }
            message
                .font(.system(size: 15))
                .foregroundStyle(theme.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let actionTitle, let action {
                Button(action: action) {
                    actionTitle
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.textAccent)
                        .padding(.horizontal, Primitives.Space._24)
                        .frame(height: 36)
                        // The button is 36 pt tall in the design; the touch target is 44.
                        .contentShape(Rectangle().inset(by: -Primitives.Space._4))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, Primitives.Space._16)
        // Without a button, the message keeps the space the leading edge has.
        .padding(.trailing, action == nil ? Primitives.Space._16 : Primitives.Space._8)
        .padding(.vertical, Primitives.Space._12)
        // The button is 36 pt tall; a toast without one keeps the same height.
        .frame(minHeight: action == nil ? 36 + 2 * Primitives.Space._12 : nil)
        .background {
            Capsule()
                .fill(DesignValues.toastFill(scheme))
                .shadow(color: DesignValues.toastShadow(scheme), radius: 12, x: 0, y: 8)
        }
        .overlay(Capsule().strokeBorder(theme.materialChromeStroke, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}
