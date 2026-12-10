# M1.0 Foundation Verification Report · Bingee iOS

**Date:** 2026-12-09  
**Base Commit:** `e72fb5d3b19e61dd859b0836030fe0ba8fd0a87e` (`main`, uncommitted working tree preserved; no commit or push performed)  
**Kickoff Reference:** [M1_FOUNDATION_KICKOFF.md](M1_FOUNDATION_KICKOFF.md)  
**Final M1.0 Acceptance Status:** **COMPLETE / PASS** (all required macOS native foundation checks passed; cleared for **M1.1 Domain Value Types**; older-OS iOS 17/18 runtime checks and `CONF-A`…`CONF-H` remain **PENDING**)

---

## 1. Environment & Source Snapshot

| Component | Observed Value |
|---|---|
| Host OS | macOS `26.7.3` (`BuildVersion 25G342`) |
| Kernel / Arch | `Darwin iMac.local 25.6.0` · `x86_64` |
| Xcode | `Xcode 26.5` (`Build version 17F42`) |
| Swift Toolchain | `Apple Swift version 6.3.2 (swiftlang-6.3.2.1.108 clang-2100.1.1.101)` · `swift-driver version: 1.148.6` |
| iOS SDKs | `iOS 26.5` (`iphoneos26.5`), `Simulator - iOS 26.5` (`iphonesimulator26.5`) |
| Simulator Runtime | `iOS 26.5 (26.5 - 23F77)` (`com.apple.CoreSimulator.SimRuntime.iOS-26-5`) |
| Available Targets / Schemes | Targets: `Bingee`, `BingeeWidgets`, `BingeeTests`, `BingeeUITests` · Schemes: `Bingee`, `BingeeWidgets` · Configs: `Debug`, `Release` |
| Git HEAD | `e72fb5d3b19e61dd859b0836030fe0ba8fd0a87e` |
| Immutable Bootstrap | `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` → **PASS** (`Verified 77 packaged files.`) |
| Unchanged Protected Files | `AGENTS.md`, `ios-bootstrap-v2/` (`77/77`), `ARCHITECTURE.md`, `M0_REPORT.md`, `docs/adr/OWNER_DECISIONS.md` |

Working tree changes preserved (foundation kickoff + M1.0 verification fixes):
- Modified: `Bingee.xcodeproj/project.pbxproj`, `Config/Base.xcconfig`, `Bingee/App/AppContainer.swift`, `Bingee/Core/Localization/L10n.swift`, `Bingee/Data/Security/KeychainTokenStore.swift`, `BingeeWidgets/ContinueWatchingWidget.swift`, `BingeeTests/BingeeTests.swift`, `BingeeUITests/BingeeUITests.swift`, `IMPLEMENTATION_PLAN.md`
- Added: `Bingee/Data/Persistence/AppDatabase.swift`, `Bingee/Data/Persistence/GRDBLibraryRepository.swift`, `Bingee.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`, `docs/run-reports/M1_FOUNDATION_KICKOFF.md`, `docs/run-reports/M1_FOUNDATION_VERIFICATION.md`
- Deleted (from kickoff): `Bingee/Data/Persistence/BingeeSchema.swift`, `Bingee/Data/Persistence/ModelContainerFactory.swift`, `Bingee/Data/Persistence/SwiftDataLibraryRepository.swift`

---

## 2. Resolved Dependencies

Command:
```sh
xcodebuild -resolvePackageDependencies -project Bingee.xcodeproj -scheme Bingee
```
Exit code: `0`

| Package | Location | Requirement | Resolved Version | Resolved Revision |
|---|---|---|---|---|
| `grdb.swift` (`GRDB`) | `https://github.com/groue/GRDB.swift.git` | `exactVersion = 7.12.0` | `7.12.0` | `92a554cd0d5e8d67cb18993c6054e73fe42c066c` |

- Generated file: `Bingee.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` (format version `3`, `originHash = 2df6280486a953f9a24c0168cd748e29d7eb8ce422bcacebb5e9e2b4367d9654`).
- Git ignore check: `git check-ignore -v Bingee.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` → exit `1` (**not ignored**).
- Linking & test compatibility: `GRDB` linked to `Bingee` target only (`PBXFrameworksBuildPhase` / `packageProductDependencies`); `BingeeTests` (`TEST_HOST = Bingee.app`, `BUNDLE_LOADER = $(TEST_HOST)`) compiles, links, and executes cleanly with zero duplicate-symbol errors.

---

## 3. Effective Build Settings

