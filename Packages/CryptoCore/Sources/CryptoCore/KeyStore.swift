// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CryptoKit
import Foundation
import Security
import Synchronization

/// Keeps the account key and the identity key on this device.
public protocol KeyStore: Sendable {
    /// The stored account key, or nil when none is stored.
    func accountKey() throws -> AccountKey?
    func saveAccountKey(_ key: AccountKey) throws
    func deleteAccountKey() throws

    /// The stored identity key, the X25519 private key that other members wrap folder keys
    /// for, or nil when none is stored.
    func identityKey() throws -> Curve25519.KeyAgreement.PrivateKey?
    func saveIdentityKey(_ key: Curve25519.KeyAgreement.PrivateKey) throws
    func deleteIdentityKey() throws
}

/// Why the Keychain store failed.
public enum KeyStoreError: Error, Equatable, Sendable {
    /// The Keychain answered with this status.
    case keychain(OSStatus)
    /// The stored item does not have the layout this store writes.
    case malformedItem
}

/// Keeps the keys in the Keychain.
///
/// Both items are readable after the first unlock since the device started, so that work
/// in the background can open folders. By default they are synchronizable: iCloud Keychain
/// carries them to the person's other devices. With `synchronizable` false they stay on
/// this device only and are not restored to another device from a backup.
///
/// The device-only choice holds for this device, not for the account. Deleting a
/// synchronizable item deletes it on every device of the Apple ID, so a device-only store
/// never deletes one: it saves and deletes only its own device-only item.
///
/// Either store can find both a device-only and a synchronizable item for one key: a
/// device-only store keeps the synchronizable item, and a default store that stopped
/// before its save deleted the device-only item leaves both. Each store then reads the
/// item whose key has the higher version, and its own kind of item when the versions are
/// equal. The identity key has no version, so a store reads its own kind of identity key
/// item first.
///
/// The identity key follows the same choice as the account key: the account key unwraps
/// the identity key's wrap, so a copy of the identity key exposes nothing that a copy of
/// the account key does not.
public struct KeychainKeyStore: KeyStore {
    private let service: String
    private let synchronizable: Bool

    static let accountKeyAccount = "account-key"
    static let identityKeyAccount = "identity-key"

    /// `service` names the Keychain items. Different values keep different keys.
    public init(service: String, synchronizable: Bool = true) {
        self.service = service
        self.synchronizable = synchronizable
    }

    public func accountKey() throws -> AccountKey? {
        guard let data = try load(account: Self.accountKeyAccount, version: Self.accountKeyVersion) else {
            return nil
        }
        guard data.count == 4 + 32 else { throw KeyStoreError.malformedItem }
        do {
            return try AccountKey(rawRepresentation: data.dropFirst(4), version: data.bigEndianUInt32(at: 0))
        } catch {
            throw KeyStoreError.malformedItem
        }
    }

    /// Stores the key version, 4 bytes most significant first, then the 32 bytes of the key.
    public func saveAccountKey(_ key: AccountKey) throws {
        try save(Data.bigEndian(key.version) + key.rawRepresentation, account: Self.accountKeyAccount)
    }

    public func deleteAccountKey() throws {
        try delete(account: Self.accountKeyAccount)
    }

    public func identityKey() throws -> Curve25519.KeyAgreement.PrivateKey? {
        guard let data = try load(account: Self.identityKeyAccount, version: { _ in nil }) else { return nil }
        do {
            return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
        } catch {
            throw KeyStoreError.malformedItem
        }
    }

    public func saveIdentityKey(_ key: Curve25519.KeyAgreement.PrivateKey) throws {
        try save(key.rawRepresentation, account: Self.identityKeyAccount)
    }

    public func deleteIdentityKey() throws {
        try delete(account: Self.identityKeyAccount)
    }

    /// The attributes the store writes with an item.
    func attributes(account: String) -> [String: Any] {
        var item = query(account: account)
        item[kSecAttrSynchronizable as String] = synchronizable
        item[kSecAttrAccessible as String] = accessibility
        return item
    }

