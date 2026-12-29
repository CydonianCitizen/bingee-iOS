import Foundation
import SwiftUI

extension CollectionKind {
    var localizedTitle: LocalizedStringKey {
        switch self {
        case .watching: "Watching"
        case .watchLater: "Watch Later"
        case .watched: "Watched"
        case .favorites: "Favorites"
        case .abandoned: "Abandoned"
        }
    }

    var systemImage: String {
        switch self {
        case .watching: "play.circle.fill"
        case .watchLater: "bookmark.fill"
        case .watched: "checkmark.circle.fill"
        case .favorites: "heart.fill"
        case .abandoned: "pause.circle.fill"
        }
    }

    var emptyDescription: LocalizedStringKey {
        switch self {
        case .watching:
            "Series you are actively watching will appear here."
        case .watchLater:
            "Titles in your collection that you haven't started yet will appear here."
        case .watched:
            "Completed movies and series will appear here."
        case .favorites:
            "Titles you mark as favorites will appear here, even if they are not in your collection."
        case .abandoned:
            "Series you choose to pause or abandon will appear here."
        }
    }
}

extension CollectionSortOrder {
    var localizedTitle: LocalizedStringKey {
        switch self {
        case .recentlyAddedDescending: "Recently added"
        case .titleAscending: "Title (A–Z)"
        case .ratingDescending: "Personal rating"
        case .progressDescending: "Progress"
        }
    }
}

extension CollectionMediaFilter {
    var localizedTitle: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .moviesOnly: "Movies"
        case .seriesOnly: "TV Series"
        }
    }
}

