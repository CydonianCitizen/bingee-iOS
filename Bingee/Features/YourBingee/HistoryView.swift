import SwiftUI

struct HistoryView: View {
    @Environment(\.palette) private var palette
    let store: PersonalTrackingStore
    @Binding var filter: HistoryFilter
    @Environment(\.locale) private var locale
    @State private var window: HistoryWindow?
    @State private var expanded: Set<HistoryKey> = []
    @State private var request = HistoryRequest()
    @State private var token = UUID()
    @State private var failed = false
    @State private var anchor: HistoryKey?
    @State private var position: HistoryKey?
    @State private var alignment = UnitPoint.bottom

    var body: some View {
        Group {
            if failed {
                ContentUnavailableView {
                    Label("Unable to load history", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Retry") { load(HistoryRequest(filter: filter)) }
                }
            } else if let window {
                if window.entries.isEmpty {
                    ContentUnavailableView("No viewing history", systemImage: "clock.arrow.circlepath")
                        .accessibilityIdentifier("history.empty")
                } else {
                    timeline(window)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Viewing History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Picker("Media filter", selection: $filter) {
                    Text("All").tag(HistoryFilter.all)
                    Text("Movies").tag(HistoryFilter.movies)
                    Text("TV Series").tag(HistoryFilter.series)
                }
                .pickerStyle(.menu)
                .fixedSize()
                .accessibilityIdentifier("history.filter")
            }
        }
        .onChange(of: filter, initial: true) {
            guard filter != request.filter else { return }
            expanded.removeAll()
            window = nil
            load(HistoryRequest(filter: filter))
        }
        .task(id: token) { [token, request] in
            do {
                for try await value in store.observeHistory(request) {
                    guard !Task.isCancelled, self.token == token, value.scope.filter == filter else { return }
                    guard window != value else { continue }
                    let reset = window?.scope.generation != value.scope.generation
                    let keys = Set(value.entries.map(\.id))
                    if reset { expanded.removeAll() } else { expanded.formIntersection(keys) }
                    if !reset, let anchor, keys.contains(anchor) {
                        position = anchor
                    } else if reset || anchor != nil || window?.entries.isEmpty == true {
                        alignment = .bottom
                        position = value.entries.last?.id
                    }
                    anchor = nil
                    window = value
                }
            } catch {
                if !Task.isCancelled && self.token == token { failed = true }
            }
        }
    }

    private func load(_ next: HistoryRequest, keeping key: HistoryKey? = nil, at edge: UnitPoint = .top) {
        failed = false
        request = next
        alignment = edge
        anchor = key
        token = UUID()
    }

    private func timeline(_ page: HistoryWindow) -> some View {
        let sections = Dictionary(grouping: page.entries, by: { $0.id.day })
        return ScrollViewReader { reader in
            List {
                if page.earlier {
                    Button("Earlier activity") { load(page.request(.earlier), keeping: page.entries.first?.id) }
                }
                ForEach(sections.keys.sorted(), id: \.self) { day in
                    Section {
                        ForEach(sections[day] ?? []) { entry in
                            row(entry, page).id(entry.id)
                        }
                    } header: {
                        Text(verbatim: CivilDatePickerBridge.formattedDate(day, style: .long, locale: locale))
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }
                if page.later {
                    Button("Later activity") { load(page.request(.later), keeping: page.entries.last?.id, at: .bottom) }
                }
            }
            .scrollContentBackground(palette.navy ? .hidden : .automatic)
            .background(palette.navy ? palette.canvas : Color.clear)
            .onChange(of: position, initial: true) {
                guard let position else { return }
                reader.scrollTo(position, anchor: alignment)
                self.position = nil
            }
        }
    }

    @ViewBuilder private func row(_ entry: HistoryEntry, _ page: HistoryWindow) -> some View {
        let key = entry.id
        let route = ShellNavigation.Route.title(key.media, entry.title)
        if key.media.kind == .movie {
            NavigationLink(value: route) { heading(entry) }
        } else {
            DisclosureGroup(isExpanded: Binding(get: { expanded.contains(key) }, set: { open in
                if open { expanded.insert(key) } else { expanded.remove(key) }
            })) {
                NavigationLink(value: route) { Label("Series details", systemImage: "tv") }
                if page.hasPreviousChildren(key) {
                    Button("First episodes") { load(page.children(of: entry, restart: true), keeping: key) }
                }
                ForEach(entry.children) { episode in
                    let code = "S\(episode.season) E\(episode.number)"
                    NavigationLink(value: ShellNavigation.Route.episode(key.media, episode.id, entry.title, episodeCode: code)) {
                        VStack(alignment: .leading) {
                            Text(verbatim: code).font(.subheadline).foregroundStyle(.secondary)
                            if let title = episode.title { Text(verbatim: title) }
                        }
                    }
                    .accessibilityIdentifier("history.episode.\(episode.id.identifier.canonical.string)")
                }
                if entry.more {
                    Button("More episodes") { load(page.children(of: entry), keeping: key) }
                }
            } label: { heading(entry) }
        }
    }

    private func heading(_ entry: HistoryEntry) -> some View {
        HStack(spacing: 12) {
            MediaPosterView(kind: entry.id.media.kind, title: entry.title, posterURL: entry.poster,
                            width: 48, cornerRadius: 6).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: entry.title).font(.headline)
                if entry.id.media.kind == .tvSeries {
                    Text("Watched episodes: \(entry.count)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
