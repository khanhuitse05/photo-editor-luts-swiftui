//
//  ImagePreviewView.swift
//  colorful-room
//
//  Created by macOS on 7/8/20.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import SwiftUI

struct ImagePreviewView: View {
    var image: UIImage
    var originalImage: UIImage?

    @State private var contentMode: ContentMode = .fit
    @State private var scale: CGFloat = 1.0
    @GestureState private var magnifyBy: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @GestureState private var dragOffset: CGSize = .zero
    @State private var isShowingOriginal = false
    /// Before/after split: the original is shown left of a draggable divider.
    @State private var isSplit = false
    /// Divider position, as a fraction of the view's width.
    @State private var splitPosition: CGFloat = 0.5
    @AppStorage("preview.showsHistogram") private var showsHistogram = false

    private var currentScale: CGFloat {
        min(max(scale * magnifyBy, 1.0), 5.0)
    }

    var body: some View {
        GeometryReader { geo in
            let displayImage = (isShowingOriginal && originalImage != nil)
                ? originalImage!
                : image

            ZStack {
                photo(displayImage, in: geo.size)
                    .contentShape(Rectangle())
                    .gesture(magnification)
                    .simultaneousGesture(drag)
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(duration: 0.3)) {
                            if scale > 1.0 {
                                // Reset zoom
                                scale = 1.0
                                offset = .zero
                            } else {
                                contentMode = contentMode == .fit ? .fill : .fit
                            }
                        }
                        HapticManager.impact(.light)
                    }

                // The original, left of the divider, with the same zoom and pan as the edit.
                if isSplit, !isShowingOriginal, let originalImage {
                    photo(originalImage, in: geo.size)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: geo.size.width * splitPosition)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    SplitDivider(position: $splitPosition, width: geo.size.width)
                }

                overlays
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Photo preview")
        .accessibilityHint("Double-tap to toggle fit and fill. Pinch to zoom. Use compare button to see original.")
    }

    private func photo(_ uiImage: UIImage, in size: CGSize) -> some View {
        Image(uiImage: uiImage)
            .resizable()
            .aspectRatio(contentMode: contentMode)
            .scaleEffect(currentScale)
            .offset(
                x: offset.width + dragOffset.width,
                y: offset.height + dragOffset.height
            )
            .frame(width: size.width, height: size.height, alignment: .center)
            .clipped()
    }

    // MARK: - Overlays

    @ViewBuilder
    private var overlays: some View {
        VStack {
            HStack(alignment: .top) {
                if isSplit && !isShowingOriginal {
                    PreviewBadge(text: "Before")
                }
                Spacer()
                if isShowingOriginal {
                    PreviewBadge(text: "Original")
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                Spacer()
                if showsHistogram {
                    HistogramOverlay(image: image)
                        .transition(.opacity)
                } else if isSplit && !isShowingOriginal {
                    PreviewBadge(text: "After")
                }
            }

            Spacer()

            HStack(spacing: 8) {
                if originalImage != nil {
                    CompareButton(isShowingOriginal: $isShowingOriginal)

                    PreviewToggleButton(
                        isOn: isSplit,
                        systemImage: "rectangle.split.2x1",
                        label: "Before and after split",
                        hint: "Shows the original left of a divider you can drag"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isSplit.toggle()
                            if isSplit { splitPosition = 0.5 }
                        }
                    }
                }
                Spacer()
                PreviewToggleButton(
                    isOn: showsHistogram,
                    systemImage: "chart.bar.xaxis",
                    label: "Histogram",
                    hint: "Shows a live histogram of the edited photo"
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) { showsHistogram.toggle() }
                }
            }
        }
        .padding(12)
        .animation(.easeInOut(duration: 0.2), value: isShowingOriginal)
    }

    // MARK: - Gestures

    private var magnification: some Gesture {
        MagnifyGesture()
            .updating($magnifyBy) { value, gestureState, _ in
                gestureState = value.magnification
            }
            .onEnded { value in
                let newScale = scale * value.magnification
                if newScale <= 1.0 {
                    withAnimation(.spring(duration: 0.3)) {
                        scale = 1.0
                        offset = .zero
                    }
                } else {
                    scale = min(newScale, 5.0)
                }
            }
    }

    private var drag: some Gesture {
        DragGesture()
            .updating($dragOffset) { value, gestureState, _ in
                if scale * magnifyBy > 1.0 {
                    gestureState = value.translation
                }
            }
            .onEnded { value in
                if scale > 1.0 {
                    offset = CGSize(
                        width: offset.width + value.translation.width,
                        height: offset.height + value.translation.height
                    )
                }
            }
    }
}

