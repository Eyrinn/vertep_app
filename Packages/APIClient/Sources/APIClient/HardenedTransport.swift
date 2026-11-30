// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Sends the API's requests.
///
/// It uses an ephemeral `URLSession` with no URL cache, no cookie storage and no credential
/// storage, so nothing of a request or a response stays on the device. It refuses every
/// redirect: the redirect response ends the request, which fails. It sends a request only
/// to a URL that `APIAddress` allows.
public final class HardenedTransport: HTTPTransport {
    private let session: URLSession
    private let allowsLocalHTTP: Bool

    /// `allowsLocalHTTP` says whether `http://localhost` may be used. Only a debug build
    /// allows it.
    public convenience init(allowsLocalHTTP: Bool = APIAddress.allowsLocalHTTP) {
        self.init(allowsLocalHTTP: allowsLocalHTTP, protocolClasses: nil)
    }

    /// `protocolClasses`, when given, replace the protocols of the session, so that a test
    /// can answer the requests in the process.
    init(allowsLocalHTTP: Bool, protocolClasses: [AnyClass]?) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        if let protocolClasses {
            configuration.protocolClasses = protocolClasses
        }
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
        self.allowsLocalHTTP = allowsLocalHTTP
    }

    deinit {
        // A session keeps its delegate until it is invalidated.
        session.finishTasksAndInvalidate()
    }

    /// The configuration of the session, for a test to read.
    var configuration: URLSessionConfiguration { session.configuration }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, APIAddress.isAllowed(url, allowsLocalHTTP: allowsLocalHTTP) else {
            throw RefusedRequest.address
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if (300..<400).contains(http.statusCode) { throw RefusedRequest.redirect }
        return (data, http)
    }
}

/// Why the API client refused to send a request, or refused its response. The same request
/// fails the same way every time, so a caller does not retry it.
public enum RefusedRequest: Error, Sendable, Hashable {
    /// The URL is not one that `APIAddress` allows.
    case address
    /// The API answered with a redirect, which the client does not follow.
    case redirect
}

/// Refuses every redirect, so that the redirect response ends the request.
private final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
