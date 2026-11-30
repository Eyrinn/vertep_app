// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// Where the API client may send a request.
///
/// A request goes only over `https`. A debug build may also send to `http://localhost`, so
/// that a developer can run the API on the same Mac. A request always names a path under
/// the configured base URL, never a URL of its own.
public enum APIAddress {
    /// Whether this build may send to `http://localhost`. Only a debug build may.
    public static var allowsLocalHTTP: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// Whether the client may send a request to `url`: an `https` URL with a host, or an
    /// `http` URL whose host is `localhost` when `allowsLocalHTTP` is true. A URL with a
    /// user or a password is refused.
    public static func isAllowed(_ url: URL, allowsLocalHTTP: Bool) -> Bool {
        guard url.user() == nil, url.password() == nil,
              let host = url.host(), !host.isEmpty else { return false }
        switch url.scheme?.lowercased() {
        case "https": return true
        case "http": return allowsLocalHTTP && host.lowercased() == "localhost"
        default: return false
        }
    }

    /// The URL of `path` under `base`, with `query`, or nil when the client may not send it.
    ///
    /// `base` has to be allowed and has no query and no fragment. `path` starts with `/`
    /// and holds only segments of ASCII letters, digits and `-._~`. A segment that is
    /// empty, `.` or `..` is refused, so the URL cannot leave the base URL's path.
    static func url(base: URL, path: String, query: [(String, String)], allowsLocalHTTP: Bool) -> URL? {
        guard isAllowed(base, allowsLocalHTTP: allowsLocalHTTP),
              base.query() == nil, base.fragment() == nil,
              isRelativePath(path),
              let url = base.appendingRawPath(path, query: query),
              url.scheme == base.scheme, url.host() == base.host(), url.port == base.port
        else { return nil }
        return url
    }

    private static let segmentCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func isRelativePath(_ path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let segments = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        return segments.allSatisfy { segment in
            !segment.isEmpty && segment != "." && segment != ".."
                && segment.allSatisfy { segmentCharacters.contains($0) }
        }
    }
}
