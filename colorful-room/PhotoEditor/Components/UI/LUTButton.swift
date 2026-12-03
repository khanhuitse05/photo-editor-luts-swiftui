//
//  LUTButton.swift
//  colorful-room
//
//  Created by macOS on 7/14/20.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import SwiftUI
import PixelEnginePackage

struct LUTButton: View {
    
    var cube: LUTPreview
    /// Set for imported LUTs ("My LUTs"), which can be renamed and deleted.
    var onRename: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    
    @Environment(PECtl.self) var shared: PECtl
    
    private var favManager: FavoritesManager { FavoritesManager.shared }
    
    var body: some View {
        let on = shared.lutsCtrl.currentCube == cube.identifier
        let isFav = favManager.isFavorite(cube.identifier)
        
        return Button(action:{
            if(on){
                self.editAmong()
            }else{
                self.valueChanged()
            }
        }){
            VStack(spacing: 0){
                ZStack(alignment: .topTrailing) {
                    Image(decorative: cube.image, scale: 1)
                        .renderingMode(.original)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: DesignTokens.lutThumbnailSize, height: DesignTokens.lutThumbnailSize)
                        .clipped()
                    if isFav {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                            .padding(3)
                    }
                }
                Text(cube.name)
                    .font(.caption)
                    .frame(width: DesignTokens.lutThumbnailSize, height: 24)
                    .foregroundStyle(.primary)
                    .glassEffect(on ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .rect(cornerRadius: DesignTokens.cornerRadiusSmall))
            }
            .frame(width: DesignTokens.lutThumbnailSize)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                HapticManager.selection()
                favManager.toggleFavorite(cube.identifier)
            } label: {
                Label(
                    isFav ? "Remove from Favorites" : "Add to Favorites",
                    systemImage: isFav ? "heart.slash" : "heart"
                )
            }
            if let onRename {
                Button(action: onRename) {
                    Label("Rename", systemImage: "pencil")
                }
            }
            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .accessibilityLabel("\(cube.name) filter")
        .accessibilityHint(on ? "Tap to adjust intensity" : "Tap to apply this LUT filter")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    
    func valueChanged() {
        HapticManager.selection()
        guard let filter = LUTCache.shared.cube(identifier: cube.identifier) else { return }
        shared.didReceive(action: PECtlAction.applyFilter({ $0.colorCube = filter }))
    }
    func editAmong(){
        HapticManager.impact(.light)
        self.shared.lutsCtrl.onSetEditingMode(true)
    }
}

struct NeutralButton: View {
    
    var image: UIImage
    @Environment(PECtl.self) var shared: PECtl
    
    var body: some View {
        let on = shared.lutsCtrl.currentCube.isEmpty
        
        return Button(action:valueChanged){
            VStack(spacing: 0){
                Image(uiImage: image)
                    .renderingMode(.original)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: DesignTokens.lutThumbnailSize, height: DesignTokens.lutThumbnailSize)
                    .clipped()

                Text("Original")
                    .font(.caption)
                    .frame(width: DesignTokens.lutThumbnailSize, height: 24)
                    .foregroundStyle(.primary)
                    .glassEffect(on ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .rect(cornerRadius: DesignTokens.cornerRadiusSmall))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Original")
        .accessibilityHint("Removes all LUT filters and shows the original image")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    
    func valueChanged() {
        HapticManager.selection()
        shared.didReceive(action: PECtlAction.applyFilter({ $0.colorCube = nil }))
    }
}


/// Opens the file importer for `.cube` LUTs. Sits at the start of the LUT strip.
struct ImportLUTButton: View {

    var isImporting: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                ZStack {
                    Rectangle()
                        .fill(Color(uiColor: .tertiarySystemFill))
                    if isImporting {
                        ProgressView()
                    } else {
                        Image(systemName: "plus")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: DesignTokens.lutThumbnailSize, height: DesignTokens.lutThumbnailSize)

                Text("Import")
                    .font(.caption)
                    .frame(width: DesignTokens.lutThumbnailSize, height: 24)
                    .foregroundStyle(.primary)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: DesignTokens.cornerRadiusSmall))
            }
        }
        .buttonStyle(.plain)
        .disabled(isImporting)
        .accessibilityLabel("Import LUT")
        .accessibilityHint("Adds your own .cube LUT files to My LUTs")
    }
}

struct LutLoadingButton: View {
    
    var name:String
    var on:Bool
    
    @State private var isAnimating = false
    
    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color(uiColor: .tertiarySystemFill))
                .frame(width: DesignTokens.lutThumbnailSize, height: DesignTokens.lutThumbnailSize)
                .opacity(isAnimating ? 0.4 : 0.8)
                .animation(
                    .easeInOut(duration: 0.8)
                        .repeatForever(autoreverses: true),
                    value: isAnimating
                )
                .onAppear {
                    isAnimating = true
                }

            Text(name)
                .font(.caption)
                .frame(width: DesignTokens.lutThumbnailSize, height: 24)
                .foregroundStyle(.primary)
                .glassEffect(on ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .rect(cornerRadius: DesignTokens.cornerRadiusSmall))
                .redacted(reason: .placeholder)
        }
        .accessibilityLabel("Loading \(name)")
    }

}
