//
//  LookSharingAndMaskingTests.swift
//  colorful-roomTests
//
//  Tone curves and subject masking in the edit model, recipe files, "Export as LUT", Photos
//  adjustment data and the Core Data recipe bridge.
//

import CoreData
import CoreImage
import Photos
import UIKit
@preconcurrency import PixelEnginePackage
import XCTest
@testable import colorful_room

final class LookSharingAndMaskingTests: XCTestCase {

    // MARK: - Helpers

    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, size: CGFloat = 8) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: sRGB)!)
            .cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
    }

    /// The sRGB-encoded color of the pixel at (x, y).
    private func pixel(of image: CIImage, x: Int = 0, y: Int = 0) -> (Float, Float, Float) {
        var bytes = [Float](repeating: 0, count: 4)
        CIContext().render(
            image, toBitmap: &bytes, rowBytes: 16,
            bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: sRGB
        )
        return (bytes[0], bytes[1], bytes[2])
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func cubeText(size: Int, transform: (Float, Float, Float) -> (Float, Float, Float)) -> String {
        var lines = ["TITLE \"Test\"", "LUT_3D_SIZE \(size)"]
        let last = Float(size - 1)
        for b in 0..<size { for g in 0..<size { for r in 0..<size {
            let v = transform(Float(r) / last, Float(g) / last, Float(b) / last)
            lines.append("\(v.0) \(v.1) \(v.2)")
        } } }
        return lines.joined(separator: "\n")
    }

    private var invertCurves: FilterToneCurve {
        var curves = FilterToneCurve()
        curves.rgb = ToneCurve(points: [CurvePoint(x: 0, y: 1), CurvePoint(x: 1, y: 0)])
        return curves
    }

    // MARK: - Edit model

    func testSnapshotRoundTripsCurvesAndMask() throws {
        var snapshot = EditSnapshot()
        snapshot.exposure = 0.3
        snapshot.curves = invertCurves
        snapshot.maskTarget = .background

        let decoded = try JSONDecoder().decode(EditSnapshot.self, from: try JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded, snapshot)

        // Through PixelEngine's filters and back.
        let stack = EditingStack(source: StaticImageSource(source: solid(1, 0, 0)), previewSize: nil, screenScale: 1)
        stack.set(filters: snapshot.filtersUpdate())
        XCTAssertEqual(stack.currentEdit.filters.mask?.target, .background)
        XCTAssertEqual(EditSnapshot(filters: stack.currentEdit.filters), snapshot)
    }

    func testOlderPayloadsAndUnknownMaskTargetsDecode() throws {
        let old = try JSONDecoder().decode(EditSnapshot.self, from: Foundation.Data(#"{"contrast":0.1}"#.utf8))
        XCTAssertNil(old.curves)
        XCTAssertNil(old.maskTarget)
        XCTAssertEqual(old.contrast, 0.1)

        let future = try JSONDecoder().decode(EditSnapshot.self, from: Foundation.Data(#"{"maskTarget":"sky"}"#.utf8))
        XCTAssertNil(future.maskTarget, "unknown targets fall back to the whole photo")
    }

    func testIdentityIgnoresMaskAloneAndFlatCurves() {
        var snapshot = EditSnapshot()
        snapshot.maskTarget = .subject
        snapshot.curves = FilterToneCurve()
        XCTAssertTrue(snapshot.isIdentity)
        snapshot.curves = invertCurves
        XCTAssertFalse(snapshot.isIdentity)
    }

    func testCurvesAreRendered() {
        var snapshot = EditSnapshot()
        snapshot.curves = invertCurves
        let output = snapshot.apply(to: solid(0.2, 0.2, 0.2))!
        let (r, g, b) = pixel(of: output)
        XCTAssertEqual(r, 0.8, accuracy: 0.02)
        XCTAssertEqual(g, 0.8, accuracy: 0.02)
        XCTAssertEqual(b, 0.8, accuracy: 0.02)
    }

    func testMaskLimitsEditsToSubjectOrBackground() throws {
        // Left half is "subject".
        let size: CGFloat = 16
        let mask = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: size / 2, height: size))
            .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: size, height: size)))
        MaskProvider.shared.setProvider { _ in mask }
        addTeardownBlock { SubjectMasker.install() }

        let source = solid(0.5, 0.5, 0.5, size: size)
        var snapshot = EditSnapshot()
        snapshot.curves = FilterToneCurve()
        snapshot.curves!.rgb = ToneCurve(points: [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 0)]) // to black

        snapshot.maskTarget = .subject
        var output = try XCTUnwrap(snapshot.apply(to: source))
        XCTAssertEqual(pixel(of: output, x: 2, y: 8).0, 0, accuracy: 0.02, "subject is edited")
        XCTAssertEqual(pixel(of: output, x: 13, y: 8).0, 0.5, accuracy: 0.02, "background keeps the original")

        snapshot.maskTarget = .background
        output = try XCTUnwrap(snapshot.apply(to: source))
        XCTAssertEqual(pixel(of: output, x: 2, y: 8).0, 0.5, accuracy: 0.02, "subject keeps the original")
        XCTAssertEqual(pixel(of: output, x: 13, y: 8).0, 0, accuracy: 0.02, "background is edited")
    }

    func testMissingSubjectLeavesEditsOnWholePhoto() throws {
        MaskProvider.shared.setProvider { _ in nil }
        addTeardownBlock { SubjectMasker.install() }
        var snapshot = EditSnapshot()
        snapshot.curves = FilterToneCurve()
        snapshot.curves!.rgb = ToneCurve(points: [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 0)])
        snapshot.maskTarget = .subject
        let output = try XCTUnwrap(snapshot.apply(to: solid(0.5, 0.5, 0.5)))
        XCTAssertEqual(pixel(of: output).0, 0, accuracy: 0.02)
    }

    // MARK: - Recipe files

    func testRecipeFileRoundTrip() throws {
        var snapshot = EditSnapshot()
        snapshot.saturation = 0.4
        snapshot.lutIdentifier = "Film-2"
        snapshot.curves = invertCurves
        let store = CustomLUTStore(directory: try temporaryDirectory())

        let file = RecipeFile.make(name: "Golden Hour", snapshot: snapshot, store: store)
        XCTAssertNil(file.lut, "built-in LUTs aren't embedded")
        let decoded = try RecipeFile.decode(try file.encoded())
        XCTAssertEqual(decoded, file)
        XCTAssertEqual(decoded.name, "Golden Hour")
    }

    func testRecipeFileRejectsOtherFiles() {
        XCTAssertThrowsError(try RecipeFile.decode(Foundation.Data(#"{"hello":1}"#.utf8))) {
            XCTAssertEqual($0 as? RecipeFile.ReadError, .notARecipe)
        }
        XCTAssertThrowsError(try RecipeFile.decode(Foundation.Data("not json".utf8))) {
            XCTAssertEqual($0 as? RecipeFile.ReadError, .notARecipe)
        }
        let newer = #"{"format":"com.khanhuitse05.snaptune.recipe","version":99,"name":"x","snapshot":{}}"#
        XCTAssertThrowsError(try RecipeFile.decode(Foundation.Data(newer.utf8))) {
            XCTAssertEqual($0 as? RecipeFile.ReadError, .newerVersion)
        }
    }

    func testRecipeWithImportedLUTEmbedsAndReinstallsIt() throws {
        let senderStore = CustomLUTStore(directory: try temporaryDirectory())
        let cube = cubeText(size: 2) { ($0 * 0.5, $1, $2) }
        let entry = try senderStore.importCube(data: Foundation.Data(cube.utf8), fallbackName: "Half Red")
        var snapshot = EditSnapshot()
        snapshot.lutIdentifier = entry.identifier

        let file = RecipeFile.make(name: "Mine", snapshot: snapshot, store: senderStore)
        XCTAssertEqual(file.lut?.cube, cube)

        let receiverStore = CustomLUTStore(directory: try temporaryDirectory())
        let received = try RecipeFile.decode(try file.encoded())
        let first = try received.install(store: receiverStore)
        let installed = try XCTUnwrap(first.lut)
        XCTAssertEqual(first.snapshot.lutIdentifier, installed.identifier)
        XCTAssertNotNil(receiverStore.makeCube(identifier: installed.identifier))

        // Importing the same recipe again re-uses the LUT instead of duplicating it.
        let second = try received.install(store: receiverStore)
        XCTAssertEqual(second.snapshot.lutIdentifier, installed.identifier)
        XCTAssertEqual(receiverStore.allEntries.count, 1)
    }

    func testForeignImportedLUTWithoutFileIsDropped() throws {
        var snapshot = EditSnapshot()
        snapshot.lutIdentifier = CustomLUTEntry.identifierPrefix + UUID().uuidString
        snapshot.contrast = 0.1
        let result = try RecipeFile(name: "x", snapshot: snapshot).install(store: CustomLUTStore(directory: try temporaryDirectory()))
        XCTAssertEqual(result.snapshot.lutIdentifier, "")
        XCTAssertEqual(result.snapshot.contrast, 0.1)
    }

    func testRecipeFileWritesNamedTemporaryFile() throws {
        let url = try RecipeFile(name: "Warm / Cool: v2", snapshot: EditSnapshot()).writeTemporaryFile()
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertEqual(url.pathExtension, RecipeFile.fileExtension)
        XCTAssertEqual(url.deletingPathExtension().lastPathComponent, "Warm - Cool- v2")
        XCTAssertNoThrow(try RecipeFile.decode(Foundation.Data(contentsOf: url)))
    }

    // MARK: - Export as LUT

    func testIdentityLookExportsIdentityLUT() throws {
        let table = try XCTUnwrap(LookLUTExporter.table(for: EditSnapshot(), size: 5))
        XCTAssertEqual(table.count, 5 * 5 * 5 * 4)
        let last: Float = 4
        for b in 0..<5 { for g in 0..<5 { for r in 0..<5 {
            let o = ((b * 5 + g) * 5 + r) * 4
            XCTAssertEqual(table[o], Float(r) / last, accuracy: 0.002)
            XCTAssertEqual(table[o + 1], Float(g) / last, accuracy: 0.002)
            XCTAssertEqual(table[o + 2], Float(b) / last, accuracy: 0.002)
        } } }
    }

    func testExportedLUTReproducesTheLook() throws {
        var snapshot = EditSnapshot()
        snapshot.saturation = -0.6
        snapshot.exposure = 0.3
        snapshot.curves = FilterToneCurve()
        snapshot.curves!.blue = ToneCurve(points: [CurvePoint(x: 0, y: 0.1), CurvePoint(x: 1, y: 0.9)])
        snapshot.vignette = 1 // spatial: left out
        XCTAssertEqual(LookLUTExporter.omittedEdits(in: snapshot), ["Vignette"])

        let text = try XCTUnwrap(LookLUTExporter.cubeText(for: snapshot, title: "Faded \"Blue\""))
        XCTAssertTrue(text.contains("TITLE \"Faded 'Blue'\""))
        XCTAssertTrue(text.contains("# Not included (spatial effects): Vignette"))
        let lut = try CubeLUT.parse(text)
        XCTAssertEqual(lut.size, LookLUTExporter.defaultSize)

        let source = solid(0.7, 0.35, 0.2)
        let expected = pixel(of: LookLUTExporter.colorOnly(snapshot).apply(to: source)!)
        let filter = try XCTUnwrap(lut.makeFilter())
        filter.setValue(source, forKey: kCIInputImageKey)
        let actual = pixel(of: try XCTUnwrap(filter.outputImage))
        XCTAssertEqual(actual.0, expected.0, accuracy: 0.02)
        XCTAssertEqual(actual.1, expected.1, accuracy: 0.02)
        XCTAssertEqual(actual.2, expected.2, accuracy: 0.02)
    }

    // MARK: - Photos adjustment data

    func testPhotoAdjustmentRoundTrip() throws {
        var snapshot = EditSnapshot()
        snapshot.lutIdentifier = "Cinematic-3"
        snapshot.maskTarget = .subject
        let data = try XCTUnwrap(PhotoAdjustment.adjustmentData(for: snapshot))
        XCTAssertTrue(PhotoAdjustment.canHandle(data))
        XCTAssertEqual(PhotoAdjustment.snapshot(from: data), snapshot)

        let other = PHAdjustmentData(formatIdentifier: "com.example.other", formatVersion: "1", data: data.data)
        XCTAssertFalse(PhotoAdjustment.canHandle(other))
        XCTAssertNil(PhotoAdjustment.snapshot(from: other))
    }

    // MARK: - Core Data

    @MainActor
    func testRecipeObjectStoresCurvesAndMask() throws {
        let container = PersistenceController(inMemory: true).container
        // Not `RecipeObject(context:)`: with the app's container also loaded, the entity is ambiguous.
        let recipe = NSEntityDescription.insertNewObject(forEntityName: "RecipeObject", into: container.viewContext) as! RecipeObject
        var snapshot = EditSnapshot()
        snapshot.curves = invertCurves
        snapshot.maskTarget = .subject
        snapshot.write(to: recipe)
        try container.viewContext.save()

        XCTAssertEqual(EditSnapshot(recipe: recipe), snapshot)
        snapshot.curves = nil
        snapshot.maskTarget = nil
        snapshot.write(to: recipe)
        XCTAssertNil(recipe.curves)
        XCTAssertNil(recipe.maskTarget)
    }
}
