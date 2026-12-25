//
//  AutoEnhancer.swift
//  colorful-room
//
//  One-tap "Auto": asks Core Image what it would change (`autoAdjustmentFilters`) and maps the
//  suggestions onto the editor's own sliders, so users can fine-tune the result afterwards:
//
//  - CIToneCurve            → RGB curve (Curves)
//  - CIHighlightShadowAdjust → Highlights / Shadows
//  - CIVibrance             → Saturation
//
//  Face balance and red-eye suggestions have no matching slider and are skipped.
//

import Foundation
import CoreImage
@preconcurrency import PixelEnginePackage

struct AutoEnhancement: Equatable, Sendable {
    var toneCurve: [CurvePoint]?
    var highlights: Double?
    var shadows: Double?
    var saturation: Double?

    var isEmpty: Bool {
        toneCurve == nil && highlights == nil && shadows == nil && saturation == nil
    }

    /// Writes the suggestions into `filters`, leaving every other edit (LUT, HSL, per-channel curves…) alone.
    func apply(to filters: inout EditingStack.Edit.Filters) {
        if let toneCurve {
            var curves = filters.curves ?? FilterToneCurve()
            curves.rgb = ToneCurve(points: toneCurve)
            filters.curves = curves.isIdentity ? nil : curves
        }
        if let highlights {
            var f = FilterHighlights()
            f.value = highlights
            filters.highlights = highlights == 0 ? nil : f
        }
        if let shadows {
            var f = FilterShadows()
            f.value = shadows
            filters.shadows = shadows == 0 ? nil : f
        }
        if let saturation {
            var f = FilterSaturation()
            f.value = saturation
            filters.saturation = saturation == 0 ? nil : f
        }
    }
}

enum AutoEnhancer {

    /// Analyses `image` (screen-sized is plenty) off the main thread.
    static func suggest(for image: CIImage) async -> AutoEnhancement {
        let box = UncheckedSendable(image)
        return await Task.detached(priority: .userInitiated) {
            let filters = box.value.autoAdjustmentFilters(options: [
                .redEye: false,
                .crop: false,
                .level: false,
            ])
            return enhancement(from: filters)
        }.value
    }

    /// Maps Core Image's suggested filters onto SnapTune's adjustments. Pure, for testing.
    static func enhancement(from filters: [CIFilter]) -> AutoEnhancement {
        var result = AutoEnhancement()
        for filter in filters {
            switch filter.name {
            case "CIToneCurve":
                let points = (0..<5).compactMap { index -> CurvePoint? in
                    guard let v = filter.value(forKey: "inputPoint\(index)") as? CIVector else { return nil }
                    return CurvePoint(x: clamp(Double(v.x), 0, 1), y: clamp(Double(v.y), 0, 1))
                }
                .sorted { $0.x < $1.x }
                let curve = ToneCurve(points: points)
                if points.count >= 2, !curve.isIdentity {
                    result.toneCurve = points
                }

            case "CIHighlightShadowAdjust":
                if let h = (filter.value(forKey: "inputHighlightAmount") as? NSNumber)?.doubleValue {
                    let value = clamp(1 - h, FilterHighlights.range.min, FilterHighlights.range.max)
                    if abs(value) > 0.005 { result.highlights = value }
                }
                if let s = (filter.value(forKey: "inputShadowAmount") as? NSNumber)?.doubleValue {
                    let value = clamp(s, FilterShadows.range.min, FilterShadows.range.max)
                    if abs(value) > 0.005 { result.shadows = value }
                }

            case "CIVibrance":
                // Vibrance boosts muted colors only; plain saturation is stronger, so scale it down.
                if let amount = (filter.value(forKey: "inputAmount") as? NSNumber)?.doubleValue {
                    let value = clamp(amount * 0.35, FilterSaturation.range.min, FilterSaturation.range.max)
                    if abs(value) > 0.005 { result.saturation = value }
                }

            default:
                break
            }
        }
        return result
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), upper)
    }
}
