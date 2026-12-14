# M3.4 Execution Report · Native Settings, Backup and Restore

**Date:** 2026-12-14
**Scope:** `M3.09` (Native Settings: Appearance & Language, Notifications configuration, Privacy & Credentials, About) and `M3.10` (Native Files Backup Export, Share Sheet, Import Preview, Explicit Confirmation, and Atomic Restore).
**Base Commit:** `02bd344` (`main`)
**Audit Strategy (Owner Decision):** Per owner direction, intermediate general audits are omitted during M3–M7 increments; focused functional tests and relevant regression checks are executed per increment, and the comprehensive independent release audit is reserved for **M8**.

---

## 1. Environment & Toolchain

| Component | Verified Value |
|---|---|
| Host OS / Arch | macOS `26.7.3` (`25G342`) · `x86_64` (native local Mac) |
| Xcode / Swift | Xcode `26.5` (`17F42`) · Apple Swift `6.3.2` (Swift 6 strict concurrency, `SWIFT_DEFAULT_ACTOR_ISOLATION = nonisolated`) |
| Deployment Target | iOS / iPadOS `17.0+` (`PRODUCT_BUNDLE_IDENTIFIER = com.cydoniancitizen.bingee`) |
| Persistence | GRDB `7.12.0` (MIT, SwiftPM rev `92a554cd0d5e8d67cb18993c6054e73fe42c066c`), SQLite schema `v0`–`v3` unchanged |
| Simulators | `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`, iOS `26.5`), `iPad (A16)` (`94A513A1-186A-461E-8421-D3126E503F89`, iOS `26.5`) |
| Bootstrap Integrity | `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` → `Verified 77 packaged files.` |
| Sealed M1 Manifest | `docs/run-reports/M1_REMEDIATION_R5-evidence/source.sha256` → `0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b` (untouched) |

---

## 2. Implemented Functionality

### 2.1 M3.09 — Native Settings Hierarchy

- **Settings Index (`SettingsView.swift`):** Accessible from Your Bingee (`ShellNavigation.Route.settings`), grouped into native iOS `Form` sections (`Preferences`, `Data & Portability`, `Privacy & TMDB`, `About`) with live status captions (current theme/language, M6 notification delivery notice, offline/configured TMDB token status, and app version/build).
- **Appearance & Language (`AppearanceSettingsView`):**
  - **Portable preferences (GRDB `portable_preferences`, included in backups):** System / Light / Dark theme, English / Italian language, `hideEpisodeSpoilers` toggle, and all six existing portable List/Grid collection display preferences (`watchedMovies`, `watchedTvSeries`, `watchLaterMovies`, `watchLaterTvSeries`, `favoritesMovies`, `favoritesTvSeries`). Mutated through transactional fenced helpers on `PersonalTrackingStore` with no-op revision purity.
  - **Immediate live UI application (`BingeeApp.swift`):** Observes `container.tracking.observePortablePreferences()` and applies `.preferredColorScheme`, `.environment(\.locale, ...)`, and `.dynamicTypeSize(...)` immediately without recreating `RootTabView` (identity-preserving `OptionalLocaleModifier` and `OptionalDynamicTypeModifier`).
  - **Device-local accessibility (`AppSettingsStore.swift`):** `AppTextSizePreference` defaults to `.system` (following iOS Dynamic Type) with optional explicit overrides stored solely in `UserDefaults`, never exported in portable backups.
- **Notifications (`NotificationSettingsView`):**
  - Configures the three portable notification categories (movie releases, season premieres, episode airings) and lead times (`0`, `1`, `3`, `7` days) in GRDB alongside a separate device-local `localNotificationsEnabled` switch in `UserDefaults`.
  - Clearly states that this screen configures preferences only; OS permissions, background refresh, and actual notification delivery remain M6 work.
- **Privacy & Credentials (`PrivacyAndCredentialsView`):**
  - Reuses the existing `CredentialEditor` (replacement, revalidation, and confirmed removal) while documenting local SQLite storage, device-only Keychain isolation, TMDB-only network access, and full offline operation without a token.
- **About (`AboutSettingsView`):**
  - Displays the owner-approved `bingee-icon.svg` brand mark (`Image("BingeeLogo")`), bundle version and build number, mandatory TMDB API attribution, GRDB `7.12.0` MIT license notice, Android `1.3.1` Apache 2.0 provenance note, and local privacy summary without inventing an iOS application license or distribution channel (preserving pending **D-05** decisions).

### 2.2 M3.10 — Backup Export & Files Restore

