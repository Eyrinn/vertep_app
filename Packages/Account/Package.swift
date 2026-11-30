// swift-tools-version: 6.0
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import PackageDescription

// Account implements the account that Core declares: sign-in with a passkey or with Apple,
// the session and its refresh, sign-out, the username, the deletion and a blocked account.
// It alone keeps the account tokens. It sends its requests through the App Attest session
// of the APIClient package, and uses only Apple's frameworks and the app's own packages,
// so it adds no package to the dependency graph.
let package = Package(
    name: "Account",
    platforms: [
        .iOS(.v18),
        // macOS only lets `swift build` and `swift test` run the package on a Mac.
        .macOS(.v15),
    ],
    products: [
        .library(name: "Account", targets: ["Account"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../APIClient"),
    ],
    targets: [
        .target(
            name: "Account",
            dependencies: [
                .product(name: "Core", package: "Core"),
                .product(name: "APIClient", package: "APIClient"),
            ]
        ),
        .testTarget(
            name: "AccountTests",
            dependencies: [
                "Account",
                .product(name: "Core", package: "Core"),
                .product(name: "APIClient", package: "APIClient"),
            ]
        ),
    ]
)
