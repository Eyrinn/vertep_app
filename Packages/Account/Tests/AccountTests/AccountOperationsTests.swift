// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import Account
import Core
import Foundation
import Testing

@Suite struct AccountOperationsTests {
    // MARK: - Sign-out

    @Test func signOutEndsTheSessionOnTheServerAndDeletesTheTokens() async throws {
        let api = FakeAccountAPI { request in
            request.url?.path() == "/v1/account/sign-out" ? .noContent : nil
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        await client.signOut()

        #expect(api.requests(to: "/v1/account/sign-out").first?.json?["refreshToken"] as? String == "refresh-1")
        #expect(await client.state == .signedOut)
        #expect(store.stored == nil)
    }

    @Test func signOutDeletesTheTokensAlsoWhenTheServerCannotBeReached() async throws {
        let api = FakeAccountAPI { _ in nil }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        await client.signOut()

        #expect(await client.state == .signedOut)
        #expect(store.stored == nil)
    }

    // MARK: - Username

    @Test func aFreeUsernameShowsInTheState() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2", username: "kino")
            case "/v1/account/username": AccountAnswers.account(username: "film_fan")
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        try await client.setUsername("film_fan")

        #expect(await client.state == .signedIn(AccountProfile(id: "account-1", username: "film_fan", email: nil)))
        #expect(store.stored?.username == "film_fan")
        let request = try #require(api.requests(to: "/v1/account/username").first)
        #expect(request.httpMethod == "PUT")
        #expect(request.json?["username"] as? String == "film_fan")
        #expect(request.value(forHTTPHeaderField: "Account-Token") == "access-2")
    }

    @Test(arguments: [
        (400, "invalid_username", UsernameError.invalid),
        (409, "username_taken", .taken),
        (409, "username_reserved", .reserved),
        (409, "username_not_allowed", .notAllowed),
    ])
    func aRefusedUsernameSaysWhyAndKeepsTheOldOne(status: Int, code: String, error: UsernameError) async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2", username: "kino")
            case "/v1/account/username": .error(status, code)
            default: nil
            }
        }
        let client = makeClient(api: api, store: InMemoryAccountTokenStore(signedInAccount))

        await #expect(throws: error) { try await client.setUsername("taken_name") }

        #expect(await client.state == .signedIn(AccountProfile(id: "account-1", username: "kino", email: nil)))
    }

    // MARK: - Deletion

    @Test func aConfirmedDeletionStepsUpWithThePasskeyDeletesTheAccountAndSignsOut() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2")
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/step-up": .json(200, #"{"stepUpToken":"step-up-1","stepUpTokenExpiresIn":300}"#)
            case "/v1/account/delete": .noContent
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let authorizer = FakeAuthorizer()
        let client = makeClient(api: api, store: store, authorizer: authorizer)

        try await client.deleteAccount()

        #expect(authorizer.assertions == 1)
        let stepUp = try #require(api.requests(to: "/v1/account/step-up").first)
        #expect(stepUp.value(forHTTPHeaderField: "Account-Token") == "access-2")
        let passkey = try #require(stepUp.json?["passkey"] as? [String: Any])
        #expect(passkey["signature"] as? String == Data("signature-1".utf8).base64EncodedString())
        #expect(stepUp.json?["apple"] is NSNull)
        #expect(api.requests(to: "/v1/account/delete").first?.json?["stepUpToken"] as? String == "step-up-1")
        #expect(await client.state == .signedOut)
        #expect(store.stored == nil)
    }

    @Test func withoutAPasskeyOnTheDeviceTheStepUpUsesApple() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2")
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/apple/nonce": AccountAnswers.nonce
            case "/v1/account/step-up": .json(200, #"{"stepUpToken":"step-up-1","stepUpTokenExpiresIn":300}"#)
            case "/v1/account/delete": .noContent
            default: nil
            }
        }
        let authorizer = FakeAuthorizer(assertion: .failure(.noCredential))
        let client = makeClient(api: api, store: InMemoryAccountTokenStore(signedInAccount), authorizer: authorizer)

        try await client.deleteAccount()

        #expect(authorizer.appleSignIns == 1)
        let stepUp = try #require(api.requests(to: "/v1/account/step-up").first?.json)
        #expect(stepUp["passkey"] is NSNull)
        #expect((stepUp["apple"] as? [String: Any])?["nonce"] as? String == "nonce-1")
        #expect(await client.state == .signedOut)
    }

    @Test func aStepUpTokenTheServiceRefusesIsReplacedOnce() async throws {
        let deletions = Counter()
        let stepUps = Counter()
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh":
                return .session(access: "access-2", refresh: "refresh-2")
            case "/v1/account/passkey/assertion-options":
                return AccountAnswers.assertionOptions
            case "/v1/account/step-up":
                return .json(200, #"{"stepUpToken":"step-up-\#(stepUps.increment())","stepUpTokenExpiresIn":300}"#)
            case "/v1/account/delete":
                return deletions.increment() == 1 ? .error(403, "step_up_required") : .noContent
            default:
                return nil
            }
        }
        let client = makeClient(api: api, store: InMemoryAccountTokenStore(signedInAccount))

        try await client.deleteAccount()

        #expect(api.requests(to: "/v1/account/delete").compactMap { $0.json?["stepUpToken"] as? String } == ["step-up-1", "step-up-2"])
        #expect(await client.state == .signedOut)
    }

    @Test func aClosedConfirmationDeletesNothing() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store, authorizer: FakeAuthorizer(assertion: .failure(.canceled)))

        await #expect(throws: AccountError.canceled) { try await client.deleteAccount() }

        #expect(api.requests(to: "/v1/account/delete").isEmpty)
        #expect(store.stored == signedInAccount)
    }

    // MARK: - Tokens

    @Test func noAnswerOfTheClientCarriesAToken() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/passkey/sign-in": .session(access: "access-1", refresh: "refresh-1", username: "kino")
            default: nil
            }
        }
        let client = makeClient(api: api)

        try await client.signInWithPasskey()

        // The state, which every caller reads, holds the profile and no token.
        let text = String(describing: await client.state)
        #expect(!text.contains("access-1"))
        #expect(!text.contains("refresh-1"))
    }
}
