// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import Account
import Core
import Foundation
import Testing

@Suite struct SessionTests {
    /// A request of another package, for example a folder that is shared.
    let folderRequest = APIRequest(.get, "/v1/folders")

    @Test func aStoredAccountSignsTheAppInAtStartWithoutARequest() async throws {
        let api = FakeAccountAPI { _ in nil }
        let client = makeClient(api: api, store: InMemoryAccountTokenStore(signedInAccount))

        #expect(await client.state == .signedIn(AccountProfile(id: "account-1", username: "kino", email: nil)))
        #expect(api.requests.isEmpty)
    }

    @Test func aRefreshTokenOfAnotherHostIsDeletedUnreadAndUnsent() async throws {
        let api = FakeAccountAPI { _ in nil }
        var other = signedInAccount
        other.host = "old-api.example.com"
        let store = InMemoryAccountTokenStore(other)

        let client = makeClient(api: api, store: store)

        #expect(await client.state == .signedOut)
        #expect(store.stored == nil)
        #expect(store.loads == 0)
        await #expect(throws: AuthorizedRequestError.notSignedIn) { try await client.send(folderRequest) }
        #expect(api.requests.isEmpty)
    }

    @Test func theFirstRequestAfterStartRefreshesAndSendsBothHeaders() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2", username: "kino")
            case "/v1/folders": .json(200, "{}")
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        let response = try await client.send(folderRequest)

