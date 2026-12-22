import Charts
import SwiftUI

struct ViewingStatisticsView: View {
    @Environment(\.palette) private var palette
    let store: PersonalTrackingStore
    @Environment(\.locale) private var locale
    @State private var report: ViewingStatistics?
    @State private var requestedYear: Int32?
    @State private var month: Int?
    @State private var retry = 0
    @State private var failed = false

    private struct Request: Equatable {
        let year: Int32?
        let retry: Int
    }

    var body: some View {
        let request = Request(year: requestedYear, retry: retry)
        Group {
            if failed {
                ContentUnavailableView {
                    Label("Unable to load statistics", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Retry") { failed = false; retry += 1 }
                }
            } else if let report {
                if report.lifetime.isEmpty {
                    ContentUnavailableView("No viewing activity", systemImage: "chart.bar.xaxis")
                } else {
                    List {
                        Section("Viewing · Lifetime") {
                            breakdown(report.lifetime, completed: report.completedSeries)
                        }
                        .listRowBackground(palette.navy ? palette.surface : nil)
                        Section("Monthly watch time") {
                            periods(report)
                        }
                        .listRowBackground(palette.navy ? palette.surface : nil)
                        TasteSection(rankings: report.taste)
                        RatingsSection(data: report.ratings)
                    }
                    .scrollContentBackground(palette.navy ? .hidden : .automatic)
                    .background(palette.navy ? palette.canvas : Color.clear)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Statistics")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            do {
                for try await value in store.observeViewing(year: request.year) {
                    guard !Task.isCancelled, requestedYear == request.year, retry == request.retry else { return }
                    report = value
                    if let requestedYear, requestedYear != value.year { self.requestedYear = nil }
                }
            } catch {
                if !Task.isCancelled && requestedYear == request.year && retry == request.retry { failed = true }
            }
        }
    }

    @ViewBuilder private func breakdown(_ activity: ViewingActivity, completed: Int? = nil) -> some View {
        LabeledContent("Watched movies", value: activity.movies.count.formatted(.number.locale(locale)))
        if let completed {
            LabeledContent("Completed series", value: completed.formatted(.number.locale(locale)))
        }
        LabeledContent("Regular episodes", value: activity.episodes.count.formatted(.number.locale(locale)))
        LabeledContent("Movie time", value: duration(activity.movies.minutes))
        LabeledContent("Series time", value: duration(activity.episodes.minutes))
        LabeledContent("Known watch time") {
            Text(duration(activity.totalMinutes))
                .accessibilityIdentifier(completed == nil ? "statistics.month.total" : "statistics.lifetime.total")
        }
        .font(.headline)
        if activity.incomplete {
            Label("Watch time is incomplete", systemImage: "exclamationmark.circle")
            if activity.movies.incomplete {
                LabeledContent("Movies without runtime", value: activity.movies.unknown.formatted(.number.locale(locale)))
            }
            if activity.episodes.incomplete {
                LabeledContent("Episodes without runtime", value: activity.episodes.unknown.formatted(.number.locale(locale)))
            }
        }
    }

    private func duration(_ minutes: Int64) -> String {
        watchDuration(minutes, locale: locale)
    }

    private var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar
    }

    @ViewBuilder private func periods(_ data: ViewingStatistics) -> some View {
        let year = Binding(get: { data.year }, set: { requestedYear = $0 })
        let index = month ?? Int(data.today.month) - 1
        let calendar = gregorian
        let names = calendar.standaloneMonthSymbols
        let short = calendar.shortStandaloneMonthSymbols
        if data.years.count <= 200 {
            Picker("Year", selection: year) {
                ForEach(data.years.reversed(), id: \.self) { Text(String($0)).tag($0) }
            }
            .accessibilityIdentifier("statistics.year")
        } else {
            TextField("Year", value: year, format: .number.grouping(.never))
        }
        Chart(0..<12, id: \.self) { i in
            let bucket = data.months[i]
            BarMark(x: .value("Month", short[i]), y: .value("Known minutes", bucket.totalMinutes))
                .foregroundStyle(BingeeStyle.accent)
                .accessibilityLabel(names[i])
                .accessibilityValue(bucket.isEmpty ? Text("No activity this month") :
                    bucket.incomplete ? Text(duration(bucket.totalMinutes) + ", " +
                        String(localized: "Watch time is incomplete", locale: locale)) :
                        Text(duration(bucket.totalMinutes)))
            if i == index {
                RuleMark(x: .value("Month", short[i]))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .chartXAxis { AxisMarks(values: stride(from: 0, to: 12, by: 3).map { short[$0] }) }
        .chartYAxisLabel("Known minutes")
        .chartXSelection(value: Binding<String?>(get: { short[index] }, set: { name in
            if let name { month = short.firstIndex(of: name) }
        }))
        .frame(height: 190)
        Picker("Month", selection: Binding(get: { index }, set: { month = $0 })) {
            ForEach(0..<12, id: \.self) { Text(names[$0]).tag($0) }
        }
        .accessibilityIdentifier("statistics.month")
        if data.months[index].isEmpty {
            Text("No activity this month").foregroundStyle(.secondary)
        } else {
            breakdown(data.months[index])
        }
    }
}

func watchDuration(_ minutes: Int64, locale: Locale) -> String {
    let seconds = minutes.multipliedReportingOverflow(by: 60)
    if seconds.overflow {
        return minutes.formatted(.number.locale(locale)) + " " + String(localized: "Known minutes", locale: locale)
    }
    return Duration.seconds(seconds.partialValue)
        .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale))
}
