// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import CryptoKit
import Foundation

/// The App Attest session with an API that follows `docs/search-api.md`. The app keeps one
/// per installation, and every API request that needs a session gets it here: the title
/// search and the title details share it, and so do the requests added later.
///
/// No caller gets the session token. A caller gets a request performed.
///
/// The API answers a request only for a session, and opens a session only for an App
/// Attest key. The key id is kept in `keyStore`. The session token is kept in memory only,
/// so a new launch opens a new session with the stored key.
///
/// Each kind of failure is retried at most once per request: an expired session, a
/// challenge the API did not accept, and a stored key the API rejected or the device
/// lost. The session a request opens again after an expired session gets only the retries
/// that the first session left. A request that waits for a session another request is
/// opening counts the retries that opening used as its own. One request therefore sends a
/// bounded number of requests.
public actor APISession {
    /// The URL every request goes under.
    public nonisolated let baseURL: URL
    private let attestation: any AppAttestation
    private let keyStore: any KeyIDStore
    private let transport: any HTTPTransport
    private let allowsLocalHTTP: Bool

    private var sessionToken: String?
    /// The session being opened, which every request that needs a session waits for, so
    /// that requests started together open one session.
    private var opening: Task<OpenedSession, any Error>?

    /// The retries that one request can still make. The contract allows each kind once.
    private struct Retries: Sendable {
        /// A new challenge after the API did not accept one.
        var newChallenge = true
        /// A new key after the API rejected the stored key or the device lost it.
        var newKey = true

        /// The retries that are left when `other` is also left: a retry that either of
        /// them used is used.
        func intersection(_ other: Retries) -> Retries {
            Retries(newChallenge: newChallenge && other.newChallenge, newKey: newKey && other.newKey)
        }
    }

    /// A session that was opened, and the retries left to the request that opened it.
    private struct OpenedSession: Sendable {
        var token: String
        var retries: Retries
    }

    /// The session sends every request to a path under `baseURL`. When `APIAddress` does
    /// not allow `baseURL`, every request fails as `failed` and the session sends nothing.
    ///
    /// - Parameter allowsLocalHTTP: Whether `baseURL` may be `http://localhost`. Only a
    ///   debug build allows it.
    public init(
        baseURL: URL,
        attestation: any AppAttestation,
        keyStore: any KeyIDStore,
        transport: any HTTPTransport = HardenedTransport(),
        allowsLocalHTTP: Bool = APIAddress.allowsLocalHTTP
    ) {
        self.baseURL = baseURL
        self.attestation = attestation
        self.keyStore = keyStore
        self.transport = transport
        self.allowsLocalHTTP = allowsLocalHTTP
    }

    /// Sends `GET <path>?<query>` with the session token, and returns the body of the
    /// success. When the API answers that the session expired, opens a new session and
    /// sends the request once more.
    ///
    /// A path that is not a relative path under the base URL fails as `failed` before the
    /// session sends anything, a session request included.
    public func get(_ path: String, query: [(String, String)]) async throws(APIFailure) -> Data {
        let response = try await send(APIRequest(.get, path, query: query.map { (name: $0.0, value: $0.1) }))
        if response.isSuccess { return response.body }
        throw SessionAPI.ErrorCode(status: response.status, body: response.body).failure
    }

    /// Sends `request` with the session token and with `headers`, and returns the answer of
    /// the API, a success or not. When the API answers that the session expired, opens a
    /// new session and sends the request once more; when the API answers so again, fails
    /// as `unavailable`.
    ///
    /// `headers` cannot replace a header the session sets: `Authorization`, `Accept` and
    /// `Content-Type`. A request that tries to fails as `failed` before anything is sent,
    /// and so does a path that is not a relative path under the base URL.
    public func send(_ request: APIRequest, headers: [String: String] = [:]) async throws(APIFailure) -> APIResponse {
        let reserved: Set<String> = ["authorization", "accept", "content-type"]
        guard headers.keys.allSatisfy({ !reserved.contains($0.lowercased()) }) else { throw .failed }
        let query = request.query.map { ($0.name, $0.value) }
        _ = try url(request.path, query: query)
        var retries = Retries()
        let token = try await session(&retries)
        if let response = try await send(request, headers: headers, token: token) {
            return response
        }
        // The API no longer knows the session. Open a new one and send the request once
        // more. The new session gets only the retries that the first one left.
        discard(token)
        let renewed = try await session(&retries)
        if let response = try await send(request, headers: headers, token: renewed) {
            return response
        }
        discard(renewed)
        throw .unavailable
    }

    /// Returns nil when the API answers that the session expired.
    private func send(_ request: APIRequest, headers: [String: String], token: String) async throws(APIFailure) -> APIResponse? {
        var urlRequest = URLRequest(url: try url(request.path, query: request.query.map { ($0.name, $0.value) }))
        urlRequest.httpMethod = request.method.rawValue
        for (name, value) in headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        if let body = request.body {
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.httpBody = body
        }
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let response = try await sendRaw(urlRequest)
        if response.status == SessionAPI.ErrorCode.sessionExpired.status,
           SessionAPI.ErrorCode(status: response.status, body: response.body) == .sessionExpired {
            return nil
        }
        return response
    }

    // MARK: - Session

    /// Returns the current session, or opens one with the retries this request has left.
    /// The retries that the opening used are removed from `retries`.
    private func session(_ retries: inout Retries) async throws(APIFailure) -> String {
        if let sessionToken { return sessionToken }
        let task: Task<OpenedSession, any Error>
        if let opening {
            task = opening
        } else {
            let allowed = retries
            task = Task { try await self.openAndKeepSession(allowed) }
            opening = task
        }
        do {
            let opened = try await task.value
            retries = retries.intersection(opened.retries)
            return opened.token
        } catch let error as APIFailure {
            throw error
        } catch {
            throw .unavailable
        }
    }

    private func discard(_ token: String) {
        if sessionToken == token { sessionToken = nil }
    }

    private func openAndKeepSession(_ allowed: Retries) async throws(APIFailure) -> OpenedSession {
        defer { opening = nil }
        var retries = allowed
        let token = try await openSession(&retries)
        sessionToken = token
        return OpenedSession(token: token, retries: retries)
    }

    /// Opens a session with the stored key. When there is none, attests a new key and
    /// opens a session with that. When the API rejects the stored key, or the device no
    /// longer has it, does the same if `retries` still allows a new key, and otherwise
    /// fails.
    private func openSession(_ retries: inout Retries) async throws(APIFailure) -> String {
        if let keyID = keyStore.load() {
            if let token = try await openSession(keyID: keyID, attestingKey: false, retries: &retries) {
                return token
            }
            keyStore.delete()
            // This request already replaced a key, and the API rejected the new one too.
            guard retries.newKey else { throw .failed }
            retries.newKey = false
        }
        let keyID: String
        do {
            keyID = try await attestation.generateKey()
        } catch {
            throw .unavailable
        }
        keyStore.save(keyID)
        if let token = try await openSession(keyID: keyID, attestingKey: true, retries: &retries) {
            return token
        }
        // The API rejected a key it has just seen attested. A retry would only repeat it.
        keyStore.delete()
        throw .failed
    }

    /// Attests the key, or signs an assertion with it, and opens a session. Returns nil
    /// when the API rejects the key or the device reports the key as invalid. Gets a new
    /// challenge once when the API does not accept one and `retries` still allows it.
    private func openSession(
        keyID: String,
        attestingKey: Bool,
        retries: inout Retries
    ) async throws(APIFailure) -> String? {
        while true {
            let challenge = try await challenge()
            let clientDataHash = Data(SHA256.hash(data: challenge.bytes))
            let proof: Data
            do {
                proof = attestingKey
                    ? try await attestation.attestKey(keyID, clientDataHash: clientDataHash)
                    : try await attestation.generateAssertion(keyID, clientDataHash: clientDataHash)
            } catch {
                if error == .invalidKey { return nil }
                throw .unavailable
            }

            let body: any Encodable = attestingKey
                ? SessionAPI.AttestRequest(keyId: keyID, challenge: challenge.text, attestation: proof.base64EncodedString())
                : SessionAPI.AssertRequest(keyId: keyID, challenge: challenge.text, assertion: proof.base64EncodedString())
            var request = URLRequest(url: try url(attestingKey ? "/v1/sessions/attest" : "/v1/sessions/assert"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(body)

            switch try await send(request) {
            case .success(let data):
                guard let session = try? JSONDecoder().decode(SessionAPI.Session.self, from: data) else {
                    throw .unavailable
                }
                return session.sessionToken
            case .failure(.keyRejected):
                return nil
            case .failure(.invalidChallenge) where retries.newChallenge:
                retries.newChallenge = false
                continue
            case .failure(let code):
                throw code.failure
            }
        }
    }

    /// Gets a new challenge: its text as the API sent it, and its bytes.
    private func challenge() async throws(APIFailure) -> (text: String, bytes: Data) {
        var request = URLRequest(url: try url("/v1/challenge"))
        request.httpMethod = "POST"
        switch try await send(request) {
        case .success(let data):
            guard let body = try? JSONDecoder().decode(SessionAPI.Challenge.self, from: data),
                  let bytes = Data(base64Encoded: body.challenge) else {
                throw .unavailable
            }
            return (body.challenge, bytes)
        case .failure(let code):
            throw code.failure
        }
    }

    // MARK: - HTTP

    /// The URL of `path` under the base URL. A base URL that `APIAddress` does not allow,
    /// or a path that is not a relative path under it, fails before anything is sent.
    private func url(_ path: String, query: [(String, String)] = []) throws(APIFailure) -> URL {
        guard let url = APIAddress.url(base: baseURL, path: path, query: query, allowsLocalHTTP: allowsLocalHTTP) else {
            throw .failed
        }
        return url
    }

    /// Sends a request. A response that is not a success is read as an error code of the
    /// contract. A request the transport refused is reported as `failed`, and a request that
    /// gets no response as `unavailable`.
    private func send(_ request: URLRequest) async throws(APIFailure) -> Result<Data, SessionAPI.ErrorCode> {
        let response = try await sendRaw(request)
        if response.isSuccess { return .success(response.body) }
        return .failure(SessionAPI.ErrorCode(status: response.status, body: response.body))
    }

    /// Sends a request and returns the answer as it came. A request the transport refused
    /// is reported as `failed`, and a request that gets no response as `unavailable`.
    private func sendRaw(_ request: URLRequest) async throws(APIFailure) -> APIResponse {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch is RefusedRequest {
            throw .failed
        } catch {
            throw .unavailable
        }
        return APIResponse(status: response.statusCode, body: data)
    }
}

/// Why a request to the API gave no answer. Each client reports it in its own error type.
public enum APIFailure: Error, Sendable, Hashable {
    /// The request failed and a retry would fail the same way.
    case failed
    /// The API cannot answer now. A later request can succeed.
    case unavailable
}
