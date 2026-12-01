// swift-tools-version: 6.0
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import PackageDescription

// CryptoCore seals folders and wraps the keys that protect them, in the format that
// docs/crypto.md describes. Its target imports CryptoKit, Foundation, Security (for the
// Keychain store) and Synchronization (for the lock of the in-memory store). All of them
// come with the SDK, so the package adds no third-party package to the dependency graph.
let package = Package(
    name: "CryptoCore",
    platforms: [
        .iOS(.v18),
        // macOS only lets `swift build` and `swift test` run the package on a Mac.
        .macOS(.v15),
    ],
    products: [
        .library(name: "CryptoCore", targets: ["CryptoCore"]),
    ],
    targets: [
        .target(name: "CryptoCore"),
        .testTarget(name: "CryptoCoreTests", dependencies: ["CryptoCore"]),
    ]
)
