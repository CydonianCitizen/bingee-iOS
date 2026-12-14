import Foundation
import SwiftUI

enum HomeRoute: Hashable {
    case title(MediaReference, String)
    case episode(MediaReference, EpisodeReference, String, episodeCode: String, episodeTitle: String?)

    var title: String {
        switch self {
        case .title(_, let title), .episode(_, _, let title, _, _): title
        }
    }

    var caption: String {
        switch self {
        case .title(_, let title):
            return title
        case .episode(_, _, let title, let episodeCode, let episodeTitle):
            if let episodeTitle, !episodeTitle.isEmpty {
                return "\(title) · \(episodeCode) · \(episodeTitle)"
            }
            return "\(title) · \(episodeCode)"
        }
    }

    var mediaReference: MediaReference {
        switch self {
        case .title(let reference, _), .episode(let reference, _, _, _, _):
            return reference
        }
    }

    var isEpisode: Bool {
        if case .episode = self { return true }
        return false
    }
}

enum HomeCivilDatePresentation {
    private static let utc = TimeZone(secondsFromGMT: 0)!

    static func text(for date: CivilDate, relativeTo today: CivilDate, locale: Locale) -> Text {
        if date == today {
            return Text("Today")
        }
        if date == today.adding(days: 1) {
            return Text("Tomorrow")
        }
        if date == today.adding(days: -1) {
            return Text("Yesterday")
        }
        return Text(verbatim: shortDateString(date, sameYearAs: today, locale: locale))
    }

    static func shortDateString(_ date: CivilDate, sameYearAs reference: CivilDate?, locale: Locale) -> String {
        guard (1...9999).contains(date.year) else { return date.iso8601 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = utc
        components.year = Int(date.year)
        components.month = Int(date.month)
        components.day = Int(date.day)
        components.hour = 12
        guard let instant = calendar.date(from: components) else { return date.iso8601 }

        let includeYear = reference.map { $0.year != date.year } ?? true
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: utc)
        if !includeYear {
            style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: utc)
                .month(.abbreviated)
                .day()
        }
        return instant.formatted(style)
    }
}

private extension ContinueWatchingEpisodeSummary {
    var code: String { "S\(seasonNumber.value) E\(episodeNumber.value)" }

    func caption(hideSpoilers: Bool) -> String {
        if hideSpoilers || title.string.isEmpty {
            return code
        }
        return "\(code) · \(title.string)"
    }
}

