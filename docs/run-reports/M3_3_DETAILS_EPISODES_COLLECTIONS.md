# M3.3 · Native Details, Seasons, Episodes and Your Bingee

**Date:** 2026-12-14  
**Scope:** `M3.06` (Movie & Series Details), `M3.07` (Seasons, Episode Details & Spoiler Protection), and `M3.08` (Your Bingee Dashboard & Collection Screens). No Settings/backup UI (`M3.09`/`M3.10`), no remote Search/Discover/TMDB metadata networking (`M4`), no History/Statistics implementation (`M5`), no Android production code changes, no backup contract changes, and no modifications to immutable `ios-bootstrap-v2/` files.  
**Git baseline:** Branch `main`, `HEAD = 328a865c66fc60e612f17e5eaee7b1633c997606` plus the existing M1/M2/M3.1/M3.2 working tree.

## Verification environment

- **Host:** macOS `26.7.3` (`25G342`), Intel `x86_64`, Xcode `26.5` (`17F42`), Apple Swift `6.3.2` (Swift 6 language mode), GRDB `7.12.0` (`92a554cd0d5e8d67cb18993c6054e73fe42c066c`), deployment target iOS/iPadOS `17.0`, iOS `26.5` Simulator runtime (`iPhone 17` and `iPad (A16)`).
- **Architecture disclosure:** Verification ran on the native `x86_64` architecture of this Intel Mac (`iOS 26.5` simulators) plus a `generic/platform=iOS` (`arm64`) Release device build. Mandatory `D-01.5` Apple Silicon / Xcode `27.2` verification, older iOS `17`/`18` runtime execution, and physical-device accessibility walkthroughs remain explicitly **PENDING**.

## Implemented architecture and files

### Pure domain policies (`Bingee/Domain/Values/DetailsAndCollectionPolicies.swift`)

- **`EpisodeSpoilerPolicy`:** Enforces exact F-18 / `DOMAIN-PREF-001` visibility semantics (`shouldHideDetails = hideEpisodeSpoilers && !isWatched`). Watched episodes keep titles, overviews, and still placeholders visible; unwatched regular, future, and special episodes hide titles, overviews, still placeholders, and VoiceOver labels/values/hints with zero leakage of raw episode text.
- **`CivilDatePickerBridge`:** UTC-pinned (`TimeZone(secondsFromGMT: 0)`) proleptic Gregorian converter between `CivilDate` and `Foundation.Date` (UTC noon `12:00:00Z`) for `DatePicker` bounds, localized civil-date formatting, and known runtime formatting without timezone off-by-one drift or metadata fabrication.
- **`CollectionDisplayModePolicy`:** Maps the five collections and applicable media filters cleanly onto the **six fixed portable display-preference slots** (`watchedMovies`, `watchedTvSeries`, `watchLaterMovies`, `watchLaterTvSeries`, `favoritesMovies`, `favoritesTvSeries`). Series-only `Watching` and `Abandoned` collections use ephemeral view-local toggles without introducing any new portable slot.
- **`SeriesCompletionWording`:** Selects neutral completion wording when optional rich `productionStatus` is absent (`DOMAIN-PROGRESS-003`).

### Single-transaction offline projections (`Bingee/Data/Persistence/PersonalTrackingStore+Details.swift`, `PersonalTrackingStore+CollectionsAndContinueWatching.swift`)

- **`observeMediaDetails(for:)` / `mediaDetailsSnapshot(for:)`:** Resolves any qualified alias (`PortableStore.resolveMedia`) and reads portable metadata, personal facts (`PortableStore.mediaFacts`), ordered regular/special seasons and stored episodes, `SeriesProgressPolicy` evaluation, `CollectionProjectionPolicy` tracking status & progress fraction, next eligible regular episode, and portable `hideEpisodeSpoilers` inside one GRDB read transaction bound to `(restoreGeneration, mutationRevision, evaluatedOn)`.
- **`observeEpisodeDetails(series:episode:)` / `episodeDetailsSnapshot(series:episode:)`:** Reads locally stored episode metadata, viewing instant, count of earlier unwatched trackable regular episodes (always `0` for specials), and portable `hideEpisodeSpoilers` inside one GRDB read transaction with zero remote episode fetch.
- **`observeCollectionScreen()` / `collectionScreenSnapshot()` & `setCollectionDisplayModes(_:expecting:)`:** Observes all five collections (`fetchCollectionsSnapshot`) together with the six portable display preferences inside one GRDB read transaction and updates one or two applicable portable slots atomically inside a fenced write transaction.
- All new observations reuse `AppDatabase.observeRefreshable(refreshHub:shouldEmit:)` so civil-day rollover / timezone / foreground events (`ProjectionLifecycle` → `refreshProjections()`) update trackability, future-episode indicators, and next-episode eligibility deterministically without timers or database writes.

