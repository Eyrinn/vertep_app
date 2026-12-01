// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import CryptoCore
import CryptoKit
import Foundation
import Security
import Testing

/// The Keychain store itself is tested in the app's hosted tests (`AppTests`), where the
/// Keychain is available. These tests cover the in-memory store and the attributes the
/// Keychain store writes.
@Suite struct KeyStoreTests {
    @Test func theInMemoryStoreKeepsBothKeys() throws {
        let store = InMemoryKeyStore()
        let accountKey = AccountKey(version: 4)
        let identityKey = Curve25519.KeyAgreement.PrivateKey()

        #expect(try store.accountKey() == nil)
        #expect(try store.identityKey() == nil)

        try store.saveAccountKey(accountKey)
        try store.saveIdentityKey(identityKey)

        #expect(try store.accountKey()?.rawRepresentation == accountKey.rawRepresentation)
        #expect(try store.accountKey()?.version == 4)
        #expect(try store.identityKey()?.rawRepresentation == identityKey.rawRepresentation)

        try store.deleteAccountKey()
        try store.deleteIdentityKey()

        #expect(try store.accountKey() == nil)
        #expect(try store.identityKey() == nil)
    }

    @Test func theKeychainStoreIsSynchronizableAfterFirstUnlockByDefault() {
        let attributes = KeychainKeyStore(service: "app.vertep.tests").attributes(account: "account-key")

        #expect(attributes[kSecAttrSynchronizable as String] as? Bool == true)
        #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleAfterFirstUnlock as String)
    }

    @Test func theDeviceOnlyOptionKeepsTheKeyOnThisDevice() {
        let attributes = KeychainKeyStore(service: "app.vertep.tests", synchronizable: false)
            .attributes(account: "account-key")

        #expect(attributes[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(attributes[kSecAttrAccessible as String] as? String
            == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }
}
