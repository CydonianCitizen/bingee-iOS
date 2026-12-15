# M4.1 Execution Report · TMDB Provider Mapping and Native Search

**Date:** 2026-12-15
**Scope:** **`M4.03`** (Typed TMDB v3 provider endpoints and domain mapping), **`M4.04`** (Native SwiftUI Search experience, debounced/cancellable search, pagination, observed membership, and truthful basic Details preview), plus remaining production transport and credential-observation requirements under **`M4.01` / `M4.02`**.
**Base Commit:** `8ecd9204e04816bfc617df06816c7bfa818ee6a8` (`main` plus uncommitted M3.5 working tree)
**Audit Strategy (Owner Decision):** Per owner direction, intermediate general audits are omitted during M3–M7; verification is proportional to the feature with focused provider/search/tracking/credential/backup regressions, Debug & Release builds, and native iPhone/iPad simulator UI verification. The comprehensive independent release audit remains reserved for **M8**.

---

## 1. Environment & Toolchain

| Component | Verified Value |
|---|---|
| Host OS / Arch | macOS `26.7.3` (`25G342`) · `x86_64` (native local Mac) |
| Xcode / Swift | Xcode `26.5` (`17F42`) · Apple Swift `6.3.2` (Swift 6 strict concurrency, `SWIFT_DEFAULT_ACTOR_ISOLATION = nonisolated`) |
| Deployment Target | iOS / iPadOS `17.0+` (`PRODUCT_BUNDLE_IDENTIFIER = com.cydoniancitizen.bingee`, zero `UIDesignRequiresCompatibility` overrides) |
| Persistence | GRDB `7.12.0` (MIT, SwiftPM rev `92a554cd0d5e8d67cb18993c6054e73fe42c066c`), SQLite schema `v0`–`v3` unchanged |
| Simulators Verified | `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`, iOS `26.5`), `iPad (A16)` (`94A513A1-186A-461E-8421-D3126E503F89`, iOS `26.5`) |
| Bootstrap Integrity | `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` → `Verified 77 packaged files.` |
| Sealed M1 Manifest | `docs/run-reports/M1_REMEDIATION_R5-evidence/source.sha256` → `0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b` (untouched) |

---

## 2. Implemented Endpoints & Files

### 2.1 Single Transport & Credential Repository (`M4.01` / `M4.02` Completion)

Reused the existing `TMDBClient`, `KeychainTokenStore`, and `DefaultCredentialRepository` without creating a second HTTP client or credential store:

- **`TMDBClient` (`Bingee/Data/TMDB/TMDBClient.swift`):**
  - Ephemeral `URLSession` (`urlCache = nil`, `urlCredentialStorage = nil`, `httpCookieStorage = nil`, `timeoutIntervalForResource = 30`), injected session/base URL/timeout/max-payload-size (`15 s` request timeout, `16 MiB` defensive body limit), redirect blocking (`BlockRedirects`), zero automatic retries.
  - Strict `URLComponents` URL construction enforcing `https://api.themoviedb.org` with no port/userinfo/query/fragment/untrusted base path (accepts both `https://api.themoviedb.org/` and `https://api.themoviedb.org/3`).
  - Explicit cancellation checks before/after transport (`CancellationError` and `URLError(.cancelled)` propagate as `CancellationError`, never surfaced as provider errors).
  - Typed HTTP & transport error mapping (`400/422`/invalid/empty/oversized body → `.invalidRemoteResponse`, `401/403` → `.unauthorizedToken`, `404` → `.missingData`, `429` → `.rateLimited`, `5xx` → `.remoteServiceFailure`, transport IO → `.networkUnavailable`, other → `.unknown`).
  - Credential redaction across `TMDBClient`, `CredentialSnapshot`, and `BingeeError` (`CustomStringConvertible` / `CustomDebugStringConvertible` never print bearer tokens or raw provider bodies).
