//
//  RecentLUTsManager.swift
//  colorful-room
//
//  The last few LUTs the user applied, most recent first, persisted in UserDefaults.
//

import Foundation

@MainActor
@Observable
final class RecentLUTsManager {

    static let shared = RecentLUTsManager()

    /// How many LUTs the "Recent" row keeps.
    nonisolated static let capacity = 8

    private static let key = "recentLUTIdentifiers"

    /// True recency order (persisted).
    private(set) var identifiers: [String] {
        didSet { defaults.set(identifiers, forKey: Self.key) }
    }

    /// Order shown in the LUT strip. Re-applying a LUT that's already listed doesn't move it, so the
    /// row never reshuffles under the user's finger; it catches up with `identifiers` on the next photo.
    private(set) var displayed: [String]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.stringArray(forKey: Self.key) ?? []
        identifiers = saved
        displayed = saved
    }

    /// Records that `identifier` was just applied.
    func record(_ identifier: String) {
        guard !identifier.isEmpty else { return }
        identifiers = Self.inserting(identifier, into: identifiers)
        if !displayed.contains(identifier) {
            displayed = Self.inserting(identifier, into: displayed)
        }
    }

    /// Forgets a LUT (e.g. a deleted "My LUTs" entry).
    func remove(_ identifier: String) {
        identifiers.removeAll { $0 == identifier }
        displayed.removeAll { $0 == identifier }
    }

    /// Brings the strip's order up to date (called when a new photo is opened).
    func refreshDisplayOrder() {
        displayed = identifiers
    }

    nonisolated static func inserting(_ identifier: String, into list: [String]) -> [String] {
        var list = list.filter { $0 != identifier }
        list.insert(identifier, at: 0)
        return Array(list.prefix(capacity))
    }
}
