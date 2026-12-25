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
    /// Border / frame and watermark added on export.
    var decoration: ExportDecoration = ExportController.savedDecoration() {
        didSet {
            guard oldValue != decoration else { return }
            saveDecoration()
            Task { await renderPreview() }
        }
    }

    var hasLocation: Bool { ImageEncoder.hasLocation(controller.originMetadata) }
    var isReady: Bool { finalImage != nil }

    private enum Keys {
        static let format = "export.format"
        static let quality = "export.quality"
        static let size = "export.size"
        static let location = "export.includeLocation"
        static let border = "export.border"
        static let borderColor = "export.borderColor"
        static let watermark = "export.watermark"
        static let watermarkText = "export.watermarkText"
    }

    private static func savedDecoration() -> ExportDecoration {
        let defaults = UserDefaults.standard
        var decoration = ExportDecoration()
        decoration.border = ExportBorder(rawValue: defaults.string(forKey: Keys.border) ?? "") ?? .none
        decoration.borderColor = ExportBorderColor(rawValue: defaults.string(forKey: Keys.borderColor) ?? "") ?? .white
        decoration.watermark = defaults.bool(forKey: Keys.watermark)
        decoration.watermarkText = defaults.string(forKey: Keys.watermarkText) ?? decoration.watermarkText
        return decoration
    }

    private func saveDecoration() {
        let defaults = UserDefaults.standard
        defaults.set(decoration.border.rawValue, forKey: Keys.border)
        defaults.set(decoration.borderColor.rawValue, forKey: Keys.borderColor)
        defaults.set(decoration.watermark, forKey: Keys.watermark)
        defaults.set(decoration.watermarkText, forKey: Keys.watermarkText)
    }

    /// The edited photo at full resolution, before border and watermark.
    @ObservationIgnored private var finalImage: CIImage?
    /// `finalImage` scaled to preview size.
    @ObservationIgnored private var previewBase: CIImage?
    @ObservationIgnored private var previewGeneration = 0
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
        if let pack = PremiumLooks.pack(for: snapshot.lutIdentifier), !PremiumStore.shared.isUnlocked(pack) {
            exportState = .error(String(localized: "This look uses \(pack.name), a premium pack. Unlock it from the LUT strip to export."))
            return
        }
        if snapshot.needsSubjectMask {
            // Full-resolution mask, computed in the background rather than during `apply`.
            _ = await SubjectMasker.prepareMask(for: source)
        }
        guard let output = snapshot.apply(to: source) else {
            exportState = .error(String(localized: "Failed to prepare image for export."))
            return
        }
        finalImage = output
        let decorated = ExportDecorator.decoratedSize(for: source.extent.size, border: decoration.border)
        previewAspectRatio = decorated.height > 0 ? decorated.width / decorated.height : 1
        previewBase = ImagePipeline.scaled(output, maxPixels: DesignTokens.previewMaxPixels)
        await renderPreview()
    }

    /// Renders the preview with the current border and watermark (latest request wins).
    private func renderPreview() async {
        guard let previewBase else { return }
        previewGeneration += 1
        let generation = previewGeneration
        let preview = ExportDecorator.decorate(previewBase, with: decoration)
        if let cg = await ImagePipeline.render(preview, extent: preview.extent, colorSpace: controller.renderColorSpace),
           generation == previewGeneration {
            previewImage = UIImage(cgImage: cg)
            previewAspectRatio = preview.extent.height > 0 ? preview.extent.width / preview.extent.height : 1
        }
    }

    func resetExport() {
        finalImage = nil
        previewBase = nil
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
            controller.renderColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            decoration
        ))
        return await Task.detached(priority: .userInitiated) { () -> Foundation.Data? in
            let (edited, maxPixels, format, quality, metadata, includeLocation, colorSpace, decoration) = job.value
            let image = ExportDecorator.decorate(edited, with: decoration)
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
