import SwiftUI
import WidgetKit

struct ContinueWatchingEntry: TimelineEntry, Sendable {
    let date: Date
    let title: String
    let subtitle: String
}

struct ContinueWatchingProvider: TimelineProvider {
    func placeholder(in context: Context) -> ContinueWatchingEntry {
        ContinueWatchingEntry(
            date: .now,
            title: "Continue Watching",
            subtitle: "Open bingee to track your next episode"
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (ContinueWatchingEntry) -> Void) {
        completion(placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ContinueWatchingEntry>) -> Void) {
        let entry = placeholder(in: context)
        let nextUpdate = Calendar.current.date(byAdding: .hour, value: 1, to: .now) ?? .now.addingTimeInterval(3600)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }
}

struct ContinueWatchingWidgetView: View {
    let entry: ContinueWatchingEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("bingee", systemImage: "play.tv")
                .font(.caption.bold())
                .foregroundStyle(.secondary)

            Spacer()

            Text(entry.title)
                .font(.headline)
                .lineLimit(2)

            Text(entry.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct ContinueWatchingWidget: Widget {
    let kind = "ContinueWatchingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ContinueWatchingProvider()) { entry in
            ContinueWatchingWidgetView(entry: entry)
        }
        .configurationDisplayName("Continue Watching")
        .description("Quickly resume what you are currently watching in bingee.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
