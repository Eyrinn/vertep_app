// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import APIClient
import Foundation
import Synchronization
import Testing

/// A server inside the process, for the transport's URL session. A path that starts with
/// `/redirect` answers with a redirect to another host. Every other path answers 200 with a response that allows a
/// cache to keep it for an hour and sets a cookie. It records every request it receives.
final class StubServer: URLProtocol {
    static let received = Mutex<[URLRequest]>([])

    static func requests(toHost host: String) -> [URLRequest] {
        received.withLock { $0 }.filter { $0.url?.host() == host }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.received.withLock { $0.append(request) }
        guard let url = request.url, let client else { return }
        if url.path().hasPrefix("/redirect") {
            let target = URL(string: "https://other.example.net/landing")!
            let response = HTTPURLResponse(
                url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString]
            )!
            client.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": "application/json",
            "Cache-Control": "public, max-age=3600",
            "Set-Cookie": "example=synthetic-value; Path=/; Secure",
        ])!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        client.urlProtocol(self, didLoad: Data(#"{"example":true}"#.utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// The tests share the stub server's record, so they run one at a time.
@Suite(.serialized) struct HardenedTransportTests {
    private func makeTransport(allowsLocalHTTP: Bool = false) -> HardenedTransport {
        HardenedTransport(allowsLocalHTTP: allowsLocalHTTP, protocolClasses: [StubServer.self])
    }

    @Test func aRedirectToAnotherHostIsNotFollowedAndTheRequestFails() async throws {
        let transport = makeTransport()
        let request = URLRequest(url: URL(string: "https://api.example.com/redirect")!)

        await #expect(throws: RefusedRequest.redirect) {
            try await transport.send(request)
        }
        #expect(StubServer.requests(toHost: "other.example.net").isEmpty)
    }

    @Test func aRedirectFailsTheSessionRequestAsFailed() async throws {
        // Every path under this base URL answers with a redirect, the challenge included.
        let session = APISession(
            baseURL: URL(string: "https://api.example.com/redirect")!,
            attestation: FakeAttestation(),
            keyStore: InMemoryKeyIDStore(),
            transport: makeTransport()
        )
        await #expect(throws: APIFailure.failed) {
            try await session.get("/v1/search", query: [])
        }
        #expect(StubServer.requests(toHost: "other.example.net").isEmpty)
    }

    @Test func afterAGetResponseNoURLCacheHoldsIt() async throws {
        let transport = makeTransport()
        var request = URLRequest(url: URL(string: "https://api.example.com/v1/cached")!)
        request.httpMethod = "GET"

        let (data, response) = try await transport.send(request)

        #expect(response.statusCode == 200)
        #expect(data == Data(#"{"example":true}"#.utf8))
        #expect(transport.configuration.urlCache == nil)
        #expect(URLCache.shared.cachedResponse(for: request) == nil)
    }

    @Test func aCookieIsNeitherKeptNorSent() async throws {
        let transport = makeTransport()
        let url = URL(string: "https://api.example.com/v1/cookie")!

        _ = try await transport.send(URLRequest(url: url))
        _ = try await transport.send(URLRequest(url: url))

        #expect(transport.configuration.httpCookieStorage == nil)
        #expect(HTTPCookieStorage.shared.cookies(for: url)?.isEmpty ?? true)
        let sent = StubServer.received.withLock { $0 }.filter { $0.url == url }
        #expect(sent.count == 2)
        #expect(sent.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil })
    }

    @Test(arguments: [
        "http://api.example.com/v1/search",
        "http://localhost:8080/v1/search",
        "ftp://api.example.com/v1/search",
        "https://user:password@api.example.com/v1/search",
    ])
    func aReleaseBuildSendsNothingToAnAddressThatIsNotHTTPS(address: String) async throws {
        let transport = makeTransport(allowsLocalHTTP: false)
        let url = try #require(URL(string: address))

        await #expect(throws: RefusedRequest.address) {
            try await transport.send(URLRequest(url: url))
        }
        #expect(StubServer.received.withLock { $0 }.allSatisfy { $0.url != url })
    }

    @Test func aDebugBuildSendsToLocalhostOverHTTP() async throws {
        let transport = makeTransport(allowsLocalHTTP: true)
        let (_, response) = try await transport.send(URLRequest(url: URL(string: "http://localhost:8080/v1/local")!))
        #expect(response.statusCode == 200)
    }

    @Test func aDebugBuildSendsNothingOverHTTPToAnotherHost() async throws {
        let transport = makeTransport(allowsLocalHTTP: true)
        await #expect(throws: RefusedRequest.address) {
            try await transport.send(URLRequest(url: URL(string: "http://api.example.com/v1/search")!))
        }
    }

    @Test func theAppsTransportAllowsLocalHTTPOnlyInADebugBuild() {
        #if DEBUG
        #expect(APIAddress.allowsLocalHTTP)
        #else
        #expect(!APIAddress.allowsLocalHTTP)
        #endif
    }
}
