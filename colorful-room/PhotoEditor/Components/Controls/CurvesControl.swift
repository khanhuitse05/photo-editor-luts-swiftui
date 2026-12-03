//
//  CurvesControl.swift
//  colorful-room
//
//  RGB + per-channel tone curves over a histogram of the current photo.
//  Tap the graph to add a point, drag points to shape the curve, drag a point off the graph to
//  remove it. End points move vertically only.
//

import SwiftUI
import PixelEnginePackage

struct CurvesControl: View {

    @Environment(PECtl.self) private var shared

    @State private var curves = FilterToneCurve()
    @State private var channel: FilterToneCurve.Channel = .rgb
    @State private var histogram: Histogram?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                ForEach(FilterToneCurve.Channel.allCases, id: \.self) { item in
                    channelButton(item)
                }
                Spacer()
                Button {
                    HapticManager.impact(.light)
                    curves[channel] = .identity
                    valueChanged()
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.glass)
                .disabled(curves[channel].isIdentity)
                .accessibilityLabel("Reset \(channel.displayName) curve")
            }

            CurveEditor(
                curve: Binding(
                    get: { curves[channel] },
                    set: { curves[channel] = $0; valueChanged() }
                ),
                others: FilterToneCurve.Channel.allCases
                    .filter { $0 != channel && !curves[$0].isIdentity }
                    .map { (curves[$0], $0.color) },
                color: channel.color,
                histogram: histogram?.bins(for: channel)
            )
            .frame(height: 140)
        }
        .onAppear(perform: didReceiveCurrentEdit)
        .task { await loadHistogram() }
    }

    private func channelButton(_ item: FilterToneCurve.Channel) -> some View {
        Button {
            HapticManager.selection()
            channel = item
        } label: {
            Text(item.shortName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(item == .rgb ? Color.primary : item.color)
                .frame(width: 34, height: 28)
                .glassEffect(
                    channel == item ? .regular.tint(item.color.opacity(0.35)).interactive() : .regular.interactive(),
                    in: .capsule
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.displayName) curve")
        .accessibilityAddTraits(channel == item ? .isSelected : [])
    }

    private func didReceiveCurrentEdit() {
        curves = shared.editState?.currentEdit.filters.curves ?? FilterToneCurve()
    }

    private func valueChanged() {
        let value = curves
        shared.didReceive(action: .setFilter { $0.curves = value.isIdentity ? nil : value })
    }

    private func loadHistogram() async {
        guard let cg = shared.originalPreview?.cgImage else { return }
        histogram = await Histogram.compute(cg)
    }
}

// MARK: - Graph

private struct CurveEditor: View {
    @Binding var curve: ToneCurve
    var others: [(ToneCurve, Color)]
    var color: Color
    var histogram: [Float]?

    @State private var dragIndex: Int?
    @State private var removing = false

    /// Room around the graph so end-point handles aren't clipped.
    private let inset: CGFloat = 10
    /// How far a point can be dragged outside the graph before it's removed.
    private let removeDistance: CGFloat = 36

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size).insetBy(dx: inset, dy: inset)
            Canvas { context, _ in
                draw(in: rect, context: &context)
            }
            .contentShape(Rectangle())
            .gesture(drag(in: rect))
        }
        .accessibilityElement()
        .accessibilityLabel("Tone curve")
        .accessibilityValue(accessibilityDescription)
        .accessibilityHint("Tap to add a point, drag points to shape the curve, drag a point off the graph to remove it.")
        .accessibilityAdjustableAction { direction in
            // Raise or lower the midtones with VoiceOver.
            let delta = direction == .increment ? 0.05 : -0.05
            let y = curve.value(at: 0.5) + delta
            var updated = curve
            updated.insert(CurvePoint(x: 0.5, y: y))
            curve = updated
        }
    }

    private var accessibilityDescription: String {
        let mid = Int((curve.value(at: 0.5) * 100).rounded())
        return String(localized: "\(curve.points.count) points, midtones at \(mid) percent")
    }

    // MARK: Drawing

    private func position(_ p: CurvePoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + p.x * rect.width, y: rect.maxY - p.y * rect.height)
    }

    private func value(_ location: CGPoint, in rect: CGRect) -> CurvePoint {
        CurvePoint(
            x: Double((location.x - rect.minX) / rect.width),
            y: Double((rect.maxY - location.y) / rect.height)
        )
    }

    private func path(for curve: ToneCurve, in rect: CGRect) -> Path {
        let samples = curve.samples(count: 96)
        var path = Path()
        for (i, y) in samples.enumerated() {
            let p = position(CurvePoint(x: Double(i) / Double(samples.count - 1), y: y), in: rect)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }

    private func draw(in rect: CGRect, context: inout GraphicsContext) {
        // Background and grid
        context.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(Color.primary.opacity(0.06)))
        var grid = Path()
        for i in 1..<4 {
            let f = CGFloat(i) / 4
            grid.move(to: CGPoint(x: rect.minX + rect.width * f, y: rect.minY))
            grid.addLine(to: CGPoint(x: rect.minX + rect.width * f, y: rect.maxY))
            grid.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * f))
            grid.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * f))
        }
        context.stroke(grid, with: .color(Color.primary.opacity(0.12)), lineWidth: 0.5)

        // Histogram
        if let histogram, histogram.count > 1 {
            var area = Path()
            area.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            for (i, v) in histogram.enumerated() {
                let x = rect.minX + rect.width * CGFloat(i) / CGFloat(histogram.count - 1)
                area.addLine(to: CGPoint(x: x, y: rect.maxY - rect.height * CGFloat(v) * 0.9))
            }
            area.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            area.closeSubpath()
            context.fill(area, with: .color(color.opacity(0.18)))
        }

        // Reference diagonal
        var diagonal = Path()
        diagonal.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        diagonal.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        context.stroke(diagonal, with: .color(Color.primary.opacity(0.2)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

        // Other edited channels, faint
        for (other, otherColor) in others {
            context.stroke(path(for: other, in: rect), with: .color(otherColor.opacity(0.35)), lineWidth: 1)
        }

        // Active curve and its points
        context.stroke(path(for: curve, in: rect), with: .color(color), lineWidth: 2)
        for (i, point) in curve.points.enumerated() {
            let c = position(point, in: rect)
            let r: CGFloat = i == dragIndex ? 8 : 6
            let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            context.fill(dot, with: .color(i == dragIndex && removing ? .red : .white))
            context.stroke(dot, with: .color(color), lineWidth: 1.5)
        }
    }

    // MARK: Interaction

    private func drag(in rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                var updated = curve
                if dragIndex == nil {
                    // Grab the nearest point, or add one where the finger went down.
                    let start = gesture.startLocation
                    let nearest = updated.points.indices.min { a, b in
                        distance(position(updated.points[a], in: rect), start) < distance(position(updated.points[b], in: rect), start)
                    }
                    if let nearest, distance(position(updated.points[nearest], in: rect), start) < 28 {
                        dragIndex = nearest
                    } else if let inserted = updated.insert(value(start, in: rect)) {
                        dragIndex = inserted
                        HapticManager.selection()
                    } else {
                        return
                    }
                }
                guard let index = dragIndex else { return }
                let location = gesture.location
                let isInterior = index > 0 && index < updated.points.count - 1
                let outside = location.y < rect.minY - removeDistance || location.y > rect.maxY + removeDistance
                    || location.x < rect.minX - removeDistance || location.x > rect.maxX + removeDistance
                if isInterior && outside != removing {
                    removing = outside
                    HapticManager.selection()
                }
                updated.move(at: index, to: value(location, in: rect))
                curve = updated
            }
            .onEnded { _ in
                if removing, let index = dragIndex {
                    var updated = curve
                    updated.remove(at: index)
                    curve = updated
                    HapticManager.impact(.light)
                }
                dragIndex = nil
                removing = false
            }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}

