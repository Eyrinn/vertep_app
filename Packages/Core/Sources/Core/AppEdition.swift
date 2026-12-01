// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

/// The editions the app can be built as.
public enum AppEditionKind: String, Sendable, Hashable, CaseIterable {
    /// The app built from this repository alone.
    case open
    /// The app built with the optional private module.
    case pro
}

/// Reports which edition of the app is running.
///
/// The open build uses `OpenAppEdition`. A build that includes the optional private module
/// can supply its own implementation, which reports the Pro edition.
public protocol AppEdition: Sendable {
    /// The edition of this build.
    var kind: AppEditionKind { get }
}

/// The edition of a build without the optional private module. It always reports the open
/// edition.
public struct OpenAppEdition: AppEdition {
    public init() {}

    public var kind: AppEditionKind { .open }
}
