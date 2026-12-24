import Foundation
import Observation

/// Store only IDs. Displaying, filtering and sorting the shelf never open a PDF.
@MainActor @Observable
final class LibraryShelf {
    enum Filter: CaseIterable {
        case all, favorites, recent

        var title: String {
            switch self {
            case .all: localized("All")
            case .favorites: localized("Favorites")
            case .recent: localized("Recent")
            }
        }
    }

    private let defaults: UserDefaults
    private(set) var favorites: Set<UUID>
    private(set) var recent: [UUID]
    var filter = Filter.all
    var search = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favorites = Set((defaults.stringArray(forKey: "library.favorites") ?? []).compactMap(UUID.init))
        recent = (defaults.stringArray(forKey: "library.recent") ?? []).compactMap(UUID.init)
    }

    func toggle(_ id: UUID) {
        if !favorites.insert(id).inserted { favorites.remove(id) }
        defaults.set(favorites.map(\.uuidString), forKey: "library.favorites")
    }

    func visited(_ id: UUID) {
        guard recent.first != id else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        if recent.count > 20 { recent.removeLast(recent.count - 20) }
        defaults.set(recent.map(\.uuidString), forKey: "library.recent")
    }

    func forget(_ ids: Set<UUID>) {
        favorites.subtract(ids)
        recent.removeAll { ids.contains($0) }
        defaults.set(favorites.map(\.uuidString), forKey: "library.favorites")
        defaults.set(recent.map(\.uuidString), forKey: "library.recent")
    }

    func favoritesFirst(_ scores: [SavedScore]) -> [SavedScore] {
        scores.filter { favorites.contains($0.id) } + scores.filter { !favorites.contains($0.id) }
    }

    func matches(_ scores: [SavedScore]) -> [SavedScore] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = query.isEmpty ? scores : scores.filter { score in
            score.title.localizedStandardContains(query)
                || score.arrangement?.artist.localizedStandardContains(query) == true
                || score.arrangement?.rawValue.localizedStandardContains(query) == true
        }
        switch filter {
        case .all:
            return favoritesFirst(matching)
        case .favorites:
            return matching.filter { favorites.contains($0.id) }
        case .recent:
            let byID = Dictionary(uniqueKeysWithValues: matching.map { ($0.id, $0) })
            return recent.compactMap { byID[$0] }
        }
    }

    /// No full catalog in the pop-up and no duplicates between favorites and recents.
    func shortcuts(_ scores: [SavedScore]) -> [SavedScore] {
        let byID = Dictionary(uniqueKeysWithValues: scores.map { ($0.id, $0) })
        var seen = Set<UUID>()
        let ids = Array(recent.prefix(3)) + scores.filter { favorites.contains($0.id) }.map(\.id)
            + recent + scores.map(\.id)
        return ids.compactMap { seen.insert($0).inserted ? byID[$0] : nil }.prefix(7).map { $0 }
    }
}
