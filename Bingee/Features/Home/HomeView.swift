import SwiftUI

struct HomeView: View {
    let libraryRepository: any LibraryRepository
    @State private var continueWatching: [MediaItem] = []
    @State private var loadErrorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if let loadErrorMessage {
                    ContentUnavailableView(
                        "Unable to Load Library",
                        systemImage: "exclamationmark.triangle",
                        description: Text(loadErrorMessage)
                    )
                } else if continueWatching.isEmpty {
                    EmptyStateCardView(
                        systemImage: "play.tv",
                        title: L10n.homeContinueWatchingTitle,
                        message: L10n.homeContinueWatchingEmpty
                    )
                } else {
                    List(continueWatching) { item in
                        NavigationLink(value: item) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.headline)
                                if let releaseYear = item.releaseYear {
                                    Text(String(releaseYear))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(L10n.appName)
            .navigationDestination(for: MediaItem.self) { item in
                MediaDetailView(item: item)
            }
            .task {
                do {
                    continueWatching = try await libraryRepository.fetchContinueWatching()
                    loadErrorMessage = nil
                } catch is CancellationError {
                    return
                } catch {
                    loadErrorMessage = String(describing: error)
                }
            }
        }
    }
}
