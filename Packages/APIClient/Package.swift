// swift-tools-version: 6.0
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import PackageDescription

// APIClient holds the one App Attest session the app keeps with the API, and the transport
// every API request goes through. It uses only Apple's frameworks, so it adds no package to
// the dependency graph.
let package = Package(
    name: "APIClient",
    platforms: [
        .iOS(.v18),
        // macOS only lets `swift build` and `swift test` run the package on a Mac.
        .macOS(.v15),
    ],
    products: [
        .library(name: "APIClient", targets: ["APIClient"]),
    ],
    dependencies: [
        .package(path: "../Core"),
    ],
    targets: [
        .target(
            name: "APIClient",
            dependencies: [.product(name: "Core", package: "Core")]
        ),
        .testTarget(
            name: "APIClientTests",
            dependencies: ["APIClient", .product(name: "Core", package: "Core")]
        ),
    ]
)
