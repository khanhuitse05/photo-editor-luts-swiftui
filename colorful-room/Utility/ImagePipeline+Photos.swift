//
//  ImagePipeline+Photos.swift
//  colorful-room
//
//  Photo picking / decoding and cropping (app only: PhotosUI and QCropper).
//

import Foundation
import UIKit
import CoreImage
import ImageIO
import PhotosUI
import SwiftUI
import QCropper

/// QCropper's state is a plain struct of geometry values (CGFloat/CGRect/CGAffineTransform).
extension CropperState: @unchecked @retroactive Sendable {}

// MARK: - Imported photo

/// A decoded photo plus the metadata (EXIF, GPS, TIFF…) of the original file.
struct ImportedPhoto: @unchecked Sendable {
    let image: UIImage
    let metadata: [String: Any]?
}

enum PhotoImporter {

    /// Loads a picker item (downloading from iCloud if needed) and decodes it off the main thread.
    static func load(_ item: PhotosPickerItem) async throws -> ImportedPhoto? {
        guard let data = try await item.loadTransferable(type: Foundation.Data.self) else { return nil }
        return await decode(data)
    }

    static func decode(_ data: Foundation.Data) async -> ImportedPhoto? {
        await Task.detached(priority: .userInitiated) {
            decodeSync(data)
        }.value
    }

    nonisolated static func decodeSync(_ data: Foundation.Data) -> ImportedPhoto? {
        guard let image = UIImage(data: data) else { return nil }
        var metadata: [String: Any]?
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        }
        return ImportedPhoto(image: image, metadata: metadata)
    }

    /// Small, cheap thumbnail straight from the file data (never decodes the full image).
    nonisolated static func thumbnail(from data: Foundation.Data, maxPixelSize: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

extension ImagePipeline {
    /// Applies a crop/rotation from the cropper to the full-resolution image off the main thread.
    static func crop(_ image: UIImage, state: CropperState) async -> UIImage? {
        let box = UncheckedSendable((image, state))
        let result = await Task.detached(priority: .userInitiated) { () -> UncheckedSendable<UIImage?> in
            UncheckedSendable(box.value.0.cropped(withCropperState: box.value.1))
        }.value
        return result.value
    }
}
