import Foundation
import SwiftUI

/// Native offline-first Movie & Series Details screen (M3.06 & M3.07).
/// Observes one coherent GRDB snapshot (`MediaDetailsSnapshot`) and delegates all mutations
/// to `PersonalTrackingStore` with explicit `(restoreGeneration, mutationRevision)` fencing.
struct MediaDetailsView<EpisodeRoute: Hashable>: View {
    @Environment(\.palette) var palette
    let reference: MediaReference
    let fallbackTitle: String
    let store: PersonalTrackingStore
    var initialMetadata: MediaItem.PortableMetadata? = nil
    var initialBackdrop: ExactText? = nil
    let makeEpisodeRoute: (MediaReference, EpisodeReference, String, String, String?) -> EpisodeRoute

    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.locale) var locale
    @Environment(\.dateFormat) var dateFormat
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.metadataRefresh) private var metadataRefresh

    @State private var unavailableBackdrop: ExactText?
    private struct ListSelection: Identifiable {
        let metadata: MediaItem.PortableMetadata
        var id: MediaReference { metadata.aliases.primary }
    }

    @State private var listSelection: ListSelection?
    @State private var displayedFence: WriteFence?
    @State private var loadState: LoadState = .loading
    @State private var retryCount = 0
    @State private var refresh = RefreshPresentation()
    @State var expandedSeasons: Set<SeasonNumber> = []
    @State var displayedEpisodeCounts: [SeasonNumber: Int] = [:]
    @State var hasInitializedSeasonExpansion = false
    @State var isMutating = false
    @State private var feedbackMessage: LocalizedStringKey?
    @State private var undoToken: EpisodeMarkUndoToken?

    @State private var isShowingRatingSheet = false
    @State var activeDateSheet: DateSheetKind?
    @State var pendingDialog: ConfirmationDialogKind?

    var initialEpisodePageSize: Int { 30 }

    private enum LoadState: Equatable {
        case loading
        case loaded(MediaDetailsSnapshot)
        case preview(MediaItem.PortableMetadata)
        case missing
        case failed
    }

    enum DateSheetKind: Identifiable {
        case movieViewing
        case seriesCompletion

        var id: String {
            switch self {
            case .movieViewing: "movieViewing"
            case .seriesCompletion: "seriesCompletion"
            }
        }
    }

    enum ConfirmationDialogKind: Identifiable {
        case removeFromLibrary
        case abandonSeries
        case removeSeriesCompletion
        case markSeasonWatched(MediaDetailsSeason)
        case markSeasonUnwatched(MediaDetailsSeason)
        case markPreviousEpisodes(target: MediaDetailsEpisode, count: Int)

        var id: String {
            switch self {
            case .removeFromLibrary: "removeFromLibrary"
            case .abandonSeries: "abandonSeries"
            case .removeSeriesCompletion: "removeSeriesCompletion"
            case .markSeasonWatched(let season): "markSeasonWatched.\(season.reference.identifier.canonical.string)"
            case .markSeasonUnwatched(let season): "markSeasonUnwatched.\(season.reference.identifier.canonical.string)"
            case .markPreviousEpisodes(let target, _): "markPrevious.\(target.reference.identifier.canonical.string)"
            }
        }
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
                if let displayedFence { previewContent(metadata, fence: displayedFence) }
            case .loaded(let snapshot):
                content(snapshot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
        .navigationTitle(currentSnapshot == nil && previewMetadata == nil ? fallbackTitle : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let metadata = currentSnapshot?.metadata ?? previewMetadata {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { listSelection = ListSelection(metadata: metadata) } label: {
                        Label("My Lists", systemImage: "text.badge.plus")
                    }
                    .accessibilityIdentifier("details.lists")
                }
            }
        }
        .sheet(item: $listSelection) { selection in
            NavigationStack {
                CustomListsView(store: store, title: selection.metadata)
            }
        }
        .modifier(RefreshTask(reference: reference, state: $refresh))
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
                        await runSheetSave(successMessage: "Rating saved", generation: snapshot.restoreGeneration) {
                            _ = try await store.setRating(value, for: snapshot.primaryReference, expecting: snapshot.writeFence)
                        }
                    },
                    onRemove: {
                        await runSheetSave(successMessage: "Rating removed", generation: snapshot.restoreGeneration) {
                            _ = try await store.removeRating(for: snapshot.primaryReference, expecting: snapshot.writeFence)
                        }
                    }
                )
            } else if let metadata = previewMetadata, let displayedFence {
                RatingPickerSheet(
                    title: metadata.title.string,
                    currentRating: nil,
                    onSave: { value in
                        await runSheetSave(successMessage: "Rating saved", generation: displayedFence.generation) {
                            _ = try await store.setRating(value, metadata: metadata, expecting: displayedFence)
                        }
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
                    apply(value)
                }
            } catch {
                if !Task.isCancelled {
                    loadState = .failed
                    resetEdits()
                }
            }
        }
    }

    // MARK: - Main Content

    private func content(_ snapshot: MediaDetailsSnapshot) -> some View {
        ScrollViewReader { proxy in
            detailScroll(snapshot.metadata, snapshot: snapshot) {
                VStack(alignment: .leading, spacing: 20) {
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
                        seasonsSection(snapshot, isRefreshing: refresh.loading) {
                            requestDetailsRefresh()
                        }
                    }
                }
                .padding(BingeeStyle.gap)
                .padding(.bottom, feedbackMessage == nil ? 16 : 88)
                .frame(maxWidth: 1040)
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Adaptive Hero

    static func backdropHeight(viewportSize: CGSize, safeAreaTop: CGFloat, overlap: CGFloat) -> CGFloat {
        max(
            min(viewportSize.width * 0.55, viewportSize.height * 0.4),
            overlap + safeAreaTop + 16
        )
    }

    private func detailScroll<Content: View>(
        _ metadata: MediaItem.PortableMetadata,
        snapshot: MediaDetailsSnapshot? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let sections = content()
        let backdrop = snapshot?.backdropURL ?? initialBackdrop
        let showBackdrop = backdrop != nil && backdrop != unavailableBackdrop
        return GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 0) {
                    detailHeader(
                        metadata,
                        snapshot: snapshot,
                        backdrop: backdrop,
                        showBackdrop: showBackdrop,
                        viewport: viewport
                    )
                    sections
                }
            }
            .refreshable {
                unavailableBackdrop = nil
                store.refreshProjections()
                await performMetadataRefresh(
                    metadataRefresh,
                    reference: reference,
                    state: $refresh,
                    force: true
                )
            }
            .ignoresSafeArea(edges: showBackdrop ? .top : [])
        }
    }

    private func detailHeader(
        _ metadata: MediaItem.PortableMetadata,
        snapshot: MediaDetailsSnapshot?,
        backdrop: ExactText?,
        showBackdrop: Bool,
        viewport: GeometryProxy
    ) -> some View {
        let kind = metadata.aliases.primary.kind
        let posterWidth = min(viewport.size.width * 0.28, 180)
        let overlap = posterWidth * 0.75
        let topShade = colorScheme == .dark ? Color.black.opacity(0.35) : Color.white.opacity(0.28)
        let backdropHeight = Self.backdropHeight(
            viewportSize: viewport.size,
            safeAreaTop: viewport.safeAreaInsets.top,
            overlap: overlap
        )
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 16))
        let type = kind == .movie ? String(localized: "Movie", locale: locale)
            : String(localized: "TV Series", locale: locale)
        let facts = [
            type,
            metadata.releaseDate.map { String($0.year) },
            metadata.runtime.map { Duration.seconds(Int64($0.value) * 60)
                .formatted(.units(allowed: [.minutes], width: .abbreviated).locale(locale)) }
        ].compactMap { $0 }.joined(separator: " · ")
        let originalTitle: String? = {
            guard let original = metadata.originalTitle, original != metadata.title,
                  !original.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return original.string
        }()
        let hasSubheaderDetails = originalTitle != nil
            || snapshot?.productionStatus != nil
            || snapshot?.seasonCount != nil
            || snapshot?.episodeCount != nil

        return VStack(spacing: 0) {
            if showBackdrop {
                palette.canvas
                    .frame(height: backdropHeight)
                    .overlay {
                        ArtworkLayer(source: backdrop, size: .w780) {
                            unavailableBackdrop = backdrop
                        }
                    }
                    .overlay {
                        LinearGradient(stops: [
                            .init(color: topShade, location: 0),
                            .init(color: topShade.opacity(0.35), location: 0.18),
                            .init(color: .clear, location: 0.4),
                            .init(color: .clear, location: 0.5),
                            .init(color: palette.canvas, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .clipped()
                    .accessibilityHidden(true)
            }

            layout {
                MediaPosterView(kind: kind, title: metadata.title.string, posterURL: metadata.posterURL,
                                artworkSize: .w500, width: posterWidth, cornerRadius: 16)
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: metadata.title.string)
                        .font(BingeeStyle.heading.width(.condensed))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityAction(named: Text("Refresh details")) {
                            requestDetailsRefresh()
                        }
                    Text(verbatim: facts)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let status = snapshot?.trackingStatus {
                        statusPill(status)
                    } else {
                        metadataPill(text: "Not in collection", systemImage: "tray")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 24)
            .padding(.top, showBackdrop ? -overlap : 16)

            if hasSubheaderDetails {
                VStack(alignment: .leading, spacing: 10) {
                    if let originalTitle {
                        Text(verbatim: originalTitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if snapshot?.seasonCount != nil || snapshot?.episodeCount != nil {
                        seriesFacts(status: snapshot?.productionStatus, seasons: snapshot?.seasonCount.map(Int.init),
                                    episodes: snapshot?.episodeCount.map(Int.init))
                            // Same edges as the cards below, wider than the text above.
                            .padding(.horizontal, BingeeStyle.gap - 24)
                    } else if let status = snapshot?.productionStatus {
                        metadataPill(text: LocalizedStringKey(status), systemImage: productionSymbol(status))
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("metadata.status")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 16)
            }
        }
    }

    /// Production status, seasons and episodes side by side, or stacked at accessibility text sizes.
    private func seriesFacts(status: String?, seasons: Int?, episodes: Int?) -> some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))

        func fact(_ text: LocalizedStringKey, systemImage: String) -> some View {
            let tile = stacked
                ? AnyLayout(HStackLayout(spacing: 12))
                : AnyLayout(VStackLayout(spacing: 6))
            return tile {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(BingeeStyle.accent)
                    .frame(minHeight: 26)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .multilineTextAlignment(stacked ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: stacked ? .leading : .center)
            .accessibilityElement(children: .combine)
        }

        return layout {
            if let status {
                fact(LocalizedStringKey(status), systemImage: productionSymbol(status))
                    .accessibilityIdentifier("metadata.status")
            }
            if let seasons {
                fact("\(seasons) seasons", systemImage: "rectangle.stack")
                    .accessibilityIdentifier("metadata.seasons")
            }
            if let episodes {
                fact("\(episodes) episodes", systemImage: "play.rectangle")
                    .accessibilityIdentifier("metadata.episodes")
            }
        }
        .padding(16)
        .bingeeCardSurface(cornerRadius: 20)
    }

    private func productionSymbol(_ status: String) -> String {
        switch ProductionStatus(tmdbStatus: status) {
        case .ended, .released: "checkmark.circle"
        case .returningSeries: "arrow.triangle.2.circlepath"
        case .canceled: "xmark.circle"
        case .inProduction, .postProduction, .pilot: "video"
        case .planned, .rumored: "calendar"
        case .unknown: "info.circle"
        }
    }

    private func metadataPill(text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(palette.surfaceSecondary, in: Capsule())
    }

    private func statusPill(_ status: LibraryTrackingStatus) -> some View {
        Label(status.localizedTitle, systemImage: status.systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(status == .abandoned ? Color.secondary : BingeeStyle.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                (status == .abandoned ? palette.surfaceSecondary : BingeeStyle.accent.opacity(0.15)),
                in: Capsule()
            )
            .accessibilityIdentifier("details.status_badge")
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
                let watchLater = snapshot.kind == .movie
                    ? snapshot.facts.movieViewing == nil
                    : snapshot.seriesProgress?.watchedRegularEpisodeCount == 0
                Button {
                    performMutation {
                        _ = try await store.addToLibrary(reference: snapshot.primaryReference, expecting: snapshot.writeFence)
                        return "Added to your collection"
                    }
                } label: {
                    Label(watchLater ? "Add to Watch Later" : "Add to My Collection", systemImage: "plus.circle.fill")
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
                        .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .bingeeSecondaryButtonStyle()
                    .tint(snapshot.isFavorite ? .pink : BingeeStyle.accent)
                    .controlSize(.regular)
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
                                .frame(maxWidth: .infinity, minHeight: 32)
                        } else {
                            Label("Rate", systemImage: "star")
                                .fontWeight(.semibold)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                .minimumScaleFactor(0.85)
                                .frame(maxWidth: .infinity, minHeight: 32)
                        }
                    }
                    .bingeeSecondaryButtonStyle()
                    .tint(BingeeStyle.accent)
                    .controlSize(.regular)
                    .disabled(isMutating)
                    .accessibilityLabel(
                        snapshot.facts.rating.map { Text("Personal rating \($0.value) out of 10") }
                            ?? Text("Rate this title")
                    )
                    .accessibilityIdentifier("details.rating")
                }
            }

            if snapshot.isInLibrary {
                if snapshot.kind == .tvSeries && !snapshot.isAbandoned {
                    Button {
                        pendingDialog = .abandonSeries
                    } label: {
                        Label("Abandon series", systemImage: "pause.circle")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .bingeeSecondaryButtonStyle()
                    .controlSize(.regular)
                    .disabled(isMutating)
                    .accessibilityIdentifier("details.series.abandon")
                }

                Button(role: .destructive) {
                    pendingDialog = .removeFromLibrary
                } label: {
                    Label("Remove from My Collection", systemImage: "trash")
                        .fontWeight(.semibold)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .bingeeSecondaryButtonStyle()
                .controlSize(.regular)
                .disabled(isMutating)
                .accessibilityLabel(Text("Remove from My Collection"))
                .accessibilityIdentifier("details.remove_from_library")
            }
        }
        .padding(16)
        .bingeeCardSurface(cornerRadius: 20)
    }

    // MARK: - Sheets & Confirmation Dialogs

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
                    await runSheetSave(successMessage: "Viewing date saved", generation: snapshot.restoreGeneration) {
                        _ = try await store.setMovieWatchedDate(
                            .custom(chosen),
                            for: snapshot.primaryReference,
                            expecting: snapshot.writeFence
                        )
                    }
                },
                onClear: {
                    await runSheetSave(successMessage: "Viewing date cleared", generation: snapshot.restoreGeneration) {
                        _ = try await store.clearMovieWatchedDate(
                            for: snapshot.primaryReference,
                            expecting: snapshot.writeFence
                        )
                    }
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
                    await runSheetSave(successMessage: "Completion date saved", generation: snapshot.restoreGeneration) {
                        _ = try await store.setSeriesCompletionDate(
                            .custom(chosen),
                            for: snapshot.primaryReference,
                            expecting: snapshot.writeFence
                        )
                    }
                },
                onClear: {
                    await runSheetSave(successMessage: "Completion date cleared", generation: snapshot.restoreGeneration) {
                        _ = try await store.clearSeriesCompletionDate(
                            for: snapshot.primaryReference,
                            expecting: snapshot.writeFence
                        )
                    }
                }
            )
        }
    }

    private var dialogTitle: LocalizedStringKey {
        switch pendingDialog {
        case .removeFromLibrary:
            "Remove from My Collection?"
        case .abandonSeries:
            "Abandon series?"
        case .removeSeriesCompletion:
            "Remove completion?"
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
            L10n.appName
        }
    }

    @ViewBuilder
    private var dialogMessage: some View {
        switch pendingDialog {
        case .removeFromLibrary:
            Text("Removing this title from your collection also clears its abandoned status. Your rating, favorite, and viewing progress are preserved.")
        case .abandonSeries:
            Text("This moves the series to Abandoned while keeping your watched episodes, rating, and favorite status.")
        case .removeSeriesCompletion:
            Text("Removes the completion of this series and its date. Your watched episodes are kept.")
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
                Button("Remove from My Collection", role: .destructive) {
                    performMutation {
                        _ = try await store.removeFromLibrary(
                            reference: snapshot.primaryReference,
                            expecting: snapshot.writeFence
                        )
                        return "Removed from your collection"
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
            case .removeSeriesCompletion:
                Button("Remove completion", role: .destructive) {
                    performMutation {
                        _ = try await store.removeSeriesCompletion(
                            for: snapshot.primaryReference,
                            expecting: snapshot.writeFence
                        )
                        return "Completion removed"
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

    private func previewContent(_ metadata: MediaItem.PortableMetadata, fence: WriteFence) -> some View {
        let kind = metadata.aliases.primary.kind
        let primaryRowLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))

        return detailScroll(metadata) {
            VStack(alignment: .leading, spacing: 20) {
                RefreshFailure(state: $refresh)
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        performMutation {
                            _ = try await store.addToLibrary(metadata: metadata, expecting: fence)
                            return "Added to your collection"
                        }
                    } label: {
                        Label("Add to Watch Later", systemImage: "plus.circle.fill")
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
                                    _ = try await store.addFavorite(metadata: metadata, expecting: fence)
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
                                _ = try await store.markMovieWatched(metadata: metadata, watchedDate: nil, expecting: fence)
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

    // MARK: - Empty / Error States

    private var missingView: some View {
        ContentUnavailableView {
            Label("Title unavailable offline", systemImage: reference.kind == .tvSeries ? "tv" : "film")
        } description: {
            Text("This title is not currently stored in your local collection.")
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

    func toggleEpisodeWatched(_ episode: MediaDetailsEpisode, snapshot: MediaDetailsSnapshot) {
        if episode.isWatched {
            performMutation {
                _ = try await store.markEpisodeUnwatched(
                    reference: episode.reference,
                    expecting: snapshot.writeFence
                )
                return "Episode marked as unwatched"
            }
        } else {
            runMutation(generation: snapshot.restoreGeneration) {
                let result = try await store.markEpisodeWatched(
                    reference: episode.reference,
                    expecting: snapshot.writeFence
                )
                if result.didInsert {
                    return ("Episode marked as watched", result.undoToken)
                }
                return ("Episode already marked as watched", nil)
            }
        }
    }

    private func performUndo(_ token: EpisodeMarkUndoToken) {
        runMutation(generation: token.restoreGeneration, refreshOnError: false) {
            let outcome = try await store.undoEpisodeMark(token)
            if case .undone = outcome {
                return ("Mark undone", nil)
            }
            return ("Unable to undo. Your progress changed.", nil)
        }
    }

    func performMutation(_ operation: @escaping () async throws -> LocalizedStringKey) {
        runMutation(generation: displayedFence?.generation) {
            (try await operation(), nil)
        }
    }

    private func runMutation(
        generation: Int64?,
        refreshOnError: Bool = true,
        _ operation: @escaping () async throws -> (LocalizedStringKey, EpisodeMarkUndoToken?)
    ) {
        Task {
            guard !isMutating else { return }
            isMutating = true
            defer { isMutating = false }
            do {
                let (message, undo) = try await operation()
                await refreshSnapshotImmediately()
                setFeedback(message, undo: undo, generation: generation)
            } catch {
                if !Task.isCancelled {
                    if refreshOnError { await refreshSnapshotImmediately() }
                    setFeedback(PersonalTrackingErrorPresentation.message(for: error), generation: generation)
                }
            }
        }
    }

    private func runSheetSave(
        successMessage: LocalizedStringKey,
        generation: Int64?,
        _ operation: () async throws -> Void
    ) async -> LocalizedStringKey? {
        do {
            try await operation()
            await refreshSnapshotImmediately()
            setFeedback(successMessage, generation: generation)
            return nil
        } catch {
            await refreshSnapshotImmediately()
            return PersonalTrackingErrorPresentation.message(for: error)
        }
    }

    private func resetEdits() {
        expandedSeasons.removeAll()
        displayedEpisodeCounts.removeAll()
        hasInitializedSeasonExpansion = false
        pendingDialog = nil
        activeDateSheet = nil
        isShowingRatingSheet = false
        refresh = RefreshPresentation()
        clearFeedback()
    }

    func requestDetailsRefresh() {
        guard !refresh.loading else { return }
        unavailableBackdrop = nil
        store.refreshProjections()
        refresh.request(force: true)
    }

    private func apply(_ state: FencedValue<MediaDetailsSnapshot?>) {
        guard displayedFence?.accepts(state.fence, reset: resetEdits) != false else { return }
        displayedFence = state.fence
        if let next = state.value {
            if currentSnapshot != next { loadState = .loaded(next) }
        } else {
            if currentSnapshot != nil { resetEdits() }
            // The final list removal can prune a title while its picker is still open.
            if let metadata = initialMetadata ?? listSelection?.metadata {
                loadState = .preview(metadata)
            } else {
                loadState = .missing
            }
        }
    }

    private func refreshSnapshotImmediately() async {
        if let fresh = try? await store.mediaDetailsState(for: reference) {
            apply(fresh)
        }
    }

    private func setFeedback(_ message: LocalizedStringKey, undo: EpisodeMarkUndoToken? = nil, generation: Int64?) {
        guard displayedFence?.generation == generation else { return }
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