struct HomeView: View {
    let store: PersonalTrackingStore
    let credentialRepository: any CredentialRepository

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var snapshot: HomeSnapshot?
    @State private var failed = false
    @State private var retry = 0
    @State private var all = false
    @State private var isOfflineMode = false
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
                errorState
            } else if let snapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if isOfflineMode {
                            offlineBadge
                        }
                        shelf(snapshot)
                        releases(snapshot)
                    }
                    .padding(BingeeStyle.gap)
                    .padding(.bottom, message == nil ? 12 : 84)
                    .frame(maxWidth: 1120)
                    .frame(maxWidth: .infinity)
                }
                .refreshable {
                    updateOfflineStatus()
                    store.refreshProjections()
                }
            } else {
                StatusMessage(error: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BingeeStyle.canvas)
        .navigationTitle(L10n.appName)
        .toolbar {
            Button("Refresh local library", systemImage: "arrow.clockwise") {
                updateOfflineStatus()
                if failed {
                    failed = false
                    retry += 1
                } else {
                    store.refreshProjections()
                }
            }
            .accessibilityIdentifier("home.refresh")
        }
        .safeAreaInset(edge: .bottom) {
            if let message {
                feedbackToast(message)
            }
        }
        .task(id: retry) {
            updateOfflineStatus()
            do {
                for try await value in store.observeHome() {
                    guard !Task.isCancelled else { return }
                    if let previous = snapshot, previous.restoreGeneration != value.restoreGeneration {
                        action = nil
                        all = false
                        clearFeedback()
                    }
                    snapshot = value
                }
            } catch {
                if !Task.isCancelled {
                    failed = true
                    snapshot = nil
                    clearFeedback()
                }
            }
        }
        .task(id: action) {
            guard let action else { return }
            await perform(action)
        }
        .onAppear {
            updateOfflineStatus()
        }
        .onDisappear {
            action = nil
        }
    }

    private var wide: Bool { width == .regular && !type.isAccessibilitySize }

    private var errorState: some View {
        ContentUnavailableView {
            Label("Unable to load your library.", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Check your local storage and try again.")
        } actions: {
            Button("Retry") {
                failed = false
                retry += 1
            }
            .buttonStyle(.borderedProminent)
            .tint(BingeeStyle.accent)
            .foregroundStyle(BingeeStyle.accentForeground)
            .accessibilityIdentifier("home.retry")
        }
        .padding()
    }

    private var offlineBadge: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(BingeeStyle.accent)
            Text("Offline mode · Local library only")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .bingeeCardSurface(cornerRadius: 14)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.offline_badge")
    }

    private func feedbackToast(_ feedbackMessage: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Text(feedbackMessage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .accessibilityFocused($feedbackFocused)
            Spacer(minLength: 8)
            if let undo {
                Button("Undo") {
                    action = .revert(undo)
                }
                .buttonStyle(.bordered)
                .tint(BingeeStyle.accent)
                .disabled(action != nil)
                .accessibilityIdentifier("home.undo")
            }
            Button("Dismiss", systemImage: "xmark") {
                clearFeedback()
            }
            .buttonStyle(.plain)
            .labelStyle(.iconOnly)
            .foregroundStyle(.secondary)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityIdentifier("home.dismiss_feedback")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .bingeeFloatingGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, BingeeStyle.gap)
        .padding(.bottom, 10)
        .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
        .onAppear {
            feedbackFocused = true
        }
    }

    private func updateOfflineStatus() {
        do {
            isOfflineMode = try credentialRepository.readToken() == nil
        } catch {
            isOfflineMode = true
        }
    }

    private func clearFeedback() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            message = nil
            undo = nil
        }
    }

    private func setFeedback(_ newMessage: LocalizedStringKey, undoToken: EpisodeMarkUndoToken? = nil) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            undo = undoToken
            message = newMessage
        }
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
                    setFeedback("Episode marked as watched", undoToken: mark.undoToken)
                } else {
                    setFeedback("Your library changed. Check the next episode.")
                    store.refreshProjections()
                }
            case .revert(let token):
                let result = try await store.undoEpisodeMark(token)
                guard !Task.isCancelled, action == request else { return }
                if case .rejected = result {
                    setFeedback("Unable to undo. Your progress changed.")
                } else {
                    setFeedback("Mark undone")
                }
            }
        } catch {
            if !Task.isCancelled {
                setFeedback("Unable to save progress.")
            }
        }
    }

    private func shelf(_ value: HomeSnapshot) -> some View {
        let entries = value.watching.entries
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                heading(L10n.homeContinueWatchingTitle)
                if !entries.isEmpty {
                    countBadge(entries.count)
                }
                Spacer(minLength: 0)
            }
            if entries.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "play.tv")
                        .font(.title3)
                        .foregroundStyle(BingeeStyle.accent)
                        .accessibilityHidden(true)
                    Text(L10n.homeContinueWatchingEmpty)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .bingeeCardSurface(cornerRadius: 18)
                .accessibilityElement(children: .combine)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(entries) { entry in
                            continueWatchingCard(entry, hideSpoilers: value.hideEpisodeSpoilers, today: value.evaluatedOn)
                                .containerRelativeFrame(.horizontal) { length, _ in
                                    cardWidth(containerLength: length, count: entries.count)
                                }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
            }
        }
    }

    private func cardWidth(containerLength: CGFloat, count: Int) -> CGFloat {
        if wide {
            if count >= 3 && containerLength >= 960 {
                return (containerLength - 28) / 3
            }
            return (containerLength - 14) / 2
        }
        return max(260, containerLength - (count > 1 ? 36 : 0))
    }

    private func continueWatchingCard(
        _ entry: ContinueWatchingEntry,
        hideSpoilers: Bool,
        today: CivilDate
    ) -> some View {
        let title = entry.title.string
        let next = entry.nextEpisode
        let last = entry.lastWatched.episode
        let nextCaption = next.caption(hideSpoilers: hideSpoilers)
        let lastCaption = last.caption(hideSpoilers: hideSpoilers)
        let isMarkingThisEntry = action == .mark(entry)
        let headerLayout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))

        return VStack(alignment: .leading, spacing: 14) {
            NavigationLink(value: HomeRoute.title(entry.seriesReference, title)) {
                headerLayout {
                    MediaPosterView(
                        kind: .tvSeries,
                        title: title,
                        posterURL: entry.posterURL,
                        width: wide ? 80 : 72,
                        cornerRadius: 12
                    )
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 6) {
                            Text(verbatim: title)
                                .font(.title3.bold())
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 4)
                        }

                        if let progress = entry.progressFraction {
                            HStack(spacing: 8) {
                                ProgressView(value: progress.ratio)
                                    .tint(BingeeStyle.accent)
                                Text(verbatim: "\(progress.watched) / \(progress.total)")
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Label("Last watched", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(verbatim: lastCaption)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.continue_watching.series")

            NavigationLink(
                value: HomeRoute.episode(
                    entry.seriesReference,
                    next.reference,
                    title,
                    episodeCode: next.code,
                    episodeTitle: hideSpoilers ? nil : next.title.string
                )
            ) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Up next", systemImage: "play.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(BingeeStyle.accent)
                        Text(verbatim: nextCaption)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if hideSpoilers {
                            Text("Episode title hidden")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if let airDate = next.airDate {
                            HomeCivilDatePresentation.text(for: airDate, relativeTo: today, locale: locale)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .background(BingeeStyle.surfaceSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.continue_watching.next_episode")

            Button {
                action = .mark(entry)
            } label: {
                HStack(spacing: 8) {
                    if isMarkingThisEntry {
                        ProgressView()
                            .controlSize(.small)
                            .tint(BingeeStyle.accentForeground)
                    } else {
                        Image(systemName: "checkmark.circle")
                    }
                    Text("Mark as watched")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .accessibilityHint(Text(verbatim: "\(title) · \(nextCaption)"))
            .accessibilityIdentifier("home.mark")
            .foregroundStyle(BingeeStyle.accentForeground)
            .buttonStyle(.borderedProminent)
            .tint(BingeeStyle.accent)
            .controlSize(.large)
            .disabled(action != nil)
        }
        .padding(16)
        .bingeeCardSurface(cornerRadius: 20)
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
    }

    private func countBadge(_ count: Int) -> some View {
        Text(verbatim: "\(count)")
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(BingeeStyle.surfaceSecondary, in: Capsule())
    }

    private func releases(_ value: HomeSnapshot) -> some View {
        let modeBinding = Binding<Bool>(
            get: { all },
            set: { newValue in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    all = newValue
                }
            }
        )
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                heading("Releases")
                Spacer(minLength: 8)
                Text("Local schedule")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Picker("Releases", selection: modeBinding) {
                Text("Summary").tag(false)
                Text("All").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("home.releases.mode")

            let layout = wide
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            layout {
                releaseGroup(
                    "Upcoming",
                    systemImage: "calendar.badge.clock",
                    rows: value.releases(upcoming: true, all: all),
                    total: value.totalReleasesCount(upcoming: true),
                    snapshot: value
                )
                releaseGroup(
                    "Available",
                    systemImage: "sparkles",
                    rows: value.releases(upcoming: false, all: all),
                    total: value.totalReleasesCount(upcoming: false),
                    snapshot: value
                )
            }
        }
    }

    private func releaseGroup(
        _ title: LocalizedStringKey,
        systemImage: String,
        rows: ArraySlice<HomeRelease>,
        total: Int,
        snapshot: HomeSnapshot
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label(title, systemImage: systemImage)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                if total > 0 {
                    countBadge(total)
                }
                Spacer(minLength: 0)
            }

            if rows.isEmpty {
                Text("No releases in this period.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(rows) { item in
                    Divider()
                    releaseRow(item, snapshot: snapshot)
                }
                if !all && total > rows.count {
                    Divider()
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            all = true
                        }
                    } label: {
                        HStack {
                            Text("Show all (\(total))")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(BingeeStyle.accent)
                        .frame(minHeight: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bingeeCardSurface(cornerRadius: 20)
    }

    private func releaseRow(_ item: HomeRelease, snapshot: HomeSnapshot) -> some View {
        let code = episodeCode(for: item)
        let route: HomeRoute
        if let episodeRef = item.episode, !code.isEmpty {
            route = .episode(
                item.media,
                episodeRef,
                item.title,
                episodeCode: code,
                episodeTitle: snapshot.hideEpisodeSpoilers ? nil : item.subjectTitle
            )
        } else {
            route = .title(item.media, item.title)
        }
        let rowLayout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))

        return NavigationLink(value: route) {
            rowLayout {
                MediaPosterView(
                    kind: item.media.kind,
                    title: item.title,
                    posterURL: item.posterURL,
                    width: 42,
                    cornerRadius: 8
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    releaseSubtitle(item, code: code, hideSpoilers: snapshot.hideEpisodeSpoilers)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    HomeCivilDatePresentation.text(for: item.date, relativeTo: snapshot.evaluatedOn, locale: locale)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.date == snapshot.evaluatedOn ? BingeeStyle.accent : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            item.date == snapshot.evaluatedOn
                                ? BingeeStyle.accent.opacity(0.14)
                                : BingeeStyle.surfaceSecondary,
                            in: Capsule()
                        )
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func episodeCode(for item: HomeRelease) -> String {
        switch (item.season, item.number) {
        case (let s?, let e?): "S\(s) E\(e)"
        case (let s?, nil): "S\(s)"
        default: ""
        }
    }

    @ViewBuilder
    private func releaseSubtitle(_ item: HomeRelease, code: String, hideSpoilers: Bool) -> some View {
        switch item.eventKind {
        case .movieRelease:
            Text("Movie release")
        case .seasonPremiere:
            if let season = item.season {
                Text("Season \(Int(season)) premiere")
            } else {
                Text("Season premiere")
            }
        case .episodeAiring:
            if !hideSpoilers, let subjectTitle = item.subjectTitle, !subjectTitle.isEmpty {
                Text(verbatim: "\(code) · \(subjectTitle)")
            } else {
                Text(verbatim: code)
            }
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
