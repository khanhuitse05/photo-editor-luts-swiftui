//
//  SnapTuneIntents.swift
//  colorful-room
//
//  Shortcuts, Siri and Spotlight actions:
//  - Apply Recipe: applies a saved recipe to photos and returns the edited files.
//  - Apply LUT: applies one LUT (built-in or from My LUTs) at a chosen intensity.
//  - Edit in SnapTune: opens a photo in the editor (usable from the share sheet via Shortcuts).
//

import AppIntents
import CoreData
import Foundation
import UniformTypeIdentifiers

// MARK: - Errors

enum SnapTuneIntentError: Error, CustomLocalizedStringResourceConvertible {
    case recipeNotFound
    case lookNotFound
    case lookLocked(String)
    case unreadablePhoto(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .recipeNotFound:
            return "That recipe no longer exists in SnapTune."
        case .lookNotFound:
            return "That LUT no longer exists in SnapTune."
        case .lookLocked(let pack):
            return "\(pack) is a premium pack. Unlock it in SnapTune to use it in Shortcuts."
        case .unreadablePhoto(let name):
            return "SnapTune couldn't read \(name) as a photo."
        }
    }
}

// MARK: - Output format

enum IntentPhotoFormat: String, AppEnum {
    case jpeg
    case heic
    case png

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Photo Format" }
    static var caseDisplayRepresentations: [IntentPhotoFormat: DisplayRepresentation] {
        [.jpeg: "JPEG", .heic: "HEIC", .png: "PNG"]
    }

    var exportFormat: ExportFormat {
        switch self {
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .png: return .png
        }
    }
}

// MARK: - Recipe entity

struct RecipeEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Recipe" }
    static var defaultQuery: RecipeEntityQuery { RecipeEntityQuery() }

    /// The Core Data object's URI: stable for a saved recipe.
    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct RecipeEntityQuery: EntityStringQuery {

    func entities(for identifiers: [RecipeEntity.ID]) async throws -> [RecipeEntity] {
        let all = try await RecipeStore.allRecipes()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [RecipeEntity] {
        try await RecipeStore.allRecipes()
    }

    func entities(matching string: String) async throws -> [RecipeEntity] {
        try await RecipeStore.allRecipes().filter { $0.name.localizedStandardContains(string) }
    }
}

/// Reads recipes from Core Data on a background context.
enum RecipeStore {

    static func allRecipes() async throws -> [RecipeEntity] {
        let context = PersistenceController.shared.container.newBackgroundContext()
        return try await context.perform {
            let request = NSFetchRequest<RecipeObject>(entityName: "RecipeObject")
            return try context.fetch(request).map {
                RecipeEntity(
                    id: $0.objectID.uriRepresentation().absoluteString,
                    name: $0.recipeName ?? String(localized: "Untitled Recipe")
                )
            }
        }
    }

    static func snapshot(for entity: RecipeEntity) async throws -> EditSnapshot {
        let container = PersistenceController.shared.container
        guard let url = URL(string: entity.id),
              let objectID = container.persistentStoreCoordinator.managedObjectID(forURIRepresentation: url) else {
            throw SnapTuneIntentError.recipeNotFound
        }
        let context = container.newBackgroundContext()
        return try await context.perform {
            guard let recipe = try? context.existingObject(with: objectID) as? RecipeObject else {
                throw SnapTuneIntentError.recipeNotFound
            }
            return EditSnapshot(recipe: recipe)
        }
    }
}

// MARK: - LUT entity

struct LookEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "LUT" }
    static var defaultQuery: LookEntityQuery { LookEntityQuery() }

    /// The LUT identifier used by recipes and the editor.
    let id: String
    let name: String
    let collection: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(collection)")
    }

    /// Every LUT the app has: My LUTs first, then the built-in and premium collections.
    static func all() -> [LookEntity] {
        let myLUTs = CustomLUTStore.shared.allEntries.map {
            LookEntity(id: $0.identifier, name: $0.name, collection: String(localized: "My LUTs"))
        }
        let catalog = LUTCatalog.allCollections.flatMap { collection in
            collection.cubes.map { LookEntity(id: $0.identifier, name: $0.name, collection: collection.name) }
        }
        return myLUTs + catalog
    }
}

struct LookEntityQuery: EntityStringQuery {

    func entities(for identifiers: [LookEntity.ID]) async throws -> [LookEntity] {
        let all = LookEntity.all()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [LookEntity] {
        LookEntity.all()
    }

    func entities(matching string: String) async throws -> [LookEntity] {
        LookEntity.all().filter {
            $0.name.localizedStandardContains(string) || $0.collection.localizedStandardContains(string)
        }
    }
}

// MARK: - Processing

private enum IntentPhotoProcessing {

