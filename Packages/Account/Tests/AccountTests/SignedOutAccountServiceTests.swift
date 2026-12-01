// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Testing

@Suite struct SignedOutAccountServiceTests {
    let account = SignedOutAccountService()

    @Test func itIsSignedOutAndStaysSo() async throws {
        #expect(await account.state == .signedOut)
        var states: [AccountState] = []
        for await state in account.states() {
            states.append(state)
        }
        #expect(states == [.signedOut])
    }

    @Test func everyOperationFailsWithoutAService() async throws {
        await #expect(throws: AccountError.notAvailable) { try await account.signInWithPasskey() }
        await #expect(throws: AccountError.notAvailable) { try await account.signInWithApple() }
        await #expect(throws: UsernameError.notSignedIn) { try await account.setUsername("kino") }
        await #expect(throws: AccountError.notSignedIn) { try await account.deleteAccount() }
        await account.signOut()
        #expect(await account.state == .signedOut)
    }
}
