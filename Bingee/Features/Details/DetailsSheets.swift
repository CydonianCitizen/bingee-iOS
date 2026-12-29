import Foundation
import SwiftUI

// MARK: - Localized Error Presentation

enum PersonalTrackingErrorPresentation {
    static func message(for error: any Error) -> LocalizedStringKey {
        if let persistenceError = error as? PersistenceError {
            switch persistenceError {
            case .staleGeneration, .staleRevision, .restoreActive:
                return "Your collection changed. Please try again."
            default:
                return "Unable to save changes."
            }
        }
        if let trackingError = error as? PersonalTrackingError {
            switch trackingError {
            case .watchedDateInFuture:
                return "Viewing date cannot be in the future."
            case .watchedDateBeforeReleaseDate:
                return "Viewing date cannot be before the release date."
            case .watchedDateBeforeAirDate:
                return "Viewing date cannot be before the episode air date."
            case .missingReleaseDate:
                return "Release date is unavailable for this title."
            case .futureEpisodeNotTrackable:
                return "Upcoming episodes cannot be marked as watched yet."
            case .unresolvableEpisodeLocalDate:
                return "That calendar date does not exist in your current time zone."
            case .staleEpisodeWatchedInstant:
                return "This episode changed since you opened it. Please try again."
            case .seriesCompletionNotFound:
                return "Complete the series before setting a completion date."
            case .libraryMembershipRequired:
                return "Add this title to your collection first."
            case .titleNotFound, .seasonNotFound, .episodeNotFound:
                return "This item is no longer available locally."
            default:
                return "Unable to save changes."
            }
        }
        return "Unable to save changes."
    }
}

// MARK: - Shared Floating Feedback Toast

struct TrackingFeedbackToast: View {
    let message: LocalizedStringKey
    let undoAction: (() -> Void)?
    let dismissAction: () -> Void
    let isBusy: Bool
    let accessibilityPrefix: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .accessibilityFocused($isFocused)
            Spacer(minLength: 8)
            if let undoAction {
                Button("Undo", action: undoAction)
                    .buttonStyle(.bordered)
                    .tint(BingeeStyle.accent)
                    .disabled(isBusy)
                    .accessibilityHint(Text("Reverts the last episode mark"))
                    .accessibilityIdentifier("\(accessibilityPrefix).undo")
            }
            Button("Dismiss", systemImage: "xmark", action: dismissAction)
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel(Text("Dismiss notification"))
                .accessibilityIdentifier("\(accessibilityPrefix).dismiss_feedback")
        }
        .accessibilityElement(children: .contain)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .bingeeFloatingGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, BingeeStyle.gap)
        .padding(.bottom, 10)
        .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
        .onAppear {
            isFocused = true
        }
    }
}

// MARK: - Offline-Safe Episode Still Placeholder

