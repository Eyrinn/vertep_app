// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

/// The account of the person who uses the app: sign-in, sign-out, the username, the
/// deletion of the account and a blocked account.
///
/// No method gives a token to the caller. The implementation keeps the tokens and uses them
/// for the caller.
public protocol AccountService: Sendable {
    /// The state now.
    var state: AccountState { get async }

    /// The state now, then each new state. Every call gives a stream of its own.
    func states() -> AsyncStream<AccountState>

    /// Signs in with a passkey that is already on the device. When the device has no
    /// passkey for the app, creates an account with a new passkey. Both steps ask the
    /// person to confirm with Face ID.
    ///
    /// Throws `passkeyFailed` when the new passkey could not be created. The caller then
    /// offers Sign in with Apple.
    func signInWithPasskey() async throws(AccountError)

    /// Signs in with Apple. An Apple ID without an account gets a new account.
    func signInWithApple() async throws(AccountError)

    /// Ends the session on the server and deletes the tokens on the device. The app is
    /// signed out also when the server cannot be reached. Nothing else on the device
    /// changes: the personal folder stays.
    func signOut() async

    /// Sets the username, or changes it.
    func setUsername(_ username: String) async throws(UsernameError)

    /// Asks the person to confirm with a passkey or with Apple, then deletes the account on
    /// the server and the tokens on the device. Nothing else on the device changes: the
    /// personal folder stays.
    func deleteAccount() async throws(AccountError)

    /// Ends the `blocked` state after the person saw the blocked dialog. The app stays
    /// signed out.
    func acknowledgeBlocked() async
}

/// Whether the app is signed in.
public enum AccountState: Sendable, Hashable {
    case signedOut
    case signedIn(AccountProfile)
    /// The API answered that the account is blocked. The app is signed out, and the person
    /// has not seen the blocked dialog yet.
    case blocked
}

/// What the app shows of the signed-in account.
public struct AccountProfile: Sendable, Hashable {
    /// The account id. It does not change for the life of the account.
    public var id: String
    /// The username, or nil until the person sets one.
    public var username: String?
    /// The email that Apple gave when the person signed in with Apple, or nil.
    public var email: String?

    public init(id: String, username: String?, email: String?) {
        self.id = id
        self.username = username
        self.email = email
    }
}

/// Why an account operation did not complete.
public enum AccountError: Error, Sendable, Hashable {
    /// This build has no account service, or this device cannot reach it.
    case notAvailable
    /// The person closed the confirmation.
    case canceled
    /// The new passkey could not be created. Sign in with Apple is the other way.
    case passkeyFailed
    /// The service did not accept the passkey or the Apple ID.
    case rejected
    /// The account is blocked. The app is signed out.
    case blocked
    /// The app is not signed in.
    case notSignedIn
    /// The operation failed and a retry would fail the same way.
    case failed
    /// The service cannot answer now. A later attempt can succeed.
    case unavailable
}

/// Why the username did not change. The old username stays.
public enum UsernameError: Error, Sendable, Hashable {
    /// The name does not have 3 to 20 characters of `a-z`, `0-9` and `_`.
    case invalid
    /// Another account has the name, or holds it for a time.
    case taken
    /// The service keeps the name for itself.
    case reserved
    /// The service does not allow the name.
    case notAllowed
    /// The app is not signed in.
    case notSignedIn
    /// The request failed and a retry would fail the same way.
    case failed
    /// The service cannot answer now. A later attempt can succeed.
    case unavailable
}

/// The account of a build with no account service, and of previews and tests that need
/// one. It is always signed out. Sign-in fails as `AccountError.notAvailable`. A username
/// change fails as `UsernameError.notSignedIn`, and a deletion fails as
/// `AccountError.notSignedIn`. Sign-out and the acknowledgement of a block do nothing.
public struct SignedOutAccountService: AccountService {
    public init() {}

    public var state: AccountState {
        get async { .signedOut }
    }

    public func states() -> AsyncStream<AccountState> {
        AsyncStream { continuation in
            continuation.yield(.signedOut)
            continuation.finish()
        }
    }

    public func signInWithPasskey() async throws(AccountError) {
        throw .notAvailable
    }

    public func signInWithApple() async throws(AccountError) {
        throw .notAvailable
    }

    public func signOut() async {}

    public func setUsername(_ username: String) async throws(UsernameError) {
        throw .notSignedIn
    }

    public func deleteAccount() async throws(AccountError) {
        throw .notSignedIn
    }

    public func acknowledgeBlocked() async {}
}
