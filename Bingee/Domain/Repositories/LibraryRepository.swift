import Foundation

public protocol LibraryRepository: Sendable {
    func fetchAllItems() async throws -> [MediaItem]
    func fetchContinueWatching() async throws -> [MediaItem]
    func upsert(_ item: MediaItem) async throws
    func delete(id: String) async throws
}
