//
//  FilterToneCurve.swift
//  PixelEngine
//
//  RGB + per-channel tone curves. Each curve is a list of control points interpolated with a
//  monotone cubic (Fritsch–Carlson), so the curve passes through every point and never overshoots.
//  The four curves are baked into one table and applied with `CIColorCurves` in sRGB, i.e. on
//  gamma-encoded values, like curves in other photo editors.
//

import Foundation
import CoreImage

public struct CurvePoint: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct ToneCurve: Equatable, Codable, Sendable {

    /// Control points, sorted by `x`, in 0…1. Always holds at least the two end points.
    public private(set) var points: [CurvePoint]

    public static let identity = ToneCurve(points: [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)])
    /// Most points a curve keeps; more would be hard to grab on a phone.
    public static let maxPoints = 10
    /// Closest two points may be horizontally.
    public static let minSpacing = 0.02

    public init(points: [CurvePoint]) {
        self.points = ToneCurve.normalized(points)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(points: try container.decode([CurvePoint].self, forKey: .points))
    }

    private enum CodingKeys: String, CodingKey { case points }

    /// True when the curve maps every value to itself.
    public var isIdentity: Bool {
        points.allSatisfy { abs($0.x - $0.y) < 0.001 }
    }

    // MARK: - Editing

    /// Adds a point (or moves the nearest one if it's too close). Returns the index of the point.
    @discardableResult
    public mutating func insert(_ point: CurvePoint) -> Int? {
        let p = CurvePoint(x: Self.clamp(point.x), y: Self.clamp(point.y))
        if let near = points.firstIndex(where: { abs($0.x - p.x) < Self.minSpacing }) {
            return move(at: near, to: p)
        }
        guard points.count < Self.maxPoints else { return nil }
        let index = points.firstIndex(where: { $0.x > p.x }) ?? points.count
        points.insert(p, at: index)
        return index
    }

    /// Moves a point, keeping it between its neighbours. End points only move vertically.
    /// Returns the point's index (unchanged).
    @discardableResult
    public mutating func move(at index: Int, to point: CurvePoint) -> Int {
        guard points.indices.contains(index) else { return index }
        var x = Self.clamp(point.x)
        if index == 0 {
            x = 0
        } else if index == points.count - 1 {
            x = 1
        } else {
            x = min(max(x, points[index - 1].x + Self.minSpacing), points[index + 1].x - Self.minSpacing)
        }
        points[index] = CurvePoint(x: x, y: Self.clamp(point.y))
        return index
    }

    /// Removes an interior point. End points can't be removed.
    public mutating func remove(at index: Int) {
        guard index > 0, index < points.count - 1 else { return }
        points.remove(at: index)
    }

    // MARK: - Evaluation

    /// The curve's output for `x` in 0…1.
    public func value(at x: Double) -> Double {
        Self.makeInterpolator(points)(x)
    }

    /// `count` evenly spaced samples of the curve over 0…1.
    public func samples(count: Int) -> [Double] {
        let f = Self.makeInterpolator(points)
        let last = Double(max(count - 1, 1))
        return (0..<count).map { f(Double($0) / last) }
    }

    /// Fritsch–Carlson monotone cubic Hermite interpolation through `points`.
    static func makeInterpolator(_ points: [CurvePoint]) -> (Double) -> Double {
        let n = points.count
        guard n >= 2 else { return { $0 } }
        let xs = points.map(\.x)
        let ys = points.map(\.y)

        var secants = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let dx = xs[i + 1] - xs[i]
            secants[i] = dx > 0 ? (ys[i + 1] - ys[i]) / dx : 0
        }
        var tangents = [Double](repeating: 0, count: n)
        tangents[0] = secants[0]
        tangents[n - 1] = secants[n - 2]
        if n > 2 {
            for i in 1..<(n - 1) {
                tangents[i] = secants[i - 1] * secants[i] <= 0 ? 0 : (secants[i - 1] + secants[i]) / 2
            }
        }
        for i in 0..<(n - 1) {
            if secants[i] == 0 {
                tangents[i] = 0
                tangents[i + 1] = 0
                continue
            }
            let a = tangents[i] / secants[i]
            let b = tangents[i + 1] / secants[i]
            let h = a * a + b * b
            if h > 9 {
                let t = 3 / h.squareRoot()
                tangents[i] = t * a * secants[i]
                tangents[i + 1] = t * b * secants[i]
            }
        }

        return { x in
            if x <= xs[0] { return clamp(ys[0]) }
            if x >= xs[n - 1] { return clamp(ys[n - 1]) }
            var i = 0
            while i < n - 2 && x > xs[i + 1] { i += 1 }
            let h = xs[i + 1] - xs[i]
            guard h > 0 else { return clamp(ys[i]) }
            let t = (x - xs[i]) / h
            let t2 = t * t
            let t3 = t2 * t
            let y = (2 * t3 - 3 * t2 + 1) * ys[i]
                + (t3 - 2 * t2 + t) * h * tangents[i]
                + (-2 * t3 + 3 * t2) * ys[i + 1]
                + (t3 - t2) * h * tangents[i + 1]
            return clamp(y)
        }
    }

    // MARK: - Helpers

    static func clamp(_ v: Double) -> Double {
        guard v.isFinite else { return 0 }
        return min(max(v, 0), 1)
    }

    /// Sorts, clamps, drops near-duplicates and makes sure the curve spans 0…1.
    static func normalized(_ input: [CurvePoint]) -> [CurvePoint] {
        var sorted = input
            .map { CurvePoint(x: clamp($0.x), y: clamp($0.y)) }
            .sorted { $0.x < $1.x }
        var result: [CurvePoint] = []
        for p in sorted where result.last.map({ p.x - $0.x >= minSpacing / 2 }) ?? true {
            result.append(p)
        }
        sorted = result
        if sorted.first.map({ $0.x > 0 }) ?? true {
            sorted.insert(CurvePoint(x: 0, y: sorted.first?.y ?? 0), at: 0)
        }
        if sorted.count < 2 || sorted.last!.x < 1 {
            sorted.append(CurvePoint(x: 1, y: sorted.count >= 2 ? sorted.last!.y : 1))
        }
        if sorted.count > maxPoints {
            sorted = Array(sorted.prefix(maxPoints - 1)) + [sorted.last!]
        }
        return sorted
    }
}

