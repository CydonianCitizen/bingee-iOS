import Foundation
import SwiftUI

/// Native SwiftUI TMDB Search experience (M4.04).
/// Strictly uses Apple system controls (`.searchable`, `Picker`, `NavigationLink`, `Button`,
/// `ProgressView`, `ContentUnavailableView`, SF Symbols) with automatic Liquid Glass on iOS 26+
/// and native materials/controls on iOS 17/18.
struct SearchView: View {
    @Environment(\.palette) private var palette
    @State private var controller: SearchController

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    init(
        searchService: any TMDBSearchProviding,
        trackingStore: PersonalTrackingStore,
        credentialRepository: any CredentialRepository
    ) {
        _controller = State(
            initialValue: SearchController(
                searchService: searchService,
                trackingStore: trackingStore,
                credentialRepository: credentialRepository
            )
        )
    }

    private var wideLayout: Bool {
        horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 320, maximum: 480), spacing: 14)]
    }

    private var searchPrompt: String {
        switch controller.selectedKind {
        case .movie:
            L10n.string("Search movies on TMDB", locale: locale)
        case .tvSeries:
            L10n.string("Search TV series on TMDB", locale: locale)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            mediaKindBar
            stateContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(palette.canvas)
        .navigationTitle(L10n.string("search.title", locale: locale))
        .navigationBarTitleDisplayMode(.large)
        .searchable(
            text: $controller.query,
            prompt: Text(verbatim: searchPrompt)
        )
        .onSubmit(of: .search) {
            controller.submitSearch()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: SearchRoute.privacyCredentials) {
                    Label(
                        L10n.string("TMDB credentials", locale: locale),
                        systemImage: controller.hasCredentials ? "lock.shield" : "key.slash"
                    )
                }
                .accessibilityIdentifier("search.toolbar.credentials")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let feedbackMessage = controller.feedbackMessage {
                TrackingFeedbackToast(
                    message: feedbackMessage,
                    undoAction: nil,
                    dismissAction: {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            controller.clearFeedback()
                        }
                    },
                    isBusy: !controller.mutatingReferences.isEmpty,
                    accessibilityPrefix: "search"
                )
            }
        }
        .task {
            controller.startObserving()
        }
        .onAppear {
            controller.refreshCredentialState()
        }
        .onDisappear {
            controller.clearFeedback()
        }
    }

    // MARK: - Native Media Type Selector

    private var mediaKindBar: some View {
        Picker(
            L10n.string("Media type", locale: locale),
            selection: $controller.selectedKind
        ) {
            Text("Movies").tag(MediaKind.movie)
            Text("TV Series").tag(MediaKind.tvSeries)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel(Text("Media type"))
        .accessibilityIdentifier("search.media_kind_picker")
        .padding(.horizontal, BingeeStyle.gap)
        .padding(.vertical, 8)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Search State Presentation

    @ViewBuilder
    private var stateContent: some View {
        switch controller.phase {
        case .credentialRequired:
            credentialRequiredView
        case .idle:
            idleView
        case .loading:
            loadingView
        case .empty(let query):
            emptyResultsView(query: query)
        case .results:
            resultsListView
        case .error(let errorKind):
            errorStateView(errorKind)
        }
    }

    private var credentialRequiredView: some View {
        ContentUnavailableView {
            Label("TMDB token required", systemImage: "key.slash")
        } description: {
            Text("Configure a TMDB API Read Access Token to search online. Your local collection, Home, and Your bingee remain available offline.")
                .foregroundStyle(.primary)
        } actions: {
            NavigationLink(value: SearchRoute.privacyCredentials) {
                Label("Manage TMDB credentials", systemImage: "lock.shield")
            }
            .bingeeProminentButtonStyle()
            .tint(BingeeStyle.accent)
            .foregroundStyle(BingeeStyle.accentForeground)
            .accessibilityIdentifier("search.manage_credentials")
        }
        .padding()
    }

    private var idleView: some View {
        ContentUnavailableView {
            Label(
                controller.selectedKind == .movie ? "Search Movies" : "Search TV Series",
                systemImage: controller.selectedKind == .movie ? "film" : "tv"
            )
        } description: {
            Text(controller.selectedKind == .movie
                 ? "Enter a movie title to search TMDB."
                 : "Enter a TV series title to search TMDB.")
                .foregroundStyle(.primary)
        }
        .padding()
    }

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("Searching TMDB…")
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("search.loading")
    }

    private func emptyResultsView(query: String) -> some View {
        ContentUnavailableView.search(text: query)
            .padding()
    }

    private func errorStateView(_ errorKind: SearchErrorKind) -> some View {
        let presentation = SearchErrorPresentation(errorKind: errorKind)
        return ContentUnavailableView {
            Label(presentation.title, systemImage: presentation.systemImage)
        } description: {
            Text(presentation.message)
        } actions: {
            HStack(spacing: 12) {
                Button {
                    controller.retrySearch()
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
                .bingeeProminentButtonStyle()
                .tint(BingeeStyle.accent)
                .foregroundStyle(BingeeStyle.accentForeground)
                .accessibilityIdentifier("search.error.retry")

                if errorKind.offersCredentialSettings {
                    NavigationLink(value: SearchRoute.privacyCredentials) {
                        Label("Manage TMDB credentials", systemImage: "lock.shield")
                    }
                    .bingeeSecondaryButtonStyle()
                    .tint(BingeeStyle.accent)
                    .accessibilityIdentifier("search.error.manage_credentials")
                }
            }
        }
        .padding()
    }

    // MARK: - Results List & Adaptive iPad Grid

    private var resultsListView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if wideLayout {
                    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 14) {
                        resultItems
                    }
                    .accessibilityIdentifier("search.results.grid")
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        resultItems
                    }
                    .accessibilityIdentifier("search.results.list")
                }

                paginationFooter
            }
            .padding(BingeeStyle.gap)
            .padding(.bottom, controller.feedbackMessage == nil ? 16 : 88)
            .frame(maxWidth: 1120)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var resultItems: some View {
        ForEach(controller.results) { item in
            searchResultRow(item)
                .onAppear {
                    if item.id == controller.results.last?.id,
                       controller.hasMorePages,
                       controller.paginationState == .idle
                    {
                        controller.loadNextPage()
                    }
                }
        }
    }

    private func searchResultRow(_ item: TMDBSearchResultItem) -> some View {
        let inLibrary = controller.isInLibrary(item.reference)
        let isMutating = controller.mutatingReferences.contains(item.reference)
        let refKey = "\(item.kind.rawValue).\(item.reference.identifier.canonical.string)"

        let outerLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))

        let cardBodyLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))

        return outerLayout {
            NavigationLink(
                value: SearchRoute.title(
                    item.reference,
                    item.title.string,
                    initialMetadata: item.metadata, backdrop: item.backdropURL
                )
            ) {
                cardBodyLayout {
                    MediaPosterView(
                        kind: item.kind,
                        title: item.title.string,
                        posterURL: item.posterURL,
                        width: dynamicTypeSize.isAccessibilitySize ? 72 : 60,
                        cornerRadius: 10
                    )

                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: item.title.string)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                            .multilineTextAlignment(.leading)

                        if let originalTitle = item.originalTitle,
                           !originalTitle.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           originalTitle != item.title
                        {
                            Text(verbatim: originalTitle.string)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                                .multilineTextAlignment(.leading)
                        }

                        HStack(spacing: 8) {
                            Text(item.kind == .movie ? "Movie" : "TV Series")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(palette.surfaceSecondary, in: Capsule())

                            if let releaseDate = item.releaseDate {
                                Text(verbatim: CivilDatePickerBridge.formattedDate(releaseDate, style: .abbreviated, locale: locale))
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                            }
                        }

                        if let overview = item.overview,
                           !overview.string.isEmpty
                        {
                            Text(verbatim: overview.string)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Opens title details"))
            .accessibilityIdentifier("search.result.\(refKey)")

            membershipButton(
                item: item,
                inLibrary: inLibrary,
                isMutating: isMutating,
                refKey: refKey
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bingeeCardSurface(cornerRadius: 18)
    }

    @ViewBuilder
    private func membershipButton(
        item: TMDBSearchResultItem,
        inLibrary: Bool,
        isMutating: Bool,
        refKey: String
    ) -> some View {
        let displayed = controller.membership
        let action: () -> Void = {
            guard let displayed else { return }
            Task {
                await controller.toggleLibraryMembership(for: item, displayed: displayed)
            }
        }
        let accessibleLabel = inLibrary
            ? L10n.string("Remove \(item.title.string) from My Collection", locale: locale)
            : L10n.string("Add \(item.title.string) to My Collection", locale: locale)
        let accessibleValue = inLibrary
            ? L10n.string("In collection", locale: locale)
            : L10n.string("Not in collection", locale: locale)

        if inLibrary {
            Button(action: action) {
                if isMutating {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("In collection", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .bingeeSecondaryButtonStyle()
            .tint(BingeeStyle.accent)
            .controlSize(.regular)
            .disabled(displayed == nil || isMutating)
            .accessibilityLabel(Text(verbatim: accessibleLabel))
            .accessibilityValue(Text(verbatim: accessibleValue))
            .accessibilityIdentifier("search.membership.\(refKey)")
        } else {
            Button(action: action) {
                if isMutating {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Add", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .bingeeProminentButtonStyle()
            .tint(BingeeStyle.accent)
            .foregroundStyle(BingeeStyle.accentForeground)
            .controlSize(.regular)
            .disabled(displayed == nil || isMutating)
            .accessibilityLabel(Text(verbatim: accessibleLabel))
            .accessibilityValue(Text(verbatim: accessibleValue))
            .accessibilityIdentifier("search.membership.\(refKey)")
        }
    }

    // MARK: - Pagination Footer (Independent of Initial Loading)

    @ViewBuilder
    private var paginationFooter: some View {
        switch controller.paginationState {
        case .loading(let page):
            HStack(spacing: 10) {
                ProgressView()
                Text("Loading page \(page)…")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("search.pagination.loading")

        case .failed(let page, let errorKind):
            let presentation = SearchErrorPresentation(errorKind: errorKind)
            VStack(alignment: .leading, spacing: 10) {
                Label(presentation.title, systemImage: presentation.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Could not load page \(page). Your loaded results above are preserved.")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button {
                        controller.retryFailedPage()
                    } label: {
                        Label("Retry page \(page)", systemImage: "arrow.clockwise")
                    }
                    .bingeeProminentButtonStyle()
                    .tint(BingeeStyle.accent)
                    .foregroundStyle(BingeeStyle.accentForeground)
                    .accessibilityIdentifier("search.pagination.retry")

                    if errorKind.offersCredentialSettings {
                        NavigationLink(value: SearchRoute.privacyCredentials) {
                            Label("Manage TMDB credentials", systemImage: "lock.shield")
                        }
                        .bingeeSecondaryButtonStyle()
                        .tint(BingeeStyle.accent)
                        .accessibilityIdentifier("search.pagination.manage_credentials")
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .bingeeCardSurface(cornerRadius: 16)

        case .idle:
            if controller.hasMorePages {
                Button {
                    controller.loadNextPage()
                } label: {
                    Label("Load more results", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .bingeeSecondaryButtonStyle()
                .tint(BingeeStyle.accent)
                .controlSize(.large)
                .padding(.top, 4)
                .accessibilityIdentifier("search.pagination.load_more")
            } else {
                Text("Showing \(controller.results.count) results")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("search.pagination.end")
            }
        }
    }
}

// MARK: - Localized Search Error Presentation

struct SearchErrorPresentation {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let systemImage: String

    init(errorKind: SearchErrorKind) {
        switch errorKind {
        case .missingCredentials:
            title = "TMDB token required"
            message = "Configure a TMDB API Read Access Token to search online. Your local collection remains available offline."
            systemImage = "key.slash"
        case .unauthorized:
            title = "TMDB rejected your token"
            message = "Update or revalidate your TMDB API Read Access Token in Privacy & Credentials. Your local collection remains available offline."
            systemImage = "exclamationmark.shield"
        case .missingData:
            title = "Search service unavailable"
            message = "TMDB could not find the requested resource. Try again later."
            systemImage = "questionmark.circle"
        case .rateLimited:
            title = "Too many requests"
            message = "TMDB is temporarily rate-limiting requests. Wait a moment and try again."
            systemImage = "hourglass"
        case .invalidRemoteResponse:
            title = "Invalid response from TMDB"
            message = "TMDB returned an unexpected response. Try again later."
            systemImage = "exclamationmark.triangle"
        case .remoteServiceFailure:
            title = "TMDB is temporarily unavailable"
            message = "The remote TMDB service returned an error. Your local collection remains available offline."
            systemImage = "server.rack"
        case .networkUnavailable:
            title = "No network connection"
            message = "Unable to reach TMDB. Check your connection and try again. Your local collection remains available offline."
            systemImage = "wifi.slash"
        case .unknown:
            title = "Search failed"
            message = "Unable to complete your search right now. Try again later."
            systemImage = "exclamationmark.triangle"
        }
    }
}
