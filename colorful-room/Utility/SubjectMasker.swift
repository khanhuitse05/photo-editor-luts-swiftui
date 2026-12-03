//
//  SubjectMasker.swift
//  colorful-room
//
//  Builds subject masks with Vision (`VNGenerateForegroundInstanceMaskRequest`) for PixelEngine's
//  `FilterMask`, which blends edited and original pixels so edits apply only to the subject or the
//  background. Masks are cached per source image (weakly keyed by the image object), so the preview,
//  each crop and each export compute theirs once. Shared with the Photos editing extension.
//

import Foundation
import CoreImage
import Vision
import os
@preconcurrency import PixelEnginePackage

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "SubjectMasker")

enum SubjectMasker {

    /// Hooks the masker up to PixelEngine. Call once at launch.
    static func install() {
        MaskProvider.shared.setProvider { image in
            cache.mask(for: image)
        }
    }

    /// Computes (and caches) the mask for `image` in the background.
    /// Returns false when no subject was found, so the caller can tell the user.
    static func prepareMask(for image: CIImage) async -> Bool {
        if let cached = cache.cachedResult(for: image) { return cached != nil }
        let box = UncheckedSendable(image)
        return await Task.detached(priority: .userInitiated) {
            cache.mask(for: box.value) != nil
        }.value
    }

    /// Synchronous: runs Vision on the calling thread on a cache miss.
    static func mask(for image: CIImage) -> CIImage? {
        cache.mask(for: image)
    }

    // MARK: - Vision

    /// A grayscale mask (white = subject) covering `image.extent`, or nil if there's no subject.
    static func computeMask(for image: CIImage) -> CIImage? {
        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite else { return nil }

        // Vision works on a small image anyway: hand it a bounded one so huge photos stay cheap.
        let input = ImagePipeline.scaled(
            image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)),
            maxPixels: 1536
        )
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: input, options: [.ciContext: sharedContext])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
                return nil
            }
            let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
            let mask = CIImage(cvPixelBuffer: buffer)
            guard mask.extent.width > 0, mask.extent.height > 0 else { return nil }
            let scale = CGAffineTransform(
                scaleX: extent.width / mask.extent.width,
                y: extent.height / mask.extent.height
            )
            return mask
                .clampedToExtent()
                .transformed(by: scale.concatenating(CGAffineTransform(translationX: extent.origin.x, y: extent.origin.y)))
                .cropped(to: extent)
        } catch {
            logger.error("Subject mask failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - Cache

    private static let cache = Cache()

    /// Weakly keyed by source image: entries go away with the image they were computed for.
    private final class Cache: @unchecked Sendable {
        /// Wraps a result so "no subject" is cached too.
        final class Entry {
            let mask: CIImage?
            init(_ mask: CIImage?) { self.mask = mask }
        }

        private let lock = NSLock()
        private let table = NSMapTable<CIImage, Entry>(keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)
        /// Images whose mask is being computed, so concurrent callers wait instead of recomputing.
        private var inFlight: [ObjectIdentifier: NSCondition] = [:]

        /// nil: not computed yet. `.some(nil)`: computed, no subject.
        func cachedResult(for image: CIImage) -> CIImage?? {
            lock.withLock { table.object(forKey: image).map { $0.mask } }
        }

        func mask(for image: CIImage) -> CIImage? {
            let key = ObjectIdentifier(image)
            lock.lock()
            while true {
                if let entry = table.object(forKey: image) {
                    lock.unlock()
                    return entry.mask
                }
                guard let waiting = inFlight[key] else { break }
                lock.unlock()
                waiting.lock()
                waiting.wait(until: Date().addingTimeInterval(0.05))
                waiting.unlock()
                lock.lock()
            }
            let condition = NSCondition()
            inFlight[key] = condition
            lock.unlock()

            let mask = SubjectMasker.computeMask(for: image)

            lock.lock()
            table.setObject(Entry(mask), forKey: image)
            inFlight[key] = nil
            lock.unlock()
            condition.broadcast()
            return mask
        }
    }
}
