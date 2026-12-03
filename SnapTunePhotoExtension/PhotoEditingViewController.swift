//
//  PhotoEditingViewController.swift
//  SnapTunePhotoExtension
//
//  Photos editing extension: apply SnapTune looks from inside the Photos app. Edits are stored as
//  `PHAdjustmentData` (an encoded `EditSnapshot`), so they stay non-destructive: reopening the photo
//  restores the sliders, and Photos can revert to the original at any time.
//

import UIKit
import SwiftUI
import Photos
import PhotosUI
import CoreImage
import UniformTypeIdentifiers
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "SnapTunePhotoExtension", category: "PhotoEditing")

final class PhotoEditingViewController: UIViewController {

    private let model = PhotoExtensionModel()
    private var input: PHContentEditingInput?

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
    let completion: (PHContentEditingOutput?) -> Void

    func run() {
        completion(PhotoEditingViewController.renderOutput(input, snapshot: snapshot))
    }
}

// MARK: - PHContentEditingController

extension PhotoEditingViewController: PHContentEditingController {

    func canHandle(_ adjustmentData: PHAdjustmentData) -> Bool {
        PhotoAdjustment.canHandle(adjustmentData)
    }

    func startContentEditing(with contentEditingInput: PHContentEditingInput, placeholderImage: UIImage) {
        input = contentEditingInput
        let snapshot = contentEditingInput.adjustmentData.flatMap(PhotoAdjustment.snapshot(from:)) ?? EditSnapshot()
        let image = contentEditingInput.displaySizeImage ?? placeholderImage
        model.start(image: image, snapshot: snapshot)
    }

    func finishContentEditing(completionHandler: @escaping (PHContentEditingOutput?) -> Void) {
        guard let input else {
            completionHandler(nil)
            return
        }
        model.isSaving = true
        let job = FinishJob(input: input, snapshot: model.snapshot, completion: completionHandler)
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
