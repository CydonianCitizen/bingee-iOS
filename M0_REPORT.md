# M0 Readiness Report · Bingee iOS (Bootstrap V2 Integration)

**Pinned Android Reference.** Android `1.3.1` build `12` at commit [`f204d8ec23f43b10d6500093676f83369b8bcaf2`](https://github.com/CydonianCitizen/bingee/commit/f204d8ec23f43b10d6500093676f83369b8bcaf2), Room schema `9`, backup writer `v3`, backup readers `v1`/`v2`/`v3`. CI-green committed `main` maintenance baseline ([CI run](https://github.com/CydonianCitizen/bingee/actions/runs/46416273607)). Latest remote release tag remains `bingee-v1.3.0` at historical V1 commit `9fa684bae9ec01ee91e8d58607e1f5b99f43f041`. Uncommitted Android working changes (including Room 10) are excluded. [Baseline & delta](ios-bootstrap-v2/audit/BASELINE.md)

**Immutable Reference Package.** `ios-bootstrap-v2/` (77 packaged files + `MANIFEST.json`), preserved unchanged. Active repository documents (`ARCHITECTURE.md`, `IMPLEMENTATION_PLAN.md`, `M0_REPORT.md`, `docs/adr/OWNER_DECISIONS.md`) live outside `ios-bootstrap-v2/` and link into it. Root `README.md` restored to committed `HEAD`.

## V1 → V2 Baseline Delta

Eight committed Android changes between `9fa684ba` and `f204d8ec` affect compatibility despite unchanged Room 9 / backup v3 wire version:

- **Cross-zone civil `watchedDate` preservation (`a1277d8e`):** Restore-day validation accepts future local civil days when UTC+14 midnight is `≤ min(exportedAt, restoreNow)`, preserving the original calendar day; export validation skips the restore-device check.
- **TMDB numeric ID canonicalization (`bccc8625`):** Leading zeros normalized across every reference namespace before graph resolution.
- **Monotonic rating `updatedAt` (`c2b11a79`):** Rating edits keep `max(previous updatedAt, now)` after clock rollback.
- **TMDB image URL policy (`f204d8ec`):** Optional artwork restricted to `https://image.tmdb.org/t/p/{w300,w342,w500,w780}/<file>` (`.jpg/.jpeg/.png/.webp`, case-insensitive) on restore and image load; HTTP image redirects disabled.
- **UI & accessibility refinements (`7d70bfec`, `c76b628d`, `3669ffb5`):** Statistics large-text filter adaptation, EN/IT restore preview plurals, accessible labeled Calendar refresh actions (disabled while busy).
- **Test infra (`18ffaa58`):** Espresso updated for API 37. No production delta in calendar dispatch, widget logic, or TV Time internals.

## Verified Evidence

### 1. Local M0 Package & Reference Export Verification (Executed in This Session)

| Check | Command | Result |
|---|---|---|
| Bootstrap V2 manifest integrity | `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` | **PASS** — `Verified 77 packaged files.` |
| Genuine Android reference checksums | `cd ios-bootstrap-v2/backup/reference && tr -d '\r' < SHA256SUMS \| shasum -a 256 -c -` | **PASS** — `8/8 OK` (note: `SHA256SUMS` uses CRLF line endings; `tr -d '\r'` needed for macOS `shasum`) |
| Minimal seed vs. genuine Android export | `python3 ios-bootstrap-v2/backup/expected/compare.py ios-bootstrap-v2/backup/reference/harness/minimal.json ios-bootstrap-v2/backup/reference/android-reference-minimal-v3.json` | **PASS** — `Portable facts match.` (`android-reference-minimal-v3.json`, 603 B, SHA-256 `7cbe42d7...88c4`) |
| Full seed vs. genuine Android export | `python3 ios-bootstrap-v2/backup/expected/compare.py ios-bootstrap-v2/backup/reference/harness/full.json ios-bootstrap-v2/backup/reference/android-reference-full-v3.json` | **PASS** — `Portable facts match.` (`android-reference-full-v3.json`, 5,506 B, SHA-256 `212d5f4b...e2c2`) |

### 2. Pinned Android Native & Host Evidence (Preserved from `ios-bootstrap-v2/docs/run-reports/`)

- **Native Android reference capture (PASS):** Executed offline on fresh isolated Pixel 9a-derived AVD (`Android Emulator 37.3.10.0`, Android 17 API 37, x86_64, Windows WHPX, Gradle 9.6.1, JDK 21, AGP 9.3.2, compileSdk 36.1, targetSdk 36, minSdk 33). `BootstrapReferenceTest` (`full`, `minimal`) passed `2/2` in `1.848s`; clean Room restore and byte-identical re-export at fixed clock (`2026-06-02T00:00:00Z`) passed for both; independent DAO checks verified typed collisions, off-library facts, dates, nanos, ordered genres, portable preferences, coverage, Continue Watching, and derived release events. [Provenance](ios-bootstrap-v2/backup/reference/PROVENANCE.md) · [Native output](ios-bootstrap-v2/docs/run-reports/ANDROID_REFERENCE.txt)
- **Full Android instrumentation suite (456/457 pass; 1 timeout preserved; targeted retry PASS):** Unfiltered `AndroidJUnitRunner` run on `emulator-5584` recorded `457` tests: `456 passed`, `1 failed`, `0 skipped` in `1,261.959s`. **`BackupViewModelTest#savingAndSharingExportRestorableUserData` timed out after `10,000 ms`** awaiting a coroutine operation in the full run. A targeted retry on the identical APKs and emulator passed in `1.111s` (`OK (1 test)`). The original full-run failure remains preserved in the evidence record. [Android run report](ios-bootstrap-v2/docs/run-reports/ANDROID.md) · [Per-test TSV](ios-bootstrap-v2/docs/run-reports/ANDROID_INSTRUMENTATION.tsv) · [Targeted retry](ios-bootstrap-v2/docs/run-reports/ANDROID_SAVE_SHARE_RETRY.txt)
- **Android host verification (PASS):** `gradlew.bat --offline --console=plain spotlessApply spotlessCheck test lint assembleDebug assembleDebugAndroidTest` succeeded (`0` lint errors, `54` warnings); fresh `:app:testDebugUnitTest --rerun` passed `559/559` tests (`0` failures/errors/skips across `86` suites); standalone compiled `CorpusProbe` matched expected categories on `46/46` inputs; SQLite `3.53.4` probes against `room-9.json` DDL reproduced `R-01`, `R-04`, and `R-11`. [Corpus TSV](ios-bootstrap-v2/docs/run-reports/ANDROID_CORPUS.tsv) · [Host SQL](ios-bootstrap-v2/docs/run-reports/HOST_SQL.md)

### 3. iOS Environment & Checkout Evidence (Preserved + Current Inspection)

- **Owner-verified D-01 iOS evidence (preserved):** ARM64 macOS, Xcode `27.2` (`27B52`), Swift `6.4.2` (Swift 6 mode), GRDB `7.12.0` (MIT), iOS/iPadOS `17.0+`, iPhone & iPad, bundle ID `com.cydoniancitizen.bingee`; Debug and Release builds and launch verified on iOS `27.2` `iPhone 17` and `iPad (A16)` simulators. [Architecture](ARCHITECTURE.md)
- **Current local workspace inspection (commit `e72fb5d3`, preserved unchanged):**
  - Host: `x86_64`, macOS `26.7.3` (`25G342`), Xcode `26.5` (`17F42`), Apple Swift `6.3.2`, iOS `26.5` simulators (`iPhone 17`, `iPad (A16)` present).
  - Android tools on this macOS host: `adb` not found, `gradle` not found, `ANDROID_HOME` and `ANDROID_SDK_ROOT` unset (`/usr/bin/java` present).
  - `Config/Base.xcconfig`: `IPHONEOS_DEPLOYMENT_TARGET = 17.0`, `SWIFT_VERSION = 5.0`, `SWIFT_STRICT_CONCURRENCY = targeted`, `BINGEE_BUNDLE_ID_BASE = io.github.cydoniancitizen.bingee`, `BINGEE_APP_GROUP_ID = group.io.github.cydoniancitizen.bingee`.
  - `Config/Bingee.entitlements` & `Config/BingeeWidgets.entitlements`: declare `$(BINGEE_APP_GROUP_ID)`.
  - `Bingee/Data/Persistence/`: SwiftData starter scaffolding; GRDB `7.12.0` not installed yet (per M0 constraint).
- **Cross-platform conformance status:** **NOT EXECUTED.** Zero `CONF-A`…`CONF-H` gates have run or passed on Swift.

### 4. Permanent Guidance Note (`AGENTS.md`)

Upon owner approval at M0 close (2026-12-09), [AGENTS.md](AGENTS.md) was updated to point to `ios-bootstrap-v2/` specifications/conformance paths, pinned Android commit `f204d8ec`, approved GRDB `7.12.0` / Swift 6 stack, and [docs/adr/OWNER_DECISIONS.md](docs/adr/OWNER_DECISIONS.md).

## Risk Summary (`R-01`–`R-15`)

All 15 risks are tracked in [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md) and [ios-bootstrap-v2/audit/RISKS.md](ios-bootstrap-v2/audit/RISKS.md):
- **Addressed in pinned Android delta (edges remain):** Cross-zone `watchedDate`, leading-zero numeric TMDB IDs (`R-03` partial), monotonic rating rollback, TMDB artwork filtering.
- **Newly identified in V2 (`R-15`):** Published v3 schema `genreId` ceiling `9223372036854776000` exceeds runtime signed `Int64.max` (`9223372036854775807`); Swift M1 must enforce `Int64.max` without `Double`.
- **Corrective divergence set (`D-03`):** `R-01`, `R-02`, `R-07`, `R-08`, `R-11`, `R-13`, `R-14`.
- **Remaining persistence/platform risks:** `R-03` (alias collisions & non-reexportable inputs), `R-04` (SQLite `CHECK`s), `R-05` (16-table delete/cascade leaks), `R-06` (redundant indexes), `R-09` (notification claim/delivery atomicity), `R-10` (TV Time local provenance loss on replace), `R-12` (tzdata/Unicode/fractional precision).

## M0 Milestone Checklist

- [x] `ios-bootstrap-v2/` isolated as immutable reference package and verified (`77/77` files via `verify-package.py`).
- [x] Pinned Android baseline adopted: `1.3.1` build `12`, commit `f204d8ec23f43b10d6500093676f83369b8bcaf2`, Room `9`, writer `v3`, readers `v1/v2/v3`.
- [x] Genuine Android minimal and full v3 reference exports verified by `SHA256SUMS` (`8/8 OK`) and semantic `compare.py` against both synthetic seeds.
- [x] Original Android instrumentation timeout (`BackupViewModelTest#savingAndSharingExportRestorableUserData`, 10,000 ms) and targeted retry pass (`1.111s`) preserved in evidence record.
- [x] Active root [ARCHITECTURE.md](ARCHITECTURE.md) established from approved bootstrap V2 architecture.
- [x] [IMPLEMENTATION_PLAN.md](IMPLEMENTATION_PLAN.md) updated with V2 baseline, `ios-bootstrap-v2/` paths, `R-01`–`R-15`, and milestone-specific regression tests.
- [x] Obsolete V1 references replaced in active planning docs without weakening acceptance criteria; `AGENTS.md` updated to V2 links under explicit owner authorization (2026-12-09).
- [x] Previously verified owner iOS environment/build/simulator evidence preserved; existing Xcode project preserved untouched prior to M1; GRDB ready to install at M1 start.
- [x] Final owner decision records completed in [docs/adr/OWNER_DECISIONS.md](docs/adr/OWNER_DECISIONS.md) (D-01 alignment, D-02 Option A, D-03 documented exceptions/iOS-only hardening, D-04 cross-machine runner handoff).
- [x] No cross-platform conformance gate (`CONF-A`…`CONF-H`) falsely marked passed.
- [x] **Owner approval of D-02, D-03, and D-04** (including D-01 repo config reconciliation & M1 cross-machine Android runner workflow, recorded 2026-12-09).
- [x] **Explicit owner authorization to begin M1** (recorded 2026-12-09).

## M1 Readiness Verdict

**M0 Status: COMPLETE (2026-12-09).**
**M1 Gate Status: AUTHORIZED TO START.**

Approved owner decisions recorded in [docs/adr/OWNER_DECISIONS.md](docs/adr/OWNER_DECISIONS.md):
1. **D-01 alignment:** Canonical bundle ID `com.cydoniancitizen.bingee`, `BINGEE_APP_GROUP_ID = group.com.cydoniancitizen.bingee` (retained as placeholder until M7), Swift 6 language mode, GRDB `7.12.0` (MIT) replacing SwiftData starter scaffold; M1 development/testing on local macOS (`Xcode 26.5`) with final verification on ARM64 macOS (`Xcode 27.2`).
2. **D-02:** Full compatibility profile approved (including `R-15` `Int64.max` enforcement and early duplicate-key/alias-collision rejection) with **Option A** (explicit import-only UI warning before commit, preserving local facts and blocking lossy v3 export).
3. **D-03:** All 7 iOS corrective behaviors (`R-01`, `R-02`, `R-07`, `R-08`, `R-11`, `R-13`, `R-14`) approved; pinned Android `1.3.1` (`f204d8ec`) remains unchanged with documented `CONF-H`/UI/fetch exceptions and iOS-only hardening.
4. **D-04:** Pinned Android `1.3.1` (`f204d8ec`) + isolated AVD reference origin and evidence policy approved; `CONF-B/C/D` executed via cross-machine artifact handoff (macOS Xcode ↔ Windows WHPX Android).
5. **M1 authorization:** Explicit authorization granted to begin M1, align `Config/Base.xcconfig`, install GRDB `7.12.0`, and update `AGENTS.md` V2 links (no Git commit performed at M0 close).
