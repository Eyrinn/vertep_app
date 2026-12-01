// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation

/// The requests and responses of `docs/account-api.md`, as they travel.
enum AccountAPI {
    /// The header that carries the access token of the signed-in account.
    static let accessTokenHeader = "Account-Token"

    // MARK: - Responses

    struct Account: Decodable {
        let id: String
        let username: String?
    }

    /// The answer to a passkey registration, a passkey sign-in, a Sign in with Apple and a
    /// refresh.
    struct SessionResponse: Decodable {
        let accessToken: String
        let accessTokenExpiresIn: Int
        let refreshToken: String
        let account: Account
    }

    struct AccountResponse: Decodable {
        let account: Account
    }

    struct RegistrationOptions: Decodable {
        let challenge: String
        let rpId: String
        let userId: String
        let userName: String
    }

    struct AssertionOptions: Decodable {
        let challenge: String
        let rpId: String
    }

    struct Nonce: Decodable {
        let nonce: String
    }

    struct StepUp: Decodable {
        let stepUpToken: String
    }

    // MARK: - Requests

    struct Registration: Encodable {
        let challenge: String
        let credentialId: String
        let clientDataJSON: String
        let attestationObject: String
    }

    /// The passkey assertion: the body of a passkey sign-in, and the `passkey` of a step-up.
    struct Assertion: Encodable {
        let challenge: String
        let credentialId: String
        let clientDataJSON: String
        let authenticatorData: String
        let signature: String
        let userHandle: String
    }

    /// The body of a Sign in with Apple, and the `apple` of a step-up.
    struct AppleSignIn: Encodable {
        let nonce: String
        let identityToken: String
        let authorizationCode: String
    }

    struct StepUpRequest: Encodable {
        let passkey: Assertion?
        let apple: AppleSignIn?

        // Both fields are always present: the one not used is `null`.
        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(passkey, forKey: .passkey)
            try container.encode(apple, forKey: .apple)
        }

        private enum CodingKeys: String, CodingKey {
            case passkey, apple
        }
    }

    struct RefreshToken: Encodable {
        let refreshToken: String
    }

    struct Username: Encodable {
        let username: String
    }

    struct StepUpToken: Encodable {
        let stepUpToken: String
    }

    static func json(_ value: some Encodable) -> Data? {
        try? JSONEncoder().encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from response: APIResponse) -> T? {
        try? JSONDecoder().decode(type, from: response.body)
    }

    // MARK: - Errors

    struct ErrorBody: Decodable {
        struct Detail: Decodable {
            let code: String
        }

        let error: Detail
    }

    /// The error codes of the contract, each with the status code it comes with.
    enum ErrorCode: String, CaseIterable {
        case invalidRequest = "invalid_request"
        case invalidChallenge = "invalid_challenge"
        case invalidUsername = "invalid_username"
        case sessionExpired = "session_expired"
        case accessTokenExpired = "access_token_expired"
        case refreshTokenInvalid = "refresh_token_invalid"
        case credentialRejected = "credential_rejected"
        case accountBlocked = "account_blocked"
        case stepUpRequired = "step_up_required"
        case lastSignInMethod = "last_sign_in_method"
        case usernameTaken = "username_taken"
        case usernameReserved = "username_reserved"
        case usernameNotAllowed = "username_not_allowed"
        case tooManyRequests = "too_many_requests"
        case unavailable

        var status: Int {
            switch self {
            case .invalidRequest, .invalidChallenge, .invalidUsername: 400
            case .sessionExpired, .accessTokenExpired, .refreshTokenInvalid, .credentialRejected: 401
            case .accountBlocked, .stepUpRequired: 403
            case .lastSignInMethod, .usernameTaken, .usernameReserved, .usernameNotAllowed: 409
            case .tooManyRequests: 429
            case .unavailable: 503
            }
        }

        /// Reads an answer that is not a success. A body that is not JSON, an unknown code,
        /// or a code with a status the contract does not give it, reads as `unavailable`.
        init(_ response: APIResponse) {
            guard let body = try? JSONDecoder().decode(ErrorBody.self, from: response.body),
                  let code = ErrorCode(rawValue: body.error.code),
                  code.status == response.status else {
                self = .unavailable
                return
            }
            self = code
        }

        /// What an account operation reports for this code when it does not act on it.
        var accountError: AccountError {
            switch self {
            case .invalidRequest, .invalidChallenge, .invalidUsername, .stepUpRequired, .lastSignInMethod,
                 .usernameTaken, .usernameReserved, .usernameNotAllowed:
                .failed
            case .credentialRejected: .rejected
            case .accountBlocked: .blocked
            case .refreshTokenInvalid: .notSignedIn
            case .sessionExpired, .accessTokenExpired, .tooManyRequests, .unavailable: .unavailable
            }
        }
    }
}

extension AccountProfile {
    init(_ account: AccountAPI.Account, email: String?) {
        self.init(id: account.id, username: account.username, email: email)
    }
}