- **Shared Operational Services (`AppContainer.swift`):** Exposes shared `BackupExportService` and `BackupRestoreService` bound to the single `AppDatabase`, clock, and time zone.
- **Canonical v3 Export & Share (`BackupRestoreView.swift`, `BackupFileCoordinator.swift`):**
  - Evaluates live eligibility via `BackupExportService.evaluateExportEligibility()`, rendering all applicable export blockers and explicitly separating **structural import-only restrictions** (`importOnlyReasons`, D-02 Option A) from **temporary clock-cutoff restrictions** (`temporaryReasons`, D-02.3).
  - **Save to Files:** Uses native `.fileExporter` with a read-only `BackupExportDocument` wrapping already-validated canonical v3 UTF-8 bytes from `BackupExportService.exportCanonicalV3()` (zero serialization logic in SwiftUI). Pre-existing destination files remain untouched on failure or cancellation.
  - **Share Sheet:** Stages canonical v3 JSON into an owned temporary folder via `BackupTemporaryShareStore`, presents `UIActivityViewController`, and guarantees cleanup on dismissal, replacement, or teardown.
  - Never exports Keychain credentials or device-local `UserDefaults` preferences.
- **Files Import, Immutable Preview, Confirmation & Atomic Restore:**
  - Native `.fileImporter` accepting `.json` documents across local and Files-compatible cloud storage providers.
  - `BackupFileAccessCoordinator.prepareImport(from:using:)` manages security-scoped resource access, coordinates file materialization with `NSFileCoordinator`, and invokes `BackupRestoreService.prepareImport(from:)` exactly once (bounded private acquisition + strict parser/validator). Typed, localized errors cover unavailable providers, unreadable/invalid/oversized inputs, and stale/consumed plans.
  - `BackupRestorePreviewSheet` presents the immutable `PreparedBackupImportPlan` via `BackupPreviewPresenter` (format version, export instant, media/season/episode/library/favorites/ratings/viewing/completion/abandonment counts, normalization warnings, and import-only notices) with **zero database mutation** during preview and **zero re-reading** of the mutable source file afterward (**IA-01**).
  - Enforces a separate mandatory **import-only acknowledgement toggle** whenever `plan.requiresImportOnlyConfirmation` is true (D-02 Option A), bound to the exact plan and reasons, followed by a native destructive replacement `.confirmationDialog`.
  - Executes atomic replacement through `BackupRestoreService.applyRestore(plan:confirmation:)` (preserving rollback, cancellation boundaries, generation fencing, Keychain credentials, and device-local settings).
  - Upon commit, `RootTabView` resets obsolete navigation stacks on the new even restore generation, refreshes projections immediately across `HomeView` and `YourBingeeView` (without tearing down active root observers on iPadOS 26 tab transitions), applies restored portable theme/language/spoiler/layout preferences immediately, and presents `BackupRestoreResultSheet` with a top-right `Done` toolbar action.

### 2.3 Modified & Added Files

| File | SHA-256 |
|---|---|
| `Bingee/Data/Settings/AppSettingsStore.swift` | `ee98f508d196e926bf64f302c0bd3b66caed0a5fd433c97542fefcf0e8f5c068` |
| `Bingee/Data/Persistence/PersonalTrackingStore+CollectionsAndContinueWatching.swift` | `67c3fc82f2bb996ef5bf7d7a859c4d98d45260a3a1d0a34e6a72578246643c55` |
| `Bingee/App/AppContainer.swift` | `59ac1b36f4e13ad195c4d271a719ad44296b666574f91dddfdc61fcb25c47357` |
| `Bingee/App/BingeeApp.swift` | `2b254d57e3c3ff669fe89ea373a8908a336f3d1579ea0c20630a20758339c0a4` |
| `Bingee/App/RootTabView.swift` | `2afd991e78bd672c1472e405ac5883a1942d52c5d354fa0ea30946352a6aed79` |
| `Bingee/Features/Home/HomeView.swift` | `f0c468ba56ba3c66c20a3ac50ff2f86118ca0d6d8284618a77772f76a1ad25cc` |
| `Bingee/Features/Settings/SettingsView.swift` | `49cb9c0f31f4c5834db1bdf992ce4c23405365ba1066b1fe403ea8e73ef621ab` |
| `Bingee/Features/Settings/BackupFileCoordinator.swift` | `dbc12cf848b84a5b7f72917ab11a7b1a62ee6261bca9cd67b63522fb8e8a48ab` |
| `Bingee/Features/Settings/BackupRestoreView.swift` | `be66025a83869af9212ba68e1764832c874d6be608d92cd5926f3be22d8ede83` |
| `Bingee/Resources/Localizable.xcstrings` | `664e412be8b46ffb535dc985fa78d14235c2cdb73e1c72bf133e068b7af9597f` |
| `BingeeTests/SettingsAndBackupM34Tests.swift` | `21727b06e21ccbf25401cf90368feaa7ce35152a466be1072b660cfb97ab2fc5` |
| `BingeeUITests/BingeeUITests.swift` | `27df6790ee4a62610a7b730723a869a8dab1664c0745d673ca9c96e590ce0456` |

