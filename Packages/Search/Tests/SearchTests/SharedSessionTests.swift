// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import APIClient
import Foundation
import Search
import Testing

/// The title search uses the API client's session, which every API request of the app
/// shares.
@Suite struct SharedSessionTests {
    let baseURL = URL(string: "https://api.example.com")!

    @Test func aSearchAndAnotherAPIRequestStartedTogetherOnAFreshInstallAttestOneKeyAndOpenOneSession() async throws {
        let http = FakeHTTP([
            "/v1/challenge": [ProxyAnswers.challenge(1)],
            "/v1/sessions/attest": [ProxyAnswers.session("token-1")],
            "/v1/search": [ProxyAnswers.results],
            "/v1/account": [.json(200, "{}")],
        ])
        let attestation = FakeAttestation()
        let keys = InMemoryKeyIDStore()
        let session = APISession(baseURL: baseURL, attestation: attestation, keyStore: keys, transport: http)
        let search = ProxyTitleSearch(session: session)

        async let found = search.search("example", language: .en)
        async let account = session.get("/v1/account", query: [])
        let (results, _) = try await (found, account)

        #expect(results.count == 2)
        #expect(attestation.calls.filter { $0 == .generateKey }.count == 1)
        #expect(http.requests(to: "/v1/challenge").count == 1)
        #expect(http.requests(to: "/v1/sessions/attest").count == 1)
        #expect(http.requests(to: "/v1/search").first?.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
        #expect(http.requests(to: "/v1/account").first?.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
        #expect(keys.load() == "key-1")
    }
}
