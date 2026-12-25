//
//  AppNavigation.swift
//  colorful-room
//
//  Lets code outside the view hierarchy (Shortcuts actions, opened files) open a photo in the editor.
//

import Foundation

@MainActor
@Observable
final class AppNavigation {

    static let shared = AppNavigation()

    /// Incremented each time the editor should be shown; `ContentView` pushes it.
    private(set) var editorRequest = 0

    /// Starts editing `photo` (keeping the current session in Recent Edits) and shows the editor.
    func openEditor(with photo: ImportedPhoto, snapshot: EditSnapshot? = nil) {
        PECtl.shared.saveRecentEditIfNeeded()
        PECtl.shared.setImage(image: photo.image, metadata: photo.metadata, snapshot: snapshot)
        editorRequest += 1
    }
}