---

## 3. Verification Results

### 3.1 Builds (`0` Swift Warnings)

| Build Configuration & Destination | Result |
|---|---|
| `Debug` `build-for-testing` (`Bingee`, `BingeeWidgets`, `BingeeTests`, `BingeeUITests`) · `iPhone 17` (`iOS 26.5`) | **PASSED** (`0` Swift warnings) |
| `Release` `build` (`Bingee`, `BingeeWidgets`) · `iPhone 17` (`iOS 26.5` Simulator) | **PASSED** (`0` Swift warnings) |
| `Release` `build` (`Bingee`, `BingeeWidgets`) · `generic/platform=iOS` (`arm64`, `CODE_SIGNING_ALLOWED=NO`) | **PASSED** (`0` Swift warnings) |

### 3.2 Unit & Regression Suites (`79 / 79` Passed across 13 Suites)

Executed on `iPhone 17` (`iOS 26.5`, `-parallel-testing-enabled NO`):

- **`SettingsAndBackupM34Tests` (`3 / 3` passed):**
  - `portableAndDeviceLocalPreferencesStaySeparateAndObservable` — theme, EN/IT language, spoiler protection, notification categories/lead days, no-op revision purity, and exclusion of device-local `UserDefaults` from canonical v3 export.
  - `offlineAndroidReferenceRestorePreviewSourceMutationProtectionCredentialAndNavigationReset` — offline preview of sealed genuine Android `android-reference-full-v3.json` without DB mutation, source file corruption/deletion after preview (**IA-01**), atomic replace, navigation reset on even restore generation, Keychain token & device-local preference preservation, offline Details navigation on restored Android media, consumed-plan rejection, post-restore personal-fact editing (`setRating(10)`), canonical v3 re-export without credential leakage, fresh-DB round-trip byte identity, and `BackupTemporaryShareStore` cleanup.
  - `mandatoryImportOnlyAcknowledgementStalePlanCancellationClockBlockAndFileProviderFailure` — unreadable/missing file (`FILE_UNREADABLE`) & unavailable file-provider (`fileProviderUnavailable`) rejection with zero DB mutation, cancellation rejection (`planCancelled`), stale-plan rejection after intervening DB edit (`stalePlan`), mandatory import-only acknowledgement enforcement (`importOnlyAcknowledgmentRequired`), post-restore live structural import-only export blocking preserving existing destination files, and distinct temporary clock-cutoff blocking (`isTemporarilyBlocked && !isImportOnly`).
- **Existing Regression Suites (`76 / 76` passed):**
  - `DetailsAndCollectionsM33Tests` (`7/7`)
  - `HomeM32Tests` (`5/5`)
  - `FoundationM31Tests` (`3/3`)
  - `TMDBClientTests` (`8/8`)
  - `BackupOperationalRestoreTests` (`5/5`)
  - `BackupImportAcknowledgementTests` (`4/4`)
  - `BackupExportAndEligibilityTests` (`5/5`)
  - `BackupConcurrencyAndLiveExportTests` (`6/6`)
  - `ExportBoundaryR5Tests` (`2/2`)
  - `PersonalTrackingM21Tests` (`10/10`)
  - `PersonalTrackingM22Tests` (`12/12`)
  - `CollectionsAndContinueWatchingM23Tests` (`9/9`)

### 3.3 Independent Semantic Backup Comparison (`compare.py`)

```bash
python3 ios-bootstrap-v2/backup/expected/compare.py \
  ios-bootstrap-v2/backup/reference/android-reference-full-v3.json \
  /private/tmp/m34-android-full-reexport.json
# → Portable facts match. (exit 0)

python3 ios-bootstrap-v2/backup/expected/compare.py \
  /private/tmp/m34-edited-export.json \
  /private/tmp/m34-edited-roundtrip.json
# → Portable facts match. (exit 0)
```

