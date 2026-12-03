//
//  LookLUTExporter.swift
//  colorful-room
//
//  "Export as LUT": bakes a look into a 3D `.cube` LUT for use in other apps (Lightroom, Resolve,
//  Final Cut, Premiere…). An identity lattice is rendered through the look's color-only edits.
//  Spatial effects (blur, sharpen, clarity, vignette, highlights / shadows recovery) and subject
//  masking depend on neighbouring pixels or on the photo, so a LUT can't hold them: they're left out.
//

import Foundation
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

enum LookLUTExporter {

    /// 33 points per side is the common interchange size (Resolve, Premiere, Final Cut).
    static let defaultSize = 33

    /// `snapshot` with everything a LUT can't represent removed.
    static func colorOnly(_ snapshot: EditSnapshot) -> EditSnapshot {
        var s = snapshot
        s.gaussianBlur = 0
        s.vignette = 0
        s.sharpenSharpness = 0
        s.sharpenRadius = 0
        s.unsharpMaskIntensity = 0
        s.unsharpMaskRadius = 0
        s.highlights = 0
        s.shadows = 0
        s.maskTarget = nil
        return s
    }

    /// Names of the edits in `snapshot` that the LUT leaves out.
    static func omittedEdits(in snapshot: EditSnapshot) -> [String] {
        var names: [String] = []
        if snapshot.highlights != 0 { names.append(String(localized: "Highlights")) }
        if snapshot.shadows != 0 { names.append(String(localized: "Shadows")) }
        if snapshot.sharpenSharpness != 0 || snapshot.sharpenRadius != 0 { names.append(String(localized: "Sharpen")) }
        if snapshot.unsharpMaskIntensity != 0 || snapshot.unsharpMaskRadius != 0 { names.append(String(localized: "Clarity")) }
        if snapshot.vignette != 0 { names.append(String(localized: "Vignette")) }
        if snapshot.gaussianBlur != 0 { names.append(String(localized: "Blur")) }
        if snapshot.maskTarget != nil { names.append(String(localized: "Apply To")) }
        return names
    }

    /// Float precision so the baked LUT doesn't pick up half-float banding.
    private static let context = CIContext(options: [
        .workingFormat: CIFormat.RGBAf,
        .cacheIntermediates: false,
    ])

    /// Renders the look into a `size`³ table (r, g, b, 1 per entry, red fastest). Safe from any thread.
    static func table(for snapshot: EditSnapshot, size: Int = defaultSize) -> [Float]? {
        guard size >= 2, let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let look = colorOnly(snapshot)

        // Lattice image: one row per (blue, green) pair, red along the row.
        let width = size, height = size * size
        let last = Float(size - 1)
        var lattice = [Float](repeating: 1, count: width * height * 4)
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let o = ((b * size + g) * size + r) * 4
                    lattice[o] = Float(r) / last
                    lattice[o + 1] = Float(g) / last
                    lattice[o + 2] = Float(b) / last
                }
            }
        }
        let rowBytes = width * 4 * MemoryLayout<Float>.size
        let input = CIImage(
            bitmapData: lattice.withUnsafeBufferPointer { Foundation.Data(buffer: $0) },
            bytesPerRow: rowBytes,
            size: CGSize(width: width, height: height),
            format: .RGBAf,
            colorSpace: sRGB
        )
        guard let output = look.apply(to: input) else { return nil }

        var result = [Float](repeating: 0, count: width * height * 4)
        context.render(output, toBitmap: &result, rowBytes: rowBytes, bounds: input.extent, format: .RGBAf, colorSpace: sRGB)
        for i in stride(from: 0, to: result.count, by: 4) {
            result[i] = min(max(result[i], 0), 1)
            result[i + 1] = min(max(result[i + 1], 0), 1)
            result[i + 2] = min(max(result[i + 2], 0), 1)
            result[i + 3] = 1
        }
        return result
    }

    /// The look as `.cube` text. Safe from any thread.
    static func cubeText(for snapshot: EditSnapshot, title: String, size: Int = defaultSize) -> String? {
        guard let table = table(for: snapshot, size: size) else { return nil }
        let safeTitle = title.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ")
        var lines = [
            "# Created with SnapTune",
        ]
        let omitted = omittedEdits(in: snapshot)
        if !omitted.isEmpty {
            lines.append("# Not included (spatial effects): " + omitted.joined(separator: ", "))
        }
        lines += [
            "TITLE \"\(safeTitle)\"",
            "LUT_3D_SIZE \(size)",
            "DOMAIN_MIN 0.0 0.0 0.0",
            "DOMAIN_MAX 1.0 1.0 1.0",
        ]
        lines.reserveCapacity(lines.count + size * size * size)
        for i in stride(from: 0, to: table.count, by: 4) {
            lines.append(String(format: "%.6f %.6f %.6f", table[i], table[i + 1], table[i + 2]))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Sharing

/// A look as a `.cube` file for `ShareLink`. Rendered only when shared.
struct LookLUTShareItem: Transferable, Sendable {
    let name: String
    let snapshot: EditSnapshot

    enum ExportError: LocalizedError {
        case renderFailed
        var errorDescription: String? { String(localized: "The LUT couldn't be created.") }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .cubeLUT) { item in
            guard let text = LookLUTExporter.cubeText(for: item.snapshot, title: item.name) else {
                throw ExportError.renderFailed
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(RecipeFile.safeFileName(item.name)).appendingPathExtension("cube")
            try Foundation.Data(text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
