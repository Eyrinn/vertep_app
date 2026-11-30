// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import APIClient
import Foundation
import Testing

@Suite struct APIAddressTests {
    private func session(_ baseURL: String, api: FakeAPI, allowsLocalHTTP: Bool) throws -> APISession {
        APISession(
            baseURL: try #require(URL(string: baseURL)),
            attestation: FakeAttestation(),
            keyStore: InMemoryKeyIDStore(),
            transport: api,
            allowsLocalHTTP: allowsLocalHTTP
        )
    }

    // MARK: - Plain HTTP

    @Test(arguments: ["http://api.example.com", "http://localhost:8080"])
    func aReleaseBuildWithAnHTTPBaseURLSendsNothing(baseURL: String) async throws {
        let api = FakeAPI()
        let session = try session(baseURL, api: api, allowsLocalHTTP: false)

        await #expect(throws: APIFailure.failed) {
            try await session.get("/v1/search", query: [("q", "example")])
        }
        #expect(api.requests.isEmpty)
    }

    @Test func aDebugBuildSendsToLocalhostOverHTTP() async throws {
        let api = FakeAPI()
        let session = try session("http://localhost:8080", api: api, allowsLocalHTTP: true)

        _ = try await session.get("/v1/search", query: [])

        #expect(api.requests(to: "/v1/search").first?.url?.absoluteString == "http://localhost:8080/v1/search")
    }

    @Test func aDebugBuildSendsNothingOverHTTPToAnotherHost() async throws {
        let api = FakeAPI()
        let session = try session("http://api.example.com", api: api, allowsLocalHTTP: true)

        await #expect(throws: APIFailure.failed) {
            try await session.get("/v1/search", query: [])
        }
        #expect(api.requests.isEmpty)
    }

    @Test(arguments: [
        "https://user:password@api.example.com",
        "https://api.example.com?mode=example",
        "https://api.example.com#example",
        "ftp://api.example.com",
    ])
    func aBaseURLTheRulesRefuseSendsNothing(baseURL: String) async throws {
        let api = FakeAPI()
        let session = try session(baseURL, api: api, allowsLocalHTTP: true)

        await #expect(throws: APIFailure.failed) {
            try await session.get("/v1/search", query: [])
        }
        #expect(api.requests.isEmpty)
    }

    // MARK: - Paths

    @Test(arguments: [
        "https://other.example.net/v1/search",
        "//other.example.net/v1/search",
        "v1/search",
        "",
        "/",
        "/v1//search",
        "/v1/../admin",
        "/v1/./search",
        "/v1/search?q=example",
        "/v1/search#example",
        "/v1/%2e%2e/admin",
        "/v1/search\\other",
        "/v1/sea rch",
    ])
    func aPathThatIsNotARelativePathUnderTheBaseURLSendsNothing(path: String) async throws {
        let api = FakeAPI()
        let session = try session("https://api.example.com/prefix", api: api, allowsLocalHTTP: false)

        await #expect(throws: APIFailure.failed) {
            try await session.get(path, query: [])
        }
        #expect(api.requests.isEmpty)
    }

    @Test func aRelativePathKeepsTheBaseURLsPathPrefix() throws {
        let url = APIAddress.url(
            base: try #require(URL(string: "https://api.example.com/prefix/")),
            path: "/v1/account/passkey/registration-options",
            query: [("lang", "en")],
            allowsLocalHTTP: false
        )
        #expect(url?.absoluteString == "https://api.example.com/prefix/v1/account/passkey/registration-options?lang=en")
    }
}
