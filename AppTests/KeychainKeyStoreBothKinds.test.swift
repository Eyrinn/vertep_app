// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoCore
import Foundation
import Security
import Testing

/// The Keychain store when a device-only item and a synchronizable item both exist for the
/// account key, run in the app so that it uses the app's Keychain. Either store reads the
/// key with the higher version, and its own kind of item when the versions are equal.
@Suite struct KeychainKeyStoreBothKindsTests {
    private static let account = "account-key"

    struct Case: Sendable, CustomTestStringConvertible {
        /// Whether the store under test is the default, synchronizable store.
        var synchronizableStore: Bool
        var synchronizableVersion: UInt32
        var deviceOnlyVersion: UInt32
        /// Whether the store must read the synchronizable item.
        var readsSynchronizable: Bool

        var testDescription: String {
            "\(synchronizableStore ? "default" : "device-only") store, "
                + "synchronizable v\(synchronizableVersion), device-only v\(deviceOnlyVersion)"
        }
    }

    static let cases: [Case] = [
        Case(synchronizableStore: true, synchronizableVersion: 1, deviceOnlyVersion: 2, readsSynchronizable: false),
        Case(synchronizableStore: true, synchronizableVersion: 2, deviceOnlyVersion: 1, readsSynchronizable: true),
        Case(synchronizableStore: true, synchronizableVersion: 3, deviceOnlyVersion: 3, readsSynchronizable: true),
        Case(synchronizableStore: false, synchronizableVersion: 1, deviceOnlyVersion: 2, readsSynchronizable: false),
        Case(synchronizableStore: false, synchronizableVersion: 2, deviceOnlyVersion: 1, readsSynchronizable: true),
        Case(synchronizableStore: false, synchronizableVersion: 3, deviceOnlyVersion: 3, readsSynchronizable: false),
    ]

    /// Adds an account key item directly, of the given kind, with the layout the store writes.
    private func addAccountKey(_ key: AccountKey, service: String, synchronizable: Bool) throws {
        let version = key.version
        let versionBytes = Data([
            UInt8(truncatingIfNeeded: version >> 24),
            UInt8(truncatingIfNeeded: version >> 16),
            UInt8(truncatingIfNeeded: version >> 8),
            UInt8(truncatingIfNeeded: version),
        ])
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: synchronizable,
            kSecAttrAccessible as String: synchronizable
                ? kSecAttrAccessibleAfterFirstUnlock
                : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: versionBytes + key.rawRepresentation,
        ]
        let status = SecItemAdd(item as CFDictionary, nil)
        try #require(status == errSecSuccess)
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

    @Test(arguments: cases)
    func theStoreReadsTheHigherVersionAndItsOwnKindOnATie(_ testCase: Case) throws {
        let service = "app.vertep.ios.tests.\(UUID().uuidString)"
        defer { deleteEverything(service: service) }
        let synchronizableKey = AccountKey(version: testCase.synchronizableVersion)
        let deviceOnlyKey = AccountKey(version: testCase.deviceOnlyVersion)
        // Both orders of adding, so that the order the Keychain keeps cannot decide the result.
        if testCase.synchronizableVersion < testCase.deviceOnlyVersion {
            try addAccountKey(synchronizableKey, service: service, synchronizable: true)
            try addAccountKey(deviceOnlyKey, service: service, synchronizable: false)
        } else {
            try addAccountKey(deviceOnlyKey, service: service, synchronizable: false)
            try addAccountKey(synchronizableKey, service: service, synchronizable: true)
        }
        let store = KeychainKeyStore(service: service, synchronizable: testCase.synchronizableStore)

        let read = try #require(try store.accountKey())

        let expected = testCase.readsSynchronizable ? synchronizableKey : deviceOnlyKey
        #expect(read.rawRepresentation == expected.rawRepresentation)
        #expect(read.version == expected.version)
    }
}
