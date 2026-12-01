// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import DesignSystem
import SwiftUI

/// The filter chips of the random screen and the caption under them. Movies and Series
/// are toggle chips; genre, decade and runtime open a menu whose options show how many
/// titles each gives, and an option that gives none is disabled.
struct RandomFilterBar: View {
    let model: RandomModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        VStack(alignment: .leading, spacing: Primitives.Space._8) {
            ScrollView(.horizontal) {
                HStack(spacing: Primitives.Space._8) {
                    FilterChip(
                        title: Text("Movies", comment: "Filter chip on the random screen. It limits the pick to movies."),
                        isSelected: model.filters.types.contains(.movie),
                        action: { model.toggleType(.movie) }
                    )
                    FilterChip(
                        title: Text(LocalizedStringResource(
                            "Series (filter chip)",
                            defaultValue: "Series",
                            comment: "Filter chip on the random screen. It limits the pick to series."
                        )),
                        isSelected: model.filters.types.contains(.tv),
                        action: { model.toggleType(.tv) }
                    )
                    genreMenu
                    decadeMenu
                    runtimeMenu
                }
            }
            .scrollIndicators(.hidden)
            // The chips scroll to the edges of the screen, and start at the page margin.
            .contentMargins(.horizontal, Primitives.Space._24, for: .scrollContent)
            Text(
                "\(model.passingCount) unwatched titles",
                comment: "Caption under the filter chips of the random screen: how many unwatched titles the filters give."
            )
            .font(.system(size: 13))
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, Primitives.Space._24)
        }
    }

    private var genreMenu: some View {
        let options = model.genreOptions
        let chosen = options.filter(\.isSelected).map(\.value.name)
        return Menu {
            Button {
                model.clearGenres()
            } label: {
                Text("Any genre", comment: "Option of the genre menu on the random screen. It clears the genre filter.")
            }
            Section {
                ForEach(options) { option in
                    OptionToggle(
                        title: Text(verbatim: option.value.name),
                        option: option,
                        toggle: { model.toggleGenre(option.value.id) }
                    )
                }
            }
        } label: {
            MenuChip(
                title: chipTitle(chosen, empty: Text("Genre", comment: "Filter chip on the random screen. It opens the genre menu.")),
                isSelected: !chosen.isEmpty
            )
        }
        .accessibilityLabel(Text("Genre", comment: "Filter chip on the random screen. It opens the genre menu."))
        .accessibilityValue(chipTitle(chosen, empty: Text("Any genre", comment: "Option of the genre menu on the random screen. It clears the genre filter.")))
    }

    private var decadeMenu: some View {
        let options = model.decadeOptions
        let chosen = options.filter(\.isSelected).map { Self.decadeName($0.value) }
        return Menu {
            Button {
                model.clearDecades()
            } label: {
                Text("Any decade", comment: "Option of the decade menu on the random screen. It clears the decade filter.")
            }
            Section {
                ForEach(options) { option in
                    OptionToggle(
                        title: Text(verbatim: Self.decadeName(option.value)),
                        option: option,
                        toggle: { model.toggleDecade(option.value) }
                    )
                }
            }
        } label: {
            MenuChip(
                title: chipTitle(chosen, empty: Text("Decade", comment: "Filter chip on the random screen. It opens the decade menu.")),
                isSelected: !chosen.isEmpty
            )
        }
        .accessibilityLabel(Text("Decade", comment: "Filter chip on the random screen. It opens the decade menu."))
        .accessibilityValue(chipTitle(chosen, empty: Text("Any decade", comment: "Option of the decade menu on the random screen. It clears the decade filter.")))
    }

    private var runtimeMenu: some View {
        let options = model.runtimeOptions
        let chosen = model.filters.runtime
        let header: Text = model.filters.runtimeOptionSet == .episode
            ? Text("Per episode", comment: "Header of the runtime menu on the random screen when only series are on: the options measure one episode.")
            : Text("Per movie", comment: "Header of the runtime menu on the random screen: the options measure a movie, and series always pass.")
        return Menu {
            Button {
                model.chooseRuntime(nil)
            } label: {
                Text("Any runtime", comment: "Option of the runtime menu on the random screen. It clears the runtime filter.")
            }
            Section {
                ForEach(options) { option in
                    OptionToggle(
                        title: Self.runtimeName(option.value),
                        option: option,
                        toggle: { model.chooseRuntime(option.isSelected ? nil : option.value) }
                    )
                }
            } header: {
                header
            }
        } label: {
            MenuChip(
                title: chosen.map(Self.runtimeName) ?? Text("Runtime", comment: "Filter chip on the random screen. It opens the runtime menu."),
                isSelected: chosen != nil
            )
        }
        .accessibilityLabel(Text("Runtime", comment: "Filter chip on the random screen. It opens the runtime menu."))
        .accessibilityValue(chosen.map(Self.runtimeName) ?? Text("Any runtime", comment: "Option of the runtime menu on the random screen. It clears the runtime filter."))
    }

    /// The title of a chip with several choices: the first choice alone, or the first
    /// choice and how many more there are.
    private func chipTitle(_ chosen: [String], empty: Text) -> Text {
        switch chosen.count {
        case 0: empty
        case 1: Text(verbatim: chosen[0])
        default: Text(
            "\(chosen[0]) +\(chosen.count - 1)",
            comment: "Title of a filter chip with several choices: the first choice, then how many more are chosen."
        )
        }
    }

    /// The name of a decade, as "1990s".
    static func decadeName(_ decade: Int) -> String {
        String(localized: "\(decade)s", comment: "A decade in the decade filter of the random screen. The argument is its first year, such as 1990.")
    }

    /// The name of a runtime option.
    static func runtimeName(_ option: RuntimeOption) -> Text {
        switch option {
        case .movieUpTo90, .movieUpTo120, .episodeUpTo30, .episodeUpTo60:
            Text("Up to \(option.minutes) min", comment: "Option of the runtime filter on the random screen. The argument is the most minutes it admits.")
        case .movieLongerThan120, .episodeLongerThan60:
            Text("Longer than \(option.minutes) min", comment: "Option of the runtime filter on the random screen. The argument is the minutes a title has to exceed.")
        }
    }
}

