// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoCore
import Foundation
import Security
import Testing

/// The device-only option of the Keychain store, run in the app so that it uses the app's
/// Keychain. The option holds for one device: a deleted synchronizable item is deleted on
/// every device of the Apple ID, so a device-only store never deletes one.
@Suite struct KeychainKeyStoreDeviceOnlyTests {
    private static let account = "account-key"

    /// Adds a synchronizable account key item directly, as another device's store would
    /// have written it and iCloud Keychain would have carried it here.
    private func addSynchronizableAccountKey(service: String, version: UInt32, key: Data) throws {
        var versionBytes = Data(count: 4)
        versionBytes[0] = UInt8(truncatingIfNeeded: version >> 24)
        versionBytes[1] = UInt8(truncatingIfNeeded: version >> 16)
        versionBytes[2] = UInt8(truncatingIfNeeded: version >> 8)
        versionBytes[3] = UInt8(truncatingIfNeeded: version)
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: true,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: versionBytes + key,
        ]
        let status = SecItemAdd(item as CFDictionary, nil)
        try #require(status == errSecSuccess)
    }

    /// Whether a synchronizable account key item exists for the service.
    private func synchronizableAccountKeyExists(service: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private func deleteEverything(service: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
        ]
        SecItemDelete(query as CFDictionary)
    }

    @Test func aDeviceOnlySaveKeepsTheSynchronizableKeyAndReadsItsOwn() throws {
        let service = "app.vertep.ios.tests.\(UUID().uuidString)"
        defer { deleteEverything(service: service) }
        let synced = AccountKey(version: 1)
        try addSynchronizableAccountKey(service: service, version: 1, key: synced.rawRepresentation)
        let store = KeychainKeyStore(service: service, synchronizable: false)
        let local = AccountKey(version: 2)

        try store.saveAccountKey(local)

        #expect(synchronizableAccountKeyExists(service: service))
        #expect(try store.accountKey()?.rawRepresentation == local.rawRepresentation)
        #expect(try store.accountKey()?.version == 2)
    }

    @Test func aDeviceOnlyStoreWithNoKeyOfItsOwnReadsTheSynchronizableKey() throws {
        let service = "app.vertep.ios.tests.\(UUID().uuidString)"
        defer { deleteEverything(service: service) }
        let synced = AccountKey(version: 1)
        try addSynchronizableAccountKey(service: service, version: 1, key: synced.rawRepresentation)
        let store = KeychainKeyStore(service: service, synchronizable: false)

        #expect(try store.accountKey()?.rawRepresentation == synced.rawRepresentation)
    }

    @Test func aDeviceOnlyDeleteKeepsTheSynchronizableKey() throws {
        let service = "app.vertep.ios.tests.\(UUID().uuidString)"
        defer { deleteEverything(service: service) }
        let synced = AccountKey(version: 1)
        try addSynchronizableAccountKey(service: service, version: 1, key: synced.rawRepresentation)
        let store = KeychainKeyStore(service: service, synchronizable: false)
        try store.saveAccountKey(AccountKey(version: 2))

        try store.deleteAccountKey()

        #expect(synchronizableAccountKeyExists(service: service))
    }
}
