import SwiftUI

enum HomeRoute: Hashable {
    case title(MediaReference, String)
    case episode(MediaReference, EpisodeReference, String)

    var caption: String {
        switch self {
        case .title(_, let title), .episode(_, _, let title): title
        }
    }
}

private extension ContinueWatchingEpisodeSummary {
    var caption: String { "S\(seasonNumber.value) E\(episodeNumber.value) · \(title.string)" }
}

struct HomeView: View {
    let store: PersonalTrackingStore
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme
    @State private var snapshot: HomeSnapshot?
    @State private var failed = false
    @State private var retry = 0
    @State private var all = false
    @State private var action: Action?
    @State private var undo: EpisodeMarkUndoToken?
    @State private var message: LocalizedStringKey?
    @AccessibilityFocusState private var feedbackFocused: Bool

    private enum Action: Equatable {
        case mark(ContinueWatchingEntry)
        case revert(EpisodeMarkUndoToken)
    }

    var body: some View {
        Group {
            if failed {
                VStack {
                    StatusMessage(error: "Unable to load your library.")
                    Button("Retry") { failed = false; retry += 1 }
                }
            } else if let snapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        shelf(snapshot.watching.entries)
                        releases(snapshot)
                    }
                    .padding(BingeeStyle.gap)
                    .frame(maxWidth: 1050)
                    .frame(maxWidth: .infinity)
                }
                .refreshable { store.refreshProjections() }
            } else {
                StatusMessage(error: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BingeeStyle.canvas)
        .navigationTitle(L10n.appName)
        .toolbar {
            Button("Refresh local library", systemImage: "arrow.clockwise") {
                if failed { failed = false; retry += 1 } else { store.refreshProjections() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let message {
                HStack {
                    Text(message).accessibilityFocused($feedbackFocused)
                    Spacer()
                    if let undo {
                        Button("Undo") { action = .revert(undo) }.buttonStyle(.bordered)
                    }
                    Button("Dismiss", systemImage: "xmark") { clearFeedback() }
                        .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal).padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal)
                .onAppear { feedbackFocused = true }
            }
        }
        .task(id: retry) {
            do {
                for try await value in store.observeHome() {
                    guard !Task.isCancelled else { return }
                    if snapshot?.watching.restoreGeneration != value.watching.restoreGeneration {
                        action = nil
                        clearFeedback()
                    }
                    snapshot = value
                }
            } catch {
                if !Task.isCancelled { failed = true; snapshot = nil; clearFeedback() }
            }
        }
        .task(id: action) {
            guard let action else { return }
            await perform(action)
        }
        .onDisappear { action = nil }
    }

    private func clearFeedback() {
        message = nil
        undo = nil
    }

    private func perform(_ request: Action) async {
        clearFeedback()
        defer { if action == request { action = nil } }
        do {
            switch request {
            case .mark(let entry):
                let result = try await store.markNextEpisodeWatched(for: entry, requireExactRevision: true)
                guard !Task.isCancelled, action == request else { return }
                if case .marked(let mark) = result, mark.didInsert {
                    undo = mark.undoToken
                    message = "Episode marked as watched"
                } else {
                    message = "Your library changed. Check the next episode."
                    store.refreshProjections()
                }
            case .revert(let token):
                let result = try await store.undoEpisodeMark(token)
                guard !Task.isCancelled, action == request else { return }
                if case .rejected = result {
                    message = "Unable to undo. Your progress changed."
                } else {
                    message = "Mark undone"
                }
            }
        } catch {
            if !Task.isCancelled { message = "Unable to save progress." }
        }
    }

    private var wide: Bool { width == .regular && !type.isAccessibilitySize }

    private func shelf(_ entries: [ContinueWatchingEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(L10n.homeContinueWatchingTitle)
            if entries.isEmpty {
                Label(L10n.homeContinueWatchingEmpty, systemImage: "play.tv")
                    .foregroundStyle(.secondary).padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background, in: RoundedRectangle(cornerRadius: 18))
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(entries) { entry in
                            card(entry)
                                .containerRelativeFrame(.horizontal) { length, _ in
                                    wide ? (length - 12) / 2 : length - (entries.count > 1 ? 44 : 0)
                                }
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
        }
    }

    private func card(_ entry: ContinueWatchingEntry) -> some View {
        let title = entry.title.string
        let next = entry.nextEpisode
        return VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: HomeRoute.title(entry.seriesReference, title)) {
                HStack {
                    Text(verbatim: title).font(.title3.bold())
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }.frame(minHeight: 44)
            }.buttonStyle(.plain)
            if let progress = entry.progressFraction {
                HStack {
                    ProgressView(value: progress.ratio)
                    Text(verbatim: "\(progress.watched) / \(progress.total)").monospacedDigit()
                }.font(.caption).accessibilityElement(children: .combine)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Last watched").font(.caption)
                Text(verbatim: entry.lastWatched.episode.caption).font(.subheadline)
            }.foregroundStyle(.secondary).accessibilityElement(children: .combine)
            NavigationLink(value: HomeRoute.episode(entry.seriesReference, next.reference, title + " · " + next.caption)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Up next").font(.caption.bold())
                    Text(verbatim: next.caption).font(.headline)
                }.frame(minHeight: 44, alignment: .leading)
            }
            Button {
                action = .mark(entry)
            } label: {
                Label("Mark as watched", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
            }
            .accessibilityHint(Text(verbatim: title + " · " + next.caption))
            .accessibilityIdentifier("home.mark")
            .foregroundStyle(scheme == .dark ? Color.black : Color.white)
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(action != nil)
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 20))
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
    }

    private func releases(_ value: HomeSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            heading("Releases")
            Picker("Releases", selection: $all) {
                Text("Summary").tag(false)
                Text("All").tag(true)
            }.pickerStyle(.segmented)
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                              : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            layout {
                group("Upcoming", rows: value.releases(upcoming: true, all: all))
                group("Available", rows: value.releases(upcoming: false, all: all))
            }
        }
    }

    private func group(_ title: LocalizedStringKey, rows: ArraySlice<HomeRelease>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            if rows.isEmpty {
                Text("No releases in this period.").foregroundStyle(.secondary)
            }
            ForEach(rows) { item in
                Divider()
                let position = item.season.map { "S\($0)" } ?? ""
                let code = position + (item.number.map { " E\($0)" } ?? "")
                let route = item.episode.map { HomeRoute.episode(item.media, $0, item.title + " · " + code) }
                    ?? .title(item.media, item.title)
                NavigationLink(value: route) {
                    HStack {
                        Image(systemName: item.season == nil ? "film" : "tv")
                            .foregroundStyle(BingeeStyle.accent).frame(width: 28)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.title).font(.body.weight(.medium))
                            Text(verbatim: item.date.iso8601 + (code.isEmpty ? "" : " · " + code))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 18))
    }
}
