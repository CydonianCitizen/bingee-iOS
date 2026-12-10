# M1 Foundation Kickoff Report · Bingee iOS

**Date:** 2026-12-09  
**Base Commit:** `e72fb5d3b19e61dd859b0836030fe0ba8fd0a87e` (`main`, uncommitted working tree preserved; no commit or push performed)  
**Status:** **PARTIAL / BLOCKED ON MACOS XCODE VERIFICATION** (all plan amendments, build-setting alignments, Xcode project GRDB wiring, Swift 6 concurrency cleanup, and SwiftData removal completed on Windows host; `Package.resolved` generation, Debug/Release builds, tests, and iPhone/iPad simulator launches require macOS Xcode execution)

---

## 1. Execution Host & Toolchains

| Component | Observed Value |
|---|---|
| Host OS | `Microsoft Windows NT 10.0.26300.0` |
| Git | `git version 2.55.0.windows.5` |
| Python | `Python 3.14.7` |
| Xcode / `xcodebuild` | **Not available** on Windows host |
| Apple Swift / SwiftPM | **Not available** on Windows host |
| iOS/iPadOS Simulators (`simctl`) | **Not available** on Windows host |
| GRDB `7.12.0` Resolved Revision | **Pending** (`xcodebuild -resolvePackageDependencies` not executed on Windows; `Package.resolved` not fabricated) |

---

## 2. Final Review Amendments Applied

Updated [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md) without replacing existing task IDs (`1`–`4`, `M2`–`M8`, `F-01`–`F-41`, `R-01`–`R-15`, `D-01`–`D-05`, `CONF-A`–`CONF-H`, `BACKUP-001`–`005`, `DOMAIN-*`) or weakening acceptance criteria:

1. **D-02 Option A durability & diagnostics:** Preserving imported non-reexportable facts across transactions, restarts, migrations, and mutations; distinguishing imported metadata-only facts from ordinary disposable cache entries; typed export eligibility diagnostics, explicit pre-commit confirmation, dynamic live-state eligibility checks, and lossless export blocking (Increments 2–3, `M2`, `M3`, `R-03`).
2. **Exact numeric conversion & bounded parsing:** Exact non-`Double` integer conversion for all portable `Int32`/`Int64` fields including decimal/exponent spellings (`1.0`, `1e0`, `1e2`), `Int64` boundary coverage, `R-15`, early rejection of duplicate JSON members and malformed Unicode/unpaired surrogates, and bounded parsing complexity (depth, token/exponent caps, byte/UTF-16 ceilings) (Increments 1–2, `R-15`).
3. **Unicode scalar sequence preservation:** Exact `unicodeScalars` preservation and explicit prohibition against relying solely on Swift `String ==` or synthesized DTO/domain `Equatable`/`Hashable` for portable comparisons (Increments 1–4, `R-12`).
4. **Java-compatible extended dates & inclusive UTC+14 cutoff:** Extended `PortableInstant` (`±1,000,000,000` years when representable, signed `Int64` epoch seconds + `0…999_999_999` nanos), extended proleptic Gregorian `CivilDate` (`-999,999,999…+999,999,999`), and exact inclusive UTC+14 cutoff integer arithmetic (Increments 1–2, `R-12`).
5. **Transactional restore generation & coherence:** Restore generation checks inside write transactions; invalidating stale work on both successful and failed/rolled-back restores; keeping portable preferences, import-only facts, and restore state transactionally coherent (Increment 3, `M2`, `R-05`, `R-08`, `R-13`).
6. **Initial schema coverage vs. freshness & alias-safe release events:** Modeling episode coverage (`episode_count`, episode rows, `is_known_empty`) independently from freshness (`episodes_fetched_at`/locale) in the initial GRDB schema; preventing duplicate release events across multiple aliases during reconstruction (Increment 3, `M2`, `R-07`, `R-11`).
7. **R-06 query-plan & populated-DB measurements:** Mandatory `EXPLAIN QUERY PLAN` assertions plus populated-database size and index-overhead measurements before retaining or adding secondary/prefix indexes (Increment 3, `R-06`).
8. **Cross-machine conformance artifact protocol:** Operational Swift-generated facts required for `CONF-B` and `CONF-D`; test-only Android harness extensions inside an isolated `f204d8ec` archive copy without modifying Android production code or `ios-bootstrap-v2/`; mandatory recording of source snapshots, input/output hashes, commands, environments, independent DB assertions, and `compare.py` outputs (Increment 4 + protocol subsection).
9. **Older-OS runtime verification policy:** Full iOS 17 / iOS 18 runtime verification explicitly held **PENDING** until executed on older OS runtimes (building against `IPHONEOS_DEPLOYMENT_TARGET = 17.0` on a newer SDK does not prove iOS 17 runtime execution) (M1 policy subsection, `M3`, `M8`).
10. **Immutable bootstrap & CI fixture availability:** `ios-bootstrap-v2/` kept strictly immutable (`verify-package.py`), with `BingeeTests` and future CI sourcing fixtures/harness inputs exclusively from version-controlled paths and generating boundary vectors on demand into ephemeral temp directories without depending on ignored local directories (Increment 2, Increment 4, policy subsection).

