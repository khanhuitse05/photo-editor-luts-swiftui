//
//  LutsController.swift
//  colorful-room
//
//  Created by Ping9 on 28/06/2022.
//
import Foundation
import SwiftUI
import PixelEnginePackage

@MainActor
@Observable
class LutsController {

    var loadingLut: Bool = false

    var collections: [Collection] { Data.shared.collections }
    var cubeSourceCG: CGImage?

    var currentCube: String = ""
    var editingLut: Bool = false

    var showLoading: Bool {
        loadingLut && cubeSourceCG == nil
    }

    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTasks: [String: Task<Void, Never>] = [:]
    /// Thumbnail-sized source of the current photo, kept to render LUTs imported mid-session.
    @ObservationIgnored private var thumbnailSource: CIImage?

    /// Renders every LUT thumbnail for `image` (thumbnail-sized) in the background.
    func setImage(image: CIImage) {
        loadTask?.cancel()
        refreshTasks.values.forEach { $0.cancel() }
        refreshTasks.removeAll()
        thumbnailSource = image
        cubeSourceCG = nil
        loadingLut = true

        let source = UncheckedSendable(image)
        let requested = collections.map { ($0.identifier, $0.cubeInfos) }
        loadTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                UncheckedSendable((
                    sharedContext.createCGImage(source.value, from: source.value.extent),
                    LUTThumbnailRenderer.renderAll(source: source.value, collections: requested)
                ))
            }.value
            guard !Task.isCancelled, let self else { return }
            let (sourceCG, previews) = rendered.value
            for collection in self.collections {
                collection.cubePreviews = previews[collection.identifier] ?? []
            }
            self.cubeSourceCG = sourceCG
            self.loadingLut = false
            // LUTs imported, renamed or deleted while rendering.
            for collection in self.collections where collection.cubePreviews.map(\.identifier) != collection.cubeInfos.map(\.identifier) {
                self.refreshCollection(collection)
            }
        }
    }

    /// Re-renders one collection's thumbnails (after "My LUTs" changes).
    func refreshCollection(_ collection: Collection) {
        // A full render in flight picks the change up when it finishes.
        guard !loadingLut, let thumbnailSource else { return }
        refreshTasks[collection.identifier]?.cancel()

        let source = UncheckedSendable(thumbnailSource)
        let requested = [(collection.identifier, collection.cubeInfos)]
        refreshTasks[collection.identifier] = Task { [weak self, weak collection] in
            let rendered = await Task.detached(priority: .userInitiated) {
                UncheckedSendable(LUTThumbnailRenderer.renderAll(source: source.value, collections: requested))
            }.value
            guard !Task.isCancelled, self != nil, let collection else { return }
            collection.cubePreviews = rendered.value[collection.identifier] ?? []
        }
    }

    func selectCube(_ value: String) {
        currentCube = value
    }

    func onSetEditingMode(_ value: Bool) {
        editingLut = value
    }
}
