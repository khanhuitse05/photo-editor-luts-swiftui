//
//  LUTCache.swift
//  colorful-room
//
//  The built-in LUT catalog plus a small, thread-safe cache of color-cube filters.
//  Shared with the Photos editing extension.
//
//  Each 64³ color cube holds ~4 MB of float data, so the full catalog would cost ~140 MB if
//  every cube stayed alive. Thumbnails therefore build cubes transiently, and only the few
//  cubes actually applied to a photo are kept in a small LRU cache.
//

import Foundation
import UIKit
import CoreImage
@preconcurrency import PixelEnginePackage

// MARK: - Catalog

/// Where the bundled LUT images live: the app bundle, also when running inside an app extension
/// (whose own bundle sits in the app's `PlugIns` folder).
enum LUTResources {
    static let bundle: Bundle = {
        let main = Bundle.main
        guard main.bundleURL.pathExtension == "appex" else { return main }
        let appURL = main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        return Bundle(url: appURL) ?? main
    }()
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
        if PremiumLooks.pack(for: identifier) != nil {
            return PremiumLooks.makeCube(identifier: identifier)
        }
        guard let image = UIImage(named: lutImage, in: LUTResources.bundle, with: nil) else {
            return nil
        }
        return FilterColorCube(name: name, identifier: identifier, lutImage: image, dimension: 64)
    }
}

struct LUTCollectionInfo: Sendable {
    let name: String
    let identifier: String
    let cubes: [FilterColorCubeInfo]
}

enum LUTCatalog {
    static let collections: [LUTCollectionInfo] = [
        make(name: "Basic", identifier: "Basic", count: 10) { ("A\($0)", "basic-\($0)", "lut-\($0)") },
        make(name: "Cinematic", identifier: "Cinematic", count: 10) { ("C\($0)", "Cinematic-\($0)", "cinematic-\($0)") },
        make(name: "Film", identifier: "Film", count: 3) { ("Film\($0)", "Film-\($0)", "film-\($0)") },
        make(name: "Selfie", identifier: "Selfie", count: 12) { ("Selfie\($0)", "Selfie-\($0)", "selfie-\($0)") },
    ]

    private static func make(
        name: String,
        identifier: String,
        count: Int,
        item: (Int) -> (name: String, identifier: String, asset: String)
    ) -> LUTCollectionInfo {
        let cubes = (1...count).map { i -> FilterColorCubeInfo in
            let v = item(i)
            return FilterColorCubeInfo(name: v.name, identifier: v.identifier, lutImage: v.asset)
        }
        return LUTCollectionInfo(name: name, identifier: identifier, cubes: cubes)
    }

    /// Free collections plus the premium packs (shown locked until purchased).
    static let allCollections: [LUTCollectionInfo] = collections + PremiumLooks.packs.map(\.collection)

    static let infoByIdentifier: [String: FilterColorCubeInfo] = {
        var lookup: [String: FilterColorCubeInfo] = [:]
        for collection in allCollections {
            for cube in collection.cubes { lookup[cube.identifier] = cube }
        }
        return lookup
    }()
}

// MARK: - Cache

final class LUTCache: @unchecked Sendable {

    static let shared = LUTCache()

    /// Cubes kept alive at once (~4 MB each).
    private let capacity = 6
    private let lock = NSLock()
    private var cubes: [String: FilterColorCube] = [:]
    private var recency: [String] = []

    /// Returns the cube for `identifier`, building and caching it on first use. Safe from any thread.
    func cube(identifier: String) -> FilterColorCube? {
        guard !identifier.isEmpty else { return nil }

        if let cached = lock.withLock({ touch(identifier) }) {
            return cached
        }
        let built: FilterColorCube?
        if let info = LUTCatalog.infoByIdentifier[identifier] {
            built = info.getFilter()
        } else {
            // An imported "My LUTs" cube (nil if it has been deleted).
            built = CustomLUTStore.shared.makeCube(identifier: identifier)
        }
        guard let built else { return nil }
        lock.withLock {
            cubes[identifier] = built
            recency.removeAll { $0 == identifier }
            recency.append(identifier)
            while recency.count > capacity {
                cubes.removeValue(forKey: recency.removeFirst())
            }
        }
        return built
    }

    /// Drops a cached cube, e.g. after an imported LUT is renamed or deleted.
    func evict(identifier: String) {
        lock.withLock {
            cubes.removeValue(forKey: identifier)
            recency.removeAll { $0 == identifier }
        }
    }

    private func touch(_ identifier: String) -> FilterColorCube? {
        guard let cube = cubes[identifier] else { return nil }
        recency.removeAll { $0 == identifier }
        recency.append(identifier)
        return cube
    }
}

// MARK: - Thumbnails

/// A rendered LUT thumbnail. Deliberately does *not* retain the 4 MB cube.
struct LUTPreview: Identifiable, @unchecked Sendable {
    let identifier: String
    let name: String
    let image: CGImage
    var id: String { identifier }
}

enum LUTThumbnailRenderer {
    /// Collects results written from `concurrentPerform` workers.
    private final class ResultsBox: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [LUTPreview?]
        init(count: Int) { items = Array(repeating: nil, count: count) }
        func set(_ value: LUTPreview?, at index: Int) { lock.withLock { items[index] = value } }
        func get(_ index: Int) -> LUTPreview? { lock.withLock { items[index] } }
    }

    /// Renders every LUT of `collections` (collection identifier → cubes) over `source`
    /// (already thumbnail-sized), in parallel.
    /// Runs off the main thread; cubes are built transiently and released immediately.
    static func renderAll(source: CIImage, collections: [(String, [FilterColorCubeInfo])]) -> [String: [LUTPreview]] {
        let all = collections.flatMap { collection in
            collection.1.map { (collection.0, $0) }
        }
        guard !all.isEmpty else { return [:] }
        let results = ResultsBox(count: all.count)

        DispatchQueue.concurrentPerform(iterations: all.count) { index in
            let info = all[index].1
            let preview: LUTPreview? = autoreleasepool {
                guard let cube = info.getFilter() else { return nil }
                let output = cube.apply(to: source, sourceImage: source)
                guard let cg = sharedContext.createCGImage(output, from: source.extent) else { return nil }
                return LUTPreview(identifier: info.identifier, name: info.name, image: cg)
            }
            results.set(preview, at: index)
        }

        var grouped: [String: [LUTPreview]] = [:]
        for (index, entry) in all.enumerated() {
            if let preview = results.get(index) {
                grouped[entry.0, default: []].append(preview)
            }
        }
        return grouped
    }
}
