import Foundation
import SwiftUI

extension MediaDetailsView {
    // MARK: - Seasons & Episodes (M3.07)

    func seasonsSection(_ snapshot: MediaDetailsSnapshot) -> some View {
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
                        .background(palette.surfaceSecondary, in: Capsule())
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
                                .background(palette.surfaceSecondary, in: Capsule())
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
}
