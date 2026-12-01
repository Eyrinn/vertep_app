// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import CryptoCore
import CryptoKit
import Foundation
import Testing

@Suite struct KeyWrapTests {
    private let folderID = UUID(uuidString: "6F1C2A3B-4D5E-4F60-8172-93A4B5C6D7E8")!
    private let otherFolderID = UUID(uuidString: "0A1B2C3D-4E5F-4061-8273-A4B5C6D7E8F9")!

    // MARK: - Folder key by account key

    @Test func aFolderKeyUnwrapsWithTheAccountKey() throws {
        let accountKey = AccountKey(version: 1)
        let folderKey = FolderKey(version: 3)

        let wrapped = try KeyWrap.wrapFolderKey(folderKey, folderID: folderID, with: accountKey)
        let unwrapped = try KeyWrap.unwrapFolderKey(wrapped, folderID: folderID, keyVersion: 3, with: accountKey)

        #expect(wrapped.count == 60)
        #expect(unwrapped.rawRepresentation == folderKey.rawRepresentation)
        #expect(unwrapped.version == 3)
    }

    @Test func aFolderKeyWrapIsBoundToItsFolderAndVersion() throws {
        let accountKey = AccountKey(version: 1)
        let wrapped = try KeyWrap.wrapFolderKey(FolderKey(version: 3), folderID: folderID, with: accountKey)

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapFolderKey(wrapped, folderID: otherFolderID, keyVersion: 3, with: accountKey)
        }
        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapFolderKey(wrapped, folderID: folderID, keyVersion: 4, with: accountKey)
        }
        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapFolderKey(wrapped, folderID: folderID, keyVersion: 3, with: AccountKey(version: 1))
        }
    }

    // MARK: - Identity key by account key

    @Test func anIdentityKeyUnwrapsWithTheAccountKey() throws {
        let accountKey = AccountKey(version: 1)
        let identityKey = Curve25519.KeyAgreement.PrivateKey()

        let wrapped = try KeyWrap.wrapIdentityKey(identityKey, with: accountKey)
        let unwrapped = try KeyWrap.unwrapIdentityKey(wrapped, with: accountKey)

        #expect(wrapped.count == 60)
        #expect(unwrapped.rawRepresentation == identityKey.rawRepresentation)
        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapIdentityKey(wrapped, with: AccountKey(version: 1))
        }
    }

    // MARK: - Domain separation

    @Test func aFolderKeyWrapDoesNotOpenAsAnIdentityKeyWrap() throws {
        let accountKey = AccountKey(version: 1)
        let wrapped = try KeyWrap.wrapFolderKey(FolderKey(version: 1), folderID: folderID, with: accountKey)

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapIdentityKey(wrapped, with: accountKey)
        }
    }

    @Test func anIdentityKeyWrapDoesNotOpenAsAFolderKeyWrap() throws {
        let accountKey = AccountKey(version: 1)
        let wrapped = try KeyWrap.wrapIdentityKey(Curve25519.KeyAgreement.PrivateKey(), with: accountKey)

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapFolderKey(wrapped, folderID: folderID, keyVersion: 1, with: accountKey)
        }
    }

    @Test func aRecoveryWrapDoesNotOpenAsAnotherKind() throws {
        // The account key is the recovery wrap key itself, so only the domain separates them.
        let recoveryKey = RecoveryKey()
        let wrapKey = try AccountKey(rawRepresentation: KeyWrap.recoveryWrapKey(recoveryKey), version: 1)
        let wrapped = try KeyWrap.wrapAccountKey(AccountKey(version: 1), with: recoveryKey)

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapIdentityKey(wrapped, with: wrapKey)
        }
        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapFolderKey(wrapped, folderID: folderID, keyVersion: 1, with: wrapKey)
        }
    }

    @Test func theDomainsAreDistinct() {
        let domains = [
            FolderEnvelope.domain, KeyWrap.folderKeyDomain, KeyWrap.identityKeyDomain,
            KeyWrap.accountKeyDomain, KeyWrap.folderKeyShareDomain,
        ]
        #expect(Set(domains).count == domains.count)
    }

    @Test func aWrapOfTheWrongLengthIsMalformed() throws {
        let accountKey = AccountKey(version: 1)
        let wrapped = try KeyWrap.wrapIdentityKey(Curve25519.KeyAgreement.PrivateKey(), with: accountKey)

        #expect(throws: CryptoCoreError.malformed) {
            try KeyWrap.unwrapIdentityKey(wrapped.dropLast(), with: accountKey)
        }
    }

    // MARK: - Account key by recovery key

    @Test func anAccountKeyUnwrapsWithTheRecoveryKey() throws {
        let recoveryKey = RecoveryKey()
        let accountKey = AccountKey(version: 2)

        let wrapped = try KeyWrap.wrapAccountKey(accountKey, with: recoveryKey)
        let unwrapped = try KeyWrap.unwrapAccountKey(wrapped, version: 2, with: recoveryKey)

        #expect(wrapped.count == 60)
        #expect(unwrapped.rawRepresentation == accountKey.rawRepresentation)
        #expect(unwrapped.version == 2)
    }

    @Test func aRecoveryKeyTypedInLowerCaseWithoutDashesAndWithOForZeroUnwrapsTheAccountKey() throws {
        let recoveryKey = try recoveryKeyWithZeroAndOne()
        let accountKey = AccountKey(version: 1)
        let wrapped = try KeyWrap.wrapAccountKey(accountKey, with: recoveryKey)
        let typed = recoveryKey.text
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "0", with: "O")
            .lowercased()

        let unwrapped = try KeyWrap.unwrapAccountKey(wrapped, version: 1, with: RecoveryKey(text: typed))

        #expect(typed.contains("o"))
        #expect(unwrapped.rawRepresentation == accountKey.rawRepresentation)
    }

    @Test func anAccountKeyWrapIsBoundToItsVersionAndRecoveryKey() throws {
        let recoveryKey = RecoveryKey()
        let wrapped = try KeyWrap.wrapAccountKey(AccountKey(version: 2), with: recoveryKey)

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapAccountKey(wrapped, version: 3, with: recoveryKey)
        }
        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.unwrapAccountKey(wrapped, version: 2, with: RecoveryKey())
        }
    }

    // MARK: - Folder key for a member

    private let sharer = Curve25519.KeyAgreement.PrivateKey()

    @Test func aSharedFolderKeyUnwrapsOnlyWithTheMembersPrivateKey() throws {
        let member = Curve25519.KeyAgreement.PrivateKey()
        let stranger = Curve25519.KeyAgreement.PrivateKey()
        let folderKey = FolderKey(version: 5)

        let wrapped = try KeyWrap.shareFolderKey(folderKey, folderID: folderID, with: member.publicKey, from: sharer)

        #expect(wrapped.count == 80)
        let unwrapped = try KeyWrap.openSharedFolderKey(wrapped, folderID: folderID, keyVersion: 5, with: member, from: sharer.publicKey)
        #expect(unwrapped.rawRepresentation == folderKey.rawRepresentation)
        #expect(unwrapped.version == 5)
        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.openSharedFolderKey(wrapped, folderID: folderID, keyVersion: 5, with: stranger, from: sharer.publicKey)
        }
    }

    @Test func aSharedFolderKeyIsBoundToItsFolderAndVersion() throws {
        let member = Curve25519.KeyAgreement.PrivateKey()
        let wrapped = try KeyWrap.shareFolderKey(FolderKey(version: 5), folderID: folderID, with: member.publicKey, from: sharer)

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.openSharedFolderKey(wrapped, folderID: otherFolderID, keyVersion: 5, with: member, from: sharer.publicKey)
        }
        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.openSharedFolderKey(wrapped, folderID: folderID, keyVersion: 6, with: member, from: sharer.publicKey)
        }
    }

    @Test func aChangedByteInASharedFolderKeyMakesOpeningFail() throws {
        let member = Curve25519.KeyAgreement.PrivateKey()
        let wrapped = try KeyWrap.shareFolderKey(FolderKey(version: 5), folderID: folderID, with: member.publicKey, from: sharer)

        for index in [0, 31, 32, 63, 79] {
            var changed = wrapped
            changed[index] ^= 0x01
            #expect(throws: CryptoCoreError.authenticationFailed) {
                try KeyWrap.openSharedFolderKey(changed, folderID: folderID, keyVersion: 5, with: member, from: sharer.publicKey)
            }
        }
    }
}
