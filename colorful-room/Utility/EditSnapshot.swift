//
//  EditSnapshot.swift
//  colorful-room
//
//  A Codable, value-type description of every adjustment the editor supports.
//  Single source of truth for recipes (Core Data), recent edits (UserDefaults)
//  and batch processing, so the three can never drift apart again.
//

import Foundation
import CoreImage
@preconcurrency import PixelEnginePackage

struct EditSnapshot: Codable, Equatable, Sendable {
    var contrast: Double = 0
    var saturation: Double = 0
    var exposure: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    var temperature: Double = 0
    var gaussianBlur: Double = 0
    var vignette: Double = 0
    var fade: Double = 0
    var whiteBalanceTemperature: Double = 0
    var whiteBalanceTint: Double = 0
    var lutIdentifier: String = ""
    var lutAmount: Double = 1
    var colorValueSaturation: Double = 1
    var colorValueBrightness: Double = 0
    var colorValueContrast: Double = 1
    var sharpenSharpness: Double = 0
    var sharpenRadius: Double = 0
    var unsharpMaskIntensity: Double = 0
    var unsharpMaskRadius: Double = 0
    var hls: String = ""

    init() {}

    /// True when applying this snapshot would leave the photo unchanged.
    var isIdentity: Bool {
        var normalized = self
        if !RecipeUtils.hasCustomHLS(normalized.hls) { normalized.hls = "" }
        return normalized == EditSnapshot()
    }

    // MARK: - Filters <-> Snapshot

    init(filters: EditingStack.Edit.Filters) {
        contrast = filters.contrast?.value ?? 0
        saturation = filters.saturation?.value ?? 0
        exposure = filters.exposure?.value ?? 0
        highlights = filters.highlights?.value ?? 0
        shadows = filters.shadows?.value ?? 0
        temperature = filters.temperature?.value ?? 0
        gaussianBlur = filters.gaussianBlur?.value ?? 0
        vignette = filters.vignette?.value ?? 0
        fade = filters.fade?.intensity ?? 0
        whiteBalanceTemperature = filters.whiteBalance?.valueTemperature ?? 0
        whiteBalanceTint = filters.whiteBalance?.valueTint ?? 0
        lutIdentifier = filters.colorCube?.identifier ?? ""
        lutAmount = filters.colorCube?.amount ?? 1
        colorValueSaturation = filters.color?.valueSaturation ?? 1
        colorValueBrightness = filters.color?.valueBrightness ?? 0
        colorValueContrast = filters.color?.valueContrast ?? 1
        sharpenSharpness = filters.sharpen?.sharpness ?? 0
        sharpenRadius = filters.sharpen?.radius ?? 0
        unsharpMaskIntensity = filters.unsharpMask?.intensity ?? 0
        unsharpMaskRadius = filters.unsharpMask?.radius ?? 0
        hls = RecipeUtils.arrayVectorToString(filters.hls?.inputShift)
    }

