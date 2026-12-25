//
//  PremiumStore.swift
//  colorful-room
//
//  StoreKit 2: premium LUT packs are non-consumables. Entitlements come from
//  `Transaction.currentEntitlements` (and live `Transaction.updates`); the unlocked product IDs are
//  mirrored in UserDefaults so code off the main actor (Shortcuts actions) can check them cheaply.
//

import Foundation
import StoreKit
import os

private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "colorful-room", category: "PremiumStore")

@MainActor
@Observable
final class PremiumStore {

    static let shared = PremiumStore()

    enum PurchaseOutcome: Equatable {
        case purchased
        case pending
        case cancelled
        case failed(String)
    }

    /// Products by identifier, once loaded from the App Store.
    private(set) var products: [String: Product] = [:]
    private(set) var unlockedProductIDs: Set<String>
    private(set) var isLoadingProducts = false
    private(set) var productsError: String?

    @ObservationIgnored private var updatesTask: Task<Void, Never>?

    private init() {
        unlockedProductIDs = UnlockCache.unlocked
    }

    /// Starts listening for transactions and refreshes entitlements. Call once at launch.
    func start() {
        guard updatesTask == nil else { return }
        updatesTask = Task.detached { [weak self] in
            for await update in Transaction.updates {
                guard case .verified(let transaction) = update else { continue }
                await transaction.finish()
                await self?.refreshEntitlements()
            }
        }
        Task { await refreshEntitlements() }
    }

    // MARK: - Access

    func isUnlocked(_ pack: PremiumPack) -> Bool {
        unlockedProductIDs.contains(pack.productID)
    }

    /// True for a premium LUT whose pack hasn't been bought.
    func isLocked(_ lutIdentifier: String) -> Bool {
        guard let pack = PremiumLooks.pack(for: lutIdentifier) else { return false }
        return !isUnlocked(pack)
    }

    // MARK: - Products

    func loadProducts() async {
        guard products.isEmpty, !isLoadingProducts else { return }
        isLoadingProducts = true
        productsError = nil
        defer { isLoadingProducts = false }
        do {
            let loaded = try await Product.products(for: PremiumLooks.packs.map(\.productID))
            products = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
            if loaded.isEmpty {
                productsError = String(localized: "The App Store didn't return this pack. Try again later.")
            }
        } catch {
            logger.error("Loading products failed: \(error.localizedDescription, privacy: .public)")
            productsError = error.localizedDescription
        }
    }

    // MARK: - Purchasing

    func purchase(_ pack: PremiumPack) async -> PurchaseOutcome {
        if products[pack.productID] == nil { await loadProducts() }
        guard let product = products[pack.productID] else {
            return .failed(productsError ?? String(localized: "This pack isn't available right now."))
        }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    return .failed(String(localized: "The App Store couldn't verify this purchase."))
                }
                await transaction.finish()
                await refreshEntitlements()
                return .purchased
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .cancelled
            }
        } catch {
            logger.error("Purchase failed: \(error.localizedDescription, privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    /// Restores purchases made on other devices or before reinstalling.
    func restore() async -> String? {
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Re-reads what the user owns (handles refunds and Family Sharing changes too).
    func refreshEntitlements() async {
        var owned: Set<String> = []
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.revocationDate == nil {
                owned.insert(transaction.productID)
            }
        }
        unlockedProductIDs = owned
        UnlockCache.unlocked = owned
    }
}

// MARK: - Access from any thread

/// Mirror of the unlocked product IDs (UserDefaults is thread-safe).
private enum UnlockCache {
    private static let key = "premium.unlockedProductIDs"

    static var unlocked: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: key) }
    }
}

enum LUTAccess {

    /// True for a premium LUT whose pack hasn't been bought. Safe from any thread.
    static func isLocked(_ lutIdentifier: String) -> Bool {
        guard let pack = PremiumLooks.pack(for: lutIdentifier) else { return false }
        return !UnlockCache.unlocked.contains(pack.productID)
    }

    /// Throws if `lutIdentifier` belongs to a pack the user hasn't bought (checks the App Store's
    /// entitlements before refusing, in case the cache is stale).
    static func checkUnlocked(_ lutIdentifier: String) async throws {
        guard isLocked(lutIdentifier), let pack = PremiumLooks.pack(for: lutIdentifier) else { return }
        await PremiumStore.shared.refreshEntitlements()
        if isLocked(lutIdentifier) {
            throw SnapTuneIntentError.lookLocked(pack.name)
        }
    }
}