- **`DefaultCredentialRepository` & `CredentialRepository` (`CredentialRepository.swift`, `TMDBClient.swift`):**
  - Added lock-synchronized monotonic `credentialRevision`, atomic `readCredentialSnapshot()`, and live `observeCredentialChanges() -> AsyncStream<UInt64>` notifications on token save/replacement and removal while keeping the existing generation-fenced Keychain validation flow intact.
  - Added `BingeeError.missingCredentials` to distinguish absent tokens from rejected (`401/403`) credentials.

### 2.2 Provider Endpoints (`M4.03`)

All seven required TMDB v3 GET endpoints are implemented on `TMDBClient` (`TMDBDTOsAndMappers.swift`) with `URLComponents`, `Authorization: Bearer`, `Accept: application/json`, and zero local viewing history or personal payload:

| Purpose | Endpoint | Key Parameters |
|---|---|---|
| Credential validation (existing) | `GET /3/authentication` | Bearer token |
| Film search | `GET /3/search/movie` | `query` (trimmed), `include_adult=false`, `language` (`en-US`/`it-IT`), `page` (`1…500`), optional `primary_release_year` |
| Series search | `GET /3/search/tv` | `query` (trimmed), `include_adult=false`, `language` (`en-US`/`it-IT`), `page` (`1…500`), optional `first_air_date_year` |
| Discover film | `GET /3/discover/movie` | `include_adult=false`, `sort_by=popularity.desc`, `vote_count.gte=10`, `language`, `page` (`1…500`) |
| Discover series | `GET /3/discover/tv` | `include_adult=false`, `sort_by=popularity.desc`, `vote_count.gte=5`, `language`, `page` (`1…500`) |
| Film details | `GET /3/movie/{movie_id}` | Positive validated movie ID, `language` |
| Series details | `GET /3/tv/{series_id}` | Positive validated series ID, `language` |
| Season & episodes | `GET /3/tv/{series_id}/season/{season_number}` | Positive validated series ID, `season_number >= 0`, `language` |

`/3/find/{external_id}` is intentionally omitted until M7.

### 2.3 Modified & Added Files

