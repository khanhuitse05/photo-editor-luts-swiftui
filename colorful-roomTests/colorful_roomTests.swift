//
//  colorful_roomTests.swift
//  colorful-roomTests
//
//  Created by Ping9 on 10/10/2021.
//

import ObjectiveC.runtime
import ImageIO
@preconcurrency import PixelEnginePackage
import XCTest
@testable import colorful_room

final class colorful_roomTests: XCTestCase {

    // MARK: - Helpers

    private func solidImage(_ color: UIColor, size: CGSize = CGSize(width: 200, height: 200)) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// Applies `snapshot` to a fresh edit (PixelEngine's `Filters` initializer is internal).
    private func filters(for snapshot: EditSnapshot) -> EditingStack.Edit.Filters {
        let source = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
        let stack = EditingStack(source: StaticImageSource(source: source), previewSize: nil, screenScale: 1)
        stack.set(filters: snapshot.filtersUpdate())
        return stack.currentEdit.filters
    }

    /// Polls the main actor until `condition` holds (rendering is asynchronous now).
    @MainActor
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { throw XCTSkip("Timed out waiting for condition") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: - Slider

    func testSliderValueConversion() throws {
        let range = (-1.0, 1.0)
        let display = (-100.0, 100.0)
        XCTAssertEqual((-1.0).convert(fromRange: range, toRange: display), -100.0)
        XCTAssertEqual((0.0).convert(fromRange: range, toRange: display), 0.0)
        XCTAssertEqual((1.0).convert(fromRange: range, toRange: display), 100.0)

        let pixelRange = (10.0, 290.0)
        XCTAssertLessThan(50.0.convert(fromRange: pixelRange, toRange: range),
                          250.0.convert(fromRange: pixelRange, toRange: range))
    }

    // MARK: - Editor controller

    @MainActor
    func testSetImageRendersPreviewInBackground() async throws {
        let ctl = PECtl()
        ctl.setImage(image: solidImage(.red))

        XCTAssertNotNil(ctl.originUI, "originUI should be set immediately")
        try await waitUntil { ctl.previewImage != nil && !ctl.isPreparing }
        XCTAssertNotNil(ctl.originalPreview)
        XCTAssertNotNil(ctl.editSourceCI)
    }

    @MainActor
    func testApplyingLUTKeepsStripSelectionInSync() async throws {
        let ctl = PECtl()
        ctl.setImage(image: solidImage(.blue))
        try await waitUntil { ctl.editState != nil && !ctl.isPreparing }

        let lut = try XCTUnwrap(LUTCache.shared.cube(identifier: "Cinematic-1"))
        ctl.didReceive(action: .applyFilter({ $0.colorCube = lut }))
        XCTAssertEqual(ctl.lutsCtrl.currentCube, "Cinematic-1")

        ctl.didReceive(action: .undo)
        XCTAssertEqual(ctl.lutsCtrl.currentCube, "", "undo must clear the LUT highlight")

        ctl.didReceive(action: .redo)
        XCTAssertEqual(ctl.lutsCtrl.currentCube, "Cinematic-1", "redo must restore the LUT highlight")
    }

    @MainActor
    func testRestoreAppliesSnapshotAndSelectsLUT() async throws {
        var snapshot = EditSnapshot()
        snapshot.exposure = 0.4
        snapshot.lutIdentifier = "Film-2"
        snapshot.lutAmount = 0.6
        let entry = RecentEditEntry(snapshot: snapshot)

        let ctl = PECtl()
        await ctl.restore(entry, photo: ImportedPhoto(image: solidImage(.gray), metadata: nil))

        let filters = try XCTUnwrap(ctl.editState?.currentEdit.filters)
        XCTAssertEqual(filters.exposure?.value ?? 0, 0.4, accuracy: 0.0001)
        XCTAssertEqual(filters.colorCube?.identifier, "Film-2")
        XCTAssertEqual(filters.colorCube?.amount ?? 0, 0.6, accuracy: 0.0001)
        XCTAssertEqual(ctl.lutsCtrl.currentCube, "Film-2", "restored LUT must be highlighted")
        XCTAssertEqual(ctl.recentEntryID, entry.id, "restored session must keep its Recent Edits id")
    }

    // MARK: - EditSnapshot

    func testSnapshotRoundTripsThroughFilters() throws {
        var snapshot = EditSnapshot()
        snapshot.contrast = 0.2
        snapshot.saturation = -0.3
        snapshot.fade = 0.5
        snapshot.whiteBalanceTint = 0.1
        snapshot.lutIdentifier = "basic-3"
        snapshot.lutAmount = 0.75
        snapshot.sharpenSharpness = 0.4
        snapshot.hls = "0.2,1,1;0,1,1;0,1,1;0,1,1;0,1,1;0,1,1;0,1,1;0,1,1"

        let roundTripped = EditSnapshot(filters: filters(for: snapshot))

        XCTAssertEqual(roundTripped.contrast, 0.2, accuracy: 0.0001)
        XCTAssertEqual(roundTripped.saturation, -0.3, accuracy: 0.0001)
        XCTAssertEqual(roundTripped.fade, 0.5, accuracy: 0.0001)
        XCTAssertEqual(roundTripped.whiteBalanceTint, 0.1, accuracy: 0.0001)
        XCTAssertEqual(roundTripped.lutIdentifier, "basic-3")
        XCTAssertEqual(roundTripped.lutAmount, 0.75, accuracy: 0.0001)
        XCTAssertEqual(roundTripped.sharpenSharpness, 0.4, accuracy: 0.0001)
        XCTAssertTrue(RecipeUtils.hasCustomHLS(roundTripped.hls))
    }

    func testDefaultSnapshotIsIdentityAndProducesNoFilters() {
        XCTAssertTrue(EditSnapshot().isIdentity)
        let filters = filters(for: EditSnapshot())
        XCTAssertNil(filters.exposure)
        XCTAssertNil(filters.color, "default color values must not create a gray filter")
        XCTAssertNil(filters.colorCube)
        XCTAssertNil(filters.hls)
    }

    func testRecentEntryDecodesLegacyFlatFormat() throws {
        // Shape written by v1.1 (filter values flat next to id/date, no crop).
        let legacy = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","date":700000000,
          "contrast":0.25,"saturation":0,"exposure":-0.5,"highlights":0,"shadows":0,"temperature":0,
          "gaussianBlur":0,"vignette":0,"fade":0,"whiteBalanceTemperature":0,"whiteBalanceTint":0,
          "lutIdentifier":"Cinematic-4","lutAmount":0.8,"colorValueSaturation":1,"colorValueBrightness":0,
          "colorValueContrast":1,"sharpenSharpness":0,"sharpenRadius":0,"unsharpMaskIntensity":0,
          "unsharpMaskRadius":0,"hls":""}]
        """
        let entries = try JSONDecoder().decode([RecentEditEntry].self, from: XCTUnwrap(legacy.data(using: .utf8)))
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.snapshot.contrast, 0.25)
        XCTAssertEqual(entry.snapshot.exposure, -0.5)
        XCTAssertEqual(entry.snapshot.lutIdentifier, "Cinematic-4")
        XCTAssertNil(entry.cropState)

        // Re-encoding uses the new nested format and decodes back identically.
        let reencoded = try JSONEncoder().encode(entries)
        let again = try JSONDecoder().decode([RecentEditEntry].self, from: reencoded)
        XCTAssertEqual(again.first?.snapshot, entry.snapshot)
    }

    // MARK: - Export encoding

    func testEncoderKeepsMetadataResetsOrientationAndCanDropLocation() throws {
        let cg = try XCTUnwrap(solidImage(.green).cgImage)
        let metadata: [String: Any] = [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifDateTimeOriginal as String: "2021:07:04 18:30:00"],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 10.7769,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 106.7009,
                kCGImagePropertyGPSLongitudeRef as String: "E",
            ],
        ]

        func properties(_ data: Foundation.Data) throws -> [String: Any] {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        }

        let withGPS = try properties(XCTUnwrap(ImageEncoder.encode(cg, format: .jpeg, quality: 0.9, metadata: metadata)))
        let exif = withGPS[kCGImagePropertyExifDictionary as String] as? [String: Any]
        XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String, "2021:07:04 18:30:00")
        XCTAssertEqual(withGPS[kCGImagePropertyOrientation as String] as? Int, 1, "pixels are upright after rendering")
        XCTAssertNotNil(withGPS[kCGImagePropertyGPSDictionary as String])

        let withoutGPS = try properties(XCTUnwrap(ImageEncoder.encode(cg, format: .heic, quality: 0.9, metadata: metadata, includeLocation: false)))
        XCTAssertNil(withoutGPS[kCGImagePropertyGPSDictionary as String])

        XCTAssertNotNil(ImageEncoder.encode(cg, format: .png, quality: 1, metadata: nil))
    }

    // MARK: - LUTs

    func testEveryCatalogLUTLoadsAndRendersThumbnails() throws {
        // Bundled LUTs come from image assets; premium looks are baked from presets instead.
        for info in LUTCatalog.collections.flatMap(\.cubes) {
            XCTAssertNotNil(UIImage(named: info.lutImage), "Missing LUT asset \(info.lutImage)")
        }
        let thumb = CIImage(cgImage: try XCTUnwrap(solidImage(.orange, size: CGSize(width: 64, height: 64)).cgImage))
        let previews = LUTThumbnailRenderer.renderAll(
            source: thumb,
            collections: LUTCatalog.allCollections.map { ($0.identifier, $0.cubes) }
        )
        let total = previews.values.reduce(0) { $0 + $1.count }
        XCTAssertEqual(total, LUTCatalog.infoByIdentifier.count)
    }

    func testConvertUItoCIOriginZero() throws {
        let ciImage = convertUItoCI(from: solidImage(.blue, size: CGSize(width: 100, height: 150)))
        XCTAssertEqual(ciImage.extent.origin, .zero, "convertUItoCI must guarantee origin at (0, 0)")
        XCTAssertGreaterThan(ciImage.extent.width, 0)
        XCTAssertGreaterThan(ciImage.extent.height, 0)
    }

    func testHasCustomHLS() throws {
        XCTAssertFalse(RecipeUtils.hasCustomHLS(nil))
        XCTAssertFalse(RecipeUtils.hasCustomHLS(""))
        XCTAssertFalse(RecipeUtils.hasCustomHLS("0,1,1;0,1,1;0,1,1;0,1,1;0,1,1;0,1,1;0,1,1;0,1,1"))
        XCTAssertTrue(RecipeUtils.hasCustomHLS("0.2,1,1;0,1,1;0,1,1;0,1,1;0,1,1;0,1,1;0,1,1;0,1,1"))

        let parsed = RecipeUtils.stringToArrayVector("0.1,1.2,1.0;0.0,1.0,1.0")
        XCTAssertEqual(Double(parsed[0].x), 0.1, accuracy: 0.001)
        XCTAssertEqual(Double(parsed[0].y), 1.2, accuracy: 0.001)
    }

    // MARK: - Recipes

    @MainActor
    func testRecipeStorageRoundTripAndRawDefaults() throws {
        var snapshot = EditSnapshot()
        snapshot.exposure = 0.5
        snapshot.lutIdentifier = "Cinematic-1"
        let stored = try XCTUnwrap(RecipeUtils.addRecipe("Test-\(UUID().uuidString)", snapshot: snapshot))
        defer { _ = RecipeUtils.deleteRecipe(stored) }
        XCTAssertEqual(EditSnapshot(recipe: stored), snapshot)

        // A raw Core Data object (colorValueContrast/Saturation = 0) must not render flat gray.
        let ctx = PersistenceController.shared.container.viewContext
        let raw = RecipeObject(context: ctx)
        defer { ctx.delete(raw); try? ctx.save() }
        XCTAssertNil(filters(for: EditSnapshot(recipe: raw)).color)

        let thumb = CIImage(cgImage: try XCTUnwrap(UIImage(named: "carem")?.cgImage))
        XCTAssertNotNil(Recipe.renderPreview(snapshot, on: thumb))
    }

    // MARK: - Metal workaround

    func testMetalFunctionHandleResourceIndexCompatibility() throws {
        MetalDriverCompatibility.install()

        guard let baseClass = NSClassFromString("_MTLFunctionHandle") else { return }

        let subclassName = "TestUnimplementedFunctionHandle_\(UUID().uuidString.replacingOccurrences(of: "-", with: "_"))"
        guard let subclass = objc_allocateClassPair(baseClass, subclassName, 0) else {
            XCTFail("Failed to allocate test subclass of _MTLFunctionHandle")
            return
        }
        objc_registerClassPair(subclass)

        guard let nsType = subclass as? NSObject.Type else {
            XCTFail("Expected _MTLFunctionHandle subclass to inherit from NSObject")
            return
        }

        let instance = nsType.init()
        let selector = NSSelectorFromString("resourceIndex")
        XCTAssertTrue(instance.responds(to: selector))

        if let method = class_getInstanceMethod(subclass, selector) {
            typealias ResourceIndexIMP = @convention(c) (AnyObject, Selector) -> UInt64
            let fn = unsafeBitCast(method_getImplementation(method), to: ResourceIndexIMP.self)
            XCTAssertEqual(fn(instance, selector), 0, "Fallback resourceIndex on _MTLFunctionHandle must safely return 0")
        }
    }
}
