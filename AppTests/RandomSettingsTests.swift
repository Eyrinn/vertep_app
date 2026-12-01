// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import Testing
@testable import Vertep

/// What the random screen stores on the device.
@Suite struct RandomSettingsTests {
    @Test func theAutomaticMarkIsOnByDefault() {
        let settings = RandomSettings(defaults: UserDefaults.emptyForTests())
        #expect(settings.marksWatchedAutomatically)
    }

    @Test func theAutomaticMarkKeepsTheStoredValue() {
        let defaults = UserDefaults.emptyForTests()
        RandomSettings(defaults: defaults).marksWatchedAutomatically = false
        #expect(RandomSettings(defaults: defaults).marksWatchedAutomatically == false)
        #expect(defaults.bool(forKey: RandomSettings.automaticMarkKey) == false)
    }

    @Test func noStoredFiltersIsNoFilter() {
        let settings = RandomSettings(defaults: UserDefaults.emptyForTests())
        #expect(settings.filters == .none)
    }

    @Test func theFiltersAreReadBackAsStored() {
        let defaults = UserDefaults.emptyForTests()
        var filters = PickFilters(genreIDs: [18], decades: [1990])
        filters.setType(.tv, isOn: true)
        filters.setRuntime(.episodeUpTo30)
        RandomSettings(defaults: defaults).filters = filters
        #expect(RandomSettings(defaults: defaults).filters == filters)
    }

    @Test func unreadableStoredFiltersAreNoFilter() {
        let defaults = UserDefaults.emptyForTests()
        defaults.set(Data("not json".utf8), forKey: RandomSettings.filtersKey)
        #expect(RandomSettings(defaults: defaults).filters == .none)
    }
}

extension UserDefaults {
    /// A `UserDefaults` of its own, empty, so that no test reads another's values.
    static func emptyForTests() -> UserDefaults {
        let name = "random-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
