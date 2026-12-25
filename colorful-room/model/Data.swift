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

    static let myLUTsIdentifier = "MyLUTs"

    /// The user's imported `.cube` LUTs; kept in sync by `CustomLUTLibrary`.
    let myLUTs: Collection
    let builtIn: [Collection]

    /// "My LUTs" first, then the bundled collections.
    var collections: [Collection] { [myLUTs] + builtIn }

    private init() {
        myLUTs = Collection(
            name: String(localized: "My LUTs"),
            identifier: Self.myLUTsIdentifier,
            cubeInfos: CustomLUTLibrary.shared.cubeInfos
        )
        builtIn = LUTCatalog.allCollections.map(Collection.init(info:))
    }

    /// Looks up a LUT by identifier (cached; safe to call repeatedly).
    func cubeBy(identifier: String) -> FilterColorCube? {
        LUTCache.shared.cube(identifier: identifier)
    }
}
