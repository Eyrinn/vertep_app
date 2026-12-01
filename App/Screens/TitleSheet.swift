// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import DesignSystem
import LocalStore
import SwiftUI

/// The title sheet: the poster, the title, the line with the year, the first genre and the
/// runtime, the director or creator, the cast and the full overview, with the "Add" and
/// "Watched" buttons pinned at the bottom. It opens at the medium height and can be
/// dragged to the large one; its content scrolls.
struct TitleSheet: View {
    let model: TitleSheetModel
    @State private var detent: PresentationDetent = .medium
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        ScrollView {
            VStack(alignment: .leading, spacing: Primitives.Space._20) {
                TitleSheetHeader(model: model)
                if !model.cast.isEmpty {
                    TitleSheetSection(
                        title: Text("Cast", comment: "Label above the cast names on the title sheet.")
                    ) {
                        Text(verbatim: model.cast.joined(separator: ", "))
                    }
                }
                overview
            }
            .padding(.horizontal, Primitives.Space._24)
            .padding(.top, Primitives.Space._24)
            .padding(.bottom, Primitives.Space._16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TitleSheetButtons(model: model)
                .padding(.horizontal, Primitives.Space._24)
                .padding(.top, Primitives.Space._12)
                .padding(.bottom, Primitives.Space._16)
                .background(theme.bgSheet)
        }
        .background(theme.bgSheet)
        .presentationBackground(theme.bgSheet)
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .task { await model.load() }
    }

    @ViewBuilder
    private var overview: some View {
        if let overview = model.overview {
            TitleSheetSection(
                title: Text("Overview", comment: "Label above the overview on the title sheet.")
            ) {
                Text(verbatim: overview)
            }
        } else if model.showsNoConnection {
            NoConnectionNote()
        }
    }
}