        #expect(response == APIResponse(status: 200, body: Data("{}".utf8)))
        #expect(api.requests(to: "/v1/account/session/refresh").first?.json?["refreshToken"] as? String == "refresh-1")
        let sent = try #require(api.requests(to: "/v1/folders").first)
        #expect(sent.value(forHTTPHeaderField: "Account-Token") == "access-2")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer session-1")
        #expect(store.stored?.refreshToken == "refresh-2")
    }

    @Test func threeRequestsThatExpireTogetherShareOneRefreshAndAllRetryWithTheNewToken() async throws {
        let refreshes = Counter()
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh":
                let n = refreshes.increment() + 1
                return .session(access: "access-\(n)", refresh: "refresh-\(n)")
            case "/v1/folders":
                return request.value(forHTTPHeaderField: "Account-Token") == "access-2"
                    ? .error(401, "access_token_expired")
                    : .json(200, "{}")
            default:
                return nil
            }
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)
        // The first refresh gives `access-2`, which the API then reports expired.
        _ = try? await client.send(APIRequest(.get, "/v1/warm-up"))
        #expect(refreshes.count == 1)

        async let first = client.send(folderRequest)
        async let second = client.send(folderRequest)
        async let third = client.send(folderRequest)
        let responses = try await [first, second, third]

        #expect(responses.allSatisfy { $0.status == 200 })
        #expect(refreshes.count == 2)
        let retried = api.requests(to: "/v1/folders").filter { $0.value(forHTTPHeaderField: "Account-Token") == "access-3" }
        #expect(retried.count == 3)
        #expect(api.requests(to: "/v1/account/session/refresh").last?.json?["refreshToken"] as? String == "refresh-2")
        #expect(store.stored?.refreshToken == "refresh-3")
    }

    @Test func requestsStartedTogetherWithoutAnAccessTokenShareOneRefresh() async throws {
        let refreshes = Counter()
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh":
                refreshes.increment()
                return .session(access: "access-2", refresh: "refresh-2")
            case "/v1/folders": return .json(200, "{}")
            default: return nil
            }
        }
        let client = makeClient(api: api, store: InMemoryAccountTokenStore(signedInAccount))

        async let first = client.send(folderRequest)
        async let second = client.send(folderRequest)
        async let third = client.send(folderRequest)
        _ = try await [first, second, third]

        #expect(refreshes.count == 1)
    }

    @Test func anAccessTokenPastItsLifetimeIsRefreshedBeforeTheRequest() async throws {
        let refreshes = Counter()
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh":
                let n = refreshes.increment() + 1
                return .session(access: "access-\(n)", refresh: "refresh-\(n)", expiresIn: 900)
            case "/v1/folders": return .json(200, "{}")
            default: return nil
            }
        }
        let clock = FakeClock()
        let client = makeClient(api: api, store: InMemoryAccountTokenStore(signedInAccount), clock: clock)

        _ = try await client.send(folderRequest)
        _ = try await client.send(folderRequest)
        #expect(refreshes.count == 1)

        clock.advance(by: 900)
        _ = try await client.send(folderRequest)

        #expect(refreshes.count == 2)
        #expect(api.requests(to: "/v1/folders").last?.value(forHTTPHeaderField: "Account-Token") == "access-3")
    }

    @Test func aRefusedRefreshSignsTheAppOutAndDeletesTheTokens() async throws {
        let api = FakeAccountAPI { request in
            request.url?.path() == "/v1/account/session/refresh" ? .error(401, "refresh_token_invalid") : nil
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        await #expect(throws: AuthorizedRequestError.notSignedIn) { try await client.send(folderRequest) }

        #expect(await client.state == .signedOut)
        #expect(store.stored == nil)
        #expect(api.requests(to: "/v1/folders").isEmpty)
    }

    @Test func aRefreshThatGetsNoAnswerKeepsTheTokens() async throws {
        let api = FakeAccountAPI { _ in nil }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        await #expect(throws: AuthorizedRequestError.unavailable) { try await client.send(folderRequest) }

        #expect(await client.state != .signedOut)
        #expect(store.stored == signedInAccount)
    }

    @Test func aBlockedAnswerToARefreshSignsTheAppOutAndOwesTheDialog() async throws {
        let api = FakeAccountAPI { request in
            request.url?.path() == "/v1/account/session/refresh" ? .error(403, "account_blocked") : nil
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        await #expect(throws: AuthorizedRequestError.blocked) { try await client.send(folderRequest) }

        #expect(await client.state == .blocked)
        #expect(store.stored == nil)
    }

    @Test func aBlockedAnswerToAnyRequestSignsTheAppOut() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2")
            case "/v1/folders": .error(403, "account_blocked")
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        await #expect(throws: AuthorizedRequestError.blocked) { try await client.send(folderRequest) }

        #expect(await client.state == .blocked)
        #expect(store.stored == nil)
    }

    @Test func anErrorOfAnotherContractIsReturnedToTheCaller() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2")
            case "/v1/folders": .error(404, "folder_not_found")
            default: nil
            }
        }
        let client = makeClient(api: api, store: InMemoryAccountTokenStore(signedInAccount))

        let response = try await client.send(folderRequest)

        #expect(response.status == 404)
        #expect(await client.state != .signedOut)
    }

    @Test func whenTheNewRefreshTokenCannotBeWrittenTheOldOneIsDeleted() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2")
            case "/v1/folders": .json(200, "{}")
            default: nil
            }
        }
        let store = InMemoryAccountTokenStore(signedInAccount)
        store.failSaves()
        let client = makeClient(api: api, store: store)

        _ = try await client.send(folderRequest)

        // The old token is never sent again after a later launch.
        #expect(store.stored == nil)
        #expect(await client.state != .signedOut)
    }

    @Test func theStateStreamGivesTheStateNowAndEachChange() async throws {
        let api = FakeAccountAPI { request in
            request.url?.path() == "/v1/account/session/refresh" ? .error(401, "refresh_token_invalid") : nil
        }
        let client = makeClient(api: api, store: InMemoryAccountTokenStore(signedInAccount))
        var states = client.states().makeAsyncIterator()

        #expect(await states.next() == .signedIn(AccountProfile(id: "account-1", username: "kino", email: nil)))
        _ = try? await client.send(folderRequest)
        #expect(await states.next() == .signedOut)
    }
}
