//
//  PhotoExtensionModel.swift
//  SnapTunePhotoExtension
//
//  Editing state for the Photos extension: one `EditSnapshot`, rendered live on a screen-sized copy
//  of the photo with latest-wins coalescing (like the app's editor).
//

import Foundation
import UIKit
import CoreImage
@preconcurrency import PixelEnginePackage

@MainActor
@Observable
final class PhotoExtensionModel {

    /// The edits being made. Every change re-renders the preview.
    var snapshot = EditSnapshot() {
        didSet { if oldValue != snapshot { requestRender() } }
    }
    /// The edits the photo had when it was opened (from its adjustment data).
    private(set) var initialSnapshot = EditSnapshot()

    private(set) var preview: UIImage?
    private(set) var original: UIImage?
    var isSaving = false
    /// Editing a video or Live Photo: "Apply To" isn't offered (it would need Vision on every frame).
    private(set) var isMotion = false
    private(set) var isFindingSubject = false
    var maskMessage: String?

    /// LUT thumbnails per collection identifier, rendered on demand.
    private(set) var thumbnails: [String: [LUTPreview]] = [:]

    @ObservationIgnored private var source: CIImage?
    @ObservationIgnored private var thumbnailSource: CIImage?
    @ObservationIgnored private var renderInFlight = false
    @ObservationIgnored private var renderPending = false
    @ObservationIgnored private var cancelled = false

    var hasChanges: Bool { snapshot != initialSnapshot }

    // MARK: - Session

    func start(image: UIImage, snapshot: EditSnapshot, isMotion: Bool = false) {
        self.isMotion = isMotion
        var snapshot = snapshot
        if isMotion { snapshot.maskTarget = nil }
        original = image
        let ci = ImagePipeline.scaled(convertUItoCI(from: image), maxPixels: 2048)
        source = ci
        thumbnailSource = ImagePipeline.scaled(ci, maxPixels: 300)
        initialSnapshot = snapshot
        // Assigning triggers the first render.
        if snapshot.needsSubjectMask {
            Task {
                _ = await SubjectMasker.prepareMask(for: ci)
                self.snapshot = snapshot
                requestRender()
            }
        } else {
            self.snapshot = snapshot
            requestRender()
        }
    }

    func cancel() {
        cancelled = true
    }

    // MARK: - Looks

    func selectLUT(_ identifier: String) {
        guard snapshot.lutIdentifier != identifier else { return }
        snapshot.lutIdentifier = identifier
        snapshot.lutAmount = 1
    }

    func loadThumbnails(for collection: LUTCollectionInfo) async {
        guard thumbnails[collection.identifier] == nil, let thumbnailSource else { return }
        let job = UncheckedSendable((thumbnailSource, collection))
        let rendered = await Task.detached(priority: .userInitiated) {
            UncheckedSendable(LUTThumbnailRenderer.renderAll(
                source: job.value.0,
                collections: [(job.value.1.identifier, job.value.1.cubes)]
            ))
        }.value.value
        thumbnails[collection.identifier] = rendered[collection.identifier] ?? []
    }

    // MARK: - Apply to

    /// Limits the edits to the subject or background (nil: whole photo).
    func setMaskTarget(_ target: FilterMask.Target?) async {
        guard let target else {
            snapshot.maskTarget = nil
            return
        }
        guard let source else { return }
        isFindingSubject = true
        let found = await SubjectMasker.prepareMask(for: source)
        isFindingSubject = false
        if found {
            snapshot.maskTarget = target
        } else {
            maskMessage = String(localized: "SnapTune couldn't find a subject in this photo, so edits apply to the whole photo.")
        }
    }

    // MARK: - Rendering

    private func requestRender() {
        renderPending = true
        guard !renderInFlight else { return }
        renderInFlight = true
        Task { await drainRenderQueue() }
    }

    private func drainRenderQueue() async {
        while renderPending && !cancelled {
            renderPending = false
            guard let source else { continue }
            let job = UncheckedSendable((source, snapshot))
            let image = await Task.detached(priority: .userInitiated) { () -> UncheckedSendable<CGImage?> in
                let (source, snapshot) = job.value
                guard let output = snapshot.apply(to: source) else { return UncheckedSendable(nil) }
                return UncheckedSendable(sharedContext.createCGImage(output, from: source.extent))
            }.value.value
            if let image { preview = UIImage(cgImage: image) }
        }
        renderInFlight = false
    }
}
