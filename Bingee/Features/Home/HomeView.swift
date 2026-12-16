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
    let store: PersonalTrackingStore
    let credentialRepository: any CredentialRepository
    let discover: TMDBSearchService

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @Environment(\.metadataRefresh) private var coordinator
    @State private var refreshing = false
    @State private var requested = false
    @State private var calendarResult: CalendarResult?
    @State private var snapshot: HomeSnapshot?
    @State private var failed = false
    @State private var retry = 0
    @State private var all = false
    @State private var releasePages: [String: Int] = [:]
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
                    await refreshCalendar()
                }
            } else {
                StatusMessage(error: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BingeeStyle.canvas)
        .navigationTitle(L10n.appName)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: HomeRoute.releaseCenter) {
                    Label("Notification Center", systemImage: "bell")
                }
                .accessibilityIdentifier("home.bell")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Refresh calendar", systemImage: "arrow.clockwise") {
                    updateOfflineStatus()
                    if failed {
                        failed = false
                        retry += 1
                    } else {
                        requested = true
                    }
                }
                .disabled(refreshing || requested)
                .accessibilityIdentifier("home.refresh")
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
        .task(id: requested) {
            if requested {
                await refreshCalendar()
                requested = false
            }
        }
        .task {
            for await _ in credentialRepository.observeCredentialChanges() {
                updateOfflineStatus()
                calendarResult = nil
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
            action = nil
        }
    }

    private func refreshCalendar() async {
        guard !refreshing, let coordinator, let original = snapshot else { return }
        refreshing = true
        defer { refreshing = false }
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
            if refreshing {
                ProgressView("Refreshing calendar…")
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
                        requested = true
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
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("calendar.timestamp")
            }
        }
        .font(.subheadline)
    }

    private var wide: Bool { width == .regular && !type.isAccessibilitySize }

    private var errorState: some View {
        ContentUnavailableView {
            Label("Unable to load your library.", systemImage: "exclamationmark.triangle")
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
        Label("Offline mode · Local library only", systemImage: "wifi.slash")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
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
                                .lineLimit(type.isAccessibilitySize ? nil : 2)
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
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("\(progress.watched) of \(progress.total) episodes watched"))
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Label("Last watched", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(verbatim: lastCaption)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(type.isAccessibilitySize ? nil : 2)
                        }
                        .accessibilityElement(children: .combine)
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
            .accessibilityHint(Text(verbatim: "\(title) · \(nextCaption)"))
            .accessibilityIdentifier("home.mark")
            .foregroundStyle(BingeeStyle.accentForeground)
            .bingeeProminentButtonStyle()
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
        Text(count, format: .number)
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

            ForEach(HomeSnapshot.Period.allCases, id: \.self) { period in
                let allRows = value.rows(period, all: true)
                let summaryRows = value.rows(period, all: false)
                let page = releasePages[releasePageKey(period)] ?? 0
                let pageCount = max(1, (allRows.count + Self.releasePageSize - 1) / Self.releasePageSize)
                let boundedPage = min(page, pageCount - 1)
                let pageRows = allRows
                    .dropFirst(boundedPage * Self.releasePageSize)
                    .prefix(Self.releasePageSize)
                let rows = all ? pageRows : summaryRows.prefix(HomeSnapshot.summaryLimit)
                releaseGroup(
                    period == .today ? "Today" : period == .upcoming ? "Upcoming" : "Recent",
                    systemImage: period == .today ? "calendar" : period == .upcoming ? "calendar.badge.clock" : "clock",
                    rows: rows,
                    total: allRows.count,
                    page: boundedPage,
                    pageCount: pageCount,
                    period: period,
                    snapshot: value
                )
            }
        }
    }

    private static let releasePageSize = 20

    private func releasePageKey(_ period: HomeSnapshot.Period) -> String {
        switch period {
        case .today: "today"
        case .upcoming: "upcoming"
        case .recent: "recent"
        }
    }

    private func setReleasePage(_ page: Int, for period: HomeSnapshot.Period) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            releasePages[releasePageKey(period)] = max(0, page)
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
                                .foregroundStyle(.secondary)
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
                                .foregroundStyle(.secondary)
                                .accessibilityLabel(Text("Page \(page + 1) of \(pageCount)"))
                            Spacer(minLength: 0)
                            releasePagerButton("Next", systemImage: "chevron.right", disabled: page + 1 >= pageCount) {
                                setReleasePage(page + 1, for: period)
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
                    await refreshCalendar()
                }
            } else {
                StatusMessage(error: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BingeeStyle.canvas)
        .navigationTitle(L10n.appName)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Refresh calendar", systemImage: "arrow.clockwise") {
                    updateOfflineStatus()
                    if failed {
                        failed = false
                        retry += 1
                    } else {
                        requested = true
                    }
                }
                .disabled(refreshing || requested)
                .accessibilityIdentifier("home.refresh")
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
                        .foregroundStyle(.secondary)
                        .lineLimit(type.isAccessibilitySize ? nil : 2)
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

extension CalendarResult {
    var message: LocalizedStringKey {
        switch outcome {
        case .success: "Calendar updated"
        case .partial: "Calendar partially updated. Some data may be out of date."
        case .failure: "Couldn’t update the calendar. Saved releases are still available."
        case .empty: "Add a title to your library or favorites to refresh the calendar."
        case .missingCredentials: "Connect TMDB to refresh your calendar."
        case .skipped: "Calendar refresh already in progress."
        case .cancelled, .obsolete: "Calendar refresh interrupted."
        }
    }
}
