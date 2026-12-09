import Foundation
import SwiftData

@MainActor
final class AppContainer {
    let modelContainer: ModelContainer
    let libraryRepository: any LibraryRepository
    let credentialRepository: any CredentialRepository
    let settingsStore: AppSettingsStore

    init(inMemory: Bool = false) {
        let container: ModelContainer
        do {
            container = try ModelContainerFactory.makeContainer(inMemory: inMemory)
        } catch {
            fatalError("Failed to initialize Bingee SwiftData ModelContainer: \(error)")
        }

        self.modelContainer = container
        self.libraryRepository = SwiftDataLibraryRepository(modelContainer: container)
        self.credentialRepository = DefaultCredentialRepository()
        self.settingsStore = AppSettingsStore()
    }
}
