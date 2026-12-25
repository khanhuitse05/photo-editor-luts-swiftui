//
//  LookLattice.swift
//  colorful-room
//
//  Bakes color-only edits into a 3D LUT table by rendering an identity lattice through them.
//  Used by "Export as LUT" and to build the premium looks. Shared with the Photos extension.
//

import Foundation
import CoreImage

enum LookLattice {

    /// Float precision so the baked LUT doesn't pick up half-float banding.
    private static let context = CIContext(options: [
        .workingFormat: CIFormat.RGBAf,
        .cacheIntermediates: false,
    ])

    /// Renders `look` (color-only edits) into a `size`³ table: r, g, b, 1 per entry, red fastest.
    /// Safe from any thread.
    static func table(for look: EditSnapshot, size: Int) -> [Float]? {
        guard size >= 2, let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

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

    /// `look` as a color-cube filter (sRGB), ready for `FilterColorCube`.
    static func makeFilter(for look: EditSnapshot, size: Int) -> CIFilter? {
        guard let table = table(for: look, size: size) else { return nil }
        return CubeLUT(title: nil, size: size, rgba: table).makeFilter()
    }
}
