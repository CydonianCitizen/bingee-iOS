import Foundation
import SwiftData

enum ModelContainerFactory {
    static let appGroupIdentifier = "group.io.github.cydoniancitizen.bingee"

    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(
                "BingeeInMemory",
                schema: BingeeSchema.schema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
        } else if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) != nil {
            configuration = ModelConfiguration(
                "Bingee",
                schema: BingeeSchema.schema,
                isStoredInMemoryOnly: false,
                groupContainer: .identifier(appGroupIdentifier),
                cloudKitDatabase: .none
            )
        } else {
            configuration = ModelConfiguration(
                "Bingee",
                schema: BingeeSchema.schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
        }

        return try ModelContainer(for: BingeeSchema.schema, configurations: [configuration])
    }
}
