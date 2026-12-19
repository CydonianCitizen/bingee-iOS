import SwiftUI

/// Native Your Bingee dashboard (M3.08).
/// Uses the combined statistics and collections snapshot
/// for accurate single-snapshot counts and 7-item Watching/Favorites poster previews,
/// plus Viewing History and a Statistics destination.
struct YourBingeeView: View {
    @Environment(\.palette) private var palette
    let store: PersonalTrackingStore
    let onOpenSearch: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Environment(\.locale) private var locale
    @State private var statistics: ViewingStatistics?
    @State private var failed = false
    @State private var retryCount = 0

    private var wideLayout: Bool {
        horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
    }

    private var shortcutColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: 12)]
        }
        let count = wideLayout ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    var body: some View {
        Group {
            if failed {
                errorView
            } else if let preview = statistics?.dashboard {
                dashboardContent(preview)
            } else {
                StatusMessage(error: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
        .navigationTitle(L10n.yourBingeeTitle)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: ShellNavigation.Route.settings) {
                    Label(L10n.settingsTitle, systemImage: "gearshape")
                }
                .accessibilityIdentifier("your_bingee.settings_button")
            }
        }
        .task(id: retryCount) {
            do {
                for try await value in store.observeViewing(dashboard: true) {
                    guard !Task.isCancelled else { return }
                    statistics = value
                }
            } catch {
                if !Task.isCancelled {
                    failed = true
                    statistics = nil
                }
            }
        }
    }

    private func isLibraryCompletelyEmpty(_ preview: CollectionsDashboardPreview) -> Bool {
        preview.counts.watching == 0
            && preview.counts.watchLater == 0
            && preview.counts.watched == 0
            && preview.counts.favorites == 0
            && preview.counts.abandoned == 0
    }

    private func dashboardContent(_ preview: CollectionsDashboardPreview) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if isLibraryCompletelyEmpty(preview) {
                    emptyLibraryCard
                }

                if !preview.watching.isEmpty {
                    posterShelfSection(
                        title: "Watching",
                        count: preview.counts.watching,
                        items: preview.watching,
                        destination: .collection(.watching),
                        accessibilityPrefix: "your_bingee.watching"
                    )
                }

                collectionShortcutsSection(preview)

                if !preview.favorites.isEmpty {
                    posterShelfSection(
                        title: "Favorites",
                        count: preview.counts.favorites,
                        items: preview.favorites,
                        destination: .collection(.favorites),
                        accessibilityPrefix: "your_bingee.favorites"
                    )
                }

                insightsSection
                if let statistics { activityPreview(statistics) }
            }
            .padding(BingeeStyle.gap)
            .padding(.bottom, 20)
            .frame(maxWidth: 1120)
            .frame(maxWidth: .infinity)
        }
        .refreshable {
            store.refreshProjections()
        }
    }

    // MARK: - Empty Library Card

    private var emptyLibraryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles.tv")
                    .font(.title2)
                    .foregroundStyle(BingeeStyle.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your collection is empty")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(L10n.yourBingeeEmptySubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                onOpenSearch()
            } label: {
                Label("Go to Search", systemImage: "magnifyingglass")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .bingeeProminentButtonStyle()
            .tint(BingeeStyle.accent)
            .foregroundStyle(BingeeStyle.accentForeground)
            .controlSize(.large)
            .accessibilityIdentifier("your_bingee.open_search")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bingeeCardSurface(cornerRadius: 20)
    }

    // MARK: - Poster Preview Shelves (7-item M2.3 policy)

    private func posterShelfSection(
        title: LocalizedStringKey,
        count: Int,
        items: [CollectionItem],
        destination: ShellNavigation.Route,
        accessibilityPrefix: String
    ) -> some View {
        let headerLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        return VStack(alignment: .leading, spacing: 12) {
            headerLayout {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    countBadge(count)
                }
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: 8)
                }
                NavigationLink(value: destination) {
                    HStack(spacing: 4) {
                        Text("See all")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .secondaryActionTarget()
                    .foregroundStyle(BingeeStyle.accent)
                }
                .accessibilityIdentifier("\(accessibilityPrefix).see_all")
            }

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        posterPreviewCard(item)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func posterPreviewCard(_ item: CollectionItem) -> some View {
        let cardWidth: CGFloat = dynamicTypeSize.isAccessibilitySize ? 210 : (wideLayout ? 136 : 118)

        return NavigationLink(value: ShellNavigation.Route.title(item.primaryReference, item.title.string)) {
            VStack(alignment: .leading, spacing: 8) {
                MediaPosterView(
                    kind: item.kind,
                    title: item.title.string,
                    posterURL: item.posterURL,
                    width: cardWidth,
                    cornerRadius: 14
                )

                Text(verbatim: item.title.string)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.leading)

                if let progress = item.progressFraction, item.kind == .tvSeries {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: progress.ratio)
                            .tint(BingeeStyle.accent)
                        Text(verbatim: "\(progress.watched)/\(progress.total)")
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                } else if let rating = item.rating {
                    Label {
                        Text("\(Int(rating.value))/10")
                            .monospacedDigit()
                    } icon: {
                        Image(systemName: "star.fill")
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(BingeeStyle.accent)
                } else if !item.isInLibrary && item.isFavorite {
                    Text("Favorite only")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.pink)
                }
            }
            .frame(width: cardWidth, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("your_bingee.preview.\(item.primaryReference.kind.rawValue).\(item.primaryReference.identifier.canonical.string)")
    }

    // MARK: - Collection Shortcuts Grid

    private func collectionShortcutsSection(_ preview: CollectionsDashboardPreview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Collections")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            LazyVGrid(columns: shortcutColumns, spacing: 12) {
                ForEach(CollectionKind.allCases, id: \.self) { collection in
                    collectionShortcutTile(collection, count: preview.counts[collection])
                }
            }
        }
    }

    private func collectionShortcutTile(_ collection: CollectionKind, count: Int) -> some View {
        NavigationLink(value: ShellNavigation.Route.collection(collection)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    Image(systemName: collection.systemImage)
                        .font(.title3)
                        .foregroundStyle(collection == .favorites ? Color.pink : BingeeStyle.accent)
                        .accessibilityHidden(true)
                    Spacer(minLength: 8)
                    Text(count, format: .number)
                        .font(.title3.bold())
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(collection.localizedTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .bingeeCardSurface(cornerRadius: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("your_bingee.shortcut.\(collection.rawValue)")
    }

    // MARK: - History and Statistics

    private func activityPreview(_ data: ViewingStatistics) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Watched movies", value: data.lifetime.movies.count.formatted(.number.locale(locale)))
            LabeledContent("Completed series", value: data.completedSeries.formatted(.number.locale(locale)))
            LabeledContent("Regular episodes", value: data.lifetime.episodes.count.formatted(.number.locale(locale)))
            LabeledContent("Known watch time", value: watchDuration(data.lifetime.totalMinutes, locale: locale))
                .font(.headline)
            if data.lifetime.incomplete {
                Label("Watch time is incomplete", systemImage: "exclamationmark.circle")
            }
            ForEach([TasteScope.movies, .series], id: \.self) { scope in
                Divider()
                Text(scope == .movies ? "Top movie genres" : "Top series genres")
                    .font(.headline)
                if let ranking = data.taste[scope] {
                    ForEach(ranking.preview) { genre in
                        GenreRow(genre: genre)
                    }
                } else {
                    Text("No genres available").foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal)
    }

    private var insightsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Activity & insights")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                milestoneRow(
                    title: "Viewing History",
                    subtitle: "Chronological timeline of movies and episodes",
                    systemImage: "clock.arrow.circlepath",
                    route: .history,
                    identifier: "your_bingee.history_tile"
                )
                Divider()
                    .padding(.leading, 58)
                milestoneRow(
                    title: "Statistics",
                    subtitle: "Watch time and monthly activity",
                    systemImage: "chart.bar.xaxis",
                    route: .statistics,
                    identifier: "your_bingee.statistics_tile"
                )
            }
            .bingeeCardSurface(cornerRadius: 18)
        }
    }

    private func milestoneRow(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        systemImage: String,
        route: ShellNavigation.Route,
        identifier: String
    ) -> some View {
        NavigationLink(value: route) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(BingeeStyle.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                    }
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func countBadge(_ count: Int) -> some View {
        Text(count, format: .number)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(palette.surfaceSecondary, in: Capsule())
    }

    private var errorView: some View {
        ContentUnavailableView {
            Label("Unable to load your collection.", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Check your local storage and try again.")
        } actions: {
            Button {
                failed = false
                retryCount += 1
            } label: {
                Text("Retry")
                    .secondaryActionTarget()
            }
            .bingeeProminentButtonStyle()
            .tint(BingeeStyle.accent)
            .foregroundStyle(BingeeStyle.accentForeground)
            .accessibilityIdentifier("your_bingee.retry")
        }
        .padding()
    }
}