| File | SHA-256 |
|---|---|
| `Bingee/Core/Errors/BingeeError.swift` | `87f12ef863dd792b1314e9fb25cd4831d97d849a958dae3b771abce14f00d356` |
| `Bingee/Domain/Repositories/CredentialRepository.swift` | `5be3d962f650f2a15dad2ea254042a2ad77d7266f93d9eef198c7a061cd2861d` |
| `Bingee/Domain/Values/ProductionStatus.swift` | `2a97e889b0450c90c50155b3c4db4cd0aa2f1bfb2c9dac805d3a6de1b67c94b9` |
| `Bingee/Data/TMDB/TMDBClient.swift` | `d3db4a58611e8e1f4ab9da736616fd733c7ead496b0376d619e53f1597e3d87b` |
| `Bingee/Data/TMDB/TMDBModels.swift` | `a04d5624957422e61795aab652dbe161912270039cff39a42492f8b9140bb265` |
| `Bingee/Data/TMDB/TMDBDTOsAndMappers.swift` | `20871d7ae0e01e0642d09db37bc855dd375feabcf3fd3cfb4b9ef12ad3197648` |
| `Bingee/Data/TMDB/TMDBSearchService.swift` | `aca5dabb3f293870ca104f131b9c5eb4bf6fad2f5521153ca8944ab3f9ba4b21` |
| `Bingee/Data/TMDB/SearchUITestFixture.swift` | `779d3826cd0c4a72b39e431b2a472db7fd74576285cd7b94afa484ad44734ded` |
| `Bingee/Data/Persistence/PersonalTrackingStore.swift` | `ea86096ecaba0eec0982b4b4e3342e056349e42b216396347982b0e4ba3fa32e` |
| `Bingee/App/AppContainer.swift` | `14cce67dd71d436e3378e186240c6bb042ff7a4c0e8c7d6dfed34590f169fac9` |
| `Bingee/App/BingeeApp.swift` | `647f4ab4b0316e0e8d03f7e19fb36f2b68ff7bdb581e235a07dc701b29210513` |
| `Bingee/App/RootTabView.swift` | `5b3ccd8960fd33758780517a0d7d77f406794713f1f25bc5a0c5b7e86f9c7b5c` |
| `Bingee/Features/Search/SearchController.swift` | `2723d1b027b3e49dabe0834809d85d3bf8705754917e3add733c6fc4dd94f7cb` |
| `Bingee/Features/Search/SearchView.swift` | `8f360620871e259cd111bbdc9a1c8996c1dba3d7e41a50193cdb51473ff9f173` |
| `Bingee/Features/Details/MediaDetailView.swift` | `4b1e736645478a970bdb1de3dbc95c65aa76856b800170139a880b75afcbb8a8` |
| `Bingee/Features/Settings/SettingsView.swift` | `815919a041c7b03192ebed5576bfbd745256139c69ff19defe7a92c5a539fbc4` |
| `Bingee/Resources/Localizable.xcstrings` | `134477c1da32e20e87ac3b85e1b14ba3fe230f0561f58a1060a0c95b3afd6734` |
| `BingeeTests/TMDBProviderM41Tests.swift` | `f9f16910ffe59c82b031c1cd0b2db7205ff9fb0508af02b9239665001a667df2` |
| `BingeeTests/SearchM41Tests.swift` | `2ce0b1a71f4ff6a30663cdb09b0ed55a5d5733954f085f4bd7b8097cf114e521` |
| `BingeeUITests/BingeeUITests.swift` | `bca3c069454e4c35a627af756e8ce932495a6f615139653cbfdd4f4150a116b2` |

---

## 3. Mapping Policies (`M4.03`)

- **Strict DTO isolation:** All `Decodable` wire DTOs are `private` inside `Bingee/Data/TMDB/TMDBDTOsAndMappers.swift` and never cross into `Domain/` or `Features/`.
- **Qualified identities & namespace isolation:** Movie and TV series references use distinct `MediaReference(kind: .movie | .tvSeries, identifier: ExternalIdentifier(provider: .tmdb, literal: ...))` namespaces; positive validated `Int64` IDs are required for all titles, seasons, episodes, and genres.
- **Response identity verification:**
  - `/3/movie/{id}` and `/3/tv/{id}` verify `response.id == requestedID` and reject mismatches, non-positive IDs, or duplicate/negative season IDs/numbers with `BingeeError.invalidRemoteResponse`.
  - `/3/tv/{id}/season/{season_number}` verifies positive season ID, `response.season_number == requestedSeasonNumber`, matching parent season numbers on nested episodes, positive episode IDs and episode numbers (`> 0`), and uniqueness of episode IDs and positions.
