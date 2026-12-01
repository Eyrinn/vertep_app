// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import os

/// What the random screen stores on this device: the chosen filters, and whether closing
/// the card marks its title watched.
///
/// Both live in `UserDefaults`. They are preferences of this device and are never synced.
struct RandomSettings: @unchecked Sendable {
    /// The key the filters are stored under, as JSON.
    static let filtersKey = "random.filters"
    /// The key of the automatic watched mark flag. A settings toggle binds to this key
    /// with `@AppStorage`, with `automaticMarkDefault` as its default.
    static let automaticMarkKey = "random.automaticWatchedMark"
    /// The automatic watched mark is on until the person turns it off.
    static let automaticMarkDefault = true

    // `UserDefaults` is documented as thread-safe, which is why this type can be Sendable.
    let defaults: UserDefaults
    private let logger = Logger(subsystem: "app.vertep.ios", category: "RandomSettings")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The stored filters, or no filter when none are stored or they cannot be read.
    var filters: PickFilters {
        get {
            guard let data = defaults.data(forKey: Self.filtersKey) else { return .none }
            do {
                return try JSONDecoder().decode(PickFilters.self, from: data)
            } catch {
                logger.error("Could not read the stored random filters: \(String(describing: error), privacy: .public)")
                return .none
            }
        }
        nonmutating set {
            do {
                defaults.set(try JSONEncoder().encode(newValue), forKey: Self.filtersKey)
            } catch {
                logger.error("Could not store the random filters: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Whether closing the card, or a long stay in the background with the card open,
    /// marks the title on the card watched.
    var marksWatchedAutomatically: Bool {
        get { defaults.object(forKey: Self.automaticMarkKey) as? Bool ?? Self.automaticMarkDefault }
        nonmutating set { defaults.set(newValue, forKey: Self.automaticMarkKey) }
    }
}
