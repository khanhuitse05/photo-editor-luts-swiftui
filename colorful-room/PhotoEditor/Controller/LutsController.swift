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

    /// Renders every LUT thumbnail for `image` (thumbnail-sized) in the background.
    func setImage(image: CIImage) {
        loadTask?.cancel()
        cubeSourceCG = nil
        loadingLut = true

        let source = UncheckedSendable(image)
        loadTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .userInitiated) {
                UncheckedSendable((
                    sharedContext.createCGImage(source.value, from: source.value.extent),
                    LUTThumbnailRenderer.renderAll(source: source.value)
                ))
            }.value
            guard !Task.isCancelled, let self else { return }
            let (sourceCG, previews) = rendered.value
            for collection in self.collections {
                collection.cubePreviews = previews[collection.identifier] ?? []
            }
            self.cubeSourceCG = sourceCG
            self.loadingLut = false
        }
    }

    func selectCube(_ value: String) {
        currentCube = value
    }

    func onSetEditingMode(_ value: Bool) {
        editingLut = value
    }
}
