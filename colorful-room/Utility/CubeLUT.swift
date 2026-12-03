//
//  CubeLUT.swift
//  colorful-room
//
//  Parser for Adobe / Resolve `.cube` 3D LUT files, producing the float RGBA table that
//  `CIColorCubeWithColorSpace` expects (red index changes fastest, then green, then blue —
//  the same order `.cube` files use).
//

import Foundation
import CoreImage

struct CubeLUT: Equatable, Sendable {

    /// The `TITLE` line, if the file has one.
    var title: String?
    /// Lattice points per axis (`LUT_3D_SIZE`).
    let size: Int
    /// `size³ × 4` floats: r, g, b, 1 per entry, input domain normalized to 0…1.
    let rgba: [Float]

    /// Larger cubes are rejected: 128³ already takes ~33 MB as floats.
    static let maxSize = 128
    static let minSize = 2

    enum ParseError: LocalizedError, Equatable {
        case notText
        case oneDimensional
        case missingSize
        case unsupportedSize(Int)
        case wrongEntryCount(expected: Int, found: Int)
        case malformedLine(Int)
        case invalidDomain

        var errorDescription: String? {
            switch self {
            case .notText:
                return String(localized: "This file isn't a text .cube LUT.")
            case .oneDimensional:
                return String(localized: "1D LUTs aren't supported. Please use a 3D .cube LUT.")
            case .missingSize:
                return String(localized: "The file has no LUT_3D_SIZE line, so it isn't a valid 3D LUT.")
            case .unsupportedSize(let size):
                return String(localized: "LUT size \(size) isn't supported. Use a LUT between \(CubeLUT.minSize) and \(CubeLUT.maxSize) points per side (33 or 64 are typical).")
            case .wrongEntryCount(let expected, let found):
                return String(localized: "The LUT should have \(expected) color rows but has \(found). The file may be incomplete.")
            case .malformedLine(let line):
                return String(localized: "Line \(line) couldn't be read. The file may be damaged.")
            case .invalidDomain:
                return String(localized: "The LUT's DOMAIN_MIN / DOMAIN_MAX values are invalid.")
            }
        }
    }

    // MARK: - Parsing

    static func parse(_ data: Foundation.Data) throws -> CubeLUT {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              !text.contains("\0") else {
            throw ParseError.notText
        }
        return try parse(text)
    }

    static func parse(_ text: String) throws -> CubeLUT {
        var title: String?
        var size: Int?
        var domainMin: [Float] = [0, 0, 0]
        var domainMax: [Float] = [1, 1, 1]
        var rgba: [Float] = []
        var rows = 0
        var lineNumber = 0

        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            lineNumber += 1
            let line = rawLine.drop(while: { $0 == " " || $0 == "\t" })
            guard let first = line.first, first != "#" else { continue }

            if first.isNumber || first == "-" || first == "+" || first == "." {
                guard let size else { throw ParseError.missingSize }
                let values = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard values.count >= 3,
                      let r = Float(values[0]), let g = Float(values[1]), let b = Float(values[2]),
                      r.isFinite, g.isFinite, b.isFinite else {
                    throw ParseError.malformedLine(lineNumber)
                }
                rows += 1
                // Keep counting past the expected total so the error reports the real count.
                if rows <= size * size * size {
                    rgba.append(contentsOf: [r, g, b, 1])
                }
                continue
            }

            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            let keyword = parts[0].uppercased()
            let arguments = parts.dropFirst()
            switch keyword {
            case "TITLE":
                let raw = line.dropFirst("TITLE".count).trimmingCharacters(in: .whitespaces)
                let unquoted = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                title = unquoted.isEmpty ? nil : unquoted
            case "LUT_1D_SIZE":
                throw ParseError.oneDimensional
            case "LUT_3D_SIZE":
                guard let value = arguments.first.flatMap({ Int($0) }) else { throw ParseError.malformedLine(lineNumber) }
                guard (minSize...maxSize).contains(value) else { throw ParseError.unsupportedSize(value) }
                size = value
                rgba.reserveCapacity(value * value * value * 4)
            case "DOMAIN_MIN", "DOMAIN_MAX":
                let values = arguments.compactMap { Float($0) }
                guard values.count == 3 else { throw ParseError.malformedLine(lineNumber) }
                if keyword == "DOMAIN_MIN" { domainMin = values } else { domainMax = values }
            case "LUT_3D_INPUT_RANGE":
                // Resolve variant: one min/max pair for all channels.
                let values = arguments.compactMap { Float($0) }
                guard values.count == 2 else { throw ParseError.malformedLine(lineNumber) }
                domainMin = [values[0], values[0], values[0]]
                domainMax = [values[1], values[1], values[1]]
            default:
                // Unknown keywords (LUT_IN_VIDEO_RANGE, vendor extensions…) don't affect the table.
                continue
            }
        }

