//
//  ImagePipeline.swift
//  colorful-room
//
//  Off-main-thread helpers for resizing, rendering and encoding photos.
//  Everything heavy in the editor goes through here so the UI thread stays free.
//  Shared with the Photos editing extension; picking and cropping live in ImagePipeline+Photos.swift.
//

import Foundation
import UIKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Moves a value across concurrency domains when we know it is only touched by one side at a time
/// (CoreImage/CoreGraphics objects are immutable or internally synchronized).
struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

// MARK: - Rendering

enum ImagePipeline {

    /// Renders `image` to a bitmap off the main thread.
    static func render(_ image: CIImage, extent: CGRect, colorSpace: CGColorSpace? = nil) async -> CGImage? {
        let box = UncheckedSendable((image, colorSpace))
        let result = await Task.detached(priority: .userInitiated) { () -> UncheckedSendable<CGImage?> in
            let (image, colorSpace) = box.value
            let cg: CGImage?
            if let colorSpace {
                cg = sharedContext.createCGImage(image, from: extent, format: .RGBA8, colorSpace: colorSpace)
            } else {
                cg = sharedContext.createCGImage(image, from: extent)
            }
            return UncheckedSendable(cg)
        }.value
        return result.value
    }

    /// Lazily scales `image` so its longest edge is at most `maxPixels` (no-op if already smaller).
    nonisolated static func scaled(_ image: CIImage, maxPixels: CGFloat) -> CIImage {
        let longest = max(image.extent.width, image.extent.height)
        guard longest > maxPixels, longest > 0 else { return image }
        let scale = maxPixels / longest
        let output = image.applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale,
            kCIInputAspectRatioKey: 1.0,
        ])
        return output.transformed(by: CGAffineTransform(translationX: -output.extent.origin.x, y: -output.extent.origin.y))
    }

    /// Bitmaps the editor needs for a new source: a screen-sized preview and a small LUT/recipe thumbnail.
    struct PreparedSource: @unchecked Sendable {
        let preview: CGImage
        let thumbnail: CGImage
    }

    static func prepare(source: CIImage, previewMaxPixels: CGFloat, thumbnailMaxPixels: CGFloat) async -> PreparedSource? {
        let box = UncheckedSendable(source)
        return await Task.detached(priority: .userInitiated) { () -> PreparedSource? in
            let preview = scaled(box.value, maxPixels: previewMaxPixels)
            guard let previewCG = sharedContext.createCGImage(preview, from: preview.extent) else { return nil }
            let thumb = scaled(CIImage(cgImage: previewCG), maxPixels: thumbnailMaxPixels)
            guard let thumbCG = sharedContext.createCGImage(thumb, from: thumb.extent) else { return nil }
            return PreparedSource(preview: previewCG, thumbnail: thumbCG)
        }.value
    }

    /// An RGB color space suitable for rendering `image` (keeps Display P3 photos in P3).
    nonisolated static func renderColorSpace(for image: UIImage) -> CGColorSpace {
        if let space = image.cgImage?.colorSpace, space.model == .rgb {
            return space
        }
        return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }
}

// MARK: - Encoding

enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case jpeg = "JPEG"
    case heic = "HEIC"
    case png = "PNG"

    var id: String { rawValue }

    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .png: return .png
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .png: return "png"
        }
    }

    var isLossy: Bool { self != .png }
}

enum ImageEncoder {

    /// Encodes `image` with the original photo's metadata (date, camera, optionally location).
    /// Orientation is reset because pixels are already rendered upright.
    nonisolated static func encode(
        _ image: CGImage,
        format: ExportFormat,
        quality: CGFloat,
        metadata: [String: Any]?,
        includeLocation: Bool = true
    ) -> Foundation.Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, format.utType.identifier as CFString, 1, nil
        ) else { return nil }

        var properties = sanitizedMetadata(metadata, includeLocation: includeLocation)
        if format.isLossy {
            properties[kCGImageDestinationLossyCompressionQuality as String] = quality
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Foundation.Data
    }

    nonisolated static func sanitizedMetadata(_ metadata: [String: Any]?, includeLocation: Bool) -> [String: Any] {
        guard var properties = metadata else { return [:] }
        // Pixels are rendered upright and possibly resized/cropped: drop geometry keys.
        properties[kCGImagePropertyOrientation as String] = 1
        properties.removeValue(forKey: kCGImagePropertyPixelWidth as String)
        properties.removeValue(forKey: kCGImagePropertyPixelHeight as String)
        if var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            tiff[kCGImagePropertyTIFFSoftware as String] = "SnapTune"
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        if var exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif.removeValue(forKey: kCGImagePropertyExifPixelXDimension as String)
            exif.removeValue(forKey: kCGImagePropertyExifPixelYDimension as String)
            properties[kCGImagePropertyExifDictionary as String] = exif
        }
        if !includeLocation {
            properties.removeValue(forKey: kCGImagePropertyGPSDictionary as String)
        }
        return properties
    }

    nonisolated static func hasLocation(_ metadata: [String: Any]?) -> Bool {
        metadata?[kCGImagePropertyGPSDictionary as String] != nil
    }
}