### Native SwiftUI screens and navigation

- **Shared sheets & components (`Bingee/Features/Details/DetailsSheets.swift`):** `RatingPickerSheet` (1–10 selector + Save/Remove), `CivilDateEditorSheet` (UTC-pinned `DatePicker` with Today / Release or Air Date presets and Clear Date for movie viewing and series completion), `EpisodeStillPlaceholderView` (spoiler-aware 16:9 placeholder), `TrackingFeedbackToast` (Liquid Glass via `bingeeFloatingGlass` on iOS 26+ with `.regularMaterial` fallback on iOS 17/18 and touch-opaque hit-testing), `WrappingChipLayout` (width-constrained adaptive flow layout verified at `AccessibilityXL`), and localized `PersonalTrackingErrorPresentation`.
- **Movie & Series Details (`Bingee/Features/Details/MediaDetailView.swift`):** Replaces the placeholder `MediaDetailView` and `HomeDestinationPlaceholderView`. Renders adaptive hero (poster, optional backdrop surface, title, original title, metadata pills, release date, movie runtime), library add/remove with confirmation dialog, independent favorite toggle, personal 1–10 rating sheet, movie watch/unwatch and viewing-date editor/clear, series progress & derived tracking status, primary Resume action for abandoned series / confirmed Abandon action, historical `series_completion` card with manual completion-date edit/clear (omitted when incomplete), ordered genres & overview (only when present; never fabricated), next-eligible-episode navigation + season jump, and expandable season sections keyed by stable `SeasonReference` with coverage badges, separate navigation vs watched-state controls, future-episode blocking, special-episode tracking semantics, and confirmed bulk season / mark-previous actions. Every mutation passes `WriteFence(generation: restoreGeneration, revision: mutationRevision)`.
- **Episode Details (`Bingee/Features/Details/EpisodeDetailsView.swift`):** Reuses locally stored episode data, enforces `EpisodeSpoilerPolicy` across nav title, still placeholder, episode title, overview, and accessibility, supports watch/unwatch with conditional Undo toast, future-episode blocking, confirmed mark-previous regular episodes, and compare-and-update viewing-date editing via `store.editEpisodeWatchedDate(for:expectedWatchedAt:to:expecting:)`. Season expansion state in `MediaDetailsView` is preserved across push/pop navigation.
- **Your Bingee Dashboard (`Bingee/Features/YourBingee/YourBingeeView.swift`):** Reuses `observeCollectionsDashboardPreview(limit: 7)` for accurate single-snapshot collection counts, Watching and Favorites 7-item horizontal poster shelves, adaptive 2/3-column collection shortcut cards (1-column at accessibility sizes), empty-library state with direct Search tab navigation, Settings toolbar button (`your_bingee.settings_button`), and honest M5 availability destinations (`FutureMilestoneDestinationView`) for Viewing History and Statistics with zero fabricated metrics.
- **Collection Screens (`Bingee/Features/YourBingee/CollectionDetailView.swift`):** Dedicated destinations for Watching, Watch Later, Watched, Favorites, and Abandoned reusing `CollectionProjectionPolicy.filterAndSort` (applicable Movie/Series segmented filter, local `.searchable` over title and original title, all 4 deterministic sort orders), List/Grid toggle mapped to the 6 portable preference slots, out-of-library Favorite badges and preservation, contextual menus (Favorite, Rate, Movie watch/unwatch, Abandon/Resume, confirmed Remove from library, Add to library), and native feedback toasts.
- **Typed Navigation (`Bingee/App/RootTabView.swift`, `HomeView.swift`):** Home `.title` and `.episode` routes now open `MediaDetailsView` and `EpisodeDetailsView`; `ShellNavigation.Route` adds typed `.collection`, `.title`, `.episode`, `.historyPlaceholder`, and `.statisticsPlaceholder` routes on the independent Personal tab stack; committed even restore-generation changes reset all tab stacks and re-identify tab roots.
- **Localization & Fixture (`Bingee/Resources/Localizable.xcstrings`, `HomeFixture.swift`, `AppContainer.swift`, `BingeeApp.swift`):** Added 186 English and Italian string catalog entries (299 total keys) and an opt-in `#if DEBUG` `-bingee-m33-fixture` (with optional `-bingee-hide-spoilers`) seeding an isolated in-memory database without modifying `-bingee-home-fixture`.

