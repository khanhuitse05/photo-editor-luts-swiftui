//
//  LookProcessor.swift
//  colorful-room
//
//  Applies an `EditSnapshot` to an encoded photo and re-encodes it with the original metadata.
//  Used by Shortcuts actions, which hand photos over as files. Safe from any thread.
//

import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

enum LookProcessor {

    struct Output: Sendable {
        let data: Foundation.Data
        let format: ExportFormat
    }

    /// Decodes `data` (orientation applied), applies `snapshot` at full resolution and encodes the result.
    /// Returns nil if the data isn't a readable image.
    static func process(_ data: Foundation.Data, snapshot: EditSnapshot, format: ExportFormat) -> Output? {
        autoreleasepool {
            guard let decoded = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
            let image = decoded.transformed(by: CGAffineTransform(
                translationX: -decoded.extent.minX, y: -decoded.extent.minY
            ))

            if snapshot.needsSubjectMask {
                _ = SubjectMasker.mask(for: image) // compute once, up front
            }
            guard let edited = snapshot.apply(to: image) else { return nil }

            let colorSpace = (decoded.colorSpace?.model == .rgb ? decoded.colorSpace : nil)
                ?? CGColorSpace(name: CGColorSpace.sRGB)!
            guard let cg = sharedContext.createCGImage(edited, from: edited.extent, format: .RGBA8, colorSpace: colorSpace) else {
                return nil
            }
            var metadata: [String: Any]?
            if let source = CGImageSourceCreateWithData(data as CFData, nil) {
                metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
            }
            guard let encoded = ImageEncoder.encode(cg, format: format, quality: 0.92, metadata: metadata) else { return nil }
            return Output(data: encoded, format: format)
        }
    }

    /// "IMG_0042.HEIC" → "IMG_0042-SnapTune.jpg".
    static func outputFilename(for original: String, format: ExportFormat) -> String {
        let stem = (original as NSString).deletingPathExtension
        let base = stem.isEmpty ? "Photo" : stem
        return "\(base)-SnapTune.\(format.fileExtension)"
    }
}
