//
//  LutMenuUI.swift
//  colorful-room
//
//  Created by macOS on 7/14/20.
//  Copyright © 2020 PingAK9. All rights reserved.
//

import SwiftUI
import PixelEnginePackage
import UniformTypeIdentifiers

struct LutMenuUI: View {
    
    @Environment(PECtl.self) var shared: PECtl
    
    @State private var selectedCategory: String = ""
    @State private var scrollRequest: ScrollRequest? = nil
    @State private var isProgrammaticScroll: Bool = false
    @State private var programmaticScrollTask: Task<Void, Never>? = nil
    @State private var sectionMinX: [String: CGFloat] = [:]
    @State private var isScrolledToEnd: Bool = false
    @State private var showLUTImporter = false
    @State private var renamingLUT: LUTPreview? = nil
    @State private var renameText = ""
    @State private var deletingLUT: LUTPreview? = nil
    /// Premium pack shown after tapping one of its locked LUTs, and the LUT to apply once unlocked.
    @State private var paywall: PaywallRequest? = nil

    private struct PaywallRequest: Identifiable {
        let pack: PremiumPack
        let lutIdentifier: String
        var id: String { lutIdentifier }
    }

    private struct ScrollRequest: Equatable {
        let targetID: String
        let nonce: Int
    }

    private var favManager: FavoritesManager { FavoritesManager.shared }
    private var recents: RecentLUTsManager { RecentLUTsManager.shared }
    private var library: CustomLUTLibrary { CustomLUTLibrary.shared }
    
    /// Gather all cube previews from all collections that match the given identifiers.
    /// Favorites in catalog order (a Set has no stable order, which made the row shuffle).
    private var favoriteCubes: [LUTPreview] {
        let favorites = favManager.favoriteIdentifiers
        return shared.lutsCtrl.collections
            .flatMap { $0.cubePreviews }
            .filter { favorites.contains($0.identifier) }
    }

