# M3.2 · Native Home and Continue Watching

**Date:** 2026-12-14  
**Scope:** `M3.05` only (Native Home screen and Continue Watching) — no remote Search, Discover, or metadata networking; no M3.06 work; no changes to Android production code, backup wire semantics, or immutable `ios-bootstrap-v2/` files.  
**Git baseline:** Branch `main`, `HEAD = 328a865c66fc60e612f17e5eaee7b1633c997606` plus the uncommitted M1/M2/M3.1/M3.2 working tree.

## Verification environment

- **Current verification host:** macOS `26.7.3` (`25G342`), Intel `x86_64`, Xcode `26.5` (`17F42`), Apple Swift `6.3.2` (Swift 6 language mode), GRDB `7.12.0` (`92a554cd0d5e8d67cb18993c6054e73fe42c066c`), deployment target iOS/iPadOS `17.0`, iOS `26.5` Simulator runtime (`iPhone 17` and `iPad (A16)`).
- **Architecture disclosure:** The workspace executed on an Intel (`x86_64`) Mac rather than an ARM64 Mac. Earlier baseline M3.1/M3.2 checks ran on an ARM64 Mac (`macOS 27.2.1` / `Xcode 27.2` / `iPhone 18 Pro`), while this complete `M3.05` refinement pass (poster cards, Liquid Glass floating chrome with iOS 17/18 fallback, offline mode presentation, spoiler-aware single-snapshot projection, expanded unit/UI coverage, and iPhone + iPad Light/Dark verification) was built and verified on the local `x86_64` simulator host. Native ARM64 simulator re-execution for the updated `M3.05` UI, mandatory `D-01.5` ARM64 verification, and older iOS `17`/`18` runtime execution remain explicitly **PENDING**.

## Implementation and architecture

- **Single-snapshot offline projection (`Bingee/Data/Persistence/PersonalTrackingStore+Home.swift`):**
  - `observeHome(asOf:)` and `homeSnapshot(asOf:)` read Continue Watching (`Self.fetchContinueWatchingSnapshot`), local release events, and portable `hideEpisodeSpoilers` preferences inside one coherent GRDB read transaction bound to the same civil day (`evaluatedOn`), `restoreGeneration`, and `mutationRevision`.
  - Uses existing `database.observeRefreshable(refreshHub:shouldEmit:)` (`ProjectionRefreshHub` / `RefreshableObservation`) so civil-day rollover, timezone changes, significant time changes, and foreground refreshes (`ProjectionLifecycle`) re-evaluate both Continue Watching and Release Events deterministically without timers or DB mutations; older `(restoreGeneration, mutationRevision)` coordinates and equal snapshots are suppressed.
  - Release-event query enforces `DOMAIN-CALENDAR-001` / `R-11` / `F-03`: gates events by active `library_membership`, deduplicates per local media owner across multiple aliases (`ROW_NUMBER() OVER (PARTITION BY r.media_id ...)`), spans civil days `today - 7` through `today + 30` inclusive (provisional iOS window; no new cross-platform parity claim), ranks `today` first, then earliest future (`Upcoming`), then most recent past (`Available`), and breaks same-day ties with `EPISODE_AIRING` before `SEASON_PREMIERE` before `MOVIE_RELEASE`, followed by deterministic Unicode case-folded title and qualified `MediaReference` (`CollectionProjectionPolicy.compareTitleAndIdentity`).
  - Carries typed `HomeReleaseEventKind` (`.movieRelease`, `.seasonPremiere`, `.episodeAiring`), `posterURL`, `subjectTitle` (`episodes.title` / `seasons.name`), and `Summary` (up to `3` per group) vs `All` slices over the exact same ranked event identities.
