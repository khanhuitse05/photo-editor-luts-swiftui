//
//  RecipeController.swift
//  colorful-room
//
//  Created by Ping9 on 28/06/2022.
//

import Foundation
import SwiftUI
import PixelEnginePackage

@MainActor
@Observable
class RecipeController {

    var recipes: [Recipe] = []
    /// Result of importing recipe files; shown as an alert by the root view.
    var importReport: ImportReport?
    private(set) var isImporting = false

    struct ImportReport: Identifiable {
        let id = UUID()
        let imported: [String]
        let failures: [(file: String, reason: String)]

        var title: String {
            if failures.isEmpty { return String(localized: "Recipe Imported") }
            return imported.isEmpty ? String(localized: "Couldn't Import Recipe") : String(localized: "Some Recipes Weren't Imported")
        }

        var message: String {
            var lines: [String] = []
            if !imported.isEmpty {
                let names = imported.formatted(.list(type: .and))
                lines.append(String(localized: "Added \(names) to Recipes. Open a photo and pick it from the Recipes tab."))
            }
            for failure in failures {
                lines.append("\(failure.file): \(failure.reason)")
            }
            return lines.joined(separator: "\n\n")
        }
    }

    @ObservationIgnored var sourceImage: CIImage?
    @ObservationIgnored private var previewTask: Task<Void, Never>?

    var controller: PECtl { PECtl.shared }

    init() {
        recipes = RecipeUtils.loadRecipe().map(Recipe.init(data:))
    }

    /// Re-renders every recipe thumbnail for a new photo, in the background.
    func setImage(image: CIImage) {
        previewTask?.cancel()
        sourceImage = image
        for recipe in recipes { recipe.preview = nil }
        renderPreviews(for: recipes, on: image)
    }

    private func renderPreviews(for targets: [Recipe], on image: CIImage) {
        let jobs = targets.map { ($0.data.objectID, $0.snapshot) }
        let source = UncheckedSendable(image)
        let jobsBox = UncheckedSendable(jobs)
        let task = Task { [weak self] in
            let rendered = await Task.detached(priority: .utility) {
                UncheckedSendable(jobsBox.value.map { job in
                    (job.0, Recipe.renderPreview(job.1, on: source.value))
                })
            }.value
            guard !Task.isCancelled, let self else { return }
            for (objectID, cg) in rendered.value {
                guard let cg, let recipe = self.recipes.first(where: { $0.data.objectID == objectID }) else { continue }
                recipe.preview = UIImage(cgImage: cg)
            }
        }
        if targets.count > 1 { previewTask = task }
    }

    /// Saves the current edit as a new recipe. Returns false if it couldn't be stored.
    @discardableResult
    func addRecipe(_ name: String) -> Bool {
        guard let filters = controller.editState?.currentEdit.filters,
              let object = RecipeUtils.addRecipe(name, snapshot: EditSnapshot(filters: filters)) else {
            return false
        }
        let item = Recipe(data: object)
        recipes.append(item)
        controller.currentRecipe = object
        if let sourceImage { renderPreviews(for: [item], on: sourceImage) }
        return true
    }

    /// Adds shared `.snaptunerecipe` files to Recipes, installing any LUT they embed.
    @discardableResult
    func importRecipes(from urls: [URL]) async -> [Recipe] {
        guard !urls.isEmpty else { return [] }
        isImporting = true
        defer { isImporting = false }

        let results = await Task.detached(priority: .userInitiated) {
            urls.map { url in
                (url.lastPathComponent, Result { try RecipeFile.install(from: url) })
            }
        }.value

        var added: [Recipe] = []
        var failures: [(file: String, reason: String)] = []
        var installedLUT = false
        for (file, result) in results {
            switch result {
            case .success(let recipe):
                installedLUT = installedLUT || recipe.lut != nil
                guard let object = RecipeUtils.addRecipe(recipe.name, snapshot: recipe.snapshot) else {
                    failures.append((file, String(localized: "The recipe couldn't be stored on this device.")))
                    continue
                }
                let item = Recipe(data: object)
                recipes.append(item)
                added.append(item)
            case .failure(let error):
                failures.append((file, error.localizedDescription))
            }
        }
        if installedLUT {
            CustomLUTLibrary.shared.reload()
        }
        if let sourceImage, !added.isEmpty {
            renderPreviews(for: added, on: sourceImage)
        }
        importReport = ImportReport(imported: added.map(\.name), failures: failures)
        HapticManager.notification(failures.isEmpty ? .success : .error)
        return added
    }

    func deleteRecipe(_ index: Int) {
        guard recipes.indices.contains(index) else { return }
        let target = recipes[index].data
        if RecipeUtils.deleteRecipe(target) {
            if controller.currentRecipe?.objectID == target.objectID {
                controller.currentRecipe = nil
            }
            recipes.remove(at: index)
        }
    }

    func renameRecipe(_ index: Int, to newName: String) {
        guard recipes.indices.contains(index) else { return }
        if RecipeUtils.renameRecipe(recipes[index].data, to: newName) {
            recipes[index].name = newName
        }
    }

    func duplicateRecipe(_ index: Int) {
        guard recipes.indices.contains(index) else { return }
        let recipe = recipes[index]
        if let object = RecipeUtils.addRecipe(recipe.name + " Copy", snapshot: recipe.snapshot) {
            let item = Recipe(data: object)
            recipes.append(item)
            if let sourceImage { renderPreviews(for: [item], on: sourceImage) }
        }
    }
}
