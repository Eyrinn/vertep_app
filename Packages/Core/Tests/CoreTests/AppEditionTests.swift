// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Testing

@Suite struct AppEditionTests {
    @Test func theOpenImplementationReportsTheOpenEdition() {
        let edition: any AppEdition = OpenAppEdition()

        #expect(edition.kind == .open)
    }

    @Test func eachEditionIsNamedOpenOrPro() {
        #expect(AppEditionKind.allCases.map(\.rawValue) == ["open", "pro"])
    }
}
