//
//  BatchEditView.swift
//  colorful-room
//
//  Applies the current edit settings to multiple photos at once.
//  Photos are streamed one at a time (load → render → encode → save → release) so memory stays
//  flat no matter how many large photos are selected, and the UI thread is never blocked.
//

import SwiftUI
import PhotosUI
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "BatchEdit")

@MainActor
@Observable
final class BatchEditController {

    enum State: Equatable {
        case idle
        case processing(current: Int, total: Int)
        case complete(succeeded: Int, failed: Int)
    }

    var state: State = .idle
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Renders and saves every item with `snapshot`, one at a time.
    func process(_ items: [PhotosPickerItem], snapshot: EditSnapshot, format: ExportFormat) {
        task?.cancel()
        let total = items.count
        state = .processing(current: 0, total: total)

        task = Task { [weak self] in
            var succeeded = 0
            var failed = 0
            for (index, item) in items.enumerated() {
                if Task.isCancelled { return }
                if await Self.processOne(item, snapshot: snapshot, format: format) {
                    succeeded += 1
                } else {
                    failed += 1
                }
                self?.state = .processing(current: index + 1, total: total)
            }
            self?.state = .complete(succeeded: succeeded, failed: failed)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = .idle
    }

    private static func processOne(_ item: PhotosPickerItem, snapshot: EditSnapshot, format: ExportFormat) async -> Bool {
        guard let data = try? await item.loadTransferable(type: Foundation.Data.self) else {
            logger.error("Could not load a selected photo.")
            return false
        }
        let encoded = await Task.detached(priority: .userInitiated) { () -> Foundation.Data? in
            autoreleasepool {
                guard let photo = PhotoImporter.decodeSync(data) else { return nil }
                let source = convertUItoCI(from: photo.image)
                guard let output = snapshot.apply(to: source),
                      let cg = sharedContext.createCGImage(
                        output, from: source.extent, format: .RGBA8,
                        colorSpace: ImagePipeline.renderColorSpace(for: photo.image)
                      ) else { return nil }
                return ImageEncoder.encode(cg, format: format, quality: ExportQuality.high.compressionQuality, metadata: photo.metadata)
            }
        }.value
        guard let encoded else { return false }
        return await save(encoded)
    }

    private static func save(_ data: Foundation.Data) async -> Bool {
        await withCheckedContinuation { continuation in
            let saver = ImageSaver()
            saver.successHandler = { continuation.resume(returning: true) }
            saver.errorHandler = { error in
                logger.error("Batch save failed: \(error.localizedDescription)")
                continuation.resume(returning: false)
            }
            saver.writeDataToPhotoAlbum(imageData: data)
        }
    }
}

// MARK: - View

struct BatchEditView: View {

    @Environment(PECtl.self) var shared: PECtl
    @Environment(\.dismiss) var dismiss

    @State private var controller = BatchEditController()
    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var thumbnails: [UIImage] = []
    @State private var format: ExportFormat = .jpeg
    @State private var editsSource: EditsSource = .current
    @State private var copiedSnapshot: EditSnapshot?

    enum EditsSource: Hashable {
        case current, copied
    }

    private var snapshot: EditSnapshot? {
        switch editsSource {
        case .current: return shared.currentSnapshot
        case .copied: return copiedSnapshot.flatMap { $0.isIdentity ? nil : $0 }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                header
                content
                Spacer()
                actions
            }
            .padding()
            .navigationTitle("Batch Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        controller.cancel()
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(isProcessing)
        .onAppear {
            if EditClipboard.shared.hasEdits {
                copiedSnapshot = EditClipboard.shared.snapshotToPaste()
            }
            // Nothing edited here but edits were copied: use those.
            if shared.currentSnapshot == nil, copiedSnapshot != nil {
                editsSource = .copied
            }
        }
        .onChange(of: selectedItems) { _, items in
            Task { await loadThumbnails(items) }
        }
    }

    private var headerText: String {
        if snapshot != nil {
            return editsSource == .copied
                ? String(localized: "Apply your copied edits to multiple photos at once. Crops aren't applied.")
                : String(localized: "Apply your current edits to multiple photos at once. Crops aren't applied.")
        }
        return editsSource == .copied
            ? String(localized: "The copied edits don't change anything. Copy edits from an edited photo first.")
            : String(localized: "No edits to apply yet. Adjust this photo or copy edits first, then come back.")
    }

    private var isProcessing: Bool {
        if case .processing = controller.state { return true }
        return false
    }

    // MARK: - Sections

    @ViewBuilder
    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: snapshot == nil ? "exclamationmark.triangle" : "sparkles.rectangle.stack")
                .font(.largeTitle)
                .foregroundStyle(snapshot == nil ? Color.orange : Color.accentColor)
            Text(headerText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if copiedSnapshot != nil, controller.state == .idle {
                Picker("Edits to apply", selection: $editsSource) {
                    Text("Current Edits").tag(EditsSource.current)
                    Text("Copied Edits").tag(EditsSource.copied)
                }
                .pickerStyle(.segmented)
                .padding(.top, 4)
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var content: some View {
        switch controller.state {
        case .idle:
            if !thumbnails.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(thumbnails.count) photo(s) selected")
                        .font(.headline)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, thumbnail in
                                Image(uiImage: thumbnail)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(width: 60, height: 60)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
                Picker("Format", selection: $format) {
                    ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            let hasSelection = !thumbnails.isEmpty
            PhotosPicker(selection: $selectedItems, maxSelectionCount: 50, matching: .images, preferredItemEncoding: .current) {
                Label(hasSelection ? "Change Selection" : "Select Photos", systemImage: "photo.on.rectangle.angled")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
            .disabled(snapshot == nil)

        case .processing(let current, let total):
            ProgressView(value: Double(current), total: Double(total)) {
                Text("Saving \(current) of \(total)…")
                    .font(.subheadline)
            }
            .progressViewStyle(.linear)
            .padding(.horizontal)

        case .complete(let succeeded, let failed):
            VStack(spacing: 8) {
                Image(systemName: failed == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(failed == 0 ? .green : .orange)
                Text(failed == 0
                     ? "All \(succeeded) photos saved to your library."
                     : "\(succeeded) saved, \(failed) failed.")
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch controller.state {
        case .idle:
            if !selectedItems.isEmpty, let snapshot {
                Button {
                    HapticManager.impact(.medium)
                    controller.process(selectedItems, snapshot: snapshot, format: format)
                } label: {
                    Label("Apply & Save All", systemImage: "sparkles")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.glassProminent)
            }
        case .processing:
            Button("Cancel", role: .cancel) {
                controller.cancel()
            }
            .buttonStyle(.bordered)
        case .complete:
            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.glassProminent)
        }
    }

    // MARK: - Helpers

    /// Loads small thumbnails only; full images are decoded one at a time while processing.
    private func loadThumbnails(_ items: [PhotosPickerItem]) async {
        var result: [UIImage] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Foundation.Data.self) else { continue }
            let thumb = await Task.detached(priority: .utility) {
                UncheckedSendable(PhotoImporter.thumbnail(from: data, maxPixelSize: 180))
            }.value.value
            if let thumb { result.append(thumb) }
        }
        thumbnails = result
    }
}
