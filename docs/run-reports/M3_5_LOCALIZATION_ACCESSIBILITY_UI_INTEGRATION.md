# M3.5 Execution Report · Localization, Accessibility, Apple Native UI and End-to-End UI Integration

**Date:** 2026-12-15
**Scope:** Permanent **Apple Native UI and Liquid Glass** architecture policy (`AGENTS.md`, `IMPLEMENTATION_PLAN.md`), **`M3.11`** (Complete EN/IT Localization, Accessibility, and Adaptive Layout polish), and **`M3.12`** (End-to-End Offline Backup UI Integration and M3 Acceptance Evaluation `M3.A1`–`M3.A3`).
**Base Commit:** `8ecd920` (`main`)
**Audit Strategy (Owner Decision):** Per owner direction, intermediate general audits are omitted during M3–M7; this increment completes `M3.11`/`M3.12` with focused feature tests, full serial Debug regression, iPhone/iPad UI integration, and independent `compare.py` verification. The comprehensive independent release audit remains reserved for **M8**.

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

## 2. Implemented Changes

### 2.1 Permanent Apple Native UI & Liquid Glass Policy (`AGENTS.md` / `IMPLEMENTATION_PLAN.md`)

- Recorded the mandatory **Apple Native UI and Liquid Glass** policy in [AGENTS.md](../../AGENTS.md#apple-native-ui-and-liquid-glass-mandatory-permanent-policy) and referenced it in [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md).
- Applied the policy across all M3 SwiftUI screens and shared components:
  - **`FoundationStyle.swift`:** Replaced manual hex surface/canvas/border definitions with Apple semantic system colors (`.systemGroupedBackground`, `.secondarySystemGroupedBackground`, `.tertiarySystemFill`, `.separator`) while keeping the high-contrast amber/gold brand accent (`BingeeStyle.accent`). Removed synthetic Liquid Glass imitation border/shadow overlays from the iOS 17/18 fallback in `bingeeFloatingGlass(in:)` so older OS versions render pure native `.regularMaterial` while iOS 26+ uses official `.glassEffect(.regular, in:)`. Removed synthetic card stroke outlines from `bingeeCardSurface`. Added availability-guarded `bingeeProminentButtonStyle()` (`.glassProminent` / `.borderedProminent`), `bingeeSecondaryButtonStyle()` (`.glass` / `.bordered`), and `AdaptiveGlassContainer` (`GlassEffectContainer` on iOS 26+).
  - **`RootTabView.swift`:** Adopted native iOS 18+ `Tab(...)` API (including `Tab(..., role: .search)` for automatic iOS/iPadOS 26 Liquid Glass tab bar and detached Search lens adaptation) with `#available(iOS 18.0, *)` fallback to `.tabItem` on iOS 17.
  - **`DetailsSheets.swift` & `HomeView.swift`:** Replaced manually drawn `RoundedRectangle` + `strokeBorder` rating buttons in `RatingPickerSheet` with official native SwiftUI prominent/secondary buttons inside `AdaptiveGlassContainer`, removed the sheet's custom canvas background override, and unified Home's duplicated floating Undo bar onto the shared `TrackingFeedbackToast`.
  - **`MediaDetailView.swift` & `EpisodeDetailsView.swift`:** Replaced the manual season expand/collapse accordion (`Button` + hand-switched chevrons) with native SwiftUI `DisclosureGroup(isExpanded:content:label:)`, separated `seasonActionsMenu` cleanly as a sibling control to prevent nested interactive buttons, removed the unnecessary custom `.simultaneousGesture(TapGesture())` on `NavigationLink`, removed manual `.buttonBorderShape(.roundedRectangle(radius: 14))` overrides, and adopted native prominent/secondary/borderless button styles.
  - **`SettingsView.swift`, `BackupRestoreView.swift` & `OnboardingView.swift`:** Removed all `.scrollContentBackground(.hidden).background(BingeeStyle.canvas)` overrides across the six native `Form` screens (`SettingsView`, `AppearanceSettingsView`, `NotificationSettingsView`, `PrivacyAndCredentialsView`, `AboutSettingsView`, `BackupRestoreView`) so system inset-grouped `Form` appearance and iOS 26 scroll-edge effects apply automatically. Fixed `CredentialEditor`'s primary button contrast/style and documented why native `UIActivityViewController` (`ActivityShareSheet`) is retained for on-demand async canonical export and deterministic temp-file cleanup.

### 2.2 M3.11 — Complete EN/IT Localization

- **Locale-aware programmatic lookup (`L10n.swift`):** Added `L10n.string(_:locale:bundle:)` using `LocalizedStringResource` pinned to the active SwiftUI/portable `locale`. Replaced bare `String(localized:)` calls across `MediaDetailView`, `SettingsView`, and `BackupRestoreView` (season headings `"Specials"`/`"Season N"`, VoiceOver spoiler/status labels, live pushed navigation bar titles, and backup restore error messages) so switching the portable language between English and Italian updates every visible and spoken string immediately without losing navigation state.
- **Complete String Catalog (`Localizable.xcstrings`, 450 keys):**
  - Translated all previously missing keys (`Rating`, `Title`, `Year`) and added EN/IT entries for new accessibility hints/labels and export confirmation (`0` missing EN or IT keys verified automatically by `LocalizationAndAccessibilityM35Tests`).
  - Separated plural collection label `"Watched"` (`"Visti"`) from singular movie/episode status `"status.watched"` (`"Visto"` in Italian, `"Watched"` in English).
  - Replaced unlocalized `"(s)"` plural hacks (`Marks %lld aired episode(s)...`, `Marks %lld earlier aired regular episode(s)...`) and count strings (`%lld episodes watched`, `%lld specials watched`, `%lld of %lld episodes watched`, `%lld of %lld titles`, `Mark %lld previous episodes as watched?`, `Mark previous episodes watched (%lld)`, `Showing %lld of %lld episodes stored locally.`) with native String Catalog `plural` and `substitutions` variations in both English and Italian.
- **Locale-aware formatting with portable precision preserved:** Applied `.number` and `.percent` formatting for visible counters/progress percentages and locale-aware `CivilDatePickerBridge` formatting for civil dates and runtimes, while keeping ungrouped 4-digit years and exact ISO-8601 `PortableInstant` / `CivilDate` portable values untouched.

### 2.3 M3.11 — Accessibility & Adaptive Layout Polish

- **VoiceOver semantics & spoiler parity:**
  - Verified spoiler protection hides unwatched regular, future, and special episode titles, overviews, still placeholders (`EpisodeStillPlaceholderView`), and localized EN/IT VoiceOver labels (`Spoiler hidden` / `Spoiler nascosto`) equally while preserving watched episode metadata.
  - Added localized accessibility hints/labels across Home Continue Watching cards, Mark Next / Undo / Dismiss feedback toast controls (`TrackingFeedbackToast` with `.accessibilityElement(children: .contain)` and `@AccessibilityFocusState`), Collection list rows and grid cards, and M5 destination rows.
  - Separated `DisclosureGroup` from `seasonActionsMenu` so native expand/collapse VoiceOver traits and touch targets work without nested button ambiguity.
- **Dynamic Type (`AccessibilityXL`) & iPhone/iPad adaptation:**
  - Switched `DisclosureGroup` episode containers from `LazyVStack` to `VStack` and wrapped episode code + `Upcoming` pill in `WrappingChipLayout` after visual screenshot inspection at `AccessibilityXL` revealed mid-word `"Upcoming"` wrapping and slight bottom clipping.
  - Enabled multi-line wrapping at accessibility text sizes across Home cards/rows, Details action buttons and season titles, Your Bingee previews, and Collection rows/cards.
  - Verified native iPhone compact and iPad regular adaptive layouts (floating top Liquid Glass tab pill on iPad, two-column Continue Watching and side-by-side Upcoming/Available panels, inset grouped Settings forms, native sheets and confirmation dialogs).

### 2.4 Modified & Added Files

| File | SHA-256 |
|---|---|
| `AGENTS.md` | `c7156b58bb5a7bcd2337d78d7f665ed2b7c96bf6c2d6af20a369123ad2625ab1` |
| `Bingee/App/RootTabView.swift` | `ab2acfbc2752c6aa1af44b15e60e3fd6c3186a8a0a16f7269af01a334ae94540` |
| `Bingee/Core/Components/FoundationStyle.swift` | `3510ad27b99e0b8588180f1cfaab831d63f339975bcf90fc4250f648e264b306` |
| `Bingee/Core/Localization/L10n.swift` | `b57bfa3b9b7a91966aef2ababa85ac78531ec5b186d23fb762b60c47f5958a94` |
| `Bingee/Features/Home/HomeView.swift` | `fc3c2cc6152f4e923c81270a8cdd361d91613df60c54e1e229271893cef7e8a0` |
| `Bingee/Features/Details/MediaDetailView.swift` | `c5404c2189986997ec7f18b981085faece6cc34f690930c3e5b217b2ff3cf866` |
| `Bingee/Features/Details/EpisodeDetailsView.swift` | `25825e8b5946f555b405b88a1a7419b7ed92ad2d80e96d781acabceaa7f5fc73` |
| `Bingee/Features/Details/DetailsSheets.swift` | `5716cdb833da51852c1fb78ebfd9f54e25a2c96eac3d767f34ca06c9b0ef0221` |
| `Bingee/Features/YourBingee/YourBingeeView.swift` | `9a913964e08b091ea6d616ac0ad3ce23a99a33f21ee9836433863262d8bd5e48` |
| `Bingee/Features/YourBingee/CollectionDetailView.swift` | `45526f8a900fcedd27860eb7c24d0f4024e17e011d3922f892c92d356adc5603` |
| `Bingee/Features/Settings/SettingsView.swift` | `d89998a90eac47d769b31348c221b7cfd823d6b1554c5255000d1dd29a2c427f` |
| `Bingee/Features/Settings/BackupRestoreView.swift` | `2e13ab6c9583f3997bdca46e33a91d7a9e1cc93526057aef64e8015503bdf8a6` |
| `Bingee/Features/Onboarding/OnboardingView.swift` | `b3a570261306efbae9f847187b4183612570ce1b05c53bc02c9f7c075c50e230` |
| `Bingee/Resources/Localizable.xcstrings` | `a193d8c0a80ce4ea564a194c2db59441a7eead2d48e1e0dd362b51a68213f368` |
| `BingeeTests/LocalizationAndAccessibilityM35Tests.swift` | `5cd2a3b88d30c9c73ce001ed523219805e8dc9064115854d2024a5298cc6b355` |
| `BingeeUITests/BingeeUITests.swift` | `ebba1aaa52554306a8b88969f7951b454c65f91f384395a001ece56ddae57eef` |

---

## 3. Build, Test & End-to-End Verification Results

### 3.1 Application & Widget Builds (`0` Swift Warnings)

| Configuration & Target | Destination | Result |
|---|---|---|
| `Debug` `Bingee` (+ embedded `BingeeWidgets`) | `iPhone 17` (`iOS 26.5` Simulator) | **PASSED** (`0` Swift warnings) |
| `Release` `Bingee` (+ embedded `BingeeWidgets`) | `generic/platform=iOS Simulator` | **PASSED** (`0` Swift warnings) |
| `Release` `BingeeWidgets` | `generic/platform=iOS Simulator` | **PASSED** (`0` Swift warnings) |
| `Release` `Bingee` (+ embedded `BingeeWidgets`) | `generic/platform=iOS` (`arm64`, `CODE_SIGNING_ALLOWED=NO`) | **PASSED** (`0` Swift warnings) |
| `Release` `BingeeWidgets` | `generic/platform=iOS` (`arm64`, `CODE_SIGNING_ALLOWED=NO`) | **PASSED** (`0` Swift warnings) |

### 3.2 Focused Unit Tests & Complete Serial Debug Regression Suite

- **Focused M3.1–M3.5 Suites (`23 / 23` passed in `0.962 s` on `iPhone 17`):**
  - `LocalizationAndAccessibilityM35Tests` (`4 / 4`) — String Catalog EN/IT completeness & zero `(s)` plural hacks, locale-aware `L10n.string` & singular/plural EN/IT resolution, singular `status.watched` vs plural `Watched`, spoiler parity across EN/IT VoiceOver labels, and exact portable `CivilDate` / `PortableInstant` preservation.
  - `FoundationM31Tests` (`4 / 4`), `HomeM32Tests` (`5 / 5`), `DetailsAndCollectionsM33Tests` (`7 / 7`), `SettingsAndBackupM34Tests` (`3 / 3`).
- **Complete Serial Debug Regression Suite (`BingeeTests`, `-parallel-testing-enabled NO`, `iPhone 17`):**
  - **`182 / 182` tests across `34` suites PASSED** (`479.789 s`, `0` failed, `0` skipped, **`0` SQLite `vnode unlinked` / `invalidated open` teardown diagnostics**).

### 3.3 M3.12 End-to-End Offline Backup UI Journey (`BingeeUITests`)

Executed `testM35EndToEndOfflineBackupJourney` using real production `BackupFileAccessCoordinator`, `BackupRestoreService`, `PersonalTrackingStore`, and `BackupExportService` (zero UI-only mocks) across all 11 required steps on **both** `iPhone 17` and `iPad (A16)`:

1. Fresh isolated installation (`OnboardingView`, empty SQLite DB, isolated Keychain & `UserDefaults`).
2. Skip TMDB credentials (`onboarding.continue_offline`) → offline shell with `home.offline_badge`.
3. Navigate `Your bingee` → `Settings` → `Backup & Restore` → prepare genuine sealed Android backup (`ios-bootstrap-v2/backup/reference/android-reference-full-v3.json`).
4. Review immutable `Import preview` sheet (`4 titles`, counts, replace warning).
5. Confirm destructive replacement via native `.confirmationDialog` → navigation resets to Home, Dark + Italian + Hide Episode Spoilers apply live, dismiss `Ripristino completato` result sheet.
6. Navigate restored series Details (`Orbite`) → expand Season 1 via native `DisclosureGroup` → verify Italian spoiler protection (`Spoiler nascosto`, S1 E3 title hidden) → navigate restored movie Details (`Luce 東京 🎬`) via `Il tuo bingee` → `Preferiti`.
7. Modify personal tracking data: add `Luce 東京 🎬` to library, update personal rating `9 → 10` via native Glass `RatingPickerSheet`, and mark `Orbite` S1 E3 watched via Home `Segna come visto` (verifying Undo toast).
8. Verify Home and collection updates (`Visti` now contains both `Orbite` and `Luce 東京 🎬`).
9. Switch Appearance (`Scuro → Chiaro`), Language (`Italiano → English`), and Spoilers (`On → Off`) in `Appearance & Language` → verify live navigation title and UI update in place without losing navigation stack.
10. Export canonical v3 backup through real production `BackupExportService.exportCanonicalV3(to:)`.
11. Independently verify exported portable JSON facts (assertions in XCUITest + external `compare.py` against expected mutated Android reference):
    - **iPhone 17 export** (SHA-256 `ea0227b4588ffaf6b469ca35c12275cea1482e4bbf3bf268a9f78011c841add5`): `python3 ios-bootstrap-v2/backup/expected/compare.py /private/tmp/m35-e2e-expected.json /private/tmp/m35-e2e-ui-export.json` → **`Portable facts match.` (exit `0`)**.
    - **iPad (A16) export** (SHA-256 `86bb6f15de35945013c00a98ada9a9403dcb7266d037a2cc9a923309728aa740`): `python3 ios-bootstrap-v2/backup/expected/compare.py /private/tmp/m35-ipad-e2e-expected.json /private/tmp/m35-e2e-ui-export.json` → **`Portable facts match.` (exit `0`)**.
    - Preserved exact Unicode (`Luce 東京 🎬`), nanosecond instants (`2026-06-01T12:00:00.125001009Z`), civil dates (`2026-05-31`), `isKnownEmpty: true` on Season 2, and excluded all Keychain and device-local `UserDefaults` keys.

**UI Test Totals:**
- **`iPhone 17` (`iOS 26.5`):** **`8 / 8` `BingeeUITests` PASSED** (`testAppLaunchesAndEntersOfflineShell`, `testBasicNavigationAcrossTabsAndSettings`, `testHomeOffline`, `testItalianOfflineLaunch`, `testM33DetailsSeasonsEpisodesAndYourBingee`, `testM33SpoilersAndLargeDynamicType`, `testM34SettingsBackupPreviewConfirmationAndRestore`, `testM35EndToEndOfflineBackupJourney`), plus re-verification `2 / 2` after AccessibilityXL `DisclosureGroup` polish.
- **`iPad (A16)` (`iOS 26.5`):** **`3 / 3` representative `BingeeUITests` PASSED** (`testHomeOffline`, `testM33SpoilersAndLargeDynamicType`, `testM35EndToEndOfflineBackupJourney`).

### 3.4 Representative Screenshots (`docs/run-reports/M3_5-evidence/`)

- **iPhone 17 (`iOS 26.5`):**
  - Home Light, Dark & Liquid Glass Undo Toast: [iPhone-Home-light.png](M3_5-evidence/iPhone-Home-light.png), [iPhone-Home-dark.png](M3_5-evidence/iPhone-Home-dark.png), [iPhone-Home-Undo-light.png](M3_5-evidence/iPhone-Home-Undo-light.png)
  - Your Bingee & Native `DisclosureGroup` Details: [iPhone-YourBingee-dark.png](M3_5-evidence/iPhone-YourBingee-dark.png), [iPhone-SeriesDetails-DisclosureGroup-light.png](M3_5-evidence/iPhone-SeriesDetails-DisclosureGroup-light.png)
  - Large Dynamic Type (`AccessibilityXL`) & Spoilers: [iPhone-LargeType-YourBingee.png](M3_5-evidence/iPhone-LargeType-YourBingee.png), [iPhone-LargeType-SeriesDetails-Spoilers.png](M3_5-evidence/iPhone-LargeType-SeriesDetails-Spoilers.png)
  - M3.12 E2E Journey (Onboarding → Preview → Live Italian/Dark Restore → Series/Movie Edits → Live English/Light Switch → Export): [iPhone-M35-01-Onboarding.png](M3_5-evidence/iPhone-M35-01-Onboarding.png), [iPhone-M35-02-ImportPreview.png](M3_5-evidence/iPhone-M35-02-ImportPreview.png), [iPhone-M35-03-RestoredHome-IT-Dark.png](M3_5-evidence/iPhone-M35-03-RestoredHome-IT-Dark.png), [iPhone-M35-04-RestoredSeriesDetails-IT-Dark.png](M3_5-evidence/iPhone-M35-04-RestoredSeriesDetails-IT-Dark.png), [iPhone-M35-05-EditedMovieDetails-IT-Dark.png](M3_5-evidence/iPhone-M35-05-EditedMovieDetails-IT-Dark.png), [iPhone-M35-06-AppearanceSwitched-EN-Light.png](M3_5-evidence/iPhone-M35-06-AppearanceSwitched-EN-Light.png), [iPhone-M35-07-ExportSuccess-EN-Light.png](M3_5-evidence/iPhone-M35-07-ExportSuccess-EN-Light.png)
- **iPad (A16) (`iOS 26.5`):**
  - Adaptive Light & Dark Home: [iPad-Home-light.png](M3_5-evidence/iPad-Home-light.png), [iPad-Home-dark.png](M3_5-evidence/iPad-Home-dark.png)
  - Large Dynamic Type (`AccessibilityXL`) & Spoilers: [iPad-LargeType-YourBingee.png](M3_5-evidence/iPad-LargeType-YourBingee.png), [iPad-LargeType-SeriesDetails-Spoilers.png](M3_5-evidence/iPad-LargeType-SeriesDetails-Spoilers.png)
  - M3.12 E2E Journey on iPad: [iPad-M35-03-RestoredHome-IT-Dark.png](M3_5-evidence/iPad-M35-03-RestoredHome-IT-Dark.png), [iPad-M35-04-RestoredSeriesDetails-IT-Dark.png](M3_5-evidence/iPad-M35-04-RestoredSeriesDetails-IT-Dark.png), [iPad-M35-06-AppearanceSwitched-EN-Light.png](M3_5-evidence/iPad-M35-06-AppearanceSwitched-EN-Light.png), [iPad-M35-07-ExportSuccess-EN-Light.png](M3_5-evidence/iPad-M35-07-ExportSuccess-EN-Light.png)

---

## 4. M3 Acceptance Criteria Evaluation (`M3.A1`–`M3.A3`)

| Criterion | Status | Evidence & Remaining Caveats |
|---|---|---|
| **M3.A1** — Offline startup, genuine backup restore, local navigation and edits, and export preserving changes | **PASSED (on local Intel `x86_64` / iOS `26.5` iPhone & iPad simulators)** | Verified end-to-end in `testM35EndToEndOfflineBackupJourney` on both `iPhone 17` and `iPad (A16)` plus `SettingsAndBackupM34Tests` and `compare.py` (`Portable facts match.`). Preserves separate D-02 import-only acknowledgement, stale-plan rejection, Keychain/device-local isolation, and restore-generation invalidation. Interactive out-of-process Files cloud provider & physical-device Share Sheet walkthroughs remain pending physical device testing. |
| **M3.A2** — Native Apple interface, iPhone/iPad support, localization, accessibility, and OS compatibility | **PASSED IN CURRENT SIMULATOR SCOPE · OLDER-OS & PHYSICAL-DEVICE CHECKS PENDING** | Verified Apple Native UI & official Liquid Glass adoption (`Tab`, `DisclosureGroup`, `Form`, `.glass`/`.glassProminent`, `glassEffect`, `GlassEffectContainer`), complete EN/IT String Catalog (`450` keys, `0` missing, proper plurals), VoiceOver/spoiler parity, Light/Dark, `AccessibilityXL`, and iPhone/iPad adaptive layouts on iOS `26.5` simulators. Deployment target builds cleanly for iOS `17.0+` (`0` warnings), **but actual runtime execution on iOS 17 and iOS 18 runtimes, physical-device VoiceOver/keyboard walkthroughs, and ARM64/Xcode `27.2` verification remain explicitly PENDING**. |
| **M3.A3** — Honest unfinished-feature states and consistent navigation/data after restore | **PASSED** | Unimplemented M4–M7 features display honest states without fabricated data (offline Search notice, M5 Viewing History & Statistics destinations, M6 Notifications configuration-only notice, D-05 licensing status in About). Restore commits reset obsolete navigation stacks on even generations, refresh live projections immediately, and preserve Keychain/local preferences. |

---

## 5. Outstanding Verification Requirements & Readiness for M4

- **Remains explicitly OPEN / PENDING (not claimed passed):**
  - Mandatory **D-01.5** ARM64 macOS / Xcode `27.2` / Swift `6.4.2` / iOS `27.2` verification.
  - Older-OS **iOS 17** and **iOS 18** runtime execution (current verification proves iOS `17.0` deployment-target build compatibility and iOS `26.5` runtime only).
  - Physical-device VoiceOver, external keyboard navigation, iPad multi-window, iCloud Drive / third-party Files provider, Share Sheet, and Jetsam memory walkthroughs.
  - Outstanding M1/M2 gates (**M16-F07** owner disposition, **D-05** licensing/channel/App Group/ZIP approvals, **M2.10** / **M2.A3** / `CONF-G` / `CONF-H`, and Android Room 10 **D-04.4** prerequisites).
  - Comprehensive independent release audit, reserved for **M8** per owner decision.
- **Readiness for M4:**
  - **M3 (`M3.01`–`M3.12`) implementation is complete** on the local Intel Mac, with clean offline persistence, canonical v3 backup/restore, Apple Native First UI, complete EN/IT localization, accessibility foundations, and end-to-end UI integration verified.
  - Ready for **M4 (`M4.03+`: Discover, Search, Cache-First Title/Season Refresh, Approved TMDB Artwork)** once the owner authorizes proceeding (and commits/reviews the M3.5 working tree). `M4.03` has not been started.
