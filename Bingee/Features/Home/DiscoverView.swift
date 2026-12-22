import SwiftUI

struct DiscoverView: View {
    let service: TMDBSearchService
    let credentials: any CredentialRepository
    @State private var controller: SearchController
    let language: PortablePreferences.Language

    init(service: TMDBSearchService, store: PersonalTrackingStore, credentials: any CredentialRepository,
         language: PortablePreferences.Language) {
        self.language = language
        self.service = service
        self.credentials = credentials
        _controller = State(initialValue: SearchController(searchService: service, trackingStore: store,
                                                          credentialRepository: credentials))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if controller.hasCredentials {
                DiscoverSections(service: service, credentials: credentials, controller: controller,
                                 language: language, revision: controller.activeCredentialRevision)
                    .id("\(language.rawValue)-\(controller.activeCredentialRevision)")
            }
        }
        .onAppear {
            controller.startObserving()
        }
        .onDisappear { controller.stopObserving() }
    }
}

@MainActor @Observable
final class DiscoverResults {
    typealias Load = @Sendable (MediaKind) async throws -> [TMDBSearchResultItem]
    private(set) var shelves: [MediaKind: [TMDBSearchResultItem]] = [:]
    private(set) var failures: [MediaKind: SearchErrorKind] = [:]
    private var running: Set<MediaKind> = []

    var completeFailure: SearchErrorKind? {
        failures.count == 2 ? failures[.movie] : nil
    }

    func loadBoth(_ load: @escaping Load) async {
        async let movies: Void = request(.movie, load)
        async let series: Void = request(.tvSeries, load)
        _ = await (movies, series)
    }

    func request(_ kind: MediaKind, _ load: Load) async {
        guard shelves[kind] == nil, running.insert(kind).inserted else { return }
        defer { running.remove(kind) }
        failures[kind] = nil
        do {
            let items = try await load(kind)
            try Task.checkCancellation()
            shelves[kind] = items
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
            failures[kind] = .from(error)
        }
    }
}

private struct DiscoverSections: View {
    let service: TMDBSearchService
    let credentials: any CredentialRepository
    let controller: SearchController
    let language: PortablePreferences.Language
    let revision: UInt64
    @State private var results = DiscoverResults()

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let message = controller.feedbackMessage { Text(message).font(.callout) }
            ForEach([MediaKind.movie, .tvSeries], id: \.self) { kind in
                DiscoverShelf(kind: kind, controller: controller, results: results, load: load)
            }
        }
        .task { await results.loadBoth(load) }
    }

    private var load: DiscoverResults.Load {
        { [service, credentials, revision, language] kind in
            do {
                return try await service.discover(kind: kind, language: language, expectedCredentialRevision: revision)
            } catch {
                guard credentials.credentialRevision == revision else { throw CancellationError() }
                throw error
            }
        }
    }
}

private struct DiscoverShelf: View {
    let kind: MediaKind
    let controller: SearchController
    let results: DiscoverResults
    let load: DiscoverResults.Load
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.dynamicTypeSize) private var type
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(kind == .movie ? LocalizedStringKey("Discover Movies") : "Discover TV Series")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let failure = results.failures[kind] {
                let error = SearchErrorPresentation(errorKind: failure)
                ContentUnavailableView {
                    Label(error.title, systemImage: error.systemImage)
                } actions: {
                    Button {
                        attempt += 1
                    } label: {
                        Text("Retry")
                            .secondaryActionTarget()
                    }
                }
            } else if let items = results.shelves[kind] {
                if items.isEmpty {
                    ContentUnavailableView("No recommendations", systemImage: "film")
                } else {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(items, id: \.reference) { item in card(item) }
                        }
                    }
                }
            } else { ProgressView() }
        }
        .task(id: attempt) {
            if attempt > 0, results.failures[kind] != nil { await results.request(kind, load) }
        }
    }

    private func card(_ item: TMDBSearchResultItem) -> some View {
        let width: CGFloat = size == .regular ? 152 : 116
        let displayed = controller.membership
        let member = controller.isInLibrary(item.reference)
        return VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: HomeRoute.title(item.reference, item.title.string, item.metadata, item.backdropURL)) {
                VStack(alignment: .leading) {
                    MediaPosterView(kind: kind, title: item.title.string, posterURL: item.posterURL, width: width)
                    if type.isAccessibilitySize {
                        Text(verbatim: item.title.string).font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(verbatim: item.title.string).font(.headline).lineLimit(2, reservesSpace: true)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("discover.\(kind.rawValue).\(item.reference.identifier.canonical.string)")
            Button {
                guard let displayed else { return }
                Task { await controller.toggleLibraryMembership(for: item, displayed: displayed) }
            } label: {
                Label(member ? LocalizedStringKey("In collection") : "Add", systemImage: member ? "checkmark" : "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .secondaryActionTarget()
            }
            .accessibilityLabel(member ? Text("Remove \(item.title.string) from My Collection") : Text("Add \(item.title.string) to My Collection"))
            .disabled(displayed == nil || controller.mutatingReferences.contains(item.reference))
        }
        .containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in
            type.isAccessibilitySize ? min(length, 480) : width
        }
    }
}
