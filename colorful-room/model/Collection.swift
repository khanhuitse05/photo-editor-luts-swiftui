//
//  Collection.swift
//  colorful-room
//
//  Created by macOS on 7/15/20.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import Foundation
import PixelEnginePackage
import UIKit

/// A named group of LUTs shown in the LUT strip, with the thumbnails rendered for the current photo.
@MainActor
@Observable
public final class Collection {

    public let name: String
    public let identifier: String
    var cubeInfos: [FilterColorCubeInfo]
    var cubePreviews: [LUTPreview] = []

    init(info: LUTCollectionInfo) {
        self.name = info.name
        self.identifier = info.identifier
        self.cubeInfos = info.cubes
    }

    init(name: String, identifier: String, cubeInfos: [FilterColorCubeInfo]) {
        self.name = name
        self.identifier = identifier
        self.cubeInfos = cubeInfos
    }
}

public struct FilterColorCubeInfo: Equatable, Sendable {
    public let name: String
    public let identifier: String
    public let lutImage: String

    public init(name: String, identifier: String, lutImage: String) {
        self.name = name
        self.identifier = identifier
        self.lutImage = lutImage
    }

    /// Builds the color cube from the bundled LUT image (64³) or, for "My LUTs", from the imported
    /// `.cube` file. Expensive (~4 MB): prefer `LUTCache`.
    func getFilter() -> FilterColorCube? {
        if CustomLUTEntry.id(from: identifier) != nil {
            return CustomLUTStore.shared.makeCube(identifier: identifier)
        }
        guard let image = UIImage(named: lutImage) else {
            return nil
        }
        return FilterColorCube(name: name, identifier: identifier, lutImage: image, dimension: 64)
    }
}
