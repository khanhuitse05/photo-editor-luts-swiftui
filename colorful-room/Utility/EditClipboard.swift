//
//  EditClipboard.swift
//  colorful-room
//
//  Copy / paste of edits between photos. The copied `EditSnapshot` is kept in memory and also put
//  on the system pasteboard under a private type, so it survives relaunches and reaches other
//  devices through Universal Clipboard. Crops are not part of the snapshot and aren't copied.
//

import Foundation
import UIKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "EditClipboard")

@MainActor
@Observable
final class EditClipboard {

    static let shared = EditClipboard()

    static let pasteboardType = "com.khanhuitse05.snaptune.edits"

    @ObservationIgnored private let pasteboard: UIPasteboard
    /// What this run of the app copied.
    private(set) var copied: EditSnapshot?
    /// Bumped on every copy so views re-check `hasEdits`.
    private var revision = 0

    init(pasteboard: UIPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    /// True when there is something to paste. Checks the pasteboard's types only, so it never
    /// triggers the system "Allow Paste" prompt.
    var hasEdits: Bool {
        _ = revision
        return copied != nil || pasteboard.contains(pasteboardTypes: [Self.pasteboardType])
    }

    func copy(_ snapshot: EditSnapshot) {
        copied = snapshot
        revision += 1
        do {
            let data = try JSONEncoder().encode(snapshot)
            pasteboard.setData(data, forPasteboardType: Self.pasteboardType)
        } catch {
            logger.error("Couldn't encode edits: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The edits to paste: this run's copy, else edits SnapTune put on the pasteboard earlier.
    func snapshotToPaste() -> EditSnapshot? {
        if let copied { return copied }
        guard let data = pasteboard.data(forPasteboardType: Self.pasteboardType),
              let snapshot = try? JSONDecoder().decode(EditSnapshot.self, from: data) else { return nil }
        copied = snapshot
        return snapshot
    }
}
