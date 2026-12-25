//
//  FilterGrain.swift
//  PixelEngine
//
//  Monochrome film grain. The noise is sized relative to the image, so the screen-sized preview and
//  the full-resolution export look the same. Overlay blending makes it strongest in the midtones.
//

import Foundation
import CoreImage

public struct FilterGrain: Filtering, Equatable, Codable, Sendable {

    public static let range: ParameterRange<Double, FilterGrain> = .init(min: 0, max: 1)
    public static let sizeRange: ParameterRange<Double, FilterGrain> = .init(min: 0, max: 1)

    /// Strength, 0…1.
    public var amount: Double = 0
    /// Grain size, 0 (fine) … 1 (coarse).
    public var size: Double = 0.5
    /// Shifts the noise pattern, e.g. per video frame so grain moves like real film. Not persisted.
    public var seed: Double = 0

    public init() {}

    public init(amount: Double, size: Double) {
        self.amount = amount
        self.size = size
    }

    private enum CodingKeys: String, CodingKey { case amount, size }

    /// Grain pixel size for an image whose longest edge is `longestEdge` pixels.
    public static func grainScale(size: Double, longestEdge: CGFloat) -> CGFloat {
        // About 1 noise pixel per 1500 px of image at the default size, up to 3× coarser.
        let base = max(longestEdge / 1500, 1)
        return base * CGFloat(0.6 + 2.4 * min(max(size, 0), 1))
    }

    public func apply(to image: CIImage, sourceImage: CIImage) -> CIImage {
        guard amount > 0 else { return image }
        let extent = image.extent.isInfinite ? sourceImage.extent : image.extent
        guard !extent.isEmpty, !extent.isInfinite else { return image }

        let scale = Self.grainScale(size: size, longestEdge: max(extent.width, extent.height))
        // Deterministic noise, offset by the seed so video frames don't share one pattern.
        let offset = CGFloat((seed * 7919).truncatingRemainder(dividingBy: 4096))
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
            .transformed(by: CGAffineTransform(translationX: offset, y: offset * 0.61))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: extent)
            // The generator's alpha is random too: make it opaque first, or color filters that
            // un-premultiply would blow the noise up.
            .settingAlphaOne(in: extent)
            // Monochrome: every channel takes the red noise.
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        // Gray noise around 0.5: overlaying it lightens/darkens most in the midtones and barely
        // touches pure black and white, like grain on film.
        let contrast: CGFloat = 0.7
        let gray = noise.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: contrast, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: contrast, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: contrast, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: 0.5 - contrast / 2, y: 0.5 - contrast / 2, z: 0.5 - contrast / 2, w: 0),
        ])
        .cropped(to: extent)

        let grained = gray.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        return image
            .applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: grained,
                kCIInputTimeKey: min(max(amount, 0), 1),
            ])
            .cropped(to: image.extent)
    }
}
