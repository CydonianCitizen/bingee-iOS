# M1.6-R4 · Test Hermeticity, Assertion Quality and Final Audit Preparation

M1 remains open pending targeted independent final review of R0–R4 and mandatory D-01.5 ARM64 / Xcode `27.2` verification. This pass resolves the remaining test-hermeticity, Keychain verification, assertion-independence, deterministic concurrency synchronization, and SQLite connection teardown findings (`IA-08`, `IA-10`, and `M16-F05`), eliminates all remaining test-target Swift compiler warnings, documents explicit proposed M7/M8 owner dispositions for `M16-F07`, and reconciles both independent audit matrices against the active `IMPLEMENTATION_PLAN.md` task and acceptance identities in the [consolidated audit disposition addendum](M1_AUDIT_DISPOSITIONS.md).

Both preserved original independent audit reports ([first audit](M1.6-evidence/prior.md) and [second audit](M1_INDEPENDENT_AUDIT.md)) and all prior remediation reports and evidence remain untouched byte for byte ([audit hashes](M1_REMEDIATION_R4-evidence/audit-reports.sha256)).

**Resolved in R4, pending independent review** — `IA-08` (P3), `IA-10` (P3), and `M16-F05` (P2). **Open with proposed owner dispositions (not approved on owner's behalf)** — `M16-F07` (P3; M7 busy/App Group/lock policy & M8 Release test-seam isolation). Status updates are recorded in the [active finding registry](../../IMPLEMENTATION_PLAN.md#active-independent-m1-findings).

| Run | Declarations | Executions passed | Failed / skipped | 5-min Perf Test | IA-01 (6,250 favs) | SQLite `vnode unlinked` / `invalidated open` |
|---|---:|---:|---:|---:|---:|---:|
| [Debug](M1_REMEDIATION_R4-evidence/Debug.json) · [log](M1_REMEDIATION_R4-evidence/Debug.txt) | 118 + 2 UI | 301 / 301 | 0 / 0 | 136.071 s | 39.500 s | **0 / 0** |
| [Optimized Release](M1_REMEDIATION_R4-evidence/Release.json) · [log](M1_REMEDIATION_R4-evidence/Release.txt) | 118 + 2 UI | 301 / 301 | 0 / 0 | 15.913 s | 3.406 s | **0 / 0** |
| [Release without artifact output (Run 1)](M1_REMEDIATION_R4-evidence/no-output-1.json) · [log](M1_REMEDIATION_R4-evidence/no-output-1.txt) | 118 | 299 / 299 | 0 / 0 | 15.953 s | 2.965 s | **0 / 0** |
| [Release without artifact output (Run 2)](M1_REMEDIATION_R4-evidence/no-output-2.json) · [log](M1_REMEDIATION_R4-evidence/no-output-2.txt) | 118 | 299 / 299 | 0 / 0 | 15.587 s | 3.002 s | **0 / 0** |
| [Focused non-hermetic/teardown suites (5× Debug + 5× Release)](M1_REMEDIATION_R4-evidence/focused-repeated-summary.txt) | 39 × 10 | 390 / 390 | 0 / 0 | — | — | **0 / 0** |
| [UI tests repeated without reset (3× iPhone 17 + 3× iPad A16)](M1_REMEDIATION_R4-evidence/ui-repeated-summary.txt) | 2 × 6 | 12 / 12 | 0 / 0 | — | — | **0 / 0** |

All 4 clean simulator builds (`Bingee` and `BingeeWidgets` × Debug and Release) plus both `build-for-testing` builds (Debug and optimized Release `-O -whole-module-optimization`) succeeded with **0 Swift compiler warnings** across both production and test targets. All 8 representative `CONF-A–D` artifacts matched the sealed bytes in both Debug and Release ([Debug compare](M1_REMEDIATION_R4-evidence/Debug-compare.txt), [Release compare](M1_REMEDIATION_R4-evidence/Release-compare.txt)). The immutable bootstrap verifier confirmed **77 / 77 packaged files** ([bootstrap check](M1_REMEDIATION_R4-evidence/bootstrap.txt)).

---

## 1. Post-R3 baseline, finding reconciliation, and indirect prior fixes

- **Git HEAD:** `328a865c66fc60e612f17e5eaee7b1633c997606` (branch `main`, with uncommitted R3 changes present on entry).
- **Pre-R4 source manifest (96 files under `Bingee*` and `Config`):** [PRE_R4_SHA256SUMS](M1_REMEDIATION_R4-evidence/PRE_R4_SHA256SUMS) (SHA-256 `a9b49a7057709cd514c0a9588f7a870a7002a448843176b42386d270ab83cbdd`, zero diff vs R3 `SWIFT_SOURCE_SHA256SUMS`).
- **Final R4 source manifest (96 files under `Bingee*` and `Config`):** [SWIFT_SOURCE_SHA256SUMS](M1_REMEDIATION_R4-evidence/SWIFT_SOURCE_SHA256SUMS) (SHA-256 `d8e656001ae9ecc83a4010411615bdbd6c8b0383e1eed9717198e9f5703d1bbe`, 21 files modified: 3 production files, 17 unit-test files, 1 UI-test file).
- **Audit report preservation:** `docs/run-reports/M1.6-evidence/prior.md` (`3b7fc8a7…`) and `docs/run-reports/M1_INDEPENDENT_AUDIT.md` (`b739ae86…`) verified byte for byte.

### Reconciliation of overlapping subissues and prior indirect corrections

| Active finding | Subissue | Pre-R4 state (after R0–R3 & commits `76f8f2d`..`328a865`) | R4 action & status |
|---|---|---|---|
| **M16-F05 (a)** | Unit-test host opening production DB / `UserDefaults.standard` / personal Keychain; `BingeeTests` opening default production DB | Commit `76f8f2d` isolated unit-test host DB (`inMemory: true`) and `UserDefaults` suite, but still wired production `DefaultCredentialRepository()`; `BingeeTests.grdbTemporaryDatabaseIsolationAndContainerWiring` still called `AppDatabase.makeDatabase(inMemory: false)` touching default production path. | **Fixed in R4.** Isolated unit-test host Keychain namespace in `BingeeApp`; removed `makeDatabase(inMemory: false)` from `BingeeTests` and verified non-creation/non-mutation of production path plus isolated `AppContainer` wiring. |
| **M16-F05 (a)** | UI-test determinism (onboarding, language, appearance, DB contents, offline startup) | Commit `76f8f2d` added `-bingee-reset-state`, but `BingeeApp` still opened production `inMemory: false` DB, mutated `UserDefaults.standard`, used production Keychain, and `BingeeUITests` used conditional `if continueOfflineButton.waitForExistence(...)` without pinning language/locale/appearance. | **Fixed in R4.** UI-test launch (`-bingee-ui-testing` / `-bingee-reset-state`) now uses isolated in-memory DB, unique `UserDefaults` suite, isolated Keychain namespace, deterministic onboarding (`-bingee-skip-onboarding` opt-in), optional `-bingee-appearance light|dark`, and pinned `-AppleLanguages (en)` / `-AppleLocale en_US`; `BingeeUITests` unconditionally asserts onboarding, tab/nav titles, accessibility identifiers, and offline TMDB status across repeated iPhone 17 and iPad (A16) runs. |
| **IA-08 / M16-F05 (b)** | Keychain error swallowing & skipped read-back assertions | `BingeeTests`, `TMDBClientTests`, `BackupOperationalRestoreTests`, and `CorrectedAndroidReturnTests` swallowed `errSecMissingEntitlement`; `ConfAAndConfCConformanceTests.trySaveTestKeychain` swallowed *all* errors. | **Fixed in R4.** Removed all Keychain error swallowers across all 5 files; all saves, pre-/post-restore read-backs, and isolated namespace deletions now execute unconditionally; added positive `DefaultCredentialRepository` save/read/clear + sibling-namespace preservation checks in `TMDBClientTests` and `BingeeTests`. |
| **IA-08 / M16-F05 (c)** | Export/conformance assertions conditional on `BINGEE_CONFORMANCE_OUT_DIR` | `ConfEConfFAndParserDifferentialTests.runExportableDatabaseCase` only wrote files when `outputDir != nil` and did not verify exported v3 bytes/facts in-process; `IOSOriginExportHarnessTests` did not assert sealed output hashes in-process; `BackupOperationalFixturesAndDifferentialTests` legacy cases did not verify full exported snapshot equality in-process. | **Fixed in R4.** All 16 exportable `CONF-E` cases now unconditionally verify wire v3 schema/clock, exact canonical match to `BackupCodec.exportCanonicalV3(plan.snapshot, exportedAt:)`, full re-import portable-fact equality (`media`, `seasons`, `episodes`, `preferences`, `counts`, `favoriteCount`), zero normalizations, and idempotent second encode in-process; `IOSOriginExportHarnessTests` asserts sealed minimal/full byte counts and SHA-256 hashes unconditionally; legacy operational tests verify full snapshot round-trip equality unconditionally. |
| **IA-08 / M16-F05 (d)** | Non-deterministic queued-writer synchronization | `PersistenceTransactionTests` (lines 105, 138, 196) released gates immediately or yielded before `database.write`; `BackupConcurrencyAndLiveExportTests` (lines 238, 290) yielded before `database.write` plus `await Task.yield()`. | **Fixed in R4.** Added deterministic `onEnqueued` enqueue-arrival callback on `AppDatabase.write` firing strictly after `writer.asyncWrite` submits onto GRDB's serial writer queue; replaced all 5 queued-writer race points with explicit enqueue-arrival synchronization and zero `Task.yield()` / sleeps. |
| **M16-F05 (e)** | Missing `maxTotalJSONValues` boundary test; 6 of 8 blocker descriptions; 4 redundant `#require` warnings | All 7 normalization counters (singular/plural EN/IT) and all 8 blocker descriptions (EN/IT) were already added in R3 (`ExportEligibilityAndCodecR3Tests`). `maxTotalJSONValues` boundary and 4 optional-promotion `#require` warnings (`BackupConcurrencyAndLiveExportTests.swift:22,31,48,76`) remained open. | **Fixed in R4.** Added exact `maxTotalJSONValues` (`10` accepted vs `11` rejected with `.tokenComplexityExceeded` + constant check `12_000_000`), `maxSkippedUnknownValues` (`10` vs `11` + `1_000_000`), `maxObjectKeyUTF16Units` (`8_192` vs `8_193`), and `maxNumericTokenBytes` (`1_024` vs `1_025`) boundary tests in `StrictJSONAndNumericTests`; bound optional values before passing into optional parameters in `BackupConcurrencyAndLiveExportTests`, strengthening all 4 `#require` assertions and eliminating all 4 compiler warnings. |
| **IA-10 / M16-F05 (f)** | SQLite `vnode unlinked while in use` & `invalidated open fd` during fixture teardown | R3 preserved 2 (Debug), 3 (Release), and 2 (Release no-output) unlink diagnostics; fresh pre-R4 3× focused repro produced 8 unlink + 8 invalidated-fd diagnostics. | **Fixed in R4.** Added `AppDatabase.close() throws` (calling GRDB `DatabaseWriter.close()`), closed pools on failed `AppDatabase` init/migration, cancelled all `ValueObservation` iterators before closing `AppDatabase`, and closed every file-backed `AppDatabase`/`DatabasePool`/`DatabaseQueue` handle before temporary directory deletion across all 16 file-backed test suites. Verified **0/0** diagnostics across 10 focused runs, 6 UI runs, and 4 full-suite runs. |
| **M16-F07** | Test-only seams in Release builds & GRDB 0 ms SQLite busy timeout | `MemoryBackupByteSource` and DB smoke helpers were already moved into `BingeeTests` (`bb32de8`); `StrictJSONValue` / `parseDocument` were already removed (`2134444`). Remaining fault-injection / enqueue seams compile into Release to preserve optimized Release regression testing. | **Open — proposed dispositions prepared (Section 7 & addendum).** Classified every interface; preserved optimized Release testability and unchanged SQLite busy policy; proposed M7 disposition (busy/lock/App Group/`0xdead10cc`) and M8 disposition (final seam isolation & Release artifact inspection) for owner approval. |

---

## 2. Pre-R4 SQLite teardown diagnostics & root-cause analysis (IA-10)

### Preserved R3 diagnostics and fresh pre-R4 reproduction

From `M1_REMEDIATION_R3-evidence/` ([preserved excerpt](M1_REMEDIATION_R4-evidence/r3-sqlite-diagnostics.txt)):
- **R3 Debug (2 diagnostics):** `PersistenceTransactionTests.observationSeesOnlyCommittedSnapshotsAfterRollback()` — `test.sqlite-wal` and `test.sqlite-shm` unlinked while in use (`invalidated open fd: 8, 10`).
- **R3 Optimized Release (3 diagnostics):** `PersistenceTransactionTests.observationSeesOnlyCommittedSnapshotsAfterRollback()` (`test.sqlite-wal`, `test.sqlite-shm`; fds `8, 10`) plus `PersistenceTransactionTests.failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites()` (`test.sqlite-shm`; fd `10`).
- **R3 Release without artifact output (2 diagnostics):** `PersistenceTransactionTests.failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites()` (`test.sqlite-wal`, `test.sqlite-shm`; fds `8, 10`).
- **Historical R2 runs:** Also observed in `BackupConcurrencyAndLiveExportTests.concurrentReadersObserversExportsQueuedWritersAndOverlappingRestoresRemainConsistent()` (`test.sqlite`, `test.sqlite-wal`, `test.sqlite-shm`).

Before modifying any code, executing 3 repeated focused Debug runs of `PersistenceTransactionTests` and `BackupConcurrencyAndLiveExportTests` against the untouched R3 binary ([pre-r4-sqlite-repro.txt](M1_REMEDIATION_R4-evidence/pre-r4-sqlite-repro.txt)) reproduced **8 `vnode unlinked while in use` and 8 `invalidated open fd` diagnostics**:
- Run 1: 4 diagnostics (2 in `observationSeesOnlyCommittedSnapshotsAfterRollback`, 2 in `failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites`).
- Run 2: 3 diagnostics (2 in `observationSeesOnlyCommittedSnapshotsAfterRollback`, 1 in `failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites`).
- Run 3: 1 diagnostic (`failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites`).

### Distinct root causes identified

1. **Active `ValueObservation` asynchronous teardown racing directory deletion:** Dropping an `AsyncValueObservation.Iterator` cancels `AnyDatabaseCancellable`, which schedules `removeTransactionObserver` asynchronously onto GRDB's `writer` dispatch queue and can overlap an in-flight observation read on `readerPool`. When `withDatabaseLocation`'s `defer { removeItem(at: directory) }` ran immediately on closure exit without draining the pool, `test.sqlite-wal` and `test.sqlite-shm` were unlinked while GRDB connections still held open file descriptors.
2. **Unclosed `DatabasePool` / `DatabaseQueue` handles during temp-directory cleanup:** File-backed `AppDatabase`, `DatabasePool`, and `DatabaseQueue` instances relied solely on ARC deallocation (which in Swift can run after a same-scope `defer { removeItem }` or while background GRDB dispatch queue work still retains the pool).
3. **Failed initialization/migration handle lifetime:** In `AppDatabase.makeDatabase(at:)` and `makeDatabase(inMemory:)`, if migration or initial recovery threw (e.g., `MediaIntegrityR2Tests.ambiguousUpgradeRollsBack`), the freshly opened `DatabasePool`/`DatabaseQueue` was not explicitly closed before rethrowing.

### Structural correction and post-R4 verification

- Added `AppDatabase.close() throws` delegating to GRDB's synchronous `DatabaseWriter.close()` (which acquires `readerPool.barrier`, drains `writer.sync` including any queued `ValueObservation` observer removals, and calls `sqlite3_close` on writer and all reader connections).
- Closed newly opened `DatabasePool` / `DatabaseQueue` in `catch` blocks inside `AppDatabase.makeDatabase` if migration or initial recovery throws.
- In all observation tests (`PersistenceTransactionTests` and `BackupConcurrencyAndLiveExportTests`), registered `defer { observation = nil }` *after* `defer { try? database.close() }` so LIFO teardown always cancels observations first, then synchronously drains and closes SQLite connections before `withDatabaseLocation` deletes the temporary directory.
- Added explicit `defer { try? db.close() }` across all 16 test files opening file-backed `AppDatabase`, `DatabasePool`, or `DatabaseQueue` instances (100% of non-throwing opens matched by explicit `close()`, with throwing opens closed in `AppDatabase.makeDatabase`).
- **Result ([sqlite-teardown-post-r4.txt](M1_REMEDIATION_R4-evidence/sqlite-teardown-post-r4.txt)):** **0 `vnode unlinked` and 0 `invalidated open fd`** across all 10 focused repeated runs (5 Debug + 5 Release), all 6 UI runs, and all 4 full-suite runs (Debug, Release, Release no-output Run 1, Release no-output Run 2). No diagnostics were suppressed.

---

## 3. Test-host isolation and UI test determinism

### Production & test-host architecture

- **Normal production startup unchanged:** When neither `XCTestConfigurationFilePath` nor `-bingee-ui-testing`/`-bingee-reset-state` is present, `BingeeApp.init()` executes `try AppContainer(inMemory: false)` with `UserDefaults.standard`, `DefaultCredentialRepository()`, and `preferredColorScheme == nil`.
- **Unit-test host (`XCTestConfigurationFilePath != nil`):** Launches `AppContainer(inMemory: true, defaults: isolatedDefaults, credentialRepository: isolatedCredentials)` using a unique ephemeral `UserDefaults` suite (`com.cydoniancitizen.bingee.test-host.<UUID>`) and isolated `KeychainTokenStore` service/account. Cannot open or mutate production `bingee.sqlite`, `UserDefaults.standard`, or personal TMDB credentials.
- **UI-test launch (`-bingee-ui-testing` / `-bingee-reset-state`):** Launches `AppContainer(inMemory: true, defaults: isolatedDefaults, credentialRepository: isolatedCredentials)` with unique `com.cydoniancitizen.bingee.uitest.<UUID>` defaults and Keychain namespace, deterministic onboarding (`false` unless `-bingee-skip-onboarding` is passed), deterministic appearance via `-bingee-appearance light|dark`, and deterministic language/locale via `-AppleLanguages (en)` and `-AppleLocale en_US`.
- **Unit-test DB isolation:** Removed `AppDatabase.makeDatabase(inMemory: false)` from `BingeeTests.grdbTemporaryDatabaseIsolationAndContainerWiring`; test now verifies path separation, confirms the default production DB file is neither created nor modified, and verifies isolated `AppContainer` wiring.

### Repeated UI test execution without simulator resets

Executed `BingeeUITests` 3 consecutive times on `iPhone 17` and 3 consecutive times on `iPad (A16)` (`iOS 26.5`) without erasing or resetting simulators between runs ([ui-repeated-summary.txt](M1_REMEDIATION_R4-evidence/ui-repeated-summary.txt)):
- `iPhone 17` (3 runs × 2 tests): **6 / 6 passed** (`testAppLaunchesAndEntersOfflineShell` 17.7 / 14.8 / 13.8 s; `testBasicNavigationAcrossTabsAndSettings` 26.4 / 26.7 / 26.3 s).
- `iPad (A16)` (3 runs × 2 tests): **6 / 6 passed** (`testAppLaunchesAndEntersOfflineShell` 41.0 / 49.5 / 33.0 s; `testBasicNavigationAcrossTabsAndSettings` 32.1 / 41.4 / 36.1 s).
- Both tests assert mandatory onboarding appearance (`onboarding.continue_offline`), offline shell navigation (`Search`, `Your bingee`, `your_bingee.settings_button`, `Settings`, `Home`, `bingee`), light and dark appearance launches, and isolated offline TMDB status (`"Offline mode (no TMDB token)"`).

---

## 4. Keychain verification

Removed every Keychain error swallower (`catch BingeeError.keychainFailure(errSecMissingEntitlement)` and `trySaveTestKeychain`):
- `BingeeTests.keychainStoreUpdatesTokenInPlace`: unconditionally saves, reads back, updates in place, verifies sibling-namespace non-interference, and verifies cleanup deletes only test-owned credentials.
- `TMDBClientTests.defaultCredentialRepositoryRejectsInvalidFormatAndUnauthorizedWithoutSaving`: unconditionally verifies empty Keychain on invalid/401 tokens, then verifies 200 validation saves sanitized token to isolated namespace, `hasStoredToken()` + `readToken()` return exact value, and `clearToken()` removes only its own namespace while preserving a sibling test namespace.
- `BackupOperationalRestoreTests.replacementClearsAllPortableAndTechnicalSentinelsWhilePreservingDeviceLocalStateAndCredentials`: unconditionally saves synthetic token into isolated UUID service, asserts read-back before and after full 16-table sentinel replacement, and cleans up only its own key.
- `ConfAAndConfCConformanceTests` (`CONF-A` minimal & full) & `CorrectedAndroidReturnTests` (`CONF-D` minimal & full): unconditionally save, pre-verify, and post-verify isolated synthetic Keychain credentials across sentinel replacement, reopen, and repeat restore (`keychainTestNamespaceVerified == true`, `keychainStatus == "verified"` in both Debug and Release artifacts).
- `BackupImportAcknowledgementTests`: continues unconditional isolated Keychain preservation verification across rejected ordinary confirmation and acknowledged replacement.
- No platform restriction prevented live Keychain verification on the iOS 26.5 Simulator (`iPhone 17`).

---

## 5. Assertion quality, artifact independence, and compiler warnings

- **In-process conformance & export assertions (independent of `BINGEE_CONFORMANCE_OUT_DIR`):**
  - `ConfEConfFAndParserDifferentialTests.runExportableDatabaseCase` now runs full canonical wire decode (`schemaVersion == .v3`, exact `exportedAt`), exact byte equality against `BackupCodec.exportCanonicalV3(plan.snapshot, exportedAt:)`, full re-import validation with zero normalizations, exact equality of `media`, `seasons`, `episodes`, `preferences`, `counts`, and `favoriteCount`, and idempotent second-cycle canonical encoding for all 16 exportable `CONF-E` cases even when `BINGEE_CONFORMANCE_OUT_DIR` is unset.
  - `IOSOriginExportHarnessTests` unconditionally asserts sealed byte counts and SHA-256 hashes (`605 B / c19ef548…` and `7,868 B / 3669a17d…`) in-process.
  - `BackupOperationalFixturesAndDifferentialTests` legacy cases unconditionally verify canonical byte match and re-imported portable-fact equality independent of `BINGEE_OPERATIONAL_AUDIT_DIR`.
- **Coverage verification & additions:**
  - `StrictJSONAndNumericTests`: added exact `maxTotalJSONValues` boundary (`10` accepted vs `11` rejected with `.malformedJSON`/`.parse`/`.tokenComplexityExceeded` + `BackupLimits.maxTotalJSONValues == 12_000_000`), exact `maxSkippedUnknownValues` (`10` vs `11` + `1_000_000`), exact `maxObjectKeyUTF16Units` (`8_192` vs `8_193`), and exact `maxNumericTokenBytes` (`1_024` vs `1_025`).
  - All 8 export blocker descriptions and all 7 normalization counters (singular/plural EN/IT) remain verified in `ExportEligibilityAndCodecR3Tests`.
  - All 11 pre-commit fault stages + immediate/deferred SQLite constraint rollbacks remain verified via full 18-table SQL dumps.
- **Compiler warnings eliminated:** Bound optional values before passing into optional parameters in `BackupConcurrencyAndLiveExportTests.swift` (formerly lines 22, 31, 48, 76), fixing Swift optional-promotion `#require` warnings and ensuring `nil` would fail the test rather than silently unwrapping `T??` to `nil`. Both Debug and optimized Release builds now emit **0 Swift compiler warnings** across all targets.

---

## 6. Deterministic concurrency synchronization

- Added `AppDatabase.write(expecting:onEnqueued:_:)` which calls `writer.asyncWrite(transaction, completion:)` and invokes `onEnqueued()` strictly *after* GRDB has synchronously submitted the write closure onto its serial writer `DispatchQueue`. Production callers use `onEnqueued == nil` (`writer.write(transaction)` unchanged).
- Replaced all 5 non-deterministic queued-writer patterns:
  1. `PersistenceTransactionTests.failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites` (`queuedDuringFailedReplace`) — awaits `failedReplaceEnqueue` before `gate.release()`.
  2. `PersistenceTransactionTests.failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites` (`queuedDuringCommit` in 2-cycle loop) — awaits `commitEnqueue` before `commitGate.release()`.
  3. `PersistenceTransactionTests.languageAndRevisionAreComparedInsideTheMutation` (`staleLanguageWriter` & `staleRevisionWriter`) — awaits both `onEnqueued` signals before `gate.release()`.
  4. `BackupConcurrencyAndLiveExportTests.concurrentReadersObserversExportsQueuedWritersAndOverlappingRestoresRemainConsistent` (`queuedStaleGenWriter`) — awaits `rollbackWriterEnqueued` before `rollbackGate.release()`, removing `Task.yield()`.
  5. `BackupConcurrencyAndLiveExportTests.concurrentReadersObserversExportsQueuedWritersAndOverlappingRestoresRemainConsistent` (`queuedAfterCommitFence`) — awaits `commitWriterEnqueued` before `commitGate.release()`, removing `Task.yield()`.
- Verified zero remaining `Task.yield()` or `Task.sleep` calls across `BingeeTests/`. Zero unsafe concurrency annotations (`@unchecked`, `nonisolated(unsafe)`, `@preconcurrency`) introduced.

---

## 7. M16-F07 — Release test seams and SQLite busy policy (proposed dispositions)

No blanket `#if DEBUG` restrictions were applied (preserving full optimized Release fault-injection and concurrency testing), and GRDB's default SQLite busy policy (`0 ms` / immediate `SQLITE_BUSY`) was **not** speculatively altered.

| Interface / Symbol | File | Classification | Current status & proposed disposition |
|---|---|---|---|
| `MemoryBackupByteSource`, `isForeignKeysEnabled`, `sqliteVersion`, `appliedMigrations`, `tableExists`, `enforcesForeignKeyConstraints` | Moved to `BingeeTests/` (`bb32de8`) | Test-only helpers | **Already removed from production.** |
| `StrictJSONValue` / `parseDocument` | Removed (`2134444`) | Dead/test-only materializer | **Already removed from production.** |
| `AppDatabase.makeDatabase(inMemory:/at:)`, `close()`, `coordinationState()`, `isRestoreActive()`, `recoverAbandonedRestoreIfNeeded()` | `AppDatabase.swift` | Legitimate production DI & lifecycle/recovery APIs | **Retain in production.** |
| `AppContainer.init(inMemory:defaults:credentialRepository:)`, `BackupRestoreService.init(...)` (non-fault), `BackupExportService.init(...)` (non-fault), `BackupByteSource`, `BackupInputReader.acquire(data:/from:)` | `AppContainer.swift`, `BackupRestoreService.swift`, `BackupExportService.swift`, `BackupInputReader.swift` | Legitimate production DI & in-memory/streaming input support | **Retain in production.** |
| `StrictJSONReader.withReader` custom limits & `skipValue(checkCancellation:)` | `StrictJSONReader.swift` | Parameterized defaults (`BackupLimits.*` / `Task.checkCancellation`) | **Retain** (defaults enforce approved bounds; supports Release boundary tests). |
| `ReplaceFaultHooks`, `replaceDetailed(faultHooks:)`, `write(onEnqueued:)`, `RestoreFaultStage`, `RestoreFaultInjector`, `ExportFileFaultStage`, `ExportFileFaultInjector`, `BackupRestoreService.init(..., faultInjector:)`, `BackupExportService.init(..., fileFaultInjector:)` | `AppDatabase.swift`, `BackupOperationalModels.swift`, `BackupRestoreService.swift`, `BackupExportService.swift` | Test-only fault-injection & enqueue seams (all `nil` in production initializers) | **Open (proposed M8 disposition):** Keep enabled in M1–M7 test builds (including optimized Release testing); isolate behind a dedicated test-only compilation condition (e.g., `BINGEE_TESTING_SEAMS` enabled for test builds, disabled in App Store / distribution Archive) and verify Release archive symbols in **M8**. |
| `BingeeApp` test-host (`XCTestConfigurationFilePath`) & UI-test launch arguments (`-bingee-ui-testing`, `-bingee-reset-state`, `-bingee-skip-onboarding`, `-bingee-appearance`) | `BingeeApp.swift` | Test-host / UI-test isolation seams (normal production init unchanged) | **Open (proposed M8 disposition):** Review and gate UI-test launch flags in distribution Release archives during **M8** while keeping CI/UI-test schemes functional. |
| GRDB `Configuration` default busy timeout (`0 ms` immediate `SQLITE_BUSY`) & sidecar `O_EXLOCK` ownership lock | `AppDatabase.swift` | Concurrency / cross-process storage policy | **Open (proposed M7 disposition):** Design and verify explicit SQLite busy policy, cross-process `O_EXLOCK` / App Group shared container lifecycle, and iOS background suspension (`0xdead10cc`) handling when WidgetKit / App Group sharing lands in **M7**. |

*These M7/M8 dispositions are proposed for owner decision only and are not approved on the owner's behalf.*

---

## 8. Preservation of R0–R3 guarantees, native verification, and conformance

- **Environment:** macOS `26.7.3` (`25G342`), `x86_64`, Xcode `26.5` (`17F42`), Apple Swift `6.3.2` (Swift 6 language mode, complete concurrency checking, `nonisolated` default), iOS Simulator `26.5` (`23F77`) `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`) and `iPad (A16)` (`94A513A1-186A-461E-8421-D3126E503F89`), SQLite `3.51.0`, GRDB `7.12.0` (`92a554cd0d5e8d67cb18993c6054e73fe42c066c`), `TZ=UTC`, `LC_ALL=en_US.UTF-8`.
- **Clean builds (4/4) & test builds (2/2):** `Bingee` Debug/Release, `BingeeWidgets` Debug/Release, `test-build` Debug/Release (`-O -whole-module-optimization -enable-testing`) all succeeded with **0 Swift compiler warnings** ([release-flags.txt](M1_REMEDIATION_R4-evidence/release-flags.txt)). Only the pre-existing `appintentsmetadataprocessor` warning (no `AppIntents.framework` dependency yet) remains.
- **R0–R3 regressions verified in all 4 full-suite runs (Debug, Release, Release no-output Runs 1 & 2):**
  - `IA-01` (6,250 favorites & mandatory acknowledgement): `39.500 s` Debug / `3.406 s` Release / `2.965 s` & `3.002 s` no-output.
  - `IA-02` & `IA-03` (`StrictJSONAndNumericTests`): `2.901 s` Debug / `0.944 s` Release / `0.881 s` & `0.888 s` no-output.
  - `IA-04 / M16-F01` & `IA-09` (`RestoreRecoveryR2Tests`): `0.325 s` Debug / `0.247 s` Release / `0.343 s` & `0.308 s` no-output.
  - `IA-05 / M16-F03` (`ReleaseEventIndexR3Tests`, `v3_release_event_indexes` preserved): `0.349 s` Debug / `0.284 s` Release / `0.821 s` & `0.743 s` no-output.
  - `IA-06 / M16-F04` (`MediaIntegrityR2Tests`, `v2_media_integrity` preserved): `0.484 s` Debug / `3.569 s` Release / `1.215 s` & `0.404 s` no-output.
  - `IA-07 / M16-F02` & `M16-F06` (`ExportEligibilityAndCodecR3Tests`): `18.548 s` Debug / `4.413 s` Release / `4.519 s` & `4.343 s` no-output.
  - Unchanged 5-minute performance test: `136.071 s` Debug (v3 100k tx `4,937.2 ms`, export `3,796.5 ms`, footprint `51 MiB`; near-50-MiB footprint `75 MiB`), `15.913 s` Release (v3 100k tx `1,336.1 ms`, export `874.8 ms`, footprint `56 MiB`; near-50-MiB footprint `86 MiB`), `15.953 s` & `15.587 s` Release no-output.
