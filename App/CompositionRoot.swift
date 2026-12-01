// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import APIClient
import Core
import Foundation
import LocalStore
import os
import Search

/// Builds the app's object graph: it picks the implementation of every contract `Core`
/// declares and hands the rest of the app those contracts, never the implementations.
///
/// This is the only file that may check whether the optional private module is
/// available. It wires the open build alone: every contract gets its open implementation,
/// the app edition included, and a build with or without `Private/` gets the same graph.
@MainActor
final class CompositionRoot {
    /// The edition this build runs as.
    let edition: any AppEdition
    let folderStore: any FolderStore
    let titleSearch: any TitleSearch
    /// Gets the details of the titles in a folder, from the same source as the search.
    let titleDetails: any TitleDetailsProvider
    /// The language a title search asks for: the language the app runs in.
    let searchLanguage: SearchLanguage
    /// The state of the folder screen.
    let folder: FolderModel
    /// The state of the search on Home.
    let search: SearchModel

    private let logger = Logger(subsystem: "app.vertep.ios", category: "CompositionRoot")

    init() {
        edition = Self.makeEdition()
        searchLanguage = SearchLanguage(appLocalizations: Bundle.main.preferredLocalizations)
        (titleSearch, titleDetails) = Self.makeTitleServices(
            SearchConfiguration(
                infoDictionary: Bundle.main.infoDictionary,
                readsPersonalKey: Self.readsPersonalKey
            ),
            logger: logger
        )
        let url = URL.applicationSupportDirectory.appending(path: "Vertep/Vertep.sqlite")
        do {
            folderStore = try LocalDatabase.open(at: url).folderStore
        } catch {
            // Without its database the app has nowhere to keep a folder. Stop with the
            // reason, rather than run on a store that would lose everything.
            fatalError("Could not open the local database at \(url.path): \(error)")
        }
        folder = FolderModel(
            store: folderStore,
            details: titleDetails,
            network: SystemNetworkStatus(),
            language: searchLanguage,
            personalFolderName: Self.personalFolderName
        )
        search = SearchModel(
            search: titleSearch,
            store: folderStore,
            language: searchLanguage,
            personalFolderName: Self.personalFolderName
        )
        // SwiftUI builds the graph once per launch, so this line is logged once per launch.
        // It names the edition alone: `open` or `pro`.
        logger.info("App edition: \(self.edition.kind.rawValue, privacy: .public)")
    }

    /// Picks the implementation of the app edition contract. The open build reports the
    /// open edition.
    static func makeEdition() -> any AppEdition {
        OpenAppEdition()
    }

    /// The name of the personal folder the app creates on its first launch.
    static var personalFolderName: String {
        String(
            localized: "My folder",
            comment: "Name of the personal folder the app creates on its first launch."
        )
    }

    /// Whether this build reads the personal TMDB key. Only a debug build does: a release
    /// build is given to people, and the key is a personal one.
    #if DEBUG
    private static let readsPersonalKey = true
    #else
    private static let readsPersonalKey = false
    #endif

    /// Picks the title search and the title details by one choice: the proxy when a proxy
    /// URL is configured and the device supports App Attest, otherwise TMDB directly when a
    /// debug build has a personal key, otherwise a search and details that report that
    /// they are not configured. Through the proxy, both share one session.
    static func makeTitleServices(
        _ configuration: SearchConfiguration,
        logger: Logger
    ) -> (any TitleSearch, any TitleDetailsProvider) {
        let attestation = DeviceAppAttestation()
        switch configuration.choice(appAttestSupported: attestation.isSupported) {
        case .proxy(let baseURL):
            logger.info("Title search and details go through the proxy.")
            // The one App Attest session of the installation. Every API request shares it.
            let session = APISession(
                baseURL: baseURL,
                attestation: attestation,
                keyStore: KeychainKeyIDStore(service: "app.vertep.ios.app-attest")
            )
            return (ProxyTitleSearch(session: session), ProxyTitleDetails(session: session))
        case .direct(let apiKey):
            logger.info("Title search and details go to TMDB directly.")
            return (DirectTMDBTitleSearch(apiKey: apiKey), DirectTMDBTitleDetails(apiKey: apiKey))
        case .notConfigured:
            logger.info("Title search and details are not configured.")
            return (NotConfiguredTitleSearch(), NotConfiguredTitleDetailsProvider())
        }
    }

    /// Runs once at every launch. The first launch creates the personal folder; every
    /// later launch finds it and creates nothing.
    func prepareLaunch() async {
        do {
            _ = try await folderStore.ensurePersonalFolder(defaultName: Self.personalFolderName)
        } catch {
            logger.error("Could not create the personal folder: \(String(describing: error), privacy: .public)")
        }
    }
}
