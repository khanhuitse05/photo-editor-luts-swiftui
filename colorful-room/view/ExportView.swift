//
//  ExportView.swift
//  colorful-room
//
//  Created by macOS on 7/23/20.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import SwiftUI

struct ExportView: View {

    @State private var exporter = ExportController()
    @State private var shareItem: ShareItem?

    private struct ShareItem: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var showAlert: Binding<Bool> {
        Binding(
            get: { exporter.exportState == .success || errorMessage != nil },
            set: { if !$0 { exporter.exportState = .idle } }
        )
    }

    private var errorMessage: String? {
        if case .error(let message) = exporter.exportState { return message }
        return nil
    }

    var body: some View {
        GeometryReader { geometry in
            // Wide windows (e.g. iPhone Duo unfolded in landscape) put the preview beside the controls.
            if geometry.size.width > geometry.size.height {
                HStack(spacing: 0) {
                    preview
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(16)
                    ScrollView {
                        controls.padding(.vertical, 16)
                    }
                    .frame(width: DesignTokens.editSidePanelWidth)
                }
            } else {
                VStack(spacing: 0) {
                    preview
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(16)
                    ScrollView {
                        controls
                            .padding(.bottom, 16)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: geometry.size.height * 0.48)
                }
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .navigationTitle("Export")
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            exporter.exportState == .success
                ? LocalizedStringKey("Saved to Photos")
                : LocalizedStringKey("Export Failed"),
            isPresented: showAlert
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? String(localized: "Your edited photo was saved to your photo library."))
        }
        .sheet(item: $shareItem) { item in
            ActivityViewController(activityItems: [item.url])
                .presentationDetents([.medium, .large])
        }
        .task {
            await exporter.prepareExport()
        }
        .onDisappear {
            exporter.resetExport()
        }
    }

    // MARK: - Preview

    private var preview: some View {
        Group {
            if let image = exporter.previewImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .modifier(ImageBorder())
                    .accessibilityLabel("Edited photo preview")
            } else {
                ZStack {
                    Rectangle().fill(Color(uiColor: .tertiarySystemFill))
                    ProgressView()
                }
                .aspectRatio(exporter.previewAspectRatio, contentMode: .fit)
                .accessibilityLabel("Loading photo preview")
            }
        }
    }

    // MARK: - Extras (border / frame, watermark)

    private var extrasControls: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Border")
                Spacer()
                Picker("Border", selection: $exporter.decoration.border) {
                    ForEach(ExportBorder.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }
                .pickerStyle(.menu)
            }
            if exporter.decoration.border != .none {
                Picker("Border Color", selection: $exporter.decoration.borderColor) {
                    ForEach(ExportBorderColor.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Toggle("Watermark", isOn: $exporter.decoration.watermark)
            if exporter.decoration.watermark {
                TextField("Watermark text", text: $exporter.decoration.watermarkText)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
            }
        }
        .font(.subheadline)
        .padding()
        .glassCard(cornerRadius: DesignTokens.cornerRadiusLarge)
        .padding(.horizontal)
        .animation(.easeInOut(duration: 0.2), value: exporter.decoration.border)
        .animation(.easeInOut(duration: 0.2), value: exporter.decoration.watermark)
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 16) {
            VStack(spacing: 12) {
                Picker("Format", selection: $exporter.format) {
                    ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("Size")
                    Spacer()
                    Picker("Size", selection: $exporter.size) {
                        ForEach(ExportSize.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.menu)
                }

                if exporter.format.isLossy {
                    HStack {
                        Text("Quality")
                        Spacer()
                        Picker("Quality", selection: $exporter.quality) {
                            ForEach(ExportQuality.allCases) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                }

                if exporter.hasLocation {
                    Toggle("Include location", isOn: $exporter.includeLocation)
                }
            }
            .font(.subheadline)
            .padding()
            .glassCard(cornerRadius: DesignTokens.cornerRadiusLarge)
            .padding(.horizontal)

            extrasControls

            HStack(spacing: 16) {
                Button {
                    HapticManager.impact(.medium)
                    Task {
                        if let url = await exporter.makeShareFile() {
                            shareItem = ShareItem(url: url)
                        }
                    }
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(minWidth: 100, minHeight: 32)
                }
                .buttonStyle(.glass)
                .disabled(!exporter.isReady || exporter.exportState == .exporting)
                .accessibilityHint("Opens the share sheet to share the edited photo")

                Button {
                    HapticManager.impact(.medium)
                    Task { await exporter.save() }
                } label: {
                    Group {
                        if exporter.exportState == .exporting {
                            ProgressView()
                        } else {
                            Label("Save", systemImage: "arrow.down.to.line")
                        }
                    }
                    .frame(minWidth: 100, minHeight: 32)
                }
                .buttonStyle(.glassProminent)
                .disabled(!exporter.isReady || exporter.exportState == .exporting)
                .accessibilityLabel("Save picture")
                .accessibilityHint("Saves the edited photo to your photo library")
            }
            .font(.headline)
        }
    }
}

// MARK: - Share Sheet

struct ActivityViewController: UIViewControllerRepresentable {
    let activityItems: [Any]
    var applicationActivities: [UIActivity]? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: applicationActivities)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

#Preview {
    NavigationStack {
        ExportView()
            .environment(PECtl.shared)
    }
}