// MARK: - Split divider

/// The before/after divider: a thin line with a grab handle, dragged horizontally.
private struct SplitDivider: View {
    @Binding var position: CGFloat
    let width: CGFloat

    @State private var startPosition: CGFloat?

    var body: some View {
        let x = width * position
        ZStack {
            Rectangle()
                .fill(.white)
                .frame(width: 2)
                .shadow(color: .black.opacity(0.4), radius: 2)
            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        // A wide, invisible hit area makes the thin line easy to grab.
        .frame(width: 44)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .offset(x: x - 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if startPosition == nil { startPosition = position }
                    let start = startPosition ?? position
                    position = min(max(start + value.translation.width / max(width, 1), 0.02), 0.98)
                }
                .onEnded { _ in startPosition = nil }
        )
        .accessibilityElement()
        .accessibilityLabel("Before and after divider")
        .accessibilityValue("\(Int((position * 100).rounded())) percent original")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: position = min(position + 0.1, 0.98)
            case .decrement: position = max(position - 0.1, 0.02)
            @unknown default: break
            }
        }
    }
}

// MARK: - Histogram

/// Live RGB histogram of the edited preview.
private struct HistogramOverlay: View {
    let image: UIImage
    @State private var histogram: Histogram?

    var body: some View {
        Canvas { context, size in
            guard let histogram else { return }
            context.blendMode = .screen
            let channels: [([Float], Color)] = [
                (histogram.red, .red), (histogram.green, .green), (histogram.blue, .blue),
            ]
            for (bins, color) in channels where bins.count > 1 {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in bins.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(bins.count - 1)
                    path.addLine(to: CGPoint(x: x, y: size.height * (1 - CGFloat(v))))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(color.opacity(0.7)))
            }
        }
        .frame(width: 128, height: 64)
        .padding(6)
        .background(.black.opacity(0.35), in: .rect(cornerRadius: DesignTokens.cornerRadiusSmall))
        .glassEffect(.regular, in: .rect(cornerRadius: DesignTokens.cornerRadiusSmall))
        .task(id: ObjectIdentifier(image)) {
            // Re-rendered previews arrive many times a second while sliding: skip stale ones.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, let cg = image.cgImage else { return }
            let result = await Histogram.compute(cg)
            if !Task.isCancelled { histogram = result }
        }
        .accessibilityLabel("Histogram of the edited photo")
    }
}

// MARK: - Buttons & badges

private struct PreviewBadge: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.caption)
            .fontWeight(.semibold)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
    }
}

private struct PreviewToggleButton: View {
    let isOn: Bool
    let systemImage: String
    let label: LocalizedStringKey
    let hint: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button {
            HapticManager.selection()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOn ? Color.accentColor : .primary)
                .frame(width: 32, height: 32)
                .glassEffect(isOn ? .regular.tint(Color.accentColor.opacity(0.35)).interactive() : .regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Compare Button

struct CompareButton: View {
    @Binding var isShowingOriginal: Bool

    var body: some View {
        Image(systemName: isShowingOriginal ? "eye.fill" : "eye")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 32, height: 32)
            .glassEffect(.regular.interactive(), in: .circle)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isShowingOriginal {
                            isShowingOriginal = true
                            HapticManager.impact(.light)
                        }
                    }
                    .onEnded { _ in
                        isShowingOriginal = false
                    }
            )
            .accessibilityLabel("Compare with original")
            .accessibilityHint("Press and hold to see the original photo")
    }
}

struct ImagePreviewView_Previews: PreviewProvider {
    static var previews: some View {
        ImagePreviewView(image: UIImage(named: "carem") ?? UIImage())
    }
}
