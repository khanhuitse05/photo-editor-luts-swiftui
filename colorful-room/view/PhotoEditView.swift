//
//  PhotoEditView.swift
//  colorful-room
//
//  Created by macOS on 7/8/20.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import SwiftUI
import PhotosUI

/// The editor screen. Pushed onto the home screen's NavigationStack (no nested stack), so the
/// system back button and swipe-back work and Export / Crop push onto the same stack.
struct PhotoEditView: View {

    @State private var showImagePicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var showBatchEdit = false
    @State private var showHistory = false
    @State private var loadError: String?
    @State private var videoLook: VideoLookRequest?

    private struct VideoLookRequest: Identifiable {
        let id = UUID()
        let snapshot: EditSnapshot
        let name: String
    }
    @Environment(PECtl.self) var shared: PECtl

    var body: some View {
        PhotoEditorView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showImagePicker = true
                    } label: {
                        Label("Library", systemImage: "photo.on.rectangle.angled")
                    }
                    .accessibilityHint("Opens photo library to pick a different image")
                }

                if shared.previewImage != nil {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                shared.copyEdits()
                            } label: {
                                Label("Copy Edits", systemImage: "doc.on.doc")
                            }
                            .disabled(shared.currentSnapshot == nil)

                            Button {
                                shared.pasteEdits()
                            } label: {
                                Label("Paste Edits", systemImage: "doc.on.clipboard")
                            }
                            .disabled(!EditClipboard.shared.hasEdits || shared.isPreparing)

                            shareLookSection

                            Section {
                                Button {
                                    if let snapshot = shared.currentSnapshot {
                                        videoLook = VideoLookRequest(
                                            snapshot: snapshot,
                                            name: shared.currentRecipe?.recipeName ?? String(localized: "SnapTune Look")
                                        )
                                    }
                                } label: {
                                    Label("Apply Look to Video…", systemImage: "film")
                                }
                                .disabled(shared.currentSnapshot == nil)
                            }
                        } label: {
                            Label("Copy, Paste & Share Edits", systemImage: "doc.on.clipboard")
                        }
                        .accessibilityHint("Copy this photo's edits, paste edits copied from another photo, or share the look")

                        Button {
                            HapticManager.impact(.light)
                            showHistory = true
                        } label: {
                            Label("History", systemImage: "clock.arrow.circlepath")
                        }
                        .accessibilityHint("View recent editing sessions")

                        Button {
                            HapticManager.impact(.light)
                            showBatchEdit = true
                        } label: {
                            Label("Batch Edit", systemImage: "rectangle.stack.badge.play")
                        }
                        .accessibilityHint("Apply current edits to multiple photos at once")
                    }

                    ToolbarSpacer(.fixed, placement: .topBarTrailing)

                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            ExportView()
                        } label: {
                            Label("Export", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityHint("Opens the export screen to save your edited photo")
                    }
                }
            }
            .photosPicker(isPresented: $showImagePicker, selection: $pickerItem, matching: .images, preferredItemEncoding: .current)
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                pickerItem = nil
                Task { await openPhoto(item) }
            }
            .sheet(isPresented: $showBatchEdit) {
                BatchEditView()
                    .environment(shared)
            }
            .fullScreenCover(item: $videoLook) { request in
                VideoLookView(snapshot: request.snapshot, lookName: request.name)
            }
            .sheet(isPresented: $showHistory) {
                RecentEditsView { entry in
                    Task { await openRecent(entry) }
                }
            }
            .alert("Couldn't Open Photo", isPresented: Binding(get: { loadError != nil }, set: { if !$0 { loadError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(loadError ?? "")
            }
            .alert("No Subject Found", isPresented: Binding(get: { shared.maskMessage != nil }, set: { if !$0 { shared.maskMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(shared.maskMessage ?? "")
            }
            .alert("Auto Enhance", isPresented: Binding(get: { shared.autoEnhanceMessage != nil }, set: { if !$0 { shared.autoEnhanceMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(shared.autoEnhanceMessage ?? "")
            }
            .onDisappear {
                // Leaving the editor (back to home): keep this session in Recent Edits.
                shared.saveRecentEditIfNeeded()
            }
    }

    /// Share the current look as a recipe file or bake it into a `.cube` LUT.
    @ViewBuilder
    private var shareLookSection: some View {
        let name = shared.currentRecipe?.recipeName ?? String(localized: "SnapTune Look")
        if let snapshot = shared.currentSnapshot {
            let omitted = LookLUTExporter.omittedEdits(in: snapshot)
            Section {
                ShareLink(item: RecipeShareItem(name: name, snapshot: snapshot), preview: SharePreview(name)) {
                    Label("Share Look as Recipe", systemImage: "square.and.arrow.up")
                }
                ShareLink(item: LookLUTShareItem(name: name, snapshot: snapshot), preview: SharePreview("\(name).cube")) {
                    Label("Export Look as LUT (.cube)", systemImage: "cube.transparent")
                }
            } header: {
                if !omitted.isEmpty {
                    Text("LUTs can't include \(omitted.formatted(.list(type: .and)))")
                }
            }
        } else {
            Section {
                Button {} label: { Label("Share Look as Recipe", systemImage: "square.and.arrow.up") }
                    .disabled(true)
                Button {} label: { Label("Export Look as LUT (.cube)", systemImage: "cube.transparent") }
                    .disabled(true)
            }
        }
    }

    private func openPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let photo = try await PhotoImporter.load(item) else {
                loadError = String(localized: "This photo format isn't supported.")
                return
            }
            shared.saveRecentEditIfNeeded()
            shared.setImage(image: photo.image, metadata: photo.metadata)
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func openRecent(_ entry: RecentEditEntry) async {
        guard let photo = await RecentEditsManager.shared.loadImage(for: entry) else {
            RecentEditsManager.shared.deleteEntry(entry)
            loadError = String(localized: "The original photo for this edit is no longer available.")
            return
        }
        shared.saveRecentEditIfNeeded()
        await shared.restore(entry, photo: photo)
    }
}

#Preview {
    NavigationStack {
        PhotoEditView()
            .environment(PECtl.shared)
            .onAppear {
                if let image = UIImage(named: "carem") {
                    PECtl.shared.setImage(image: image)
                }
            }
    }
}
