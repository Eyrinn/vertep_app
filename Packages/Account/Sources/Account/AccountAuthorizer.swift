// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import AuthenticationServices
import Foundation

/// Asks the person to confirm with a passkey or with Apple, through the system's sheets.
/// A test supplies a fake that answers from a script.
protocol AccountAuthorizer: Sendable {
    /// Signs `challenge` with a passkey for `relyingParty` that is already on the device.
    /// Fails as `noCredential` when the device has none.
    func assertPasskey(challenge: Data, relyingParty: String) async throws(AuthorizerError) -> PasskeyAssertion

    /// Creates a new passkey for `relyingParty`.
    func registerPasskey(
        challenge: Data, relyingParty: String, userName: String, userID: Data
    ) async throws(AuthorizerError) -> PasskeyRegistration

    /// Signs in with the person's Apple ID, with `nonce` in the identity token.
    func signInWithApple(nonce: String) async throws(AuthorizerError) -> AppleCredential
}

/// Why a confirmation gave no credential.
enum AuthorizerError: Error, Sendable, Hashable {
    /// The device has no passkey for the relying party.
    case noCredential
    /// The person closed the sheet.
    case canceled
    /// The confirmation failed for another reason.
    case failed
}

struct PasskeyAssertion: Sendable, Hashable {
    var credentialID: Data
    var clientDataJSON: Data
    var authenticatorData: Data
    var signature: Data
    var userID: Data
}

struct PasskeyRegistration: Sendable, Hashable {
    var credentialID: Data
    var clientDataJSON: Data
    var attestationObject: Data
}

struct AppleCredential: Sendable, Hashable {
    var identityToken: Data
    var authorizationCode: Data
    /// Apple gives the email only the first time the person signs in to the app.
    var email: String?
}

/// The system's sheets, through `ASAuthorizationController`.
struct SystemAccountAuthorizer: AccountAuthorizer {
    /// The window the sheets show over.
    let presentationAnchor: @MainActor @Sendable () -> ASPresentationAnchor

    func assertPasskey(challenge: Data, relyingParty: String) async throws(AuthorizerError) -> PasskeyAssertion {
        let authorization = try await perform(immediate: true) {
            let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: relyingParty)
                .createCredentialAssertionRequest(challenge: challenge)
            request.userVerificationPreference = .required
            return request
        }
        guard let credential = authorization as? PasskeyAssertion else {
            throw .failed
        }
        return credential
    }

    func registerPasskey(
        challenge: Data, relyingParty: String, userName: String, userID: Data
    ) async throws(AuthorizerError) -> PasskeyRegistration {
        let authorization = try await perform(immediate: false) {
            let request = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: relyingParty)
                .createCredentialRegistrationRequest(challenge: challenge, name: userName, userID: userID)
            request.userVerificationPreference = .required
            request.attestationPreference = .none
            return request
        }
        guard let credential = authorization as? PasskeyRegistration else {
            throw .failed
        }
        return credential
    }

    func signInWithApple(nonce: String) async throws(AuthorizerError) -> AppleCredential {
        let authorization = try await perform(immediate: false) {
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.nonce = nonce
            request.requestedScopes = [.email]
            return request
        }
        guard let credential = authorization as? AppleCredential else {
            throw .failed
        }
        return credential
    }

    /// Performs one request and returns its credential as the values this package reads.
    ///
    /// With `immediate`, the sheet shows only when the device already has a credential.
    /// Without one, the system ends the request at once with `canceled` or `notInteractive`,
    /// and the result is `noCredential`. A person who closes the sheet of a credential that
    /// exists also gets `canceled`: the two cannot be told apart, and both lead to a new
    /// passkey.
    @MainActor
    private func perform(
        immediate: Bool,
        _ makeRequest: @MainActor () -> ASAuthorizationRequest
    ) async throws(AuthorizerError) -> any CredentialValues {
        let run = AuthorizationRun(anchor: presentationAnchor())
        do {
            return try await run.perform(makeRequest(), immediate: immediate)
        } catch let error as ASAuthorizationError {
            switch error.code {
            case .canceled, .notInteractive: throw immediate ? .noCredential : .canceled
            default: throw .failed
            }
        } catch {
            throw .failed
        }
    }
}

/// A credential, as the values this package reads. Each system credential gives its own.
protocol CredentialValues: Sendable {}
extension PasskeyAssertion: CredentialValues {}
extension PasskeyRegistration: CredentialValues {}
extension AppleCredential: CredentialValues {}

/// One run of `ASAuthorizationController`. It keeps the controller and itself alive until
/// the system calls back.
@MainActor
private final class AuthorizationRun: NSObject, ASAuthorizationControllerDelegate,
    ASAuthorizationControllerPresentationContextProviding {
    private let anchor: ASPresentationAnchor
    private var controller: ASAuthorizationController?
    private var continuation: CheckedContinuation<any CredentialValues, any Error>?

    init(anchor: ASPresentationAnchor) {
        self.anchor = anchor
    }

    func perform(_ request: ASAuthorizationRequest, immediate: Bool) async throws -> any CredentialValues {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            if immediate {
                controller.performRequests(options: .preferImmediatelyAvailableCredentials)
            } else {
                controller.performRequests()
            }
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        anchor
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        finish(Self.values(of: authorization.credential))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<any CredentialValues, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
        controller = nil
    }

    private static func values(of credential: any ASAuthorizationCredential) -> Result<any CredentialValues, any Error> {
        switch credential {
        case let assertion as ASAuthorizationPlatformPublicKeyCredentialAssertion:
            return .success(PasskeyAssertion(
                credentialID: assertion.credentialID,
                clientDataJSON: assertion.rawClientDataJSON,
                authenticatorData: assertion.rawAuthenticatorData,
                signature: assertion.signature,
                userID: assertion.userID
            ))
        case let registration as ASAuthorizationPlatformPublicKeyCredentialRegistration:
            guard let attestationObject = registration.rawAttestationObject else {
                return .failure(ASAuthorizationError(.failed))
            }
            return .success(PasskeyRegistration(
                credentialID: registration.credentialID,
                clientDataJSON: registration.rawClientDataJSON,
                attestationObject: attestationObject
            ))
        case let apple as ASAuthorizationAppleIDCredential:
            guard let identityToken = apple.identityToken, let authorizationCode = apple.authorizationCode else {
                return .failure(ASAuthorizationError(.failed))
            }
            return .success(AppleCredential(
                identityToken: identityToken,
                authorizationCode: authorizationCode,
                email: apple.email
            ))
        default:
            return .failure(ASAuthorizationError(.failed))
        }
    }
}
