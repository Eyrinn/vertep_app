// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoCore
import Foundation
import Synchronization
import Testing

/// Replacing a stored key in the Keychain store, run in the app so that it uses the app's
/// Keychain. While one task replaces the account key again and again, another reads it.
/// A replacement that removed the old item before it added the new one would leave
/// moments with no key stored, and the reader would see them.
@Suite struct KeychainKeyStoreReplacementTests {
    /// Set once the writer has finished.
    private final class Finished: Sendable {
        private let flag = Mutex(false)
        func set() { flag.withLock { $0 = true } }
        var isSet: Bool { flag.withLock { $0 } }
    }

    @Test(arguments: [true, false])
    func aKeyBeingReplacedIsNeverMissing(synchronizable: Bool) async throws {
        let store = KeychainKeyStore(
            service: "app.vertep.ios.tests.\(UUID().uuidString)",
            synchronizable: synchronizable
        )
        defer { try? store.deleteAccountKey() }
        try store.saveAccountKey(AccountKey(version: 1))

        let finished = Finished()
        let writer = Task.detached {
            defer { finished.set() }
            for version in UInt32(2)...UInt32(201) {
                try store.saveAccountKey(AccountKey(version: version))
            }
        }
        let reader = Task.detached { () throws -> Int in
            var missing = 0
            while !finished.isSet {
                if try store.accountKey() == nil { missing += 1 }
            }
            return missing
        }

        try await writer.value
        let missing = try await reader.value

        #expect(missing == 0)
        #expect(try store.accountKey()?.version == 201)
    }
}
