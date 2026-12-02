//
//  Data.swift
//  colorful-room
//
//  Created by macOS on 7/2/20.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import Foundation
import PixelEnginePackage

/// App-wide LUT collections shown in the editor.
@MainActor
@Observable
final class Data {

    static let shared = Data()

    let collections: [Collection]

    private init() {
        collections = LUTCatalog.collections.map(Collection.init(info:))
    }

    /// Looks up a LUT by identifier (cached; safe to call repeatedly).
    func cubeBy(identifier: String) -> FilterColorCube? {
        LUTCache.shared.cube(identifier: identifier)
    }
}
