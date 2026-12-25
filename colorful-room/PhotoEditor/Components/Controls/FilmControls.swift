//
//  FilmControls.swift
//  colorful-room
//
//  Analog effects: film grain (amount + size) and light leaks (amount + style).
//

import SwiftUI
import PixelEnginePackage

struct GrainControl: View {

    @State private var amount: Double = 0
    @State private var size: Double = 0.5

    var body: some View {
        VStack(spacing: 8) {
            FilterSlider(
                value: Binding(get: { amount }, set: { amount = $0; valueChanged() }),
                range: (FilterGrain.range.min, FilterGrain.range.max),
                lable: String(localized: "Amount"),
                defaultValue: 0,
                rangeDisplay: (0, 100)
            )
            FilterSlider(
                value: Binding(get: { size }, set: { size = $0; valueChanged() }),
                range: (FilterGrain.sizeRange.min, FilterGrain.sizeRange.max),
                lable: String(localized: "Size"),
                defaultValue: 0.5,
                rangeDisplay: (0, 100)
            )
            .disabled(amount == 0)
            .opacity(amount == 0 ? 0.5 : 1)
        }
        .onAppear {
            let grain = PECtl.shared.editState.currentEdit.filters.grain
            amount = grain?.amount ?? 0
            size = grain?.size ?? 0.5
        }
    }

    private func valueChanged() {
        let filter = amount > 0 ? FilterGrain(amount: amount, size: size) : nil
        PECtl.shared.didReceive(action: .setFilter { $0.grain = filter })
    }
}

struct LightLeakControl: View {

    @State private var amount: Double = 0
    @State private var style: FilterLightLeak.Style = .amber

    var body: some View {
        VStack(spacing: 12) {
            Picker("Style", selection: Binding(get: { style }, set: { style = $0; styleChanged() })) {
                ForEach(FilterLightLeak.Style.allCases, id: \.self) { style in
                    Text(style.title).tag(style)
                }
            }
            .pickerStyle(.segmented)

            FilterSlider(
                value: Binding(get: { amount }, set: { amount = $0; valueChanged() }),
                range: (FilterLightLeak.range.min, FilterLightLeak.range.max),
                lable: String(localized: "Amount"),
                defaultValue: 0,
                rangeDisplay: (0, 100)
            )
        }
        .onAppear {
            let leak = PECtl.shared.editState.currentEdit.filters.lightLeak
            amount = leak?.amount ?? 0
            style = leak?.style ?? .amber
        }
    }

    /// Picking a style with the strength at zero would show nothing: start at a visible amount.
    private func styleChanged() {
        HapticManager.selection()
        if amount == 0 { amount = 0.5 }
        valueChanged()
    }

    private func valueChanged() {
        let filter = amount > 0 ? FilterLightLeak(amount: amount, style: style) : nil
        PECtl.shared.didReceive(action: .setFilter { $0.lightLeak = filter })
    }
}

extension FilterLightLeak.Style {
    var title: LocalizedStringKey {
        switch self {
        case .amber: return "Amber"
        case .rose: return "Rose"
        case .haze: return "Haze"
        case .prism: return "Prism"
        }
    }
}
