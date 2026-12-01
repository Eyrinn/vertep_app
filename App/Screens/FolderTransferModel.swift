// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Core
import Foundation
import Observation
import os

/// A folder file that an export wrote, while the share sheet offers it.
struct ExportedFolderFile: Identifiable, Equatable {
    let id = UUID()
    /// The file, named `vertep-folder-YYYY-MM-DD.json`.
    let url: URL
}

/// What an import of a folder file did.
struct FolderImportResult: Equatable {
    /// Tells two imports with the same counts apart, so that each one shows its own toast.
    let id = UUID()
    /// How many different titles of the file are in the folder now.
    let importedCount: Int
    /// How many items of the file the app skipped.
    let skippedCount: Int
}

/// Why an import changed nothing.
enum FolderImportFailure: Error, Equatable {
    /// The file could not be opened.
    case unreadable
    /// The file is not JSON, or not a folder file of this app.
    case otherFormat
    /// The file is a folder file of a version this app does not know.
    case unknownVersion
    /// The file is a folder file without a list of items.
    case damaged
    /// The titles could not be stored.
    case notStored

    init(_ error: FolderFileError) {
        switch error {
        case .otherFormat: self = .otherFormat
        case .unknownVersion: self = .unknownVersion
        case .damaged: self = .damaged
        }
    }
}

/// The export and import of the personal folder in the settings: the folder file that
/// export writes for the share sheet, and the merge of an imported file into the folder,
/// with its result or its error.
@MainActor
@Observable
final class FolderTransferModel {
    /// The file the share sheet offers, while it is open.
    var exportedFile: ExportedFolderFile?
    /// Whether the last export failed.
    var exportFailed = false
    /// The result of the last import, while its toast shows.
    private(set) var importResult: FolderImportResult?
    /// Why the last import changed nothing, while its error shows.
    var importFailure: FolderImportFailure?

    @ObservationIgnored private let store: any FolderStore
    @ObservationIgnored private let personalFolderName: String
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let timeZone: TimeZone
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let imported: @MainActor () async -> Void
    @ObservationIgnored private let logger = Logger(subsystem: "app.vertep.ios", category: "FolderTransferModel")

    /// - Parameters:
    ///   - personalFolderName: the name the personal folder gets if the model has to
    ///     create it.
    ///   - directory: where an export writes its file. Each export writes into a new
    ///     directory inside it.
    ///   - timeZone: the time zone of the date in the file name.
    ///   - now: the current time: the export date, and the update date of every field an
    ///     import changes.
    ///   - imported: runs after an import changed the folder, so the screens read it again.
    init(
        store: any FolderStore,
        personalFolderName: String,
        directory: URL = FileManager.default.temporaryDirectory.appending(path: "FolderExport"),
        timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        imported: @escaping @MainActor () async -> Void = {}
    ) {
        self.store = store
        self.personalFolderName = personalFolderName
        self.directory = directory
        self.timeZone = timeZone
        self.now = now
        self.imported = imported
    }

    /// Writes every title of the personal folder to a folder file, and offers the file
    /// through the share sheet.
    func export() async {
        do {
            let date = now()
            let folderID = try await personalFolderID()
            let items = try await store.items(in: folderID)
            let data = try FolderFile.encode(items, exportedAt: date)
            let exportDirectory = directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
            let url = exportDirectory.appending(path: FolderFile.fileName(exportedAt: date, timeZone: timeZone))
            try data.write(to: url, options: .atomic)
            exportedFile = ExportedFolderFile(url: url)
        } catch {
            logger.error("Could not export the folder: \(String(describing: error), privacy: .public)")
            exportFailed = true
        }
    }

    /// The share sheet closed: deletes the file it offered. The place the person shared
    /// it to keeps its own copy.
    func exportClosed(_ file: ExportedFolderFile) {
        try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
    }

    /// Imports the folder file the file picker chose.
    func importFile(at url: URL) async {
        // A file from the picker is outside the app's container and readable only inside
        // this access.
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            logger.error("Could not open the file to import: \(String(describing: error), privacy: .public)")
            importFailure = .unreadable
            return
        }
        await importFile(data)
    }

    /// Merges a folder file into the personal folder. A file the app cannot read changes
    /// nothing and shows an error; otherwise the result reports how many titles were
    /// imported and how many items were skipped.
    func importFile(_ data: Data) async {
        let contents: FolderFileContents
        do throws(FolderFileError) {
            contents = try FolderFile.decode(data)
        } catch {
            importFailure = FolderImportFailure(error)
            return
        }
        let importedCount: Int
        do {
            let folderID = try await personalFolderID()
            importedCount = try await store.merge(contents.items, into: folderID, at: now())
        } catch {
            logger.error("Could not store the imported titles: \(String(describing: error), privacy: .public)")
            importFailure = .notStored
            return
        }
        importResult = FolderImportResult(importedCount: importedCount, skippedCount: contents.skippedCount)
        await imported()
    }

    /// Hides the toast of an import result. A later import keeps its own.
    func dismissResult(_ result: FolderImportResult) {
        guard importResult == result else { return }
        importResult = nil
    }

    private func personalFolderID() async throws -> UUID {
        try await store.ensurePersonalFolder(defaultName: personalFolderName).id
    }
}
