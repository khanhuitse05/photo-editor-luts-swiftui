//
//  VideoLookView.swift
//  colorful-room
//
//  "Apply Look to Video": pick a video, preview it live with the current look, export it with
//  progress, then save it to Photos or share it.
//

import SwiftUI
import AVKit
import Photos
import PhotosUI
import UniformTypeIdentifiers

struct VideoLookView: View {

    let snapshot: EditSnapshot
    let lookName: String

    @Environment(\.dismiss) private var dismiss
    @State private var model = VideoLookModel()
    @State private var pickerItem: PhotosPickerItem?
    @State private var showPicker = false
    @State private var shareURL: URL?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if snapshot.maskTarget != nil {
                    Label("Apply To isn't used for video: the look covers the whole frame.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                controls
            }
            .padding()
            .navigationTitle(lookName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        model.cancelExport()
                        dismiss()
                    }
                }
                if model.player != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Choose Another Video", systemImage: "film.stack") { showPicker = true }
                            .disabled(model.isExporting)
                    }
                }
            }
            .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .videos, preferredItemEncoding: .current)
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                pickerItem = nil
                Task { await model.load(item, snapshot: snapshot) }
            }
            .alert("Video", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.message ?? "")
            }
            .sheet(item: Binding(get: { shareURL.map(ShareFile.init) }, set: { shareURL = $0?.url })) { file in
                ActivityViewController(activityItems: [file.url])
                    .presentationDetents([.medium, .large])
            }
            .onDisappear { model.stop() }
        }
    }

    private struct ShareFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    // MARK: - Preview

    @ViewBuilder
    private var preview: some View {
        if let player = model.player {
            VideoPlayer(player: player)
                .clipShape(.rect(cornerRadius: DesignTokens.cornerRadiusMedium))
                .overlay(alignment: .topLeading) {
                    if model.showsOriginal {
                        Text("Original")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(10)
                    }
                }
                .accessibilityLabel("Video preview")
        } else if model.isLoading {
            ProgressView("Loading video…")
        } else {
            VStack(spacing: 16) {
                Image(systemName: "film")
                    .font(.system(size: 44))
                    .foregroundStyle(.tertiary)
                Text("Apply this look to a video from your library. Frames are graded on device.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    showPicker = true
                } label: {
                    Label("Choose Video", systemImage: "video.badge.plus")
                        .frame(minHeight: 32)
                }
                .buttonStyle(.glassProminent)
            }
            .padding()
        }
    }

    // MARK: - Controls

    @ViewBuilder
    private var controls: some View {
        if model.player != nil {
            VStack(spacing: 12) {
                Toggle("Show Original", isOn: Binding(get: { model.showsOriginal }, set: { model.setShowsOriginal($0) }))
                    .font(.subheadline)
                    .disabled(model.isExporting)

                if model.isExporting {
                    VStack(spacing: 6) {
                        ProgressView(value: model.progress)
                        HStack {
                            Text("Exporting… \(Int(model.progress * 100))%")
                            Spacer()
                            Button("Cancel", role: .cancel) { model.cancelExport() }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                } else if let url = model.exportedURL {
                    HStack(spacing: 16) {
                        Button {
                            shareURL = url
                        } label: {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .frame(minWidth: 100, minHeight: 32)
                        }
                        .buttonStyle(.glass)

                        Button {
                            Task { await model.saveToPhotos() }
                        } label: {
                            Label(model.isSaved ? "Saved" : "Save", systemImage: model.isSaved ? "checkmark" : "arrow.down.to.line")
                                .frame(minWidth: 100, minHeight: 32)
                        }
                        .buttonStyle(.glassProminent)
                        .disabled(model.isSaved)
                    }
                    .font(.headline)
                } else {
                    Button {
                        Task { await model.export(snapshot: snapshot) }
                    } label: {
                        Label("Export Video", systemImage: "film.stack")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.glassProminent)
                }
            }
            .padding()
            .glassCard(cornerRadius: DesignTokens.cornerRadiusLarge)
        }
    }
}

// MARK: - Model

@MainActor
@Observable
final class VideoLookModel {

    private(set) var player: AVPlayer?
    private(set) var isLoading = false
    private(set) var isExporting = false
    private(set) var progress: Double = 0
    private(set) var exportedURL: URL?
    private(set) var isSaved = false
    private(set) var showsOriginal = false
    var message: String?

    @ObservationIgnored private var asset: AVURLAsset?
    @ObservationIgnored private var composition: AVVideoComposition?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var loopObserver: NSObjectProtocol?

    func load(_ item: PhotosPickerItem, snapshot: EditSnapshot) async {
        stop()
        isLoading = true
        defer { isLoading = false }
        exportedURL = nil
        isSaved = false
        showsOriginal = false
        do {
            guard let picked = try await item.loadTransferable(type: PickedVideo.self) else {
                message = String(localized: "This video couldn't be loaded.")
                return
            }
            let asset = AVURLAsset(url: picked.url)
            let composition = try await VideoLookRenderer.composition(for: asset, snapshot: snapshot)
            self.asset = asset
            self.composition = composition

            let item = AVPlayerItem(asset: asset)
            item.videoComposition = composition
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            loopObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak player] _ in
                MainActor.assumeIsolated {
                    player?.seek(to: .zero)
                    player?.play()
                }
            }
            self.player = player
            player.play()
        } catch {
            message = error.localizedDescription
        }
    }

    func setShowsOriginal(_ value: Bool) {
        showsOriginal = value
        player?.currentItem?.videoComposition = value ? nil : composition
    }

    func export(snapshot: EditSnapshot) async {
        guard let asset, !isExporting else { return }
        if let pack = PremiumLooks.pack(for: snapshot.lutIdentifier), !PremiumStore.shared.isUnlocked(pack) {
            message = String(localized: "This look uses \(pack.name), a premium pack. Unlock it from the LUT strip to export.")
            return
        }
        isExporting = true
        progress = 0
        player?.pause()
        let url = FileManager.default.temporaryDirectory
            .appending(path: "SnapTune-\(Int(Date().timeIntervalSince1970)).mov")
        let task = Task {
            do {
                try await VideoLookRenderer.export(asset, snapshot: snapshot, to: url) { value in
                    Task { @MainActor [weak self] in self?.progress = value }
                }
                if !Task.isCancelled {
                    exportedURL = url
                    HapticManager.notification(.success)
                }
            } catch {
                if !Task.isCancelled {
                    message = error.localizedDescription
                    HapticManager.notification(.error)
                }
            }
            isExporting = false
        }
        exportTask = task
        await task.value
    }

    func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
    }

    func saveToPhotos() async {
        guard let url = exportedURL else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            message = String(localized: "Allow SnapTune to add to your photo library in Settings to save videos.")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }
            isSaved = true
            HapticManager.notification(.success)
        } catch {
            message = error.localizedDescription
        }
    }

    func stop() {
        player?.pause()
        if let loopObserver { NotificationCenter.default.removeObserver(loopObserver) }
        loopObserver = nil
        player = nil
    }
}

/// A video picked from the library, copied to a temporary file.
struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appending(path: "SnapTune-source-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: destination)
            return PickedVideo(url: destination)
        }
    }
}