/// The top of the title sheet: the poster beside the title, the line with the year, the
/// first genre and the runtime, and the director or creator.
private struct TitleSheetHeader: View {
    let model: TitleSheetModel
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 22
    @ScaledMetric(relativeTo: .subheadline) private var lineSize: CGFloat = 13
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        // At the largest text sizes the poster sits above the text, so the title keeps
        // the whole width of the sheet.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Primitives.Space._16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Primitives.Space._16))
        layout {
            Poster(url: TMDBImage.largePosterURL(path: model.posterPath), width: 96)
            VStack(alignment: .leading, spacing: Primitives.Space._8) {
                title
                    .font(.system(size: titleSize, weight: .semibold, design: .serif))
                    .foregroundStyle(theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let line = factsLine {
                    Text(verbatim: line)
                        .font(.system(size: lineSize))
                        .foregroundStyle(theme.textSecondary)
                }
                if let people = peopleLine {
                    people
                        .font(.system(size: lineSize))
                        .foregroundStyle(theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var title: Text {
        if let title = model.title {
            Text(verbatim: title)
        } else {
            Text("Unknown title", comment: "Title of a folder row while the app has stored nothing about the title.")
        }
    }

    /// The year, the first genre and the runtime, each one only when it is known.
    private var factsLine: String? {
        let parts = [model.year.map { String($0) }, model.genre, model.runtime.map(Self.text)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func text(_ runtime: TitleSheetRuntime) -> String {
        switch runtime {
        case .movie(let minutes):
            String(localized: "\(minutes) min", comment: "Runtime of a movie on the title sheet, in minutes.")
        case .episode(let minutes):
            String(
                localized: "\(minutes) min / episode",
                comment: "Runtime of one episode of a series on the title sheet, in minutes."
            )
        }
    }

    /// The director of a movie or the creator of a series, when it is known.
    private var peopleLine: Text? {
        if let director = model.director {
            return Text("Director: \(director)", comment: "Line on the title sheet with the director or directors of a movie.")
        }
        if let creator = model.creator {
            return Text("Creator: \(creator)", comment: "Line on the title sheet with the creator or creators of a series.")
        }
        return nil
    }
}

/// A labelled block of the title sheet's text, such as the cast or the overview.
private struct TitleSheetSection<Content: View>: View {
    let title: Text
    @ViewBuilder let content: Content
    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 12
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 15
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        VStack(alignment: .leading, spacing: Primitives.Space._8) {
            title
                .font(.system(size: labelSize, weight: .semibold))
                .tracking(DesignValues.sectionLabelTracking)
                .textCase(.uppercase)
                .foregroundStyle(theme.textTertiary)
                .accessibilityAddTraits(.isHeader)
            content
                .font(.system(size: bodySize))
                .lineSpacing(Primitives.Space._2)
                .foregroundStyle(theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The text in place of the overview when the details of a title could not be fetched.
private struct NoConnectionNote: View {
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 15
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        HStack(alignment: .firstTextBaseline, spacing: Primitives.Space._8) {
            DesignIcon(name: "IconWifiSlash28", size: 16)
                .foregroundStyle(theme.textTertiary)
                .accessibilityHidden(true)
            Text(
                "No connection. The overview and the cast show when the app is online.",
                comment: "Shown on the title sheet in place of the overview when the details of the title could not be fetched."
            )
            .font(.system(size: bodySize))
            .foregroundStyle(theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The buttons pinned at the bottom of the title sheet: "Add", which becomes a disabled
/// "In folder" once the folder holds the title, and "Watched", which toggles the watched
/// flag.
private struct TitleSheetButtons: View {
    let model: TitleSheetModel
    @ScaledMetric(relativeTo: .body) private var labelSize: CGFloat = 17
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeTokens.forScheme(scheme)
        // At the largest text sizes the buttons stack, so neither label is cut.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Primitives.Space._8))
            : AnyLayout(HStackLayout(spacing: Primitives.Space._12))
        layout {
            addButton(theme)
            watchedButton(theme)
        }
        .font(.system(size: labelSize, weight: .semibold))
        .animation(.easeInOut(duration: Primitives.Duration.fast), value: model.isInFolder)
        .animation(.easeInOut(duration: Primitives.Duration.fast), value: model.isWatched)
    }

    private func addButton(_ theme: ThemeTokens) -> some View {
        Button {
            Task { await model.add() }
        } label: {
            HStack(spacing: Primitives.Space._8) {
                DesignIcon(name: model.isInFolder ? "IconCheck12" : "IconPlus12", size: 12)
                    .accessibilityHidden(true)
                if model.isInFolder {
                    Text("In folder", comment: "Disabled button on the title sheet when the folder holds the title.")
                } else {
                    Text("Add", comment: "Button on the title sheet that adds the title to the folder.")
                }
            }
            .foregroundStyle(model.isInFolder ? theme.disabledText : theme.textOnAccent)
            .padding(.horizontal, Primitives.Space._16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(model.isInFolder ? theme.disabledFill : theme.accentFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(model.isInFolder)
    }

    private func watchedButton(_ theme: ThemeTokens) -> some View {
        let inverse = ThemeTokens.forScheme(scheme == .dark ? .light : .dark)
        return Button {
            Task { await model.toggleWatched() }
        } label: {
            HStack(spacing: Primitives.Space._8) {
                DesignIcon(name: "IconCheck12", size: 12)
                    .accessibilityHidden(true)
                Text("Watched", comment: "Mark on a folder row whose title is watched, and its VoiceOver value.")
            }
            .foregroundStyle(model.isWatched ? inverse.textPrimary : theme.textPrimary)
            .padding(.horizontal, Primitives.Space._16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                if model.isWatched {
                    Capsule().fill(theme.statusWatched)
                } else {
                    Capsule().strokeBorder(theme.borderStrong, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.isWatched ? .isSelected : [])
        .accessibilityHint(
            model.isWatched
                ? Text("Marks the title as not watched", comment: "VoiceOver hint of the Watched button on the title sheet while the title is watched.")
                : Text("Marks the title as watched", comment: "VoiceOver hint of the Watched button on the title sheet while the title is not watched.")
        )
    }
}

#if DEBUG
#Preview {
    Color.clear.sheet(isPresented: .constant(true)) {
        TitleSheet(model: .preview())
    }
}

extension TitleSheetModel {
    /// A model for a synthetic search result on an empty in-memory database that sends no
    /// request, for previews.
    static func preview() -> TitleSheetModel {
        TitleSheetModel(
            input: .search(TitleSearchResult(
                id: TitleID(mediaType: .movie, tmdbID: 1)!,
                title: "A Synthetic Film",
                originalTitle: "A Synthetic Film",
                year: 2001,
                posterPath: nil,
                director: "Ada Example",
                creator: nil
            )),
            store: try! LocalDatabase.inMemory().folderStore,
            details: NotConfiguredTitleDetailsProvider(),
            network: OfflinePreviewNetworkStatus(),
            language: .en,
            personalFolderName: "My folder"
        )
    }
}

extension TitleSheetFactory {
    /// A factory on an empty in-memory database whose sheets send no request, for
    /// previews.
    static func preview() -> TitleSheetFactory {
        TitleSheetFactory(
            store: try! LocalDatabase.inMemory().folderStore,
            details: NotConfiguredTitleDetailsProvider(),
            network: OfflinePreviewNetworkStatus(),
            language: .en,
            personalFolderName: "My folder"
        )
    }
}

/// A network status for previews: always offline, so a preview sends nothing.
private struct OfflinePreviewNetworkStatus: NetworkStatus {
    func isOnline() async -> Bool { false }
}
#endif
