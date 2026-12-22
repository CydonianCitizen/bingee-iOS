import Foundation
import SwiftUI

enum HomeRoute: Hashable {
    case title(MediaReference, String, MediaItem.PortableMetadata? = nil, ExactText? = nil)
    case episode(MediaReference, EpisodeReference, String, episodeCode: String, episodeTitle: String?)

    case releaseCenter
    case release(HomeRelease, generation: Int64, center: Bool)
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
    @Environment(\.palette) private var palette
    let store: PersonalTrackingStore
    let credentialRepository: any CredentialRepository
    let discover: TMDBSearchService
    let openBackup: () -> Void

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @Environment(\.metadataRefresh) private var coordinator
    @State private var calendarTask: Task<Void, Never>?
    @State private var calendarResult: CalendarResult?
    @State private var snapshot: HomeSnapshot?
    @State private var failed = false
    @State private var retry = 0
    @State private var all = false
    @State private var releasePages: [HomeSnapshot.Period: Int] = [:]
    @State private var isOfflineMode = false
    @State private var action: Action?
    @State private var undo: EpisodeMarkUndoToken?
    @State private var message: LocalizedStringKey?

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
                            if snapshot.watching.entries.isEmpty {
                                NavigationLink {
                                    PrivacyAndCredentialsView(credentialRepository: credentialRepository)
                                } label: {
                                    Label("Manage TMDB credentials", systemImage: "key")
                                }
                                Button(action: openBackup) {
                                    Label("Restore from backup…", systemImage: "doc.badge.arrow.up")
                                }
                                .accessibilityIdentifier("home.restore")
                            }
                        }
                        calendarStatus(snapshot)
                        shelf(snapshot)
                        releases(snapshot)
                        DiscoverView(service: discover, store: store, credentials: credentialRepository,
                                     language: snapshot.language)
                            .id(snapshot.restoreGeneration)
                    }
                    .padding(BingeeStyle.gap)
                    .padding(.bottom, message == nil ? 12 : 84)
                    .frame(maxWidth: 1120)
                    .frame(maxWidth: .infinity)
                }
                .refreshable {
                    await requestCalendarRefresh().value
                }
            } else {
                StatusMessage(error: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
        .navigationTitle(L10n.appName)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: HomeRoute.releaseCenter) {
                    Label("Notification Center", systemImage: "bell")
                }
                .accessibilityIdentifier("home.bell")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let message {
                TrackingFeedbackToast(
                    message: message,
                    undoAction: undo.map { token in
                        { action = .revert(token) }
                    },
                    dismissAction: clearFeedback,
                    isBusy: action != nil,
                    accessibilityPrefix: "home"
                )
            }
        }
        .task {
            for await _ in credentialRepository.observeCredentialChanges() {
                updateOfflineStatus()
                calendarResult = nil
            }
        }
        .task(id: HomeRequest(retry: retry, pages: releasePages)) {
            updateOfflineStatus()
            do {
                for try await value in store.observeHome(request: .page(releasePages)) {
                    guard !Task.isCancelled else { return }
                    if let previous = snapshot, previous.restoreGeneration != value.restoreGeneration {
                        action = nil
                        all = false
                        releasePages = [:]
                        clearFeedback()
                    }
                    if snapshot?.restoreGeneration != value.restoreGeneration || snapshot?.language != value.language {
                        calendarResult = nil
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
            calendarTask?.cancel()
            action = nil
        }
    }

    // A Home projection update can cancel SwiftUI’s pull task. Keep one operation
    // alive until completion or disappearance and let each pull await it.
    @discardableResult
    private func requestCalendarRefresh() -> Task<Void, Never> {
        if let calendarTask { return calendarTask }
        let task = Task {
            defer { calendarTask = nil }
            await refreshCalendar()
        }
        calendarTask = task
        return task
    }

    private func refreshCalendar() async {
        guard !Task.isCancelled, let coordinator, let original = snapshot else { return }
        let revision = credentialRepository.credentialRevision
        calendarResult = nil
        updateOfflineStatus()
        store.refreshProjections()
        let result = await coordinator.refreshCalendar()
        guard !Task.isCancelled, original.restoreGeneration == snapshot?.restoreGeneration,
              original.language == snapshot?.language, revision == credentialRepository.credentialRevision,
              result.outcome != .cancelled, result.outcome != .obsolete else { return }
        calendarResult = result
    }

    private func calendarStatus(_ snapshot: HomeSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if calendarTask != nil {
                Text("Refreshing calendar…")
                    .accessibilityIdentifier("calendar.progress")
            } else if let result = calendarResult {
                Text(result.message)
                    .accessibilityIdentifier("calendar." + result.outcome.rawValue)
                if result.needsCredentials {
                    NavigationLink {
                        PrivacyAndCredentialsView(credentialRepository: credentialRepository)
                    } label: {
                        Text("Privacy & Credentials")
                            .secondaryActionTarget()
                    }
                }
                if result.outcome == .failure || result.outcome == .partial {
                    Button {
                        requestCalendarRefresh()
                    } label: {
                        Text("Retry")
                            .secondaryActionTarget()
                    }
                        .accessibilityIdentifier("calendar.retry")
                }
            }
            if let instant = snapshot.lastCalendarSuccess {
                let date = Date(timeIntervalSince1970: Double(instant.epochSeconds))
                (Text("Calendar last updated") + Text(verbatim: " ") +
                    Text(date, format: .dateTime.day().month().year().hour().minute()))
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("calendar.timestamp")
            }
        }
        .font(.subheadline)
    }

    private var wide: Bool { width == .regular && !type.isAccessibilitySize }

    private var errorState: some View {
        ContentUnavailableView {
            Label("Unable to load your collection.", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Check your local storage and try again.")
        } actions: {
            Button {
                failed = false
                retry += 1
            } label: {
                Text("Retry")
                    .secondaryActionTarget()
            }
            .bingeeProminentButtonStyle()
            .tint(BingeeStyle.accent)
            .foregroundStyle(BingeeStyle.accentForeground)
            .accessibilityIdentifier("home.retry")
        }
        .padding()
    }

    private var offlineBadge: some View {
        Label("Offline mode · Local collection only", systemImage: "wifi.slash")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .bingeeCardSurface(cornerRadius: 14)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.offline_badge")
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
                    setFeedback("Your collection changed. Check the next episode.")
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
                    .accessibilityAction(named: Text("Refresh calendar")) {
                        requestCalendarRefresh()
                    }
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
                        .foregroundStyle(.primary)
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
        if type.isAccessibilitySize { return min(containerLength, 560) }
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
        return VStack(alignment: .leading, spacing: 14) {
            NavigationLink(value: HomeRoute.title(entry.seriesReference, title)) {
                HStack(alignment: .top, spacing: 14) {
                    if !type.isAccessibilitySize {
                        MediaPosterView(
                            kind: .tvSeries,
                            title: title,
                            posterURL: entry.posterURL,
                            width: wide ? 80 : 72,
                            cornerRadius: 12
                        )
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 6) {
                            Text(verbatim: title)
                                .font(.title3.bold())
                                .foregroundStyle(.primary)
                                .lineLimit(type.isAccessibilitySize ? nil : 2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.top, 4)
                        }

                        if let progress = entry.progressFraction {
                            HStack(spacing: 8) {
                                ProgressView(value: progress.ratio)
                                    .tint(BingeeStyle.accent)
                                Text(verbatim: "\(progress.watched) / \(progress.total)")
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.primary)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("\(progress.watched) of \(progress.total) episodes watched"))
                        }

                        if !type.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Last watched", systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(verbatim: lastCaption)
                                    .font(.footnote)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Opens series details"))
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
                            .lineLimit(type.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)
                        if hideSpoilers {
                            Text("Episode title hidden")
                                .font(.caption)
                                .foregroundStyle(.primary)
                        } else if let airDate = next.airDate {
                            HomeCivilDatePresentation.text(for: airDate, relativeTo: today, locale: locale)
                                .font(.caption)
                                .foregroundStyle(.primary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .background(palette.surfaceSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Opens episode details"))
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
            .accessibilityLabel(Text("Mark as watched") + Text(verbatim: " · \(title) · \(nextCaption)"))
            .accessibilityIdentifier("home.mark")
            .foregroundStyle(BingeeStyle.accentForeground)
            .bingeeProminentButtonStyle()
            .tint(BingeeStyle.accent)
            .controlSize(.large)
            .disabled(action != nil)
            if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last watched").font(.caption.weight(.medium))
                    Text(verbatim: lastCaption).font(.footnote)
                }
                .accessibilityElement(children: .combine)
            }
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
        Text(count, format: .number)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(palette.surfaceSecondary, in: Capsule())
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
            let header = type.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            header {
                heading("Releases")
                if !type.isAccessibilitySize { Spacer(minLength: 8) }
                Text("Local schedule")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            Picker("Releases", selection: modeBinding) {
                Text("Summary").tag(false)
                Text("All").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("home.releases.mode")

            ForEach(HomeSnapshot.Period.allCases, id: \.self) { period in
                let allRows = value.rows(period, all: true)
                let summaryRows = value.rows(period, all: false)
                let total = value.counts[period] ?? 0
                let pageCount = max(1, (total + HomeSnapshot.pageSize - 1) / HomeSnapshot.pageSize)
                let boundedPage = value.pages[period] ?? 0
                let rows = (all ? allRows : summaryRows)[...]
                releaseGroup(
                    period == .today ? "Today" : period == .upcoming ? "Upcoming" : "Recent",
                    systemImage: period == .today ? "calendar" : period == .upcoming ? "calendar.badge.clock" : "clock",
                    rows: rows,
                    total: total,
                    page: boundedPage,
                    pageCount: pageCount,
                    period: period,
                    snapshot: value
                )
            }
        }
    }

    private struct HomeRequest: Equatable {
        let retry: Int
        let pages: [HomeSnapshot.Period: Int]
    }

    private func setReleasePage(_ page: Int, for period: HomeSnapshot.Period) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            releasePages[period] = max(0, page)
        }
    }

    private func releaseGroup(
        _ title: LocalizedStringKey,
        systemImage: String,
        rows: ArraySlice<HomeRelease>,
        total: Int,
        page: Int,
        pageCount: Int,
        period: HomeSnapshot.Period,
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

            if total == 0 {
                Text("No releases in this period.")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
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
                            releasePages = [:]
                        }
                    } label: {
                        HStack {
                            Text("Show all (\(total))")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                        }
                        .secondaryActionTarget()
                    }
                    .buttonStyle(.borderless)
                }
                if all && pageCount > 1 {
                    if type.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) {
                            releasePagerButton("Previous", systemImage: "chevron.left", disabled: page == 0) {
                                setReleasePage(page - 1, for: period)
                            }
                            Text("Page \(page + 1) of \(pageCount)")
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .accessibilityLabel(Text("Page \(page + 1) of \(pageCount)"))
                            releasePagerButton("Next", systemImage: "chevron.right", disabled: page + 1 >= pageCount) {
                                setReleasePage(page + 1, for: period)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(spacing: 8) {
                            releasePagerButton("Previous", systemImage: "chevron.left", disabled: page == 0) {
                                setReleasePage(page - 1, for: period)
                            }
                            Spacer(minLength: 0)
                            Text("Page \(page + 1) of \(pageCount)")
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .accessibilityLabel(Text("Page \(page + 1) of \(pageCount)"))
                            Spacer(minLength: 0)
                            releasePagerButton("Next", systemImage: "chevron.right", disabled: page + 1 >= pageCount) {
                                setReleasePage(page + 1, for: period)
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bingeeCardSurface(cornerRadius: 20)
    }

    private func releasePagerButton(
        _ title: LocalizedStringKey,
        systemImage: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .secondaryActionTarget()
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
    }

    private func releaseRow(_ item: HomeRelease, snapshot: HomeSnapshot) -> some View {
        let code = episodeCode(for: item)
        let route = HomeRoute.release(item, generation: snapshot.restoreGeneration, center: false)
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
                        .lineLimit(type.isAccessibilitySize ? nil : 2)
                        .multilineTextAlignment(.leading)
                    releaseSubtitle(item, code: code, hideSpoilers: snapshot.hideEpisodeSpoilers)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(type.isAccessibilitySize ? nil : 2)
                }

                HStack(spacing: 6) {
                    HomeCivilDatePresentation.text(for: item.date, relativeTo: snapshot.evaluatedOn, locale: locale)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.date == snapshot.evaluatedOn ? BingeeStyle.accent : .primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            item.date == snapshot.evaluatedOn
                                ? BingeeStyle.accent.opacity(0.14)
                                : palette.surfaceSecondary,
                            in: Capsule()
                        )
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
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

extension CalendarResult {
    var message: LocalizedStringKey {
        switch outcome {
        case .success: "Calendar updated"
        case .partial: "Calendar partially updated. Some data may be out of date."
        case .failure: "Couldn’t update the calendar. Saved releases are still available."
        case .empty: "Add a title to your collection or favorites to refresh the calendar."
        case .missingCredentials: "Connect TMDB to refresh your calendar."
        case .skipped: "Calendar refresh already in progress."
        case .cancelled, .obsolete: "Calendar refresh interrupted."
        }
    }
}