- **Sealed conformance (`verify-remediation.py` exit `0` in Debug and Release; zero diff between Debug and Release output manifests):**

| Sealed route | Minimal bytes & SHA-256 | Full bytes & SHA-256 | Debug & Release |
|---|---|---|---|
| **CONF-A** & **CONF-C** Swift legs | 603 · `7cbe42d74fba7ba97ff3cfc74146b7c729edb65a1d7f9be242c8b176c5cb88c4` | 5,506 · `212d5f4b469650637e2483ed615a0b3190443defc14b090929799379ad16e2c2` | Byte-identical |
| **CONF-B** Swift origin & **CONF-D** Swift return | 605 · `c19ef5480e4d1fa651475c72b74999559420f7ec9897e6ff5ec94dd3fb89059e` | 7,868 · `3669a17d593cf121e679f97238f52a610d699b12ba1b5c49bd3b5c89b2e715cf` | Byte-identical |

- Verified 101 iOS-origin and 166 corrected Android archive payload hashes, 41 semantic matches, 2 expected raw normalization exits, 20 `CONF-E` database cases, 21 `CONF-F` zero-mutation cases, coherent-clock retry (`1037ff6c…`), and canonical long-integral numeric control (`65814280…`).
- **Bootstrap & formatting:** `verify-package.py` verified **77 / 77 packaged files**; `git diff --check` passed with **0 issues** across all modified `Bingee*`, `Config`, `IMPLEMENTATION_PLAN.md`, and R4 files. Pre-existing CRLF trailing-whitespace notices in `docs/run-reports/M1_REMEDIATION_R1-evidence/{beforeOnone,retry}.bt` remain untouched and are reported separately.

---

## 9. Readiness for final independent review

All P1, P2, and actionable P3 findings (`IA-01`–`IA-10`, `M16-F01`–`M16-F06`) are remediated and verified locally across R0–R4, with zero Swift compiler warnings and zero SQLite teardown diagnostics. See [M1_AUDIT_DISPOSITIONS.md](M1_AUDIT_DISPOSITIONS.md) for the reconciled `M1.01`–`M1.12` and `M1.A1`–`M1.A5` matrices, `M16-F07` proposed owner dispositions, and mandatory vs. deferred platform checks.

M1 remains **open**. Ready for targeted independent final verification of R0–R4, owner disposition of `M16-F07`, and mandatory **D-01.5** ARM64 / Xcode `27.2` verification. No commit, push, M1 closure, or M2 work was performed.
