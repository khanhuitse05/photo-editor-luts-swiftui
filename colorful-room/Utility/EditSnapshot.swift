//
//  EditSnapshot.swift
//  colorful-room
//
//  A Codable, value-type description of every adjustment the editor supports.
//  Single source of truth for recipes (Core Data), recent edits (UserDefaults), batch processing,
//  shared recipe files and Photos adjustment data, so they can never drift apart.
//  Shared with the Photos editing extension: keep it free of app-only types.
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
    /// Tone curves; nil when every curve is the identity.
    var curves: FilterToneCurve?
    /// Limits the edits to the subject or the background; nil for the whole photo.
    var maskTarget: FilterMask.Target?
    /// Film grain strength (0 = off) and size (0 fine … 1 coarse).
    var grainAmount: Double = 0
    var grainSize: Double = 0.5
    /// Light leak strength (0 = off) and look.
    var lightLeakAmount: Double = 0
    var lightLeakStyle: FilterLightLeak.Style = .amber

    init() {}

    /// True when applying this snapshot would leave the photo unchanged.
    var isIdentity: Bool {
        var normalized = self
        if !HLSCoding.hasCustom(normalized.hls) { normalized.hls = "" }
        if normalized.curves?.isIdentity == true { normalized.curves = nil }
        // A mask on its own changes nothing: it only limits where the other edits apply.
        normalized.maskTarget = nil
        // Grain size and leak style mean nothing while their strength is zero.
        if normalized.grainAmount == 0 { normalized.grainSize = EditSnapshot().grainSize }
        if normalized.lightLeakAmount == 0 { normalized.lightLeakStyle = EditSnapshot().lightLeakStyle }
        return normalized == EditSnapshot()
    }

    /// True when the edits are limited to the subject or background (needs a subject mask to render).
    var needsSubjectMask: Bool {
        maskTarget != nil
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
        hls = HLSCoding.encode(filters.hls?.inputShift)
        curves = filters.curves.flatMap { $0.isIdentity ? nil : $0 }
        maskTarget = filters.mask?.target
        grainAmount = filters.grain?.amount ?? 0
        grainSize = filters.grain?.size ?? 0.5
        lightLeakAmount = filters.lightLeak?.amount ?? 0
        lightLeakStyle = filters.lightLeak?.style ?? .amber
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
        if HLSCoding.hasCustom(hls) {
            var f = FilterHLS()
            f.inputShift = HLSCoding.decode(hls)
            hlsFilter = f
        }

        let curves = self.curves.flatMap { $0.isIdentity ? nil : $0 }
        let mask = maskTarget.map(FilterMask.init(target:))
        let grain = grainAmount > 0 ? FilterGrain(amount: grainAmount, size: grainSize) : nil
        let lightLeak = lightLeakAmount > 0 ? FilterLightLeak(amount: lightLeakAmount, style: lightLeakStyle) : nil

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
            $0.curves = curves
            $0.mask = mask
            $0.grain = grain
            $0.lightLeak = lightLeak
        }
    }

    /// Applies this snapshot to `image` (full resolution) and returns the lazily-evaluated result,
    /// cropped back to the source extent (blur produces an infinite extent).
    /// The filters for this snapshot, for rendering many images (e.g. video frames) with one setup.
    func makeFilters() -> EditingStack.Edit.Filters {
        var filters = EditingStack.Edit.Filters()
        filtersUpdate()(&filters)
        return filters
    }

    /// `grainSeed` moves the grain pattern (e.g. per video frame).
    func apply(to image: CIImage, grainSeed: Double = 0) -> CIImage? {
        let stack = EditingStack(source: StaticImageSource(source: image), previewSize: nil, screenScale: 1)
        let update = filtersUpdate()
        stack.set(filters: {
            update(&$0)
            if grainSeed != 0 { $0.grain?.seed = grainSeed }
        })
        return stack.previewImage?.cropped(to: image.extent)
    }

    // MARK: - Codable (tolerant of missing keys so older/newer payloads still decode)

    private enum CodingKeys: String, CodingKey {
        case contrast, saturation, exposure, highlights, shadows, temperature, gaussianBlur,
             vignette, fade, whiteBalanceTemperature, whiteBalanceTint, lutIdentifier, lutAmount,
             colorValueSaturation, colorValueBrightness, colorValueContrast, sharpenSharpness,
             sharpenRadius, unsharpMaskIntensity, unsharpMaskRadius, hls, curves, maskTarget,
             grainAmount, grainSize, lightLeakAmount, lightLeakStyle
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
        curves = try? c.decodeIfPresent(FilterToneCurve.self, forKey: .curves)
        // Unknown targets from a newer version fall back to the whole photo.
        maskTarget = (try? c.decodeIfPresent(String.self, forKey: .maskTarget)).flatMap(FilterMask.Target.init(rawValue:))
        grainAmount = try c.decodeIfPresent(Double.self, forKey: .grainAmount) ?? d.grainAmount
        grainSize = try c.decodeIfPresent(Double.self, forKey: .grainSize) ?? d.grainSize
        lightLeakAmount = try c.decodeIfPresent(Double.self, forKey: .lightLeakAmount) ?? d.lightLeakAmount
        lightLeakStyle = (try? c.decodeIfPresent(String.self, forKey: .lightLeakStyle))
            .flatMap(FilterLightLeak.Style.init(rawValue:)) ?? d.lightLeakStyle
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(contrast, forKey: .contrast)
        try c.encode(saturation, forKey: .saturation)
        try c.encode(exposure, forKey: .exposure)
        try c.encode(highlights, forKey: .highlights)
        try c.encode(shadows, forKey: .shadows)
        try c.encode(temperature, forKey: .temperature)
        try c.encode(gaussianBlur, forKey: .gaussianBlur)
        try c.encode(vignette, forKey: .vignette)
        try c.encode(fade, forKey: .fade)
        try c.encode(whiteBalanceTemperature, forKey: .whiteBalanceTemperature)
        try c.encode(whiteBalanceTint, forKey: .whiteBalanceTint)
        try c.encode(lutIdentifier, forKey: .lutIdentifier)
        try c.encode(lutAmount, forKey: .lutAmount)
        try c.encode(colorValueSaturation, forKey: .colorValueSaturation)
        try c.encode(colorValueBrightness, forKey: .colorValueBrightness)
        try c.encode(colorValueContrast, forKey: .colorValueContrast)
        try c.encode(sharpenSharpness, forKey: .sharpenSharpness)
        try c.encode(sharpenRadius, forKey: .sharpenRadius)
        try c.encode(unsharpMaskIntensity, forKey: .unsharpMaskIntensity)
        try c.encode(unsharpMaskRadius, forKey: .unsharpMaskRadius)
        try c.encode(hls, forKey: .hls)
        try c.encodeIfPresent(curves, forKey: .curves)
        try c.encodeIfPresent(maskTarget?.rawValue, forKey: .maskTarget)
        try c.encode(grainAmount, forKey: .grainAmount)
        try c.encode(grainSize, forKey: .grainSize)
        try c.encode(lightLeakAmount, forKey: .lightLeakAmount)
        try c.encode(lightLeakStyle.rawValue, forKey: .lightLeakStyle)
    }
}
