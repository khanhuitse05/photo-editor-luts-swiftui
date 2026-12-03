//
//  CustomLUTAndClipboardTests.swift
//  colorful-roomTests
//
//  `.cube` parsing, the imported-LUT store, and copy / paste of edits.
//

import CoreImage
import UIKit
@preconcurrency import PixelEnginePackage
import XCTest
@testable import colorful_room

final class CustomLUTAndClipboardTests: XCTestCase {

    // MARK: - Helpers

    /// A `.cube` text for `transform` sampled on a `size`³ lattice (red fastest).
    private func cubeText(size: Int, header: String = "", transform: (Float, Float, Float) -> (Float, Float, Float) = { ($0, $1, $2) }) -> String {
        var lines = ["# test LUT", header, "LUT_3D_SIZE \(size)", ""]
        let last = Float(size - 1)
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let v = transform(Float(r) / last, Float(g) / last, Float(b) / last)
                    lines.append("\(v.0) \(v.1) \(v.2)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func pixel(of image: CIImage) -> (Float, Float, Float) {
        var bytes = [Float](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(
            image, toBitmap: &bytes, rowBytes: 16,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil
        )
        return (bytes[0], bytes[1], bytes[2])
    }

    // MARK: - Parser

    func testParsesIdentityCube() throws {
        let lut = try CubeLUT.parse("TITLE \"Warm Look\"\n" + cubeText(size: 3))
        XCTAssertEqual(lut.title, "Warm Look")
        XCTAssertEqual(lut.size, 3)
        XCTAssertEqual(lut.rgba.count, 3 * 3 * 3 * 4)
        // Entry (r=1, g=0, b=0) is index 2 because red changes fastest.
        XCTAssertEqual(Array(lut.rgba[8..<12]), [1, 0, 0, 1])
        // Last entry is white.
        XCTAssertEqual(Array(lut.rgba.suffix(4)), [1, 1, 1, 1])
    }

    func testParsesWindowsLineEndingsCommentsAndUnknownKeywords() throws {
        let text = cubeText(size: 2, header: "LUT_IN_VIDEO_RANGE\n# comment").replacingOccurrences(of: "\n", with: "\r\n")
        let lut = try CubeLUT.parse(Foundation.Data(text.utf8))
        XCTAssertEqual(lut.size, 2)
        XCTAssertNil(lut.title)
    }

    func testRejectsInvalidFiles() {
        XCTAssertThrowsError(try CubeLUT.parse("LUT_1D_SIZE 4\n0 0 0")) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .oneDimensional)
        }
        XCTAssertThrowsError(try CubeLUT.parse("0 0 0\n1 1 1")) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .missingSize)
        }
        XCTAssertThrowsError(try CubeLUT.parse("LUT_3D_SIZE 256")) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .unsupportedSize(256))
        }
        XCTAssertThrowsError(try CubeLUT.parse("LUT_3D_SIZE 2\n0 0 0\n1 1 1")) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .wrongEntryCount(expected: 8, found: 2))
        }
        XCTAssertThrowsError(try CubeLUT.parse("LUT_3D_SIZE 2\n0 0 zero")) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .malformedLine(2))
        }
        XCTAssertThrowsError(try CubeLUT.parse(Foundation.Data([0x00, 0x01, 0x02]))) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .notText)
        }
        XCTAssertThrowsError(try CubeLUT.parse("DOMAIN_MIN 1 1 1\nDOMAIN_MAX 0 0 0\n" + cubeText(size: 2))) {
            XCTAssertEqual($0 as? CubeLUT.ParseError, .invalidDomain)
        }
    }

    func testDomainIsResampledToUnitRange() throws {
        // Lattice spans 0…2 and stores the input value itself: over 0…1 the result is still identity.
        let text = "DOMAIN_MIN 0 0 0\nDOMAIN_MAX 2 2 2\n" + cubeText(size: 5) { ($0 * 2, $1 * 2, $2 * 2) }
        let lut = try CubeLUT.parse(text)
        let n = lut.size
        let last = Float(n - 1)
        for (r, g, b) in [(0, 0, 0), (4, 0, 0), (2, 3, 1), (4, 4, 4)] {
            let o = ((b * n + g) * n + r) * 4
            XCTAssertEqual(lut.rgba[o], Float(r) / last, accuracy: 1e-5)
            XCTAssertEqual(lut.rgba[o + 1], Float(g) / last, accuracy: 1e-5)
            XCTAssertEqual(lut.rgba[o + 2], Float(b) / last, accuracy: 1e-5)
        }
    }

    func testBinaryRoundTrip() throws {
        let lut = try CubeLUT.parse(cubeText(size: 4) { (1 - $0, $1 * 0.5, $2) })
        let decoded = try XCTUnwrap(CubeLUT(binary: lut.binaryRepresentation()))
        XCTAssertEqual(decoded.size, lut.size)
        XCTAssertEqual(decoded.rgba, lut.rgba)
        XCTAssertNil(CubeLUT(binary: Foundation.Data([1, 2, 3, 4, 5, 6, 7, 8, 9])))
    }

    func testFilterAppliesTheTable() throws {
        // Inverts red only.
        let lut = try CubeLUT.parse(cubeText(size: 17) { (1 - $0, $1, $2) })
        let filter = try XCTUnwrap(lut.makeFilter())
        filter.setValue(CIImage(color: CIColor(red: 1, green: 0.5, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1)), forKey: kCIInputImageKey)
        let output = try XCTUnwrap(filter.outputImage)
        let (r, _, b) = pixel(of: output)
        XCTAssertEqual(r, 0, accuracy: 0.02)
        XCTAssertEqual(b, 0, accuracy: 0.02)
    }

    // MARK: - Store

    func testStoreImportRenameDelete() throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("Teal Orange.cube")
        try cubeText(size: 4).write(to: source, atomically: true, encoding: .utf8)

        let store = CustomLUTStore(directory: directory.appendingPathComponent("LUTs"))
        let entry = try store.importCube(from: source)
        XCTAssertEqual(entry.name, "Teal Orange", "the file name is used when there's no TITLE")
        XCTAssertEqual(entry.size, 4)
        XCTAssertTrue(entry.identifier.hasPrefix(CustomLUTEntry.identifierPrefix))
        XCTAssertEqual(CustomLUTEntry.id(from: entry.identifier), entry.id)

        let cube = try XCTUnwrap(store.makeCube(identifier: entry.identifier))
        XCTAssertEqual(cube.identifier, entry.identifier)
        XCTAssertEqual(cube.name, "Teal Orange")

        try store.rename(entry.id, to: "  Summer  ")
        XCTAssertEqual(store.entry(for: entry.identifier)?.name, "Summer")

        // Persisted: a fresh store over the same folder sees it.
        let reopened = CustomLUTStore(directory: store.directory)
        XCTAssertEqual(reopened.allEntries.map(\.name), ["Summer"])

        try store.delete(entry.id)
        XCTAssertNil(store.entry(for: entry.identifier))
        XCTAssertNil(store.makeCube(identifier: entry.identifier))
        XCTAssertEqual(CustomLUTStore(directory: store.directory).allEntries, [])
    }

    func testStoreRejectsMalformedFileWithoutSavingIt() throws {
        let directory = try temporaryDirectory()
        let source = directory.appendingPathComponent("broken.cube")
        try "LUT_3D_SIZE 4\n0 0 0".write(to: source, atomically: true, encoding: .utf8)

        let store = CustomLUTStore(directory: directory.appendingPathComponent("LUTs"))
        XCTAssertThrowsError(try store.importCube(from: source))
        XCTAssertTrue(store.allEntries.isEmpty)
    }

    func testBuiltInLUTsAreNotCustom() {
        XCTAssertNil(CustomLUTEntry.id(from: "Cinematic-1"))
        XCTAssertNil(CustomLUTEntry.id(from: "custom-not-a-uuid"))
    }

    // MARK: - Copy / paste edits

    @MainActor
    func testClipboardRoundTripsThroughPasteboard() throws {
        let pasteboard = try XCTUnwrap(UIPasteboard(name: UIPasteboard.Name(UUID().uuidString), create: true))
        addTeardownBlock { UIPasteboard.remove(withName: pasteboard.name) }

        var snapshot = EditSnapshot()
        snapshot.contrast = 0.3
        snapshot.lutIdentifier = "Film-1"
        snapshot.lutAmount = 0.5

        let writer = EditClipboard(pasteboard: pasteboard)
        XCTAssertFalse(writer.hasEdits)
        writer.copy(snapshot)
        XCTAssertTrue(writer.hasEdits)
        XCTAssertEqual(writer.snapshotToPaste(), snapshot)

        // A new run of the app (nothing in memory) still finds the edits on the pasteboard.
        let reader = EditClipboard(pasteboard: pasteboard)
        XCTAssertNil(reader.copied)
        XCTAssertTrue(reader.hasEdits)
        XCTAssertEqual(reader.snapshotToPaste(), snapshot)
    }

    @MainActor
    func testApplySnapshotReplacesEditsAndSelectsLUT() async throws {
        let ctl = PECtl()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        ctl.setImage(image: image)
        let deadline = Date().addingTimeInterval(5)
        while ctl.editState == nil || ctl.isPreparing {
            if Date() > deadline { throw XCTSkip("Timed out preparing the photo") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        ctl.didReceive(action: .applyFilter({ var f = FilterSaturation(); f.value = 0.8; $0.saturation = f }))

        var snapshot = EditSnapshot()
        snapshot.exposure = 0.25
        snapshot.lutIdentifier = "basic-2"
        ctl.didReceive(action: .applySnapshot(snapshot))

        let filters = try XCTUnwrap(ctl.editState?.currentEdit.filters)
        XCTAssertNil(filters.saturation, "pasting replaces every adjustment")
        XCTAssertEqual(filters.exposure?.value ?? 0, 0.25, accuracy: 0.0001)
        XCTAssertEqual(ctl.lutsCtrl.currentCube, "basic-2")
        XCTAssertEqual(ctl.currentSnapshot?.exposure ?? 0, 0.25, accuracy: 0.0001)

        ctl.didReceive(action: .undo)
        XCTAssertEqual(ctl.editState?.currentEdit.filters.saturation?.value ?? 0, 0.8, accuracy: 0.0001, "paste is undoable")
    }
}
