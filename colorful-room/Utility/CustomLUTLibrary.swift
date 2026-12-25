//
//  CustomLUTLibrary.swift
//  colorful-room
//
//  The user's imported `.cube` LUTs ("My LUTs"): the main-actor, observable face used by the UI.
//  Storage is `CustomLUTStore` (CustomLUTStore.swift).
//

import Foundation
import SwiftUI
import os
@preconcurrency import PixelEnginePackage

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "CustomLUTs")

// MARK: - Library (UI)

@MainActor
@Observable
final class CustomLUTLibrary {

    static let shared = CustomLUTLibrary()

    struct ImportReport: Identifiable {
        let id = UUID()
        let imported: [CustomLUTEntry]
        let failures: [(file: String, reason: String)]
        /// Opened from another app: say where the LUT went even when it worked.
        let announceSuccess: Bool

        var title: String {
            if failures.isEmpty { return String(localized: "LUT Imported") }
            return imported.isEmpty ? String(localized: "Couldn't Import LUT") : String(localized: "Some LUTs Weren't Imported")
        }

        var message: String {
            var lines: [String] = []
            if !imported.isEmpty {
                let names = imported.map(\.name).formatted(.list(type: .and))
                lines.append(String(localized: "Added \(names) to My LUTs."))
            }
            for failure in failures {
                lines.append("\(failure.file): \(failure.reason)")
            }
            return lines.joined(separator: "\n\n")
        }
    }

    private let store: CustomLUTStore
    private(set) var entries: [CustomLUTEntry]
    private(set) var isImporting = false
    /// Shown as an alert by the root view.
    var report: ImportReport?

    init(store: CustomLUTStore = .shared) {
        self.store = store
        self.entries = store.allEntries
    }

    var cubeInfos: [FilterColorCubeInfo] {
        entries.map { FilterColorCubeInfo(name: $0.name, identifier: $0.identifier, lutImage: "") }
    }

    /// Imports `.cube` files in the background. Returns the LUTs that were added.
    @discardableResult
    func importFiles(_ urls: [URL], announceSuccess: Bool = false) async -> [CustomLUTEntry] {
        guard !urls.isEmpty else { return [] }
        isImporting = true
        defer { isImporting = false }

        let store = self.store
        let results = await Task.detached(priority: .userInitiated) {
            urls.map { url -> (String, Result<CustomLUTEntry, Error>) in
                (url.lastPathComponent, Result { try store.importCube(from: url) })
            }
        }.value

        var imported: [CustomLUTEntry] = []
        var failures: [(file: String, reason: String)] = []
        for (file, result) in results {
            switch result {
            case .success(let entry):
                imported.append(entry)
            case .failure(let error):
                logger.error("Import of \(file, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                failures.append((file, error.localizedDescription))
            }
        }

        didChange()
        if !failures.isEmpty || (announceSuccess && !imported.isEmpty) {
            report = ImportReport(imported: imported, failures: failures, announceSuccess: announceSuccess)
        }
        HapticManager.notification(failures.isEmpty ? .success : .error)
        return imported
    }

    func rename(_ identifier: String, to name: String) {
        guard let id = CustomLUTEntry.id(from: identifier) else { return }
        do {
            try store.rename(id, to: name)
        } catch {
            logger.error("Rename failed: \(error.localizedDescription, privacy: .public)")
        }
        LUTCache.shared.evict(identifier: identifier)
        didChange()
    }

    func delete(_ identifier: String) {
        guard let id = CustomLUTEntry.id(from: identifier) else { return }
        do {
            try store.delete(id)
        } catch {
            logger.error("Delete failed: \(error.localizedDescription, privacy: .public)")
        }
        LUTCache.shared.evict(identifier: identifier)
        if FavoritesManager.shared.isFavorite(identifier) {
            FavoritesManager.shared.toggleFavorite(identifier)
        }
        RecentLUTsManager.shared.remove(identifier)
        didChange()
    }

    func isCustom(_ identifier: String) -> Bool {
        CustomLUTEntry.id(from: identifier) != nil
    }

    /// Re-reads the store after LUTs were added elsewhere (e.g. by an imported recipe).
    func reload() {
        didChange()
    }

    private func didChange() {
        entries = store.allEntries
        Data.shared.myLUTs.cubeInfos = cubeInfos
        PECtl.shared.lutsCtrl.refreshCollection(Data.shared.myLUTs)
    }
}