    /// Returns a mutation that replaces every supported filter with this snapshot's values.
    /// Default values become `nil` filters so they cost nothing at render time.
    /// Thread-safe: the LUT comes from `LUTCache`, which may be called from any thread.
    func filtersUpdate() -> (inout EditingStack.Edit.Filters) -> Void {
        func scalar<F>(_ value: Double, _ make: () -> F, _ set: (inout F, Double) -> Void) -> F? {
            guard value != 0 else { return nil }
            var f = make()
            set(&f, value)
            return f
        }

        let contrast = scalar(self.contrast, FilterContrast.init) { $0.value = $1 }
        let saturation = scalar(self.saturation, FilterSaturation.init) { $0.value = $1 }
        let exposure = scalar(self.exposure, FilterExposure.init) { $0.value = $1 }
        let highlights = scalar(self.highlights, FilterHighlights.init) { $0.value = $1 }
        let shadows = scalar(self.shadows, FilterShadows.init) { $0.value = $1 }
        let temperature = scalar(self.temperature, FilterTemperature.init) { $0.value = $1 }
        let gaussianBlur = scalar(self.gaussianBlur, FilterGaussianBlur.init) { $0.value = $1 }
        let vignette = scalar(self.vignette, FilterVignette.init) { $0.value = $1 }
        let fade = scalar(self.fade, FilterFade.init) { $0.intensity = $1 }

        var whiteBalance: FilterWhiteBalance?
        if whiteBalanceTemperature != 0 || whiteBalanceTint != 0 {
            var f = FilterWhiteBalance()
            f.valueTemperature = whiteBalanceTemperature
            f.valueTint = whiteBalanceTint
            whiteBalance = f
        }

        var colorCube = LUTCache.shared.cube(identifier: lutIdentifier)
        colorCube?.amount = lutAmount

        // Core Data defaults leave saturation/contrast at 0.0 when unset: treat 0 and 1 as "unset"
        // rather than applying a zero-contrast solid-gray filter.
        var color: FilterColor?
        if colorValueBrightness != 0
            || (colorValueSaturation != 0 && colorValueSaturation != 1)
            || (colorValueContrast != 0 && colorValueContrast != 1) {
            var f = FilterColor()
            f.valueSaturation = colorValueSaturation == 0 ? 1 : colorValueSaturation
            f.valueBrightness = colorValueBrightness
            f.valueContrast = colorValueContrast == 0 ? 1 : colorValueContrast
            color = f
        }

        var sharpen: FilterSharpen?
        if sharpenSharpness != 0 || sharpenRadius != 0 {
            var f = FilterSharpen()
            f.sharpness = sharpenSharpness
            f.radius = sharpenRadius
            sharpen = f
        }

        var unsharpMask: FilterUnsharpMask?
        if unsharpMaskIntensity != 0 || unsharpMaskRadius != 0 {
            var f = FilterUnsharpMask()
            f.intensity = unsharpMaskIntensity
            f.radius = unsharpMaskRadius
            unsharpMask = f
        }

        var hlsFilter: FilterHLS?
        if RecipeUtils.hasCustomHLS(hls) {
            var f = FilterHLS()
            f.inputShift = RecipeUtils.stringToArrayVector(hls)
            hlsFilter = f
        }

        return {
            $0.contrast = contrast
            $0.saturation = saturation
            $0.exposure = exposure
            $0.highlights = highlights
            $0.shadows = shadows
            $0.temperature = temperature
            $0.gaussianBlur = gaussianBlur
            $0.vignette = vignette
            $0.fade = fade
            $0.whiteBalance = whiteBalance
            $0.colorCube = colorCube
            $0.color = color
            $0.sharpen = sharpen
            $0.unsharpMask = unsharpMask
            $0.hls = hlsFilter
        }
    }

    /// Applies this snapshot to `image` (full resolution) and returns the lazily-evaluated result,
    /// cropped back to the source extent (blur produces an infinite extent).
    func apply(to image: CIImage) -> CIImage? {
        let stack = EditingStack(source: StaticImageSource(source: image), previewSize: nil, screenScale: 1)
        stack.set(filters: filtersUpdate())
        return stack.previewImage?.cropped(to: image.extent)
    }

    // MARK: - Codable (tolerant of missing keys so older/newer payloads still decode)

