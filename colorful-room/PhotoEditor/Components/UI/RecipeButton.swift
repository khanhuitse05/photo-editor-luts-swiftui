//
//  RecipeButton.swift
//  colorful-room
//
//  Created by Ping9 on 09/10/2021.
//  Copyright © 2021 PingAK9. All rights reserved.
//

import SwiftUI
import CoreData

struct RecipeButton: View {
    var data: Recipe
    var on: Bool
    var index: Int
    var onRename: () -> Void

    @Environment(PECtl.self) var shared: PECtl
    @State private var showDeleteConfirmation = false

    private var recipeName: String {
        data.name
    }

    var body: some View {
        Button(action: valueChanged) {
            VStack(spacing: 0) {
                if let preview = data.preview {
                    Image(uiImage: preview)
                        .renderingMode(.original)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: DesignTokens.lutThumbnailSize, height: DesignTokens.lutThumbnailSize)
                        .clipped()
                } else {
                    Rectangle()
                        .fill(Color(uiColor: .tertiarySystemFill))
                        .frame(width: DesignTokens.lutThumbnailSize, height: DesignTokens.lutThumbnailSize)
                }

                Text(recipeName)
                    .font(.caption)
                    .frame(width: DesignTokens.lutThumbnailSize, height: 24)
                    .foregroundStyle(.primary)
                    .glassEffect(on ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .rect(cornerRadius: DesignTokens.cornerRadiusSmall))
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                onRename()
            } label: {
                Label("Rename", systemImage: "pencil")
            }

            Button {
                duplicateItem()
            } label: {
                Label("Duplicate", systemImage: "doc.on.doc")
            }

            ShareLink(
                item: RecipeShareItem(name: recipeName, snapshot: data.snapshot),
                preview: SharePreview(recipeName, image: previewImage)
            ) {
                Label("Share Recipe", systemImage: "square.and.arrow.up")
            }

            ShareLink(
                item: LookLUTShareItem(name: recipeName, snapshot: data.snapshot),
                preview: SharePreview("\(recipeName).cube", image: previewImage)
            ) {
                Label("Export as LUT (.cube)", systemImage: "cube.transparent")
            }

            Divider()

            Button(role: .destructive) {
                showDeleteConfirmation = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .confirmationDialog(
            "Delete \"\(recipeName)\"?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                deleteItem()
            }
        } message: {
            Text("This recipe will be permanently deleted.")
        }
        .accessibilityLabel("\(recipeName) recipe")
        .accessibilityHint(on ? "Currently applied. Long press for options." : "Tap to apply this recipe. Long press for options.")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var previewImage: Image {
        data.preview.map { Image(uiImage: $0) } ?? Image(systemName: "camera.filters")
    }

    func valueChanged() {
        HapticManager.selection()
        Task { await shared.applyRecipe(data.data) }
    }

    func deleteItem() {
        HapticManager.notification(.warning)
        if let currentIndex = shared.recipesCtrl.recipes.firstIndex(where: { $0.data.objectID == data.data.objectID }) {
            shared.recipesCtrl.deleteRecipe(currentIndex)
        }
    }

    func duplicateItem() {
        HapticManager.impact(.medium)
        if let currentIndex = shared.recipesCtrl.recipes.firstIndex(where: { $0.data.objectID == data.data.objectID }) {
            shared.recipesCtrl.duplicateRecipe(currentIndex)
        }
    }
}


struct RecipeEmptyButton: View {
    var name: String
    var systemImage: String?
    var on: Bool
    var action: () -> Void
    
    var body: some View {
        return Button(action: action){
            VStack(spacing: 0){
                Rectangle()
                    .fill(Color(uiColor: .tertiarySystemFill))
                    .frame(width: DesignTokens.lutThumbnailSize, height: DesignTokens.lutThumbnailSize)
                    .overlay {
                        if let systemImage {
                            Image(systemName: systemImage)
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                    }

                Text(name)
                    .font(.caption)
                    .frame(width: DesignTokens.lutThumbnailSize, height: 24)
                    .foregroundStyle(.primary)
                    .glassEffect(on ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .rect(cornerRadius: DesignTokens.cornerRadiusSmall))
            }
        }
        .buttonStyle(.plain)
    }
}