    /// Recently applied LUTs that still exist, in the strip's display order.
    private var recentCubes: [LUTPreview] {
        let previews = Dictionary(
            shared.lutsCtrl.collections.flatMap { $0.cubePreviews }.map { ($0.identifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return recents.displayed.compactMap { previews[$0] }
    }

    private var visibleCategoryKeys: [String] {
        var keys: [String] = [""]
        if !favoriteCubes.isEmpty {
            keys.append("favorites")
        }
        if !recentCubes.isEmpty {
            keys.append("recent")
        }
        for collection in shared.lutsCtrl.collections where !collection.cubePreviews.isEmpty {
            keys.append(collection.identifier)
        }
        return keys
    }
    
    var body: some View {
        ZStack{
            VStack{
                Spacer()

                ScrollViewReader { lutReader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        if shared.lutsCtrl.showLoading || shared.lutsCtrl.cubeSourceCG == nil {
                            // Still preparing the neutral cube image or collections – show placeholders.
                            LutMenuUILoading()
                        } else if let cubeSourceCG = shared.lutsCtrl.cubeSourceCG {
                            HStack(spacing: 12) {
                                Spacer().frame(width: 0)
                                // neutral
                                NeutralButton(image: UIImage(cgImage: cubeSourceCG))
                                    .id("neutral")
                                    .onGeometryChange(for: CGFloat.self) { proxy in
                                        proxy.frame(in: .named("lutScroll")).minX
                                    } action: { minX in
                                        updateSectionMinX(key: "", minX: minX)
                                    }

                                ImportLUTButton(isImporting: library.isImporting) {
                                    HapticManager.selection()
                                    showLUTImporter = true
                                }

                                // Favorites section
                                if !favoriteCubes.isEmpty {
                                    HStack(spacing: 12) {
                                        lutDivider
                                        ForEach(favoriteCubes) { cube in
                                            lutButton(cube)
                                        }
                                    }
                                    .id("favorites")
                                    .onGeometryChange(for: CGFloat.self) { proxy in
                                        proxy.frame(in: .named("lutScroll")).minX
                                    } action: { minX in
                                        updateSectionMinX(key: "favorites", minX: minX)
                                    }
                                }

                                // Recently used
                                if !recentCubes.isEmpty {
                                    HStack(spacing: 12) {
                                        lutDivider
                                        ForEach(recentCubes) { cube in
                                            lutButton(cube)
                                        }
                                    }
                                    .id("recent")
                                    .onGeometryChange(for: CGFloat.self) { proxy in
                                        proxy.frame(in: .named("lutScroll")).minX
                                    } action: { minX in
                                        updateSectionMinX(key: "recent", minX: minX)
                                    }
                                }

                                // cube by collections
                                ForEach(shared.lutsCtrl.collections, id: \.identifier) { collection in
                                    if !collection.cubePreviews.isEmpty {
                                        HStack(spacing: 12) {
                                            lutDivider
                                            ForEach(collection.cubePreviews) { cube in
                                                lutButton(cube)
                                            }
                                        }
                                        .id(collection.identifier)
                                        .onGeometryChange(for: CGFloat.self) { proxy in
                                            proxy.frame(in: .named("lutScroll")).minX
                                        } action: { minX in
                                            updateSectionMinX(key: collection.identifier, minX: minX)
                                        }
                                    }
                                }
                                Spacer().frame(width: 0)
                            }
                        }
                    }
                    .coordinateSpace(name: "lutScroll")
                    .onScrollPhaseChange { _, newPhase in
                        if newPhase == .interacting || newPhase == .decelerating {
                            programmaticScrollTask?.cancel()
                            isProgrammaticScroll = false
                        } else if newPhase == .idle && isProgrammaticScroll {
                            programmaticScrollTask?.cancel()
                            isProgrammaticScroll = false
                        }
                    }
                    .onScrollGeometryChange(for: Bool.self) { geo in
                        let maxOffset = max(0, geo.contentSize.width - geo.containerSize.width)
                        return maxOffset > 0 && geo.contentOffset.x >= maxOffset - 4
                    } action: { _, atEnd in
                        isScrolledToEnd = atEnd
                        if !isProgrammaticScroll {
                            recomputeSelectedCategory()
                        }
                    }
                    .onChange(of: scrollRequest) { _, request in
                        guard let request else { return }
                        withAnimation {
                            lutReader.scrollTo(request.targetID, anchor: .leading)
                        }
                    }
                }
                if !shared.lutsCtrl.currentCube.isEmpty {
                    LUTIntensityRow()
                        .padding(.horizontal)
                        .padding(.top, 6)
                }
                Spacer()
                ScrollViewReader { categoryReader in
                    ScrollView(.horizontal, showsIndicators: false){
                        HStack(spacing: 8){
                            Spacer().frame(width: 4)
                        
                            collectionButtonView(key: "", name: "All Luts")

                            if !favoriteCubes.isEmpty {
                                collectionButtonView(key: "favorites", name: "Favorites")
                            }
                            if !recentCubes.isEmpty {
                                collectionButtonView(key: "recent", name: "Recent")
                            }
                            //
                            ForEach(shared.lutsCtrl.collections, id: \.identifier) { collection in
                                if !collection.cubeInfos.isEmpty {
                                    collectionButtonView(key: collection.identifier, name: collection.name)
                                }
                            }
                            Spacer().frame(width: 4)
                        }
                    }
                    .onChange(of: selectedCategory) { _, newCategory in
                        withAnimation {
                            categoryReader.scrollTo(newCategory, anchor: .center)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .fileImporter(
            isPresented: $showLUTImporter,
            allowedContentTypes: UTType.cubeLUTTypes,
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result else { return }
            Task { await importLUTs(urls) }
        }
        .sheet(item: $paywall) { request in
            PremiumPackSheet(pack: request.pack) {
                guard let filter = LUTCache.shared.cube(identifier: request.lutIdentifier) else { return }
                shared.didReceive(action: PECtlAction.applyFilter({ $0.colorCube = filter }))
                RecentLUTsManager.shared.record(request.lutIdentifier)
            }
            .presentationDetents([.medium, .large])
        }
        .alert("Rename LUT", isPresented: Binding(get: { renamingLUT != nil }, set: { if !$0 { renamingLUT = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let cube = renamingLUT {
                    library.rename(cube.identifier, to: renameText)
                }
            }
        }
        .confirmationDialog(
            "Delete \"\(deletingLUT?.name ?? "")\"?",
            isPresented: Binding(get: { deletingLUT != nil }, set: { if !$0 { deletingLUT = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete LUT", role: .destructive) {
                if let cube = deletingLUT {
                    library.delete(cube.identifier)
                }
            }
        } message: {
            Text("The LUT is removed from My LUTs. Photos you already saved aren't affected.")
        }
    }

    @ViewBuilder
    private func lutButton(_ cube: LUTPreview) -> some View {
        if PremiumStore.shared.isLocked(cube.identifier), let pack = PremiumLooks.pack(for: cube.identifier) {
            LUTButton(cube: cube, onLockedTap: {
                paywall = PaywallRequest(pack: pack, lutIdentifier: cube.identifier)
            })
        } else if library.isCustom(cube.identifier) {
            LUTButton(
                cube: cube,
                onRename: {
                    renameText = cube.name
                    renamingLUT = cube
                },
                onDelete: { deletingLUT = cube }
            )
        } else {
            LUTButton(cube: cube)
        }
    }

    /// Imports the picked files, then applies the first new LUT so the user sees it straight away.
    private func importLUTs(_ urls: [URL]) async {
        let imported = await library.importFiles(urls)
        guard let first = imported.first,
              let filter = LUTCache.shared.cube(identifier: first.identifier) else { return }
        shared.didReceive(action: PECtlAction.applyFilter({ $0.colorCube = filter }))
        // Thumbnails render in the background: wait briefly so there is a section to scroll to.
        for _ in 0..<40 where !Data.shared.myLUTs.cubePreviews.contains(where: { $0.identifier == first.identifier }) {
            try? await Task.sleep(for: .milliseconds(50))
        }
        jumpToCategory(Data.myLUTsIdentifier)
    }

    private var lutDivider: some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(width: 1, height: DesignTokens.lutButtonHeight)
            .accessibilityHidden(true)
    }

    private func updateSectionMinX(key: String, minX: CGFloat) {
        sectionMinX[key] = minX
        if !isProgrammaticScroll {
            recomputeSelectedCategory()
        }
    }

    private func recomputeSelectedCategory() {
        let keys = visibleCategoryKeys
        guard !keys.isEmpty else { return }

        if isScrolledToEnd, let lastKey = keys.last {
            if selectedCategory != lastKey {
                selectedCategory = lastKey
            }
            return
        }

        // Highlight the rightmost section whose leading edge has entered near the viewport leading edge.
        let threshold: CGFloat = 44
        var active = ""
        for key in keys where !key.isEmpty {
            if let minX = sectionMinX[key], minX <= threshold {
                active = key
            }
        }
        if selectedCategory != active {
            selectedCategory = active
        }
    }
    
    private func jumpToCategory(_ key: String) {
        programmaticScrollTask?.cancel()
        isProgrammaticScroll = true
        selectedCategory = key
        let targetID = key.isEmpty ? "neutral" : key
        scrollRequest = ScrollRequest(targetID: targetID, nonce: (scrollRequest?.nonce ?? 0) + 1)
        programmaticScrollTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled {
                isProgrammaticScroll = false
            }
        }
    }

    @ViewBuilder
    func collectionButtonView(key: String, name: String) -> some View {
        Button(action:{
            HapticManager.selection()
            jumpToCategory(key)
        }){
            CollectionButton(name: name, isSelected: selectedCategory == key)
        }
        .buttonStyle(.plain)
        .id(key)
    }
}


///
struct LutMenuUILoading: View{
    var body: some View{
        HStack(spacing: 12){
            Spacer().frame(width: 0)
            LutLoadingButton(name: "Original", on: true)
            Rectangle()
                .fill(Color(uiColor: .separator))
                .frame(width: 1, height: DesignTokens.lutButtonHeight)
                .accessibilityHidden(true)
            LutLoadingButton(name: "LUT 1", on: false)
            LutLoadingButton(name: "LUT 2", on: false)
            LutLoadingButton(name: "LUT 3", on: false)
            Spacer().frame(width: 0)
        }
    }
}

/// Intensity of the applied LUT, shown right under the LUT strip. Dragging previews live; lifting the
/// finger records one undo step.
struct LUTIntensityRow: View {

    @Environment(PECtl.self) var shared: PECtl
    @State private var amount: Double = 1

    /// Intensity currently in the edit (follows undo / redo / recipes).
    private var appliedAmount: Double {
        _ = shared.previewImage // re-evaluate whenever the edit is re-rendered
        return shared.editState?.currentEdit.filters.colorCube?.amount ?? 1
    }

    var body: some View {
        HStack(spacing: 10) {
            Text("Intensity")
                .font(.caption)
                .foregroundStyle(.secondary)
            CustomSlider(
                value: Binding(get: { amount }, set: { amount = $0; setAmount($0) }),
                defaultValue: 1,
                range: (0, 1),
                onEditingEnded: { shared.didReceive(action: .commit) }
            )
            .frame(height: 28)
            Text("\(Int((amount * 100).rounded()))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
        }
        .onAppear { amount = appliedAmount }
        .onChange(of: appliedAmount) { _, value in amount = value }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("LUT intensity")
        .accessibilityValue("\(Int((amount * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: amount = min(1, amount + 0.05)
            case .decrement: amount = max(0, amount - 0.05)
            @unknown default: return
            }
            setAmount(amount)
            shared.didReceive(action: .commit)
        }
    }

    private func setAmount(_ value: Double) {
        guard let filter = shared.editState?.currentEdit.filters.colorCube else { return }
        let clone = FilterColorCube(name: filter.name, identifier: filter.identifier, filter: filter.filter, amount: value)
        shared.didReceive(action: .setFilter { $0.colorCube = clone })
    }
}