Verified via `xcodebuild -project Bingee.xcodeproj -target <target> -configuration <Debug|Release> -showBuildSettings` across all 4 targets and both configurations (`Debug` and `Release`):

| Target | Configs | `IPHONEOS_DEPLOYMENT_TARGET` | `SWIFT_VERSION` | `SWIFT_STRICT_CONCURRENCY` | `SWIFT_DEFAULT_ACTOR_ISOLATION` | `TARGETED_DEVICE_FAMILY` | `PRODUCT_BUNDLE_IDENTIFIER` | `BINGEE_APP_GROUP_ID` | `CODE_SIGN_ENTITLEMENTS` |
|---|---|---|---|---|---|---|---|---|---|
| `Bingee` | Debug, Release | `17.0` | `6.0` | `complete` | `nonisolated` | `1,2` | `com.cydoniancitizen.bingee` | `group.com.cydoniancitizen.bingee` | `Config/Bingee.entitlements` |
| `BingeeWidgets` | Debug, Release | `17.0` | `6.0` | `complete` | `nonisolated` | `1,2` | `com.cydoniancitizen.bingee.widgets` | `group.com.cydoniancitizen.bingee` | `Config/BingeeWidgets.entitlements` |
| `BingeeTests` | Debug, Release | `17.0` | `6.0` | `complete` | `nonisolated` | `1,2` | `com.cydoniancitizen.bingee.tests` | `group.com.cydoniancitizen.bingee` | *(none)* |
| `BingeeUITests` | Debug, Release | `17.0` | `6.0` | `complete` | `nonisolated` | `1,2` | `com.cydoniancitizen.bingee.uitests` | `group.com.cydoniancitizen.bingee` | *(none)* |

- Entitlements audit: both `Config/Bingee.entitlements` and `Config/BingeeWidgets.entitlements` map `com.apple.security.application-groups` to `$(BINGEE_APP_GROUP_ID)` → `group.com.cydoniancitizen.bingee` (placeholder until M7 D-05).
- Unintended target-level overrides: **none** (all 4 targets inherit `Config/Base.xcconfig` via `Debug.xcconfig`/`Release.xcconfig`).

---

## 4. Native Build & Test Results

### 4.1 Clean & Final Builds (Generic iOS Simulator, `CODE_SIGNING_ALLOWED=NO`)

| Pass | Command | Exit | Swift Warnings | Other Warnings | Result |
|---|---|---|---|---|---|
| Clean (kickoff baseline) | `xcodebuild clean build -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` | `0` | `0` | 1× `appintentsmetadataprocessor` (no AppIntents) | **BUILD SUCCEEDED** |
| Clean (kickoff baseline) | `xcodebuild clean build -project Bingee.xcodeproj -scheme Bingee -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` | `0` | `0` | 1× `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| Clean (kickoff baseline) | `xcodebuild clean build -project Bingee.xcodeproj -scheme BingeeWidgets -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` | `0` | `0` | 1× `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| Clean (kickoff baseline) | `xcodebuild clean build -project Bingee.xcodeproj -scheme BingeeWidgets -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` | `0` | `0` | 1× `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| Final tree re-verify | `xcodebuild build -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` | `0` | `0` | 1× `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| Final tree re-verify | `xcodebuild build -project Bingee.xcodeproj -scheme Bingee -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` | `0` | `0` | 1× `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| Final tree re-verify | `xcodebuild build -project Bingee.xcodeproj -scheme BingeeWidgets -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` | `0` | `0` | 1× `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| Final tree re-verify | `xcodebuild build -project Bingee.xcodeproj -scheme BingeeWidgets -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO` | `0` | `0` | 1× `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |

### 4.2 Unit & UI Test Runs (`BingeeTests`, `BingeeUITests`)

| Run | Command & Destination | Exit | `BingeeTests` | `BingeeUITests` | Notes |
|---|---|---|---|---|---|
| 1 (Baseline) | `xcodebuild test -project Bingee.xcodeproj -scheme Bingee -destination 'platform=iOS Simulator,name=iPhone 17'` | `65` | 3/3 passed (`0.079s`) | 0/1 (runner init timeout) | Parallel clone `Clone 1 of iPhone 17` timed out loading Accessibility while `iPhone 17 Pro` was concurrently booted on x86_64. |
| 2 (Smoke tests added) | `xcodebuild test -project Bingee.xcodeproj -scheme Bingee -parallel-testing-enabled NO -destination 'platform=iOS Simulator,name=iPhone 17 Pro'` | `0` | 5/5 passed (`0.351s`) | 1/1 passed (`15.946s`) | Passed cleanly with parallel cloning disabled. |
| 3 (Navigation UI test added) | `xcodebuild test -project Bingee.xcodeproj -scheme Bingee -parallel-testing-enabled NO -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624'` (`iPhone 17`) | `0` | 5/5 passed (`0.345s`) | 2/2 passed (`31.849s`, `113.036s`) | Full unit + UI navigation pass on `iPhone 17`. |
| 4 (iPad initial) | `xcodebuild test -project Bingee.xcodeproj -scheme Bingee -parallel-testing-enabled NO -destination 'id=94A513A1-186A-461E-8421-D3126E503F89'` (`iPad (A16)`) | `65` | 5/5 passed | 1/2 passed, 1 failed | `testBasicNavigationAcrossTabsAndSettings` failed: iPadOS 26 `_UIFloatingTabBarItemCell` exposed nested duplicate `"Search"` buttons. |
| 5 (iPad retry after fix) | `xcodebuild test -project Bingee.xcodeproj -scheme Bingee -parallel-testing-enabled NO -destination 'id=94A513A1-186A-461E-8421-D3126E503F89'` (`iPad (A16)`) | `0` | 5/5 passed (`0.349s`) | 2/2 passed (`30.993s`, `37.658s`) | **TEST SUCCEEDED** on `iPad (A16)`. |
| 6 (iPhone 17 final tree) | `xcodebuild test -project Bingee.xcodeproj -scheme Bingee -parallel-testing-enabled NO -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624'` (`iPhone 17`) | `0` | 5/5 passed (`0.313s`) | 2/2 passed (`16.953s`, `38.495s`) | **TEST SUCCEEDED** on final source tree. |

