import Foundation
import Observation

@MainActor
@Observable
final class FavoriteAppsStore {
    static let storageKey = "tvbar.pinnedApps"

    private(set) var pinnedIDs: [String] = []

    @ObservationIgnored
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Self.storageKey) ?? []
        var seen = Set<String>()
        self.pinnedIDs = stored.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    func isPinned(_ id: String) -> Bool {
        pinnedIDs.contains(id)
    }

    func togglePin(_ id: String) {
        guard !id.isEmpty else { return }
        if pinnedIDs.contains(id) {
            pinnedIDs.removeAll { $0 == id }
        } else {
            pinnedIDs.append(id)
        }
        defaults.set(pinnedIDs, forKey: Self.storageKey)
    }

    func ordered(_ apps: [TVApp]) -> [TVApp] {
        guard !pinnedIDs.isEmpty else { return apps }
        let byID = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pinned = pinnedIDs.compactMap { byID[$0] }
        let pinnedSet = Set(pinnedIDs)
        let rest = apps.filter { !pinnedSet.contains($0.id) }
        return pinned + rest
    }
}