## File checksums (SHA-256)

| File | SHA-256 |
| --- | --- |
| `Bingee/Domain/Values/DetailsAndCollectionPolicies.swift` | `8bd78afc0f60702f0ed96af395dac0ab3ed65a8021fae80f37993866bccb0c14` |
| `Bingee/Data/Persistence/PersonalTrackingStore+Details.swift` | `fd440c6ae9c4040552f15b4b6cf0c2d647ca0da2beabb05a2f02eeb01dd8f204` |
| `Bingee/Data/Persistence/PersonalTrackingStore+CollectionsAndContinueWatching.swift` | `d4513b165f168a424d9bb90eb8e257fde676ff5a0f43a1d854f02c499eabe95c` |
| `Bingee/Data/Persistence/HomeFixture.swift` | `471f37970bd4925fce3a16659c51d3d2f920c737499e30aaddda8ea7b4b16112` |
| `Bingee/Features/Details/DetailsSheets.swift` | `1264689738bbe6261d3d9a18cde644a916882642af7810fdcc6d7094fcdf1a6d` |
| `Bingee/Features/Details/MediaDetailView.swift` | `ab5c075e3201b7cb7e0c10b910f2809ed988447b67dbec196d1e4135ed9df04d` |
| `Bingee/Features/Details/EpisodeDetailsView.swift` | `06268c22a5aece55fd7f9a99da19ae438a76d968595e06751fccd25e35e2583b` |
| `Bingee/Features/YourBingee/YourBingeeView.swift` | `e1e77a94f9e81e97aee872b9fe04246c5f5860cbf6e7ab8655e7d66213c6da6b` |
| `Bingee/Features/YourBingee/CollectionDetailView.swift` | `d04f126dc8c4d1734c655ea329e96373470e6baf24f328b03bb63630a70cea67` |
| `Bingee/Features/Home/HomeView.swift` | `c6ad581de7bd04750ec48477a0ca72df60605c1cbeb50e52606ad1d6a348759d` |
| `Bingee/App/RootTabView.swift` | `ee27cd8bba3326c8cefacdfa27bdd6123335cd235b748570f7020a8f72e9cbf4` |
| `Bingee/App/AppContainer.swift` | `08be274d71b25bec6e507700c851b27fead2b0f8f241bdfb16c1b83b9f4e9f63` |
| `Bingee/App/BingeeApp.swift` | `34f0694ba3f65889bec4c7f9cc81bf6618304281f740660e9d95e150f149e1c4` |
| `Bingee/Resources/Localizable.xcstrings` | `234f5c1fac86712cf3a4d87503985f8f04af7cf96144b073b85db9ac8e44d62d` |
| `BingeeTests/DetailsAndCollectionsM33Tests.swift` | `5828f774a2a12106fc02c3ac00473c6d9beaea73d8c8ad063792505871049e49` |
| `BingeeUITests/BingeeUITests.swift` | `313993d3f887ab9e8729f844ae27dc4dde32ed8273b0aeb087b8ace5845d797a` |
| `bingee-icon.svg` | `8c621579bb609a742738a22b67f63248551650cba763c1b067e2e54009d6e934` |
| `docs/run-reports/M1_REMEDIATION_R5-evidence/source.sha256` | `0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b` |

## Verification commands and results

