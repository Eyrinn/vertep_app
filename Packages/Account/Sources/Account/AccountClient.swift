// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import APIClient
import AuthenticationServices
import Core
import Foundation
import os

/// The account of an API that follows `docs/account-api.md`.
///
/// It alone keeps the account tokens. The access token lives in memory only. The refresh
/// token lives in the Keychain of this device, with the host of the base URL that issued
/// it: a refresh token stored for another host is deleted unread when the client starts.
/// No method returns a token. A caller gets a request performed.
///
/// Requests that find the access token expired share one refresh. The new refresh token is
/// written before the request that used the old one is reported done, so the old one is
/// never sent again. A refresh that the API refuses signs the app out on this device.
public actor AccountClient: AccountService, AuthorizedRequests {
    private let session: APISession
    private let host: String
    private let store: any AccountTokenStore
    private let authorizer: any AccountAuthorizer
    private let now: @Sendable () -> Date

    private var stored: StoredAccount?
    private var access: (token: String, expiresAt: Date)?
    /// The refresh being sent, which every request that needs one waits for.
    private var refreshing: Task<RefreshResult, Never>?
    /// True while a sign-out waits for the server. No refresh starts then.
    private var signingOut = false
    private var current: AccountState
    private var observers: [UUID: AsyncStream<AccountState>.Continuation] = [:]

    private let logger = Logger(subsystem: "app.vertep.ios", category: "Account")

    /// An access token is refreshed this long before it expires, so that it does not expire
    /// on its way to the API.
    private static let expiryMargin: TimeInterval = 30

    /// The client sends its requests through `session`, to the session's base URL.
    ///
    /// - Parameters:
    ///   - keychainService: Names the Keychain item that keeps the refresh token.
    ///   - presentationAnchor: The window that the passkey and Apple sheets show over.
    public init(
        session: APISession,
        keychainService: String,
        presentationAnchor: @escaping @MainActor @Sendable () -> ASPresentationAnchor
    ) {
        self.init(
            session: session,
            store: KeychainAccountTokenStore(service: keychainService),
            authorizer: SystemAccountAuthorizer(presentationAnchor: presentationAnchor)
        )
    }

    init(
        session: APISession,
        store: any AccountTokenStore,
        authorizer: any AccountAuthorizer,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.session = session
        self.store = store
        self.authorizer = authorizer
        self.now = now
        let host = session.baseURL.host()?.lowercased() ?? ""
        self.host = host
        // A refresh token that another host issued is never sent to this one.
        if let storedHost = store.host(), storedHost != host {
            store.delete()
            stored = nil
        } else {
            stored = store.load()
        }
        current = stored.map { .signedIn($0.profile) } ?? .signedOut
    }

    // MARK: - State

    public var state: AccountState {
        current
    }

    public nonisolated func states() -> AsyncStream<AccountState> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<AccountState>.makeStream()
        continuation.onTermination = { _ in
            Task { await self.removeObserver(id) }
        }
        Task { await self.addObserver(id, continuation) }
        return stream
    }

    private func addObserver(_ id: UUID, _ continuation: AsyncStream<AccountState>.Continuation) {
        observers[id] = continuation
        continuation.yield(current)
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    private func setState(_ state: AccountState) {
        current = state
        for observer in observers.values {
            observer.yield(state)
        }
    }

    public func acknowledgeBlocked() {
        if current == .blocked { setState(.signedOut) }
    }

    // MARK: - Sign-in

    /// An assertion with a passkey already on the device first. When the device has none,
    /// a new account with a new passkey. When the new passkey cannot be created, for any
    /// reason the person or the device gives, the result is `passkeyFailed`, and the caller
    /// offers Sign in with Apple.
    public func signInWithPasskey() async throws(AccountError) {
        if try await signInWithExistingPasskey() { return }
        try await registerPasskey()
    }

    /// Returns false when the device has no passkey for the service.
    private func signInWithExistingPasskey() async throws(AccountError) -> Bool {
        // The contract asks for a new challenge and one more confirmation when the API did
        // not accept the challenge.
        for attempt in 1...2 {
            let options = try await options(AccountAPI.AssertionOptions.self, "/v1/account/passkey/assertion-options")
            guard let challenge = Data(base64Encoded: options.challenge) else { throw .unavailable }
            let assertion: PasskeyAssertion
            do throws(AuthorizerError) {
                assertion = try await authorizer.assertPasskey(challenge: challenge, relyingParty: options.rpId)
            } catch {
                switch error {
                case .noCredential: return false
                case .canceled: throw .canceled
                case .failed: throw .failed
                }
            }
            let body = AccountAPI.Assertion(challenge: options.challenge, assertion)
            let response = try await sendWithSession(APIRequest(.post, "/v1/account/passkey/sign-in", body: AccountAPI.json(body)))
            if response.isSuccess {
                try adopt(response, email: nil)
                return true
            }
            let code = AccountAPI.ErrorCode(response)
            if code == .invalidChallenge, attempt == 1 { continue }
            throw signInFailure(code)
        }
        throw .failed
    }

    private func registerPasskey() async throws(AccountError) {
        // The contract asks for a new challenge and one more confirmation when the API did
        // not accept the challenge, for example after a slow confirmation of the new passkey.
        for attempt in 1...2 {
            let options = try await options(AccountAPI.RegistrationOptions.self, "/v1/account/passkey/registration-options")
            guard let challenge = Data(base64Encoded: options.challenge),
                  let userID = Data(base64Encoded: options.userId) else { throw .unavailable }
            let registration: PasskeyRegistration
            do throws(AuthorizerError) {
                registration = try await authorizer.registerPasskey(
                    challenge: challenge, relyingParty: options.rpId, userName: options.userName, userID: userID
                )
            } catch {
                throw .passkeyFailed
            }
            let body = AccountAPI.Registration(
                challenge: options.challenge,
                credentialId: registration.credentialID.base64EncodedString(),
                clientDataJSON: registration.clientDataJSON.base64EncodedString(),
                attestationObject: registration.attestationObject.base64EncodedString()
            )
            let response = try await sendWithSession(APIRequest(.post, "/v1/account/passkey/registration", body: AccountAPI.json(body)))
            if response.isSuccess {
                try adopt(response, email: nil)
                return
            }
            switch AccountAPI.ErrorCode(response) {
            case .invalidChallenge where attempt == 1: continue
            case .credentialRejected, .invalidChallenge, .invalidRequest: throw .passkeyFailed
            case let code: throw signInFailure(code)
            }
        }
        throw .passkeyFailed
    }

    public func signInWithApple() async throws(AccountError) {
        for attempt in 1...2 {
            let body = try await appleCredential()
            let response = try await sendWithSession(APIRequest(.post, "/v1/account/apple/sign-in", body: AccountAPI.json(body.request)))
            if response.isSuccess {
                try adopt(response, email: body.email)
                return
            }
            let code = AccountAPI.ErrorCode(response)
            if code == .invalidChallenge, attempt == 1 { continue }
            throw signInFailure(code)
        }
        throw .failed
    }

    /// Gets a nonce and asks the person to sign in with Apple.
    private func appleCredential() async throws(AccountError) -> (request: AccountAPI.AppleSignIn, email: String?) {
        let nonce = try await options(AccountAPI.Nonce.self, "/v1/account/apple/nonce").nonce
        let credential: AppleCredential
        do throws(AuthorizerError) {
            credential = try await authorizer.signInWithApple(nonce: nonce)
        } catch {
            throw error == .canceled ? .canceled : .failed
        }
        guard let identityToken = String(data: credential.identityToken, encoding: .utf8),
              let authorizationCode = String(data: credential.authorizationCode, encoding: .utf8) else {
            throw .failed
        }
        return (
            AccountAPI.AppleSignIn(nonce: nonce, identityToken: identityToken, authorizationCode: authorizationCode),
            credential.email
        )
    }

    /// What a sign-in reports for an error code. A blocked account also leaves the app in
    /// the `blocked` state.
    private func signInFailure(_ code: AccountAPI.ErrorCode) -> AccountError {
        if code == .accountBlocked { signOutLocally(blocked: true) }
        return code.accountError
    }

    /// Keeps the tokens of a session response and signs the app in.
    ///
    /// The refresh token is written to the Keychain first. When the write fails, the stored
    /// token is deleted, so that a later launch cannot send the refresh token this response
    /// replaced: the API would read that as a stolen token and end the new session too.
    private func adopt(_ response: APIResponse, email: String?) throws(AccountError) {
        guard let body = AccountAPI.decode(AccountAPI.SessionResponse.self, from: response) else {
            throw .unavailable
        }
        let sameAccount = stored?.accountID == body.account.id
        let account = StoredAccount(
            host: host,
            refreshToken: body.refreshToken,
            accountID: body.account.id,
            username: body.account.username,
            email: email ?? (sameAccount ? stored?.email : nil)
        )
        if !store.save(account) {
            logger.error("The refresh token could not be written to the Keychain. It is kept in memory only.")
            store.delete()
        }
        stored = account
        access = (body.accessToken, now().addingTimeInterval(TimeInterval(body.accessTokenExpiresIn)))
        setState(.signedIn(account.profile))
    }

    // MARK: - Sign-out

    public func signOut() async {
        // A refresh in flight replaces the refresh token. Sign-out sends the newest one.
        while let refreshing { _ = await refreshing.value }
        guard let stored else {
            signOutLocally(blocked: false)
            return
        }
        // From here on no refresh starts. A refresh that started while the sign-out waits
        // for the server would send the refresh token a second time, and its answer could
        // arrive after the sign-out and store a new refresh token on the device.
        signingOut = true
        defer { signingOut = false }
        // The session retries once after `session_expired`. Whatever the last answer is,
        // the tokens on the device are deleted.
        let body = AccountAPI.RefreshToken(refreshToken: stored.refreshToken)
        _ = try? await session.send(APIRequest(.post, "/v1/account/sign-out", body: AccountAPI.json(body)))
        signOutLocally(blocked: false)
    }

    /// Deletes the tokens on this device. Nothing else on the device changes.
    private func signOutLocally(blocked: Bool) {
        store.delete()
        stored = nil
        access = nil
        setState(blocked ? .blocked : .signedOut)
        logger.info("Signed out on this device.")
    }

    // MARK: - Account

    public func setUsername(_ username: String) async throws(UsernameError) {
        let response: APIResponse
        do throws(AuthorizedRequestError) {
            response = try await sendSignedIn(APIRequest(.put, "/v1/account/username", body: AccountAPI.json(AccountAPI.Username(username: username))))
        } catch {
            switch error {
            case .notSignedIn, .blocked: throw .notSignedIn
            case .failed, .refusedPath: throw .failed
            case .unavailable: throw .unavailable
            }
        }
        if response.isSuccess {
            guard let body = AccountAPI.decode(AccountAPI.AccountResponse.self, from: response) else {
                throw .unavailable
            }
            guard var account = stored, account.accountID == body.account.id else { throw .notSignedIn }
            account.username = body.account.username
            store.save(account)
            stored = account
            setState(.signedIn(account.profile))
            return
        }
        switch AccountAPI.ErrorCode(response) {
        case .invalidUsername: throw .invalid
        case .usernameTaken: throw .taken
        case .usernameReserved: throw .reserved
        case .usernameNotAllowed: throw .notAllowed
        case .invalidRequest: throw .failed
        default: throw .unavailable
        }
    }

    /// Asks for a step-up first, then deletes the account. When the API answers that the
    /// step-up token is not valid, gets a new one and sends the deletion again, once.
    public func deleteAccount() async throws(AccountError) {
        for attempt in 1...2 {
            let token = try await stepUpToken()
            let body = AccountAPI.StepUpToken(stepUpToken: token)
            let response = try await sendForAccount(APIRequest(.post, "/v1/account/delete", body: AccountAPI.json(body)))
            if response.isSuccess {
                signOutLocally(blocked: false)
                logger.info("The account was deleted.")
                return
            }
            let code = AccountAPI.ErrorCode(response)
            if code == .stepUpRequired, attempt == 1 { continue }
            throw code.accountError
        }
        throw .failed
    }

    /// Asks the person to confirm with a passkey on the device, or with Apple when the
    /// device has no passkey, and returns a step-up token.
    private func stepUpToken() async throws(AccountError) -> String {
        // The contract asks for a new challenge or nonce and one more confirmation when the
        // API did not accept the challenge, for example after a slow confirmation.
        for attempt in 1...2 {
            let body: AccountAPI.StepUpRequest
            if let assertion = try await stepUpAssertion() {
                body = AccountAPI.StepUpRequest(passkey: assertion, apple: nil)
            } else {
                body = AccountAPI.StepUpRequest(passkey: nil, apple: try await appleCredential().request)
            }
            let response = try await sendForAccount(APIRequest(.post, "/v1/account/step-up", body: AccountAPI.json(body)))
            if response.isSuccess {
                guard let stepUp = AccountAPI.decode(AccountAPI.StepUp.self, from: response) else { throw .unavailable }
                return stepUp.stepUpToken
            }
            let code = AccountAPI.ErrorCode(response)
            if code == .invalidChallenge, attempt == 1 { continue }
            throw code.accountError
        }
        throw .failed
    }

    /// A passkey assertion for a step-up, or nil when the device has no passkey.
    private func stepUpAssertion() async throws(AccountError) -> AccountAPI.Assertion? {
        let options = try await options(AccountAPI.AssertionOptions.self, "/v1/account/passkey/assertion-options")
        guard let challenge = Data(base64Encoded: options.challenge) else { throw .unavailable }
        do throws(AuthorizerError) {
            let assertion = try await authorizer.assertPasskey(challenge: challenge, relyingParty: options.rpId)
            return AccountAPI.Assertion(challenge: options.challenge, assertion)
        } catch {
            switch error {
            case .noCredential: return nil
            case .canceled: throw .canceled
            case .failed: throw .failed
            }
        }
    }

    // MARK: - Authorized requests

    /// Sends `request` of another package with the session and the access token. A request
    /// to an account path fails with `refusedPath` before anything is sent, a refresh
    /// included: some answers on those paths carry account tokens, and no other package may read
    /// one. Every other request is sent as `sendSignedIn(_:)` sends it.
    public func send(_ request: APIRequest) async throws(AuthorizedRequestError) -> APIResponse {
        guard !Self.isAccountPath(request.path) else { throw .refusedPath }
        return try await sendSignedIn(request)
    }

    /// Whether `path` is an account path: under `/v1/account/`, with the letters in any
    /// case.
    static func isAccountPath(_ path: String) -> Bool {
        path.lowercased().hasPrefix("/v1/account/")
    }

    /// Sends `request` with the session and the access token. When the access token is
    /// missing or expired, refreshes first. When the API answers that it expired, refreshes
    /// and sends the request once more. `account_blocked` signs the app out.
    private func sendSignedIn(_ request: APIRequest) async throws(AuthorizedRequestError) -> APIResponse {
        let token = try await validAccessToken()
        var response = try await send(request, accessToken: token)
        if isAccessTokenExpired(response) {
            let renewed: String
            if let access, access.token != token {
                // Another request already refreshed after this one sent its token.
                renewed = access.token
            } else {
                renewed = try Self.token(from: await refresh())
            }
            response = try await send(request, accessToken: renewed)
            if isAccessTokenExpired(response) { throw .unavailable }
        }
        if !response.isSuccess, AccountAPI.ErrorCode(response) == .accountBlocked {
            signOutLocally(blocked: true)
            throw .blocked
        }
        return response
    }

    private func send(_ request: APIRequest, accessToken: String) async throws(AuthorizedRequestError) -> APIResponse {
        do throws(APIFailure) {
            return try await session.send(request, headers: [AccountAPI.accessTokenHeader: accessToken])
        } catch {
            throw error == .failed ? .failed : .unavailable
        }
    }

    private func isAccessTokenExpired(_ response: APIResponse) -> Bool {
        !response.isSuccess && AccountAPI.ErrorCode(response) == .accessTokenExpired
    }

    /// The access token in memory when it is still valid, and otherwise a new one.
    private func validAccessToken() async throws(AuthorizedRequestError) -> String {
        if let access, access.expiresAt > now().addingTimeInterval(Self.expiryMargin) {
            return access.token
        }
        guard stored != nil else { throw .notSignedIn }
        return try Self.token(from: await refresh())
    }

    /// `sendSignedIn(_:)`, with its errors as an account operation reports them.
    private func sendForAccount(_ request: APIRequest) async throws(AccountError) -> APIResponse {
        do throws(AuthorizedRequestError) {
            return try await sendSignedIn(request)
        } catch {
            switch error {
            case .notSignedIn: throw .notSignedIn
            case .blocked: throw .blocked
            case .failed, .refusedPath: throw .failed
            case .unavailable: throw .unavailable
            }
        }
    }

    // MARK: - Refresh

    private enum RefreshResult: Sendable {
        case refreshed(accessToken: String)
        /// The API refused the refresh token. The app is signed out.
        case signedOut
        /// The account is blocked. The app is signed out.
        case blocked
        /// No new token. The tokens on the device stay.
        case failed(AuthorizedRequestError)
    }

    private static func token(from result: RefreshResult) throws(AuthorizedRequestError) -> String {
        switch result {
        case .refreshed(let token): token
        case .signedOut: throw .notSignedIn
        case .blocked: throw .blocked
        case .failed(let error): throw error
        }
    }

    /// Sends one refresh, or waits for the one being sent. During a sign-out, sends none,
    /// and the request that needed it is reported as signed out.
    private func refresh() async -> RefreshResult {
        if let refreshing { return await refreshing.value }
        if signingOut { return .signedOut }
        let task = Task { await self.sendRefresh() }
        refreshing = task
        return await task.value
    }

    private func sendRefresh() async -> RefreshResult {
        defer { refreshing = nil }
        guard let stored else { return .signedOut }
        let body = AccountAPI.RefreshToken(refreshToken: stored.refreshToken)
        let response: APIResponse
        do throws(APIFailure) {
            response = try await session.send(APIRequest(.post, "/v1/account/session/refresh", body: AccountAPI.json(body)))
        } catch {
            return .failed(error == .failed ? .failed : .unavailable)
        }
        if response.isSuccess {
            do throws(AccountError) {
                try adopt(response, email: nil)
            } catch {
                return .failed(.unavailable)
            }
            guard let access else { return .failed(.unavailable) }
            return .refreshed(accessToken: access.token)
        }
        switch AccountAPI.ErrorCode(response) {
        case .refreshTokenInvalid:
            logger.info("The API refused the refresh token.")
            signOutLocally(blocked: false)
            return .signedOut
        case .accountBlocked:
            signOutLocally(blocked: true)
            return .blocked
        case .invalidRequest:
            return .failed(.failed)
        default:
            return .failed(.unavailable)
        }
    }

    // MARK: - Requests with the session only

    /// Gets options, a challenge or a nonce, with a request that has no body.
    private func options<T: Decodable>(_ type: T.Type, _ path: String) async throws(AccountError) -> T {
        let response = try await sendWithSession(APIRequest(.post, path))
        guard response.isSuccess else { throw AccountAPI.ErrorCode(response).accountError }
        guard let body = AccountAPI.decode(type, from: response) else { throw .unavailable }
        return body
    }

    private func sendWithSession(_ request: APIRequest) async throws(AccountError) -> APIResponse {
        do throws(APIFailure) {
            return try await session.send(request)
        } catch {
            throw error == .failed ? .failed : .unavailable
        }
    }
}

extension StoredAccount {
    var profile: AccountProfile {
        AccountProfile(id: accountID, username: username, email: email)
    }
}

extension AccountAPI.Assertion {
    init(challenge: String, _ assertion: PasskeyAssertion) {
        self.init(
            challenge: challenge,
            credentialId: assertion.credentialID.base64EncodedString(),
            clientDataJSON: assertion.clientDataJSON.base64EncodedString(),
            authenticatorData: assertion.authenticatorData.base64EncodedString(),
            signature: assertion.signature.base64EncodedString(),
            userHandle: assertion.userID.base64EncodedString()
        )
    }
}
