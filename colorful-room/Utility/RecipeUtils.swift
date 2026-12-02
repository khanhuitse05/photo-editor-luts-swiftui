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

    /// Checks whether an HLS string contains custom (non-default) shifts.
    static func hasCustomHLS(_ value: String?) -> Bool {
        guard let value = value, !value.isEmpty else { return false }
        let vectors = stringToArrayVector(value)
        let defaults = FilterHLS.defaultValue
        guard vectors.count == defaults.count else { return true }
        for (v, d) in zip(vectors, defaults) {
            if abs(v.x - d.x) > 0.001 || abs(v.y - d.y) > 0.001 || abs(v.z - d.z) > 0.001 {
                return true
            }
        }
        return false
    }

    ///
    static func stringToArrayVector(_ value:String) -> [CIVector] {
        if(value.isEmpty){
            return FilterHLS.defaultValue;
        }
        // vectorFromString — parse with locale-independent Double() since arrayVectorToString uses "."
        func vectorFromString(_ text:String)-> CIVector{
            func floatOf(_ text:String)-> CGFloat{
                guard let number = Double(text.trimmingCharacters(in: .whitespaces)) else {
                    return 0
                }
                return CGFloat(number)
            }
            let items = text.components(separatedBy: ",")
            guard items.count >= 3 else {
                return CIVector(x: 0, y: 1, z: 1)
            }
            return CIVector(x: floatOf(items[0]), y: floatOf(items[1]), z: floatOf(items[2]))
        }
        //
        var result:[CIVector] = FilterHLS.defaultValue
        let vectors = value.components(separatedBy: ";")
        for (i, text) in vectors.enumerated() where i < result.count {
            result[i] = vectorFromString(text)
        }
        return result
    }
    
    ///
    static func arrayVectorToString(_ value:[CIVector]?) -> String {
        if(value == nil){
            return ""
        }
        var result:String = ""
        for e in value! {
            if(result.isEmpty == false){
                result += ";"
            }
            result += "\(e.x),\(e.y),\(e.z)"
        }
        return result
    }
    
}
