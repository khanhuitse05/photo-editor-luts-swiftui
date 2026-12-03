//
//  RecipeMenuUI.swift
//  colorful-room
//
//  Created by Ping9 on 09/10/2021.
//  Copyright © 2021 PingAK9. All rights reserved.
//

import SwiftUI
import PixelEnginePackage

struct RecipeMenuUI: View {

    @Environment(PECtl.self) var shared: PECtl

    @State private var showInputName = false
    @State private var newName = ""
    @State private var renameTarget: Int?
    @State private var renameText = ""
    @State private var showSaveError = false
    @State private var showImporter = false

    var body: some View {
        let hasEdit = shared.hasRecipeToSave
        return ZStack {
            VStack {
                Spacer()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        Spacer().frame(width: 0)
                        RecipeEmptyButton(name: String(localized: "Import"), systemImage: "square.and.arrow.down", on: false) {
                            showImporter = true
                        }
                        .disabled(shared.recipesCtrl.isImporting)
                        .accessibilityLabel("Import recipe")
                        .accessibilityHint("Adds recipes shared from SnapTune on another device")
                        if hasEdit {
                            RecipeEmptyButton(name: "New", on: true, action: {
                                showInputName = true
                            })
                            .accessibilityLabel("Save new recipe")
                            .accessibilityHint("Opens a dialog to name and save the current edit as a recipe")

                            Rectangle()
                                .fill(Color(uiColor: .separator))
                                .frame(width: 1, height: DesignTokens.lutButtonHeight)
                                .accessibilityHidden(true)
                        }
                        ForEach(Array(shared.recipesCtrl.recipes.enumerated()), id: \.element.data.objectID) { index, item in
                            RecipeButton(
                                data: item,
                                on: item.data.objectID == shared.currentRecipe?.objectID,
                                index: index,
                                onRename: {
                                    renameText = item.name
                                    renameTarget = index
                                }
                            )
                        }

                        Spacer().frame(width: 0)
                    }

                }
                Spacer()
            }

        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.snaptuneRecipe, .json],
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result else { return }
            Task { await shared.recipesCtrl.importRecipes(from: urls) }
        }
        .alert("Save Recipe", isPresented: $showInputName) {
            TextField("Recipe name", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !shared.recipesCtrl.addRecipe(name.isEmpty ? String(localized: "My Recipe") : name) {
                    showSaveError = true
                }
                newName = ""
            }
            Button("Cancel", role: .cancel) { newName = "" }
        } message: {
            Text("Save the current adjustments so you can apply them to other photos.")
        }
        .alert("Rename Recipe", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("Recipe name", text: $renameText)
            Button("Rename") {
                let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if let index = renameTarget, !name.isEmpty {
                    shared.recipesCtrl.renameRecipe(index, to: name)
                }
                renameTarget = nil
            }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
        .alert("Couldn't Save Recipe", isPresented: $showSaveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your recipe couldn't be stored on this device. Free up some storage and try again.")
        }
    }
}
