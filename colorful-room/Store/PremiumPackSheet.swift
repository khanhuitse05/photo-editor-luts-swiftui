//
//  PremiumPackSheet.swift
//  colorful-room
//
//  Paywall for a premium LUT pack: previews of every look on the current photo, the price, and
//  Restore Purchases.
//

import SwiftUI
import StoreKit

struct PremiumPackSheet: View {

    let pack: PremiumPack
    /// Called after a successful purchase or restore, e.g. to apply the LUT that was tapped.
    var onUnlocked: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var isPurchasing = false
    @State private var message: String?

    private var store: PremiumStore { PremiumStore.shared }

    /// Thumbnails rendered for the current photo (empty before a photo is opened).
    private var previews: [LUTPreview] {
        Data.shared.collections.first { $0.identifier == pack.collectionIdentifier }?.cubePreviews ?? []
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 36))
                            .foregroundStyle(Color.accentColor)
                        Text(pack.name)
                            .font(.title2.bold())
                        Text(pack.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)

                    previewGrid

                    purchaseButton

                    Button("Restore Purchases") {
                        Task { await restore() }
                    }
                    .font(.subheadline)
                    .disabled(isPurchasing)

                    Text("One-time purchase. Shared with your family if Family Sharing is on.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding()
            }
            .navigationTitle("Premium Pack")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .alert("Premium Pack", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .task { await store.loadProducts() }
        }
    }

    @ViewBuilder
    private var previewGrid: some View {
        let columns = [GridItem(.adaptive(minimum: 72), spacing: 12)]
        LazyVGrid(columns: columns, spacing: 12) {
            if previews.isEmpty {
                ForEach(pack.looks, id: \.identifier) { look in
                    lookTile(name: look.name, image: nil)
                }
            } else {
                ForEach(previews) { preview in
                    lookTile(name: preview.name, image: preview.image)
                }
            }
        }
    }

    private func lookTile(name: String, image: CGImage?) -> some View {
        VStack(spacing: 4) {
            Group {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(Color(uiColor: .tertiarySystemFill))
                }
            }
            .frame(width: 72, height: 72)
            .clipShape(.rect(cornerRadius: DesignTokens.cornerRadiusSmall))
            Text(name)
                .font(.caption2)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var purchaseButton: some View {
        if store.isUnlocked(pack) {
            Label("Unlocked", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(.green)
        } else {
            Button {
                Task { await purchase() }
            } label: {
                Group {
                    if isPurchasing || store.isLoadingProducts {
                        ProgressView()
                    } else if let product = store.products[pack.productID] {
                        Text("Unlock for \(product.displayPrice)")
                    } else {
                        Text("Unlock")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.glassProminent)
            .disabled(isPurchasing || store.isLoadingProducts)
            .accessibilityHint("Buys the \(pack.name) pack")

            if let error = store.productsError, store.products[pack.productID] == nil {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func purchase() async {
        isPurchasing = true
        defer { isPurchasing = false }
        switch await store.purchase(pack) {
        case .purchased:
            HapticManager.notification(.success)
            onUnlocked?()
            dismiss()
        case .pending:
            message = String(localized: "Your purchase is waiting for approval. The pack unlocks as soon as it's approved.")
        case .cancelled:
            break
        case .failed(let error):
            HapticManager.notification(.error)
            message = error
        }
    }

    private func restore() async {
        isPurchasing = true
        defer { isPurchasing = false }
        if let error = await store.restore() {
            message = error
        } else if store.isUnlocked(pack) {
            HapticManager.notification(.success)
            onUnlocked?()
            dismiss()
        } else {
            message = String(localized: "No previous purchase of this pack was found for your Apple Account.")
        }
    }
}