[AGENTS.md](../../AGENTS.md) was left unchanged (no permanent rule required revision).

---

## 3. Repository Inspection & Foundation Changes

### 3.1 Targets & Build Settings (Static Inspection)

`Bingee.xcodeproj` (`objectVersion = 77`, `PBXFileSystemSynchronizedRootGroup` across all 4 targets) was preserved without regeneration. None of the 4 targets (`Bingee`, `BingeeWidgets`, `BingeeTests`, `BingeeUITests`) override `SWIFT_VERSION`, `SWIFT_STRICT_CONCURRENCY`, `SWIFT_DEFAULT_ACTOR_ISOLATION`, or `IPHONEOS_DEPLOYMENT_TARGET`, so all 4 inherit `Config/Base.xcconfig` via `Config/Debug.xcconfig` and `Config/Release.xcconfig`.

| Setting | Before | After (`Config/Base.xcconfig`) |
|---|---|---|
| `IPHONEOS_DEPLOYMENT_TARGET` | `17.0` | `17.0` (iPhone + iPad via `TARGETED_DEVICE_FAMILY = "1,2"`) |
| `SWIFT_VERSION` | `5.0` | `6.0` |
| `SWIFT_STRICT_CONCURRENCY` | `targeted` | `complete` |
| `SWIFT_DEFAULT_ACTOR_ISOLATION` | *(unset)* | `nonisolated` |
| `BINGEE_BUNDLE_ID_BASE` | `io.github.cydoniancitizen.bingee` | `com.cydoniancitizen.bingee` |
| `BINGEE_APP_GROUP_ID` | `group.io.github.cydoniancitizen.bingee` | `group.com.cydoniancitizen.bingee` (placeholder until M7 D-05) |

Resolved static bundle identifiers:
- `Bingee`: `com.cydoniancitizen.bingee`
- `BingeeWidgets`: `com.cydoniancitizen.bingee.widgets`
- `BingeeTests`: `com.cydoniancitizen.bingee.tests` (`TEST_HOST = Bingee.app`)
- `BingeeUITests`: `com.cydoniancitizen.bingee.uitests`

Entitlements (`Config/Bingee.entitlements`, `Config/BingeeWidgets.entitlements`) reference `$(BINGEE_APP_GROUP_ID)` and now resolve to placeholder `group.com.cydoniancitizen.bingee`.

### 3.2 SwiftData Audit & GRDB `7.12.0` Foundation Replacement

