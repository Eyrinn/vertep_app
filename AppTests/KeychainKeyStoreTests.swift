// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoCore
import CryptoKit
import Foundation
import Testing

/// The Keychain store, run in the app so that it uses the app's Keychain. Each test uses a
/// service of its own and deletes its items, so the tests leave nothing behind.
@Suite struct KeychainKeyStoreTests {
    private func store(synchronizable: Bool) -> KeychainKeyStore {
        KeychainKeyStore(service: "app.vertep.ios.tests.\(UUID().uuidString)", synchronizable: synchronizable)
    }

    @Test(arguments: [true, false])
    func theAccountKeyReadsBackUnchanged(synchronizable: Bool) throws {
        let store = store(synchronizable: synchronizable)
        defer { try? store.deleteAccountKey() }
        let accountKey = AccountKey(version: 3)

        #expect(try store.accountKey() == nil)
        try store.saveAccountKey(accountKey)

        let read = try #require(try store.accountKey())
        #expect(read.rawRepresentation == accountKey.rawRepresentation)
        #expect(read.version == 3)
    }

    @Test(arguments: [true, false])
    func theIdentityKeyReadsBackUnchanged(synchronizable: Bool) throws {
        let store = store(synchronizable: synchronizable)
        defer { try? store.deleteIdentityKey() }
        let identity = Curve25519.KeyAgreement.PrivateKey()

        try store.saveIdentityKey(identity)

        #expect(try store.identityKey()?.rawRepresentation == identity.rawRepresentation)
    }

    @Test func savingAgainReplacesTheKey() throws {
        let store = store(synchronizable: true)
        defer { try? store.deleteAccountKey() }
        let newer = AccountKey(version: 2)

        try store.saveAccountKey(AccountKey(version: 1))
        try store.saveAccountKey(newer)

        #expect(try store.accountKey()?.rawRepresentation == newer.rawRepresentation)
        #expect(try store.accountKey()?.version == 2)
    }

    @Test func aDeletedKeyIsGone() throws {
        let store = store(synchronizable: true)

        try store.saveAccountKey(AccountKey(version: 1))
        try store.saveIdentityKey(Curve25519.KeyAgreement.PrivateKey())
        try store.deleteAccountKey()
        try store.deleteIdentityKey()

        #expect(try store.accountKey() == nil)
        #expect(try store.identityKey() == nil)
    }
}
