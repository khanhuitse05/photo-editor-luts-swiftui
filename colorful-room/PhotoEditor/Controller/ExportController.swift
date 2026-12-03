//
//  ExportController.swift
//  colorful-room
//
//  Created by Ping9 on 16/01/2022.
//

import Foundation
import SwiftUI
import PixelEnginePackage
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "ExportController")

// MARK: - Export options

enum ExportQuality: String, CaseIterable, Identifiable {
    case high = "High"
    case medium = "Medium"
    case low = "Low"

    var id: String { rawValue }

    var compressionQuality: CGFloat {
        switch self {
        case .high: return 0.92
        case .medium: return 0.75
        case .low: return 0.5
        }
    }
}

enum ExportSize: String, CaseIterable, Identifiable {
    case original = "Original"
    case large = "4K"
    case medium = "2048 px"
    case social = "1080 px"

    var id: String { rawValue }

    /// Longest edge in pixels, or nil to keep full resolution.
    var maxPixels: CGFloat? {
        switch self {
        case .original: return nil
        case .large: return 3840
        case .medium: return 2048
        case .social: return 1080
        }
    }
}

// MARK: - Export Controller

@MainActor
@Observable
final class ExportController {

    enum ExportState: Equatable {
        case idle
        case exporting
        case success
        case error(String)
    }

    var exportState: ExportState = .idle
    /// Screen-sized preview of the final image.
    var previewImage: UIImage?
    var previewAspectRatio: CGFloat = 1

    var format: ExportFormat = ExportFormat(rawValue: UserDefaults.standard.string(forKey: Keys.format) ?? "") ?? .jpeg {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: Keys.format) }
    }
    var quality: ExportQuality = ExportQuality(rawValue: UserDefaults.standard.string(forKey: Keys.quality) ?? "") ?? .high {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: Keys.quality) }
    }
    var size: ExportSize = ExportSize(rawValue: UserDefaults.standard.string(forKey: Keys.size) ?? "") ?? .original {
        didSet { UserDefaults.standard.set(size.rawValue, forKey: Keys.size) }
    }
    var includeLocation: Bool = UserDefaults.standard.object(forKey: Keys.location) as? Bool ?? true {
        didSet { UserDefaults.standard.set(includeLocation, forKey: Keys.location) }
    }

    var hasLocation: Bool { ImageEncoder.hasLocation(controller.originMetadata) }
    var isReady: Bool { finalImage != nil }

    private enum Keys {
        static let format = "export.format"
        static let quality = "export.quality"
        static let size = "export.size"
        static let location = "export.includeLocation"
    }

    @ObservationIgnored private var finalImage: CIImage?
    @ObservationIgnored private var activeSaver: ImageSaver?

    private var controller: PECtl { PECtl.shared }

    // MARK: - Prepare

    /// Builds the full-resolution result (lazily) and renders a screen-sized preview in the background.
    func prepareExport() async {
        guard finalImage == nil else { return }
        controller.didReceive(action: .commit)

        guard let source = controller.editSourceCI,
              let filters = controller.editState?.currentEdit.filters else {
            exportState = .error(String(localized: "Failed to prepare image for export."))
            return
        }
        let snapshot = EditSnapshot(filters: filters)
        if snapshot.needsSubjectMask {
            // Full-resolution mask, computed in the background rather than during `apply`.
            _ = await SubjectMasker.prepareMask(for: source)
        }
        guard let output = snapshot.apply(to: source) else {
            exportState = .error(String(localized: "Failed to prepare image for export."))
            return
        }
        finalImage = output
        previewAspectRatio = source.extent.height > 0 ? source.extent.width / source.extent.height : 1

        let preview = ImagePipeline.scaled(output, maxPixels: DesignTokens.previewMaxPixels)
        if let cg = await ImagePipeline.render(preview, extent: preview.extent, colorSpace: controller.renderColorSpace) {
            previewImage = UIImage(cgImage: cg)
        }
    }

    func resetExport() {
        finalImage = nil
        previewImage = nil
        exportState = .idle
        activeSaver = nil
    }

    // MARK: - Encode

    /// Renders at the chosen size and encodes with metadata, entirely off the main thread.
    private func encodedData() async -> Foundation.Data? {
        guard let finalImage else { return nil }
        let job = UncheckedSendable((
            finalImage,
            size.maxPixels,
            format,
            quality.compressionQuality,
            controller.originMetadata,
            includeLocation,
            controller.renderColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        ))
        return await Task.detached(priority: .userInitiated) { () -> Foundation.Data? in
            let (image, maxPixels, format, quality, metadata, includeLocation, colorSpace) = job.value
            let sized = maxPixels.map { ImagePipeline.scaled(image, maxPixels: $0) } ?? image
            guard let cg = sharedContext.createCGImage(sized, from: sized.extent, format: .RGBA8, colorSpace: colorSpace) else {
                return nil
            }
            return ImageEncoder.encode(cg, format: format, quality: quality, metadata: metadata, includeLocation: includeLocation)
        }.value
    }

    // MARK: - Save

    func save() async {
        guard exportState != .exporting else { return }
        exportState = .exporting
        guard let data = await encodedData() else {
            logger.error("Encoding failed for \(self.format.rawValue).")
            exportState = .error(String(localized: "Failed to encode image as \(format.rawValue)."))
            HapticManager.notification(.error)
            return
        }

        let saver = ImageSaver()
        activeSaver = saver
        saver.successHandler = { [weak self] in
            self?.activeSaver = nil
            self?.exportState = .success
            HapticManager.notification(.success)
        }
        saver.errorHandler = { [weak self] error in
            logger.error("Export failed: \(error.localizedDescription)")
            self?.activeSaver = nil
            self?.exportState = .error(error.localizedDescription)
            HapticManager.notification(.error)
        }
        saver.writeDataToPhotoAlbum(imageData: data)
    }

    // MARK: - Share

    /// Writes the encoded image to a temporary file so share targets receive the real format and metadata.
    func makeShareFile() async -> URL? {
        guard exportState != .exporting else { return nil }
        exportState = .exporting
        defer { if exportState == .exporting { exportState = .idle } }

        guard let data = await encodedData() else {
            exportState = .error(String(localized: "Failed to encode image as \(format.rawValue)."))
            return nil
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapTune-\(formatter.string(from: Date()))")
            .appendingPathExtension(format.fileExtension)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            exportState = .error(error.localizedDescription)
            return nil
        }
    }
}
