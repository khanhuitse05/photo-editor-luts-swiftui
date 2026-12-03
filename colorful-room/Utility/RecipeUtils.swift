//
//  RecipeModel.swift
//  colorful-room
//
//  Created by Ping9 on 15/01/2022.
//

import Foundation
@preconcurrency import PixelEnginePackage
import CoreImage
import CoreData
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "RecipeUtils")

enum RecipeUtils {
    
    private static var container: NSPersistentContainer {
        PersistenceController.shared.container
    }
    
    // Load recipe from locale
    static func loadRecipe() -> [RecipeObject]{
       
        let fetchRequest = NSFetchRequest<RecipeObject>(entityName: "RecipeObject")
        do {
            return try container.viewContext.fetch(fetchRequest)
        } catch let error as NSError {
            logger.error("Could not fetch recipes: \(error), \(error.userInfo)")
        }
        return []
    }
    
    /// Stores `snapshot` as a new recipe named `name`.
    static func addRecipe(_ name: String, snapshot: EditSnapshot) -> RecipeObject? {
        let item = RecipeObject(context: container.viewContext)
        item.recipeName = name
        snapshot.write(to: item)
        do {
            try container.viewContext.save()
            return item
        } catch let error as NSError {
            logger.error("Could not save recipe: \(error), \(error.userInfo)")
            container.viewContext.delete(item)
        }
        return nil
    }

    ///
    static func deleteRecipe(_ item:RecipeObject)-> Bool{
        container.viewContext.delete(item)
    
        do {
          try container.viewContext.save()
            return true
        } catch let error as NSError {
          logger.error("Could not delete recipe: \(error), \(error.userInfo)")
        }
        return false
    }

    /// Renames an existing recipe.
    static func renameRecipe(_ item: RecipeObject, to newName: String) -> Bool {
        item.recipeName = newName
        do {
            try container.viewContext.save()
            return true
        } catch let error as NSError {
            logger.error("Could not rename recipe: \(error), \(error.userInfo)")
        }
        return false
    }

    // HLS string coding lives in `HLSCoding` (shared with the Photos extension).
    static func hasCustomHLS(_ value: String?) -> Bool { HLSCoding.hasCustom(value) }
    static func stringToArrayVector(_ value: String) -> [CIVector] { HLSCoding.decode(value) }
    static func arrayVectorToString(_ value: [CIVector]?) -> String { HLSCoding.encode(value) }
}
