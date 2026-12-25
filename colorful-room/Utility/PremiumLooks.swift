//
//  PremiumLooks.swift
//  colorful-room
//
//  The "Pro Looks" premium pack: color grades defined as curve/saturation presets and baked into
//  33³ color cubes on demand (so no extra assets ship with the app). Unlocked by a non-consumable
//  in-app purchase; see `PremiumStore`. Shared with the Photos extension (which only lists free packs).
//
//  To add a pack: give it a product in App Store Connect (and `SnapTune.storekit`), a collection
//  below, and list it in `PremiumLooks.packs`.
//

import Foundation
import CoreImage
@preconcurrency import PixelEnginePackage

struct PremiumPack: Sendable, Identifiable {
    /// App Store product identifier (non-consumable).
    let productID: String
    /// LUT collection identifier.
    let collectionIdentifier: String
    let name: String
    let summary: String
    let looks: [PremiumLook]

    var id: String { productID }

    var collection: LUTCollectionInfo {
        LUTCollectionInfo(
            name: name,
            identifier: collectionIdentifier,
            cubes: looks.map { FilterColorCubeInfo(name: $0.name, identifier: $0.identifier, lutImage: "") }
        )
    }
}

struct PremiumLook: Sendable {
    let identifier: String
    let name: String
    let look: EditSnapshot
}

enum PremiumLooks {

    /// Lattice points per axis for baked premium looks.
    static let cubeSize = 33

    static let proLooks = PremiumPack(
        productID: "com.khanhuitse05.snaptune.pack.prolooks",
        collectionIdentifier: "ProLooks",
        name: String(localized: "Pro Looks"),
        summary: String(localized: "Eight cinematic grades: teal & orange, bleach bypass, cross-process, matte, golden hour, Nordic, silver and pastel."),
        looks: [
            look("pro-teal-orange", String(localized: "Teal Orange"), saturation: 0.15,
                 rgb: [(0, 0), (0.25, 0.22), (0.75, 0.8), (1, 1)],
                 red: [(0, 0), (0.5, 0.54), (1, 1)],
                 green: [(0, 0.03), (1, 0.98)],
                 blue: [(0, 0.1), (0.5, 0.46), (1, 0.88)]),
            look("pro-bleach", String(localized: "Bleach"), saturation: -0.5,
                 rgb: [(0, 0), (0.25, 0.17), (0.75, 0.86), (1, 1)]),
            look("pro-cross", String(localized: "Cross"), saturation: 0.1,
                 red: [(0, 0), (0.25, 0.17), (0.75, 0.86), (1, 1)],
                 green: [(0, 0), (0.3, 0.25), (0.7, 0.78), (1, 1)],
                 blue: [(0, 0.16), (1, 0.8)]),
            look("pro-matte", String(localized: "Matte"), saturation: -0.15,
                 rgb: [(0, 0.1), (0.5, 0.52), (1, 0.93)]),
            look("pro-golden", String(localized: "Golden"), saturation: 0.1,
                 red: [(0, 0.02), (0.5, 0.57), (1, 1)],
                 green: [(0, 0), (0.5, 0.52), (1, 0.97)],
                 blue: [(0, 0), (0.5, 0.43), (1, 0.84)]),
            look("pro-nordic", String(localized: "Nordic"), saturation: -0.3,
                 rgb: [(0, 0.06), (1, 0.97)],
                 red: [(0, 0), (0.5, 0.47), (1, 0.95)],
                 blue: [(0, 0.06), (0.5, 0.54), (1, 1)]),
            look("pro-silver", String(localized: "Silver"), saturation: -1,
                 rgb: [(0, 0.02), (0.25, 0.17), (0.75, 0.87), (1, 1)]),
            look("pro-pastel", String(localized: "Pastel"), saturation: -0.2,
                 rgb: [(0, 0.12), (0.5, 0.56), (1, 0.95)],
                 red: [(0, 0.03), (1, 1)],
                 blue: [(0, 0.06), (1, 0.97)]),
        ]
    )

    static let packs: [PremiumPack] = [proLooks]

    private static let lookByIdentifier: [String: (PremiumPack, PremiumLook)] = {
        var map: [String: (PremiumPack, PremiumLook)] = [:]
        for pack in packs {
            for look in pack.looks { map[look.identifier] = (pack, look) }
        }
        return map
    }()

    /// The pack a LUT belongs to, or nil for free LUTs.
    static func pack(for identifier: String) -> PremiumPack? {
        lookByIdentifier[identifier]?.0
    }

    /// Bakes a premium look into a color cube (~0.6 MB). Nil for any other identifier. Safe from any thread.
    static func makeCube(identifier: String) -> FilterColorCube? {
        guard let (_, look) = lookByIdentifier[identifier],
              let filter = LookLattice.makeFilter(for: look.look, size: cubeSize) else { return nil }
        return FilterColorCube(name: look.name, identifier: look.identifier, filter: filter)
    }

    private static func look(
        _ identifier: String,
        _ name: String,
        saturation: Double = 0,
        rgb: [(Double, Double)]? = nil,
        red: [(Double, Double)]? = nil,
        green: [(Double, Double)]? = nil,
        blue: [(Double, Double)]? = nil
    ) -> PremiumLook {
        func curve(_ points: [(Double, Double)]?) -> ToneCurve {
            points.map { ToneCurve(points: $0.map { CurvePoint(x: $0.0, y: $0.1) }) } ?? .identity
        }
        var curves = FilterToneCurve()
        curves.rgb = curve(rgb)
        curves.red = curve(red)
        curves.green = curve(green)
        curves.blue = curve(blue)
        var snapshot = EditSnapshot()
        snapshot.saturation = saturation
        snapshot.curves = curves.isIdentity ? nil : curves
        return PremiumLook(identifier: identifier, name: name, look: snapshot)
    }
}