    private var accessibility: CFString {
        synchronizable ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    }

    /// The key version of a stored account key item, or nil when the item does not have
    /// the layout this store writes.
    private static func accountKeyVersion(_ data: Data) -> UInt32? {
        data.count == 4 + 32 ? data.bigEndianUInt32(at: 0) : nil
    }

    /// Reads the item of this store's kind and the item of the other kind. When only one
    /// exists, it is the answer. When both exist, the one whose key has the higher version
    /// wins, and this store's own kind wins when the versions are equal. `version` reads
    /// the key version from an item, or gives nil when it cannot; an item with no version
    /// never wins over this store's own item.
    private func load(account: String, version: (Data) -> UInt32?) throws -> Data? {
        let own = try load(account: account, synchronizable: synchronizable)
        let other = try load(account: account, synchronizable: !synchronizable)
        guard let own else { return other }
        guard let other, let otherVersion = version(other) else { return own }
        guard let ownVersion = version(own) else { return other }
        return otherVersion > ownVersion ? other : own
    }

    private func load(account: String, synchronizable: Any) throws -> Data? {
        var query = query(account: account)
        query[kSecAttrSynchronizable as String] = synchronizable
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeyStoreError.keychain(status) }
        guard let data = item as? Data else { throw KeyStoreError.malformedItem }
        return data
    }

    /// Writes the item without a moment when no key is stored: an item this store wrote
    /// before is changed in place, and a new item is added only where there is none. An
    /// item with the other `synchronizable` choice is deleted only after the new value is
    /// stored, so a failure on the way leaves the old key readable. Only the default store
    /// deletes it: a device-only store never deletes a synchronizable item.
    private func save(_ data: Data, account: String) throws {
        var match = query(account: account)
        match[kSecAttrSynchronizable as String] = synchronizable
        let changes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessibility,
        ]
        var status = SecItemUpdate(match as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var item = attributes(account: account)
            item[kSecValueData as String] = data
            status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem {
                // Another save added the item between the two calls.
                status = SecItemUpdate(match as CFDictionary, changes as CFDictionary)
            }
        }
        guard status == errSecSuccess else { throw KeyStoreError.keychain(status) }
        if synchronizable {
            try delete(account: account, synchronizable: false)
        }
    }

    /// Deletes the item. The default store deletes it whether or not it is synchronizable.
    /// A device-only store deletes only its device-only item.
    private func delete(account: String) throws {
        try delete(account: account, synchronizable: synchronizable ? kSecAttrSynchronizableAny : false)
    }

    private func delete(account: String, synchronizable: Any) throws {
        var query = query(account: account)
        query[kSecAttrSynchronizable as String] = synchronizable
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeyStoreError.keychain(status)
        }
    }

    private func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}

/// Keeps the keys in memory only. Tests use it in place of the Keychain.
public final class InMemoryKeyStore: KeyStore {
    private struct Keys {
        var account: AccountKey?
        var identity: Curve25519.KeyAgreement.PrivateKey?
    }

    private let keys: Mutex<Keys>

    public init(accountKey: AccountKey? = nil, identityKey: Curve25519.KeyAgreement.PrivateKey? = nil) {
        keys = Mutex(Keys(account: accountKey, identity: identityKey))
    }

    public func accountKey() throws -> AccountKey? { keys.withLock { $0.account } }
    public func saveAccountKey(_ key: AccountKey) throws { keys.withLock { $0.account = key } }
    public func deleteAccountKey() throws { keys.withLock { $0.account = nil } }

    public func identityKey() throws -> Curve25519.KeyAgreement.PrivateKey? { keys.withLock { $0.identity } }
    public func saveIdentityKey(_ key: Curve25519.KeyAgreement.PrivateKey) throws { keys.withLock { $0.identity = key } }
    public func deleteIdentityKey() throws { keys.withLock { $0.identity = nil } }
}