    /// Applies `snapshot` to every file in parallel-safe sequence (one full-size photo in memory at a time).
    static func apply(_ snapshot: EditSnapshot, to photos: [IntentFile], format: IntentPhotoFormat) async throws -> [IntentFile] {
        var results: [IntentFile] = []
        for photo in photos {
            let data = photo.data
            let name = photo.filename
            let output = await Task.detached(priority: .userInitiated) {
                LookProcessor.process(data, snapshot: snapshot, format: format.exportFormat)
            }.value
            guard let output else { throw SnapTuneIntentError.unreadablePhoto(name) }
            results.append(IntentFile(
                data: output.data,
                filename: LookProcessor.outputFilename(for: name, format: output.format),
                type: output.format.utType
            ))
        }
        return results
    }
}

// MARK: - Apply Recipe

struct ApplyRecipeIntent: AppIntent {
    static var title: LocalizedStringResource { "Apply Recipe" }
    static var description: IntentDescription {
        IntentDescription(
            "Applies one of your SnapTune recipes to photos and returns the edited photos.",
            categoryName: "Editing"
        )
    }

    @Parameter(title: "Recipe")
    var recipe: RecipeEntity

    @Parameter(title: "Photos", supportedContentTypes: [.image])
    var photos: [IntentFile]

    @Parameter(title: "Format", default: .jpeg)
    var format: IntentPhotoFormat

    static var parameterSummary: some ParameterSummary {
        Summary("Apply \(\.$recipe) to \(\.$photos)") {
            \.$format
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        let snapshot = try await RecipeStore.snapshot(for: recipe)
        try await LUTAccess.checkUnlocked(snapshot.lutIdentifier)
        return .result(value: try await IntentPhotoProcessing.apply(snapshot, to: photos, format: format))
    }
}

// MARK: - Apply LUT

struct ApplyLookIntent: AppIntent {
    static var title: LocalizedStringResource { "Apply LUT" }
    static var description: IntentDescription {
        IntentDescription(
            "Applies a SnapTune LUT (built-in or one you imported) to photos and returns the edited photos.",
            categoryName: "Editing"
        )
    }

    @Parameter(title: "LUT")
    var look: LookEntity

    @Parameter(title: "Intensity", default: 100, inclusiveRange: (0, 100))
    var intensity: Int

    @Parameter(title: "Photos", supportedContentTypes: [.image])
    var photos: [IntentFile]

    @Parameter(title: "Format", default: .jpeg)
    var format: IntentPhotoFormat

    static var parameterSummary: some ParameterSummary {
        Summary("Apply \(\.$look) to \(\.$photos)") {
            \.$intensity
            \.$format
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        guard LUTCache.shared.cube(identifier: look.id) != nil else { throw SnapTuneIntentError.lookNotFound }
        try await LUTAccess.checkUnlocked(look.id)
        var snapshot = EditSnapshot()
        snapshot.lutIdentifier = look.id
        snapshot.lutAmount = Double(min(max(intensity, 0), 100)) / 100
        return .result(value: try await IntentPhotoProcessing.apply(snapshot, to: photos, format: format))
    }
}

// MARK: - Edit in SnapTune

struct EditInSnapTuneIntent: AppIntent {
    static var title: LocalizedStringResource { "Edit in SnapTune" }
    static var description: IntentDescription {
        IntentDescription(
            "Opens a photo in the SnapTune editor. Add this shortcut to the share sheet to edit photos from other apps.",
            categoryName: "Editing"
        )
    }
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Photo", supportedContentTypes: [.image])
    var photo: IntentFile

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let imported = await PhotoImporter.decode(photo.data) else {
            throw SnapTuneIntentError.unreadablePhoto(photo.filename)
        }
        AppNavigation.shared.openEditor(with: imported)
        return .result()
    }
}

// MARK: - Shortcuts

struct SnapTuneShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ApplyRecipeIntent(),
            phrases: [
                "Apply a recipe with \(.applicationName)",
                "Apply my \(.applicationName) recipe",
            ],
            shortTitle: "Apply Recipe",
            systemImageName: "wand.and.stars"
        )
        AppShortcut(
            intent: ApplyLookIntent(),
            phrases: [
                "Apply a LUT with \(.applicationName)",
                "Color grade photos with \(.applicationName)",
            ],
            shortTitle: "Apply LUT",
            systemImageName: "camera.filters"
        )
        AppShortcut(
            intent: EditInSnapTuneIntent(),
            phrases: [
                "Edit a photo in \(.applicationName)",
            ],
            shortTitle: "Edit in SnapTune",
            systemImageName: "photo.badge.plus"
        )
    }
}
