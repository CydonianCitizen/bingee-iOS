import Foundation
import SwiftData

@Model
final class PersistedMediaItem {
    @Attribute(.unique) var id: String
    var kindRawValue: String
    var title: String
    var releaseYear: Int?
    var statusRawValue: String
    var personalRating: Int?
    var updatedAt: Date

    init(
        id: String,
        kindRawValue: String,
        title: String,
        releaseYear: Int? = nil,
        statusRawValue: String,
        personalRating: Int? = nil,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.kindRawValue = kindRawValue
        self.title = title
        self.releaseYear = releaseYear
        self.statusRawValue = statusRawValue
        self.personalRating = personalRating
        self.updatedAt = updatedAt
    }

    func toDomain() -> MediaItem {
        MediaItem(
            id: id,
            kind: MediaKind(rawValue: kindRawValue) ?? .movie,
            title: title,
            releaseYear: releaseYear,
            status: WatchStatus(rawValue: statusRawValue) ?? .planned,
            personalRating: personalRating,
            updatedAt: updatedAt
        )
    }

    func update(from item: MediaItem) {
        kindRawValue = item.kind.rawValue
        title = item.title
        releaseYear = item.releaseYear
        statusRawValue = item.status.rawValue
        personalRating = item.personalRating
        updatedAt = item.updatedAt
    }
}

enum BingeeSchema {
    static let models: [any PersistentModel.Type] = [
        PersistedMediaItem.self
    ]

    static var schema: Schema {
        Schema(models)
    }
}