- **No user data requiring migration:** Unreleased scaffold (`MARKETING_VERSION = 0.1.0`, `CURRENT_PROJECT_VERSION = 1`), single `@Model PersistedMediaItem` with 7 placeholder fields, zero production UI writes (`upsert`/`delete` were invoked only in an in-memory unit test).
- **Single persistence system enforced:** Removed all 3 SwiftData files (`BingeeSchema.swift`, `ModelContainerFactory.swift`, `SwiftDataLibraryRepository.swift`) and removed `import SwiftData` from `AppContainer.swift`.
- **GRDB SwiftPM wiring:** Added `XCRemoteSwiftPackageReference` (`https://github.com/groue/GRDB.swift.git`, `kind = exactVersion`, `version = 7.12.0`) and `XCSwiftPackageProductDependency` (`GRDB`) to `Bingee.xcodeproj/project.pbxproj`, linked to `Bingee` target only (avoiding static-library duplicate symbols with `TEST_HOST`-hosted `BingeeTests`). Confirmed `.gitignore` does not ignore `Package.resolved`.
- **Minimal GRDB foundation:** Added nonisolated `Sendable` [AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift) (app-private SQLite `DatabasePool` in Application Support on disk, `DatabaseQueue` in memory, `configuration.foreignKeysEnabled = true`, explicit `DatabaseMigrator` placeholder `v0_foundation_bootstrap` to be replaced in Increment 3) and [GRDBLibraryRepository.swift](../../Bingee/Data/Persistence/GRDBLibraryRepository.swift). Updated [BingeeTests.swift](../../BingeeTests/BingeeTests.swift) to verify `PRAGMA foreign_keys = ON` and in-memory GRDB round-trip CRUD.
- **Actor isolation & Swift 6 concurrency audit (zero unsafe annotations):**
  - Domain (`Core/Models`, `Core/Errors`, `Domain/Repositories`) and Data (`Data/Persistence`, `Data/Security`, `Data/TMDB`) remain `nonisolated` and `Sendable`. `@MainActor` is confined to UI composition (`AppContainer`, `AppSettingsStore`, SwiftUI `View`s, and `XCUIApplication` UI test).
  - Updated [L10n.swift](../../Bingee/Core/Localization/L10n.swift) from stored `static let` `LocalizedStringKey` properties to computed `static var` properties to avoid non-`Sendable` global stored-state errors under Swift 6 without `@unchecked Sendable` or `nonisolated(unsafe)`.
  - Aligned default Keychain service name in [KeychainTokenStore.swift](../../Bingee/Data/Security/KeychainTokenStore.swift) to `com.cydoniancitizen.bingee.tmdb`.
  - Added explicit `Sendable` conformance to `ContinueWatchingEntry` in [ContinueWatchingWidget.swift](../../BingeeWidgets/ContinueWatchingWidget.swift).

---

## 4. Modified, Added, and Deleted Files

- **Modified:**
  - [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md)
  - [Config/Base.xcconfig](../../Config/Base.xcconfig)
  - [Bingee.xcodeproj/project.pbxproj](../../Bingee.xcodeproj/project.pbxproj)
  - [Bingee/App/AppContainer.swift](../../Bingee/App/AppContainer.swift)
  - [Bingee/Core/Localization/L10n.swift](../../Bingee/Core/Localization/L10n.swift)
  - [Bingee/Data/Security/KeychainTokenStore.swift](../../Bingee/Data/Security/KeychainTokenStore.swift)
  - [BingeeWidgets/ContinueWatchingWidget.swift](../../BingeeWidgets/ContinueWatchingWidget.swift)
  - [BingeeTests/BingeeTests.swift](../../BingeeTests/BingeeTests.swift)
- **Added:**
  - [Bingee/Data/Persistence/AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift)
  - [Bingee/Data/Persistence/GRDBLibraryRepository.swift](../../Bingee/Data/Persistence/GRDBLibraryRepository.swift)
  - [docs/run-reports/M1_FOUNDATION_KICKOFF.md](M1_FOUNDATION_KICKOFF.md)
- **Deleted:**
  - `Bingee/Data/Persistence/BingeeSchema.swift`
  - `Bingee/Data/Persistence/ModelContainerFactory.swift`
  - `Bingee/Data/Persistence/SwiftDataLibraryRepository.swift`
- **Unchanged (verified):** `AGENTS.md`, `ARCHITECTURE.md`, `M0_REPORT.md`, `docs/adr/OWNER_DECISIONS.md`, `ios-bootstrap-v2/` (77/77 files intact), Android production code (not in this repo).

---

## 5. Verification Executed on This Host

