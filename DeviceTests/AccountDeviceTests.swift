// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Account
import AuthenticationServices
import Core
import Foundation
import Search
import Testing
import UIKit

/// Creates an account with a passkey, refreshes its session and signs out, against the
/// configured API, with Apple's App Attest service and the system's passkey sheet.
///
/// It runs only on a physical iPhone, because the Simulator cannot attest a key, and only
/// when Config/Local.xcconfig sets a proxy URL. The CI scheme does not include it: run the
/// VertepDeviceTests scheme on a device, and confirm the passkey sheet with Face ID when it
/// shows. A passkey works only for a domain that the app's associated domains entitlement
/// names with the `webcredentials` service. On a device that already has a passkey for the
/// service, the first step signs in to that account instead of creating one.
@Suite struct AccountDeviceTests {
    /// The proxy URL the app under test was built with.
    static let proxyBaseURL = SearchConfiguration(
        infoDictionary: Bundle.main.infoDictionary, readsPersonalKey: false
    ).proxyBaseURL

    /// A Keychain item of the test's own, so that the test never touches the app's account.
    static let keychainService = "app.vertep.ios.devicetests.account"

    @Test(
        .enabled(if: DeviceAppAttestation().isSupported, "App Attest runs only on a physical device"),
        .enabled(if: proxyBaseURL != nil, "Config/Local.xcconfig sets no proxy URL")
    )
    func createsAnAccountRefreshesAndSignsOut() async throws {
        let baseURL = try #require(Self.proxyBaseURL)
        let session = APISession(baseURL: baseURL, attestation: DeviceAppAttestation(), keyStore: InMemoryKeyIDStore())

        let account = AccountClient(session: session, keychainService: Self.keychainService, presentationAnchor: Self.window)
        try await account.signInWithPasskey()
        guard case .signedIn(let profile) = await account.state else {
            Issue.record("The app is not signed in after the passkey step")
            return
        }

        // A new client has no access token in memory, as after a new launch, so its first
        // request refreshes the session with the stored refresh token.
        let relaunched = AccountClient(session: session, keychainService: Self.keychainService, presentationAnchor: Self.window)
        let response = try await relaunched.send(APIRequest(.get, "/v1/account"))
        #expect(response.status == 200)
        #expect(await relaunched.state == .signedIn(profile))

        await relaunched.signOut()
        #expect(await relaunched.state == .signedOut)

        // The refresh token is gone from the Keychain: a new client starts signed out.
        let afterSignOut = AccountClient(session: session, keychainService: Self.keychainService, presentationAnchor: Self.window)
        #expect(await afterSignOut.state == .signedOut)
    }

    /// The window of the app that hosts the tests.
    @MainActor
    static func window() -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
    }
}