```sh
phone=EFA51C14-905F-4339-8D43-D3E4C129B624 # iPhone 17 (iOS 26.5)
pad=94A513A1-186A-461E-8421-D3126E503F89   # iPad (A16) (iOS 26.5)

# 1. Debug build-for-testing (Bingee, BingeeWidgets, BingeeTests, BingeeUITests)
xcodebuild -scheme Bingee -configuration Debug \
  -destination "platform=iOS Simulator,id=$phone" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution build-for-testing -jobs 4

# 2. Unit & M2/M3 tracking regressions (8 suites, 57 tests)
xcodebuild -scheme Bingee -destination "platform=iOS Simulator,id=$phone" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution \
  -resultBundlePath /private/tmp/BingeeM33-unit.xcresult test-without-building \
  -only-testing:BingeeTests/DetailsAndCollectionsM33Tests \
  -only-testing:BingeeTests/HomeM32Tests \
  -only-testing:BingeeTests/FoundationM31Tests \
  -only-testing:BingeeTests/TMDBClientTests \
  -only-testing:BingeeTests/PersonalTrackingM21Tests \
  -only-testing:BingeeTests/PersonalTrackingM22Tests \
  -only-testing:BingeeTests/CollectionsAndContinueWatchingM23Tests \
  -only-testing:BingeeTests/MetadataM24Tests

# 3. Native iPhone & iPad UI tests
xcodebuild -scheme Bingee -destination "platform=iOS Simulator,id=$phone" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution test-without-building \
  -only-testing:BingeeUITests/BingeeUITests
xcodebuild -scheme Bingee -destination "platform=iOS Simulator,id=$pad" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution test-without-building \
  -only-testing:BingeeUITests/BingeeUITests/testM33DetailsSeasonsEpisodesAndYourBingee

# 4. Release builds (iOS Simulator + generic/platform=iOS arm64) & immutable bootstrap check
xcodebuild -scheme Bingee -configuration Release \
  -destination "platform=iOS Simulator,id=$phone" \
  -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution build -jobs 4
xcodebuild -scheme Bingee -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath /private/tmp/BingeeReleaseDevice \
  -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build -jobs 4
python3 ios-bootstrap-v2/docs/run-reports/verify-package.py
```

### Observed outcomes

- **Debug `build-for-testing`:** **PASSED** (`0` Swift compiler warnings).
- **Release `build` (iOS Simulator `Bingee` + `BingeeWidgets`):** **PASSED** (`0` Swift compiler warnings).
- **Release `build` (`generic/platform=iOS` `arm64`, `CODE_SIGNING_ALLOWED=NO`):** **PASSED** (`0` Swift compiler warnings; packaged unsigned Desktop `.ipa` on owner request, SHA-256 `64f79747c8251f488bcdcca164ec763e681928e57ac6344d065ecce2ceefb383`).
- **Swift Testing suites (`iPhone 17`, iOS `26.5`):** **57/57 tests PASSED across 8 suites** (`6.216 s`, `0` failed, `0` skipped):
  - `DetailsAndCollectionsM33Tests`: **7/7 passed** — offline movie/series Details & alias resolution without fabrication, membership/favorites/ratings & movie viewing-date mutations, season bulk mark/unmark, mark-previous, future blocking, specials, episode compare-and-update date editing & civil-day rollover, `EpisodeSpoilerPolicy` & VoiceOver redaction, abandonment/resume & historical completion date editing, dashboard 7-item previews & counts, collection filters/title+originalTitle search/sorting/6 portable display modes/out-of-library favorites, stale `WriteFence` rejection, rolled-back/committed restore invalidation & `ShellNavigation` reset.
  - `HomeM32Tests`: **5/5 passed**.
  - `FoundationM31Tests`: **4/4 passed**.
  - `TMDBClientTests`: **8/8 passed**.
  - `PersonalTrackingM21Tests`: **10/10 passed**.
  - `PersonalTrackingM22Tests`: **12/12 passed**.
  - `CollectionsAndContinueWatchingM23Tests`: **9/9 passed**.
  - `MetadataM24Tests`: **2/2 passed**.
- **Native XCUITest (`iPhone 17`, iOS `26.5`):** **6/6 passed** — `testAppLaunchesAndEntersOfflineShell`, `testBasicNavigationAcrossTabsAndSettings`, `testItalianOfflineLaunch`, `testHomeOffline` (verified Home→Series Details, Home→Episode Details, Mark Next, Undo, Dismiss, Summary/All), `testM33DetailsSeasonsEpisodesAndYourBingee` (Light & Dark), and `testM33SpoilersAndLargeDynamicType` (`AccessibilityXL` + `hideEpisodeSpoilers = true`).
- **Native XCUITest (`iPad (A16)`, iOS `26.5`):** **1/1 passed** — `testM33DetailsSeasonsEpisodesAndYourBingee` (Light & Dark).
- **Immutable bootstrap integrity:** `Verified 77 packaged files.`