        guard let size else { throw ParseError.missingSize }
        let expected = size * size * size
        guard rows == expected else { throw ParseError.wrongEntryCount(expected: expected, found: rows) }
        for i in 0..<3 where !(domainMax[i] > domainMin[i]) || !domainMin[i].isFinite || !domainMax[i].isFinite {
            throw ParseError.invalidDomain
        }

        var lut = CubeLUT(title: title, size: size, rgba: rgba)
        if domainMin != [0, 0, 0] || domainMax != [1, 1, 1] {
            lut = lut.resampledToUnitDomain(min: domainMin, max: domainMax)
        }
        return lut
    }

    // MARK: - Domain

    /// Core Image looks colors up over 0…1. A LUT whose lattice spans another domain is
    /// resampled (trilinearly) onto a 0…1 lattice of the same size.
    func resampledToUnitDomain(min: [Float], max: [Float]) -> CubeLUT {
        let n = size
        let last = Float(n - 1)
        var out = [Float](repeating: 1, count: rgba.count)

        func latticeCoordinate(_ p: Float, axis: Int) -> Float {
            let u = (p - min[axis]) / (max[axis] - min[axis])
            return Swift.min(Swift.max(u, 0), 1) * last
        }

        for b in 0..<n {
            let zb = latticeCoordinate(Float(b) / last, axis: 2)
            for g in 0..<n {
                let yg = latticeCoordinate(Float(g) / last, axis: 1)
                for r in 0..<n {
                    let xr = latticeCoordinate(Float(r) / last, axis: 0)
                    let sample = trilinear(x: xr, y: yg, z: zb)
                    let o = ((b * n + g) * n + r) * 4
                    out[o] = sample.0
                    out[o + 1] = sample.1
                    out[o + 2] = sample.2
                }
            }
        }
        return CubeLUT(title: title, size: n, rgba: out)
    }

    private func trilinear(x: Float, y: Float, z: Float) -> (Float, Float, Float) {
        let n = size
        let x0 = Int(x), y0 = Int(y), z0 = Int(z)
        let x1 = Swift.min(x0 + 1, n - 1), y1 = Swift.min(y0 + 1, n - 1), z1 = Swift.min(z0 + 1, n - 1)
        let fx = x - Float(x0), fy = y - Float(y0), fz = z - Float(z0)

        func at(_ r: Int, _ g: Int, _ b: Int, _ c: Int) -> Float { rgba[((b * n + g) * n + r) * 4 + c] }
        func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

        func channel(_ c: Int) -> Float {
            let c00 = lerp(at(x0, y0, z0, c), at(x1, y0, z0, c), fx)
            let c10 = lerp(at(x0, y1, z0, c), at(x1, y1, z0, c), fx)
            let c01 = lerp(at(x0, y0, z1, c), at(x1, y0, z1, c), fx)
            let c11 = lerp(at(x0, y1, z1, c), at(x1, y1, z1, c), fx)
            return lerp(lerp(c00, c10, fy), lerp(c01, c11, fy), fz)
        }
        return (channel(0), channel(1), channel(2))
    }

    // MARK: - Core Image

    /// A `CIColorCubeWithColorSpace` filter for this table (sRGB, like the bundled LUTs).
    func makeFilter() -> CIFilter? {
        let data = rgba.withUnsafeBufferPointer { Foundation.Data(buffer: $0) }
        return CIFilter(name: "CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": size,
            "inputCubeData": data,
            "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        ])
    }

    // MARK: - Compact binary form (fast reload without re-parsing text)

    private static let binaryMagic: UInt32 = 0x5354_4C31 // "STL1"

    func binaryRepresentation() -> Foundation.Data {
        var data = Foundation.Data()
        var magic = Self.binaryMagic.littleEndian
        var dimension = UInt32(size).littleEndian
        withUnsafeBytes(of: &magic) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &dimension) { data.append(contentsOf: $0) }
        rgba.withUnsafeBufferPointer { data.append(Foundation.Data(buffer: $0)) }
        return data
    }

    init?(binary data: Foundation.Data, title: String? = nil) {
        guard data.count >= 8 else { return nil }
        let magic = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }
        let dimension = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }
        let size = Int(UInt32(littleEndian: dimension))
        guard UInt32(littleEndian: magic) == Self.binaryMagic,
              (Self.minSize...Self.maxSize).contains(size) else { return nil }
        let count = size * size * size * 4
        guard data.count == 8 + count * MemoryLayout<Float>.size else { return nil }
        var rgba = [Float](repeating: 0, count: count)
        rgba.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                destination.copyMemory(from: UnsafeRawBufferPointer(rebasing: source[8...]))
            }
        }
        self.init(title: title, size: size, rgba: rgba)
    }

    init(title: String?, size: Int, rgba: [Float]) {
        self.title = title
        self.size = size
        self.rgba = rgba
    }
}