/// Offline-safe 16:9 episode still placeholder (remote image loading is deferred to M4).
/// Respects spoiler protection by rendering a shielded presentation when `isSpoilerHidden` is true.
struct EpisodeStillPlaceholderView: View {
    @Environment(\.palette) private var palette
    let stillURL: ExactText?
    let isSpoilerHidden: Bool
    var cornerRadius: CGFloat = 14

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if isSpoilerHidden {
                LinearGradient(
                    colors: [
                        palette.surfaceSecondary,
                        BingeeStyle.surfaceBorder
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                VStack(spacing: 6) {
                    Image(systemName: "eye.slash.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Spoiler hidden")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            } else {
                LinearGradient(
                    colors: [
                        palette.surfaceSecondary,
                        BingeeStyle.accent.opacity(0.16)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "play.rectangle.fill")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(BingeeStyle.accent.opacity(0.85))
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .overlay { ArtworkLayer(source: stillURL, size: .w300, hidden: isSpoilerHidden) }
        .clipShape(shape)
        .overlay(shape.strokeBorder(BingeeStyle.surfaceBorder, lineWidth: 0.75))
        .accessibilityHidden(true)
    }
}

// MARK: - Personal Rating Sheet (1...10 + Remove)

struct RatingPickerSheet: View {
    @Environment(\.palette) private var palette
    let title: String
    let currentRating: Int32?
    let onSave: (Int32) async -> LocalizedStringKey?
    let onRemove: () async -> LocalizedStringKey?

    @Environment(\.dismiss) private var dismiss

    @State private var selectedValue: Int32
    @State private var isSubmitting = false
    @State private var errorMessage: LocalizedStringKey?

    private var sliderValue: Binding<Double> {
        Binding(
            get: { Double(selectedValue) },
            set: { value in
                selectedValue = Int32(value.rounded())
                errorMessage = nil
            }
        )
    }

    init(
        title: String,
        currentRating: Int32?,
        onSave: @escaping (Int32) async -> LocalizedStringKey?,
        onRemove: @escaping () async -> LocalizedStringKey?
    ) {
        self.title = title
        self.currentRating = currentRating
        self.onSave = onSave
        self.onRemove = onRemove
        self._selectedValue = State(initialValue: currentRating ?? 5)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill")
                                .foregroundStyle(BingeeStyle.accent)
                                .accessibilityHidden(true)
                            Text("\(Int(selectedValue)) / 10")
                                .font(.title2.bold())
                                .monospacedDigit()
                        }
                    }

                    Slider(value: sliderValue, in: 1...10, step: 1) {
                        Text("Rating")
                    } minimumValueLabel: {
                        Text("1")
                    } maximumValueLabel: {
                        Text("10")
                    }
                    .tint(BingeeStyle.accent)
                    .disabled(isSubmitting)
                    .accessibilityValue(Text("\(Int(selectedValue)) out of 10"))
                    .accessibilityIdentifier("rating.slider")

                    if let errorMessage {
                        StatusMessage(error: errorMessage)
                    }

                    VStack(spacing: 12) {
                        Button {
                            Task {
                                isSubmitting = true
                                defer { isSubmitting = false }
                                if let error = await onSave(selectedValue) {
                                    errorMessage = error
                                } else {
                                    dismiss()
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if isSubmitting {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(BingeeStyle.accentForeground)
                                }
                                Text("Save rating")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .bingeeProminentButtonStyle()
                        .tint(BingeeStyle.accent)
                        .foregroundStyle(BingeeStyle.accentForeground)
                        .controlSize(.large)
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("rating.save")

                        if currentRating != nil {
                            Button(role: .destructive) {
                                Task {
                                    isSubmitting = true
                                    defer { isSubmitting = false }
                                    if let error = await onRemove() {
                                        errorMessage = error
                                    } else {
                                        dismiss()
                                    }
                                }
                            } label: {
                                Text("Remove rating")
                                    .frame(maxWidth: .infinity)
                            }
                            .bingeeSecondaryButtonStyle()
                            .controlSize(.large)
                            .disabled(isSubmitting)
                            .accessibilityIdentifier("rating.remove")
                        }
                    }
                }
                .padding(BingeeStyle.gap)
            }
            .background(palette.navy ? palette.canvas : Color.clear)
            .navigationTitle("Personal rating")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("rating.cancel")
                }
            }
        }
        .presentationDetents([.height(currentRating == nil ? 280 : 340)])
    }
}

// MARK: - Recorded Date Row (Movies, Series Completion, Episodes)

/// The recorded date on the leading edge and the button that changes it on the trailing one.
/// Stays on one row when it fits; larger text and longer translations fall back to stacked rows.
struct RecordedDateRow: View {
    let date: CivilDate?
    /// False when the date only comes from the moment the title was marked.
    let isChosen: Bool
    let editTitle: LocalizedStringKey
    let spokenDate: (String) -> Text
    let identifiers: (date: String, edit: String)
    let edit: () -> Void