    private enum CodingKeys: String, CodingKey {
        case contrast, saturation, exposure, highlights, shadows, temperature, gaussianBlur,
             vignette, fade, whiteBalanceTemperature, whiteBalanceTint, lutIdentifier, lutAmount,
             colorValueSaturation, colorValueBrightness, colorValueContrast, sharpenSharpness,
             sharpenRadius, unsharpMaskIntensity, unsharpMaskRadius, hls
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EditSnapshot()
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? d.contrast
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? d.saturation
        exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) ?? d.exposure
        highlights = try c.decodeIfPresent(Double.self, forKey: .highlights) ?? d.highlights
        shadows = try c.decodeIfPresent(Double.self, forKey: .shadows) ?? d.shadows
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature) ?? d.temperature
        gaussianBlur = try c.decodeIfPresent(Double.self, forKey: .gaussianBlur) ?? d.gaussianBlur
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? d.vignette
        fade = try c.decodeIfPresent(Double.self, forKey: .fade) ?? d.fade
        whiteBalanceTemperature = try c.decodeIfPresent(Double.self, forKey: .whiteBalanceTemperature) ?? d.whiteBalanceTemperature
        whiteBalanceTint = try c.decodeIfPresent(Double.self, forKey: .whiteBalanceTint) ?? d.whiteBalanceTint
        lutIdentifier = try c.decodeIfPresent(String.self, forKey: .lutIdentifier) ?? d.lutIdentifier
        lutAmount = try c.decodeIfPresent(Double.self, forKey: .lutAmount) ?? d.lutAmount
        colorValueSaturation = try c.decodeIfPresent(Double.self, forKey: .colorValueSaturation) ?? d.colorValueSaturation
        colorValueBrightness = try c.decodeIfPresent(Double.self, forKey: .colorValueBrightness) ?? d.colorValueBrightness
        colorValueContrast = try c.decodeIfPresent(Double.self, forKey: .colorValueContrast) ?? d.colorValueContrast
        sharpenSharpness = try c.decodeIfPresent(Double.self, forKey: .sharpenSharpness) ?? d.sharpenSharpness
        sharpenRadius = try c.decodeIfPresent(Double.self, forKey: .sharpenRadius) ?? d.sharpenRadius
        unsharpMaskIntensity = try c.decodeIfPresent(Double.self, forKey: .unsharpMaskIntensity) ?? d.unsharpMaskIntensity
        unsharpMaskRadius = try c.decodeIfPresent(Double.self, forKey: .unsharpMaskRadius) ?? d.unsharpMaskRadius
        hls = try c.decodeIfPresent(String.self, forKey: .hls) ?? d.hls
    }
}

// MARK: - Core Data bridging

extension EditSnapshot {
    init(recipe: RecipeObject) {
        contrast = recipe.contrast
        saturation = recipe.saturation
        exposure = recipe.exposure
        highlights = recipe.highlights
        shadows = recipe.shadows
        temperature = recipe.temperature
        gaussianBlur = recipe.gaussianBlur
        vignette = recipe.vignette
        fade = recipe.fade
        whiteBalanceTemperature = recipe.whiteBalanceTemperature
        whiteBalanceTint = recipe.whiteBalanceTint
        lutIdentifier = recipe.lutIdentifier ?? ""
        lutAmount = recipe.lutAmount
        colorValueSaturation = recipe.colorValueSaturation
        colorValueBrightness = recipe.colorValueBrightness
        colorValueContrast = recipe.colorValueContrast
        sharpenSharpness = recipe.sharpenSharpness
        sharpenRadius = recipe.sharpenRadius
        unsharpMaskIntensity = recipe.unsharpMaskIntensity
        unsharpMaskRadius = recipe.unsharpMaskRadius
        hls = recipe.hls ?? ""
    }

    func write(to recipe: RecipeObject) {
        recipe.contrast = contrast
        recipe.saturation = saturation
        recipe.exposure = exposure
        recipe.highlights = highlights
        recipe.shadows = shadows
        recipe.temperature = temperature
        recipe.gaussianBlur = gaussianBlur
        recipe.vignette = vignette
        recipe.fade = fade
        recipe.whiteBalanceTemperature = whiteBalanceTemperature
        recipe.whiteBalanceTint = whiteBalanceTint
        recipe.lutIdentifier = lutIdentifier
        recipe.lutAmount = lutAmount
        recipe.colorValueSaturation = colorValueSaturation
        recipe.colorValueBrightness = colorValueBrightness
        recipe.colorValueContrast = colorValueContrast
        recipe.sharpenSharpness = sharpenSharpness
        recipe.sharpenRadius = sharpenRadius
        recipe.unsharpMaskIntensity = unsharpMaskIntensity
        recipe.unsharpMaskRadius = unsharpMaskRadius
        recipe.hls = hls
    }
}
