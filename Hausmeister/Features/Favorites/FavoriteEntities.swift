import Foundation
import HACore
import Observation

/// The entities on the favourites page, separately for each home.
@MainActor
@Observable
final class FavoriteEntities {
    static let shared = FavoriteEntities()

    private var lists: [UUID: [String]] = [:]

    private init() {
        NotificationCenter.default.addObserver(forName: .cloudSyncDidPull, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let favorites = FavoriteEntities.shared
                for home in favorites.lists.keys { favorites.lists[home] = Self.stored(home) }
            }
        }
    }

    nonisolated static func storageKey(serverID: UUID) -> String { "Hausmeister.favorites.\(serverID.uuidString)" }

    private static func stored(_ home: UUID) -> [String] {
        UserDefaults.standard.stringArray(forKey: storageKey(serverID: home)) ?? (home == HAServerConfiguration.demo.id ? DemoExamples.entities : [])
    }

    /// Reads the list into memory, so that views can follow it. Call before showing it.
    func load(_ home: UUID) {
        if lists[home] == nil { lists[home] = Self.stored(home) }
    }

    subscript(home: UUID) -> [String] { lists[home] ?? Self.stored(home) }

    func update(_ home: UUID, _ change: (inout [String]) -> Void) {
        var list = self[home]
        change(&list)
        lists[home] = list
        UserDefaults.standard.set(list, forKey: Self.storageKey(serverID: home))
    }

    func toggle(_ entityID: String, home: UUID) {
        update(home) { list in
            if let index = list.firstIndex(of: entityID) { list.remove(at: index) } else { list.append(entityID) }
        }
    }
}
