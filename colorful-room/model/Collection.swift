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
    let cubeInfos: [FilterColorCubeInfo]
    var cubePreviews: [LUTPreview] = []

    init(info: LUTCollectionInfo) {
        self.name = info.name
        self.identifier = info.identifier
        self.cubeInfos = info.cubes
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

    /// Builds the 64³ color cube from the bundled LUT image. Expensive (~4 MB): prefer `LUTCache`.
    func getFilter() -> FilterColorCube? {
        guard let image = UIImage(named: lutImage) else {
            return nil
        }
        return FilterColorCube(name: name, identifier: identifier, lutImage: image, dimension: 64)
    }
}