- **Title localization & fallback:** Trims localized `title`/`name` and `original_title`/`original_name`; falls back to `original_title`/`original_name` when localized title is missing/blank; preserves `originalTitle` only when non-blank and distinct from the resolved display `title`.
- **Optional metadata normalization:** Invalid or blank civil dates normalize to `nil` via `CivilDate(iso8601:)`; non-positive runtimes normalize to `nil`; TV series `PortableMetadata.runtime` is always `nil` (protecting D-02 Option A); empty/null episode names map to `ExactText("")`; genres preserve provider order, deduplicate by `(TMDB, id)`, validate positive IDs and non-blank labels, and cap at 100.
- **Typed production status:** `ProductionStatus` maps TMDB status wire strings (`Rumored`, `Planned`, `In Production`, `Post Production`, `Released`, `Returning Series`, `Pilot`, `Ended`, `Canceled`/`Cancelled`, else `.unknown`) independently of translated display strings and bridges cleanly to `SeriesCompletionWording`.
- **Missing / `null` vs explicit empty episode arrays (`R-07`):** Custom `Decodable` parsing on `TMDBSeasonDetailsDTO` preserves all three states in `TMDBEpisodeListPresence` (`.missing`, `.nullValue`, `.present([TMDBEpisodeDetails])`). `TMDBSeasonDetails.toSeasonResponse(declaredCount:)` maps `.missing` and `.nullValue` to `episodes = nil` (leaving coverage `.unknown`) and maps only `.present([])` to `episodes = []` (allowing `PersonalTrackingStore.reconcileMetadata` to establish `.knownEmpty` when declared count is `0`).
- **Artwork URL policy (`BACKUP-002`):** `TMDBArtworkURLBuilder` requires a single leading `/`, rejects path traversal (`..`), extra slashes, query/fragment components, and unsupported extensions, and validates every assembled URL (`w500` posters/stills, `w780` backdrops) through `TMDBArtworkPolicy.evaluate(_:)`.

---

## 4. Search State, Pagination, Cancellation & Stale-Response Fencing (`M4.04`)

- **State & pagination (`SearchController.swift`):**
  - `@MainActor @Observable` coordinator backed by `TMDBSearchProviding` (`TMDBSearchService`), `PersonalTrackingStore`, and `CredentialRepository`.
  - Separates primary `SearchPhase` (`.credentialRequired`, `.idle`, `.loading`, `.empty(query:)`, `.results`, `.error(SearchErrorKind)`) from independent `SearchPaginationState` (`.idle`, `.loading(page:)`, `.failed(page:, error:)`).
  - Trims search queries; whitespace-only edits that do not alter the trimmed query avoid redundant network calls; clearing the query resets cleanly to `.idle`.
  - Debounces typed queries at `350 ms` (`SearchController.defaultDebounceDuration`); explicit search submission or media-type switches cancel pending debounce work and execute immediately.
  - Enforces TMDB pagination bounds `1…500` (`effectiveTotalPages = min(max(0, totalPages), 500)`) and preserves provider order while deduplicating across pages by qualified `MediaReference`.
  - Failed pagination requests keep all previously loaded results visible and interactive and expose an inline `"Retry page N"` action.
- **Cancellation & stale-response fencing:**
  - Every query edit, media-type switch, language change (`trackingStore.observePortablePreferences()`), credential removal/replacement (`credentialRepository.observeCredentialChanges()`), and retry cancels `searchTask` and `paginationTask` immediately and increments `searchEpoch`.
  - Before applying any response or error, `SearchController` verifies `!Task.isCancelled` plus exact equality of `(searchEpoch, trimmedQuery, selectedKind, activeLanguage, activeCredentialRevision)` AND synchronously checks `credentialRepository.credentialRevision == expectedRevision` (plus `TMDBSearchService` checks credential revision before and after `TMDBClient` transport).
  - `CancellationError` is never presented as an error state.
- **Library membership & truthful basic Details:**
  - `PersonalTrackingStore.observeMemberReferences()` observes all TMDB aliases of library members in one indexed GRDB query so membership badges stay live across Search, Details, Home, and Restore without introducing a second mutation path.
  - Adding a Search result calls `PersonalTrackingStore.addToLibrary(metadata:)`, atomically persisting valid basic metadata and library membership, preserving original `addedAt` on repeat adds, keeping Movie/Series ID collisions isolated, and preserving ratings, favorites, viewing progress, and imported D-02 `retained_media` / positive series runtime.
  - Navigating from Search to `SearchRoute.title(reference, title, initialMetadata: item.metadata)` opens the existing `MediaDetailsView`, which observes GRDB first and renders a truthful basic Details preview when the title is not yet stored locally, allowing immediate Add to library, Favorite, Rate, and Movie Watched actions without requiring a separate details fetch (M4.3).

---

## 5. Native Apple UI Implementation

