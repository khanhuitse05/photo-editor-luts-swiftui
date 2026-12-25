//
//  EditSnapshot+Recipe.swift
//  colorful-room
//
//  Bridges `EditSnapshot` to the Core Data `RecipeObject` (app only).
//

import Foundation
import CoreData
@preconcurrency import PixelEnginePackage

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
        curves = recipe.curves
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(FilterToneCurve.self, from: $0) }
            .flatMap { $0.isIdentity ? nil : $0 }
        maskTarget = recipe.maskTarget.flatMap(FilterMask.Target.init(rawValue:))
        grainAmount = recipe.grainAmount
        // Recipes saved before grain existed have no size (0): use the default.
        grainSize = recipe.grainAmount > 0 ? recipe.grainSize : EditSnapshot().grainSize
        lightLeakAmount = recipe.lightLeakAmount
        lightLeakStyle = recipe.lightLeakStyle.flatMap(FilterLightLeak.Style.init(rawValue:)) ?? .amber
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
        recipe.curves = curves
            .flatMap { try? JSONEncoder().encode($0) }
            .flatMap { String(data: $0, encoding: .utf8) }
        recipe.maskTarget = maskTarget?.rawValue
        recipe.grainAmount = grainAmount
        recipe.grainSize = grainSize
        recipe.lightLeakAmount = lightLeakAmount
        recipe.lightLeakStyle = lightLeakAmount > 0 ? lightLeakStyle.rawValue : nil
    }
}
