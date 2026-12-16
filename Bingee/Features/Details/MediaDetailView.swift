import Foundation
import SwiftUI

/// Native offline-first Movie & Series Details screen (M3.06 & M3.07).
/// Observes one coherent GRDB snapshot (`MediaDetailsSnapshot`) and delegates all mutations
/// to `PersonalTrackingStore` with explicit `(restoreGeneration, mutationRevision)` fencing.
struct MediaDetailsView<EpisodeRoute: Hashable>: View {
    let reference: MediaReference
    let fallbackTitle: String
    let store: PersonalTrackingStore
    var initialMetadata: MediaItem.PortableMetadata? = nil
    var initialBackdrop: ExactText? = nil
    let makeEpisodeRoute: (MediaReference, EpisodeReference, String, String, String?) -> EpisodeRoute

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.metadataRefresh) private var metadataRefresh

    @State private var loadState: LoadState = .loading
    @State private var retryCount = 0
    @State private var refresh = RefreshPresentation()
    @State private var expandedSeasons: Set<SeasonNumber> = []
    @State private var displayedEpisodeCounts: [SeasonNumber: Int] = [:]
    @State private var isMutating = false
    @State private var feedbackMessage: LocalizedStringKey?
    @State private var undoToken: EpisodeMarkUndoToken?

    @State private var isShowingRatingSheet = false
    @State private var activeDateSheet: DateSheetKind?
    @State private var pendingDialog: ConfirmationDialogKind?

    private var initialEpisodePageSize: Int { 30 }

    private enum LoadState: Equatable {
        case loading
        case loaded(MediaDetailsSnapshot)
        case preview(MediaItem.PortableMetadata)
        case missing
        case failed
    }

    private enum DateSheetKind: Identifiable {
        case movieViewing
        case seriesCompletion

        var id: String {
            switch self {
            case .movieViewing: "movieViewing"
            case .seriesCompletion: "seriesCompletion"
            }
        }
    }

    private enum ConfirmationDialogKind: Identifiable {
        case removeFromLibrary
        case abandonSeries
        case markSeasonWatched(MediaDetailsSeason)
        case markSeasonUnwatched(MediaDetailsSeason)
        case markPreviousEpisodes(target: MediaDetailsEpisode, count: Int)

        var id: String {
            switch self {
            case .removeFromLibrary: "removeFromLibrary"
            case .abandonSeries: "abandonSeries"
            case .markSeasonWatched(let season): "markSeasonWatched.\(season.reference.identifier.canonical.string)"
            case .markSeasonUnwatched(let season): "markSeasonUnwatched.\(season.reference.identifier.canonical.string)"
            case .markPreviousEpisodes(let target, _): "markPrevious.\(target.reference.identifier.canonical.string)"
            }
        }
    }

    private var wideLayout: Bool {
        horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
    }

    private var currentSnapshot: MediaDetailsSnapshot? {
        if case .loaded(let snapshot) = loadState { return snapshot }
        return nil
    }

    private var previewMetadata: MediaItem.PortableMetadata? {
        if case .preview(let metadata) = loadState { return metadata }
        return nil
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
            case .preview(let metadata):
                previewContent(metadata)
            case .loaded(let snapshot):
                content(snapshot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BingeeStyle.canvas)
        .navigationTitle(currentSnapshot?.metadata.title.string ?? previewMetadata?.title.string ?? fallbackTitle)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(RefreshTask(reference: reference, state: $refresh))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if refresh.loading {
                    ProgressView()
                } else {
                    Button { refresh.request(force: true) } label: {
                        Label("Refresh details", systemImage: "arrow.clockwise").secondaryActionTarget()
                    }
                        .accessibilityIdentifier("metadata.refresh")
                }
            }
            if let snapshot = currentSnapshot {
                ToolbarItem(placement: .topBarTrailing) {
                    toolbarActionsMenu(snapshot)
                }
            } else if let metadata = previewMetadata {
                ToolbarItem(placement: .topBarTrailing) {
                    previewToolbarActionsMenu(metadata)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let feedbackMessage {
                TrackingFeedbackToast(
                    message: feedbackMessage,
                    undoAction: undoToken.map { token in
                        { performUndo(token) }
                    },
                    dismissAction: clearFeedback,
                    isBusy: isMutating,
                    accessibilityPrefix: "details"
                )
            }
        }
        .sheet(isPresented: $isShowingRatingSheet) {
            if let snapshot = currentSnapshot {
                RatingPickerSheet(
                    title: snapshot.metadata.title.string,
                    currentRating: snapshot.facts.rating?.value,
                    onSave: { value in
                        await saveRating(value, snapshot: snapshot)
                    },
                    onRemove: {
                        await removeRating(snapshot: snapshot)
                    }
                )
            } else if let metadata = previewMetadata {
                RatingPickerSheet(
                    title: metadata.title.string,
                    currentRating: nil,
                    onSave: { value in
                        await saveRating(value, previewMetadata: metadata)
                    },
                    onRemove: { nil }
                )
            }
        }
        .sheet(item: $activeDateSheet) { sheetKind in
            if let snapshot = currentSnapshot {
                dateEditorSheet(for: sheetKind, snapshot: snapshot)
            }
        }
        .confirmationDialog(
            dialogTitle,
            isPresented: Binding(
                get: { pendingDialog != nil },
                set: { if !$0 { pendingDialog = nil } }
            ),
            titleVisibility: .visible
        ) {
            dialogActions
        } message: {
            dialogMessage
        }
        .task(id: retryCount) {
            do {
                for try await value in store.observeMediaDetails(for: reference) {
                    guard !Task.isCancelled else { return }
                    if let next = value {
                        if case .loaded(let previous) = loadState,
                           previous.restoreGeneration != next.restoreGeneration
                        {
                            expandedSeasons.removeAll()
                            displayedEpisodeCounts.removeAll()
                            pendingDialog = nil
                            activeDateSheet = nil
                            isShowingRatingSheet = false
                            clearFeedback()
                        }
                        if case .loaded(let existing) = loadState, existing == next {
                            continue
                        }
                        loadState = .loaded(next)
                    } else {
                        expandedSeasons.removeAll()
                        if let initialMetadata {
                            loadState = .preview(initialMetadata)
                        } else {
                            loadState = .missing
                        }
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

    // MARK: - Main Content

    private func content(_ snapshot: MediaDetailsSnapshot) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroCard(snapshot)
                    RefreshFailure(state: $refresh)
                    personalActionsSection(snapshot)

                    if snapshot.kind == .movie {
                        movieTrackingCard(snapshot)
                    } else {
                        seriesTrackingCard(snapshot, scrollProxy: proxy)
                    }

                    if !snapshot.metadata.genres.isEmpty {
                        genresSection(snapshot.metadata.genres)
                    }

                    if let overview = snapshot.metadata.overview,
                       !overview.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    {
                        overviewSection(overview.string)
                    }

                    if snapshot.kind == .tvSeries {
                        seasonsSection(snapshot)
                    }
                }
                .padding(BingeeStyle.gap)
                .padding(.bottom, feedbackMessage == nil ? 16 : 88)
                .frame(maxWidth: 1040)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                store.refreshProjections()
                await performMetadataRefresh(
                    metadataRefresh,
                    reference: reference,
                    state: $refresh,
                    force: true
                )
            }
        }
    }

    // MARK: - Adaptive Hero

    private func heroCard(_ snapshot: MediaDetailsSnapshot) -> some View {
        let metadata = snapshot.metadata
        let headerLayout = wideLayout
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        let posterWidth: CGFloat = wideLayout ? 132 : (dynamicTypeSize.isAccessibilitySize ? 96 : 112)

        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(
                    colors: [
                        BingeeStyle.accent.opacity(0.22),
                        BingeeStyle.surfaceSecondary,
                        BingeeStyle.surface
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .frame(height: (snapshot.backdropURL ?? initialBackdrop) == nil ? (wideLayout ? 92 : 68) : (wideLayout ? 280 : 180))
                .overlay { ArtworkLayer(source: (snapshot.backdropURL ?? initialBackdrop), size: .w780) }
                .accessibilityHidden(true)
            }

            headerLayout {
                MediaPosterView(
                    kind: snapshot.kind,
                    title: metadata.title.string,
                    posterURL: metadata.posterURL,
                    artworkSize: .w500,
                    width: posterWidth,
                    cornerRadius: 14
                )

                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: metadata.title.string)
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .accessibilityAddTraits(.isHeader)

                    if let originalTitle = metadata.originalTitle,
                       !originalTitle.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       originalTitle != metadata.title
                    {
                        Text(verbatim: originalTitle.string)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }

                    WrappingChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        metadataPill(
                            text: snapshot.kind == .movie ? "Movie" : "TV Series",
                            systemImage: snapshot.kind == .movie ? "film" : "tv"
                        )

                        if let status = snapshot.trackingStatus {
                            statusPill(status)
                        } else {
                            metadataPill(text: "Not in library", systemImage: "tray")
                        }

                        if let rating = snapshot.facts.rating {
                            ratingPill(rating.value)
                        }

                        if snapshot.isFavorite {
                            favoritePill
                        }
                    }

                    metadataFactsRow(snapshot)
                    if let status = snapshot.productionStatus {
                        Text(LocalizedStringKey(status)).accessibilityIdentifier("metadata.status")
                    }
                    if let count = snapshot.seasonCount {
                        LabeledContent("Seasons", value: String(count))
                    }
                    if let count = snapshot.episodeCount {
                        LabeledContent("Episodes", value: String(count))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .padding(.top, wideLayout ? 0 : -36)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .bingeeCardSurface(cornerRadius: 22)
    }

    @ViewBuilder
    private func metadataFactsRow(_ snapshot: MediaDetailsSnapshot) -> some View {
        let releaseText = snapshot.metadata.releaseDate.map {
            CivilDatePickerBridge.formattedDate($0, style: .abbreviated, locale: locale)
        }
        let runtimeText: String? = if snapshot.kind == .movie, let runtime = snapshot.metadata.runtime {
            CivilDatePickerBridge.formattedRuntime(runtime, locale: locale)
        } else {
            nil
        }

        if releaseText != nil || runtimeText != nil {
            WrappingChipLayout(horizontalSpacing: 14, verticalSpacing: 6) {
                if let releaseText {
                    Label {
                        Text(verbatim: releaseText)
                    } icon: {
                        Image(systemName: "calendar")
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                if let runtimeText {
                    Label {
                        Text(verbatim: runtimeText)
                    } icon: {
                        Image(systemName: "clock")
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func metadataPill(text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(BingeeStyle.surfaceSecondary, in: Capsule())
    }

    private func statusPill(_ status: LibraryTrackingStatus) -> some View {
        Label(status.localizedTitle, systemImage: status.systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(status == .abandoned ? Color.secondary : BingeeStyle.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                (status == .abandoned ? BingeeStyle.surfaceSecondary : BingeeStyle.accent.opacity(0.15)),
                in: Capsule()
            )
            .accessibilityIdentifier("details.status_badge")
    }

    private func ratingPill(_ value: Int32) -> some View {
        Label {
            Text("\(Int(value))/10")
                .monospacedDigit()
        } icon: {
            Image(systemName: "star.fill")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(BingeeStyle.accent)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(BingeeStyle.accent.opacity(0.15), in: Capsule())
        .accessibilityLabel(Text("Rated \(Int(value)) out of 10"))
    }

    private var favoritePill: some View {
        Label("Favorite", systemImage: "heart.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.pink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.pink.opacity(0.14), in: Capsule())
    }

    // MARK: - Personal Actions (Membership, Favorites, Rating)

    private func personalActionsSection(_ snapshot: MediaDetailsSnapshot) -> some View {
        let primaryRowLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))

        return VStack(alignment: .leading, spacing: 10) {
            if snapshot.isAbandoned {
                Button {
                    performMutation {
                        _ = try await store.resumeSeries(reference: snapshot.primaryReference, expecting: snapshot.writeFence)
                        return "Series resumed"
                    }
                } label: {
                    Label("Resume series", systemImage: "play.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .bingeeProminentButtonStyle()
                .tint(BingeeStyle.accent)
                .foregroundStyle(BingeeStyle.accentForeground)
                .controlSize(.large)
                .disabled(isMutating)
                .accessibilityIdentifier("details.series.resume")
            }

            if !snapshot.isInLibrary {
                Button {
                    performMutation {
                        _ = try await store.addToLibrary(reference: snapshot.primaryReference, expecting: snapshot.writeFence)
                        return "Added to library"
                    }
                } label: {
                    Label("Add to library", systemImage: "plus.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .bingeeProminentButtonStyle()
                .tint(BingeeStyle.accent)
                .foregroundStyle(BingeeStyle.accentForeground)
                .controlSize(.large)
                .disabled(isMutating)
                .accessibilityIdentifier("details.add_to_library")
            }

            AdaptiveGlassContainer(spacing: 10) {
                primaryRowLayout {
                    Button {
                        performMutation {
                            let updated = try await store.toggleFavorite(
                                reference: snapshot.primaryReference,
                                expecting: snapshot.writeFence
                            )
                            return updated != nil ? "Added to Favorites" : "Removed from Favorites"
                        }
                    } label: {
                        Label(
                            snapshot.isFavorite ? "Favorited" : "Favorite",
                            systemImage: snapshot.isFavorite ? "heart.fill" : "heart"
                        )
                        .fontWeight(.semibold)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                    }
                    .bingeeSecondaryButtonStyle()
                    .tint(snapshot.isFavorite ? .pink : BingeeStyle.accent)
                    .controlSize(.large)
                    .disabled(isMutating)
                    .accessibilityValue(snapshot.isFavorite ? Text("On") : Text("Off"))
                    .accessibilityIdentifier("details.favorite")

                    Button {
                        isShowingRatingSheet = true
                    } label: {
                        if let rating = snapshot.facts.rating {
                            Label("\(Int(rating.value))/10", systemImage: "star.fill")
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity)
                        } else {
                            Label("Rate", systemImage: "star")
                                .fontWeight(.semibold)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .bingeeSecondaryButtonStyle()
                    .tint(BingeeStyle.accent)
                    .controlSize(.large)
                    .disabled(isMutating)
                    .accessibilityLabel(
                        snapshot.facts.rating.map { Text("Personal rating \($0.value) out of 10") }
                            ?? Text("Rate this title")
                    )
                    .accessibilityIdentifier("details.rating")
                }
            }

            if snapshot.isInLibrary {
                Button(role: .destructive) {
                    pendingDialog = .removeFromLibrary
                } label: {
                    Label("Remove from library", systemImage: "trash")
                        .fontWeight(.semibold)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                }
                .bingeeSecondaryButtonStyle()
                .controlSize(.regular)
                .disabled(isMutating)
                .accessibilityLabel(Text("Remove from library"))
                .accessibilityIdentifier("details.remove_from_library")
            }
        }
        .padding(16)
        .bingeeCardSurface(cornerRadius: 20)
    }

    // MARK: - Movie Tracking Section

    private func movieTrackingCard(_ snapshot: MediaDetailsSnapshot) -> some View {
        let viewing = snapshot.facts.movieViewing
        let isWatched = viewing != nil
        let effectiveDate: CivilDate? = viewing.flatMap { movieViewing in
            movieViewing.watchedDate ?? movieViewing.watchedAt.civilDate(in: store.timeZone())
        }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Viewing progress", systemImage: isWatched ? "checkmark.circle.fill" : "film")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if isWatched {
                    Text(LocalizedStringKey("status.watched"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BingeeStyle.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(BingeeStyle.accent.opacity(0.14), in: Capsule())
                }
            }

            if isWatched {
                Button {
                    performMutation {
                        _ = try await store.markMovieUnwatched(
                            for: snapshot.primaryReference,
                            expecting: snapshot.writeFence
                        )
                        return "Marked as unwatched"
                    }
                } label: {
                    Label("Mark as unwatched", systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .bingeeSecondaryButtonStyle()
                .tint(BingeeStyle.accent)
                .controlSize(.large)
                .disabled(isMutating)
                .accessibilityIdentifier("details.movie.toggle_watched")
            } else {
                Button {
                    performMutation {
                        _ = try await store.markMovieWatched(
                            reference: snapshot.primaryReference,
                            watchedDate: nil,
                            expecting: snapshot.writeFence
                        )
                        return "Marked as watched"
                    }
                } label: {
                    Label("Mark as watched", systemImage: "checkmark.circle")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .bingeeProminentButtonStyle()
                .tint(BingeeStyle.accent)
                .foregroundStyle(BingeeStyle.accentForeground)
                .controlSize(.large)
                .disabled(isMutating)
                .accessibilityIdentifier("details.movie.toggle_watched")
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                if let effectiveDate {
                    let formatted = CivilDatePickerBridge.formattedDate(effectiveDate, style: .abbreviated, locale: locale)
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        if viewing?.watchedDate != nil {
                            Text("Watched on \(formatted)")
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                        } else {
                            Text("Recorded on \(formatted)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("No viewing date recorded yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                let dateActionLayout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 10))
                dateActionLayout {
                    Button {
                        activeDateSheet = .movieViewing
                    } label: {
                        Label(
                            viewing?.watchedDate != nil ? "Edit viewing date" : "Set viewing date",
                            systemImage: "calendar.badge.clock"
                        )
                        .font(.subheadline.weight(.medium))
                    }
                    .bingeeSecondaryButtonStyle()
                    .tint(BingeeStyle.accent)
                    .disabled(isMutating)
                    .accessibilityIdentifier("details.movie.edit_date")

                    if viewing?.watchedDate != nil {
                        Button(role: .destructive) {
                            performMutation {
                                _ = try await store.clearMovieWatchedDate(
                                    for: snapshot.primaryReference,
                                    expecting: snapshot.writeFence
                                )
                                return "Viewing date cleared"
                            }
                        } label: {
                            Text("Clear date")
                                .font(.subheadline.weight(.medium))
                        }
                        .bingeeSecondaryButtonStyle()
                        .disabled(isMutating)
                        .accessibilityIdentifier("details.movie.clear_date")
                    }
                }
            }
        }
        .padding(16)
        .bingeeCardSurface(cornerRadius: 20)
    }

    // MARK: - Series Tracking, Next Episode & Completion Section

    private func seriesTrackingCard(
        _ snapshot: MediaDetailsSnapshot,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let evaluation = snapshot.seriesProgress

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Series progress", systemImage: "tv")
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let status = snapshot.trackingStatus {
                    Text(status.localizedTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(status == .abandoned ? Color.secondary : BingeeStyle.accent)
                }
            }

            if let evaluation {
                if let progress = snapshot.progressFraction {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: progress.ratio)
                            .tint(BingeeStyle.accent)
                        HStack {
                            Text("\(progress.watched) of \(progress.total) episodes watched")
                                .font(.subheadline.weight(.medium))
                                .monospacedDigit()
                            Spacer()
                            Text(progress.ratio, format: .percent.precision(.fractionLength(0)))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(evaluation.watchedRegularEpisodeCount) episodes watched")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                        if !evaluation.hasSufficientCoverage {
                            Text("Complete season coverage is not available locally yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if evaluation.futureRegularEpisodeCount > 0 || evaluation.watchedSpecialEpisodeCount > 0 {
                    WrappingChipLayout(horizontalSpacing: 12, verticalSpacing: 6) {
                        if evaluation.futureRegularEpisodeCount > 0 {
                            Label("\(evaluation.futureRegularEpisodeCount) upcoming", systemImage: "calendar.badge.clock")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if evaluation.watchedSpecialEpisodeCount > 0 {
                            Label("\(evaluation.watchedSpecialEpisodeCount) specials watched", systemImage: "sparkles")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if snapshot.isAbandoned {
                Text("This series is marked as abandoned. Your watched episodes, rating, and favorite status are preserved.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let nextEpisode = snapshot.nextEligibleEpisode {
                nextEpisodeCard(nextEpisode, snapshot: snapshot, scrollProxy: scrollProxy)
            }

            if let completion = snapshot.facts.seriesCompletion {
                seriesCompletionBlock(completion, snapshot: snapshot)
            }
        }
        .padding(16)
        .bingeeCardSurface(cornerRadius: 20)
    }

    private func nextEpisodeCard(
        _ episode: MediaDetailsEpisode,
        snapshot: MediaDetailsSnapshot,
        scrollProxy: ScrollViewProxy
    ) -> some View {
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
        let route = makeEpisodeRoute(
            snapshot.primaryReference,
            episode.reference,
            snapshot.metadata.title.string,
            code,
            visibleTitle
        )

        return VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: route) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Next eligible episode", systemImage: "play.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(BingeeStyle.accent)
                        if let visibleTitle {
                            Text(verbatim: "\(code) · \(visibleTitle)")
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        } else {
                            Text(verbatim: code)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            if hideSpoilers {
                                Text("Spoiler hidden")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if !hideSpoilers, let airDate = episode.airDate {
                            Text(verbatim: CivilDatePickerBridge.formattedDate(airDate, style: .abbreviated, locale: locale))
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BingeeStyle.surfaceSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: nextEpisodeAccessibilityLabel(episode, hideSpoilers: hideSpoilers)))
            .accessibilityIdentifier("details.series.next_episode")

            HStack(spacing: 10) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        _ = expandedSeasons.insert(episode.seasonNumber)
                    }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                        scrollProxy.scrollTo(episode.reference, anchor: .center)
                    }
                } label: {
                    Label("Show in season", systemImage: "list.bullet.indent")
                        .font(.subheadline.weight(.medium))
                }
                .bingeeSecondaryButtonStyle()
                .tint(BingeeStyle.accent)
                .accessibilityIdentifier("details.series.jump_next")

                Spacer(minLength: 0)
            }
        }
    }

    private func nextEpisodeAccessibilityLabel(_ episode: MediaDetailsEpisode, hideSpoilers: Bool) -> String {
        let code = EpisodeSpoilerPolicy.episodeCode(
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber
        )
        if hideSpoilers {
            return "\(code), \(L10n.string("Spoiler hidden", locale: locale))"
        }
        if let title = EpisodeSpoilerPolicy.visibleTitle(
            rawTitle: episode.title,
            hideEpisodeSpoilers: false,
            isWatched: episode.isWatched
        ) {
            return "\(code), \(title)"
        }
        return code
    }

    private func seriesCompletionBlock(
        _ completion: SeriesCompletion,
        snapshot: MediaDetailsSnapshot
    ) -> some View {
        let wording = SeriesCompletionWording(productionStatus: snapshot.productionStatus)
        let headingKey: LocalizedStringKey = switch wording {
        case .neutral: "Series completed"
        case .endedSeries: "Series finished"
        case .ongoingCaughtUp: "Caught up on available episodes"
        }
        let effectiveDate = completion.watchedDate ?? completion.completedAt.civilDate(in: store.timeZone())
        let dateString = effectiveDate.map {
            CivilDatePickerBridge.formattedDate($0, style: .abbreviated, locale: locale)
        }

        return VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "rosette")
                    .foregroundStyle(BingeeStyle.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headingKey)
                        .font(.subheadline.weight(.semibold))
                    if let dateString {
                        if completion.watchedDate != nil {
                            Text("Completed on \(dateString)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Recorded on \(dateString)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if snapshot.seriesProgress?.isDerivedComplete == false {
                        Text("Historical completion record preserved.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            let actionLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 10))
            actionLayout {
                Button {
                    activeDateSheet = .seriesCompletion
                } label: {
                    Label(
                        completion.watchedDate != nil ? "Edit completion date" : "Set completion date",
                        systemImage: "calendar"
                    )
                    .font(.subheadline.weight(.medium))
                }
                .bingeeSecondaryButtonStyle()
                .tint(BingeeStyle.accent)
                .disabled(isMutating)
                .accessibilityIdentifier("details.series.edit_completion_date")

                if completion.watchedDate != nil {
                    Button(role: .destructive) {
                        performMutation {
                            _ = try await store.clearSeriesCompletionDate(
                                for: snapshot.primaryReference,
                                expecting: snapshot.writeFence
                            )
                            return "Completion date cleared"
                        }
                    } label: {
                        Text("Clear date")
                            .font(.subheadline.weight(.medium))
                    }
                    .bingeeSecondaryButtonStyle()
                    .disabled(isMutating)
                    .accessibilityIdentifier("details.series.clear_completion_date")
                }
            }
        }
    }

    // MARK: - Genres & Overview

    private func genresSection(_ genres: [GenreLabel]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Genres")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            WrappingChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(Array(genres.enumerated()), id: \.offset) { _, genre in
                    Text(verbatim: genre.name.string)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(BingeeStyle.surfaceSecondary, in: Capsule())
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bingeeCardSurface(cornerRadius: 20)
    }

    private func overviewSection(_ overview: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Overview")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: overview)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bingeeCardSurface(cornerRadius: 20)
    }

    // MARK: - Seasons & Episodes (M3.07)

    private func seasonsSection(_ snapshot: MediaDetailsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Seasons")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                if !snapshot.seasons.isEmpty {
                    Text(snapshot.seasons.count, format: .number)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(BingeeStyle.surfaceSecondary, in: Capsule())
                }
                Spacer(minLength: 0)
            }

            if snapshot.seasons.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "rectangle.stack")
                        .font(.title3)
                        .foregroundStyle(BingeeStyle.accent)
                        .accessibilityHidden(true)
                    Text("No seasons are stored locally for this series yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .bingeeCardSurface(cornerRadius: 18)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(snapshot.seasons, id: \.localID) { season in
                        seasonCard(season, snapshot: snapshot)
                    }
                }
            }
        }
    }

    private func seasonCard(_ season: MediaDetailsSeason, snapshot: MediaDetailsSnapshot) -> some View {
        let seasonNum = Int(season.seasonNumber.value)
        let displayedEpisodeCount = min(
            displayedEpisodeCounts[season.seasonNumber] ?? initialEpisodePageSize,
            season.episodes.count
        )
        let seasonHeading: String = season.isSpecial
            ? L10n.string("Specials", locale: locale)
            : L10n.string("Season \(seasonNum)", locale: locale)
        let seasonTitleLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        let isExpandedBinding = Binding<Bool>(
            get: { expandedSeasons.contains(season.seasonNumber) },
            set: { expanded in
                var transaction = Transaction()
                if reduceMotion { transaction.animation = nil }
                withTransaction(transaction) {
                    if expanded {
                        expandedSeasons.insert(season.seasonNumber)
                    } else {
                        expandedSeasons.remove(season.seasonNumber)
                    }
                }
            }
        )

        return HStack(alignment: .top, spacing: 4) {
            DisclosureGroup(isExpanded: isExpandedBinding) {
                VStack(alignment: .leading, spacing: 0) {
                    Divider()
                        .padding(.top, 10)
                    if isExpandedBinding.wrappedValue {
                        SeasonRefreshView(reference: reference, number: season.seasonNumber)
                    }
                    if let date = season.airDate {
                        Text(verbatim: CivilDatePickerBridge.formattedDate(date, style: .abbreviated, locale: locale))
                            .font(.subheadline)
                    }
                    if let overview = season.overview {
                        Text(verbatim: overview.string).padding(.vertical, 8)
                    }
                    if let poster = season.posterURL {
                        MediaPosterView(kind: .tvSeries, title: seasonHeading, posterURL: poster, width: 72)
                    }
                    if season.isSpecial {
                        Text("Specials are tracked independently and do not affect series completion.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 10)
                        Divider()
                    }

                    if season.episodes.isEmpty {
                        seasonEmptyEpisodesNotice(season.summary.coverageStatus)
                            .padding(.vertical, 12)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(season.episodes.prefix(displayedEpisodeCount).enumerated()), id: \.element.id) { index, episode in
                                if index > 0 {
                                    Divider()
                                }
                                episodeRow(episode, snapshot: snapshot)
                                    .id(episode.reference)
                            }
                        }
                        if displayedEpisodeCount < season.episodes.count {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Showing \(displayedEpisodeCount) of \(season.episodes.count) episodes")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Button {
                                    showMoreEpisodes(in: season, after: displayedEpisodeCount)
                                } label: {
                                    Label("Show more episodes", systemImage: "chevron.down")
                                        .secondaryActionTarget()
                                }
                                .accessibilityIdentifier("details.season.show_more.\(seasonNum)")
                            }
                            .padding(.top, 10)
                        }
                        if season.summary.coverageStatus == .partial {
                            Divider()
                            seasonCoverageCaption(season.summary)
                                .padding(.vertical, 10)
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    seasonTitleLayout {
                        Text(verbatim: seasonHeading)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        if let customName = season.name?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                           !customName.isEmpty,
                           customName.caseInsensitiveCompare(seasonHeading) != .orderedSame
                        {
                            Text(verbatim: customName)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        }
                    }

                    seasonProgressSubtitle(season)

                    if season.summary.hasCompleteCoverage && season.summary.trackableEpisodeCount > 0 {
                        let ratio = Double(season.summary.watchedTrackableEpisodeCount)
                            / Double(season.summary.trackableEpisodeCount)
                        ProgressView(value: ratio)
                            .tint(BingeeStyle.accent)
                            .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityIdentifier("details.season.header.\(seasonNum)")
            }
            .tint(BingeeStyle.accent)

            seasonActionsMenu(season, seasonNumber: seasonNum)
        }
        .padding(14)
        .bingeeCardSurface(cornerRadius: 18)
    }

    private func showMoreEpisodes(in season: MediaDetailsSeason, after currentCount: Int) {
        let remaining = max(0, season.episodes.count - currentCount)
        let nextCount = currentCount + min(initialEpisodePageSize, remaining)
        guard nextCount > currentCount else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            displayedEpisodeCounts[season.seasonNumber] = nextCount
        }
    }

    @ViewBuilder
    private func seasonProgressSubtitle(_ season: MediaDetailsSeason) -> some View {
        let summary = season.summary
        WrappingChipLayout(horizontalSpacing: 8, verticalSpacing: 4) {
            if summary.coverageStatus == .knownEmpty {
                Text("Confirmed empty")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if summary.trackableEpisodeCount > 0 {
                Text("\(summary.watchedTrackableEpisodeCount) / \(summary.trackableEpisodeCount) watched")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else if summary.storedEpisodeCount > 0 && summary.futureEpisodeCount == summary.storedEpisodeCount {
                Text("\(summary.futureEpisodeCount) upcoming")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Not cached locally")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if summary.coverageStatus == .partial {
                if let declared = summary.declaredEpisodeCount {
                    Text("· \(summary.storedEpisodeCount) of \(Int(declared)) stored")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("· Partial coverage")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func seasonEmptyEpisodesNotice(_ status: SeasonCoverageStatus) -> some View {
        switch status {
        case .knownEmpty:
            Text("This season has no episodes.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .unknown, .partial, .complete:
            Text("Episodes for this season are not stored locally.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func seasonCoverageCaption(_ summary: SeasonProgressSummary) -> some View {
        Group {
            if let declared = summary.declaredEpisodeCount {
                Text("Showing \(summary.storedEpisodeCount) of \(Int(declared)) episodes stored locally.")
            } else {
                Text("Only locally stored episodes are shown offline.")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func seasonActionsMenu(_ season: MediaDetailsSeason, seasonNumber: Int) -> some View {
        let canMarkWatched = season.unwatchedTrackableCount > 0 && !isMutating
        let canMarkUnwatched = season.summary.watchedEpisodeCount > 0 && !isMutating

        return Menu {
            Button {
                pendingDialog = .markSeasonWatched(season)
            } label: {
                Label("Mark season watched", systemImage: "checkmark.circle")
            }
            .disabled(!canMarkWatched)

            Button(role: .destructive) {
                pendingDialog = .markSeasonUnwatched(season)
            } label: {
                Label("Mark season unwatched", systemImage: "xmark.circle")
            }
            .disabled(!canMarkUnwatched)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(!canMarkWatched && !canMarkUnwatched)
        .accessibilityLabel(Text("Season \(seasonNumber) actions"))
        .accessibilityIdentifier("details.season.menu.\(seasonNumber)")
    }

    private func episodeRow(_ episode: MediaDetailsEpisode, snapshot: MediaDetailsSnapshot) -> some View {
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
        let airDateString = episode.airDate.map {
            CivilDatePickerBridge.formattedDate($0, style: .abbreviated, locale: locale)
        }
        let previousCount = snapshot.markPreviousEligibleCount(before: episode)
        let route = makeEpisodeRoute(
            snapshot.primaryReference,
            episode.reference,
            snapshot.metadata.title.string,
            code,
            visibleTitle
        )

        let accessibleLabel = EpisodeSpoilerPolicy.accessibleEpisodeLabel(
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber,
            rawTitle: episode.title,
            isWatched: episode.isWatched,
            isFuture: episode.isFuture,
            hideEpisodeSpoilers: snapshot.hideEpisodeSpoilers,
            airDateText: airDateString,
            hiddenSpoilerLabel: L10n.string("Spoiler hidden", locale: locale),
            watchedStatusLabel: L10n.string("status.watched", locale: locale),
            unwatchedStatusLabel: L10n.string("Not watched", locale: locale),
            upcomingStatusLabel: L10n.string("Upcoming", locale: locale)
        )

        let canToggle = (!episode.isFuture || episode.isWatched) && !isMutating
        let sNum = Int(episode.seasonNumber.value)
        let eNum = Int(episode.episodeNumber.value)

        return HStack(alignment: .center, spacing: 8) {
            NavigationLink(value: route) {
                VStack(alignment: .leading, spacing: 4) {
                    if !hideSpoilers, let still = episode.stillURL {
                        EpisodeStillPlaceholderView(stillURL: still, isSpoilerHidden: false)
                            .frame(width: 112)
                    }
                    WrappingChipLayout(horizontalSpacing: 6, verticalSpacing: 4) {
                        Text(verbatim: code)
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(BingeeStyle.accent)
                        if episode.isFuture {
                            Text("Upcoming")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(BingeeStyle.surfaceSecondary, in: Capsule())
                        }
                    }

                    if let visibleTitle {
                        Text(verbatim: visibleTitle)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)
                    } else if hideSpoilers {
                        Text("Spoiler hidden")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }

                    if airDateString != nil || episode.runtime != nil {
                        HStack(spacing: 10) {
                            if let airDateString {
                                Text(verbatim: airDateString)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let runtime = episode.runtime {
                                Text(verbatim: CivilDatePickerBridge.formattedRuntime(runtime, locale: locale))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(verbatim: accessibleLabel))
            .accessibilityHint(Text("Opens episode details"))
            .accessibilityIdentifier("details.episode.row.\(sNum).\(eNum)")

            if previousCount > 0 {
                Menu {
                    Button {
                        pendingDialog = .markPreviousEpisodes(target: episode, count: previousCount)
                    } label: {
                        Label("Mark previous episodes watched", systemImage: "checkmark.circle.badge.plus")
                    }
                    .disabled(isMutating)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("More options for \(code)"))
                .accessibilityIdentifier("details.episode.more.\(sNum).\(eNum)")
            }

            Button {
                toggleEpisodeWatched(episode, snapshot: snapshot)
            } label: {
                Image(systemName: episode.isWatched ? "checkmark.circle.fill" : (episode.isFuture ? "clock" : "circle"))
                    .font(.title3)
                    .foregroundStyle(
                        episode.isWatched ? BingeeStyle.accent : (episode.isFuture ? Color.secondary.opacity(0.5) : Color.secondary)
                    )
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!canToggle)
            .accessibilityLabel(
                episode.isWatched
                    ? Text("Mark \(code) unwatched")
                    : (episode.isFuture ? Text("\(code) not yet aired") : Text("Mark \(code) watched"))
            )
            .accessibilityValue(episode.isWatched ? Text(LocalizedStringKey("status.watched")) : (episode.isFuture ? Text("Upcoming") : Text("Not watched")))
            .accessibilityIdentifier("details.episode.toggle.\(sNum).\(eNum)")
        }
        .padding(.vertical, 8)
        .contextMenu {
            if canToggle {
                Button {
                    toggleEpisodeWatched(episode, snapshot: snapshot)
                } label: {
                    Label(
                        episode.isWatched ? "Mark as unwatched" : "Mark as watched",
                        systemImage: episode.isWatched ? "xmark.circle" : "checkmark.circle"
                    )
                }
            }
            if previousCount > 0 {
                Button {
                    pendingDialog = .markPreviousEpisodes(target: episode, count: previousCount)
                } label: {
                    Label("Mark previous episodes watched", systemImage: "checkmark.circle.badge.plus")
                }
            }
        }
    }

    // MARK: - Toolbar Menu, Sheets & Confirmation Dialogs

    private func toolbarActionsMenu(_ snapshot: MediaDetailsSnapshot) -> some View {
        Menu {
            if snapshot.isInLibrary {
                if snapshot.kind == .tvSeries {
                    if snapshot.isAbandoned {
                        Button {
                            performMutation {
                                _ = try await store.resumeSeries(reference: snapshot.primaryReference, expecting: snapshot.writeFence)
                                return "Series resumed"
                            }
                        } label: {
                            Label("Resume series", systemImage: "play.fill")
                        }
                    } else {
                        Button {
                            pendingDialog = .abandonSeries
                        } label: {
                            Label("Abandon series", systemImage: "pause.circle")
                        }
                    }
                }
                Button(role: .destructive) {
                    pendingDialog = .removeFromLibrary
                } label: {
                    Label("Remove from library", systemImage: "trash")
                }
            } else {
                Button {
                    performMutation {
                        _ = try await store.addToLibrary(reference: snapshot.primaryReference, expecting: snapshot.writeFence)
                        return "Added to library"
                    }
                } label: {
                    Label("Add to library", systemImage: "plus.circle")
                }
            }

            Button {
                isShowingRatingSheet = true
            } label: {
                Label(
                    snapshot.facts.rating != nil ? "Edit rating" : "Rate title",
                    systemImage: "star"
                )
            }
        } label: {
            Label("More actions", systemImage: "ellipsis.circle")
        }
        .disabled(isMutating)
        .accessibilityIdentifier("details.more_menu")
    }

    @ViewBuilder
    private func dateEditorSheet(for kind: DateSheetKind, snapshot: MediaDetailsSnapshot) -> some View {
        switch kind {
        case .movieViewing:
            let viewing = snapshot.facts.movieViewing
            let initial = viewing?.watchedDate
                ?? viewing?.watchedAt.civilDate(in: store.timeZone())
                ?? snapshot.evaluatedOn
            CivilDateEditorSheet(
                mode: .movieViewing(
                    releaseDate: snapshot.metadata.releaseDate,
                    hasManualDate: viewing?.watchedDate != nil
                ),
                today: snapshot.evaluatedOn,
                initialDate: initial,
                onSaveSelection: { chosen in
                    await saveMovieViewingDate(chosen, snapshot: snapshot)
                },
                onClear: {
                    await clearMovieViewingDate(snapshot: snapshot)
                }
            )
        case .seriesCompletion:
            let completion = snapshot.facts.seriesCompletion
            let initial = completion?.watchedDate
                ?? completion?.completedAt.civilDate(in: store.timeZone())
                ?? snapshot.evaluatedOn
            CivilDateEditorSheet(
                mode: .seriesCompletion(
                    releaseDate: snapshot.metadata.releaseDate,
                    hasManualDate: completion?.watchedDate != nil
                ),
                today: snapshot.evaluatedOn,
                initialDate: initial,
                onSaveSelection: { chosen in
                    await saveSeriesCompletionDate(chosen, snapshot: snapshot)
                },
                onClear: {
                    await clearSeriesCompletionDate(snapshot: snapshot)
                }
            )
        }
    }

    private var dialogTitle: LocalizedStringKey {
        switch pendingDialog {
        case .removeFromLibrary:
            "Remove from library?"
        case .abandonSeries:
            "Abandon series?"
        case .markSeasonWatched(let season):
            season.isSpecial
                ? "Mark Specials as watched?"
                : "Mark Season \(Int(season.seasonNumber.value)) as watched?"
        case .markSeasonUnwatched(let season):
            season.isSpecial
                ? "Mark Specials as unwatched?"
                : "Mark Season \(Int(season.seasonNumber.value)) as unwatched?"
        case .markPreviousEpisodes(_, let count):
            "Mark \(count) previous episodes as watched?"
        case nil:
            ""
        }
    }

    @ViewBuilder
    private var dialogMessage: some View {
        switch pendingDialog {
        case .removeFromLibrary:
            Text("Removing from your library clears library membership and abandonment status. Your rating, favorite, and viewing progress are preserved.")
        case .abandonSeries:
            Text("This moves the series to Abandoned while keeping your watched episodes, rating, and favorite status.")
        case .markSeasonWatched(let season):
            Text("Marks \(season.unwatchedTrackableCount) aired episodes in this season as watched. Upcoming episodes are skipped.")
        case .markSeasonUnwatched:
            Text("Removes watched records for all episodes in this season.")
        case .markPreviousEpisodes(let target, let count):
            let code = EpisodeSpoilerPolicy.episodeCode(
                seasonNumber: target.seasonNumber,
                episodeNumber: target.episodeNumber
            )
            Text("Marks \(count) earlier aired regular episodes before \(code) as watched. Specials and \(code) itself are not changed.")
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private var dialogActions: some View {
        if let snapshot = currentSnapshot, let dialog = pendingDialog {
            switch dialog {
            case .removeFromLibrary:
                Button("Remove from library", role: .destructive) {
                    performMutation {
                        _ = try await store.removeFromLibrary(
                            reference: snapshot.primaryReference,
                            expecting: snapshot.writeFence
                        )
                        return "Removed from library"
                    }
                }
            case .abandonSeries:
                Button("Abandon series", role: .destructive) {
                    performMutation {
                        _ = try await store.abandonSeries(
                            reference: snapshot.primaryReference,
                            expecting: snapshot.writeFence
                        )
                        return "Series moved to Abandoned"
                    }
                }
            case .markSeasonWatched(let season):
                Button("Mark season watched") {
                    performMutation {
                        let result = try await store.markSeasonWatched(
                            reference: season.reference,
                            expecting: snapshot.writeFence
                        )
                        return result.markedCount > 0 ? "Season marked as watched" : "No eligible episodes to mark"
                    }
                }
            case .markSeasonUnwatched(let season):
                Button("Mark season unwatched", role: .destructive) {
                    performMutation {
                        _ = try await store.markSeasonUnwatched(
                            reference: season.reference,
                            expecting: snapshot.writeFence
                        )
                        return "Season marked as unwatched"
                    }
                }
            case .markPreviousEpisodes(let target, _):
                Button("Mark previous watched") {
                    performMutation {
                        let result = try await store.markPreviousEpisodesWatched(
                            before: target.reference,
                            expecting: snapshot.writeFence
                        )
                        return result.markedCount > 0 ? "Previous episodes marked as watched" : "No earlier eligible episodes"
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Basic Search Preview Content (Pre-Persistence Truthful Details)

    private func previewContent(_ metadata: MediaItem.PortableMetadata) -> some View {
        let kind = metadata.aliases.primary.kind
        let headerLayout = wideLayout
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        let posterWidth: CGFloat = wideLayout ? 132 : (dynamicTypeSize.isAccessibilitySize ? 96 : 112)
        let primaryRowLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))

        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                RefreshFailure(state: $refresh)
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(
                            colors: [
                                BingeeStyle.accent.opacity(0.22),
                                BingeeStyle.surfaceSecondary,
                                BingeeStyle.surface
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(height: initialBackdrop == nil ? (wideLayout ? 92 : 68) : (wideLayout ? 280 : 180))
                        .overlay { ArtworkLayer(source: initialBackdrop, size: .w780) }
                        .accessibilityHidden(true)
                    }

                    headerLayout {
                        MediaPosterView(
                            kind: kind,
                            title: metadata.title.string,
                            posterURL: metadata.posterURL,
                            artworkSize: .w500,
                            width: posterWidth,
                            cornerRadius: 14
                        )

                        VStack(alignment: .leading, spacing: 10) {
                            Text(verbatim: metadata.title.string)
                                .font(.title2.bold())
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .accessibilityAddTraits(.isHeader)

                            if let originalTitle = metadata.originalTitle,
                               !originalTitle.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               originalTitle != metadata.title
                            {
                                Text(verbatim: originalTitle.string)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                            }

                            WrappingChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                                metadataPill(
                                    text: kind == .movie ? "Movie" : "TV Series",
                                    systemImage: kind == .movie ? "film" : "tv"
                                )
                                metadataPill(text: "Not in library", systemImage: "tray")
                            }

                            if let releaseDate = metadata.releaseDate {
                                Label {
                                    Text(verbatim: CivilDatePickerBridge.formattedDate(releaseDate, style: .abbreviated, locale: locale))
                                } icon: {
                                    Image(systemName: "calendar")
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
                    .padding(.top, wideLayout ? 0 : -36)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .bingeeCardSurface(cornerRadius: 22)

                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        performMutation {
                            _ = try await store.addToLibrary(metadata: metadata)
                            return "Added to library"
                        }
                    } label: {
                        Label("Add to library", systemImage: "plus.circle.fill")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .bingeeProminentButtonStyle()
                    .tint(BingeeStyle.accent)
                    .foregroundStyle(BingeeStyle.accentForeground)
                    .controlSize(.large)
                    .disabled(isMutating)
                    .accessibilityIdentifier("details.add_to_library")

                    AdaptiveGlassContainer(spacing: 10) {
                        primaryRowLayout {
                            Button {
                                performMutation {
                                    _ = try await store.addFavorite(metadata: metadata)
                                    return "Added to Favorites"
                                }
                            } label: {
                                Label("Favorite", systemImage: "heart")
                                    .fontWeight(.semibold)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                    .minimumScaleFactor(0.85)
                                    .frame(maxWidth: .infinity)
                            }
                            .bingeeSecondaryButtonStyle()
                            .tint(BingeeStyle.accent)
                            .controlSize(.large)
                            .disabled(isMutating)
                            .accessibilityValue(Text("Off"))
                            .accessibilityIdentifier("details.favorite")

                            Button {
                                isShowingRatingSheet = true
                            } label: {
                                Label("Rate", systemImage: "star")
                                    .fontWeight(.semibold)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                    .minimumScaleFactor(0.85)
                                    .frame(maxWidth: .infinity)
                            }
                            .bingeeSecondaryButtonStyle()
                            .tint(BingeeStyle.accent)
                            .controlSize(.large)
                            .disabled(isMutating)
                            .accessibilityLabel(Text("Rate this title"))
                            .accessibilityIdentifier("details.rating")
                        }
                    }
                }
                .padding(16)
                .bingeeCardSurface(cornerRadius: 20)

                if kind == .movie {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Viewing progress", systemImage: "film")
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .accessibilityAddTraits(.isHeader)

                        Button {
                            performMutation {
                                _ = try await store.markMovieWatched(metadata: metadata, watchedDate: nil)
                                return "Marked as watched"
                            }
                        } label: {
                            Label("Mark as watched", systemImage: "checkmark.circle")
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .bingeeProminentButtonStyle()
                        .tint(BingeeStyle.accent)
                        .foregroundStyle(BingeeStyle.accentForeground)
                        .controlSize(.large)
                        .disabled(isMutating)
                        .accessibilityIdentifier("details.movie.toggle_watched")
                    }
                    .padding(16)
                    .bingeeCardSurface(cornerRadius: 20)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Basic search details", systemImage: "info.circle")
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .accessibilityAddTraits(.isHeader)
                        Text("You can add, favorite or rate this series now. Refresh with a TMDB connection to load available seasons and episodes.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .bingeeCardSurface(cornerRadius: 20)
                }

                if !metadata.genres.isEmpty {
                    genresSection(metadata.genres)
                }

                if let overview = metadata.overview,
                   !overview.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    overviewSection(overview.string)
                }
            }
            .padding(BingeeStyle.gap)
            .padding(.bottom, feedbackMessage == nil ? 16 : 88)
            .frame(maxWidth: 1040)
            .frame(maxWidth: .infinity)
        }
    }

    private func previewToolbarActionsMenu(_ metadata: MediaItem.PortableMetadata) -> some View {
        Menu {
            Button {
                performMutation {
                    _ = try await store.addToLibrary(metadata: metadata)
                    return "Added to library"
                }
            } label: {
                Label("Add to library", systemImage: "plus.circle")
            }

            Button {
                isShowingRatingSheet = true
            } label: {
                Label("Rate title", systemImage: "star")
            }
        } label: {
            Label("More actions", systemImage: "ellipsis.circle")
        }
        .disabled(isMutating)
        .accessibilityIdentifier("details.more_menu")
    }

    private func saveRating(_ value: Int32, previewMetadata metadata: MediaItem.PortableMetadata) async -> LocalizedStringKey? {
        do {
            _ = try await store.setRating(value, metadata: metadata)
            await refreshSnapshotImmediately()
            setFeedback("Rating saved")
            return nil
        } catch {
            await refreshSnapshotImmediately()
            return PersonalTrackingErrorPresentation.message(for: error)
        }
    }

    // MARK: - Empty / Error States

    private var missingView: some View {
        ContentUnavailableView {
            Label("Title unavailable offline", systemImage: reference.kind == .tvSeries ? "tv" : "film")
        } description: {
            Text("This title is not currently stored in your local library.")
        }
        .padding()
    }

    private var errorView: some View {
        ContentUnavailableView {
            Label("Unable to load details.", systemImage: "exclamationmark.triangle")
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
            .accessibilityIdentifier("details.retry")
        }
        .padding()
    }

    // MARK: - Mutation Helpers

    private func toggleEpisodeWatched(_ episode: MediaDetailsEpisode, snapshot: MediaDetailsSnapshot) {
        if episode.isWatched {
            performMutation {
                _ = try await store.markEpisodeUnwatched(
                    reference: episode.reference,
                    expecting: snapshot.writeFence
                )
                return "Episode marked as unwatched"
            }
        } else {
            Task {
                guard !isMutating else { return }
                isMutating = true
                defer { isMutating = false }
                do {
                    let result = try await store.markEpisodeWatched(
                        reference: episode.reference,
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

    private func performMutation(_ operation: @escaping () async throws -> LocalizedStringKey) {
        Task {
            guard !isMutating else { return }
            isMutating = true
            defer { isMutating = false }
            do {
                let message = try await operation()
                await refreshSnapshotImmediately()
                setFeedback(message)
            } catch {
                if !Task.isCancelled {
                    await refreshSnapshotImmediately()
                    setFeedback(PersonalTrackingErrorPresentation.message(for: error))
                }
            }
        }
    }

    private func saveRating(_ value: Int32, snapshot: MediaDetailsSnapshot) async -> LocalizedStringKey? {
        do {
            _ = try await store.setRating(value, for: snapshot.primaryReference, expecting: snapshot.writeFence)
            await refreshSnapshotImmediately()
            setFeedback("Rating saved")
            return nil
        } catch {
            await refreshSnapshotImmediately()
            return PersonalTrackingErrorPresentation.message(for: error)
        }
    }

    private func removeRating(snapshot: MediaDetailsSnapshot) async -> LocalizedStringKey? {
        do {
            _ = try await store.removeRating(for: snapshot.primaryReference, expecting: snapshot.writeFence)
            await refreshSnapshotImmediately()
            setFeedback("Rating removed")
            return nil
        } catch {
            await refreshSnapshotImmediately()
            return PersonalTrackingErrorPresentation.message(for: error)
        }
    }

    private func saveMovieViewingDate(_ date: CivilDate, snapshot: MediaDetailsSnapshot) async -> LocalizedStringKey? {
        do {
            _ = try await store.setMovieWatchedDate(
                .custom(date),
                for: snapshot.primaryReference,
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

    private func clearMovieViewingDate(snapshot: MediaDetailsSnapshot) async -> LocalizedStringKey? {
        do {
            _ = try await store.clearMovieWatchedDate(
                for: snapshot.primaryReference,
                expecting: snapshot.writeFence
            )
            await refreshSnapshotImmediately()
            setFeedback("Viewing date cleared")
            return nil
        } catch {
            await refreshSnapshotImmediately()
            return PersonalTrackingErrorPresentation.message(for: error)
        }
    }

    private func saveSeriesCompletionDate(_ date: CivilDate, snapshot: MediaDetailsSnapshot) async -> LocalizedStringKey? {
        do {
            _ = try await store.setSeriesCompletionDate(
                .custom(date),
                for: snapshot.primaryReference,
                expecting: snapshot.writeFence
            )
            await refreshSnapshotImmediately()
            setFeedback("Completion date saved")
            return nil
        } catch {
            await refreshSnapshotImmediately()
            return PersonalTrackingErrorPresentation.message(for: error)
        }
    }

    private func clearSeriesCompletionDate(snapshot: MediaDetailsSnapshot) async -> LocalizedStringKey? {
        do {
            _ = try await store.clearSeriesCompletionDate(
                for: snapshot.primaryReference,
                expecting: snapshot.writeFence
            )
            await refreshSnapshotImmediately()
            setFeedback("Completion date cleared")
            return nil
        } catch {
            await refreshSnapshotImmediately()
            return PersonalTrackingErrorPresentation.message(for: error)
        }
    }

    private func refreshSnapshotImmediately() async {
        if let fresh = try? await store.mediaDetailsSnapshot(for: reference) {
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
