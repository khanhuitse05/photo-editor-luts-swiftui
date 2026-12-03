//
//  CustomLUTStore.swift
//  colorful-room
//
//  Storage for the user's imported `.cube` LUTs ("My LUTs"). Thread-safe: read by `LUTCache` from
//  render threads. Shared with the Photos editing extension.
//
//  Files live in `Application Support/LUTs/`:
//    • `<id>.cube`  – the original file, kept untouched;
//    • `<id>.lut`   – the parsed table in a compact binary form, so re-applying a LUT never re-parses text;
//    • `index.json` – names and order.
//

import Foundation
import UniformTypeIdentifiers
import os
@preconcurrency import PixelEnginePackage

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "CustomLUTStore")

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
        return try importCube(data: data, fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    /// Stores `.cube` file contents. With `reuseExisting`, a LUT whose file is byte-for-byte
    /// identical to one already imported is returned instead of being added twice.
    func importCube(data: Foundation.Data, fallbackName: String, reuseExisting: Bool = false) throws -> CustomLUTEntry {
        let lut = try CubeLUT.parse(data)
        if reuseExisting, let existing = entry(matchingCubeData: data) {
            return existing
        }
        let name = (lut.title?.isEmpty == false ? lut.title! : fallbackName)
        let entry = CustomLUTEntry(id: UUID(), name: String(name.prefix(40)), size: lut.size, dateAdded: Date())

        try data.write(to: cubeURL(entry.id), options: .atomic)
        try lut.binaryRepresentation().write(to: tableURL(entry.id), options: .atomic)
        try lock.withLock {
            entries.append(entry)
            try saveIndexLocked()
        }
        return entry
    }

    /// The original `.cube` file of an imported LUT, untouched.
    func originalCubeData(for identifier: String) -> Foundation.Data? {
        guard let entry = entry(for: identifier) else { return nil }
        return try? Foundation.Data(contentsOf: cubeURL(entry.id))
    }

    /// An imported LUT whose original file has exactly these bytes.
    func entry(matchingCubeData data: Foundation.Data) -> CustomLUTEntry? {
        for entry in allEntries {
            let url = cubeURL(entry.id)
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            guard size == data.count, (try? Foundation.Data(contentsOf: url)) == data else { continue }
            return entry
        }
        return nil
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