    @Environment(\.dateFormat) private var dateFormat

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                dateText
                Spacer(minLength: 10)
                editButton
            }
            VStack(alignment: .leading, spacing: 8) {
                dateText
                editButton.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private var dateText: some View {
        if let date {
            let formatted = dateFormat.string(from: date)
            Text(verbatim: formatted)
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(isChosen ? .primary : .secondary)
                .accessibilityLabel(spokenDate(formatted))
                .accessibilityIdentifier(identifiers.date)
        } else {
            Text("No viewing date recorded yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var editButton: some View {
        Button(action: edit) {
            Label(editTitle, systemImage: "calendar.badge.clock")
                .font(.subheadline.weight(.medium))
        }
        .bingeeSecondaryButtonStyle()
        .tint(BingeeStyle.accent)
        .accessibilityIdentifier(identifiers.edit)
    }
}

// MARK: - Civil Date Editor Sheet (Movies, Series Completion, Episodes)

struct CivilDateEditorSheet: View {
    @Environment(\.palette) private var palette
    enum Mode {
        case movieViewing(releaseDate: CivilDate?, hasManualDate: Bool)
        case seriesCompletion(releaseDate: CivilDate?, hasManualDate: Bool)
        case episodeViewing(airDate: CivilDate?)

        var title: LocalizedStringKey {
            switch self {
            case .movieViewing: "Viewing date"
            case .seriesCompletion: "Completion date"
            case .episodeViewing: "Episode viewing date"
            }
        }

        var lowerBound: CivilDate? {
            switch self {
            case .movieViewing(let releaseDate, _), .seriesCompletion(let releaseDate, _):
                releaseDate
            case .episodeViewing(let airDate):
                airDate
            }
        }

        var lowerBoundButtonTitle: LocalizedStringKey {
            switch self {
            case .movieViewing, .seriesCompletion:
                "Use release date"
            case .episodeViewing:
                "Use air date"
            }
        }

        var canClearManualDate: Bool {
            switch self {
            case .movieViewing(_, let hasManualDate), .seriesCompletion(_, let hasManualDate):
                hasManualDate
            case .episodeViewing:
                false
            }
        }

        var clearButtonTitle: LocalizedStringKey {
            switch self {
            case .movieViewing: "Clear viewing date"
            case .seriesCompletion: "Clear completion date"
            case .episodeViewing: "Clear viewing date"
            }
        }
    }

    let mode: Mode
    let today: CivilDate
    let initialDate: CivilDate
    let onSaveSelection: (CivilDate) async -> LocalizedStringKey?
    let onClear: (() async -> LocalizedStringKey?)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dateFormat) private var dateFormat

    @State private var selectedDate: Date
    @State private var isSubmitting = false
    @State private var errorMessage: LocalizedStringKey?

    init(
        mode: Mode,
        today: CivilDate,
        initialDate: CivilDate,
        onSaveSelection: @escaping (CivilDate) async -> LocalizedStringKey?,
        onClear: (() async -> LocalizedStringKey?)? = nil
    ) {
        self.mode = mode
        self.today = today
        self.initialDate = initialDate
        self.onSaveSelection = onSaveSelection
        self.onClear = onClear
        let clampedInitial: CivilDate
        if let lower = mode.lowerBound, lower <= today {
            clampedInitial = min(max(initialDate, lower), today)
        } else {
            clampedInitial = min(initialDate, today)
        }
        let initialPickerDate = CivilDatePickerBridge.date(from: clampedInitial)
            ?? CivilDatePickerBridge.date(from: today)
            ?? Date()
        self._selectedDate = State(initialValue: initialPickerDate)
    }

    private var pickerRange: ClosedRange<Date>? {
        CivilDatePickerBridge.pickerRange(lowerBound: mode.lowerBound, upperBound: today)
    }

    private var canUseLowerBoundPreset: Bool {
        guard let lower = mode.lowerBound else { return false }
        return lower <= today
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Quick select") {
                    Button {
                        if let todayDate = CivilDatePickerBridge.date(from: today) {
                            selectedDate = todayDate
                            errorMessage = nil
                        }
                    } label: {
                        HStack {
                            Text("Today")
                            Spacer()
                            Text(verbatim: dateFormat.string(from: today))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("date_editor.preset.today")

                    if let lowerBound = mode.lowerBound, canUseLowerBoundPreset {
                        Button {
                            if let release = CivilDatePickerBridge.date(from: lowerBound) {
                                selectedDate = release
                                errorMessage = nil
                            }
                        } label: {
                            HStack {
                                Text(mode.lowerBoundButtonTitle)
                                Spacer()
                                Text(verbatim: dateFormat.string(from: lowerBound))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("date_editor.preset.release")
                    }
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                Section("Choose date") {
                    if let range = pickerRange {
                        DatePicker(
                            "Date",
                            selection: $selectedDate,
                            in: range,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .environment(\.calendar, CivilDatePickerBridge.utcCalendar)
                        .environment(\.timeZone, CivilDatePickerBridge.utcTimeZone)
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("date_editor.picker")
                    } else {
                        DatePicker(
                            "Date",
                            selection: $selectedDate,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .environment(\.calendar, CivilDatePickerBridge.utcCalendar)
                        .environment(\.timeZone, CivilDatePickerBridge.utcTimeZone)
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("date_editor.picker")
                    }
                }
                .listRowBackground(palette.navy ? palette.surface : nil)

                if let errorMessage {
                    Section {
                        StatusMessage(error: errorMessage)
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }

                if mode.canClearManualDate, let onClear {
                    Section {
                        Button(role: .destructive) {
                            Task {
                                isSubmitting = true
                                defer { isSubmitting = false }
                                if let error = await onClear() {
                                    errorMessage = error
                                } else {
                                    dismiss()
                                }
                            }
                        } label: {
                            Text(mode.clearButtonTitle)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .disabled(isSubmitting)
                        .accessibilityIdentifier("date_editor.clear")
                    }
                    .listRowBackground(palette.navy ? palette.surface : nil)
                }
            }
            .scrollContentBackground(palette.navy ? .hidden : .automatic)
            .background(palette.navy ? palette.canvas : Color.clear)
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("date_editor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let chosen = CivilDatePickerBridge.civilDate(from: selectedDate) else {
                            errorMessage = "Unable to save changes."
                            return
                        }
                        Task {
                            isSubmitting = true
                            defer { isSubmitting = false }
                            if let error = await onSaveSelection(chosen) {
                                errorMessage = error
                            } else {
                                dismiss()
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("date_editor.save")
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Adaptive Wrapping Chip Layout for Genres

struct WrappingChipLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let childProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            let placedWidth = min(size.width, maxWidth)
            currentX += placedWidth + horizontalSpacing
            maxUsedWidth = max(maxUsedWidth, min(currentX - horizontalSpacing, maxWidth))
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : maxUsedWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let childProposal = ProposedViewSize(width: bounds.width, height: nil)
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(childProposal)
            let placedWidth = min(size.width, bounds.width)
            if currentX > bounds.minX && currentX + placedWidth > bounds.maxX + 0.5 {
                currentX = bounds.minX
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(width: placedWidth, height: size.height)
            )
            currentX += placedWidth + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

// MARK: - Shared Tracking Status Presentation

extension LibraryTrackingStatus {
    var localizedTitle: LocalizedStringKey {
        switch self {
        case .watching: "Watching"
        case .watchLater: "Watch Later"
        case .watched: LocalizedStringKey("status.watched")
        case .abandoned: "Abandoned"
        }
    }

    var systemImage: String {
        switch self {
        case .watching: "play.circle.fill"
        case .watchLater: "bookmark.fill"
        case .watched: "checkmark.circle.fill"
        case .abandoned: "pause.circle.fill"
        }
    }
}