- **Native styling, poster cards, and Liquid Glass (`Bingee/Core/Components/FoundationStyle.swift`):**
  - Added elevated adaptive card tokens (`BingeeStyle.surface`, `surfaceSecondary`, `surfaceBorder`, `accentForeground`) tailored for Bingee's light (`#F7F7FA`) and dark (`#141824`) canvases so dark-mode cards remain elevated and high-contrast.
  - Added offline-safe 2:3 `MediaPosterView` (distinct TV/Movie SF Symbols and subtle monogram treatment; accepts `posterURL` for M4 enrichment with zero network requests in M3.2).
  - Added `bingeeFloatingGlass(in:)` applying Apple Liquid Glass (`.glassEffect(.regular, in:)`) on `#available(iOS 26.0, *)` for floating chrome (Undo/feedback toast) while falling back cleanly to `.regularMaterial` + hairline border + subtle shadow on iOS 17/18. Content cards remain on opaque native `BingeeStyle.surface` per Apple HIG.
- **Native Home screen (`Bingee/Features/Home/HomeView.swift`):**
  - Renders Loading (`ProgressView`), Error (`ContentUnavailableView` + `Retry`), Offline status pill (`Offline mode · Local library only`, derived locally from `CredentialRepository.readToken() == nil` with zero network I/O), Empty states for Continue Watching and Releases, adaptive horizontal Continue Watching shelf, and Upcoming/Available release groups with `Summary` / `All` segmented control plus inline `Show all (N)` affordance when truncated.
  - Each Continue Watching card presents a 2:3 poster card, series title navigation link, exact `ProgressFraction` bar + `watched / total` count (only when coverage is sufficient; never fabricated), `Last watched` indicator, recessed `Up next` episode navigation block (respecting portable `hideEpisodeSpoilers` and UTC-pinned `HomeCivilDatePresentation` relative/short civil dates), and full-width `Mark as watched` button.
  - Delegates mutations exclusively to existing M2 `PersonalTrackingStore.markNextEpisodeWatched(for:requireExactRevision:true)` and `undoEpisodeMark(_:)`. Only a committed insert (`didInsert == true`) surfaces a conditional `Undo` button in the floating bottom toast; stale or rejected actions never trigger compensating writes and surface clear localized feedback with VoiceOver focus (`@AccessibilityFocusState`).
  - Adapts across iPhone (single-column + peeking horizontal shelf) and iPad (2-to-3-column Continue Watching shelf + 2-column Upcoming/Available release groups), collapses cleanly under accessibility Dynamic Type sizes (`dynamicTypeSize.isAccessibilitySize`), and respects `accessibilityReduceMotion` for state transitions.
  - SwiftUI `.task(id: retry)` and `.task(id: action)` own observation and mutation lifetimes; `.onDisappear` cancels in-flight actions and `RefreshableObservation.Iterator` deinit synchronously cancels GRDB observation and unregisters from `ProjectionRefreshHub`.
- **Typed navigation & restore invalidation (`Bingee/App/RootTabView.swift`):**
  - `HomeRoute` carries typed qualified `MediaReference` (`.title`) and `(MediaReference, EpisodeReference, ...)` (`.episode`) routes to `HomeDestinationPlaceholderView` (preserving the M3.05 boundary without starting M3.06).
  - `AppDatabase.restoreGenerations()` resets `ShellNavigation.home` and re-identifies `HomeView` on any changed even restore generation, clearing stale UI state and refreshing projections; `HomeView` also clears pending actions and feedback tokens on restore generation change.
- **Branding & localization:**
  - Preserved the authoritative owner-approved `bingee-icon.svg` (`SHA-256 8c621579bb609a742738a22b67f63248551650cba763c1b067e2e54009d6e934`, `BingeeLogo.imageset` + opaque 1024×1024 `AppIcon`); zero obsolete `BingeeMark` references.
  - All 35 Home strings are localized in English and Italian in `Bingee/Resources/Localizable.xcstrings`.
- **Deterministic fixtures (`Bingee/Data/Persistence/HomeFixture.swift`):**
  - Opt-in `#if DEBUG` launch argument `-bingee-home-fixture` seeds an isolated in-memory database at frozen UTC noon `2026-12-14` with synthetic titles, multi-alias series (`91` on `Northbound`), episode viewings, and dated releases without touching credentials or the personal database.

## File checksums (SHA-256)

