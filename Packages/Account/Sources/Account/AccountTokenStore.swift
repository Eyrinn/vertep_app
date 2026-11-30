// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Security
import Synchronization

/// What the app keeps of a signed-in account between launches: the refresh token, the host
/// of the base URL that issued it, and what the Account section shows.
///
/// The access token is never stored. It lives in memory only.
struct StoredAccount: Sendable, Hashable, Codable {
    var host: String
    var refreshToken: String
    var accountID: String
    var username: String?
    var email: String?
}

/// Keeps the stored account. It is internal to this package, so that no other package can
/// read a token through it.
protocol AccountTokenStore: Sendable {
    /// The host the stored account was issued by, read without the token, or nil when
    /// nothing is stored.
    func host() -> String?
    /// The stored account, or nil when none is stored.
    func load() -> StoredAccount?
    /// Replaces the stored account in one step, so that no moment exists without a refresh
    /// token or with two. Returns false when the write failed.
    @discardableResult func save(_ account: StoredAccount) -> Bool
    func delete()
}

/// Keeps the stored account in the Keychain.
///
/// The item is readable after the first unlock since the device started, and only on this
/// device: it is not synchronized and not restored to another device from a backup. The
/// host is kept in the item's attributes, so that it can be compared without reading the
/// token.
struct KeychainAccountTokenStore: AccountTokenStore {
    private let service: String
    private let account = "account-session"

    /// `service` names the Keychain item.
    init(service: String) {
        self.service = service
    }

    func host() -> String? {
        var query = baseQuery
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let attributes = item as? [String: Any],
              let host = attributes[kSecAttrGeneric as String] as? Data else { return nil }
        return String(data: host, encoding: .utf8)
    }

    func load() -> StoredAccount? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(StoredAccount.self, from: data)
    }

    @discardableResult func save(_ stored: StoredAccount) -> Bool {
        guard let data = try? JSONEncoder().encode(stored) else { return false }
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrGeneric as String: Data(stored.host.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        // An update replaces the item in one step. Deleting it and adding it again would
        // leave a moment with no refresh token, and a crash there would lose the new one.
        let updated = SecItemUpdate(baseQuery as CFDictionary, values as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        let item = baseQuery.merging(values) { _, new in new }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }
}

/// Keeps the stored account in memory only. Tests use it.
final class InMemoryAccountTokenStore: AccountTokenStore {
    private struct State {
        var stored: StoredAccount?
        var loads = 0
        var failsToSave = false
    }

    private let state: Mutex<State>

    init(_ stored: StoredAccount? = nil) {
        state = Mutex(State(stored: stored))
    }

    /// How many times the token was read.
    var loads: Int { state.withLock { $0.loads } }

    /// The stored account, read without counting a load.
    var stored: StoredAccount? { state.withLock { $0.stored } }

    /// Makes every later save fail.
    func failSaves() {
        state.withLock { $0.failsToSave = true }
    }

    func host() -> String? {
        state.withLock { $0.stored?.host }
    }

    func load() -> StoredAccount? {
        state.withLock {
            $0.loads += 1
            return $0.stored
        }
    }

    @discardableResult func save(_ account: StoredAccount) -> Bool {
        state.withLock {
            guard !$0.failsToSave else { return false }
            $0.stored = account
            return true
        }
    }

    func delete() {
        state.withLock { $0.stored = nil }
    }
}
