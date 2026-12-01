// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import Account
import Core
import Foundation
import Testing

@Suite struct RegistrationChallengeTests {
    /// The contract answers `invalid_challenge` to a registration challenge that is no longer
    /// valid, for example after a slow confirmation of the new passkey. The client then gets
    /// a new challenge and asks the person again.
    @Test func aRegistrationChallengeTheServiceRefusesIsReplacedAndThePersonIsAskedAgain() async throws {
        let registrations = Counter()
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options":
                return AccountAnswers.assertionOptions
            case "/v1/account/passkey/registration-options":
                return AccountAnswers.registrationOptions
            case "/v1/account/passkey/registration":
                return registrations.increment() == 1
                    ? .error(400, "invalid_challenge")
                    : .session(access: "access-1", refresh: "refresh-1")
            default:
                return nil
            }
        }
        let store = InMemoryAccountTokenStore()
        let authorizer = FakeAuthorizer(assertion: .failure(.noCredential))
        let client = makeClient(api: api, store: store, authorizer: authorizer)

        try await client.signInWithPasskey()

        #expect(api.requests(to: "/v1/account/passkey/registration-options").count == 2)
        #expect(authorizer.registrations == 2)
        #expect(await client.state == .signedIn(AccountProfile(id: "account-1", username: nil, email: nil)))
        #expect(store.stored?.refreshToken == "refresh-1")
    }

    @Test func aSecondRefusedRegistrationChallengeIsPasskeyFailed() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/passkey/registration-options": AccountAnswers.registrationOptions
            case "/v1/account/passkey/registration": .error(400, "invalid_challenge")
            default: nil
            }
        }
        let authorizer = FakeAuthorizer(assertion: .failure(.noCredential))
        let client = makeClient(api: api, authorizer: authorizer)

        await #expect(throws: AccountError.passkeyFailed) { try await client.signInWithPasskey() }

        #expect(api.requests(to: "/v1/account/passkey/registration").count == 2)
        #expect(authorizer.registrations == 2)
        #expect(await client.state == .signedOut)
    }
}
