//
//  FilterLightLeak.swift
//  PixelEngine
//
//  Analog light leaks: soft colored glows screened over the edge of the frame. Positions and sizes
//  are relative to the image, so the preview and the full-resolution export match.
//

import Foundation
import CoreImage

public struct FilterLightLeak: Filtering, Equatable, Codable, Sendable {

    public enum Style: String, CaseIterable, Codable, Sendable {
        /// Orange glow from the top-left corner.
        case amber
        /// Red-magenta glow along the right edge.
        case rose
        /// Cool cyan glow from the bottom.
        case haze
        /// Warm streak from the left plus a magenta corner.
        case prism
    }

    public static let range: ParameterRange<Double, FilterLightLeak> = .init(min: 0, max: 1)

    /// Strength, 0…1.
    public var amount: Double = 0
    public var style: Style = .amber

    public init() {}

    public init(amount: Double, style: Style) {
        self.amount = amount
        self.style = style
    }

    private struct Glow {
        /// Center in unit coordinates (0,0 = bottom-left, Core Image's origin).
        let center: CGPoint
        /// Radius as a fraction of the image's longest edge.
        let radius: CGFloat
        let color: CIColor
    }

    private var glows: [Glow] {
        switch style {
        case .amber:
            return [
                Glow(center: CGPoint(x: -0.05, y: 1.05), radius: 0.75, color: CIColor(red: 1, green: 0.45, blue: 0.1)),
                Glow(center: CGPoint(x: 0.1, y: 0.95), radius: 0.35, color: CIColor(red: 1, green: 0.8, blue: 0.4)),
            ]
        case .rose:
            return [
                Glow(center: CGPoint(x: 1.1, y: 0.55), radius: 0.7, color: CIColor(red: 1, green: 0.15, blue: 0.35)),
                Glow(center: CGPoint(x: 1.0, y: 0.8), radius: 0.3, color: CIColor(red: 1, green: 0.5, blue: 0.3)),
            ]
        case .haze:
            return [
                Glow(center: CGPoint(x: 0.5, y: -0.25), radius: 0.85, color: CIColor(red: 0.2, green: 0.75, blue: 1)),
                Glow(center: CGPoint(x: 0.2, y: -0.05), radius: 0.35, color: CIColor(red: 0.6, green: 1, blue: 0.9)),
            ]
        case .prism:
            return [
                Glow(center: CGPoint(x: -0.1, y: 0.4), radius: 0.6, color: CIColor(red: 1, green: 0.6, blue: 0.15)),
                Glow(center: CGPoint(x: 1.05, y: 1.05), radius: 0.5, color: CIColor(red: 0.85, green: 0.2, blue: 1)),
            ]
        }
    }

    public func apply(to image: CIImage, sourceImage: CIImage) -> CIImage {
        guard amount > 0 else { return image }
        let extent = image.extent.isInfinite ? sourceImage.extent : image.extent
        guard !extent.isEmpty, !extent.isInfinite else { return image }
        let longest = max(extent.width, extent.height)
        let strength = CGFloat(min(max(amount, 0), 1))

        var light = CIImage(color: .black).cropped(to: extent)
        for glow in glows {
            let center = CIVector(
                x: extent.minX + glow.center.x * extent.width,
                y: extent.minY + glow.center.y * extent.height
            )
            let color = CIColor(
                red: glow.color.red * strength,
                green: glow.color.green * strength,
                blue: glow.color.blue * strength
            )
            let gradient = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": center,
                "inputRadius0": 0,
                "inputRadius1": glow.radius * longest,
                "inputColor0": color,
                "inputColor1": CIColor.black,
            ])!.outputImage!.cropped(to: extent)
            light = gradient.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: light])
        }
        return light
            .applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: image.extent)
    }
}
