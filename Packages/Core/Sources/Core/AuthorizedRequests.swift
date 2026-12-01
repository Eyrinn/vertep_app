// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Sends a request to the API for the signed-in account.
///
/// A package that needs the account, for example to share or to sync, gets this protocol
/// and nothing more. The implementation adds the session and the account to the request,
/// refreshes the session when it expires, and signs the app out when the account is
/// blocked. The caller never sees a token.
///
/// It refuses every account path: a path under `/v1/account/`, with the letters in any
/// case. Some answers on those paths carry account tokens, so only the account package
/// sends them. A request to an account path fails with `refusedPath`, and nothing is sent.
public protocol AuthorizedRequests: Sendable {
    /// Sends `request` for the signed-in account, and returns the answer of the API. An
    /// answer that is not a success is returned too, so that the caller reads the error
    /// codes of its own contract. Only the answers about the session and the account are
    /// handled here. A request to an account path fails with `refusedPath` before anything
    /// is sent.
    func send(_ request: APIRequest) async throws(AuthorizedRequestError) -> APIResponse
}

/// One request to the API: a method and a path under the API's base URL. It never names a
/// URL of its own, and it carries no header: the client adds the headers.
public struct APIRequest: Sendable {
    public enum Method: String, Sendable, Hashable {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
        case delete = "DELETE"
    }

    public var method: Method
    /// A path that starts with `/`, for example `/v1/account`.
    public var path: String
    public var query: [(name: String, value: String)]
    /// A JSON body, or nil for a request without a body.
    public var body: Data?

    public init(_ method: Method, _ path: String, query: [(name: String, value: String)] = [], body: Data? = nil) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
    }
}

/// The answer of the API to one request: its status code and its body.
public struct APIResponse: Sendable, Hashable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }

    /// Whether the status code is a success.
    public var isSuccess: Bool {
        (200..<300).contains(status)
    }
}

/// Why a request for the account got no answer.
public enum AuthorizedRequestError: Error, Sendable, Hashable {
    /// The app is not signed in, or the session ended and the app was signed out.
    case notSignedIn
    /// The account is blocked. The app is signed out.
    case blocked
    /// The request failed and a retry would fail the same way.
    case failed
    /// The API cannot answer now. A later request can succeed.
    case unavailable
    /// The path is an account path, which only the account package sends. Nothing was
    /// sent, and the app stays signed in.
    case refusedPath
}
