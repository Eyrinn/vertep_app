// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import Account
import APIClient
import Core
import Foundation
import Synchronization

/// An App Attest client that never leaves the process.
final class FakeAttestation: AppAttestation {
    var isSupported: Bool { true }

    func generateKey() async throws(AppAttestationError) -> String {
        "key-1"
    }

    func attestKey(_ keyID: String, clientDataHash: Data) async throws(AppAttestationError) -> Data {
        Data("attestation-of-\(keyID)".utf8)
    }

    func generateAssertion(_ keyID: String, clientDataHash: Data) async throws(AppAttestationError) -> Data {
        Data("assertion-by-\(keyID)".utf8)
    }
}

/// An account API in the process. The session requests of `docs/search-api.md` get a
/// challenge and the session token `session-1`; every other request is answered by the
/// handler. It records every request.
final class FakeAccountAPI: HTTPTransport {
    struct Response: Sendable {
        var status: Int
        var body: Data

        static func json(_ status: Int, _ text: String) -> Response {
            Response(status: status, body: Data(text.utf8))
        }

        static func error(_ status: Int, _ code: String) -> Response {
            json(status, #"{"error":{"code":"\#(code)","message":"An example message."}}"#)
        }

        static let noContent = Response(status: 204, body: Data())

        /// The session response of the contract, for the synthetic account `account-1`.
        static func session(
            access: String,
            refresh: String,
            account: String = "account-1",
            username: String? = nil,
            expiresIn: Int = 900
        ) -> Response {
            let name = username.map { #""\#($0)""# } ?? "null"
            return json(200, """
            {"accessToken":"\(access)","accessTokenExpiresIn":\(expiresIn),"refreshToken":"\(refresh)",
             "refreshTokenExpiresIn":5184000,
             "account":{"id":"\(account)","username":\(name),"createdAt":"2026-11-25T10:00:00Z"}}
            """)
        }
    }

    struct Failure: Error {}

    typealias Handler = @Sendable (URLRequest) -> Response?

    private let handler: Handler
    private let received = Mutex<[URLRequest]>([])

    /// A request the handler answers with nil fails as a request that got no response.
    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    var requests: [URLRequest] { received.withLock { $0 } }

    func requests(to path: String) -> [URLRequest] {
        requests.filter { $0.url?.path() == path }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        received.withLock { $0.append(request) }
        // Requests started together reach the API together.
        await Task.yield()
        let response: Response?
        switch request.url?.path() {
        case "/v1/challenge":
            response = .json(200, #"{"challenge":"\#(Data("challenge-1".utf8).base64EncodedString())"}"#)
        case "/v1/sessions/attest", "/v1/sessions/assert":
            response = .json(200, #"{"sessionToken":"session-1"}"#)
        default:
            response = handler(request)
        }
        guard let response, let url = request.url,
              let http = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: nil)
        else { throw Failure() }
        return (response.body, http)
    }
}

/// Synthetic answers of the account API.
enum AccountAnswers {
    static let challengeText = Data("passkey-challenge-1".utf8).base64EncodedString()
    static let userIDText = Data("user-id-1".utf8).base64EncodedString()

    static let assertionOptions = FakeAccountAPI.Response.json(
        200, #"{"challenge":"\#(challengeText)","rpId":"example.com"}"#
    )
    static let registrationOptions = FakeAccountAPI.Response.json(
        200, #"{"challenge":"\#(challengeText)","rpId":"example.com","userId":"\#(userIDText)","userName":"Vertep"}"#
    )
    static let nonce = FakeAccountAPI.Response.json(200, #"{"nonce":"nonce-1"}"#)

    static func account(username: String?) -> FakeAccountAPI.Response {
        let name = username.map { #""\#($0)""# } ?? "null"
        return .json(200, #"{"account":{"id":"account-1","username":\#(name),"createdAt":"2026-11-25T10:00:00Z"}}"#)
    }
}

/// The system sheets in a script. It counts what it was asked.
final class FakeAuthorizer: AccountAuthorizer {
    private struct State {
        var assertion: Result<PasskeyAssertion, AuthorizerError>
        var registration: Result<PasskeyRegistration, AuthorizerError>
        var apple: Result<AppleCredential, AuthorizerError>
        var assertions = 0
        var registrations = 0
        var appleSignIns = 0
        var nonces: [String] = []
    }

    static let passkey = PasskeyAssertion(
        credentialID: Data("credential-1".utf8),
        clientDataJSON: Data("client-data-1".utf8),
        authenticatorData: Data("authenticator-data-1".utf8),
        signature: Data("signature-1".utf8),
        userID: Data("user-id-1".utf8)
    )

    static let newPasskey = PasskeyRegistration(
        credentialID: Data("credential-2".utf8),
        clientDataJSON: Data("client-data-2".utf8),
        attestationObject: Data("attestation-object-2".utf8)
    )

    static let appleID = AppleCredential(
        identityToken: Data("identity-token-1".utf8),
        authorizationCode: Data("authorization-code-1".utf8),
        email: "person@example.com"
    )

    private let state: Mutex<State>

    init(
        assertion: Result<PasskeyAssertion, AuthorizerError> = .success(passkey),
        registration: Result<PasskeyRegistration, AuthorizerError> = .success(newPasskey),
        apple: Result<AppleCredential, AuthorizerError> = .success(appleID)
    ) {
        state = Mutex(State(assertion: assertion, registration: registration, apple: apple))
    }

    var assertions: Int { state.withLock { $0.assertions } }
    var registrations: Int { state.withLock { $0.registrations } }
    var appleSignIns: Int { state.withLock { $0.appleSignIns } }
    var nonces: [String] { state.withLock { $0.nonces } }

    func assertPasskey(challenge: Data, relyingParty: String) async throws(AuthorizerError) -> PasskeyAssertion {
        try state.withLock {
            $0.assertions += 1
            return $0.assertion
        }.get()
    }

    func registerPasskey(
        challenge: Data, relyingParty: String, userName: String, userID: Data
    ) async throws(AuthorizerError) -> PasskeyRegistration {
        try state.withLock {
            $0.registrations += 1
            return $0.registration
        }.get()
    }

    func signInWithApple(nonce: String) async throws(AuthorizerError) -> AppleCredential {
        try state.withLock {
            $0.appleSignIns += 1
            $0.nonces.append(nonce)
            return $0.apple
        }.get()
    }
}

/// A clock a test moves by hand.
final class FakeClock: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 1_800_000_000))

    var now: Date { date.withLock { $0 } }

    func advance(by seconds: TimeInterval) {
        date.withLock { $0.addTimeInterval(seconds) }
    }
}

/// A counter that requests started together can share.
final class Counter: Sendable {
    private let value = Mutex(0)

    var count: Int { value.withLock { $0 } }

    /// Adds one and returns the new count.
    @discardableResult func increment() -> Int {
        value.withLock {
            $0 += 1
            return $0
        }
    }
}

extension URLRequest {
    /// The JSON body as a dictionary.
    var json: [String: Any]? {
        httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

/// The synthetic account the tests start signed in to.
let signedInAccount = StoredAccount(
    host: "api.example.com", refreshToken: "refresh-1", accountID: "account-1", username: "kino", email: nil
)

let baseURL = URL(string: "https://api.example.com")!

func makeClient(
    api: FakeAccountAPI,
    store: InMemoryAccountTokenStore = InMemoryAccountTokenStore(),
    authorizer: FakeAuthorizer = FakeAuthorizer(),
    clock: FakeClock = FakeClock()
) -> AccountClient {
    let session = APISession(
        baseURL: baseURL, attestation: FakeAttestation(), keyStore: InMemoryKeyIDStore(), transport: api
    )
    return AccountClient(session: session, store: store, authorizer: authorizer, now: { clock.now })
}

/// The App Attest client of a device that cannot attest keys, such as the Simulator.
final class UnsupportedAttestation: AppAttestation {
    var isSupported: Bool { false }

    func generateKey() async throws(AppAttestationError) -> String {
        throw .unsupported
    }

    func attestKey(_ keyID: String, clientDataHash: Data) async throws(AppAttestationError) -> Data {
        throw .unsupported
    }

    func generateAssertion(_ keyID: String, clientDataHash: Data) async throws(AppAttestationError) -> Data {
        throw .unsupported
    }
}

enum APISessionWithoutAttestation {
    /// A session on a device that cannot attest a key, so it can open no session.
    static func make(api: FakeAccountAPI) -> APISession {
        APISession(baseURL: baseURL, attestation: UnsupportedAttestation(), keyStore: InMemoryKeyIDStore(), transport: api)
    }
}
