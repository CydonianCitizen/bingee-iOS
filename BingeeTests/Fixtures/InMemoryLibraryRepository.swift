import Foundation
@testable import Bingee

actor InMemoryLibraryRepository: LibraryRepository {
    private var storage: [String: MediaItem]

    init(initialItems: [MediaItem] = []) {
        self.storage = Dictionary(uniqueKeysWithValues: initialItems.map { ($0.id, $0) })
    }

    func fetchAllItems() async throws -> [MediaItem] {
        storage.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    func fetchContinueWatching() async throws -> [MediaItem] {
        storage.values
            .filter { $0.status == .watching }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func upsert(_ item: MediaItem) async throws {
        storage[item.id] = item
    }

    func delete(id: String) async throws {
        storage.removeValue(forKey: id)
    }
}