/// Native offline Collection destination for Watching, Watch Later, Watched, Favorites, and Abandoned (M3.08).
/// Reuses `CollectionProjectionPolicy`, `CollectionDisplayModePolicy`, and `PersonalTrackingStore`.
struct CollectionDetailView: View {
    @Environment(\.palette) private var palette
    let collection: CollectionKind
    let store: PersonalTrackingStore

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dateFormat) private var dateFormat

    @State private var snapshot: CollectionScreenSnapshot?
    @State private var failed = false
    @State private var retryCount = 0

    @State private var mediaFilter: CollectionMediaFilter = .all
    @State private var searchQuery = ""
    @State private var sortOrder: CollectionSortOrder = .recentlyAddedDescending
    @State private var ephemeralDisplayMode: PortablePreferences.DisplayMode = .list

    @State private var isMutating = false
    @State private var feedbackMessage: LocalizedStringKey?
    @State private var ratingTarget: CollectionItem?
    @State private var pendingDialog: ConfirmationKind?

    private enum ConfirmationKind: Identifiable {
        case removeFromLibrary(CollectionItem)
        case abandonSeries(CollectionItem)

        var id: String {
            switch self {
            case .removeFromLibrary(let item): "remove.\(item.primaryReference.kind.rawValue).\(item.primaryReference.identifier.canonical.string)"
            case .abandonSeries(let item): "abandon.\(item.primaryReference.identifier.canonical.string)"
            }
        }
    }

    private var activeFilter: CollectionFilter {
        CollectionFilter(
            mediaFilter: CollectionDisplayModePolicy.supportsMediaFilter(for: collection) ? mediaFilter : .all,
            searchQuery: searchQuery,
            sort: sortOrder
        )
    }

    private func displayMode(for snapshot: CollectionScreenSnapshot) -> PortablePreferences.DisplayMode {
        CollectionDisplayModePolicy.effectiveDisplayMode(
            for: collection,
            mediaFilter: activeFilter.mediaFilter,
            portableModes: snapshot.displayModes,
            ephemeralMode: ephemeralDisplayMode
        )
    }

    private var gridColumns: [GridItem] {
        Self.gridColumns(horizontalSizeClass: horizontalSizeClass, dynamicTypeSize: dynamicTypeSize)
    }

    static func gridColumns(horizontalSizeClass: UserInterfaceSizeClass?, dynamicTypeSize: DynamicTypeSize) -> [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: 14)]
        }
        let minWidth: CGFloat = horizontalSizeClass == .regular ? 180 : 152
        return [GridItem(.adaptive(minimum: minWidth, maximum: 240), spacing: 14)]
    }

    var body: some View {
        Group {
            if failed {
                errorView
            } else if let snapshot {
                content(snapshot)
            } else {
                StatusMessage(error: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
        .navigationTitle(collection.localizedTitle)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchQuery,
            placement: .navigationBarDrawer(displayMode: .automatic),
            prompt: Text("Filter by title or original title")
        )
        .toolbar {
            if let snapshot {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    sortMenu
                    displayModeToggle(snapshot)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let feedbackMessage {
                TrackingFeedbackToast(
                    message: feedbackMessage,
                    undoAction: nil,
                    dismissAction: clearFeedback,
                    isBusy: isMutating,
                    accessibilityPrefix: "collection"
                )
            }
        }
        .sheet(item: $ratingTarget) { item in
            if let snapshot {
                RatingPickerSheet(
                    title: item.title.string,
                    currentRating: item.rating?.value,
                    onSave: { value in
                        await runSheetSave(successMessage: "Rating saved", generation: snapshot.restoreGeneration) {
                            _ = try await store.setRating(value, for: item.primaryReference, expecting: snapshot.writeFence)
                        }
                    },
                    onRemove: {
                        await runSheetSave(successMessage: "Rating removed", generation: snapshot.restoreGeneration) {
                            _ = try await store.removeRating(for: item.primaryReference, expecting: snapshot.writeFence)
                        }
                    }
                )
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
                for try await value in store.observeCollectionScreen() {
                    guard !Task.isCancelled else { return }
                    apply(value)
                }
            } catch {
                if !Task.isCancelled {
                    failed = true
                    snapshot = nil
                    clearFeedback()
                }
            }
        }
    }

    // MARK: - Content

    private func content(_ snapshot: CollectionScreenSnapshot) -> some View {
        let allInCollection = snapshot.collections[collection]
        let filteredItems = snapshot.collections.items(in: collection, filter: activeFilter)
        let currentMode = displayMode(for: snapshot)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if CollectionDisplayModePolicy.supportsMediaFilter(for: collection) {
                    Picker("Filter by type", selection: $mediaFilter) {
                        ForEach(CollectionMediaFilter.allCases, id: \.self) { option in
                            Text(option.localizedTitle).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("collection.media_filter")
                }

                if !allInCollection.isEmpty {
                    HStack {
                        Text("\(filteredItems.count) of \(allInCollection.count) titles")
                            .font(.footnote.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(sortOrder.localizedTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if allInCollection.isEmpty {
                    ContentUnavailableView {
                        Label(collection.localizedTitle, systemImage: collection.systemImage)
                    } description: {
                        Text(collection.emptyDescription)
                    }
                    .padding(.vertical, 32)
                } else if filteredItems.isEmpty {
                    ContentUnavailableView.search(text: searchQuery)
                        .padding(.vertical, 24)
                } else if currentMode == .grid {
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        ForEach(filteredItems) { item in
                            gridCard(item, snapshot: snapshot)
                        }
                    }
                    .accessibilityIdentifier("collection.grid")
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(filteredItems) { item in
                            listRow(item, snapshot: snapshot)
                        }
                    }
                    .accessibilityIdentifier("collection.list")
                }
            }
            .padding(BingeeStyle.gap)
            .padding(.bottom, feedbackMessage == nil ? 16 : 88)
            .frame(maxWidth: currentMode == .grid ? 1120 : 512)
            .frame(maxWidth: .infinity)
        }
        .refreshable {
            store.refreshProjections()
        }
    }

    // MARK: - List Row & Grid Card

    private func listRow(_ item: CollectionItem, snapshot: CollectionScreenSnapshot) -> some View {
        let rowLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))

        return HStack(alignment: .center, spacing: 8) {
            NavigationLink(value: ShellNavigation.Route.title(item.primaryReference, item.title.string)) {
                rowLayout {
                    MediaPosterView(
                        kind: item.kind,
                        title: item.title.string,
                        posterURL: item.posterURL,
                        width: 58,
                        cornerRadius: 10
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: item.title.string)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)

                        if let original = item.originalTitle,
                           !original.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           original != item.title
                        {
                            Text(verbatim: original.string)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        }

                        itemMetadataChips(item)
                        itemProgressLine(item)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Opens title details"))
            .accessibilityIdentifier("collection.item.\(item.primaryReference.kind.rawValue).\(item.primaryReference.identifier.canonical.string)")

            itemActionsMenu(item, snapshot: snapshot)
        }
        .padding(14)
        .bingeeCardSurface(cornerRadius: 18)
        .contextMenu {
            itemMenuButtons(item, snapshot: snapshot)
        }
    }

    private func gridCard(_ item: CollectionItem, snapshot: CollectionScreenSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                NavigationLink(value: ShellNavigation.Route.title(item.primaryReference, item.title.string)) {
                    VStack(alignment: .leading, spacing: 8) {
                        MediaPosterView(
                            kind: item.kind,
                            title: item.title.string,
                            posterURL: item.posterURL,
                            width: dynamicTypeSize.isAccessibilitySize ? 110 : 128,
                            cornerRadius: 12
                        )
                        .frame(maxWidth: .infinity)

                        Text(verbatim: item.title.string)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)

                        itemMetadataChips(item)
                        itemProgressLine(item)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Opens title details"))
                .accessibilityIdentifier("collection.item.\(item.primaryReference.kind.rawValue).\(item.primaryReference.identifier.canonical.string)")

                itemActionsMenu(item, snapshot: snapshot)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .bingeeCardSurface(cornerRadius: 18)
        .contextMenu {
            itemMenuButtons(item, snapshot: snapshot)
        }
    }

    @ViewBuilder
    private func itemMetadataChips(_ item: CollectionItem) -> some View {
        WrappingChipLayout(horizontalSpacing: 6, verticalSpacing: 4) {
            Text(item.kind == .movie ? "Movie" : "TV Series")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(palette.surfaceSecondary, in: Capsule())

            if let releaseDate = item.releaseDate {
                Text(verbatim: "\(releaseDate.year)")
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if !item.isInLibrary && item.isFavorite {
                Text("Favorite only")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.pink)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.pink.opacity(0.12), in: Capsule())
            }

            if let rating = item.rating {
                Label {
                    Text("\(Int(rating.value))/10")
                        .monospacedDigit()
                } icon: {
                    Image(systemName: "star.fill")
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(BingeeStyle.accent)
            }

            if item.isFavorite && collection != .favorites {
                Image(systemName: "heart.fill")
                    .font(.caption2)
                    .foregroundStyle(.pink)
                    .accessibilityLabel(Text("Favorite"))
            }
        }
    }

    @ViewBuilder
    private func itemProgressLine(_ item: CollectionItem) -> some View {
        if item.kind == .tvSeries {
            if let progress = item.progressFraction {
                HStack(spacing: 8) {
                    ProgressView(value: progress.ratio)
                        .tint(BingeeStyle.accent)
                    Text(verbatim: "\(progress.watched)/\(progress.total)")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else if let series = item.seriesProgress, series.watchedRegularEpisodeCount > 0 {
                Text("\(series.watchedRegularEpisodeCount) episodes watched")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let viewing = item.movieViewing {
            if let effectiveDay = viewing.watchedDate ?? viewing.watchedAt.civilDate(in: store.timeZone()) {
                let formatted = dateFormat.string(from: effectiveDay)
                Text("Watched \(formatted)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Toolbar & Contextual Actions

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $sortOrder) {
                ForEach(CollectionSortOrder.allCases, id: \.self) { order in
                    Text(order.localizedTitle).tag(order)
                }
            }
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        .accessibilityIdentifier("collection.sort_menu")
    }

    private func displayModeToggle(_ snapshot: CollectionScreenSnapshot) -> some View {
        let mode = displayMode(for: snapshot)
        let targetMode: PortablePreferences.DisplayMode = mode == .list ? .grid : .list

        return Button {
            toggleDisplayMode(to: targetMode, snapshot: snapshot)
        } label: {
            Label(
                targetMode == .grid ? "Switch to grid view" : "Switch to list view",
                systemImage: targetMode == .grid ? "square.grid.2x2" : "list.bullet"
            )
        }
        .disabled(isMutating)
        .accessibilityIdentifier("collection.display_mode_toggle")
    }

    private func itemActionsMenu(_ item: CollectionItem, snapshot: CollectionScreenSnapshot) -> some View {
        Menu {
            itemMenuButtons(item, snapshot: snapshot)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(isMutating)
        .accessibilityLabel(Text("Actions for \(item.title.string)"))
        .accessibilityIdentifier("collection.item.menu.\(item.primaryReference.kind.rawValue).\(item.primaryReference.identifier.canonical.string)")
    }

    @ViewBuilder
    private func itemMenuButtons(_ item: CollectionItem, snapshot: CollectionScreenSnapshot) -> some View {
        Button {
            performMutation {
                let updated = try await store.toggleFavorite(
                    reference: item.primaryReference,
                    expecting: snapshot.writeFence
                )
                return updated != nil ? "Added to Favorites" : "Removed from Favorites"
            }
        } label: {
            Label(
                item.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                systemImage: item.isFavorite ? "heart.slash" : "heart"
            )
        }

        Button {
            ratingTarget = item
        } label: {
            Label(
                item.rating != nil ? "Edit rating" : "Rate title",
                systemImage: "star"
            )
        }

        if item.kind == .movie {
            if item.movieViewing != nil {
                Button {
                    performMutation {
                        _ = try await store.markMovieUnwatched(
                            for: item.primaryReference,
                            expecting: snapshot.writeFence
                        )
                        return "Marked as unwatched"
                    }
                } label: {
                    Label("Mark as unwatched", systemImage: "xmark.circle")
                }
            } else {
                Button {
                    performMutation {
                        _ = try await store.markMovieWatched(
                            reference: item.primaryReference,
                            watchedDate: nil,
                            expecting: snapshot.writeFence
                        )
                        return "Marked as watched"
                    }
                } label: {
                    Label("Mark as watched", systemImage: "checkmark.circle")
                }
            }
        } else if item.isInLibrary {
            if item.isAbandoned {
                Button {
                    performMutation {
                        _ = try await store.resumeSeries(
                            reference: item.primaryReference,
                            expecting: snapshot.writeFence
                        )
                        return "Series resumed"
                    }
                } label: {
                    Label("Resume series", systemImage: "play.fill")
                }
            } else {
                Button {
                    pendingDialog = .abandonSeries(item)
                } label: {
                    Label("Abandon series", systemImage: "pause.circle")
                }
            }
        }

        Divider()

        if item.isInLibrary {
            Button(role: .destructive) {
                pendingDialog = .removeFromLibrary(item)
            } label: {
                Label("Remove from My Collection", systemImage: "trash")
            }
        } else {
            Button {
                performMutation {
                    _ = try await store.addToLibrary(
                        reference: item.primaryReference,
                        expecting: snapshot.writeFence
                    )
                    return "Added to your collection"
                }
            } label: {
                Label("Add to My Collection", systemImage: "plus.circle")
            }
        }
    }

    // MARK: - Dialogs

    private var dialogTitle: LocalizedStringKey {
        switch pendingDialog {
        case .removeFromLibrary: "Remove from My Collection?"
        case .abandonSeries: "Abandon series?"
        case nil: L10n.appName
        }
    }

    @ViewBuilder
    private var dialogMessage: some View {
        switch pendingDialog {
        case .removeFromLibrary:
            Text("Removing this title from your collection also clears its abandoned status. Your rating, favorite, and viewing progress are preserved.")
        case .abandonSeries:
            Text("This moves the series to Abandoned while keeping your watched episodes, rating, and favorite status.")
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private var dialogActions: some View {
        if let snapshot, let dialog = pendingDialog {
            switch dialog {
            case .removeFromLibrary(let item):
                Button("Remove from My Collection", role: .destructive) {
                    performMutation {
                        _ = try await store.removeFromLibrary(
                            reference: item.primaryReference,
                            expecting: snapshot.writeFence
                        )
                        return "Removed from your collection"
                    }
                }
            case .abandonSeries(let item):
                Button("Abandon series", role: .destructive) {
                    performMutation {
                        _ = try await store.abandonSeries(
                            reference: item.primaryReference,
                            expecting: snapshot.writeFence
                        )
                        return "Series moved to Abandoned"
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var errorView: some View {
        ContentUnavailableView {
            Label("Unable to load your collection.", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Check your local storage and try again.")
        } actions: {
            Button("Retry") {
                failed = false
                retryCount += 1
            }
            .bingeeProminentButtonStyle()
            .tint(BingeeStyle.accent)
            .foregroundStyle(BingeeStyle.accentForeground)
            .accessibilityIdentifier("collection.retry")
        }
        .padding()
    }

    // MARK: - Mutations

    private func toggleDisplayMode(
        to targetMode: PortablePreferences.DisplayMode,
        snapshot: CollectionScreenSnapshot
    ) {
        let slots = CollectionDisplayModePolicy.portableSlots(
            for: collection,
            mediaFilter: activeFilter.mediaFilter
        )
        ephemeralDisplayMode = targetMode
        guard !slots.isEmpty else { return }

        let updates = slots.map { ($0, targetMode) }
        performMutation(generation: snapshot.restoreGeneration) {
            _ = try await store.setCollectionDisplayModes(updates, expecting: snapshot.writeFence)
            return nil
        }
    }

    private func performMutation(
        generation: Int64? = nil,
        _ operation: @escaping () async throws -> LocalizedStringKey?
    ) {
        let generation = generation ?? self.snapshot?.restoreGeneration
        Task {
            guard !isMutating else { return }
            isMutating = true
            defer { isMutating = false }
            do {
                let message = try await operation()
                await refreshSnapshotImmediately()
                if let message {
                    setFeedback(message, generation: generation)
                }
            } catch {
                if !Task.isCancelled {
                    await refreshSnapshotImmediately()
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

    private func apply(_ value: CollectionScreenSnapshot) {
        guard snapshot?.writeFence.accepts(value.writeFence, reset: {
            pendingDialog = nil
            ratingTarget = nil
            clearFeedback()
        }) != false else { return }
        if snapshot != value { snapshot = value }
    }

    private func refreshSnapshotImmediately() async {
        if let fresh = try? await store.collectionScreenSnapshot() {
            apply(fresh)
        }
    }

    private func setFeedback(_ message: LocalizedStringKey, generation: Int64?) {
        guard self.snapshot?.restoreGeneration == generation else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            feedbackMessage = message
        }
    }

    private func clearFeedback() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            feedbackMessage = nil
        }
    }
}
