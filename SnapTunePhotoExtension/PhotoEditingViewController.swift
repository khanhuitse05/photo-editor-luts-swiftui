//
//  PhotoEditingViewController.swift
//  SnapTunePhotoExtension
//
//  Photos editing extension: apply SnapTune looks from inside the Photos app. Edits are stored as
//  `PHAdjustmentData` (an encoded `EditSnapshot`), so they stay non-destructive: reopening the photo
//  restores the sliders, and Photos can revert to the original at any time.
//  Live Photos keep their motion (every frame is graded) and videos are re-exported with the look.
//

import UIKit
import SwiftUI
import Photos
import PhotosUI
import CoreImage
import UniformTypeIdentifiers
import AVFoundation
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "SnapTunePhotoExtension", category: "PhotoEditing")

final class PhotoEditingViewController: UIViewController {

    private let model = PhotoExtensionModel()
    private var input: PHContentEditingInput?
    private var media: Media = .photo

    /// What is being edited.
    enum Media {
        case photo
        case livePhoto
        case video
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        MetalDriverCompatibility.install()
        SubjectMasker.install()

        let host = UIHostingController(rootView: PhotoExtensionView(model: model))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        view.backgroundColor = .black
        overrideUserInterfaceStyle = .dark
    }

    // MARK: - Rendering

    enum RenderError: Error {
        case unreadableInput
        case renderFailed
    }

    /// Grades every frame of a Live Photo (and its still) and writes it to `output`.
    nonisolated static func renderLivePhoto(_ input: PHContentEditingInput, snapshot: EditSnapshot) async throws -> PHContentEditingOutput {
        guard let context = PHLivePhotoEditingContext(livePhotoEditingInput: input) else { throw RenderError.unreadableInput }
        let output = PHContentEditingOutput(contentEditingInput: input)
        output.adjustmentData = PhotoAdjustment.adjustmentData(for: snapshot)
        let filters = UncheckedSendable(VideoLookRenderer.motionLook(snapshot).makeFilters())
        context.frameProcessor = { frame, _ in
            VideoLookRenderer.render(frame.image, filters: filters.value, time: frame.time.seconds)
        }
        try await context.saveLivePhoto(to: output, options: nil)
        return output
    }

    /// Re-exports a video with the look applied to every frame.
    nonisolated static func renderVideo(_ input: PHContentEditingInput, snapshot: EditSnapshot) async throws -> PHContentEditingOutput {
        guard let asset = input.audiovisualAsset else { throw RenderError.unreadableInput }
        let output = PHContentEditingOutput(contentEditingInput: input)
        output.adjustmentData = PhotoAdjustment.adjustmentData(for: snapshot)
        let url = try output.renderedContentURL(for: .quickTimeMovie)
        try await VideoLookRenderer.export(asset, snapshot: snapshot, to: url) { _ in }
        return output
    }

    /// `render`, logging failures (Photos then reports that the edit couldn't be saved).
    nonisolated static func renderOutput(_ input: PHContentEditingInput, snapshot: EditSnapshot) -> PHContentEditingOutput? {
        autoreleasepool {
            do {
                return try render(input, snapshot: snapshot)
            } catch {
                logger.error("Rendering the edited photo failed: \(String(describing: error), privacy: .public)")
                return nil
            }
        }
    }

    /// Renders the full-size photo with `snapshot` and records the adjustment data. Runs off the main thread.
    nonisolated static func render(_ input: PHContentEditingInput, snapshot: EditSnapshot) throws -> PHContentEditingOutput {
        let output = PHContentEditingOutput(contentEditingInput: input)
        output.adjustmentData = PhotoAdjustment.adjustmentData(for: snapshot)

        guard let url = input.fullSizeImageURL,
              let raw = CIImage(contentsOf: url, options: [.applyOrientationProperty: false]) else {
            throw RenderError.unreadableInput
        }
        var image = raw.oriented(forExifOrientation: input.fullSizeImageOrientation)
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.origin.x, y: -image.extent.origin.y))

        if snapshot.needsSubjectMask {
            _ = SubjectMasker.mask(for: image) // computed here, in the background, rather than mid-render
        }
        guard let edited = snapshot.apply(to: image) else { throw RenderError.renderFailed }

        // Keep the original's metadata (date, camera, location) with the orientation baked in.
        var metadata: [String: Any]?
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        }
        let final = edited.settingProperties(ImageEncoder.sanitizedMetadata(metadata, includeLocation: true))

        let colorSpace = (raw.colorSpace?.model == .rgb ? raw.colorSpace : nil)
            ?? CGColorSpace(name: CGColorSpace.displayP3)!
        let type = output.defaultRenderedContentType ?? .jpeg
        let destination = try output.renderedContentURL(for: type)
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92,
        ]
        if type.conforms(to: .heic) || type.conforms(to: .heif) {
            try sharedContext.writeHEIFRepresentation(of: final, to: destination, format: .RGBA8, colorSpace: colorSpace, options: options)
        } else {
            try sharedContext.writeJPEGRepresentation(of: final, to: destination, colorSpace: colorSpace, options: options)
        }
        return output
    }
}

/// Renders the result in the background and hands it to Photos. Photos' input/output objects and
/// its completion handler are used from this one background job only.
private struct FinishJob: @unchecked Sendable {
    let input: PHContentEditingInput
    let snapshot: EditSnapshot
    let media: PhotoEditingViewController.Media
    let completion: (PHContentEditingOutput?) -> Void

    func run() {
        switch media {
        case .photo:
            completion(PhotoEditingViewController.renderOutput(input, snapshot: snapshot))
        case .livePhoto, .video:
            Task.detached(priority: .userInitiated) {
                do {
                    let output = media == .video
                        ? try await PhotoEditingViewController.renderVideo(input, snapshot: snapshot)
                        : try await PhotoEditingViewController.renderLivePhoto(input, snapshot: snapshot)
                    completion(output)
                } catch {
                    logger.error("Rendering the edited \(media == .video ? "video" : "Live Photo", privacy: .public) failed: \(String(describing: error), privacy: .public)")
                    completion(nil)
                }
            }
        }
    }
}

// MARK: - PHContentEditingController

extension PhotoEditingViewController: PHContentEditingController {

    func canHandle(_ adjustmentData: PHAdjustmentData) -> Bool {
        PhotoAdjustment.canHandle(adjustmentData)
    }

    func startContentEditing(with contentEditingInput: PHContentEditingInput, placeholderImage: UIImage) {
        input = contentEditingInput
        if contentEditingInput.mediaType == .video {
            media = .video
        } else if contentEditingInput.livePhoto != nil {
            media = .livePhoto
        } else {
            media = .photo
        }
        let snapshot = contentEditingInput.adjustmentData.flatMap(PhotoAdjustment.snapshot(from:)) ?? EditSnapshot()
        let image = contentEditingInput.displaySizeImage ?? placeholderImage
        model.start(image: image, snapshot: snapshot, isMotion: media != .photo)
    }

    func finishContentEditing(completionHandler: @escaping (PHContentEditingOutput?) -> Void) {
        guard let input else {
            completionHandler(nil)
            return
        }
        model.isSaving = true
        let job = FinishJob(input: input, snapshot: model.snapshot, media: media, completion: completionHandler)
        DispatchQueue.global(qos: .userInitiated).async {
            job.run()
        }
    }

    var shouldShowCancelConfirmation: Bool {
        model.hasChanges
    }

    func cancelContentEditing() {
        model.cancel()
    }
}
