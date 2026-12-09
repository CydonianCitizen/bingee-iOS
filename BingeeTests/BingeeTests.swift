import Foundation
import Testing
@testable import Bingee

struct BingeeBootstrapTests {
    @Test("Token sanitizer trims whitespace and validates 3-segment JWT Bearer structure")
    func tokenSanitizerValidatesBearerFormat() throws {
        let valid = "  header.payload.signature\n"
        let sanitized = try KeychainTokenStore.sanitizeAndValidateFormat(valid)
        #expect(sanitized == "header.payload.signature")

        #expect(throws: BingeeError.invalidTokenFormat) {
            _ = try KeychainTokenStore.sanitizeAndValidateFormat("   ")
        }
        #expect(throws: BingeeError.invalidTokenFormat) {
            _ = try KeychainTokenStore.sanitizeAndValidateFormat("not-a-jwt-token")
        }
        #expect(throws: BingeeError.invalidTokenFormat) {
            _ = try KeychainTokenStore.sanitizeAndValidateFormat("a.b.c with space")
        }
    }

    @Test("InMemoryLibraryRepository filters continue watching deterministically")
    func inMemoryFixtureFiltersWatching() async throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let repo = InMemoryLibraryRepository(initialItems: [
            MediaItem(id: "tv:1", kind: .tvSeries, title: "Severance", status: .watching, updatedAt: now),
            MediaItem(id: "movie:2", kind: .movie, title: "Arrival", status: .completed, personalRating: 9, updatedAt: now)
        ])

        let watching = try await repo.fetchContinueWatching()
        #expect(watching.map(\.id) == ["tv:1"])
    }

    @Test("SwiftDataLibraryRepository persists, filters, and deletes items in memory")
    func swiftDataRepositoryRoundTrip() async throws {
        let container = try ModelContainerFactory.makeContainer(inMemory: true)
        let repository = SwiftDataLibraryRepository(modelContainer: container)

        let movie = MediaItem(
            id: "movie:42",
            kind: .movie,
            title: "Blade Runner 2049",
            releaseYear: 2017,
            status: .completed,
            personalRating: 9,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let series = MediaItem(
            id: "tv:100",
            kind: .tvSeries,
            title: "Andor",
            releaseYear: 2022,
            status: .watching,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_200)
        )

        try await repository.upsert(movie)
        try await repository.upsert(series)

        let all = try await repository.fetchAllItems()
        #expect(all.map(\.id) == ["tv:100", "movie:42"])

        let watching = try await repository.fetchContinueWatching()
        #expect(watching.map(\.id) == ["tv:100"])

        let updatedSeries = MediaItem(
            id: "tv:100",
            kind: .tvSeries,
            title: "Andor",
            releaseYear: 2022,
            status: .completed,
            personalRating: 10,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_300)
        )
        try await repository.upsert(updatedSeries)

        let watchingAfterUpdate = try await repository.fetchContinueWatching()
        #expect(watchingAfterUpdate.isEmpty)

        try await repository.delete(id: "movie:42")
        let remaining = try await repository.fetchAllItems()
        #expect(remaining.map(\.id) == ["tv:100"])
        #expect(remaining.first?.personalRating == 10)
    }
}
