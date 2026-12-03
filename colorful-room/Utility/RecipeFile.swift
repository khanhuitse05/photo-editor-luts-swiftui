//
//  RecipeFile.swift
//  colorful-room
//
//  Shareable recipe files (`.snaptunerecipe`, type `com.khanhuitse05.snaptune.recipe`): a small JSON
//  document holding a recipe's name and `EditSnapshot`. When the recipe uses an imported LUT, the
//  original `.cube` file is embedded so the look works on the receiver's device too.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "RecipeFile")

extension UTType {
    /// Declared in Info.plist (`UTExportedTypeDeclarations`).
    static let snaptuneRecipe = UTType(exportedAs: "com.khanhuitse05.snaptune.recipe", conformingTo: .json)
}

struct RecipeFile: Codable, Equatable, Sendable {

    static let format = "com.khanhuitse05.snaptune.recipe"
    static let currentVersion = 1
    static let fileExtension = "snaptunerecipe"
    /// Recipe files are tiny; anything bigger than this is not one (an embedded 64³ LUT is ~7 MB).
    static let maxFileSize = 40 * 1024 * 1024

    struct EmbeddedLUT: Codable, Equatable, Sendable {
        var name: String
        /// The original `.cube` file, as text.
        var cube: String
    }

    var format: String = RecipeFile.format
    var version: Int = RecipeFile.currentVersion
    var name: String
    var snapshot: EditSnapshot
    var lut: EmbeddedLUT?

    enum ReadError: LocalizedError, Equatable {
        case notARecipe
        case newerVersion
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .notARecipe:
                return String(localized: "This file isn't a SnapTune recipe.")
            case .newerVersion:
                return String(localized: "This recipe was made with a newer version of SnapTune. Update the app to use it.")
            case .tooLarge:
                return String(localized: "This file is too large to be a SnapTune recipe.")
            }
        }
    }

    // MARK: - Writing

    /// Builds a file for `snapshot`, embedding its imported LUT if it uses one. Safe from any thread.
    static func make(name: String, snapshot: EditSnapshot, store: CustomLUTStore = .shared) -> RecipeFile {
        var file = RecipeFile(name: name, snapshot: snapshot)
        if let entry = store.entry(for: snapshot.lutIdentifier),
           let data = store.originalCubeData(for: snapshot.lutIdentifier),
           let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
            file.lut = EmbeddedLUT(name: entry.name, cube: text)
        }
        return file
    }

    func encoded() throws -> Foundation.Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Writes the file to a fresh temporary folder, named after the recipe.
    func writeTemporaryFile() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(Self.safeFileName(name)).appendingPathExtension(Self.fileExtension)
        try encoded().write(to: url, options: .atomic)
        return url
    }

    static func safeFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "SnapTune Recipe" : String(cleaned.prefix(60))
    }

    // MARK: - Reading

    static func decode(_ data: Foundation.Data) throws -> RecipeFile {
        guard data.count <= maxFileSize else { throw ReadError.tooLarge }
        struct Header: Decodable { var format: String?; var version: Int? }
        guard let header = try? JSONDecoder().decode(Header.self, from: data),
              header.format == Self.format else {
            throw ReadError.notARecipe
        }
        guard (header.version ?? 0) <= currentVersion else { throw ReadError.newerVersion }
        do {
            var file = try JSONDecoder().decode(RecipeFile.self, from: data)
            file.name = String(file.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            if file.name.isEmpty { file.name = String(localized: "Imported Recipe") }
            return file
        } catch {
            logger.error("Recipe decode failed: \(error.localizedDescription, privacy: .public)")
            throw ReadError.notARecipe
        }
    }

    /// Reads a recipe file and installs its embedded LUT (re-using an identical one already
    /// imported). Returns the name and the snapshot pointing at the installed LUT.
    /// Slow when a LUT is embedded: call off the main thread.
    static func install(from url: URL, store: CustomLUTStore = .shared) throws -> (name: String, snapshot: EditSnapshot, lut: CustomLUTEntry?) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= maxFileSize else { throw ReadError.tooLarge }
        let file = try decode(try Foundation.Data(contentsOf: url))
        return try file.install(store: store)
    }

    func install(store: CustomLUTStore = .shared) throws -> (name: String, snapshot: EditSnapshot, lut: CustomLUTEntry?) {
        var snapshot = self.snapshot
        var installed: CustomLUTEntry?
        if let lut {
            installed = try store.importCube(data: Foundation.Data(lut.cube.utf8), fallbackName: lut.name, reuseExisting: true)
            snapshot.lutIdentifier = installed!.identifier
        } else if CustomLUTEntry.id(from: snapshot.lutIdentifier) != nil, store.entry(for: snapshot.lutIdentifier) == nil {
            // Refers to someone else's imported LUT that wasn't embedded: drop it rather than fail.
            snapshot.lutIdentifier = ""
        }
        return (name, snapshot, installed)
    }
}

// MARK: - Sharing

/// A recipe as a `.snaptunerecipe` file for `ShareLink`. The file is written only when shared.
struct RecipeShareItem: Transferable, Sendable {
    let name: String
    let snapshot: EditSnapshot

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .snaptuneRecipe) { item in
            let url = try RecipeFile.make(name: item.name, snapshot: item.snapshot).writeTemporaryFile()
            return SentTransferredFile(url)
        }
    }
}
