// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import APIClient
import Core
import Foundation
import Synchronization

/// An App Attest client that never leaves the process. It names keys `key-1`, `key-2`
/// and so on, and counts the keys it made and the keys it attested.
final class FakeAttestation: AppAttestation {
    private struct State {
        var keysMade = 0
        var attested = 0
    }

    private let state = Mutex(State())

    var keysMade: Int { state.withLock { $0.keysMade } }
    var attested: Int { state.withLock { $0.attested } }

    var isSupported: Bool { true }

    func generateKey() async throws(AppAttestationError) -> String {
        state.withLock {
            $0.keysMade += 1
            return "key-\($0.keysMade)"
        }
    }

    func attestKey(_ keyID: String, clientDataHash: Data) async throws(AppAttestationError) -> Data {
        state.withLock { $0.attested += 1 }
        return Data("attestation-of-\(keyID)".utf8)
    }

    func generateAssertion(_ keyID: String, clientDataHash: Data) async throws(AppAttestationError) -> Data {
        Data("assertion-by-\(keyID)".utf8)
    }
}

/// An API in a script: the session requests get a challenge and a session, and every other
/// path gets `{}`. It records every request it receives.
final class FakeAPI: HTTPTransport {
    private let received = Mutex<[URLRequest]>([])

    var requests: [URLRequest] { received.withLock { $0 } }

    func requests(to path: String) -> [URLRequest] {
        requests.filter { $0.url?.path() == path }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        received.withLock { $0.append(request) }
        // Requests started together reach the API together.
        await Task.yield()
        let body: String
        switch request.url?.path() {
        case "/v1/challenge":
            body = #"{"challenge":"\#(Data("challenge-1".utf8).base64EncodedString())"}"#
        case "/v1/sessions/attest", "/v1/sessions/assert":
            body = #"{"sessionToken":"token-1"}"#
        default:
            body = "{}"
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
        else { throw URLError(.badURL) }
        return (Data(body.utf8), response)
    }
}
