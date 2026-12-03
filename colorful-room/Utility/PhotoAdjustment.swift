//
//  PhotoAdjustment.swift
//  colorful-room
//
//  `PHAdjustmentData` written by the SnapTune Photos editing extension: the `EditSnapshot` as JSON.
//  Photos stores it with the edited photo, so reopening the photo in SnapTune restores every
//  slider, and "Revert" in Photos goes back to the original. Shared with the extension.
//

import Foundation
import Photos

enum PhotoAdjustment {

    static let formatIdentifier = "com.khanhuitse05.snaptune.edits"
    /// Bump only for incompatible changes: `EditSnapshot` decoding already tolerates new fields.
    static let formatVersion = "1"

    static func canHandle(_ data: PHAdjustmentData) -> Bool {
        data.formatIdentifier == formatIdentifier && data.formatVersion == formatVersion
    }

    static func snapshot(from data: PHAdjustmentData) -> EditSnapshot? {
        guard canHandle(data) else { return nil }
        return try? JSONDecoder().decode(EditSnapshot.self, from: data.data)
    }

    static func adjustmentData(for snapshot: EditSnapshot) -> PHAdjustmentData? {
        guard let data = try? JSONEncoder().encode(snapshot) else { return nil }
        return PHAdjustmentData(formatIdentifier: formatIdentifier, formatVersion: formatVersion, data: data)
    }
}
