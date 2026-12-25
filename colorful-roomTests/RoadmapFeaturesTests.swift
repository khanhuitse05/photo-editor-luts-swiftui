//
//  RoadmapFeaturesTests.swift
//  colorful-roomTests
//
//  Film grain & light leaks, auto-enhance mapping, recent LUTs, export extras, Shortcuts photo
//  processing, premium looks and the video look.
//

import CoreData
import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers
@preconcurrency import PixelEnginePackage
import XCTest
@testable import colorful_room

final class RoadmapFeaturesTests: XCTestCase {

    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, width: CGFloat = 64, height: CGFloat = 64) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: sRGB)!)
            .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// RGBA floats (sRGB) for every pixel of `image`.
    private func pixels(of image: CIImage) -> [Float] {
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var data = [Float](repeating: 0, count: width * height * 4)
        CIContext().render(
            image, toBitmap: &data, rowBytes: width * 16,
            bounds: image.extent, format: .RGBAf, colorSpace: sRGB
        )
        return data
    }

    private func mean(_ values: [Float], channel: Int) -> Float {
        let picked = stride(from: channel, to: values.count, by: 4).map { values[$0] }
        return picked.reduce(0, +) / Float(picked.count)
    }

    private func jpegData(width: Int = 48, height: Int = 32) -> Foundation.Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: {
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1
            return f
        }())
        return renderer.jpegData(withCompressionQuality: 0.9) { context in
            UIColor(red: 0.6, green: 0.4, blue: 0.3, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    // MARK: - Grain & light leaks

    func testGrainAddsNoiseButKeepsAverageBrightness() {
        let gray = solid(0.5, 0.5, 0.5)
        let grain = FilterGrain(amount: 1, size: 0)
        let output = grain.apply(to: gray, sourceImage: gray)
        XCTAssertEqual(output.extent, gray.extent)

        let values = pixels(of: output)
        let reds = stride(from: 0, to: values.count, by: 4).map { values[$0] }
        XCTAssertGreaterThan((reds.max() ?? 0) - (reds.min() ?? 0), 0.05, "grain should vary pixel to pixel")
        XCTAssertEqual(mean(values, channel: 0), 0.5, accuracy: 0.06, "grain shouldn't shift exposure")
        // Monochrome: every channel moves together.
        for i in stride(from: 0, to: values.count, by: 4) {
            XCTAssertEqual(values[i], values[i + 1], accuracy: 0.002)
            XCTAssertEqual(values[i], values[i + 2], accuracy: 0.002)
        }
    }

    func testGrainIsDeterministicAndSeedMovesIt() {
        let gray = solid(0.5, 0.5, 0.5, width: 16, height: 16)
        var grain = FilterGrain(amount: 0.8, size: 0.3)
        let first = pixels(of: grain.apply(to: gray, sourceImage: gray))
        let again = pixels(of: grain.apply(to: gray, sourceImage: gray))
        XCTAssertEqual(first, again)
        grain.seed = 7
        XCTAssertNotEqual(first, pixels(of: grain.apply(to: gray, sourceImage: gray)))
    }

    func testGrainScaleIsRelativeToImageSize() {
        let small = FilterGrain.grainScale(size: 0.5, longestEdge: 1500)
        let large = FilterGrain.grainScale(size: 0.5, longestEdge: 6000)
        XCTAssertEqual(large / small, 4, accuracy: 0.001)
        XCTAssertLessThan(FilterGrain.grainScale(size: 0, longestEdge: 3000), FilterGrain.grainScale(size: 1, longestEdge: 3000))
    }

    func testLightLeakOnlyBrightensAndTintsItsCorner() {
        let dark = solid(0.1, 0.1, 0.1)
        let leak = FilterLightLeak(amount: 1, style: .amber)
        let values = pixels(of: leak.apply(to: dark, sourceImage: dark))
        // Amber glows from the top-left. Bitmap rows run top to bottom.
        let width = 64
        let topLeft = 0
        let bottomRight = ((63 * width) + 63) * 4
        XCTAssertGreaterThan(values[topLeft], 0.3)
        XCTAssertGreaterThan(values[topLeft], values[topLeft + 2], "amber is warmer than it is blue")
        XCTAssertLessThan(values[bottomRight], values[topLeft])
        for i in stride(from: 0, to: values.count, by: 4) {
            XCTAssertGreaterThanOrEqual(values[i], 0.099, "screen blending never darkens")
        }
    }

    func testSnapshotRoundTripsGrainAndLightLeak() throws {
        var snapshot = EditSnapshot()
        snapshot.grainAmount = 0.4
        snapshot.grainSize = 0.8
        snapshot.lightLeakAmount = 0.6
        snapshot.lightLeakStyle = .prism
        XCTAssertFalse(snapshot.isIdentity)

        let decoded = try JSONDecoder().decode(EditSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded, snapshot)

        var filters = EditingStack.Edit.Filters()
        snapshot.filtersUpdate()(&filters)
        XCTAssertEqual(filters.grain, FilterGrain(amount: 0.4, size: 0.8))
        XCTAssertEqual(filters.lightLeak, FilterLightLeak(amount: 0.6, style: .prism))
        XCTAssertEqual(EditSnapshot(filters: filters), snapshot)
    }

    func testOlderPayloadsDecodeWithoutGrain() throws {
        let json = #"{"contrast":0.1,"lutIdentifier":"basic-1","lutAmount":1}"#
        let decoded = try JSONDecoder().decode(EditSnapshot.self, from: Foundation.Data(json.utf8))
        XCTAssertEqual(decoded.grainAmount, 0)
        XCTAssertEqual(decoded.grainSize, 0.5)
        XCTAssertEqual(decoded.lightLeakAmount, 0)
        XCTAssertEqual(decoded.lightLeakStyle, .amber)
    }

    func testGrainSizeAloneIsStillIdentity() {
        var snapshot = EditSnapshot()
        snapshot.grainSize = 0.9
        snapshot.lightLeakStyle = .haze
        XCTAssertTrue(snapshot.isIdentity)
    }

    func testLUTExportLeavesOutGrainAndLeaks() {
        var snapshot = EditSnapshot()
        snapshot.grainAmount = 0.5
        snapshot.lightLeakAmount = 0.5
        let colorOnly = LookLUTExporter.colorOnly(snapshot)
        XCTAssertEqual(colorOnly.grainAmount, 0)
        XCTAssertEqual(colorOnly.lightLeakAmount, 0)
        XCTAssertEqual(LookLUTExporter.omittedEdits(in: snapshot).count, 2)
    }

    @MainActor
    func testRecipeStoresGrainAndLightLeak() throws {
        let container = PersistenceController(inMemory: true).container
        let recipe = RecipeObject(context: container.viewContext)
        var snapshot = EditSnapshot()
        snapshot.grainAmount = 0.3
        snapshot.grainSize = 0.2
        snapshot.lightLeakAmount = 0.7
        snapshot.lightLeakStyle = .rose
        snapshot.write(to: recipe)
        try container.viewContext.save()
        XCTAssertEqual(EditSnapshot(recipe: recipe), snapshot)
    }

    // MARK: - Auto-enhance

    func testAutoEnhanceMapsCoreImageSuggestions() {
        let tone = CIFilter(name: "CIToneCurve")!
        tone.setValue(CIVector(x: 0, y: 0.05), forKey: "inputPoint0")
        tone.setValue(CIVector(x: 0.25, y: 0.3), forKey: "inputPoint1")
        tone.setValue(CIVector(x: 0.5, y: 0.55), forKey: "inputPoint2")
        tone.setValue(CIVector(x: 0.75, y: 0.8), forKey: "inputPoint3")
        tone.setValue(CIVector(x: 1, y: 1), forKey: "inputPoint4")
        let hs = CIFilter(name: "CIHighlightShadowAdjust")!
        hs.setValue(0.7, forKey: "inputHighlightAmount")
        hs.setValue(0.4, forKey: "inputShadowAmount")
        let vibrance = CIFilter(name: "CIVibrance")!
        vibrance.setValue(0.5, forKey: "inputAmount")

        let result = AutoEnhancer.enhancement(from: [tone, hs, vibrance, CIFilter(name: "CIFaceBalance")!])
        XCTAssertEqual(result.toneCurve?.count, 5)
        XCTAssertEqual(result.highlights ?? 0, 0.3, accuracy: 0.0001)
        XCTAssertEqual(result.shadows ?? 0, 0.4, accuracy: 0.0001)
        XCTAssertEqual(result.saturation ?? 0, 0.175, accuracy: 0.0001)

        var filters = EditingStack.Edit.Filters()
        var vignette = FilterVignette()
        vignette.value = 0.5
        filters.vignette = vignette
        result.apply(to: &filters)
        XCTAssertEqual(filters.highlights?.value ?? 0, 0.3, accuracy: 0.0001)
        XCTAssertNotNil(filters.curves)
        XCTAssertEqual(filters.vignette, vignette, "Auto keeps unrelated edits")
    }

    func testAutoEnhanceIgnoresNeutralSuggestions() {
        let tone = CIFilter(name: "CIToneCurve")! // defaults are the identity curve
        let hs = CIFilter(name: "CIHighlightShadowAdjust")!
        hs.setValue(1, forKey: "inputHighlightAmount")
        hs.setValue(0, forKey: "inputShadowAmount")
        XCTAssertTrue(AutoEnhancer.enhancement(from: [tone, hs]).isEmpty)
    }

    // MARK: - Recent LUTs

    func testRecentLUTOrderingAndCapacity() {
        var list: [String] = []
        for i in 0..<12 { list = RecentLUTsManager.inserting("lut-\(i)", into: list) }
        XCTAssertEqual(list.count, RecentLUTsManager.capacity)
        XCTAssertEqual(list.first, "lut-11")
        list = RecentLUTsManager.inserting("lut-8", into: list)
        XCTAssertEqual(list.first, "lut-8")
        XCTAssertEqual(list.filter { $0 == "lut-8" }.count, 1)
    }

    @MainActor
    func testRecentLUTsDisplayOrderDoesNotReshuffle() {
        let defaults = UserDefaults(suiteName: "RoadmapFeaturesTests-\(UUID().uuidString)")!
        let recents = RecentLUTsManager(defaults: defaults)
        recents.record("a")
        recents.record("b")
        XCTAssertEqual(recents.displayed, ["b", "a"])
        recents.record("a") // re-applied: true order changes, the strip doesn't
        XCTAssertEqual(recents.identifiers, ["a", "b"])
        XCTAssertEqual(recents.displayed, ["b", "a"])
        recents.refreshDisplayOrder()
        XCTAssertEqual(recents.displayed, ["a", "b"])
        recents.remove("a")
        XCTAssertEqual(RecentLUTsManager(defaults: defaults).identifiers, ["b"], "persisted")
    }

    // MARK: - Export extras

    func testBorderSizes() {
        let size = CGSize(width: 4000, height: 3000)
        XCTAssertEqual(ExportDecorator.decoratedSize(for: size, border: .none), size)
        XCTAssertEqual(ExportDecorator.decoratedSize(for: size, border: .thin), CGSize(width: 4120, height: 3120))
        XCTAssertEqual(ExportDecorator.decoratedSize(for: size, border: .instant), CGSize(width: 4360, height: 3840))
    }

    func testDecorationAddsColoredBorderAndKeepsPhoto() {
        let photo = solid(1, 0, 0, width: 100, height: 100)
        var decoration = ExportDecoration()
        decoration.border = .thick
        decoration.borderColor = .black
        let output = ExportDecorator.decorate(photo, with: decoration)
        XCTAssertEqual(output.extent, CGRect(x: 0, y: 0, width: 112, height: 112))
        let values = pixels(of: output)
        XCTAssertLessThan(values[0], 0.1, "corner is border")
        let center = ((56 * 112) + 56) * 4
        XCTAssertGreaterThan(values[center], 0.9, "center is the photo")
    }

    func testWatermarkDrawsOnPhoto() {
        let photo = solid(0, 0, 0, width: 400, height: 300)
        var decoration = ExportDecoration()
        decoration.watermark = true
        decoration.watermarkText = "SnapTune"
        let output = ExportDecorator.decorate(photo, with: decoration)
        XCTAssertEqual(output.extent, photo.extent)
        XCTAssertGreaterThan(pixels(of: output).max() ?? 0, 0.5, "white text appears")

        decoration.watermarkText = "   "
        XCTAssertTrue(decoration.isEmpty)
    }

    // MARK: - Shortcuts processing

    func testLookProcessorAppliesLookAndKeepsSize() throws {
        var snapshot = EditSnapshot()
        snapshot.colorValueBrightness = 0.2
        let output = try XCTUnwrap(LookProcessor.process(jpegData(), snapshot: snapshot, format: .png))
        XCTAssertEqual(output.format, .png)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(output.data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.png.identifier)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 48)
        XCTAssertEqual(image.height, 32)
        XCTAssertNil(LookProcessor.process(Foundation.Data("not an image".utf8), snapshot: snapshot, format: .jpeg))
    }

    func testOutputFilenames() {
        XCTAssertEqual(LookProcessor.outputFilename(for: "IMG_0042.HEIC", format: .jpeg), "IMG_0042-SnapTune.jpg")
        XCTAssertEqual(LookProcessor.outputFilename(for: "", format: .png), "Photo-SnapTune.png")
    }

    // MARK: - Premium looks

    func testPremiumLooksBuildCubesAndAreCataloged() throws {
        let pack = PremiumLooks.proLooks
        XCTAssertEqual(pack.looks.count, 8)
        XCTAssertEqual(Set(pack.looks.map(\.identifier)).count, 8, "identifiers are unique")
        for look in pack.looks {
            XCTAssertEqual(PremiumLooks.pack(for: look.identifier)?.productID, pack.productID)
            XCTAssertNotNil(LUTCatalog.infoByIdentifier[look.identifier])
        }
        XCTAssertNil(PremiumLooks.pack(for: "basic-1"))
        XCTAssertFalse(LUTAccess.isLocked("basic-1"))

        let cube = try XCTUnwrap(PremiumLooks.makeCube(identifier: "pro-silver"))
        let colorful = solid(0.8, 0.2, 0.1)
        let values = pixels(of: cube.apply(to: colorful, sourceImage: colorful))
        XCTAssertEqual(values[0], values[1], accuracy: 0.01, "Silver is black and white")
        XCTAssertEqual(values[1], values[2], accuracy: 0.01)
    }

    // MARK: - Video

    func testMotionLookDropsSubjectMaskOnly() {
        var snapshot = EditSnapshot()
        snapshot.maskTarget = .subject
        snapshot.lutIdentifier = "basic-1"
        snapshot.grainAmount = 0.3
        let motion = VideoLookRenderer.motionLook(snapshot)
        XCTAssertNil(motion.maskTarget)
        XCTAssertEqual(motion.lutIdentifier, "basic-1")
        XCTAssertEqual(motion.grainAmount, 0.3)
    }

    func testVideoFramesMatchPhotoRendering() {
        var snapshot = EditSnapshot()
        snapshot.saturation = -1
        let frame = solid(0.8, 0.2, 0.1, width: 8, height: 8)
        let video = pixels(of: VideoLookRenderer.render(frame, filters: snapshot.makeFilters(), time: 1.5))
        let photo = pixels(of: snapshot.apply(to: frame)!)
        for (a, b) in zip(video, photo) {
            XCTAssertEqual(a, b, accuracy: 0.001)
        }
    }
}
