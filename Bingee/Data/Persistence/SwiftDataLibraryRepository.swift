import Foundation
import SwiftData

@ModelActor
actor SwiftDataLibraryRepository: LibraryRepository {
    func fetchAllItems() async throws -> [MediaItem] {
        let descriptor = FetchDescriptor<PersistedMediaItem>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let persisted = try modelContext.fetch(descriptor)
        return persisted.map { $0.toDomain() }
    }

    func fetchContinueWatching() async throws -> [MediaItem] {
        let watchingRaw = WatchStatus.watching.rawValue
        let descriptor = FetchDescriptor<PersistedMediaItem>(
            predicate: #Predicate { $0.statusRawValue == watchingRaw },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let persisted = try modelContext.fetch(descriptor)
        return persisted.map { $0.toDomain() }
    }

    func upsert(_ item: MediaItem) async throws {
        let targetId = item.id
        let descriptor = FetchDescriptor<PersistedMediaItem>(
            predicate: #Predicate { $0.id == targetId }
        )
        if let existing = try modelContext.fetch(descriptor).first {
            existing.update(from: item)
        } else {
            let created = PersistedMediaItem(
                id: item.id,
                kindRawValue: item.kind.rawValue,
                title: item.title,
                releaseYear: item.releaseYear,
                statusRawValue: item.status.rawValue,
                personalRating: item.personalRating,
                updatedAt: item.updatedAt
            )
            modelContext.insert(created)
        }
        try modelContext.save()
    }

    func delete(id: String) async throws {
        let targetId = id
        let descriptor = FetchDescriptor<PersistedMediaItem>(
            predicate: #Predicate { $0.id == targetId }
        )
        for existing in try modelContext.fetch(descriptor) {
            modelContext.delete(existing)
        }
        try modelContext.save()
    }
}
