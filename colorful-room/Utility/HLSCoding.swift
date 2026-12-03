//
//  HLSCoding.swift
//  colorful-room
//
//  String form of the HLS filter's eight hue/saturation/luminance shifts ("h,s,l;h,s,l;…"),
//  as stored in recipes, recent edits and Photos adjustment data.
//

import Foundation
import CoreImage
@preconcurrency import PixelEnginePackage

enum HLSCoding {

    /// Checks whether an HLS string contains custom (non-default) shifts.
    static func hasCustom(_ value: String?) -> Bool {
        guard let value = value, !value.isEmpty else { return false }
        let vectors = decode(value)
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
    static func decode(_ value:String) -> [CIVector] {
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
    static func encode(_ value:[CIVector]?) -> String {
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
