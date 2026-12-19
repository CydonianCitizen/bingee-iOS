import Foundation
import SwiftUI

/// Native offline Episode Details screen (M3.07).
/// Reuses locally stored episode metadata and viewing progress with zero remote fetches.
/// Enforces `EpisodeSpoilerPolicy` across visible UI, still placeholders, and VoiceOver semantics,
/// and uses compare-and-update (`editEpisodeWatchedDate`) for viewing-date edits.
struct EpisodeDetailsView: View {
    @Environment(\.palette) private var palette
    let seriesReference: MediaReference
    let episodeReference: EpisodeReference
    let fallbackCode: String
    let store: PersonalTrackingStore

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var loadState: LoadState = .loading
    @State private var retryCount = 0
    @State private var isMutating = false
    @State private var feedbackMessage: LocalizedStringKey?
    @State private var undoToken: EpisodeMarkUndoToken?
    @State private var isShowingDateEditor = false
    @State private var isConfirmingMarkPrevious = false

    private enum LoadState: Equatable {
        case loading
        case loaded(EpisodeDetailsSnapshot)
        case missing
        case failed
    }

    private var currentSnapshot: EpisodeDetailsSnapshot? {
        if case .loaded(let snapshot) = loadState { return snapshot }
        return nil
    }

    private var navigationCodeTitle: String {
        guard let episode = currentSnapshot?.episode else { return fallbackCode }
        return EpisodeSpoilerPolicy.episodeCode(
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber
        )
    }

