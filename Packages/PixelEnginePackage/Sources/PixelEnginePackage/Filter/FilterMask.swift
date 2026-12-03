//
//  FilterMask.swift
//  PixelEngine
//
//  Limits every other edit to the subject or to the background: the edited image is blended back
//  over the unedited source through a subject mask. The mask itself (e.g. from Vision) is supplied
//  by the app through `MaskProvider`, so this package stays free of ML dependencies.
//

import Foundation
import CoreImage

/// Supplies subject masks for source images. Thread-safe.
public final class MaskProvider: @unchecked Sendable {

    public static let shared = MaskProvider()

    public typealias Provider = @Sendable (CIImage) -> CIImage?

    private let lock = NSLock()
    private var provider: Provider?

    public init() {}

    /// `provider` returns a grayscale mask (white = subject) with the same extent as the image,
    /// or nil when no subject can be found.
    public func setProvider(_ provider: Provider?) {
        lock.lock()
        self.provider = provider
        lock.unlock()
    }

    public func subjectMask(for image: CIImage) -> CIImage? {
        lock.lock()
        let provider = self.provider
        lock.unlock()
        return provider?(image)
    }
}

public struct FilterMask: Filtering, Equatable, Sendable {

    public enum Target: String, CaseIterable, Codable, Sendable {
        case subject
        case background
    }

    public var target: Target

    public init(target: Target) {
        self.target = target
    }

    public func apply(to image: CIImage, sourceImage: CIImage) -> CIImage {
        guard let subject = MaskProvider.shared.subjectMask(for: sourceImage) else { return image }
        let mask = target == .subject ? subject : subject.applyingFilter("CIColorInvert")
        return image.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: sourceImage,
            kCIInputMaskImageKey: mask,
        ])
    }
}
