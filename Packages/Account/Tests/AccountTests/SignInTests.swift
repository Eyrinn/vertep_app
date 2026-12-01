// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import Account
import Core
import Foundation
import Testing

@Suite struct SignInTests {
    @Test func aPersonWithAPasskeyOnTheDeviceSignsIn() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/passkey/sign-in": .session(access: "access-1", refresh: "refresh-1", username: "kino")
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore()
        let authorizer = FakeAuthorizer()
        let client = makeClient(api: api, store: store, authorizer: authorizer)

        try await client.signInWithPasskey()

        #expect(await client.state == .signedIn(AccountProfile(id: "account-1", username: "kino", email: nil)))
        #expect(authorizer.assertions == 1)
        #expect(authorizer.registrations == 0)
        #expect(store.stored?.refreshToken == "refresh-1")
        #expect(store.stored?.host == "api.example.com")
        let body = try #require(api.requests(to: "/v1/account/passkey/sign-in").first?.json)
        #expect(body["challenge"] as? String == AccountAnswers.challengeText)
        #expect(body["credentialId"] as? String == Data("credential-1".utf8).base64EncodedString())
        #expect(body["clientDataJSON"] as? String == Data("client-data-1".utf8).base64EncodedString())
        #expect(body["authenticatorData"] as? String == Data("authenticator-data-1".utf8).base64EncodedString())
        #expect(body["signature"] as? String == Data("signature-1".utf8).base64EncodedString())
        #expect(body["userHandle"] as? String == Data("user-id-1".utf8).base64EncodedString())
        #expect(api.requests(to: "/v1/account/passkey/sign-in").first?.value(forHTTPHeaderField: "Authorization") == "Bearer session-1")
    }

    @Test func aPersonWithoutAPasskeyGetsANewAccountWithANewPasskey() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/passkey/registration-options": AccountAnswers.registrationOptions
            case "/v1/account/passkey/registration": .session(access: "access-1", refresh: "refresh-1")
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore()
        let authorizer = FakeAuthorizer(assertion: .failure(.noCredential))
        let client = makeClient(api: api, store: store, authorizer: authorizer)

        try await client.signInWithPasskey()

        #expect(await client.state == .signedIn(AccountProfile(id: "account-1", username: nil, email: nil)))
        #expect(authorizer.registrations == 1)
        #expect(store.stored?.refreshToken == "refresh-1")
        let body = try #require(api.requests(to: "/v1/account/passkey/registration").first?.json)
        #expect(body["challenge"] as? String == AccountAnswers.challengeText)
        #expect(body["credentialId"] as? String == Data("credential-2".utf8).base64EncodedString())
        #expect(body["attestationObject"] as? String == Data("attestation-object-2".utf8).base64EncodedString())
    }

    @Test(arguments: [AuthorizerError.failed, .canceled])
    func whenTheNewPasskeyCannotBeCreatedTheResultIsPasskeyFailed(error: AuthorizerError) async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/passkey/registration-options": AccountAnswers.registrationOptions
            default: nil
            }
        }
        let client = makeClient(
            api: api, authorizer: FakeAuthorizer(assertion: .failure(.noCredential), registration: .failure(error))
        )

        await #expect(throws: AccountError.passkeyFailed) { try await client.signInWithPasskey() }
        #expect(await client.state == .signedOut)
        #expect(api.requests(to: "/v1/account/passkey/registration").isEmpty)
    }

    @Test func whenTheServiceRejectsTheNewPasskeyTheResultIsPasskeyFailed() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/passkey/registration-options": AccountAnswers.registrationOptions
            case "/v1/account/passkey/registration": .error(401, "credential_rejected")
            default: nil
            }
        }
        let client = makeClient(api: api, authorizer: FakeAuthorizer(assertion: .failure(.noCredential)))

        await #expect(throws: AccountError.passkeyFailed) { try await client.signInWithPasskey() }
        #expect(await client.state == .signedOut)
    }

    @Test func aChallengeTheServiceDidNotAcceptIsReplacedOnce() async throws {
        let signIns = Counter()
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options": return AccountAnswers.assertionOptions
            case "/v1/account/passkey/sign-in":
                return signIns.increment() == 1
                    ? .error(400, "invalid_challenge")
                    : .session(access: "access-1", refresh: "refresh-1")
            default: return nil
            }
        }
        let authorizer = FakeAuthorizer()
        let client = makeClient(api: api, authorizer: authorizer)

        try await client.signInWithPasskey()

        #expect(api.requests(to: "/v1/account/passkey/assertion-options").count == 2)
        #expect(authorizer.assertions == 2)
        #expect(await client.state != .signedOut)
    }

    @Test func signInWithAppleSendsTheNonceAndKeepsTheEmail() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/apple/nonce": AccountAnswers.nonce
            case "/v1/account/apple/sign-in": .session(access: "access-1", refresh: "refresh-1")
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore()
        let authorizer = FakeAuthorizer()
        let client = makeClient(api: api, store: store, authorizer: authorizer)

        try await client.signInWithApple()

        #expect(authorizer.nonces == ["nonce-1"])
        #expect(await client.state == .signedIn(AccountProfile(id: "account-1", username: nil, email: "person@example.com")))
        #expect(store.stored?.email == "person@example.com")
        let body = try #require(api.requests(to: "/v1/account/apple/sign-in").first?.json)
        #expect(body["nonce"] as? String == "nonce-1")
        #expect(body["identityToken"] as? String == "identity-token-1")
        #expect(body["authorizationCode"] as? String == "authorization-code-1")
    }

    @Test func aClosedAppleSheetSignsNothingIn() async throws {
        let api = FakeAccountAPI { request in
            request.url?.path() == "/v1/account/apple/nonce" ? AccountAnswers.nonce : nil
        }
        let client = makeClient(api: api, authorizer: FakeAuthorizer(apple: .failure(.canceled)))

        await #expect(throws: AccountError.canceled) { try await client.signInWithApple() }
        #expect(await client.state == .signedOut)
        #expect(api.requests(to: "/v1/account/apple/sign-in").isEmpty)
    }

    @Test func aBlockedAccountIsSignedOutAndOwesTheBlockedDialog() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/passkey/assertion-options": AccountAnswers.assertionOptions
            case "/v1/account/passkey/sign-in": .error(403, "account_blocked")
            default: nil
            }
        }
        let client = makeClient(api: api)

        await #expect(throws: AccountError.blocked) { try await client.signInWithPasskey() }
        #expect(await client.state == .blocked)

        await client.acknowledgeBlocked()
        #expect(await client.state == .signedOut)
    }

    @Test func aDeviceWithoutAnAttestedSessionSendsNoAccountRequest() async throws {
        let api = FakeAccountAPI { _ in nil }
        let session = APISessionWithoutAttestation.make(api: api)
        let client = AccountClient(session: session, store: InMemoryAccountTokenStore(), authorizer: FakeAuthorizer())

        await #expect(throws: AccountError.unavailable) { try await client.signInWithPasskey() }
        #expect(api.requests.allSatisfy { !($0.url?.path().hasPrefix("/v1/account") ?? false) })
    }
}
