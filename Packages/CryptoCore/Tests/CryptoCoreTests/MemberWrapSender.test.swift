// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import CryptoCore
import CryptoKit
import Foundation
import Testing

/// A member wrap opens only when it was sealed with the identity key of the sharer the
/// member expects.
@Suite struct MemberWrapSenderTests {
    private let folderID = UUID(uuidString: "6F1C2A3B-4D5E-4F60-8172-93A4B5C6D7E8")!

    @Test func aWrapSealedWithoutTheSharersIdentityKeyDoesNotOpen() throws {
        let member = Curve25519.KeyAgreement.PrivateKey()
        let sharer = Curve25519.KeyAgreement.PrivateKey()
        // Anyone who knows the member's public key can seal a folder key of its own choice
        // in HPKE base mode, with no identity key.
        var sender = try HPKE.Sender(
            recipientKey: member.publicKey,
            ciphersuite: .Curve25519_SHA256_ChachaPoly,
            info: KeyWrap.shareInfo(folderID: folderID, keyVersion: 5)
        )
        let chosenKey = FolderKey(version: 5)
        let wrapped = sender.encapsulatedKey + (try sender.seal(chosenKey.rawRepresentation))

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.openSharedFolderKey(
                wrapped, folderID: folderID, keyVersion: 5, with: member, from: sharer.publicKey
            )
        }
    }

    @Test func aWrapSealedByAnotherIdentityKeyDoesNotOpen() throws {
        let member = Curve25519.KeyAgreement.PrivateKey()
        let sharer = Curve25519.KeyAgreement.PrivateKey()
        let other = Curve25519.KeyAgreement.PrivateKey()
        let folderKey = FolderKey(version: 5)

        let wrapped = try KeyWrap.shareFolderKey(folderKey, folderID: folderID, with: member.publicKey, from: other)

        #expect(throws: CryptoCoreError.authenticationFailed) {
            try KeyWrap.openSharedFolderKey(
                wrapped, folderID: folderID, keyVersion: 5, with: member, from: sharer.publicKey
            )
        }
        let opened = try KeyWrap.openSharedFolderKey(
            wrapped, folderID: folderID, keyVersion: 5, with: member, from: other.publicKey
        )
        #expect(opened.rawRepresentation == folderKey.rawRepresentation)
    }
}
