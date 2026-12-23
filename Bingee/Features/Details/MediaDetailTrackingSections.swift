import Foundation
import SwiftUI

extension MediaDetailsView {
    // MARK: - Movie Tracking Section

    func movieTrackingCard(_ snapshot: MediaDetailsSnapshot) -> some View {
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

    func seriesTrackingCard(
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
                .background(palette.surfaceSecondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

    func genresSection(_ genres: [GenreLabel]) -> some View {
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
                        .background(palette.surfaceSecondary, in: Capsule())
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bingeeCardSurface(cornerRadius: 20)
    }

    func overviewSection(_ overview: String) -> some View {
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
}
