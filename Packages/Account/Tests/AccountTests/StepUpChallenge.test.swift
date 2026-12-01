// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import Account
import Core
import Foundation
import Testing

@Suite struct StepUpChallengeTests {
    /// The contract answers `invalid_challenge` to a challenge that is no longer valid, for
    /// example after a slow confirmation. The client then gets a new challenge and asks the
    /// person again.
    @Test func aStepUpChallengeTheServiceRefusesIsReplacedAndThePersonIsAskedAgain() async throws {
        let stepUps = Counter()
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh":
                return .session(access: "access-2", refresh: "refresh-2")
            case "/v1/account/passkey/assertion-options":
                return AccountAnswers.assertionOptions
            case "/v1/account/step-up":
                return stepUps.increment() == 1
                    ? .error(400, "invalid_challenge")
                    : .json(200, #"{"stepUpToken":"step-up-2","stepUpTokenExpiresIn":300}"#)
            case "/v1/account/delete":
                return .noContent
            default:
                return nil
            }
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let authorizer = FakeAuthorizer()
        let client = makeClient(api: api, store: store, authorizer: authorizer)

        try await client.deleteAccount()

        #expect(api.requests(to: "/v1/account/passkey/assertion-options").count == 2)
        #expect(authorizer.assertions == 2)
        #expect(api.requests(to: "/v1/account/delete").compactMap { $0.json?["stepUpToken"] as? String } == ["step-up-2"])
        #expect(await client.state == .signedOut)
        #expect(store.stored == nil)
    }

    @Test func aSecondRefusedStepUpChallengeFailsTheDeletion() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2")
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/step-up": .error(400, "invalid_challenge")
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        await #expect(throws: AccountError.failed) { try await client.deleteAccount() }

        #expect(api.requests(to: "/v1/account/step-up").count == 2)
        #expect(api.requests(to: "/v1/account/delete").isEmpty)
        #expect(store.stored != nil)
        #expect(await client.state != .signedOut)
    }
}
