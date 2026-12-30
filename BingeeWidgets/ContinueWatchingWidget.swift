import ImageIO
import SwiftUI
import WidgetKit

struct ContinueWatchingWidgetEntry: TimelineEntry {
    let date: Date
    let projection: WidgetProjection?
    var locale: Locale? = nil
    var isPreview = false
    /// Tells a list whose releases have all passed from one that was empty when published.
    var hadReleases = false
}

struct ContinueWatchingProvider: TimelineProvider {
    func placeholder(in context: Context) -> ContinueWatchingWidgetEntry {
        ContinueWatchingWidgetEntry(date: .now, projection: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (ContinueWatchingWidgetEntry) -> Void) {
        let now = Date.now
        if context.isPreview {
            completion(.init(date: now, projection: Self.gallerySample(at: now), isPreview: true))
        } else {
            completion(Self.timeline(at: now, zone: .autoupdatingCurrent, projection: WidgetProjectionFile.shared()?.read()).entries[0])
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ContinueWatchingWidgetEntry>) -> Void) {
        completion(Self.timeline(at: .now, zone: .autoupdatingCurrent, projection: WidgetProjectionFile.shared()?.read()))
    }

    static func timeline(at now: Date, zone: TimeZone, projection: WidgetProjection?) -> Timeline<ContinueWatchingWidgetEntry> {
        let dates = WidgetProjection.timelineDates(from: now, zone: zone)
        let entries = dates.map { date in
            ContinueWatchingWidgetEntry(
                date: date, projection: projection?.projected(at: date, zone: zone), locale: projection?.content.locale,
                hadReleases: projection?.content.releases.isEmpty == false
            )
        }
        // Without a projection only today matters: try again at the next midnight.
        guard entries[0].projection != nil else {
            return Timeline(entries: [entries[0]], policy: dates.count > 1 ? .after(dates[1]) : .never)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }

    private static func gallerySample(at now: Date) -> WidgetProjection {
        WidgetProjection(generation: 0, revision: 0, publishedAt: now, content: .init(
            civilDay: 0, zoneID: TimeZone.current.identifier, language: "en", hideSpoilers: true,
            watching: .init(target: .init(kind: .series, mediaID: 1, episodeID: 2), title: "Sample Series",
                            season: 1, episode: 2, episodeTitle: nil, posterJPEG: nil),
            releases: [.init(target: .init(kind: .movie, mediaID: 3), title: "Sample Film", day: 1,
                             season: nil, episode: nil)]
        ))
    }
}

struct ContinueWatchingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.locale) private var locale
    let entry: ContinueWatchingWidgetEntry

    private var projection: WidgetProjection? { entry.projection }

    var body: some View {
        Group {
            if family == .systemMedium {
                HStack(alignment: .top, spacing: 12) {
                    watching
                    Divider()
                    releases
                }
            } else {
                watching
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .privacySensitive()
        .widgetURL(url(for: projection?.content.watching?.target))
        .containerBackground(.fill.tertiary, for: .widget)
        .environment(\.locale, projection?.content.locale ?? entry.locale ?? locale)
    }

    /// Large text gives up the extras before it cuts the next episode.
    private var watching: some View {
        ViewThatFits(in: .vertical) {
            watching(showsEpisodeTitle: true, showsAction: true)
            watching(showsEpisodeTitle: true, showsAction: false)
            watching(showsEpisodeTitle: false, showsAction: false)
        }
    }

    private func watching(showsEpisodeTitle: Bool, showsAction: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Continue Watching", systemImage: "play.tv")
                .font(.caption.bold())
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .widgetAccentable()
                .accessibilityAddTraits(.isHeader)
            if let item = projection?.content.watching {
                HStack(alignment: .top, spacing: 6) {
                    poster(item.posterJPEG)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.title)
                            .font(.subheadline.bold())
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("S\(item.season) E\(item.episode)")
                            .font(.caption)
                            .accessibilityLabel(Text("Season \(item.season), episode \(item.episode)"))
                        if family == .systemMedium, showsEpisodeTitle, let title = item.episodeTitle, !title.isEmpty {
                            Text(verbatim: title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
                if showsAction {
                    Label("Open Details", systemImage: "arrow.up.right")
                        .font(.caption.weight(.medium))
                        .accessibilityHint("Mark watched in bingee.")
                }
            } else {
                Text(projection == nil ? "Open bingee to refresh" : "No episodes to continue")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var releases: some View {
        ViewThatFits(in: .vertical) {
            releases(limit: 2)
            releases(limit: 1)
        }
    }

    private func releases(limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Upcoming Releases", systemImage: "calendar")
                .font(.caption.bold())
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .widgetAccentable()
                .accessibilityAddTraits(.isHeader)
            if let projection, !projection.content.releases.isEmpty {
                ForEach(Array(projection.content.releases.prefix(limit).enumerated()), id: \.offset) { _, event in
                    Link(destination: url(for: event.target)) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: event.title).font(.caption.weight(.semibold)).lineLimit(1)
                            HStack(spacing: 4) {
                                releaseDate(event, projection: projection)
                                if let season = event.season {
                                    if let episode = event.episode {
                                        Text("S\(season) E\(episode)")
                                            .accessibilityLabel(Text("Season \(season), episode \(episode)"))
                                    } else {
                                        Text("Season \(season)")
                                    }
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else if projection != nil {
                Text(entry.hadReleases ? "Open bingee to refresh" : "No upcoming releases").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func url(for target: WidgetTarget?) -> URL {
        guard !entry.isPreview, let generation = projection?.generation, let target else { return WidgetRoute.home }
        return WidgetRoute(generation: generation, target: target).url
    }

    private func releaseDate(_ event: WidgetProjection.Release, projection: WidgetProjection) -> Text {
        if event.day == projection.content.civilDay { return Text("Today") }
        if event.day == projection.content.civilDay + 1 { return Text("Tomorrow") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = calendar.dateComponents([.year, .month, .day], from: event.civilDate)
        let format = projection.content.dateFormat ?? .dayMonthYear
        return Text(verbatim: format.string(year: day.year ?? 0, month: day.month ?? 0, day: day.day ?? 0))
    }

    @ViewBuilder
    private func poster(_ data: Data?) -> some View {
        Group {
            if let data,
               let source = CGImageSourceCreateWithData(data as CFData, nil),
               CGImageSourceGetType(source) as String? == "public.jpeg",
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let width = properties[kCGImagePropertyPixelWidth] as? Int,
               let height = properties[kCGImagePropertyPixelHeight] as? Int,
               (1...WidgetProjection.artworkPixels).contains(width),
               (1...WidgetProjection.artworkPixels).contains(height),
               let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                   kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceThumbnailMaxPixelSize: WidgetProjection.artworkPixels
               ] as CFDictionary) {
                let artwork = Image(decorative: image, scale: 1)
                if #available(iOSApplicationExtension 18.0, *) {
                    artwork.resizable().widgetAccentedRenderingMode(.accentedDesaturated).scaledToFill()
                } else {
                    artwork.resizable().scaledToFill()
                }
            } else {
                Image(systemName: "tv").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.fill.quaternary)
            }
        }
        .frame(width: 39, height: 58)
        .clipShape(.rect(cornerRadius: 4))
        .accessibilityHidden(true)
    }
}

struct ContinueWatchingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetProjection.kind, provider: ContinueWatchingProvider()) { entry in
            ContinueWatchingWidgetView(entry: entry)
        }
        .configurationDisplayName("Continue Watching")
        .description("See your next episode and upcoming releases offline.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