Strictly follows the permanent **Apple Native UI and Liquid Glass** policy in `AGENTS.md`:

- Uses the existing `Tab(..., role: .search)` (iOS 18+, `.tabItem` on iOS 17) and attaches native `.searchable(text:prompt:)` + `.onSubmit(of: .search)` directly to `SearchView`. On iOS/iPadOS 26 this automatically adopts Apple's native Liquid Glass search tab bar on iPhone and native top-bar Liquid Glass Search button/field on iPad without custom search chrome.
- Uses native segmented `Picker` for `Movies` / `TV Series` selection, native `ProgressView`, native `ContentUnavailableView` / `ContentUnavailableView.search(text:)`, native `NavigationLink`, native `Button` styles (`.glassProminent` / `.glass` on iOS 26+, `.borderedProminent` / `.bordered` on iOS 17/18), SF Symbols, and `.scrollDismissesKeyboard(.interactively)`.
- Adapts layout natively: compact single-column `LazyVStack` on iPhone (and Accessibility Dynamic Type sizes), adaptive two-column `LazyVGrid` on iPad regular width, and `AnyLayout` vertical stacking at Accessibility text sizes.
- Reuses `MediaPosterView` with honest offline poster placeholders until M4.09's bounded image-loading service arrives in M4.2.
- Added 38 complete English & Italian strings (including native EN/IT String Catalog plurals for `"Showing %lld results"`) bringing `Localizable.xcstrings` to `488` keys with `0` missing EN/IT entries.

---

## 6. Verification Results

### 6.1 Builds (`0` Swift Warnings across all production targets)

| Configuration & Target | Destination | Result |
|---|---|---|
| `Debug` `Bingee` (+ `BingeeWidgets`, `BingeeTests`, `BingeeUITests`) | `iPhone 17` (`iOS 26.5` Simulator) | **PASSED** (`0` Swift warnings in production/M4.1 files) |
| `Release` `Bingee` (+ `BingeeWidgets`) | `generic/platform=iOS Simulator` | **PASSED** (`0` Swift warnings) |
| `Release` `Bingee` (+ `BingeeWidgets`) | `generic/platform=iOS` (`arm64`, `CODE_SIGNING_ALLOWED=NO`) | **PASSED** (`0` Swift warnings) |

### 6.2 Focused Unit & Regression Tests (`iPhone 17`, iOS `26.5`, Serial)

```sh
xcodebuild -scheme Bingee -derivedDataPath /private/tmp/BingeeM41DD \
  -destination 'platform=iOS Simulator,id=EFA51C14-905F-4339-8D43-D3E4C129B624' \
  -parallel-testing-enabled NO -disableAutomaticPackageResolution test-without-building \
  -only-testing:BingeeTests/TMDBProviderM41Tests \
  -only-testing:BingeeTests/SearchM41Tests \
  -only-testing:BingeeTests/TMDBClientTests \
  -only-testing:BingeeTests/LocalizationAndAccessibilityM35Tests \
  -only-testing:BingeeTests/FoundationM31Tests \
  -only-testing:BingeeTests/PersonalTrackingM21Tests \
  -only-testing:BingeeTests/PersonalTrackingM22Tests \
  -only-testing:BingeeTests/CollectionsAndContinueWatchingM23Tests \
  -only-testing:BingeeTests/MetadataM24Tests \
  -only-testing:BingeeTests/SettingsAndBackupM34Tests
```