| Check | Command | Outcome |
|---|---|---|
| Immutable bootstrap integrity | `python ios-bootstrap-v2/docs/run-reports/verify-package.py` | **PASS** — `Verified 77 packaged files.` |
| Static audit (SwiftData / legacy bundle ID / unsafe concurrency) | `Select-String` across `Bingee/`, `BingeeTests/`, `BingeeUITests/`, `BingeeWidgets/`, `Config/`, `project.pbxproj` | **PASS** — `0` matches for `SwiftData`, `ModelContainer`, `PersistedMediaItem`, `io.github.cydoniancitizen`, `@unchecked`, `nonisolated(unsafe)`, `@preconcurrency` |
| `project.pbxproj` structural integrity | Python parser verifying brace/paren balance, 63 unique UUID definitions vs 63 referenced UUIDs, `exactVersion = 7.12.0`, `GRDB.swift.git` | **PASS** — `PBXPROJ_OK 63 63` |
| `Package.resolved` ignore status | `git check-ignore -v Bingee.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` | **PASS** — exit `1` (not ignored) |

---

## 6. Blockers & Required macOS Verification Commands

The following foundation kickoff gates **did not execute** because this workspace session ran on Windows (`Microsoft Windows NT 10.0.26300.0`) with no Xcode, Swift compiler, SwiftPM, or iOS Simulators:

1. **Resolve SwiftPM `GRDB` `7.12.0` and generate tracked `Package.resolved` (record exact resolved commit SHA):**
   ```sh
   xcodebuild -version
   swift --version
   xcodebuild -resolvePackageDependencies -project Bingee.xcodeproj -scheme Bingee
   cat Bingee.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
   ```
2. **Inspect effective resolved build settings per target:**
   ```sh
   for target in Bingee BingeeWidgets BingeeTests BingeeUITests; do
     xcodebuild -project Bingee.xcodeproj -target "$target" -configuration Debug -showBuildSettings \
       | grep -E 'SWIFT_VERSION|SWIFT_STRICT_CONCURRENCY|SWIFT_DEFAULT_ACTOR_ISOLATION|IPHONEOS_DEPLOYMENT_TARGET|PRODUCT_BUNDLE_IDENTIFIER|BINGEE_APP_GROUP_ID'
   done
   ```
3. **Clean Debug & Release builds (app + widget extension):**
   ```sh
   xcodebuild clean build -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
   xcodebuild clean build -project Bingee.xcodeproj -scheme Bingee -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
   xcodebuild clean build -project Bingee.xcodeproj -scheme BingeeWidgets -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
   xcodebuild clean build -project Bingee.xcodeproj -scheme BingeeWidgets -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
   ```
4. **Run unit and UI tests (`BingeeTests`, `BingeeUITests`):**
   ```sh
   xcodebuild test -project Bingee.xcodeproj -scheme Bingee -destination 'platform=iOS Simulator,name=iPhone 17'
   ```
5. **Verify app launch on available iPhone and iPad simulators (e.g., `iPhone 17`, `iPad (A16)`):**
   ```sh
   xcrun simctl list devices available
   # Build for simulator, install built Bingee.app, and launch on booted iPhone and iPad simulators:
   # xcrun simctl install <UDID> <path/to/Bingee.app>
   # xcrun simctl launch <UDID> com.cydoniancitizen.bingee
   ```
6. **Older-OS runtime verification (iOS 17 / iOS 18):** Remains **PENDING** until executed on actual iOS 17/18 simulators or devices (compiling with `IPHONEOS_DEPLOYMENT_TARGET = 17.0` on newer SDKs does not verify iOS 17 runtime execution).

---

## 7. Readiness Verdict for Domain Value-Type Increment (Increment 1)

- **Preparation Complete:** Plan amendments 1–10 are in place, `Config/Base.xcconfig` and `Bingee.xcodeproj` are aligned to Swift 6 (`nonisolated`, complete concurrency), iOS/iPadOS 17.0, canonical bundle/App Group IDs, and exact GRDB `7.12.0`, and SwiftData has been fully removed in favor of the minimal GRDB foundation.
- **Not Yet Cleared for Increment 1 Gate Closure:** Blocked on macOS host execution of `Package.resolved` resolution, clean Debug/Release Swift 6 builds, `BingeeTests`/`BingeeUITests`, and iPhone/iPad simulator launches. Run the commands in Section 6 on the macOS Xcode host and append actual outputs + resolved GRDB revision here before starting Increment 1.