    var body: some View {
        Group {
            switch loadState {
            case .loading:
                StatusMessage(error: nil)
            case .failed:
                errorView
            case .missing:
                missingView
            case .loaded(let snapshot):
                content(snapshot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
        .navigationTitle(navigationCodeTitle)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let feedbackMessage {
                TrackingFeedbackToast(
                    message: feedbackMessage,
                    undoAction: undoToken.map { token in
                        { performUndo(token) }
                    },
                    dismissAction: clearFeedback,
                    isBusy: isMutating,
                    accessibilityPrefix: "episode_details"
                )
            }
        }
        .sheet(isPresented: $isShowingDateEditor) {
            if let snapshot = currentSnapshot, let viewing = snapshot.episode.viewing {
                let initialDate = viewing.watchedAt.civilDate(in: store.timeZone()) ?? snapshot.evaluatedOn
                CivilDateEditorSheet(
                    mode: .episodeViewing(airDate: snapshot.episode.airDate),
                    today: snapshot.evaluatedOn,
                    initialDate: initialDate,
                    onSaveSelection: { chosen in
                        await saveEpisodeViewingDate(chosen, expectedWatchedAt: viewing.watchedAt, snapshot: snapshot)
                    }
                )
            }
        }
        .confirmationDialog(
            markPreviousDialogTitle,
            isPresented: $isConfirmingMarkPrevious,
            titleVisibility: .visible
        ) {
            if let snapshot = currentSnapshot {
                Button("Mark previous watched") {
                    performMarkPrevious(snapshot)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let snapshot = currentSnapshot {
                let code = EpisodeSpoilerPolicy.episodeCode(
                    seasonNumber: snapshot.episode.seasonNumber,
                    episodeNumber: snapshot.episode.episodeNumber
                )
                Text("Marks \(snapshot.previousEligibleRegularCount) earlier aired regular episodes before \(code) as watched. Specials and \(code) itself are not changed.")
            }
        }
        .task(id: retryCount) {
            do {
                for try await value in store.observeEpisodeDetails(
                    series: seriesReference,
                    episode: episodeReference
                ) {
                    guard !Task.isCancelled else { return }
                    if let next = value {
                        if case .loaded(let previous) = loadState,
                           previous.restoreGeneration != next.restoreGeneration
                        {
                            isShowingDateEditor = false
                            isConfirmingMarkPrevious = false
                            clearFeedback()
                        }
                        if case .loaded(let existing) = loadState, existing == next {
                            continue
                        }
                        loadState = .loaded(next)
                    } else {
                        isShowingDateEditor = false
                        isConfirmingMarkPrevious = false
                        loadState = .missing
                    }
                }
            } catch {
                if !Task.isCancelled {
                    loadState = .failed
                    clearFeedback()
                }
            }
        }
    }

    private var markPreviousDialogTitle: LocalizedStringKey {
        let count = currentSnapshot?.previousEligibleRegularCount ?? 0
        return "Mark \(count) previous episodes as watched?"
    }

    private func content(_ snapshot: EpisodeDetailsSnapshot) -> some View {
        let episode = snapshot.episode
        let code = EpisodeSpoilerPolicy.episodeCode(
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber
        )
        let hideSpoilers = EpisodeSpoilerPolicy.shouldHideDetails(
            hideEpisodeSpoilers: snapshot.hideEpisodeSpoilers,
            isWatched: episode.isWatched
        )
        let visibleTitle = EpisodeSpoilerPolicy.visibleTitle(
            rawTitle: episode.title,
            hideEpisodeSpoilers: snapshot.hideEpisodeSpoilers,
            isWatched: episode.isWatched
        )
        let visibleOverview = EpisodeSpoilerPolicy.visibleOverview(
            rawOverview: episode.overview,
            hideEpisodeSpoilers: snapshot.hideEpisodeSpoilers,
            isWatched: episode.isWatched
        )

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerCard(
                    snapshot: snapshot,
                    code: code,
                    hideSpoilers: hideSpoilers,
                    visibleTitle: visibleTitle
                )
                trackingCard(snapshot: snapshot, code: code)
                overviewCard(
                    hasRawOverview: episode.overview?.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
                    hideSpoilers: hideSpoilers,
                    visibleOverview: visibleOverview
                )
            }
            .padding(BingeeStyle.gap)
            .padding(.bottom, feedbackMessage == nil ? 16 : 88)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .refreshable {
            store.refreshProjections()
        }
    }

    private func headerCard(
        snapshot: EpisodeDetailsSnapshot,
        code: String,
        hideSpoilers: Bool,
        visibleTitle: String?
    ) -> some View {
        let episode = snapshot.episode
        let wide = horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
        let airDateText = episode.airDate.map {
            CivilDatePickerBridge.formattedDate($0, style: .abbreviated, locale: locale)
        }

        return VStack(alignment: .leading, spacing: 14) {
            EpisodeStillPlaceholderView(
                stillURL: episode.stillURL,
                isSpoilerHidden: EpisodeSpoilerPolicy.shouldHideStill(
                    hideEpisodeSpoilers: snapshot.hideEpisodeSpoilers,
                    isWatched: episode.isWatched
                ),
                cornerRadius: 16
            )
            .frame(maxWidth: wide ? 560 : .infinity)

            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: snapshot.seriesTitle.string)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Text(verbatim: code)
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(BingeeStyle.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(BingeeStyle.accent.opacity(0.15), in: Capsule())

                    if episode.isSpecial {
                        Text("Special")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(palette.surfaceSecondary, in: Capsule())
                    }

                    if episode.isFuture {
                        Text("Upcoming")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(palette.surfaceSecondary, in: Capsule())
                    }
                }

                if let visibleTitle {
                    Text(verbatim: visibleTitle)
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("episode_details.title")
                } else if hideSpoilers {
                    Text("Episode title hidden to avoid spoilers")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("episode_details.spoiler_hidden_title")
                } else {
                    Text(verbatim: code)
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                }

                if airDateText != nil || episode.runtime != nil {
                    WrappingChipLayout(horizontalSpacing: 14, verticalSpacing: 6) {
                        if let airDateText {
                            Label {
                                Text(verbatim: airDateText)
                            } icon: {
                                Image(systemName: "calendar")
                            }
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                        }
                        if let runtime = episode.runtime {
                            Label {
                                Text(verbatim: CivilDatePickerBridge.formattedRuntime(runtime, locale: locale))
                            } icon: {
                                Image(systemName: "clock")
                            }
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                        }
                    }
                }

                if episode.isSpecial {
                    Text("Special episodes are tracked independently and do not affect series completion.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bingeeCardSurface(cornerRadius: 22)
    }

    private func trackingCard(snapshot: EpisodeDetailsSnapshot, code: String) -> some View {
        let episode = snapshot.episode
        let canToggle = (!episode.isFuture || episode.isWatched) && !isMutating

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Tracking", systemImage: episode.isWatched ? "checkmark.circle.fill" : "play.tv")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(episode.isWatched ? LocalizedStringKey("status.watched") : (episode.isFuture ? "Upcoming" : "Not watched"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(episode.isWatched ? BingeeStyle.accent : .secondary)
            }

            if episode.isWatched {
                Button {
                    performUnmark(snapshot)
                } label: {
                    Label("Mark as unwatched", systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .bingeeSecondaryButtonStyle()
                .tint(BingeeStyle.accent)
                .controlSize(.large)
                .disabled(!canToggle)
                .accessibilityHint(Text(verbatim: code))
                .accessibilityIdentifier("episode_details.toggle_watched")
            } else {
                Button {
                    performMark(snapshot)
                } label: {
                    Label("Mark as watched", systemImage: "checkmark.circle")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .bingeeProminentButtonStyle()
                .tint(BingeeStyle.accent)
                .foregroundStyle(BingeeStyle.accentForeground)
                .controlSize(.large)
                .disabled(!canToggle)
                .accessibilityHint(Text(verbatim: code))
                .accessibilityIdentifier("episode_details.toggle_watched")
            }

            if episode.isFuture && !episode.isWatched {
                Text("Upcoming episodes cannot be marked as watched until their air date.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("episode_details.future_notice")
            }

            if let viewing = episode.viewing {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    if let watchedDay = viewing.watchedAt.civilDate(in: store.timeZone()) {
                        let formatted = CivilDatePickerBridge.formattedDate(watchedDay, style: .abbreviated, locale: locale)
                        Label("Watched on \(formatted)", systemImage: "calendar")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("episode_details.watched_date")
                    }

                    Button {
                        isShowingDateEditor = true
                    } label: {
                        Label("Edit viewing date", systemImage: "calendar.badge.clock")
                            .font(.subheadline.weight(.medium))
                    }
                    .bingeeSecondaryButtonStyle()
                    .tint(BingeeStyle.accent)
                    .disabled(isMutating)
                    .accessibilityIdentifier("episode_details.edit_date")
                }
            }

            if snapshot.previousEligibleRegularCount > 0 {
                Divider()
                Button {
                    isConfirmingMarkPrevious = true
                } label: {
                    Label(
                        "Mark previous episodes watched (\(snapshot.previousEligibleRegularCount))",
                        systemImage: "checkmark.circle.badge.plus"
                    )
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                }
                .bingeeSecondaryButtonStyle()
                .tint(BingeeStyle.accent)
                .disabled(isMutating)
                .accessibilityIdentifier("episode_details.mark_previous")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bingeeCardSurface(cornerRadius: 20)
    }

    @ViewBuilder
    private func overviewCard(
        hasRawOverview: Bool,
        hideSpoilers: Bool,
        visibleOverview: String?
    ) -> some View {
        if hideSpoilers {
            VStack(alignment: .leading, spacing: 8) {
                Text("Overview")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Label("Overview hidden to avoid spoilers.", systemImage: "eye.slash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("episode_details.spoiler_hidden_overview")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bingeeCardSurface(cornerRadius: 20)
        } else if let visibleOverview {
            VStack(alignment: .leading, spacing: 8) {
                Text("Overview")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: visibleOverview)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("episode_details.overview")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bingeeCardSurface(cornerRadius: 20)
        } else if !hasRawOverview {
            EmptyView()
        }
    }

    private var missingView: some View {
        ContentUnavailableView {
            Label("Episode unavailable offline", systemImage: "play.rectangle")
        } description: {
            Text("This episode is not currently stored in your local collection.")
        }
        .padding()
    }

    private var errorView: some View {
        ContentUnavailableView {
            Label("Unable to load episode.", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Check your local storage and try again.")
        } actions: {
            Button("Retry") {
                loadState = .loading
                retryCount += 1
            }
            .bingeeProminentButtonStyle()
            .tint(BingeeStyle.accent)
            .foregroundStyle(BingeeStyle.accentForeground)
            .accessibilityIdentifier("episode_details.retry")
        }
        .padding()
    }

    // MARK: - Mutations

    private func performMark(_ snapshot: EpisodeDetailsSnapshot) {
        Task {
            guard !isMutating else { return }
            isMutating = true
            defer { isMutating = false }
            do {
                let result = try await store.markEpisodeWatched(
                    reference: snapshot.episode.reference,
                    expecting: snapshot.writeFence
                )
                await refreshSnapshotImmediately()
                if result.didInsert {
                    setFeedback("Episode marked as watched", undo: result.undoToken)
                } else {
                    setFeedback("Episode already marked as watched")
                }
            } catch {
                if !Task.isCancelled {
                    await refreshSnapshotImmediately()
                    setFeedback(PersonalTrackingErrorPresentation.message(for: error))
                }
            }
        }
    }

    private func performUnmark(_ snapshot: EpisodeDetailsSnapshot) {
        Task {
            guard !isMutating else { return }
            isMutating = true
            defer { isMutating = false }
            do {
                _ = try await store.markEpisodeUnwatched(
                    reference: snapshot.episode.reference,
                    expecting: snapshot.writeFence
                )
                await refreshSnapshotImmediately()
                setFeedback("Episode marked as unwatched")
            } catch {
                if !Task.isCancelled {
                    await refreshSnapshotImmediately()
                    setFeedback(PersonalTrackingErrorPresentation.message(for: error))
                }
            }
        }
    }

    private func performMarkPrevious(_ snapshot: EpisodeDetailsSnapshot) {
        Task {
            guard !isMutating else { return }
            isMutating = true
            defer { isMutating = false }
            do {
                let result = try await store.markPreviousEpisodesWatched(
                    before: snapshot.episode.reference,
                    expecting: snapshot.writeFence
                )
                await refreshSnapshotImmediately()
                setFeedback(result.markedCount > 0 ? "Previous episodes marked as watched" : "No earlier eligible episodes")
            } catch {
                if !Task.isCancelled {
                    await refreshSnapshotImmediately()
                    setFeedback(PersonalTrackingErrorPresentation.message(for: error))
                }
            }
        }
    }

    private func performUndo(_ token: EpisodeMarkUndoToken) {
        Task {
            guard !isMutating else { return }
            isMutating = true
            defer { isMutating = false }
            do {
                let outcome = try await store.undoEpisodeMark(token)
                await refreshSnapshotImmediately()
                if case .undone = outcome {
                    setFeedback("Mark undone")
                } else {
                    setFeedback("Unable to undo. Your progress changed.")
                }
            } catch {
                if !Task.isCancelled {
                    setFeedback(PersonalTrackingErrorPresentation.message(for: error))
                }
            }
        }
    }

    private func saveEpisodeViewingDate(
        _ targetDate: CivilDate,
        expectedWatchedAt: PortableInstant,
        snapshot: EpisodeDetailsSnapshot
    ) async -> LocalizedStringKey? {
        do {
            _ = try await store.editEpisodeWatchedDate(
                for: snapshot.episode.reference,
                expectedWatchedAt: expectedWatchedAt,
                to: targetDate,
                expecting: snapshot.writeFence
            )
            await refreshSnapshotImmediately()
            setFeedback("Viewing date saved")
            return nil
        } catch {
            await refreshSnapshotImmediately()
            return PersonalTrackingErrorPresentation.message(for: error)
        }
    }

    private func refreshSnapshotImmediately() async {
        if let fresh = try? await store.episodeDetailsSnapshot(
            series: seriesReference,
            episode: episodeReference
        ) {
            loadState = .loaded(fresh)
        }
    }

    private func setFeedback(_ message: LocalizedStringKey, undo: EpisodeMarkUndoToken? = nil) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            undoToken = undo
            feedbackMessage = message
        }
    }

    private func clearFeedback() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            feedbackMessage = nil
            undoToken = nil
        }
    }
}
