//
//  PhotoEditorController.swift
//  colorful-room
//
//  Created by macOS on 7/8/20.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import Foundation
import SwiftUI
import PixelEnginePackage
import QCropper
import CoreData

@MainActor
@Observable
class PECtl {

    static let shared = PECtl()

    init() {}

    // MARK: - Source

    /// The photo as picked (full resolution, uncropped).
    var originUI: UIImage?
    /// Metadata of the picked file (EXIF, GPS…), written back on export.
    @ObservationIgnored private(set) var originMetadata: [String: Any]?
    /// Full-resolution source currently being edited (cropped if a crop is applied).
    @ObservationIgnored private(set) var editSourceCI: CIImage?
    /// Color space used to render exports (keeps Display P3 photos in P3).
    @ObservationIgnored private(set) var renderColorSpace: CGColorSpace?

    var cropperCtrl: CropperController = CropperController()
    var lutsCtrl: LutsController = LutsController()
    var recipesCtrl: RecipeController = RecipeController()

    /// Edit history for the screen-sized preview source. `nil` until the first photo is ready.
    var editState: EditingStack!

    var redoStack: [EditingStack.Edit.Filters] = []
    var canRedo: Bool { !redoStack.isEmpty }

    var currentEditMenu: EditMenu { currentFilter.edit }

    /// Rendered preview with all edits applied.
    var previewImage: UIImage?
    /// Rendered preview without edits (before/after comparison).
    var originalPreview: UIImage?
    /// True while a new photo or crop is being prepared; editing controls are disabled meanwhile.
    var isPreparing = false

    var currentRecipe: RecipeObject?
    var currentFilter: FilterModel = FilterModel.noneFilterModel

    var hasRecipeToSave: Bool {
        editState?.canUndo == true && currentRecipe == nil
    }

    /// Identifies this editing session in Recent Edits so saving again updates the same entry.
    @ObservationIgnored private(set) var recentEntryID: UUID?

    @ObservationIgnored private var prepareGeneration = 0
    @ObservationIgnored private var renderInFlight = false
    @ObservationIgnored private var renderPending = false

    // MARK: - Loading

    /// Starts a new editing session for `image`.
    func setImage(image: UIImage, metadata: [String: Any]? = nil) {
        beginSession(image: image, metadata: metadata)
        let source = convertUItoCI(from: image)
        Task { await prepare(source: source, filters: nil) }
    }

    /// Re-opens a saved session: same photo, crop and adjustments.
    func restore(_ entry: RecentEditEntry, photo: ImportedPhoto) async {
        beginSession(image: photo.image, metadata: photo.metadata)
        recentEntryID = entry.id
        let generation = prepareGeneration

        var sourceUI = photo.image
        if let crop = entry.cropState {
            cropperCtrl.setState(crop)
            if let cropped = await ImagePipeline.crop(photo.image, state: crop) {
                sourceUI = cropped
            }
        }
        guard generation == prepareGeneration else { return }
        await prepare(source: convertUItoCI(from: sourceUI), filters: entry.snapshot.filtersUpdate())
    }

    private func beginSession(image: UIImage, metadata: [String: Any]?) {
        prepareGeneration += 1
        redoStack.removeAll()
        currentFilter = FilterModel.noneFilterModel
        currentRecipe = nil
        recentEntryID = nil
        originUI = image
        originMetadata = metadata
        renderColorSpace = ImagePipeline.renderColorSpace(for: image)
        cropperCtrl = CropperController()
        lutsCtrl.editingLut = false
        lutsCtrl.selectCube("")
        editState = nil
        previewImage = nil
        originalPreview = nil
    }

    /// Builds preview/thumbnail bitmaps off the main thread, then swaps in a fresh editing stack.
    private func prepare(source: CIImage, filters: ((inout EditingStack.Edit.Filters) -> Void)?) async {
        prepareGeneration += 1
        let generation = prepareGeneration
        isPreparing = true

        guard let prepared = await ImagePipeline.prepare(
            source: source,
            previewMaxPixels: DesignTokens.previewMaxPixels,
            thumbnailMaxPixels: DesignTokens.thumbnailScale
        ), generation == prepareGeneration else {
            if generation == prepareGeneration { isPreparing = false }
            return
        }

        let previewSource = CIImage(cgImage: prepared.preview)
        editSourceCI = source
        editState = EditingStack(source: StaticImageSource(source: previewSource), previewSize: nil)
        originalPreview = UIImage(cgImage: prepared.preview)

        let thumbnail = CIImage(cgImage: prepared.thumbnail)
        lutsCtrl.setImage(image: thumbnail)
        recipesCtrl.setImage(image: thumbnail)

        if let filters {
            editState.set(filters: filters)
            editState.commit()
        }
        syncSelectedLUT()
        isPreparing = false
        requestRender()
    }

    // MARK: - Actions

