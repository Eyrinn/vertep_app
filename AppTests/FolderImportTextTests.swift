// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Testing
@testable import Vertep

/// The toast after a folder import in the app's String Catalog: the plural forms of the
/// number of imported titles in English and Ukrainian, and the number of skipped items.
@Suite struct FolderImportTextTests {
    private static let key = "Imported %lld titles, skipped %lld"

    @Test(arguments: [
        (1, 0, "Imported 1 title, skipped 0"),
        (3, 2, "Imported 3 titles, skipped 2"),
        (0, 1, "Imported 0 titles, skipped 1"),
    ])
    func english(imported: Int, skipped: Int, expected: String) throws {
        #expect(try Self.toast(language: "en", imported: imported, skipped: skipped) == expected)
    }

    /// Ukrainian has three plural forms of the noun: one for 1 and 21, one for 2 to 4 and
    /// 22 to 24, and one for 5 to 20. The test compares the forms with one another, so it
    /// holds no Ukrainian text.
    @Test func ukrainianUsesThreePluralFormsOfTheTitlesAndShowsTheSkippedCount() throws {
        func noun(_ imported: Int) throws -> String {
            let toast = try Self.toast(language: "uk", imported: imported, skipped: 7)
            let importedPart = try #require(toast.components(separatedBy: ", ").first)
            #expect(importedPart.contains(" \(imported) "))
            #expect(toast.hasSuffix(" 7"))
            return try #require(importedPart.components(separatedBy: " ").last)
        }
        let one = try noun(1)
        let few = try noun(2)
        let many = try noun(5)
        #expect(Set([one, few, many]).count == 3)
        #expect(try noun(21) == one)
        for count in [3, 4, 22, 24] { #expect(try noun(count) == few) }
        for count in [11, 12, 14, 20] { #expect(try noun(count) == many) }
    }

    /// The toast as the app's bundle formats it in one language. The tests run hosted in
    /// the app, so the main bundle is the app's.
    private static func toast(language: String, imported: Int, skipped: Int) throws -> String {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: format, locale: Locale(identifier: language), imported, skipped)
    }
}