### 3.4 Native UI Tests & Captured Screenshots

- **`iPhone 17` (`iOS 26.5`):** `3 / 3` passed (`testBasicNavigationAcrossTabsAndSettings`, `testItalianOfflineLaunch`, `testM34SettingsBackupPreviewConfirmationAndRestore`).
- **`iPad (A16)` (`iOS 26.5`):** `1 / 1` passed (`testM34SettingsBackupPreviewConfirmationAndRestore`).

**Bugs caught and fixed during native UI verification:**
1. `OptionalLocaleModifier` / `OptionalDynamicTypeModifier` in `BingeeApp.swift` previously branched with `if/else`, changing structural SwiftUI identity and recreating `RootTabView` when restoring an Italian backup or changing text size. Replaced with identity-preserving inherited environment fallbacks.
2. `BackupRestoreResultSheet` presentation was deferred cleanly past `BackupRestorePreviewSheet` dismissal in `RootTabView.swift` and updated with `.navigationTitle(Text("Restore complete"))` + a top-right toolbar `Done` button so UIKit never drops the result sheet and users can dismiss it without scrolling.
3. Removing `.id(navigation.generation)` from `HomeView` and `YourBingeeView` in `RootTabView.swift` fixed an iPadOS 26 tab-transition issue where destroying `HomeView` mid-tab-switch prevented its `.task` observer from restarting after restore.

**Representative Screenshots (`docs/run-reports/M3_4-evidence/`):**

- iPhone Light & Dark Settings: [Settings-M34-light.png](M3_4-evidence/Settings-M34-light.png), [Settings-dark.png](M3_4-evidence/Settings-dark.png), [Settings-Appearance-light.png](M3_4-evidence/Settings-Appearance-light.png)
- iPhone Backup Flow: [BackupRestore-Eligible-light.png](M3_4-evidence/BackupRestore-Eligible-light.png), [Backup-Preview-light.png](M3_4-evidence/Backup-Preview-light.png), [Backup-Confirmation-light.png](M3_4-evidence/Backup-Confirmation-light.png), [Backup-RestoreResult-light.png](M3_4-evidence/Backup-RestoreResult-light.png), [Backup-RestoredHome-it-light.png](M3_4-evidence/Backup-RestoredHome-it-light.png)
- iPad Adaptive Flow: [iPad-Settings-M34-light.png](M3_4-evidence/iPad-Settings-M34-light.png), [iPad-BackupRestore-Eligible-light.png](M3_4-evidence/iPad-BackupRestore-Eligible-light.png), [iPad-Backup-Preview-light.png](M3_4-evidence/iPad-Backup-Preview-light.png), [iPad-Backup-Confirmation-light.png](M3_4-evidence/iPad-Backup-Confirmation-light.png), [iPad-Backup-RestoreResult-light.png](M3_4-evidence/iPad-Backup-RestoreResult-light.png), [iPad-Backup-RestoredHome-it-light.png](M3_4-evidence/iPad-Backup-RestoredHome-it-light.png)

---

## 4. Limitations & Open Gates (Not Executed in M3.4)

- **Scope boundaries preserved:** `M3.11` has not started. Remote Search, Discover, TMDB metadata networking & artwork loading remain **M4**; History & Statistics remain **M5**; OS notification permissions, `BGAppRefreshTask`, and notification delivery remain **M6**; TV Time ZIP import, WidgetKit, Quick Actions/AppShortcuts, and Update Checker remain **M7**.
- **Pending owner decisions:** **D-05** (final iOS app license, distribution channel, App Group provisioning, ZIP library) and **M16-F07** remain open; no iOS license or distribution channel was invented.
- **Unexecuted platform & cross-platform verification (all remain OPEN / PENDING):**
  - Mandatory **D-01.5** ARM64 macOS / Xcode `27.2` / Swift `6.4.2` / iOS `27.2` verification.
  - Older-OS iOS `17` / `18` runtime execution (builds target iOS `17.0+` with `.regularMaterial` fallbacks, but runtime execution was only on iOS `26.5` simulators).
  - Physical-device VoiceOver, Files cloud-provider (iCloud Drive / third-party provider), Share Sheet, and Jetsam memory walkthroughs.
  - Outstanding M1/M2 cross-platform conformance gates (`M2.10`, `M2.A3`, `CONF-G`/`CONF-H`, and Android Room 10 **D-04.4** prerequisites).
  - Comprehensive independent release audit, reserved for **M8** per owner decision.
