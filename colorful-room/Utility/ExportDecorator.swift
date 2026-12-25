//
//  ExportDecorator.swift
//  colorful-room
//
//  Export extras: a border or instant-film frame around the photo and an optional text watermark.
//  All sizes are relative to the photo, so the export preview matches the full-resolution file.
//

import Foundation
import UIKit
import CoreImage

enum ExportBorder: String, CaseIterable, Identifiable, Sendable {
    case none = "None"
    case thin = "Thin"
    case thick = "Thick"
    /// Instant-film frame: narrow sides, deep bottom edge.
    case instant = "Instant"

    var id: String { rawValue }

    /// Border widths as fractions of the photo's shorter edge (left, right, top, bottom).
    var insets: (left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat) {
        switch self {
        case .none: return (0, 0, 0, 0)
        case .thin: return (0.02, 0.02, 0.02, 0.02)
        case .thick: return (0.06, 0.06, 0.06, 0.06)
        case .instant: return (0.06, 0.06, 0.06, 0.22)
        }
    }
}

enum ExportBorderColor: String, CaseIterable, Identifiable, Sendable {
    case white = "White"
    case black = "Black"
    case cream = "Cream"

    var id: String { rawValue }

    var ciColor: CIColor {
        switch self {
        case .white: return CIColor(red: 1, green: 1, blue: 1)
        case .black: return CIColor(red: 0.04, green: 0.04, blue: 0.04)
        case .cream: return CIColor(red: 0.96, green: 0.93, blue: 0.86)
        }
    }

    /// Watermark color that reads on this border.
    var textColor: UIColor {
        self == .black ? .white : UIColor(white: 0.15, alpha: 1)
    }
}

struct ExportDecoration: Equatable, Sendable {
    var border: ExportBorder = .none
    var borderColor: ExportBorderColor = .white
    var watermark: Bool = false
    var watermarkText: String = "SnapTune"

    var isEmpty: Bool {
        border == .none && !hasWatermark
    }

    var hasWatermark: Bool {
        watermark && !watermarkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum ExportDecorator {

    /// Output size of a `size` photo with `border` (for tests and layout).
    static func decoratedSize(for size: CGSize, border: ExportBorder) -> CGSize {
        let edge = min(size.width, size.height)
        let i = border.insets
        return CGSize(
            width: (size.width + edge * (i.left + i.right)).rounded(),
            height: (size.height + edge * (i.top + i.bottom)).rounded()
        )
    }

    /// Adds the border and watermark. The result's origin is (0, 0). Safe from any thread.
    static func decorate(_ image: CIImage, with decoration: ExportDecoration) -> CIImage {
        guard !decoration.isEmpty else { return image }
        let photo = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let size = photo.extent.size
        let edge = min(size.width, size.height)
        let insets = decoration.border.insets

        var result = photo
        var textArea = photo.extent
        if decoration.border != .none {
            let canvasSize = decoratedSize(for: size, border: decoration.border)
            let canvas = CIImage(color: decoration.borderColor.ciColor)
                .cropped(to: CGRect(origin: .zero, size: canvasSize))
            // Core Image's origin is bottom-left: the bottom inset is the lower edge.
            let placed = photo.transformed(by: CGAffineTransform(
                translationX: (edge * insets.left).rounded(),
                y: (edge * insets.bottom).rounded()
            ))
            result = placed.composited(over: canvas)
            if decoration.border == .instant {
                // The deep bottom edge holds the caption, like writing on an instant print.
                textArea = CGRect(x: 0, y: 0, width: canvasSize.width, height: (edge * insets.bottom).rounded())
            }
        }

        if decoration.hasWatermark, let text = watermarkImage(
            decoration.watermarkText,
            height: edge * (decoration.border == .instant ? 0.045 : 0.032),
            color: decoration.border == .instant ? decoration.borderColor.textColor : .white
        ) {
            let margin = edge * 0.03
            let x: CGFloat
            let y: CGFloat
            if decoration.border == .instant {
                x = textArea.midX - text.extent.width / 2
                y = textArea.midY - text.extent.height / 2
            } else {
                // Bottom-right corner of the photo itself.
                let photoRect = CGRect(
                    x: decoration.border == .none ? 0 : (edge * insets.left).rounded(),
                    y: decoration.border == .none ? 0 : (edge * insets.bottom).rounded(),
                    width: size.width,
                    height: size.height
                )
                x = photoRect.maxX - margin - text.extent.width
                y = photoRect.minY + margin
            }
            result = text
                .transformed(by: CGAffineTransform(translationX: x - text.extent.minX, y: y - text.extent.minY))
                .composited(over: result)
        }
        return result
    }

    /// The watermark text rendered at roughly `height` pixels tall, slightly transparent, with a soft shadow.
    private static func watermarkImage(_ text: String, height: CGFloat, color: UIColor) -> CIImage? {
        guard height > 1 else { return nil }
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(color == .white ? 0.45 : 0)
        shadow.shadowBlurRadius = height * 0.15
        shadow.shadowOffset = .zero
        let font = UIFont.systemFont(ofSize: height, weight: .semibold)
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color.withAlphaComponent(0.85),
            .kern: height * 0.06,
            .shadow: shadow,
        ])
        guard let output = CIFilter(name: "CIAttributedTextImageGenerator", parameters: [
            "inputText": attributed,
            "inputScaleFactor": 1,
        ])?.outputImage, !output.extent.isEmpty else { return nil }
        return output
    }
}
