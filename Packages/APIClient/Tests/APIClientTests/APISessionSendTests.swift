// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import APIClient
import Core
import Foundation
import Synchronization
import Testing

@Suite struct APISessionSendTests {
    let baseURL = URL(string: "https://api.example.com")!

    @Test func aRequestCarriesItsMethodBodyAndHeadersWithTheSession() async throws {
        let api = AnsweringAPI { _ in (201, #"{"created":true}"#) }
        let session = APISession(baseURL: baseURL, attestation: FakeAttestation(), keyStore: InMemoryKeyIDStore(), transport: api)

        let response = try await session.send(
            APIRequest(.put, "/v1/account/username", body: Data(#"{"username":"kino"}"#.utf8)),
            headers: ["Account-Token": "access-1"]
        )

        #expect(response == APIResponse(status: 201, body: Data(#"{"created":true}"#.utf8)))
        let sent = try #require(api.requests(to: "/v1/account/username").first)
        #expect(sent.httpMethod == "PUT")
        #expect(sent.httpBody == Data(#"{"username":"kino"}"#.utf8))
        #expect(sent.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
        #expect(sent.value(forHTTPHeaderField: "Account-Token") == "access-1")
    }

    @Test func anAnswerThatIsNotASuccessIsReturnedToTheCaller() async throws {
        let api = AnsweringAPI { _ in (409, #"{"error":{"code":"username_taken","message":"An example message."}}"#) }
        let session = APISession(baseURL: baseURL, attestation: FakeAttestation(), keyStore: InMemoryKeyIDStore(), transport: api)

        let response = try await session.send(APIRequest(.put, "/v1/account/username"))

        #expect(response.status == 409)
    }

    @Test func anExpiredSessionIsOpenedAgainAndTheRequestSentOnceMoreWithItsHeaders() async throws {
        let answers = Mutex(0)
        let api = AnsweringAPI { _ in
            let n = answers.withLock {
                $0 += 1
                return $0
            }
            return n == 1 ? (401, #"{"error":{"code":"session_expired","message":"An example message."}}"#) : (204, "")
        }
        let session = APISession(baseURL: baseURL, attestation: FakeAttestation(), keyStore: InMemoryKeyIDStore(), transport: api)

        let response = try await session.send(APIRequest(.post, "/v1/account/sign-out"), headers: ["Account-Token": "access-1"])

        #expect(response.status == 204)
        let sent = api.requests(to: "/v1/account/sign-out")
        #expect(sent.count == 2)
        #expect(sent.allSatisfy { $0.value(forHTTPHeaderField: "Account-Token") == "access-1" })
    }

    @Test(arguments: ["Authorization", "accept", "Content-Type"])
    func aHeaderTheSessionSetsCannotBeReplaced(name: String) async throws {
        let api = AnsweringAPI { _ in (200, "{}") }
        let session = APISession(baseURL: baseURL, attestation: FakeAttestation(), keyStore: InMemoryKeyIDStore(), transport: api)

        await #expect(throws: APIFailure.failed) {
            try await session.send(APIRequest(.get, "/v1/account"), headers: [name: "example"])
        }
        #expect(api.requests.isEmpty)
    }

    @Test func aPathOutsideTheBaseURLSendsNothing() async throws {
        let api = AnsweringAPI { _ in (200, "{}") }
        let session = APISession(baseURL: baseURL, attestation: FakeAttestation(), keyStore: InMemoryKeyIDStore(), transport: api)

        await #expect(throws: APIFailure.failed) {
            try await session.send(APIRequest(.post, "https://other.example.com/v1/account"))
        }
        #expect(api.requests.isEmpty)
    }
}

/// An API whose session requests open the session `token-1`, and whose every other path is
/// answered by a handler. It records every request.
private final class AnsweringAPI: HTTPTransport {
    private let answer: @Sendable (URLRequest) -> (Int, String)
    private let session = FakeAPI()
    private let received = Mutex<[URLRequest]>([])

    init(_ answer: @escaping @Sendable (URLRequest) -> (Int, String)) {
        self.answer = answer
    }

    var requests: [URLRequest] { received.withLock { $0 } }

    func requests(to path: String) -> [URLRequest] {
        requests.filter { $0.url?.path() == path }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        received.withLock { $0.append(request) }
        switch request.url?.path() {
        case "/v1/challenge", "/v1/sessions/attest", "/v1/sessions/assert":
            return try await session.send(request)
        default:
            let (status, body) = answer(request)
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
            else { throw URLError(.badURL) }
            return (Data(body.utf8), response)
        }
    }
}
