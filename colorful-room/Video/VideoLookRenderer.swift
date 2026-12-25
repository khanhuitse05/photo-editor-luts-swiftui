//
//  VideoLookRenderer.swift
//  colorful-room
//
//  Applies a SnapTune look to video: the same Core Image chain as photos runs on every frame
//  through an `AVVideoComposition`, for live preview (AVPlayer) and for export.
//  Shared with the Photos editing extension.
//
//  "Apply To" (subject / background) is left out for motion: it would need Vision on every frame.
//

import Foundation
import AVFoundation
import CoreImage
@preconcurrency import PixelEnginePackage

enum VideoLookRenderer {

    enum RenderError: LocalizedError {
        case noVideoTrack
        case exportUnavailable

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: return String(localized: "This file has no video.")
            case .exportUnavailable: return String(localized: "This video can't be exported on this device.")
            }
        }
    }

    /// `snapshot` without the edits that can't run per frame.
    static func motionLook(_ snapshot: EditSnapshot) -> EditSnapshot {
        var look = snapshot
        look.maskTarget = nil
        return look
    }

    /// Renders one frame. `time` (seconds) moves the grain so it dances like real film.
    static func render(_ frame: CIImage, filters: EditingStack.Edit.Filters, time: Double) -> CIImage {
        var filters = filters
        if filters.grain != nil {
            // A new grain pattern every 1/24 s, independent of the video's frame rate.
            filters.grain?.seed = (time * 24).rounded(.down) + 1
        }
        return filters.apply(to: frame).cropped(to: frame.extent)
    }

    /// A video composition that applies `snapshot` to every frame of `asset`.
    static func composition(for asset: AVAsset, snapshot: EditSnapshot) async throws -> AVVideoComposition {
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw RenderError.noVideoTrack }
        let filters = UncheckedSendable(motionLook(snapshot).makeFilters())
        return try await AVVideoComposition(applyingFiltersTo: asset) { parameters in
            let output = render(parameters.sourceImage, filters: filters.value, time: parameters.compositionTime.seconds)
            return AVCIImageFilteringResult(resultImage: output)
        }
    }

    /// Exports `asset` with the look applied to a QuickTime movie at `url` (replaced if it exists).
    /// `progress` receives 0…1 on an arbitrary thread.
    static func export(
        _ asset: AVAsset,
        snapshot: EditSnapshot,
        to url: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let composition = try await composition(for: asset, snapshot: snapshot)
        let session = await makeSession(for: asset)
        guard let session else { throw RenderError.exportUnavailable }
        session.videoComposition = composition
        session.shouldOptimizeForNetworkUse = true
        try? FileManager.default.removeItem(at: url)

        let box = UncheckedSendable(session)
        let progressTask = Task.detached {
            for await state in box.value.states(updateInterval: 0.2) {
                if case .exporting(let p) = state { progress(p.fractionCompleted) }
            }
        }
        defer { progressTask.cancel() }
        try await session.export(to: url, as: .mov)
        progress(1)
    }

    /// HEVC keeps files small (and HDR intact where supported); H.264 is the fallback.
    private static func makeSession(for asset: AVAsset) async -> AVAssetExportSession? {
        for preset in [AVAssetExportPresetHEVCHighestQuality, AVAssetExportPresetHighestQuality] {
            if await AVAssetExportSession.compatibility(ofExportPreset: preset, with: asset, outputFileType: .mov) {
                return AVAssetExportSession(asset: asset, presetName: preset)
            }
        }
        return nil
    }
}