    func didReceive(action: PECtlAction) {
        guard editState != nil else { return }
        switch action {
        case .setFilter(let closure):
            redoStack.removeAll()
            currentRecipe = nil
            editState.set(filters: closure)
            requestRender()

        case .commit:
            editState.commit()

        case .applyFilter(let closure):
            redoStack.removeAll()
            currentRecipe = nil
            editState.set(filters: closure)
            editState.commit()
            syncSelectedLUT()
            requestRender()

        case .undo:
            guard editState.canUndo else { return }
            redoStack.append(editState.currentEdit.filters)
            editState.undo()
            syncSelectedLUT()
            requestRender()

        case .redo:
            guard let filtersToRedo = redoStack.popLast() else { return }
            editState.set(filters: { $0 = filtersToRedo })
            editState.commit()
            syncSelectedLUT()
            requestRender()

        case .revert:
            redoStack.removeAll()
            editState.revert()
            syncSelectedLUT()
            requestRender()

        case .applyRecipe(let recipeObject):
            redoStack.removeAll()
            editState.set(filters: EditSnapshot(recipe: recipeObject).filtersUpdate())
            editState.commit()
            currentRecipe = recipeObject
            syncSelectedLUT()
            requestRender()

        case .applySnapshot(let snapshot):
            redoStack.removeAll()
            currentRecipe = nil
            editState.set(filters: snapshot.filtersUpdate())
            editState.commit()
            syncSelectedLUT()
            requestRender()
        }
    }

    /// Keeps the LUT strip's selection in line with the LUT actually applied.
    private func syncSelectedLUT() {
        lutsCtrl.selectCube(editState?.currentEdit.filters.colorCube?.identifier ?? "")
    }

    // MARK: - Copy / paste edits

    /// The current adjustments, or nil when the photo is unedited.
    var currentSnapshot: EditSnapshot? {
        guard let filters = editState?.currentEdit.filters else { return nil }
        let snapshot = EditSnapshot(filters: filters)
        return snapshot.isIdentity ? nil : snapshot
    }

    func copyEdits() {
        guard let snapshot = currentSnapshot else { return }
        EditClipboard.shared.copy(snapshot)
        HapticManager.notification(.success)
    }

    func pasteEdits() {
        guard editState != nil, let snapshot = EditClipboard.shared.snapshotToPaste() else { return }
        HapticManager.impact(.medium)
        didReceive(action: .applySnapshot(snapshot))
    }

    // MARK: - Rendering

    /// Renders the preview in the background. While a render is running, further requests are
    /// coalesced so only the latest state is drawn: sliders stay live without queuing up work.
    func requestRender() {
        renderPending = true
        guard !renderInFlight else { return }
        renderInFlight = true
        Task { await drainRenderQueue() }
    }

    private func drainRenderQueue() async {
        while renderPending {
            renderPending = false
            guard let preview = editState?.previewImage else { continue }
            let generation = prepareGeneration
            let extent = displayExtent(for: preview)
            guard !extent.isEmpty, !extent.isInfinite else { continue }
            if let cg = await ImagePipeline.render(preview, extent: extent), generation == prepareGeneration {
                previewImage = UIImage(cgImage: cg)
            }
        }
        renderInFlight = false
    }

    private func displayExtent(for preview: CIImage) -> CGRect {
        let base = editState?.originalPreviewImage?.extent ?? preview.extent
        return preview.extent.isInfinite ? base : preview.extent.intersection(base)
    }

    // MARK: - Crop

    /// Called after the user confirms or clears a crop in the cropper.
    /// Rebuilds the editing stack from the cropped source while keeping the current adjustments.
    func onCropStateChanged() {
        guard let originUI else { return }
        let savedFilters = editState?.currentEdit.filters
        let state = cropperCtrl.state
        let generation = prepareGeneration
        isPreparing = true
        Task {
            var sourceUI = originUI
            if let state, let cropped = await ImagePipeline.crop(originUI, state: state) {
                sourceUI = cropped
            }
            guard generation == prepareGeneration else { return }
            await prepare(
                source: convertUItoCI(from: sourceUI),
                filters: savedFilters.map { filters in { $0 = filters } }
            )
        }
    }

    // MARK: - Recent edits

    /// Saves (or updates) this session in Recent Edits if the photo was changed.
    func saveRecentEditIfNeeded() {
        guard let originUI, let editState else { return }
        let snapshot = EditSnapshot(filters: editState.currentEdit.filters)
        let cropState = cropperCtrl.state
        guard !snapshot.isIdentity || cropState != nil else { return }

        let id = recentEntryID ?? UUID()
        recentEntryID = id
        RecentEditsManager.shared.saveEdit(
            id: id,
            photo: ImportedPhoto(image: originUI, metadata: originMetadata),
            snapshot: snapshot,
            cropState: cropState
        )
    }
}
