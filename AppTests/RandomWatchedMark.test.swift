// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import LocalStore
import Testing
@testable import Vertep

/// The automatic watched mark of a title the person marked watched themselves while its
/// card stayed open.
@MainActor
@Suite struct RandomWatchedMarkTests {
    @Test func aTitleMarkedWatchedElsewhereWhileTheCardIsOpenGetsNoUndo() async throws {
        let store = try LocalDatabase.inMemory().folderStore
        _ = try await RandomFixtures.addMovies([1], to: store)
        let model = RandomFixtures.model(store: store, sleep: { _ in try await Task.sleep(for: .seconds(3_600)) })
        await model.reload()
        model.pick()
        let titleID = try #require(model.card?.titleID)
        // The person leaves the random screen with the card open and marks the title
        // watched in the folder.
        model.screenLeft()
        try await RandomFixtures.setWatched(titleID, in: store)

        await model.close()

        #expect(model.card == nil)
        #expect(model.pendingMark == nil)
        await model.undoMark()
        #expect(try await RandomFixtures.isWatched(titleID, in: store))
    }
}
