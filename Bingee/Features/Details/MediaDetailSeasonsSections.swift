import Foundation
import SwiftUI

extension MediaDetailsView {
    // MARK: - Seasons & Episodes (M3.07)

    func seasonsSection(
        _ snapshot: MediaDetailsSnapshot,
        isRefreshing: Bool,
        onRefresh: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Seasons")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(snapshot.seasons.count, format: .number)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.surfaceSecondary, in: Capsule())
                        .accessibilityLabel(Text("\(snapshot.seasons.count) seasons"))
                }

                Spacer(minLength: 0)

                Button(action: onRefresh) {
                    if isRefreshing {
                        HStack(spacing: 7) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Refreshing…")
                        }
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BingeeStyle.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .disabled(isRefreshing)
                .accessibilityIdentifier("details.seasons.refresh")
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
                let cards = ForEach(snapshot.seasons, id: \.localID) { season in
                    seasonCard(season, snapshot: snapshot)
                }
                // Avoid repeated lazy height estimates for tall expanded cards at AX sizes.
                // Bound eager layout to short runs of seasons. Episodes remain paginated.
                if dynamicTypeSize.isAccessibilitySize && snapshot.seasons.count <= 10 {
                    VStack(alignment: .leading, spacing: 12) { cards }
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) { cards }
                }
            }
        }
        .onChange(of: snapshot.restoreGeneration, initial: true) { _, _ in
            initializeSeasonExpansionIfNeeded(snapshot)
        }
    }

    private func initializeSeasonExpansionIfNeeded(_ snapshot: MediaDetailsSnapshot) {
        guard !hasInitializedSeasonExpansion else { return }
        hasInitializedSeasonExpansion = true
        guard let episode = snapshot.nextEligibleEpisode,
              !episode.isSpecial,
              snapshot.seasons.contains(where: { $0.seasonNumber == episode.seasonNumber })
        else { return }
        expandedSeasons.insert(episode.seasonNumber)
    }

    private func seasonCard(_ season: MediaDetailsSeason, snapshot: MediaDetailsSnapshot) -> some View {
        let seasonNumber = Int(season.seasonNumber.value)
        let seasonHeading = season.isSpecial
            ? L10n.string("Specials", locale: locale)
            : L10n.string("Season \(seasonNumber)", locale: locale)
        let expanded = expandedSeasons.contains(season.seasonNumber)
        let displayedEpisodeCount = min(
            displayedEpisodeCounts[season.seasonNumber] ?? initialEpisodePageSize,
            season.episodes.count
        )
        let customName = season.name?.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCustomName = customName.map {
            !$0.isEmpty && $0.caseInsensitiveCompare(seasonHeading) != .orderedSame
        } ?? false

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 2) {
                Button {
                    toggleSeasonExpansion(season)
                } label: {
                    HStack(alignment: .center, spacing: 12) {
                        MediaPosterView(
                            kind: .tvSeries,
                            title: seasonHeading,
                            posterURL: season.posterURL,
                            artworkSize: .w342,
                            width: 56,
                            cornerRadius: 9
                        )

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: seasonHeading)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    if hasCustomName, let customName {
                                        Text(verbatim: customName)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 2)
                                    .accessibilityHidden(true)
                            }

                            seasonProgressSubtitle(season)

                            if season.summary.trackableEpisodeCount > 0 {
                                ProgressView(
                                    value: Double(season.summary.watchedTrackableEpisodeCount),
                                    total: Double(season.summary.trackableEpisodeCount)
                                )
                                .tint(BingeeStyle.accent)
                                .padding(.top, 1)
                                .accessibilityLabel(Text("Season progress"))
                                .accessibilityValue(Text("\(season.summary.watchedTrackableEpisodeCount) of \(season.summary.trackableEpisodeCount) watched"))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: seasonHeaderAccessibilityLabel(season, heading: seasonHeading)))
                .accessibilityValue(expanded ? Text("Expanded") : Text("Collapsed"))
                .accessibilityHint(Text("Shows or hides this season’s episodes"))
                .accessibilityIdentifier("details.season.header.\(seasonNumber)")

                seasonActionsMenu(season, seasonNumber: seasonNumber)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if expanded {
                Divider()
                    .padding(.horizontal, 14)

                expandedSeasonContents(
                    season,
                    snapshot: snapshot,
                    seasonNumber: seasonNumber,
                    displayedEpisodeCount: displayedEpisodeCount
                )
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .bingeeCardSurface(cornerRadius: 18)
    }

    private func toggleSeasonExpansion(_ season: MediaDetailsSeason) {
        var transaction = Transaction()
        if reduceMotion { transaction.animation = nil }
        else { transaction.animation = .easeInOut(duration: 0.2) }
        withTransaction(transaction) {
            if expandedSeasons.contains(season.seasonNumber) {
                expandedSeasons.remove(season.seasonNumber)
            } else {
                expandedSeasons.insert(season.seasonNumber)
            }
        }
    }

    @ViewBuilder
    private func expandedSeasonContents(
        _ season: MediaDetailsSeason,
        snapshot: MediaDetailsSnapshot,
        seasonNumber: Int,
        displayedEpisodeCount: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SeasonRefreshView(reference: reference, number: season.seasonNumber)

            if season.isSpecial {
                Text("Specials are tracked independently and do not affect series completion.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }

            if season.episodes.isEmpty {
                seasonEmptyEpisodesNotice(season.summary.coverageStatus)
                    .padding(.vertical, 12)
            } else {
                // Keep one lazy layout for the season cards. Nested lazy height
                // estimates can stall fast scrolling on iOS 18. Episodes are paged.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(season.episodes.prefix(displayedEpisodeCount).enumerated()), id: \.element.id) { index, episode in
                        if index > 0 { Divider() }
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
                        .accessibilityIdentifier("details.season.show_more.\(seasonNumber)")
                    }
                    .padding(.top, 10)
                }

                if season.summary.coverageStatus == .partial {
                    Divider()
                        .padding(.top, 8)
                    seasonCoverageCaption(season.summary)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private func showMoreEpisodes(in season: MediaDetailsSeason, after currentCount: Int) {
        let remaining = max(0, season.episodes.count - currentCount)
        let nextCount = currentCount + min(initialEpisodePageSize, remaining)
        guard nextCount > currentCount else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            displayedEpisodeCounts[season.seasonNumber] = nextCount
        }
    }

    private func seasonHeaderAccessibilityLabel(_ season: MediaDetailsSeason, heading: String) -> String {
        var parts = [heading]
        if let date = season.airDate {
            parts.append(CivilDatePickerBridge.formattedDate(date, style: .abbreviated, locale: locale))
        }
        if season.summary.trackableEpisodeCount > 0 {
            parts.append("\(season.summary.watchedTrackableEpisodeCount) of \(season.summary.trackableEpisodeCount) watched")
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func seasonProgressSubtitle(_ season: MediaDetailsSeason) -> some View {
        let summary = season.summary
        let date = season.airDate.map {
            CivilDatePickerBridge.formattedDate($0, style: .abbreviated, locale: locale)
        }
        WrappingChipLayout(horizontalSpacing: 6, verticalSpacing: 3) {
            if let date {
                Text(verbatim: date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if date != nil, summary.trackableEpisodeCount > 0 {
                Text("·")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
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
            Image(systemName: "ellipsis")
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
        let seasonNumber = Int(episode.seasonNumber.value)
        let episodeNumber = Int(episode.episodeNumber.value)

        let rowLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 6))
        let still = EpisodeStillPlaceholderView(
            stillURL: hideSpoilers ? nil : episode.stillURL,
            isSpoilerHidden: hideSpoilers
        )
        let metadata = VStack(alignment: .leading, spacing: 4) {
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
                        .background(palette.surfaceSecondary, in: Capsule())
                }
            }

            if let visibleTitle {
                Text(verbatim: visibleTitle)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
            } else if hideSpoilers {
                Text("Spoiler hidden")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }

            if airDateString != nil || episode.runtime != nil {
                WrappingChipLayout(horizontalSpacing: 8, verticalSpacing: 2) {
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
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .multilineTextAlignment(.leading)

        return rowLayout {
            NavigationLink(value: route) {
                ViewThatFits(in: .horizontal) {
                    if !dynamicTypeSize.isAccessibilitySize {
                        HStack(spacing: 10) {
                            still.frame(width: 112, height: 63)
                            metadata
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        still.frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? 224 : 112)
                        metadata
                    }
                }
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(verbatim: accessibleLabel))
            .accessibilityHint(Text("Opens episode details"))
            .accessibilityIdentifier("details.episode.row.\(seasonNumber).\(episodeNumber)")

            HStack(spacing: 6) {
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
                    .accessibilityIdentifier("details.episode.more.\(seasonNumber).\(episodeNumber)")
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
                .accessibilityIdentifier("details.episode.toggle.\(seasonNumber).\(episodeNumber)")
            }
        }
        .padding(.vertical, 2)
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
}
