// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import Account
import APIClient
import Core
import Foundation
import Synchronization
import Testing

@Suite struct SignOutRefreshTests {
    /// The person signs out while the access token is missing, and another request starts
    /// while the sign-out waits for the server. The answer to the sign-out comes first.
    /// Nothing the other request does after that may sign the app in again.
    @Test func aRequestStartedDuringSignOutDoesNotSignTheAppInAgain() async throws {
        let api = FakeAccountAPI { request in
            switch request.url?.path() {
            case "/v1/account/sign-out": .noContent
            case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2")
            case "/v1/folders": .json(200, "{}")
            default: nil
            }
        }
        let transport = SignOutRaceTransport(api: api)
        let store = InMemoryAccountTokenStore(signedInAccount)
        let session = APISession(
            baseURL: baseURL, attestation: FakeAttestation(), keyStore: InMemoryKeyIDStore(), transport: transport
        )
        let client = AccountClient(session: session, store: store, authorizer: FakeAuthorizer())

        let signOut = Task { await client.signOut() }
        await transport.signOutSent.wait()
        let request = Task {
            let response = try? await client.send(APIRequest(.get, "/v1/folders"))
            transport.requestMoved.fire()
            return response
        }
        await signOut.value
        transport.refreshAnswered.fire()
        _ = await request.value

        #expect(await client.state == .signedOut)
        #expect(store.stored == nil)
        // The refresh token of the session that the sign-out ended is not sent again.
        #expect(api.requests(to: "/v1/account/session/refresh").isEmpty)
    }
}

/// Holds the answers of the API in the order of the race: the sign-out waits until the
/// other request has sent a refresh or has ended, and the refresh waits until the test lets
/// it go, after the sign-out is done.
private final class SignOutRaceTransport: HTTPTransport {
    let api: FakeAccountAPI
    let signOutSent = OneTimeSignal()
    let requestMoved = OneTimeSignal()
    let refreshAnswered = OneTimeSignal()

    init(api: FakeAccountAPI) {
        self.api = api
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        switch request.url?.path() {
        case "/v1/account/sign-out":
            signOutSent.fire()
            await requestMoved.wait()
        case "/v1/account/session/refresh":
            requestMoved.fire()
            await refreshAnswered.wait()
        default:
            break
        }
        return try await api.send(request)
    }
}

/// A signal that fires once. Every wait before or after it returns once it fired.
private final class OneTimeSignal: Sendable {
    private struct State {
        var fired = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    func fire() {
        let waiters = state.withLock { state in
            state.fired = true
            let waiters = state.waiters
            state.waiters = []
            return waiters
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let fired = state.withLock { state in
                if state.fired { return true }
                state.waiters.append(continuation)
                return false
            }
            if fired { continuation.resume() }
        }
    }
}
