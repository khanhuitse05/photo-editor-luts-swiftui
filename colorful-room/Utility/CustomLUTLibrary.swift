//
//  CustomLUTLibrary.swift
//  colorful-room
//
//  The user's imported `.cube` LUTs ("My LUTs").
//
//  Files live in `Application Support/LUTs/`:
//    • `<id>.cube`  – the original file, kept untouched;
//    • `<id>.lut`   – the parsed table in a compact binary form, so re-applying a LUT never re-parses text;
//    • `index.json` – names and order.
//
//  `CustomLUTStore` is thread-safe and is read by `LUTCache` from render threads.
//  `CustomLUTLibrary` is the main-actor, observable face used by the UI.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers
import os
@preconcurrency import PixelEnginePackage

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "CustomLUTs")

extension UTType {
    /// Declared in Info.plist (`UTImportedTypeDeclarations`) so `.cube` files open from Files, AirDrop and Mail.
    static let cubeLUT = UTType(importedAs: "com.adobe.cube-lut", conformingTo: .data)

    /// Every type a `.cube` file may arrive as (another app on the device may have declared its own).
    static var cubeLUTTypes: [UTType] {
        var types: [UTType] = [.cubeLUT]
        if let byExtension = UTType(filenameExtension: "cube"), byExtension != .cubeLUT {
            types.append(byExtension)
        }
        return types
    }
}

// MARK: - Store (thread-safe)

struct CustomLUTEntry: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    let size: Int
    let dateAdded: Date

    static let identifierPrefix = "custom-"
    var identifier: String { Self.identifierPrefix + id.uuidString }

    static func id(from identifier: String) -> UUID? {
        guard identifier.hasPrefix(identifierPrefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(identifierPrefix.count)))
    }
}

final class CustomLUTStore: @unchecked Sendable {

    static let shared = CustomLUTStore()

    let directory: URL
    private let lock = NSLock()
    private var entries: [CustomLUTEntry] = []

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LUTs", isDirectory: true)
        self.directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        if let data = try? Foundation.Data(contentsOf: indexURL),
           let decoded = try? JSONDecoder().decode([CustomLUTEntry].self, from: data) {
            entries = decoded
        }
    }

    private var indexURL: URL { directory.appendingPathComponent("index.json") }
    private func cubeURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).cube") }
    private func tableURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).lut") }

    var allEntries: [CustomLUTEntry] { lock.withLock { entries } }

    func entry(for identifier: String) -> CustomLUTEntry? {
        guard let id = CustomLUTEntry.id(from: identifier) else { return nil }
        return lock.withLock { entries.first { $0.id == id } }
    }

    /// Parses, validates and stores a `.cube` file. Slow for big LUTs: call off the main thread.
    func importCube(from url: URL) throws -> CustomLUTEntry {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let data = try Foundation.Data(contentsOf: url)
        let lut = try CubeLUT.parse(data)

        let fileName = url.deletingPathExtension().lastPathComponent
        let name = (lut.title?.isEmpty == false ? lut.title! : fileName)
        let entry = CustomLUTEntry(id: UUID(), name: String(name.prefix(40)), size: lut.size, dateAdded: Date())

        try data.write(to: cubeURL(entry.id), options: .atomic)
        try lut.binaryRepresentation().write(to: tableURL(entry.id), options: .atomic)
        try lock.withLock {
            entries.append(entry)
            try saveIndexLocked()
        }
        return entry
    }

    func rename(_ id: UUID, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try lock.withLock {
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[index].name = String(trimmed.prefix(40))
            try saveIndexLocked()
        }
    }

    func delete(_ id: UUID) throws {
        try lock.withLock {
            entries.removeAll { $0.id == id }
            try saveIndexLocked()
        }
        try? FileManager.default.removeItem(at: cubeURL(id))
        try? FileManager.default.removeItem(at: tableURL(id))
    }

    /// Builds the color-cube filter for an imported LUT. Safe from any thread.
    func makeCube(identifier: String) -> FilterColorCube? {
        guard let entry = entry(for: identifier) else { return nil }
        var lut: CubeLUT?
        if let data = try? Foundation.Data(contentsOf: tableURL(entry.id)) {
            lut = CubeLUT(binary: data)
        }
        if lut == nil, let data = try? Foundation.Data(contentsOf: cubeURL(entry.id)) {
            // Binary cache missing or damaged: fall back to the original file.
            lut = try? CubeLUT.parse(data)
        }
        guard let lut, let filter = lut.makeFilter() else {
            logger.error("Couldn't load imported LUT \(entry.name, privacy: .public)")
            return nil
        }
        return FilterColorCube(name: entry.name, identifier: entry.identifier, filter: filter)
    }

    private func saveIndexLocked() throws {
        let data = try JSONEncoder().encode(entries)
        try data.write(to: indexURL, options: .atomic)
    }
}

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
        didChange()
    }

    func isCustom(_ identifier: String) -> Bool {
        CustomLUTEntry.id(from: identifier) != nil
    }

    private func didChange() {
        entries = store.allEntries
        Data.shared.myLUTs.cubeInfos = cubeInfos
        PECtl.shared.lutsCtrl.refreshCollection(Data.shared.myLUTs)
    }
}
