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
    @State private var statistics: DashboardSnapshot?
    @State private var failed = false
    @State private var retryCount = 0

    private var shortcutColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        Group {
            if failed {
                errorView
            } else if let preview = statistics {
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
                    Image(systemName: "gearshape")
                }
                .accessibilityIdentifier("your_bingee.settings_button")
                .accessibilityLabel(L10n.settingsTitle)
            }
        }
        .task(id: retryCount) {
            do {
                for try await value in store.observeDashboard() {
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

    private func isLibraryCompletelyEmpty(_ preview: DashboardSnapshot) -> Bool {
        preview.lists.isEmpty
            && preview.counts.watching == 0
            && preview.counts.watchLater == 0
            && preview.counts.watched == 0
            && preview.counts.favorites == 0
            && preview.counts.abandoned == 0
    }

    private func dashboardContent(_ preview: DashboardSnapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if isLibraryCompletelyEmpty(preview) {
                    emptyLibraryCard
                }

                if !preview.watching.isEmpty {
                    posterShelfSection(
                        title: "Watching",
                        count: preview.counts.watching,
                        items: preview.watching,
                        destination: .collection(.watching),
                        accessibilityPrefix: "your_bingee.watching",
                        cardWidth: posterCardWidth,
                        posterCornerRadius: 16,
                        titleFont: .body.weight(.semibold),
                        titleLineLimit: 2,
                        contentSpacing: 8
                    )
                }

                collectionShortcutsSection(preview)
                listShelf(preview.lists)

                if !preview.favorites.isEmpty {
                    posterShelfSection(
                        title: "Favorites",
                        count: preview.counts.favorites,
                        items: preview.favorites,
                        destination: .collection(.favorites),
                        accessibilityPrefix: "your_bingee.favorites",
                        cardWidth: posterCardWidth,
                        posterCornerRadius: 12,
                        titleFont: .subheadline.weight(.medium),
                        titleLineLimit: 2,
                        contentSpacing: 4
                    )
                }

                insightsSection(preview)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 24)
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
        items: [DashboardPoster],
        destination: ShellNavigation.Route,
        accessibilityPrefix: String,
        cardWidth: CGFloat,
        posterCornerRadius: CGFloat,
        titleFont: Font,
        titleLineLimit: Int,
        contentSpacing: CGFloat
    ) -> some View {
        let headerLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        return VStack(alignment: .leading, spacing: 12) {
            headerLayout {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(BingeeStyle.onSurface)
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
                    .foregroundStyle(BingeeStyle.primary)
                }
                .accessibilityIdentifier("\(accessibilityPrefix).see_all")
            }

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        posterPreviewCard(
                            item,
                            cardWidth: cardWidth,
                            cornerRadius: posterCornerRadius,
                            titleFont: titleFont,
                            titleLineLimit: titleLineLimit,
                            contentSpacing: contentSpacing
                        )
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func posterPreviewCard(
        _ item: DashboardPoster,
        cardWidth: CGFloat,
        cornerRadius: CGFloat,
        titleFont: Font,
        titleLineLimit: Int,
        contentSpacing: CGFloat
    ) -> some View {
        return NavigationLink(value: ShellNavigation.Route.title(item.primaryReference, item.title.string)) {
            VStack(alignment: .leading, spacing: contentSpacing) {
                MediaPosterView(
                    kind: item.kind,
                    title: item.title.string,
                    posterURL: item.posterURL,
                    width: cardWidth,
                    cornerRadius: cornerRadius,
                    placeholderColor: palette.surfaceContainerLow
                )
                .frame(width: cardWidth, height: cardWidth * 1.5)
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(palette.outlineVariant, lineWidth: 1)
                }
                Text(verbatim: item.title.string)
                    .font(titleFont)
                    .foregroundStyle(BingeeStyle.onSurface)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : titleLineLimit)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: cardWidth, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("your_bingee.preview.\(item.primaryReference.kind.rawValue).\(item.primaryReference.identifier.canonical.string)")
    }

    private var posterCardWidth: CGFloat {
        if dynamicTypeSize.isAccessibilitySize { return 210 }
        return horizontalSizeClass == .regular ? 160 : 136
    }

    // MARK: - Collection Shortcuts Grid

    private func collectionShortcutsSection(_ preview: DashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Collections")
                .font(.title2.weight(.semibold))
                .foregroundStyle(BingeeStyle.onSurface)
                .accessibilityAddTraits(.isHeader)

            LazyVGrid(columns: shortcutColumns, spacing: 12) {
                ForEach(CollectionKind.allCases.filter { $0 != .abandoned }, id: \.self) { collection in
                    collectionShortcutTile(collection, count: preview.counts[collection])
                }
            }

            collectionShortcutTile(.abandoned, count: preview.counts.abandoned)
                .frame(maxWidth: .infinity)
        }
    }

    private func listShelf(_ lists: [ListSummary]) -> some View {
        let width: CGFloat = horizontalSizeClass == .regular ? 152 : 116
        let header = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        return VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: ShellNavigation.Route.customLists) {
                header {
                    Text("My Lists")
                        .font(.title2.bold())
                        .foregroundStyle(BingeeStyle.onSurface)
                    if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                    HStack(spacing: 4) {
                        if !lists.isEmpty { Text("See all") }
                        Image(systemName: "chevron.forward").font(.caption.bold())
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BingeeStyle.primary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("your_bingee.lists")

            if !lists.isEmpty {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(lists) { list in
                            NavigationLink(value: ShellNavigation.Route.customList(list.id)) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ListCover(posters: list.cover, width: width)
                                    Text(verbatim: list.name.text.string)
                                        .font(.headline)
                                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text("\(list.count) titles")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                    if let percent = list.percent { ListProgressLine(percent: percent) }
                                }
                                .multilineTextAlignment(.leading)
                                .containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in
                                    dynamicTypeSize.isAccessibilitySize ? min(length, 480) : width
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("your_bingee.list")
                        }
                    }
                }
                .accessibilityIdentifier("your_bingee.list_shelf")
            }
        }
    }

    private func collectionShortcutTile(_ collection: CollectionKind, count: Int) -> some View {
        NavigationLink(value: ShellNavigation.Route.collection(collection)) {
            collectionCard(
                title: Text(collection.localizedTitle),
                count: count,
                icon: collectionIcon(collection),
                foreground: collectionIconColor(collection),
                background: collectionIconBackground(collection)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("your_bingee.shortcut.\(collection.rawValue)")
    }

    private func collectionCard(
        title: Text, count: Int, icon: String, foreground: Color, background: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(foreground)
                .frame(width: 30, height: 30)
                .background(background, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                title
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 30)
                HStack {
                    Text(count, format: .number)
                        .font(.title.bold())
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(BingeeStyle.onSurface)
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
        .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
        .accessibilityLabel(title)
        .accessibilityValue(Text(count, format: .number))
    }

    private func collectionIcon(_ collection: CollectionKind) -> String {
        switch collection {
        case .watching: "play.fill"
        case .watchLater: "bookmark.fill"
        case .watched: "checkmark.circle.fill"
        case .favorites: "heart.fill"
        case .abandoned: "pause.circle.fill"
        }
    }

    private func collectionIconColor(_ collection: CollectionKind) -> Color {
        switch collection {
        case .watching, .watched: BingeeStyle.onPrimaryContainer
        case .watchLater: BingeeStyle.onSecondaryContainer
        case .favorites: BingeeStyle.error
        case .abandoned: BingeeStyle.onSurfaceVariant
        }
    }

    private func collectionIconBackground(_ collection: CollectionKind) -> Color {
        switch collection {
        case .watching, .watched: BingeeStyle.primaryContainer
        case .watchLater: BingeeStyle.secondaryContainer
        case .favorites, .abandoned: palette.surfaceContainer
        }
    }

    // MARK: - History and Statistics

    private func insightsSection(_ data: DashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("Activity & insights")
                .font(.title2.weight(.semibold))
                .foregroundStyle(BingeeStyle.onSurface)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                milestoneRow(
                    title: "Viewing History",
                    subtitle: "Chronological timeline of movies and episodes",
                    systemImage: "clock.arrow.circlepath",
                    iconColor: BingeeStyle.onPrimaryContainer,
                    iconBackground: BingeeStyle.primaryContainer,
                    route: .history,
                    identifier: "your_bingee.history_tile"
                )
                Rectangle().fill(palette.outlineVariant)
                    .frame(height: 1)
                    .padding(.leading, 66)
                milestoneRow(
                    title: "Statistics",
                    subtitle: "Watch time and monthly activity",
                    systemImage: "chart.bar.fill",
                    iconColor: BingeeStyle.onSecondaryContainer,
                    iconBackground: BingeeStyle.secondaryContainer,
                    route: .statistics,
                    identifier: "your_bingee.statistics_tile"
                )
            }
            .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            viewingTimeSection(data)
            librarySection(data)
        }
        .padding(.vertical, 8)
    }

    private func milestoneRow(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        systemImage: String,
        iconColor: Color,
        iconBackground: Color,
        route: ShellNavigation.Route,
        identifier: String
    ) -> some View {
        NavigationLink(value: route) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: systemImage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(iconColor)
                    .frame(minWidth: 36, minHeight: 36)
                    .background(
                        iconBackground,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(BingeeStyle.onSurface)
                    }
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(BingeeStyle.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func viewingTimeSection(_ data: DashboardSnapshot) -> some View {
        let movies = data.lifetime.movies.minutes
        let series = data.lifetime.episodes.minutes
        let total = data.lifetime.totalMinutes
        let (moviePercent, seriesPercent) = data.lifetime.watchTimePercentages
        let headerLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .top))
        let tileLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))

        return VStack(alignment: .leading, spacing: 10) {
            sectionEyebrow("Viewing time")
            VStack(alignment: .leading, spacing: 16) {
                headerLayout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Total watch time")
                            .font(.footnote)
                            .foregroundStyle(BingeeStyle.onSurfaceVariant)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(days(total))
                                .font(.largeTitle.weight(.bold))
                                .monospacedDigit()
                            Text("days")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(BingeeStyle.onSurfaceVariant)
                        }
                    }
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                    Text("All-time")
                        .font(.footnote)
                        .foregroundStyle(BingeeStyle.onSurfaceVariant)
                        .padding(.top, 1)
                }

                GeometryReader { geometry in
                    let hasBoth = movies > 0 && series > 0
                    let usableWidth = max(0, geometry.size.width - (hasBoth ? 4 : 0))
                    HStack(spacing: 4) {
                        if movies > 0 {
                            Capsule().fill(BingeeStyle.movieAccent)
                                .frame(width: usableWidth * (total > 0 ? CGFloat(movies) / CGFloat(total) : 0))
                        }
                        if series > 0 {
                            Capsule().fill(BingeeStyle.seriesAccent)
                                .frame(width: usableWidth * (total > 0 ? CGFloat(series) / CGFloat(total) : 0))
                        }
                        if total == 0 {
                            Capsule().fill(palette.surfaceContainer)
                                .frame(width: geometry.size.width)
                        }
                    }
                }
                .frame(height: 12)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Watch time breakdown"))
                .accessibilityValue(Text("Movies \(moviePercent)%, TV Series \(seriesPercent)%"))

                tileLayout {
                    watchTimeTile(title: "Movies", minutes: movies, percent: moviePercent, color: BingeeStyle.movieAccent)
                    watchTimeTile(title: "TV Series", minutes: series, percent: seriesPercent, color: BingeeStyle.seriesAccent)
                }
                if data.lifetime.incomplete {
                    VStack(alignment: .leading, spacing: 10) {
                        Rectangle().fill(palette.outlineVariant).frame(height: 1)
                        Label("Watch time is incomplete", systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(BingeeStyle.onSurfaceVariant)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(BingeeStyle.onSurface)
            .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func watchTimeTile(title: LocalizedStringKey, minutes: Int64, percent: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(title).font(.footnote.weight(.medium))
            }
            Text(days(minutes) + " d")
                .font(.title2.weight(.semibold))
                .monospacedDigit()
            HStack(spacing: 3) {
                Text(Double(percent) / 100, format: .percent.precision(.fractionLength(0)))
                Text("of total")
            }
            .font(.caption)
            .foregroundStyle(BingeeStyle.onSurfaceVariant)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surfaceContainer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func librarySection(_ data: DashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionEyebrow("Library")
            VStack(spacing: 0) {
                libraryRow("Watched movies", systemImage: "film", count: data.lifetime.movies.count, color: BingeeStyle.movieAccent)
                Rectangle().fill(palette.outlineVariant).frame(height: 1).padding(.leading, 52)
                libraryRow("Completed series", systemImage: "tv", count: Int64(data.completedSeries), color: BingeeStyle.seriesAccent)
                Rectangle().fill(palette.outlineVariant).frame(height: 1).padding(.leading, 52)
                libraryRow("Regular episodes", systemImage: "play.rectangle.on.rectangle", count: data.lifetime.episodes.count, color: BingeeStyle.seriesAccent)
            }
            .background(palette.surfaceContainerLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func libraryRow(_ title: LocalizedStringKey, systemImage: String, count: Int64, color: Color) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 14))
        return HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(color)
                .frame(minWidth: 22)
                .accessibilityHidden(true)
            layout {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(BingeeStyle.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(count, format: .number.locale(locale))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(BingeeStyle.onSurfaceVariant)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func sectionEyebrow(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .tracking(0.6)
            .textCase(.uppercase)
            .foregroundStyle(BingeeStyle.onSurfaceVariant)
            .padding(.horizontal, 16)
            .accessibilityAddTraits(.isHeader)
    }

    private func days(_ minutes: Int64) -> String {
        (Double(minutes) / 1_440).formatted(.number.precision(.fractionLength(1)).locale(locale))
    }

    private func countBadge(_ count: Int) -> some View {
        Text(count, format: .number)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(BingeeStyle.onSurfaceVariant)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(palette.surfaceContainer, in: Capsule())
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

extension ViewingActivity {
    var watchTimePercentages: (movies: Int, series: Int) {
        guard totalMinutes > 0 else { return (0, 0) }
        let movieShare = Int((Double(movies.minutes) / Double(totalMinutes) * 100).rounded())
        return (movieShare, 100 - movieShare)
    }
}
