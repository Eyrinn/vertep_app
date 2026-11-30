// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import APIClient
import Foundation
import Testing

@Suite struct APISessionTests {
    let baseURL = URL(string: "https://api.example.com")!

    @Test func requestsToTwoPathsStartedTogetherOnAFreshInstallAttestOneKeyAndOpenOneSession() async throws {
        let api = FakeAPI()
        let attestation = FakeAttestation()
        let keys = InMemoryKeyIDStore()
        let session = APISession(baseURL: baseURL, attestation: attestation, keyStore: keys, transport: api)

        async let first = session.get("/v1/search", query: [("q", "example")])
        async let second = session.get("/v1/account", query: [])
        _ = try await (first, second)

        #expect(attestation.keysMade == 1)
        #expect(attestation.attested == 1)
        #expect(api.requests(to: "/v1/challenge").count == 1)
        #expect(api.requests(to: "/v1/sessions/attest").count == 1)
        #expect(api.requests(to: "/v1/search").first?.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
        #expect(api.requests(to: "/v1/account").first?.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
        #expect(keys.load() == "key-1")
    }

    @Test func aRequestReturnsTheBodyAndNeverTheSessionToken() async throws {
        let session = APISession(
            baseURL: baseURL, attestation: FakeAttestation(), keyStore: InMemoryKeyIDStore(), transport: FakeAPI()
        )
        let body = try await session.get("/v1/account", query: [])
        #expect(body == Data("{}".utf8))
    }
}