| File | SHA-256 |
|---|---|
| `Bingee/Core/Components/FoundationStyle.swift` | `119f52f5e5fa6be3aa3a0ba3e50ac634b72ee87a8ada721e2fe71203dda8b0a5` |
| `Bingee/Data/Persistence/PersonalTrackingStore+Home.swift` | `7fe042a4bca9c1aa2bb79324120f9d8f062563d333459987ba18faf13bf9e73b` |
| `Bingee/Data/Persistence/HomeFixture.swift` | `fc922d8ee3697be81af858142a8219787147fedde0af40879c66246b368a3097` |
| `Bingee/Features/Home/HomeView.swift` | `5af472be3d40fcd6aae9b93b9be822824b83c140d695cb19f6e2233dc213f6c6` |
| `Bingee/App/RootTabView.swift` | `435654155e301af39013b1bad9b3c1844257e1f51513db9228bd8355cd461548` |
| `Bingee/Resources/Localizable.xcstrings` | `2979ed2b0a0e82eb845b7c42094e99401e2e616035b48d75321e777cb56dd4bc` |
| `BingeeTests/HomeM32Tests.swift` | `b4ab0360f75c07cc4deb0c2bc8e1221bb8908f2714c52bc9e658404d422942a3` |
| `BingeeUITests/BingeeUITests.swift` | `4eedc90ce3713cab6a838df4202b84f7a74b883ad2d59aa7aaddba78a6253952` |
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

# 2. Focused Home, Foundation, Credential, Tracking Regressions, and iPhone UI tests
xcodebuild -scheme Bingee -destination "platform=iOS Simulator,id=$phone" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution \
  -resultBundlePath /private/tmp/BingeeM32-iphone.xcresult test-without-building \
  -only-testing:BingeeTests/HomeM32Tests \
  -only-testing:BingeeTests/FoundationM31Tests \
  -only-testing:BingeeTests/TMDBClientTests \
  -only-testing:BingeeTests/PersonalTrackingM21Tests \
  -only-testing:BingeeTests/PersonalTrackingM22Tests \
  -only-testing:BingeeTests/CollectionsAndContinueWatchingM23Tests \
  -only-testing:BingeeTests/MetadataM24Tests \
  -only-testing:BingeeUITests/BingeeUITests

# 3. iPad Home UI tests (Light, Dark, Navigation, Mark Next, Undo, Summary/All)
xcodebuild -scheme Bingee -destination "platform=iOS Simulator,id=$pad" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution \
  -resultBundlePath /private/tmp/BingeeM32-ipad.xcresult test-without-building \
  -only-testing:BingeeUITests/BingeeUITests/testHomeOffline

# 4. Release build (Bingee + embedded BingeeWidgets)
xcodebuild -scheme Bingee -configuration Release \
  -destination "platform=iOS Simulator,id=$phone" \
  -onlyUsePackageVersionsFromResolvedFile -disableAutomaticPackageResolution build -jobs 4