---

## 5. Simulator Execution Evidence (iPhone & iPad)

Direct install and launch executed via `xcrun simctl install` + `xcrun simctl launch <UDID> com.cydoniancitizen.bingee`, followed by a 3-second liveness check (`launchctl list` + `ps`) and DiagnosticReports crash check:

| Simulator | Runtime | UDID | Launch PID | Process State (3s) | Basic Navigation Verified | Crash Reports |
|---|---|---|---|---|---|---|
| `iPhone 17` | iOS 26.5 (`23F77`) | `EFA51C14-905F-4339-8D43-D3E4C129B624` | `8348` | Running (`Rs`) | Onboarding → Home → Search → Your bingee → Settings → Home (via `BingeeUITests`) | None |
| `iPad (A16)` | iOS 26.5 (`23F77`) | `94A513A1-186A-461E-8421-D3126E503F89` | `9459` | Running (`Ss`) | Onboarding → Home → Search → Your bingee → Settings → Home (via `BingeeUITests`) | None (`~/Library/Logs/DiagnosticReports/*Bingee*` empty) |

---

## 6. Persistence Smoke-Test Results

All 5 tests in `BingeeBootstrapTests` ([BingeeTests.swift](../../BingeeTests/BingeeTests.swift)) executed and passed on both `iPhone 17` and `iPad (A16)`:

| Check | Coverage & Assertion | Result |
|---|---|---|
| Database creation & initialization | `AppDatabase.makeDatabase(at: tempURL)` creates file-backed GRDB `DatabasePool` in isolated temp directory; verifies file exists and `foundation_media_items` table exists (`sqlite_master`). | **PASS** |
| Initial migration execution | `grdb_migrations` contains exact `["v0_foundation_bootstrap"]`. | **PASS** |
| Effective foreign key enforcement | `PRAGMA foreign_keys == 1` verified on **both** read and write connections of `DatabasePool`; actual enforcement proven by attempting an orphan child insert against temp parent/child FK tables inside a rolled-back savepoint and asserting SQLite throws `SQLITE_CONSTRAINT_FOREIGNKEY`. | **PASS** |
| Basic repository CRUD | `GRDBLibraryRepository` tested for `upsert` (insert + conflict update), `fetchAllItems` ordering, `fetchContinueWatching` filtering, and `delete` (both in-memory `DatabaseQueue` and on-disk `DatabasePool`). | **PASS** |
| Reopening & persistence | Closing and reopening `AppDatabase.makeDatabase(at: tempURL)` preserves inserted rows and updates/deletes across sessions. | **PASS** |
| Repeated initialization safety | Re-running `AppDatabase.makeDatabase(at: tempURL)` against an already-populated DB re-runs `DatabaseMigrator` without wiping or altering persisted rows. | **PASS** |
| Production vs. test isolation | Verified `tempURL != AppDatabase.defaultDatabaseURL()`; sentinel written to `a.sqlite` does not appear in `b.sqlite` or in the default production database (read-only check). | **PASS** |
| Absence of active SwiftData path | Verified `AppContainer(inMemory: true).libraryRepository is GRDBLibraryRepository`; static `grep` across `Bingee/`, `BingeeTests/`, `BingeeUITests/`, `BingeeWidgets/`, `Config/`, `project.pbxproj` returned **0 matches** for `import SwiftData`, `ModelContainer`, `PersistedMediaItem`, `io.github.cydoniancitizen`, `@unchecked`, `nonisolated(unsafe)`, `@preconcurrency`. | **PASS** |