## Verified screenshots

| Screen | iPhone 17 (Light) | iPhone 17 (Dark) | iPad (A16) (Light) | iPad (A16) (Dark) |
| --- | --- | --- | --- | --- |
| Movie Details | [Phone-MovieDetails-light.png](M3_3-evidence/Phone-MovieDetails-light.png) | [Phone-MovieDetails-dark.png](M3_3-evidence/Phone-MovieDetails-dark.png) | [Pad-MovieDetails-light.png](M3_3-evidence/Pad-MovieDetails-light.png) | [Pad-MovieDetails-dark.png](M3_3-evidence/Pad-MovieDetails-dark.png) |
| Series Details (Expanded Seasons) | [Phone-SeriesDetails-Expanded-light.png](M3_3-evidence/Phone-SeriesDetails-Expanded-light.png) | [Phone-SeriesDetails-Expanded-dark.png](M3_3-evidence/Phone-SeriesDetails-Expanded-dark.png) | [Pad-SeriesDetails-Expanded-light.png](M3_3-evidence/Pad-SeriesDetails-Expanded-light.png) | [Pad-SeriesDetails-Expanded-dark.png](M3_3-evidence/Pad-SeriesDetails-Expanded-dark.png) |
| Episode Details | [Phone-EpisodeDetails-light.png](M3_3-evidence/Phone-EpisodeDetails-light.png) | [Phone-EpisodeDetails-dark.png](M3_3-evidence/Phone-EpisodeDetails-dark.png) | [Pad-EpisodeDetails-light.png](M3_3-evidence/Pad-EpisodeDetails-light.png) | [Pad-EpisodeDetails-dark.png](M3_3-evidence/Pad-EpisodeDetails-dark.png) |
| Your Bingee Dashboard | [Phone-YourBingee-light.png](M3_3-evidence/Phone-YourBingee-light.png) | [Phone-YourBingee-dark.png](M3_3-evidence/Phone-YourBingee-dark.png) | [Pad-YourBingee-light.png](M3_3-evidence/Pad-YourBingee-light.png) | [Pad-YourBingee-dark.png](M3_3-evidence/Pad-YourBingee-dark.png) |
| Collection (List Mode) | [Phone-Collection-List-light.png](M3_3-evidence/Phone-Collection-List-light.png) | — | [Pad-Collection-List-light.png](M3_3-evidence/Pad-Collection-List-light.png) | — |
| Collection (Grid Mode) | [Phone-Collection-Grid-light.png](M3_3-evidence/Phone-Collection-Grid-light.png) | [Phone-Collection-Grid-dark.png](M3_3-evidence/Phone-Collection-Grid-dark.png) | [Pad-Collection-Grid-light.png](M3_3-evidence/Pad-Collection-Grid-light.png) | [Pad-Collection-Grid-dark.png](M3_3-evidence/Pad-Collection-Grid-dark.png) |
| Large Dynamic Type (`AccessibilityXL`) & Spoilers | [Your Bingee](M3_3-evidence/Phone-LargeType-YourBingee.png) · [Series (Spoilers)](M3_3-evidence/Phone-LargeType-SeriesDetails-Spoilers.png) · [Episode (Spoilers)](M3_3-evidence/Phone-LargeType-EpisodeDetails-Spoilers.png) | — | — | — |

## Remaining limitations and deferred scope

- **Deferred scope (outside M3.3):** Settings & preference editors (`M3.09`), Files backup import/export UI (`M3.10`), remote TMDB Search/Discover/metadata refresh & remote poster/backdrop/still loading (`M4`), Viewing History & Statistics (`M5`), local calendar refresh & UserNotifications (`M6`), and TV Time/Widgets/Shortcuts (`M7`).
- **Pending platform & milestone verifications:** Native ARM64 simulator re-execution on Apple Silicon, mandatory `D-01.5` ARM64/Xcode `27.2` verification, older iOS `17`/`18` runtime execution, physical-device VoiceOver walkthroughs, and open M1/M2 gates (`M16-F07`, `M2.10`, `M2.A3`, `CONF-G`/`H`, `D-04.4`) remain **OPEN / PENDING**.
