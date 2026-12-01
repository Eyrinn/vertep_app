// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import Account
import Core
import Foundation
import Testing

/// Another package sends its requests through `AuthorizedRequests`. Some answers on the
/// account paths carry account tokens, so the client refuses those paths there.
@Suite struct AccountPathsTests {
    /// A fake API that answers a refresh and a request of another package, and answers
    /// every account path too, so that a request that reached it would succeed.
    let api = FakeAccountAPI { request in
        switch request.url?.path() {
        case "/v1/account/session/refresh": .session(access: "access-2", refresh: "refresh-2", username: "kino")
        case "/v1/folders": .json(200, #"{"folders":[]}"#)
        default: .json(200, "{}")
        }
    }

    @Test(arguments: [
        APIRequest(.post, "/v1/account/session/refresh"),
        APIRequest(.post, "/v1/account/passkey/sign-in"),
        APIRequest(.post, "/v1/account/step-up"),
        APIRequest(.put, "/v1/account/username"),
        APIRequest(.get, "/v1/account/passkeys"),
        APIRequest(.post, "/V1/Account/session/refresh"),
    ])
    func anAccountPathIsRefusedAndNothingIsSent(_ request: APIRequest) async throws {
        let store = InMemoryAccountTokenStore(signedInAccount)
        let client = makeClient(api: api, store: store)

        await #expect(throws: AuthorizedRequestError.refusedPath) { try await client.send(request) }

        #expect(api.requests.isEmpty)
        #expect(store.stored == signedInAccount)
        #expect(await client.state == .signedIn(AccountProfile(id: "account-1", username: "kino", email: nil)))
    }

    @Test func anotherSignedInPathStillGetsTheAccessTokenAndItsAnswer() async throws {
        let client = makeClient(api: api, store: InMemoryAccountTokenStore(signedInAccount))
        await #expect(throws: AuthorizedRequestError.refusedPath) {
            try await client.send(APIRequest(.post, "/v1/account/step-up"))
        }

        let response = try await client.send(APIRequest(.get, "/v1/folders"))

        #expect(response == APIResponse(status: 200, body: Data(#"{"folders":[]}"#.utf8)))
        let sent = try #require(api.requests(to: "/v1/folders").first)
        #expect(sent.value(forHTTPHeaderField: "Account-Token") == "access-2")
        #expect(api.requests.allSatisfy { $0.url?.path() != "/v1/account/step-up" })
    }
}