# 5. Export UI screenshot attachments and verify immutable bootstrap
xcrun xcresulttool export attachments --path /private/tmp/BingeeM32-iphone.xcresult --output-path /private/tmp/BingeeM32-iphone-attachments
xcrun xcresulttool export attachments --path /private/tmp/BingeeM32-ipad.xcresult --output-path /private/tmp/BingeeM32-ipad-attachments
python3 ios-bootstrap-v2/docs/run-reports/verify-package.py
```

### Observed outcomes

- **Debug `build-for-testing`:** **PASSED** (`0` Swift compiler warnings).
- **Release `build` (`Bingee` + `BingeeWidgets`):** **PASSED** (`0` Swift compiler warnings).
- **Swift Testing focused + tracking regressions (`iPhone 17`, iOS `26.5`):** **50/50 tests PASSED across 7 suites** in `6.632 s`, **`0` failed, `0` skipped, `0` SQLite teardown unlink diagnostics**:
  - `HomeM32Tests`: **5/5 passed** (`0.914 s`) — empty & populated Home, `Summary`/`All` identical identities & limits, civil-day rollover via `refreshProjections()`, release window bounds `[-7, +30]`, membership gating, alias deduplication (`R-11`), today > future > recent priority & same-day episode-over-premiere tie-break, case-insensitive Unicode title ties, coherent `hideEpisodeSpoilers` observation, atomic Mark Next & conditional Undo, stale `mutationRevision` / `targetEpisodeMismatch` / stale Undo rejection, successful & failed/rolled-back `database.replace` generation invalidation + `ShellNavigation` reset, observation cancellation cleanup, UTC civil-date formatting, and zero-credential offline execution.
  - `FoundationM31Tests`: **4/4 passed** (`0.048 s`) — offline launch defaults, independent tab stacks & replacement reset, theme/refresh lifecycle, and authoritative `bingee-icon.svg` / `AppIcon` branding checks.
  - `TMDBClientTests`: **8/8 passed** (`0.178 s`).
  - `PersonalTrackingM21Tests`: **10/10 passed** (`0.982 s`).
  - `PersonalTrackingM22Tests`: **12/12 passed** (`1.043 s`).
  - `CollectionsAndContinueWatchingM23Tests`: **9/9 passed** (`2.465 s`, including large-library `EXPLAIN QUERY PLAN` check).
  - `MetadataM24Tests`: **2/2 passed** (`0.997 s`).
- **XCUITest (`iPhone 17`, iOS `26.5`):** **4/4 passed** (`116.372 s`) — `testAppLaunchesAndEntersOfflineShell`, `testBasicNavigationAcrossTabsAndSettings`, `testItalianOfflineLaunch`, and `testHomeOffline` (Light + Dark, offline badge, typed Media & Episode navigation, Mark Next `S1 E3` → `S1 E4`, Liquid Glass Undo toast, Undo back to `S1 E3`, Dismiss, Summary → All expanding `Winter Letters`).
- **XCUITest (`iPad (A16)`, iOS `26.5`):** **1/1 passed** (`81.511 s`) — `testHomeOffline` (2-column Continue Watching shelf, 2-column Upcoming/Available Releases, Light + Dark + Undo).
- **Immutable bootstrap integrity:** `Verified 77 packaged files.`

## Verified screenshots

| Capture | iPhone 17 (iOS 26.5) | iPad (A16) (iOS 26.5) |
| --- | --- | --- |
| Populated Home · Light | [Phone-Home-light.png](M3_2-evidence/Phone-Home-light.png) | [Pad-Home-light.png](M3_2-evidence/Pad-Home-light.png) |
| Populated Home · Dark | [Phone-Home-dark.png](M3_2-evidence/Phone-Home-dark.png) | [Pad-Home-dark.png](M3_2-evidence/Pad-Home-dark.png) |
| Mark Next & Liquid Glass Undo | [Phone-Home-Undo.png](M3_2-evidence/Phone-Home-Undo.png) | [Pad-Home-Undo.png](M3_2-evidence/Pad-Home-Undo.png) |
| Empty Offline Home · Dark (EN) | [Phone-Shell-dark.png](M3_2-evidence/Phone-Shell-dark.png) | — |
| Empty Offline Home · Light (IT) | [Phone-Shell-light-it.png](M3_2-evidence/Phone-Shell-light-it.png) | — |
| Smoke Regressions | [Onboarding](M3_2-evidence/Phone-Onboarding-light.png) · [Settings](M3_2-evidence/Phone-Settings-dark.png) | — |

## Remaining limitations and deferred scope

- **Deferred features (outside `M3.05`):** Full Title Details & Episode Details (`M3.06`), Your Bingee dashboard & collection screens, Backup import/export UI, remote Search/Discover/TMDB metadata & poster image loading (`M4`), and M6 Calendar refresh / Notifications (`last successful refresh` timestamp is intentionally omitted until remote refresh exists).
- **Provisional display parameters:** The local release window (`today - 7` through `today + 30`) and Summary cap (`3` per group) are provisional local presentation bounds pending M6 calendar parity review; no new cross-platform parity claim is introduced.
- **Pending platform & milestone verifications:** Native ARM64 simulator re-verification of this updated `M3.05` UI on Apple Silicon, mandatory `D-01.5` ARM64/Xcode `27.2` verification, older iOS `17`/`18` runtime execution, physical-device VoiceOver / accessibility Dynamic Type / Reduce Motion walkthroughs, owner live-token check, and open M1/M2 gates (`M16-F07`, `M2.10`, `M2.A3`, `CONF-G`/`H`, `D-04.4`) remain **OPEN / PENDING**.
