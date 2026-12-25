//
//  PhotoExtensionView.swift
//  SnapTunePhotoExtension
//
//  The editor shown inside Photos: preview (press and hold for the original), then Looks (LUT
//  collections + intensity), Adjust (core sliders) and Apply To (whole photo / subject / background).
//  Photos supplies the Cancel / Done bar.
//

import SwiftUI
@preconcurrency import PixelEnginePackage

struct PhotoExtensionView: View {

    @Bindable var model: PhotoExtensionModel

    enum Tab: Hashable { case looks, adjust, applyTo }

    @State private var tab: Tab = .looks
    @State private var collectionIndex = 0
    @State private var showingOriginal = false

    private var collections: [LUTCollectionInfo] { LUTCatalog.collections }

    var body: some View {
        GeometryReader { geo in
            let isWide = geo.size.width > geo.size.height
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                previewArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                controls
                    .frame(width: isWide ? 380 : nil, height: isWide ? nil : 270)
            }
        }
        .preferredColorScheme(.dark)
        .disabled(model.isSaving)
        .overlay {
            if model.isSaving {
                ProgressView("Saving…")
                    .padding(24)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
            }
        }
        .alert("No Subject Found", isPresented: Binding(get: { model.maskMessage != nil }, set: { if !$0 { model.maskMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.maskMessage ?? "")
        }
    }

    // MARK: - Preview

    private var previewArea: some View {
        ZStack {
            if let image = showingOriginal ? model.original : (model.preview ?? model.original) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
            } else {
                ProgressView()
            }
        }
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.15, maximumDistance: 40) {
        } onPressingChanged: { pressing in
            showingOriginal = pressing
        }
        .accessibilityElement()
        .accessibilityLabel(showingOriginal ? "Original photo" : "Edited photo")
        .accessibilityHint("Press and hold to compare with the original")
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 12) {
            Picker("Tool", selection: $tab) {
                Text("Looks").tag(Tab.looks)
                Text("Adjust").tag(Tab.adjust)
                if !model.isMotion {
                    Text("Apply To").tag(Tab.applyTo)
                }
            }
            .pickerStyle(.segmented)

            if model.isMotion {
                Text("The look is applied to every frame.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            switch tab {
            case .looks: looks
            case .adjust: adjust
            case .applyTo: applyTo
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .padding(8)
    }

    // MARK: Looks

    private var looks: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(collections.enumerated()), id: \.offset) { index, collection in
                        Button(collection.name) {
                            HapticManager.selection()
                            collectionIndex = index
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassEffect(collectionIndex == index ? .regular.tint(.accentColor.opacity(0.5)).interactive() : .regular.interactive(), in: .capsule)
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(collectionIndex == index ? .isSelected : [])
                    }
                }
            }

            let collection = collections[collectionIndex]
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    lutTile(name: String(localized: "None"), image: nil, identifier: "")
                    ForEach(model.thumbnails[collection.identifier] ?? []) { preview in
                        lutTile(name: preview.name, image: preview.image, identifier: preview.identifier)
                    }
                    if model.thumbnails[collection.identifier] == nil {
                        ProgressView().frame(width: 64, height: 64)
                    }
                }
            }
            .task(id: collection.identifier) {
                await model.loadThumbnails(for: collection)
            }

            if !model.snapshot.lutIdentifier.isEmpty {
                FilterSlider(value: $model.snapshot.lutAmount, range: (0, 1), lable: "Intensity", defaultValue: 1, rangeDisplay: (0, 100))
            }
        }
    }

    private func lutTile(name: String, image: CGImage?, identifier: String) -> some View {
        let selected = model.snapshot.lutIdentifier == identifier
        return Button {
            HapticManager.selection()
            model.selectLUT(identifier)
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: "circle.slash")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(uiColor: .tertiarySystemFill))
                    }
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(selected ? Color.accentColor : .clear, lineWidth: 2)
                }
                Text(name)
                    .font(.caption2)
                    .foregroundStyle(selected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Adjust

    private var adjust: some View {
        ScrollView {
            VStack(spacing: 14) {
                FilterSlider(value: $model.snapshot.exposure, range: (FilterExposure.range.min, FilterExposure.range.max), lable: "Brightness")
                FilterSlider(value: $model.snapshot.contrast, range: (FilterContrast.range.min, FilterContrast.range.max), lable: "Contrast")
                FilterSlider(value: $model.snapshot.saturation, range: (FilterSaturation.range.min, FilterSaturation.range.max), lable: "Saturation")
                FilterSlider(value: $model.snapshot.temperature, range: (FilterTemperature.range.min, FilterTemperature.range.max), lable: "Warmth")
                FilterSlider(value: $model.snapshot.highlights, range: (FilterHighlights.range.min, FilterHighlights.range.max), lable: "Highlights", rangeDisplay: (0, 100))
                FilterSlider(value: $model.snapshot.shadows, range: (FilterShadows.range.min, FilterShadows.range.max), lable: "Shadows")
                FilterSlider(value: $model.snapshot.fade, range: (0, 1), lable: "Fade", rangeDisplay: (0, 100))
                FilterSlider(value: $model.snapshot.vignette, range: (FilterVignette.range.min, FilterVignette.range.max), lable: "Vignette", rangeDisplay: (0, 100))

                Button("Reset Adjustments", role: .destructive) {
                    HapticManager.impact(.light)
                    var reset = EditSnapshot()
                    reset.lutIdentifier = model.snapshot.lutIdentifier
                    reset.lutAmount = model.snapshot.lutAmount
                    reset.maskTarget = model.snapshot.maskTarget
                    reset.curves = model.snapshot.curves
                    reset.hls = model.snapshot.hls
                    model.snapshot = reset
                }
                .font(.footnote)
                .padding(.top, 4)
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: Apply to

    private var applyTo: some View {
        VStack(spacing: 12) {
            Picker("Apply edits to", selection: Binding(
                get: { model.snapshot.maskTarget },
                set: { target in Task { await model.setMaskTarget(target) } }
            )) {
                Text("Whole Photo").tag(FilterMask.Target?.none)
                Text("Subject").tag(FilterMask.Target?.some(.subject))
                Text("Background").tag(FilterMask.Target?.some(.background))
            }
            .pickerStyle(.segmented)
            .disabled(model.isFindingSubject)

            if model.isFindingSubject {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Finding the subject…")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else {
                Text("Limit your look and adjustments to the subject or the background.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}
