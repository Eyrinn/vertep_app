// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import DesignSystem
import SwiftUI

@main
struct VertepApp: App {
    // SwiftUI creates the app value once per launch, so the graph is built once too.
    private let root = CompositionRoot()
    // The theme chosen in the settings. It is stored on this device only.
    @AppStorage(Appearance.storageKey) private var appearance: Appearance = .system
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(folder: root.folder, search: root.search, titleSheets: root.titleSheets)
                .onChange(of: appearance, initial: true) { apply(appearance) }
                .task { await root.prepareLaunch() }
                // Each return to the foreground reads the folder again and refreshes the
                // metadata of its titles that is out of date.
                .onChange(of: scenePhase, initial: true) {
                    guard scenePhase == .active else { return }
                    Task { await root.folder.enteredForeground() }
                }
        }
    }

    /// Applies the theme to every window of the app, sheets included. Setting the window's
    /// interface style, rather than `preferredColorScheme`, lets System hand the
    /// appearance back to the device at once, without a restart.
    @MainActor
    private func apply(_ appearance: Appearance) {
        // No color scheme means System: `.unspecified` lets the device decide.
        let style = appearance.colorScheme.map(UIUserInterfaceStyle.init) ?? .unspecified
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}
