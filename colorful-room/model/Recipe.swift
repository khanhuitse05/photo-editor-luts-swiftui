//
//  Recipe.swift
//  colorful-room
//
//  Created by Ping9 on 28/06/2022.
//

import Foundation
import Observation
import PixelEnginePackage
import SwiftUI
import CoreImage

@MainActor
@Observable
public class Recipe {

    public let data: RecipeObject
    /// Mirrors `data.recipeName` so renames refresh the UI (Core Data objects aren't observable).
    var name: String
    var snapshot: EditSnapshot
    public var preview: UIImage?

    init(data: RecipeObject) {
        self.data = data
        self.name = data.recipeName ?? "Recipe"
        self.snapshot = EditSnapshot(recipe: data)
    }

    /// Renders a thumbnail of this recipe applied to `image`, off the main thread.
    nonisolated static func renderPreview(_ snapshot: EditSnapshot, on image: CIImage) -> CGImage? {
        guard let output = snapshot.apply(to: image) else { return nil }
        return sharedContext.createCGImage(output, from: image.extent)
    }
}