- **Result:** **`63 / 63` tests across `10` suites PASSED** (`7.937 s`, `0` failed, `0` skipped):
  - `TMDBProviderM41Tests` (`5/5`): all 7 endpoints & `en-US`/`it-IT` URL construction, movie/series/genre/status/artwork mapping, invalid & conflicting identity rejection, missing/`null`/`[]` episode-array R-07 distinctions through `reconcileMetadata`, credential redaction, payload cap, and typed HTTP error classes.
  - `SearchM41Tests` (`6/6`): 350 ms debounce & trimmed queries, media-type switching, pagination clamping (1–500) & deduplication, failed-page retry preserving page 1 results, delayed stale-response rejection & zero cancellation-as-error, credential removal/replacement & portable language change invalidation during in-flight requests, atomic membership add/remove, repeated-add `addedAt` preservation, Movie/Series ID `1399` collision isolation, and preservation of ratings, favorites, and imported `positiveSeriesRuntime` retention.
  - Regression suites: `TMDBClientTests` (`8/8`), `LocalizationAndAccessibilityM35Tests` (`4/4`, verifying all `488` EN/IT keys), `FoundationM31Tests` (`4/4`), `PersonalTrackingM21Tests` (`10/10`), `PersonalTrackingM22Tests` (`12/12`), `CollectionsAndContinueWatchingM23Tests` (`9/9`), `MetadataM24Tests` (`2/2`), `SettingsAndBackupM34Tests` (`3/3`).

### 6.3 Native Search UI Tests (`iPhone 17` & `iPad (A16)`, iOS `26.5`)

- **`iPhone 17`:** **`2 / 2` PASSED** (`testBasicNavigationAcrossTabsAndSettings` + `testM41NativeSearchFlow`, `184.818 s`, `0` failures).
- **`iPad (A16)`:** **`1 / 1` PASSED** (`testM41NativeSearchFlow`, `209.626 s`, `0` failures).
- Exercised via injected `URLProtocol` (`SearchUITestURLProtocol`, `#if DEBUG` only, zero live credentials or network): no-token state → Privacy & Credentials route → idle state → movie search (`pagerr`) → original-title fallback (`Dune: Part Two`) → atomic Add to library (`Movie 1399`) → page 2 failure preserving page 1 results → Retry page 2 & deduplication → TV Series switch (`TV Series 1399` isolated as `Not in library`) → truthful basic Details preview + Add to library → observed membership sync back in Search → `401` unauthorized error with credentials route → offline network error → Home tab remains usable.

---

## 7. Representative Screenshots (`M4_1-evidence/`)

### iPhone 17 (`iOS 26.5`)
- [No Token / Credential Required (Light)](M4_1-evidence/M41-01-Search-NoToken-Light-iPhone17.png)
- [Idle Search (Light)](M4_1-evidence/M41-02-Search-Idle-Light-iPhone17.png)
- [Movie Results & Pagination Error Preserving Page 1 (Light)](M4_1-evidence/M41-03-Search-MovieResults-light-iPhone17.png)
- [Movie Results & Pagination Error (Dark)](M4_1-evidence/M41-03-Search-MovieResults-dark-iPhone17.png)
- [Library Membership Added + Liquid Glass Toast (Light)](M4_1-evidence/M41-04-Search-MembershipAdded-Light-iPhone17.png)
- [TV Series Results & Qualified ID Isolation (Light)](M4_1-evidence/M41-06-Search-TVResults-Light-iPhone17.png)
- [Truthful Basic Details Preview from Search (Light)](M4_1-evidence/M41-07-Search-BasicDetails-Light-iPhone17.png)
- [Unauthorized Error 401 with Credentials Route (Light)](M4_1-evidence/M41-08-Search-ErrorUnauthorized-Light-iPhone17.png)
- [Offline / Network Unavailable Error (Light)](M4_1-evidence/M41-09-Search-ErrorOffline-Light-iPhone17.png)

