//
//  CameraView.swift
//  colorful-room
//
//  Shoot with a look: live preview graded with the chosen LUT (or the editor's current look),
//  full-resolution capture graded with the same look and saved to Photos. "Edit" opens the
//  original in the editor with the look applied, so it can still be fine-tuned.
//

import SwiftUI
import AVFoundation
import Photos

struct CameraLook: Identifiable, Equatable {
    let id: String
    let name: String
    let snapshot: EditSnapshot
}

struct CameraView: View {

    /// Called with the original photo and the look when the user taps "Edit" on the last shot.
    var onEdit: (ImportedPhoto, EditSnapshot) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = CameraModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            CameraPreview(pipeline: model.pipeline)
                .ignoresSafeArea()
                .opacity(model.isRunning ? 1 : 0)
                .accessibilityLabel("Camera preview with \(model.selectedLook.name)")

            if let error = model.setupError {
                VStack(spacing: 16) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                    Text(error)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.glass)
                    }
                }
                .padding(32)
            }

            VStack(spacing: 16) {
                topBar
                Spacer()
                lookStrip
                bottomBar
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .task { await model.start() }
        .onDisappear { model.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.start() } } else if phase == .background { model.stop() }
        }
        .alert("Camera", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }

    // MARK: - Bars

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Close camera")

            Spacer()

            Text(model.selectedLook.name)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: Capsule())
                .accessibilityHidden(true)

            Spacer()

            Button {
                Task { await model.flipCamera() }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.glass)
            .disabled(!model.isRunning)
            .accessibilityLabel("Switch camera")
        }
        .padding(.top, 8)
    }

    private var lookStrip: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.looks) { look in
                        let isSelected = look.id == model.selectedLook.id
                        Button {
                            HapticManager.selection()
                            model.select(look)
                        } label: {
                            Text(look.name)
                                .font(.caption.weight(isSelected ? .semibold : .regular))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .glassEffect(
                                    isSelected ? .regular.tint(Color.accentColor.opacity(0.6)).interactive() : .regular.interactive(),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .id(look.id)
                        .accessibilityLabel(look.name)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 4)
            }
            .onChange(of: model.selectedLook.id) { _, id in
                withAnimation { reader.scrollTo(id, anchor: .center) }
            }
        }
    }

    private var bottomBar: some View {
        HStack {
            lastShotButton
                .frame(width: 72, alignment: .leading)

            Spacer()

            Button {
                Task { await model.capture() }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(.white, lineWidth: 4)
                        .frame(width: 76, height: 76)
                    Circle()
                        .fill(.white)
                        .frame(width: 62, height: 62)
                        .scaleEffect(model.isCapturing ? 0.85 : 1)
                    if model.isCapturing {
                        ProgressView().tint(.black)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(!model.isRunning || model.isCapturing)
            .accessibilityLabel("Take photo")
            .accessibilityHint("Takes a photo with \(model.selectedLook.name) and saves it to your library")

            Spacer()

            Color.clear.frame(width: 72, height: 1)
        }
        .animation(.easeOut(duration: 0.15), value: model.isCapturing)
    }

    @ViewBuilder
    private var lastShotButton: some View {
        if let shot = model.lastShot {
            Button {
                Task {
                    guard let photo = await PhotoImporter.decode(shot.original) else { return }
                    onEdit(photo, shot.look)
                    dismiss()
                }
            } label: {
                VStack(spacing: 4) {
                    Image(uiImage: shot.thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 52, height: 52)
                        .clipShape(.rect(cornerRadius: DesignTokens.cornerRadiusSmall))
                    Text("Edit")
                        .font(.caption2.weight(.semibold))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit last photo")
            .accessibilityHint("Opens the photo you just took in the editor with the same look")
        }
    }
}

// MARK: - Preview view

/// Hosts the display layer the pipeline enqueues graded frames on.
private struct CameraPreview: UIViewRepresentable {
    let pipeline: CameraPipeline

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.displayLayer.videoGravity = .resizeAspectFill
        pipeline.attach(view.displayLayer)
        return view
    }

    func updateUIView(_ uiView: LayerView, context: Context) {}
}

// MARK: - Model

@MainActor
@Observable
final class CameraModel {

    struct Shot {
        let original: Foundation.Data
        let look: EditSnapshot
        let thumbnail: UIImage
    }

    let pipeline = CameraPipeline()

    private(set) var looks: [CameraLook] = []
    private(set) var selectedLook = CameraLook(id: "original", name: String(localized: "Original"), snapshot: EditSnapshot())
    private(set) var isRunning = false
    private(set) var isCapturing = false
    private(set) var setupError: String?
    private(set) var lastShot: Shot?
    var message: String?

    @ObservationIgnored private var position: AVCaptureDevice.Position = .back
    @ObservationIgnored private var lookTask: Task<Void, Never>?

    init() {
        looks = Self.availableLooks()
        if let current = looks.first(where: { $0.id == "current" }) {
            selectedLook = current
        }
        applyLook(selectedLook)
    }

    /// "Original", the editor's current look (if any), then every LUT the user can use.
    private static func availableLooks() -> [CameraLook] {
        var looks = [CameraLook(id: "original", name: String(localized: "Original"), snapshot: EditSnapshot())]
        if let current = PECtl.shared.currentSnapshot {
            looks.append(CameraLook(id: "current", name: String(localized: "Current Edit"), snapshot: current))
        }
        func lut(_ identifier: String, _ name: String) -> CameraLook {
            var snapshot = EditSnapshot()
            snapshot.lutIdentifier = identifier
            return CameraLook(id: identifier, name: name, snapshot: snapshot)
        }
        looks += CustomLUTStore.shared.allEntries.map { lut($0.identifier, $0.name) }
        for collection in LUTCatalog.allCollections {
            for cube in collection.cubes where !PremiumStore.shared.isLocked(cube.identifier) {
                looks.append(lut(cube.identifier, cube.name))
            }
        }
        return looks
    }

    func start() async {
        guard !isRunning else { return }
        do {
            try await pipeline.start(position: position)
            setupError = nil
            isRunning = true
        } catch {
            setupError = error.localizedDescription
        }
    }

    func stop() {
        pipeline.stop()
        isRunning = false
    }

    func flipCamera() async {
        position = position == .back ? .front : .back
        do {
            try await pipeline.start(position: position)
        } catch {
            message = error.localizedDescription
        }
    }

    func select(_ look: CameraLook) {
        selectedLook = look
        applyLook(look)
    }

    /// Building a LUT cube can take a moment: do it off the main thread.
    private func applyLook(_ look: CameraLook) {
        lookTask?.cancel()
        let pipeline = pipeline
        let snapshot = look.snapshot
        lookTask = Task.detached(priority: .userInitiated) {
            pipeline.setLook(snapshot)
        }
    }

    func capture() async {
        guard isRunning, !isCapturing else { return }
        isCapturing = true
        defer { isCapturing = false }
        HapticManager.impact(.medium)
        do {
            let original = try await pipeline.capturePhoto()
            let look = selectedLook.snapshot
            let graded = await Task.detached(priority: .userInitiated) {
                LookProcessor.process(original, snapshot: look, format: .heic)
            }.value
            guard let graded else {
                message = String(localized: "The photo couldn't be processed.")
                return
            }
            let thumbnail = PhotoImporter.thumbnail(from: graded.data, maxPixelSize: 160) ?? UIImage()
            lastShot = Shot(original: original, look: look, thumbnail: thumbnail)
            await save(graded.data)
        } catch {
            message = error.localizedDescription
        }
    }

    private func save(_ data: Foundation.Data) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            message = String(localized: "Allow SnapTune to add to your photo library in Settings to save photos.")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
            HapticManager.notification(.success)
        } catch {
            message = error.localizedDescription
        }
    }
}