// MARK: - Channel styling

extension FilterToneCurve.Channel {
    var shortName: String {
        switch self {
        case .rgb: return "RGB"
        case .red: return "R"
        case .green: return "G"
        case .blue: return "B"
        }
    }

    var displayName: String {
        switch self {
        case .rgb: return String(localized: "RGB")
        case .red: return String(localized: "Red")
        case .green: return String(localized: "Green")
        case .blue: return String(localized: "Blue")
        }
    }

    var color: Color {
        switch self {
        case .rgb: return Color.primary
        case .red: return Color(red: 1, green: 0.3, blue: 0.3)
        case .green: return Color(red: 0.3, green: 0.85, blue: 0.4)
        case .blue: return Color(red: 0.35, green: 0.55, blue: 1)
        }
    }
}

// MARK: - Histogram

/// Per-channel histogram of gamma-encoded values, normalized so the tallest bin is 1.
struct Histogram: Sendable {
    let red: [Float]
    let green: [Float]
    let blue: [Float]

    func bins(for channel: FilterToneCurve.Channel) -> [Float] {
        switch channel {
        case .rgb:
            let luma = zip(zip(red, green), blue).map { ($0.0 + $0.1 + $1) / 3 }
            let peak = luma.max() ?? 0
            return peak > 0 ? luma.map { $0 / peak } : luma
        case .red: return red
        case .green: return green
        case .blue: return blue
        }
    }

    static func compute(_ image: CGImage, bins: Int = 64) async -> Histogram? {
        let box = UncheckedSendable(image)
        return await Task.detached(priority: .utility) { () -> Histogram? in
            let input = CIImage(cgImage: box.value).applyingFilter("CILinearToSRGBToneCurve")
            let output = input.applyingFilter("CIAreaHistogram", parameters: [
                kCIInputExtentKey: CIVector(cgRect: input.extent),
                "inputCount": bins,
                "inputScale": 1,
            ])
            var data = [Float](repeating: 0, count: bins * 4)
            sharedContext.render(
                output, toBitmap: &data, rowBytes: bins * 4 * MemoryLayout<Float>.size,
                bounds: CGRect(x: 0, y: 0, width: bins, height: 1), format: .RGBAf, colorSpace: nil
            )
            func channel(_ c: Int) -> [Float] {
                let values = (0..<bins).map { data[$0 * 4 + c] }
                let peak = values.max() ?? 0
                return peak > 0 ? values.map { $0 / peak } : values
            }
            return Histogram(red: channel(0), green: channel(1), blue: channel(2))
        }.value
    }
}