### iPad (A16) (`iOS 26.5`)
- [No Token / Credential Required (Light)](M4_1-evidence/M41-01-Search-NoToken-Light-iPadA16.png)
- [Idle Search with Floating Top Tab Bar (Light)](M4_1-evidence/M41-02-Search-Idle-Light-iPadA16.png)
- [Adaptive 2-Column Movie Results Grid (Light)](M4_1-evidence/M41-03-Search-MovieResults-light-iPadA16.png)
- [Adaptive 2-Column Movie Results Grid (Dark)](M4_1-evidence/M41-03-Search-MovieResults-dark-iPadA16.png)
- [Library Membership Added (Light)](M4_1-evidence/M41-04-Search-MembershipAdded-Light-iPadA16.png)
- [Truthful Basic Details Preview (Light)](M4_1-evidence/M41-07-Search-BasicDetails-Light-iPadA16.png)
- [Unauthorized Error 401 (Light)](M4_1-evidence/M41-08-Search-ErrorUnauthorized-Light-iPadA16.png)
- [Offline Error (Light)](M4_1-evidence/M41-09-Search-ErrorOffline-Light-iPadA16.png)

---

## 8. Owner Manual Live-TMDB Verification Procedure

No personal token or live TMDB credential was requested or used in automated tests. To verify real TMDB search with your own token on a local simulator or device:

1. Build and run the `Bingee` scheme normally (without `-bingee-ui-testing` launch arguments). Avoid screen recordings, screenshots, HTTP proxies, or shared clipboards while handling your token.
2. Open **Search** without a saved token and confirm the **TMDB token required** state appears while **Home** and **Your bingee** remain usable offline.
3. Tap **Manage TMDB credentials**, paste your TMDB **API Read Access Token** (JWT bearer token, not the legacy API key), and tap **Validate and save**. Navigate back to **Search**.
4. Confirm the idle prompt appears. Search for a movie (for example, a title with multiple pages such as `"Dune"` or `"Star"`), verify 350 ms debounced loading, distinct localized/original titles, and smooth pagination past page 1.
5. Tap **+ Add** on a result and confirm the button updates to **In library** without navigating away; tap the title to open Details and verify local tracking actions work immediately.
6. Switch the segmented picker to **TV Series**, search again, and verify movie and series memberships remain independent.
7. Switch language in **Your bingee → Settings → Appearance & Language** between **English** and **Italiano** and confirm Search re-queries in `en-US` / `it-IT` and updates all labels immediately.
8. Temporarily disable network connectivity and search to confirm the **No network connection** state appears with Retry while **Home** and **Your bingee** stay fully usable offline.
9. Optionally remove the token in **Privacy & Credentials** and confirm Search immediately returns to **TMDB token required** without altering your local library. Clear the clipboard afterward.

---

## 9. Remaining Limitations & Open Prerequisites

- **Deferred M4–M7 product increments (intentionally outside M4.1):**
  - **M4.2 (`M4.05` / `M4.09`):** Discover shelves UI and the dedicated bounded TMDB image-loading service (posters currently use honest `MediaPosterView` placeholders).
  - **M4.3 (`M4.06`–`M4.08`):** Cache-first remote Title Details refresh, 24-hour freshness/locale orchestration, and lazy Season/Episode loading.
  - **M6 / M7:** Calendar refresh orchestration and `/3/find/{external_id}` adapter for TV Time matching.
- **Preserved outstanding M1/M2/M3 platform, conformance & governance items (all remain OPEN / PENDING):**
  - Owner live-token verification (`M4.01` / `M4.02` live check).
  - Mandatory **D-01.5** ARM64 macOS / Xcode `27.2` / Swift `6.4.2` / iOS `27.2` verification.
  - Older-OS **iOS 17 / iOS 18** runtime execution and physical-device accessibility / VoiceOver / Jetsam memory walkthroughs.
  - Explicit owner disposition of **M16-F07** (including gating `#if DEBUG` UI-test fixtures out of distribution Release archives in M8) and **D-05** licensing/App Group/distribution decisions.
  - Cross-platform conformance **`M2.10` / `M2.A3` / `CONF-G` / `CONF-H`** and Android Room 10 **D-04.4** prerequisites.
  - Comprehensive independent release audit reserved for **M8**.
