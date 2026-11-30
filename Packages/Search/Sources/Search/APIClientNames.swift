// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The App Attest session, the key id store, the App Attest client of a device and the HTTP
// transport moved from this package to APIClient. A file that imports Search still finds
// them under the names it used before, so the code and the tests that use them compile
// unchanged.
@_exported import APIClient
import Core

/// The session that a proxy search and the title details are given. It is the API
/// client's session, which every API request of the app shares.
public typealias ProxySession = APISession

extension APIFailure {
    /// The failure as a title search reports it.
    var searchError: TitleSearchError {
        switch self {
        case .failed: .failed
        case .unavailable: .unavailable
        }
    }

    /// The failure as a title details request reports it.
    var detailsError: TitleDetailsError {
        switch self {
        case .failed: .failed
        case .unavailable: .unavailable
        }
    }
}