/// One option of a filter menu: a checkmark when it is chosen, and how many titles it
/// gives under its title. An option that gives none is disabled.
private struct OptionToggle<Value: Hashable>: View {
    let title: Text
    let option: FilterOption<Value>
    let toggle: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { option.isSelected }, set: { _ in toggle() })) {
            title
            Text("\(option.count) titles", comment: "Under an option of a filter menu on the random screen: how many unwatched titles the option gives with the other filters.")
        }
        .disabled(option.isDisabled)
    }
}

/// A toggle chip of the random screen.
private struct FilterChip: View {
    let title: Text
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ChipBody(title: title, isSelected: isSelected, showsChevron: false)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The face of a chip that opens a menu.
private struct MenuChip: View {
    let title: Text
    let isSelected: Bool

    var body: some View {
        ChipBody(title: title, isSelected: isSelected, showsChevron: true)
    }
}

/// The design's chip: a capsule, filled with the selected colors while it is on.
private struct ChipBody: View {
    let title: Text
    let isSelected: Bool
    let showsChevron: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        HStack(spacing: Primitives.Space._4) {
            title
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1)
            if showsChevron {
                DesignIcon(name: "Chevron", size: 12)
                    .rotationEffect(.degrees(90))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(isSelected ? theme.chipTextSelected : theme.textPrimary)
        .padding(.horizontal, Primitives.Space._16)
        .frame(height: 36)
        .background(isSelected ? theme.chipFillSelected : theme.chipFill, in: Capsule())
        // The chip is 36 pt tall in the design; the touch target is 44.
        .contentShape(Capsule().inset(by: -Primitives.Space._4))
    }
}
