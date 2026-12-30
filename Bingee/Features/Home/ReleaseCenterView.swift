import SwiftUI

private extension ReleaseCenterSnapshot.Period {
    var heading: LocalizedStringKey {
        switch self {
        case .upcoming: "Upcoming"
        case .today: "Today"
        case .week: "This Week"
        case .earlier: "Earlier"
        }
    }
}

extension HomeRelease {
    var episodeCode: String? {
        guard let season, let number, let s = SeasonNumber(season), let e = EpisodeNumber(number) else { return nil }
        return EpisodeSpoilerPolicy.episodeCode(seasonNumber: s, episodeNumber: e)
    }

    func visibleSubject(hideSpoilers: Bool) -> String? {
        if eventKind == .episodeAiring && EpisodeSpoilerPolicy.shouldHideDetails(
            hideEpisodeSpoilers: hideSpoilers, isWatched: watched) { return nil }
        return subjectTitle
    }
}

struct ReleaseCenterView: View {
    @Environment(\.palette) private var palette
    let store: PersonalTrackingStore
    let credentials: any CredentialRepository
    @Environment(\.metadataRefresh) private var coordinator
    @Environment(\.dateFormat) private var dateFormat
    @Environment(\.dynamicTypeSize) private var size
    @State private var snapshot: ReleaseCenterSnapshot?
    @State private var failed = false
    @State private var retry = 0
    @State private var refreshing = false
    @State private var requested = false
    @State private var confirmed: ProviderWait?
    @State private var result: CalendarResult?

    var body: some View {
        List {
            if failed {
                ContentUnavailableView {
                    Label("Couldn’t load releases", systemImage: "calendar.badge.exclamationmark")
                } actions: {
                    Button("Retry") { failed = false; retry += 1 }
                }
            } else if let snapshot {
                if refreshing {
                    ProgressView("Refreshing calendar…")
                } else if let result {
                    Text(result.message).accessibilityIdentifier("center." + result.outcome.rawValue)
                    if let wait = result.wait {
                        ProviderWaitNotice(wait: wait) { confirmed = wait; requested = true }
                            .buttonStyle(.borderless)
                    }
                }
                if snapshot.sections.isEmpty {
                    ContentUnavailableView(snapshot.followed ? "No releases within 30 days" : "No followed series",
                                           systemImage: "calendar")
                }
                ForEach(snapshot.sections, id: \.self) { period in
                    Section(period.heading) {
                        ForEach(snapshot.grouped[period] ?? []) { item in
                            NavigationLink(value: HomeRoute.release(item, generation: snapshot.generation, center: true)) {
                                row(item, snapshot)
                            }
                            .accessibilityIdentifier("center.event.\(item.eventKind.rawValue).\(item.id.subject)")
                        }
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }
            } else {
                ProgressView()
            }
        }
        .scrollContentBackground(palette.navy ? .hidden : .automatic)
        .background(palette.navy ? palette.canvas : Color.clear)
        .navigationTitle("Notification Center")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Refresh calendar", systemImage: "arrow.clockwise") { requested = true }
                    .disabled(snapshot == nil || refreshing || requested)
                    .accessibilityIdentifier("center.refresh")
            }
        }
        .refreshable { await refresh() }
        .task(id: requested) {
            if requested { await refresh(); requested = false }
        }
        .task {
            for await _ in credentials.observeCredentialChanges() { result = nil }
        }
        .task(id: retry) {
            do {
                for try await value in store.observeReleaseCenter() {
                    guard !Task.isCancelled else { return }
                    if value.generation != snapshot?.generation || value.language != snapshot?.language { result = nil }
                    snapshot = value
                }
            } catch {
                guard !Task.isCancelled else { return }
                snapshot = nil
                failed = true
            }
        }
    }

    private func refresh() async {
        let wait = confirmed
        confirmed = nil
        guard let coordinator, let original = snapshot, !refreshing else { return }
        let revision = credentials.credentialRevision
        refreshing = true
        defer { refreshing = false }
        store.refreshProjections()
        let outcome = await coordinator.refreshCalendar(confirming: wait)
        guard !Task.isCancelled, revision == credentials.credentialRevision,
              snapshot?.generation == original.generation, snapshot?.language == original.language,
              outcome.outcome != .cancelled, outcome.outcome != .obsolete else { return }
        result = outcome
    }

    private func row(_ item: HomeRelease, _ snapshot: ReleaseCenterSnapshot) -> some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            MediaPosterView(kind: item.media.kind, title: item.title, posterURL: item.posterURL, width: 42, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.title).font(.headline)
                if let code = item.episodeCode {
                    Text("Episode · \(code)")
                } else if let season = item.season {
                    Text("Season \(Int(season)) premiere")
                }
                if let title = item.visibleSubject(hideSpoilers: snapshot.hideSpoilers) {
                    Text(verbatim: title).foregroundStyle(.secondary)
                }
                Text(verbatim: dateFormat.string(from: item.date))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ReleaseDestination: View {
    let store: PersonalTrackingStore
    let item: HomeRelease
    let generation: Int64
    let center: Bool
    @State private var valid: Bool?

    var body: some View {
        Group {
            if valid == true {
                if let episode = item.episode, let code = item.episodeCode {
                    EpisodeDetailsView(seriesReference: item.media, episodeReference: episode, fallbackCode: code, store: store)
                } else {
                    MediaDetailsView(reference: item.media, fallbackTitle: item.title, store: store) {
                        HomeRoute.episode($0, $1, $2, episodeCode: $3, episodeTitle: $4)
                    }
                }
            } else if valid == false {
                ContentUnavailableView("Release unavailable", systemImage: "calendar")
            } else {
                ProgressView()
            }
        }
        .task(id: item) {
            let exists = try? await store.validRelease(item, generation: generation, center: center)
            if !Task.isCancelled { valid = exists == true }
        }
    }
}
