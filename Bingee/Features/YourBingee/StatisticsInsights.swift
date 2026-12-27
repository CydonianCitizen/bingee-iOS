import Charts
import SwiftUI

struct GenreRow: View {
    let genre: RankedGenre
    var rank: Int?
    var body: some View {
        LabeledContent {
            Text("\(genre.count) titles")
                .monospacedDigit()
        } label: {
            Text(verbatim: (rank.map { "\($0). " } ?? "") + genre.name)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct TasteSection: View {
    let rankings: [TasteScope: TasteRanking]
    @State private var scope = TasteScope.all
    @State private var expanded = false

    var body: some View {
        let ranking = rankings[scope] ?? TasteRanking()
        Section("Taste") {
            Picker("Taste scope", selection: $scope) {
                Text("All").tag(TasteScope.all)
                Text("Movies").tag(TasteScope.movies)
                Text("Series").tag(TasteScope.series)
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("taste.scope")
            .onChange(of: scope) { expanded = false }

            if ranking.radar.isEmpty {
                Text("At least three genres are needed for the radar.").foregroundStyle(.secondary)
            } else {
                GenreRadar(ranking: ranking)
            }
            ForEach(Array(ranking.visible(expanded: expanded).enumerated()), id: \.element.id) { index, genre in
                GenreRow(genre: genre, rank: index + 1)
            }
            if ranking.genres.count > 4 {
                Button(expanded ? "Show Less" : "Show More") { expanded.toggle() }
                    .accessibilityIdentifier("taste.expand")
            }
        }
    }
}

// Charts has no polygonal radar mark. Keep axes numbered and let the native legend wrap.
private struct GenreRadar: View {
    let ranking: TasteRanking
    @ScaledMetric(relativeTo: .callout) private var labelSize: CGFloat = 16
    var body: some View {
        let values = ranking.radar
        let axes = ranking.genres.prefix(values.count)
        VStack {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = max(0, min(center.x, center.y) - 2 * labelSize)
                func point(_ i: Int, _ distance: Double) -> CGPoint {
                    let angle = Double(i) * 2 * .pi / Double(values.count)
                    return CGPoint(x: center.x + sin(angle) * distance, y: center.y - cos(angle) * distance)
                }
                func polygon(_ scale: (Int) -> Double) -> Path {
                    var path = Path()
                    path.addLines(values.indices.map { point($0, radius * scale($0)) })
                    path.closeSubpath()
                    return path
                }
                for ring in 1...4 {
                    context.stroke(polygon { _ in Double(ring) / 4 }, with: .color(.secondary), lineWidth: 0.6)
                }
                for i in values.indices {
                    var spoke = Path()
                    spoke.move(to: center)
                    spoke.addLine(to: point(i, radius))
                    context.stroke(spoke, with: .color(.secondary), lineWidth: 0.6)
                    context.draw(Text(String(i + 1)).font(.system(size: labelSize, weight: .bold)),
                                 at: point(i, radius + labelSize))
                }
                context.stroke(polygon { values[$0] }, with: .color(BingeeStyle.accent), lineWidth: 3)
            }
            .frame(height: 146 + 4 * labelSize)
            .accessibilityHidden(true)
            Text(verbatim: axes.enumerated().map { "\($0.offset + 1). \($0.element.name)" }.joined(separator: " · "))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text("Genre radar"))
                .accessibilityValue(Text(verbatim: axes.map { "\($0.name), \($0.count)" }.joined(separator: ". ")))
        }
    }
}

struct RatingsSection: View {
    let data: RatingInsights
    @Environment(\.locale) private var locale
    @State private var selection: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let selected = selection ?? data.titles.first?.rating ?? 1
        Section("Personal ratings") {
            LabeledContent("Rated titles", value: data.titles.count.formatted(.number.locale(locale)))
            if let average = data.formattedAverage(locale) {
                LabeledContent("Average rating", value: average)
            } else {
                Text("No ratings for watched titles").foregroundStyle(.secondary)
            }
            Chart(1...10, id: \.self) { rating in
                let count = data.counts[rating - 1]
                BarMark(x: .value("Rating", String(rating)), y: .value("Rated titles", count))
                    .foregroundStyle(BingeeStyle.accent)
                    .accessibilityLabel(Text("Rating \(rating)"))
                    .accessibilityValue(Text("\(count) titles"))
                if rating == selected {
                    RuleMark(x: .value("Rating", String(rating)))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .chartYScale(domain: 0...max(1, data.counts.max() ?? 0))
            .chartXSelection(value: Binding<String?>(get: { String(selected) }, set: {
                if let text = $0, let rating = Int(text) { selection = rating }
            }))
            .frame(height: 165)
            .accessibilityLabel("Watched titles by personal rating")
            Picker("Rating", selection: Binding(get: { selected }, set: { selection = $0 })) {
                ForEach(1...10, id: \.self) { value in
                    Text(verbatim: "\(value)/10 · " + L10n.string("\(data.counts[value - 1]) titles", locale: locale)).tag(value)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("ratings.bucket")
            let titles = data.shelf(selected)
            if !titles.isEmpty {
                let width: CGFloat = typeSize.isAccessibilitySize ? 210 : 120
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top) {
                        ForEach(titles) { item in
                            NavigationLink(value: ShellNavigation.Route.title(item.id, item.title)) {
                                VStack(alignment: .leading) {
                                    MediaPosterView(kind: item.id.kind, title: item.title,
                                        posterURL: item.poster, width: width - 10, cornerRadius: 10)
                                    Text(verbatim: item.title).font(.subheadline)
                                        .lineLimit(3, reservesSpace: true)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(width: width)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: item.title))
                        }
                    }
                }
            }
        }
    }
}
