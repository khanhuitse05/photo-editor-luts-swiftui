//
//  RecentEditsManager.swift
//  colorful-room
//
//  Manages recent photo edit sessions, persisted via UserDefaults (metadata) and FileManager (images).
//

import Foundation
import UIKit
import CoreImage
import QCropper
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "RecentEditsManager")

// MARK: - RecentEditEntry

struct RecentEditEntry: Codable, Identifiable {
    let id: UUID
    var date: Date
    var snapshot: EditSnapshot
    var cropState: CropperState?

    init(id: UUID = UUID(), date: Date = Date(), snapshot: EditSnapshot, cropState: CropperState? = nil) {
        self.id = id
        self.date = date
        self.snapshot = snapshot
        self.cropState = cropState
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, snapshot, cropState
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        // Entries written before v1.2 stored filter values flat next to id/date:
        // EditSnapshot uses the same key names, so it can decode them from the same container.
        snapshot = try container.decodeIfPresent(EditSnapshot.self, forKey: .snapshot)
            ?? EditSnapshot(from: decoder)
        cropState = try? container.decodeIfPresent(CropperState.self, forKey: .cropState)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(date, forKey: .date)
        try container.encode(snapshot, forKey: .snapshot)
        try container.encodeIfPresent(cropState, forKey: .cropState)
    }
}

// MARK: - RecentEditsManager

@MainActor
@Observable
class RecentEditsManager {

    static let shared = RecentEditsManager()

    private enum Keys {
        static let recentEdits = "recentEditEntries"
    }

    private static let maxEntries = 10
    private nonisolated static let thumbnailSize: CGFloat = 300

    private(set) var entries: [RecentEditEntry] = [] {
        didSet { saveMetadata() }
    }

    var hasRecent: Bool { !entries.isEmpty }

    /// Images whose files are still being written, so "Continue Editing" works immediately.
    @ObservationIgnored private var pendingImages: [UUID: ImportedPhoto] = [:]

    private init() {
        loadMetadata()
    }

    // MARK: - File Paths

    private nonisolated static var directory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = documents.appendingPathComponent("RecentEdits")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private nonisolated static func imageURL(_ id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).jpg")
    }

    private nonisolated static func thumbnailURL(_ id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString)_thumb.jpg")
    }

    // MARK: - Save

    /// Inserts or updates the session `id`. The original image is only written the first time.
    func saveEdit(id: UUID, photo: ImportedPhoto, snapshot: EditSnapshot, cropState: CropperState?) {
        let isNew = !entries.contains { $0.id == id }
        let entry = RecentEditEntry(id: id, snapshot: snapshot, cropState: cropState)

        var updated = entries.filter { $0.id != id }
        updated.insert(entry, at: 0)
        let removed = updated.count > Self.maxEntries ? Array(updated.suffix(from: Self.maxEntries)) : []
        updated = Array(updated.prefix(Self.maxEntries))
        entries = updated
        for old in removed { deleteFiles(for: old.id) }

        guard isNew else { return }
        pendingImages[id] = photo
        let box = UncheckedSendable(photo)
        Task {
            await Task.detached(priority: .utility) {
                Self.writeFiles(id: id, photo: box.value)
            }.value
            self.pendingImages.removeValue(forKey: id)
        }
    }

    private nonisolated static func writeFiles(id: UUID, photo: ImportedPhoto) {
        let colorSpace = ImagePipeline.renderColorSpace(for: photo.image)
        let source = convertUItoCI(from: photo.image)
        guard let full = sharedContext.createCGImage(source, from: source.extent, format: .RGBA8, colorSpace: colorSpace) else {
            logger.error("Could not render recent edit image.")
            return
        }
        if let data = ImageEncoder.encode(full, format: .jpeg, quality: 0.92, metadata: photo.metadata) {
            try? data.write(to: imageURL(id), options: .atomic)
        }
        let thumb = ImagePipeline.scaled(source, maxPixels: thumbnailSize)
        if let cg = sharedContext.createCGImage(thumb, from: thumb.extent),
           let data = ImageEncoder.encode(cg, format: .jpeg, quality: 0.8, metadata: nil) {
            try? data.write(to: thumbnailURL(id), options: .atomic)
        }
    }

    // MARK: - Load

    func loadImage(for entry: RecentEditEntry) async -> ImportedPhoto? {
        if let pending = pendingImages[entry.id] { return pending }
        let url = Self.imageURL(entry.id)
        guard let data = await Task.detached(priority: .userInitiated, operation: {
            try? Foundation.Data(contentsOf: url)
        }).value else { return nil }
        return await PhotoImporter.decode(data)
    }

    func loadThumbnail(for entry: RecentEditEntry) async -> UIImage? {
        if let pending = pendingImages[entry.id] {
            return pending.image.preparingThumbnail(of: CGSize(width: Self.thumbnailSize, height: Self.thumbnailSize))
        }
        let url = Self.thumbnailURL(entry.id)
        return await Task.detached(priority: .utility) {
            UIImage(contentsOfFile: url.path)
        }.value
    }

    // MARK: - Delete

    func deleteEntry(_ entry: RecentEditEntry) {
        entries.removeAll { $0.id == entry.id }
        deleteFiles(for: entry.id)
    }

    func deleteAll() {
        entries.removeAll()
        pendingImages.removeAll()
        try? FileManager.default.removeItem(at: Self.directory)
    }

    private func deleteFiles(for id: UUID) {
        pendingImages.removeValue(forKey: id)
        try? FileManager.default.removeItem(at: Self.imageURL(id))
        try? FileManager.default.removeItem(at: Self.thumbnailURL(id))
    }

    // MARK: - Persistence

    private func saveMetadata() {
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(entries), forKey: Keys.recentEdits)
        } catch {
            logger.error("Could not save recent edits: \(error.localizedDescription)")
        }
    }

    private func loadMetadata() {
        guard let data = UserDefaults.standard.data(forKey: Keys.recentEdits) else { return }
        do {
            let decoded = try JSONDecoder().decode([RecentEditEntry].self, from: data)
            let sorted = decoded.sorted { $0.date > $1.date }
            entries = Array(sorted.prefix(Self.maxEntries))
            for old in sorted.dropFirst(Self.maxEntries) { deleteFiles(for: old.id) }
        } catch {
            logger.error("Could not decode recent edits: \(error.localizedDescription)")
        }
    }
}