/// A tone curve for the composite (RGB) plus one per channel. Channel curves run first, then RGB.
public struct FilterToneCurve: Filtering, Equatable, Codable, Sendable {

    public enum Channel: String, CaseIterable, Codable, Sendable {
        case rgb, red, green, blue
    }

    public var rgb: ToneCurve = .identity
    public var red: ToneCurve = .identity
    public var green: ToneCurve = .identity
    public var blue: ToneCurve = .identity

    /// Table entries per channel handed to `CIColorCurves`.
    public static let tableSize = 256

    public init() {}

    public subscript(channel: Channel) -> ToneCurve {
        get {
            switch channel {
            case .rgb: return rgb
            case .red: return red
            case .green: return green
            case .blue: return blue
            }
        }
        set {
            switch channel {
            case .rgb: rgb = newValue
            case .red: red = newValue
            case .green: green = newValue
            case .blue: blue = newValue
            }
        }
    }

    public var isIdentity: Bool {
        rgb.isIdentity && red.isIdentity && green.isIdentity && blue.isIdentity
    }

    /// Interleaved r, g, b float triplets: `out_c(x) = rgb(channel_c(x))`.
    public func table() -> [Float] {
        let count = Self.tableSize
        let master = ToneCurve.makeInterpolator(rgb.points)
        let channels = [red, green, blue].map { $0.samples(count: count) }
        var table = [Float](repeating: 0, count: count * 3)
        for i in 0..<count {
            for c in 0..<3 {
                table[i * 3 + c] = Float(master(channels[c][i]))
            }
        }
        return table
    }

    public func apply(to image: CIImage, sourceImage: CIImage) -> CIImage {
        guard !isIdentity else { return image }
        let data = table().withUnsafeBufferPointer { Data(buffer: $0) }
        return image.applyingFilter("CIColorCurves", parameters: [
            "inputCurvesData": data,
            "inputCurvesDomain": CIVector(x: 0, y: 1),
            "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        ])
    }
}