No M1 final portable schema tables were created during this increment (`v0_foundation_bootstrap` placeholder retained for M1.3).

---

## 7. Discovered Defects & Fixes

1. **Missing URL-parameterized `AppDatabase` factory & FK constraint enforcement probe (`Bingee/Data/Persistence/AppDatabase.swift`):**
   - *Cause:* `AppDatabase.makeDatabase(inMemory:fileManager:)` hardcoded Application Support for file-backed `DatabasePool` and kept `makeConfiguration()` private, preventing tests from exercising file-backed reopening/isolation without duplicating GRDB configuration. `isForeignKeysEnabled()` only checked the read connection.
   - *Fix:* Extracted `defaultDatabaseURL(fileManager:)` and `makeDatabase(at:fileManager:)`, checked `PRAGMA foreign_keys` on both read and write connections, and added minimal internal test inspection helpers (`appliedMigrations()`, `tableExists(_:)`, `enforcesForeignKeyConstraints()`). Preserved `Swift 6` / `nonisolated` / `Sendable` with zero unsafe annotations.
2. **iPadOS 26 floating tab bar UI test selector mismatch (`BingeeUITests/BingeeUITests.swift`):**
   - *Cause:* On iPadOS 26, SwiftUI `TabView` renders `_UIFloatingTabBarItemCell`, where `app.tabBars.firstMatch` is absent and `app.buttons["Search"]` matches nested duplicate button elements.
   - *Fix:* Added a compact `@MainActor private func tabButton(in:named:)` helper using `.firstMatch` across `app.tabBars.buttons` and `app.buttons`, updated `testAppLaunchesAndEntersOfflineShell()`, and added `testBasicNavigationAcrossTabsAndSettings()` covering Home, Search, Your bingee, and Settings on both iPhone and iPad.
3. **x86_64 parallel simulator clone timeout (operational observation, no project downgrade):**
   - *Cause:* Running default parallel UI test cloning (`parallelizable = "YES"`) while another simulator was already booted caused `Clone 1 of iPhone 17` to time out loading Accessibility on the x86_64 host.
   - *Resolution:* Verified deterministically with `-parallel-testing-enabled NO` on a single booted simulator per run (`iPhone 17 Pro`, `iPhone 17`, `iPad (A16)`), all passing `100%`.

---

## 8. Remaining Warnings, Limitations & Blockers

- **Informational build warning:** `appintentsmetadataprocessor: warning: Metadata extraction skipped. No AppIntents.framework dependency found.` Expected until M7 (`AppIntents`).
- **Simulator runtime log noise:** `[xpc] unable to create XPCSession for service "com.apple.uiintelligencesupport.agent"` in iOS 26.5 Simulator stdout; benign OS runtime message unrelated to Bingee.
- **Older-OS runtime verification (PENDING):** Host only provides `iOS 26.5` simulator runtime. Compiling with `IPHONEOS_DEPLOYMENT_TARGET = 17.0` proves deployment-target build compatibility only; actual runtime execution on iOS 17 and iOS 18 simulators/devices remains **PENDING**.
- **ARM64 / Xcode 27.2 verification:** Final milestone verification on owner ARM64 macOS / Xcode 27.2 remains planned per D-01.
- **Cross-platform conformance gates (PENDING):** `CONF-A`…`CONF-H` remain **PENDING** (in scope for M1.2–M1.4 and later milestones).
- **Placeholder configurations:** App Group `group.com.cydoniancitizen.bingee` remains placeholder until M7 D-05 approval; `v0_foundation_bootstrap` table remains temporary until M1.3 Persistence replaces it.
- **No blockers to M1.1.**

---

## 9. Final M1.0 Acceptance Verdict

**M1.0 Foundation Gate: COMPLETE (PASS).**  
Ready to begin **M1.1 Domain Value Types** (`Bingee/Domain/` & `BingeeTests/Domain/`).
