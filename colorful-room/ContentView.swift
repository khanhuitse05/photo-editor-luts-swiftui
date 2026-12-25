//
//  ContentView.swift
//  colorful-room
//
//  Created by macOS on 7/3/20.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ContentView: View {

    @State private var showPicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var isLoadingPhoto = false
    @State private var loadError: String?
    @State private var showImageEdit = false
    @State private var showCamera = false


    var body: some View {

        NavigationStack {
            // Scroll only when the intro doesn't fit the window (e.g. short landscape windows on iPhone Duo).
            ViewThatFits(in: .vertical) {
                introContent
                ScrollView {
                    introContent
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                SwiftUI.Image("intro-image")
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showImageEdit) {
                PhotoEditView()
            }
        }
        .photosPicker(isPresented: $showPicker, selection: $pickerItem, matching: .images, preferredItemEncoding: .current)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            pickerItem = nil
            Task { await openPhoto(item) }
        }
        .overlay {
            if isLoadingPhoto {
                ProgressView("Loading photo…")
                    .padding(24)
                    .glassEffect(.regular, in: .rect(cornerRadius: DesignTokens.cornerRadiusLarge))
            }
        }
        .alert("Couldn't Open Photo", isPresented: Binding(get: { loadError != nil }, set: { if !$0 { loadError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(loadError ?? "")
        }
        // `.cube` files opened from Files, AirDrop or Mail go to My LUTs; shared recipes go to Recipes.
        .onOpenURL { url in
            switch url.pathExtension.lowercased() {
            case "cube":
                Task { await importOpenedLUT(url) }
            case RecipeFile.fileExtension:
                Task { await importOpenedRecipe(url) }
            default:
                // Photos shared from Files ("Open in SnapTune") go straight to the editor.
                if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                    Task { await openSharedPhoto(url) }
                }
            }
        }
        .onChange(of: AppNavigation.shared.editorRequest) { _, _ in
            showImageEdit = true
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraView { photo, look in
                AppNavigation.shared.openEditor(with: photo, snapshot: look.isIdentity ? nil : look)
            }
        }
        .alert(
            recipes.importReport?.title ?? "",
            isPresented: Binding(get: { recipes.importReport != nil }, set: { if !$0 { recipes.importReport = nil } }),
            presenting: recipes.importReport
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { report in
            Text(report.message)
        }
        .alert(
            lutLibrary.report?.title ?? "",
            isPresented: Binding(get: { lutLibrary.report != nil }, set: { if !$0 { lutLibrary.report = nil } }),
            presenting: lutLibrary.report
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { report in
            Text(report.message)
        }

    }

    private var lutLibrary: CustomLUTLibrary { CustomLUTLibrary.shared }

    private var recipes: RecipeController { PECtl.shared.recipesCtrl }

    private func importOpenedLUT(_ url: URL) async {
        await lutLibrary.importFiles([url], announceSuccess: true)
        removeFromInbox(url)
    }

    private func importOpenedRecipe(_ url: URL) async {
        await recipes.importRecipes(from: [url])
        removeFromInbox(url)
    }

    private func openSharedPhoto(_ url: URL) async {
        let accessing = url.startAccessingSecurityScopedResource()
        let data = try? Foundation.Data(contentsOf: url)
        if accessing { url.stopAccessingSecurityScopedResource() }
        removeFromInbox(url)
        guard let data, let photo = await PhotoImporter.decode(data) else {
            loadError = String(localized: "This photo format isn't supported.")
            return
        }
        AppNavigation.shared.openEditor(with: photo)
    }

    /// Files handed over by other apps are copied into Documents/Inbox: we keep our own copy.
    private func removeFromInbox(_ url: URL) {
        let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)
        if url.standardizedFileURL.path.hasPrefix(inbox.standardizedFileURL.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private var introContent: some View {
        VStack {
            Spacer()

            VStack(alignment: .center, spacing: 24) {
                VStack(spacing: 8) {
                    Text("SNAPTUNE")
                        .font(.caption.weight(.semibold))
                        .tracking(4)
                        .foregroundStyle(.white.opacity(0.7))

                    Text("Tune Every Shot")
                        .font(.system(size: 44, weight: .black, design: .rounded))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    Color.myAccent,
                                    Color(red: 0.55, green: 0.45, blue: 1.0),
                                    Color(red: 1.0, green: 0.45, blue: 0.65)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 4)

                    Text("Pro color grading in one tap")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.3), radius: 6, x: 0, y: 2)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .padding(.horizontal, 16)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                VStack(spacing: 4) {
                    ForEach(AppContent.introContent) { item in
                        ListTitle(
                            title: item.title,
                            subTitle: item.subTitle,
                            leadingImage: item.leadingImage,
                            highlight: item.highlight ?? ""
                        )
                        .padding(.vertical, 8)
                        .glassCard(cornerRadius: DesignTokens.cornerRadiusMedium)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 16)
                Spacer().frame(height: 0)

                Button {
                    showPicker = true
                } label: {
                    Label("Choose Your Picture", systemImage: "photo.badge.plus")
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.white)
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 16)
                .glassEffect(.regular.tint(Color.myAccent.opacity(0.6)).interactive(), in: .rect(cornerRadius: DesignTokens.cornerRadiusLarge))
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.cornerRadiusLarge)
                        .stroke(
                            LinearGradient(
                                colors: [.white.opacity(0.3), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                }
                .shadow(color: Color.myAccent.opacity(0.2), radius: 12, x: 0, y: 4)
                .padding(.horizontal, 30)
                .accessibilityLabel("Choose Your Picture")
                .accessibilityHint("Opens the photo library to select a picture to edit")

                Button {
                    showCamera = true
                } label: {
                    Label("Shoot with a Look", systemImage: "camera.filters")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                }
                .glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityHint("Opens the camera with a live LUT preview")

                // Continue Editing button
                if RecentEditsManager.shared.hasRecent {
                    Button {
                        Task { await continueMostRecent() }
                    } label: {
                        Label("Continue Editing", systemImage: "arrow.clockwise")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.white.opacity(0.9))
                    }
                    .padding(.horizontal, 32)
                }

                Spacer().frame(height: 0)
            }
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private func openPhoto(_ item: PhotosPickerItem) async {
        isLoadingPhoto = true
        defer { isLoadingPhoto = false }
        do {
            guard let photo = try await PhotoImporter.load(item) else {
                loadError = String(localized: "This photo format isn't supported.")
                return
            }
            PECtl.shared.setImage(image: photo.image, metadata: photo.metadata)
            showImageEdit = true
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func continueMostRecent() async {
        guard let entry = RecentEditsManager.shared.entries.first else { return }
        isLoadingPhoto = true
        defer { isLoadingPhoto = false }
        guard let photo = await RecentEditsManager.shared.loadImage(for: entry) else {
            RecentEditsManager.shared.deleteEntry(entry)
            loadError = String(localized: "The original photo for this edit is no longer available.")
            return
        }
        showImageEdit = true
        await PECtl.shared.restore(entry, photo: photo)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            ContentView()
                .background(Color(UIColor.systemBackground))
                .environment(\.colorScheme, .dark)
                .environment(PECtl.shared)
                .environment(Data.shared)
        }
    }
}
