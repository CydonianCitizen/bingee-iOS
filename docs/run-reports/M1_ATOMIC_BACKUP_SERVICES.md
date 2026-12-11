# M1.4 Atomic Restore, Operational Export and Data Integrity · Bingee iOS

**Date:** 2026-12-10  
**Scope:** `M1.08`, `M1.09`, `M1.10`, and the persistence-level portions of `M1.11` in [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md)  
**Status:** **COMPLETE / PASS** (`M1.08`, `M1.09`, and `M1.10` closed; persistence-level `M1.11` evidence recorded; formal cross-platform `CONF-A`–`CONF-F` closure, `M1.12`, Android `CorpusProbe.java` verification of defensive parser differential vectors, ARM64 Xcode `27.2` / physical-device memory verification, and older-OS iOS 17/18 runtime checks remain **PENDING** for M1.5 and later gates)

---

## 1. Source Snapshot Provenance & Environment

| Component | Observed Value |
|---|---|
| Host OS / Arch | macOS `26.7.3` (`BuildVersion 25G342`) · `x86_64` |
| Xcode / Swift | `Xcode 26.5` (`17F42`) · `Apple Swift version 6.3.2 (swiftlang-6.3.2.1.108 clang-2100.1.1.101)` (`swift-driver 1.148.6`) |
| iOS SDK & Simulator | `iphonesimulator26.5` · `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`, iOS `26.5` build `23F77`, `x86_64`) |
| GRDB Dependency | `GRDB` `7.12.0` (MIT), SwiftPM revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c` (unchanged) |
| SQLite Runtime | `3.51.0` (deployment target `17.0` ships SQLite `3.43.2`; older-OS runtime execution remains PENDING) |
| Git Snapshot | `HEAD` at `6874f38f9d0acc0836b46c11bae7eac7b0017422` (`main`). Working tree contains pre-existing uncommitted Xcode 26.5 project/scheme edits plus M1.3 and this M1.4 increment (uncommitted; no commit or push performed). |
| Pinned Android Reference | `f204d8ec23f43b10d6500093676f83369b8bcaf2` (Android `1.3.1` build `12`, Room `9`, backup writer `v3`, readers `v1`–`v3`; unmodified) |
| Immutable Bootstrap Package | `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` → **PASS** (`Verified 77 packaged files.`) |
| Protected / Unchanged Files | `AGENTS.md`, `ARCHITECTURE.md`, `M0_REPORT.md`, `docs/adr/OWNER_DECISIONS.md`, `ios-bootstrap-v2/` (`77/77`), `Bingee/Domain/`, `Bingee/Data/Persistence/PortableSchema.swift`, `Config/`, SwiftUI views, `BingeeWidgets/` |

---

## 2. New and Modified Files

| File | Change | Role | SHA-256 |
|---|---|---|---|
| [AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift) | Modified | Added `instanceID`, BSD `O_EXLOCK` (`RestoreOwnershipLock`) cross-handle/process coordination, safe reopen abandoned-generation recovery (`RestoreRecoveryOutcome`), `OSAllocatedUnfairLock` task cancellation propagation into `replaceDetailed`, and internal fault-hook seam (`ReplaceFaultHooks`) | `a77474d521477e55d2ef14b777846e35274baa8452343e632ea70f6764750eb5` |
| [PortableStore.swift](../../Bingee/Data/Persistence/PortableStore.swift) | Modified | Exposed existing `tmdbID`, `tmdbIdentifier`, `ExactText.utf8Bytes`, and indexed `Row` accessors internally for zero-duplication reuse; documented deferred cleanup obligations on `clearPortableAndTechnicalTables` | `bd143298245e49ee9cd9d64a7ec426b037eb3e7e43e21c8dd7f8a5ad1eac996c` |
| [PortableStoreSnapshotIO.swift](../../Bingee/Data/Persistence/PortableStoreSnapshotIO.swift) | Added | Prepared-statement staged restore writers (`media`, `media_aliases`, `media_genres`, `seasons`+`episodes`, personal facts, `retained_media`, alias-safe `reconstructReleaseEvents`, pre-commit `verifyRestoredIntegrity`) and single-transaction streaming `Row.fetchCursor` `extractPortableGraph` | `c253949a8d156926876b4f4d22e8b1f9012437363d0f6d1e62c3fb3574fb93fc` |
| [BackupInputReader.swift](../../Bingee/Data/Backup/BackupInputReader.swift) | Modified | Added non-trusting `fileSize <= maxBytes` capacity hint on `acquire(fileURL:)` to avoid doubling reallocation spikes on valid large files while still enforcing `maxBytes` strictly on actual bytes read | `14241dc0156e5ee8e05c4aeaa98044014dfbf69ca70c12d3b207322891855d12` |
| [BackupGraphValidator.swift](../../Bingee/Data/Backup/BackupGraphValidator.swift) | Modified | Adopted `consuming` ownership on `validateImport`/`validateForExport` and released temporary hash maps and pre-sort buffers before sorting and `CountingByteSink` measurement to reduce peak RSS | `b8010a904e1ac916a473a087c94339bfed600beab6932ab8fc3b641fff9cd97b` |
| [CanonicalBackupV3Encoder.swift](../../Bingee/Data/Backup/CanonicalBackupV3Encoder.swift) | Modified | Scoped acquired raw UTF-8 `Data` inside `BackupCodec.importBackup` so raw input bytes release before `validateImport` allocates validated graph structures | `4aa8267b5acdb3f9705843a14e1276f3de380fd98b91247b8e2daffd64c97292` |
| [BackupOperationalModels.swift](../../Bingee/Data/Backup/BackupOperationalModels.swift) | Added | `BackupSystemClock` (`clock_gettime`), `PreparedBackupImportPlan`, plan-bound `BackupRestoreConfirmation`, `BackupRestoreOutcome`, `BackupRestoreFailure`, `BackupPostCommitHandling`, `BackupExportResult`, `BackupFileExportResult`, `BackupOperationalExportError`, and internal-only fault-injection seams | `b7f8d93dbb0c67ba5510ef1da0a33cbb8815ab1d91cf69b4153e130455721cf2` |
| [BackupRestoreService.swift](../../Bingee/Data/Backup/BackupRestoreService.swift) | Added | Production headless restore orchestrator (`prepareImport`, `cancelImport`, `applyRestore`, `planStatus`, `isRestoreActive`), actor-isolated `ImportPlanLedger`, confirmation/staleness guards, staged atomic GRDB transaction, and post-commit adapter boundary | `992bd3f6bb542973c8ef901b13c6f8662f3bce481be67a92fa5b13b3e31b1e7` |
| [BackupExportService.swift](../../Bingee/Data/Backup/BackupExportService.swift) | Added | Production headless live export service (`evaluateExportEligibility`, `exportCanonicalV3()`, `exportCanonicalV3(to:)`) backed by single-snapshot GRDB reads, canonical v3 encoder, and atomic temp-file (`O_CREAT|O_EXCL`, `fsync`, POSIX `rename`) publication | `170c2576bce5d7ef70419a9f6568a6b90b04be236d99a5ae3c5777bc38d1b42c` |
| [BackupPreviewPresentation.swift](../../Bingee/Data/Backup/BackupPreviewPresentation.swift) | Added | Headless SwiftUI-independent EN/IT localized preview count/plural, replacement warning, D-02 import-only notice, normalization, and error-category presenter | `0acddd47b75fdcc0e5e15a4a5fe24d1e9bd2090701eec1f3aecbd039689b65d7` |
| [Localizable.xcstrings](../../Bingee/Resources/Localizable.xcstrings) | Modified | Added EN and IT localized strings and plural variations (`one`/`other`) for backup preview counts, replacement warning, import-only notices, normalizations, stale-plan message, and all 11 error categories | `fd22fe326d597852a7ce5594e73b3e254dfa7ac9000fb9556bd195245ea2d092` |
| [BackupOperationalRestoreTests.swift](../../BingeeTests/Backup/BackupOperationalRestoreTests.swift) | Added | Plan immutability, confirmation safety, simultaneous preview sessions, EN/IT plural presentation, 16-table sentinel cleanup & device-local (`UserDefaults`/Keychain) protection, alias-safe release events & coverage/freshness isolation, and durable D-02 retention tests | `fc03d81039d5189811cd45d4486d59c45bfd209290cfa27c1160aa7a9b8497f9` |
| [BackupFaultInjectionAndRecoveryTests.swift](../../BingeeTests/Backup/BackupFaultInjectionAndRecoveryTests.swift) | Added | 11-stage pre-commit fault-injection matrix with full row-by-row dump equality, immediate/deferred SQLite constraint rollback, post-commit side-effect failure, reproducible storage error, 3-boundary cancellation tests, active-owner `O_EXLOCK` protection, abandoned reopen recovery, and real OS `SIGKILL` verification hook | `7bc5c9f6699961cf4287255149b441739fee3fb228948ed625c970f35efa864e` |
| [BackupConcurrencyAndLiveExportTests.swift](../../BingeeTests/Backup/BackupConcurrencyAndLiveExportTests.swift) | Added | Live export inclusion/exclusion, atomic file publication & cleanup, and all 10 deterministic barrier-driven concurrency & observation tests | `06c9833b915f79f370f33d648a86295ccec3381e8b937de98980b333850ced1` |
| [BackupOperationalFixturesAndDifferentialTests.swift](../../BingeeTests/Backup/BackupOperationalFixturesAndDifferentialTests.swift) | Added | Genuine Android minimal/full v3 restore over sentinels + GRDB re-export, legacy v1/v2, noncanonical Unicode/`Int64.max`/extreme-date round trips, malformed zero-mutation checks, 5 M1.3 defensive parser differential vectors, and 6-workload operational perf/memory benchmark | `f58ac1fa34d762db05a1627a9adb1cfb004e4ab24fefb7daac400ab2e307cb3d` |
| [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md) | Modified | Recorded M1.3 review follow-up items, marked M1.4 (`M1.08`, `M1.09`, `M1.10`, persistence-level `M1.11`) complete, kept M1.5 / `M1.12` / formal `CONF-*` gates pending | *(updated with this report)* |
| [M1_ATOMIC_BACKUP_SERVICES.md](M1_ATOMIC_BACKUP_SERVICES.md) | Added | This M1.4 execution report | *(this document)* |

---

## 3. Operational Service Interfaces

Both production services (`BackupRestoreService`, `BackupExportService`) and `BackupPreviewPresenter` are `Sendable`, strictly decoupled from SwiftUI, network clients, Keychain credentials, and document pickers:

- **`BackupRestoreService`:**
  - DI: `database: AppDatabase`, `clock: @Sendable () -> PortableInstant` (default `BackupSystemClock.now` via integer `clock_gettime(CLOCK_REALTIME)`), `timeZone: @Sendable () -> TimeZone`, `postCommitHandler: any BackupPostCommitHandling` (default `NoOpBackupPostCommitHandler`), `maxEncodedBytes: Int`. Production `init` exposes zero test seams; internal `init(..., faultInjector:)` defaults unused in production.
  - `prepareImport(from fileURL:)` / `prepareImport(data:)` / `prepareImport(from source:)`: bounded single read, strict parse, semantic validation, zero DB mutation, returns immutable `PreparedBackupImportPlan`.
  - `cancelImport(_ plan:)`: cancels an unconfirmed plan in the actor-isolated `ImportPlanLedger` without modifying DB, preferences, or device-local state.
  - `applyRestore(plan:confirmation:)`: validates plan binding, confirmation scope, and exact import-only acknowledgement; executes single atomic GRDB replacement transaction; invokes post-commit adapter; returns `BackupRestoreOutcome`.
  - `planStatus(for:)` / `isRestoreActive()`.
- **`BackupExportService`:**
  - DI: `database: AppDatabase`, `clock: @Sendable () -> PortableInstant`, `maxEncodedBytes: Int` (internal `fileFaultInjector` only for tests).
  - `evaluateExportEligibility()`: single consistent GRDB read snapshot → `BackupGraphValidator.validateForExport` → `BackupExportEligibilityEvaluator.evaluate(..., checkEncodedByteLimit: true)`.
  - `exportCanonicalV3()`: single consistent GRDB read snapshot → `validateForExport` → `CanonicalBackupV3Encoder.encode`, returning `BackupExportResult` (bytes + snapshot generation/revision/counts/preferences).
  - `exportCanonicalV3(to destinationURL:)`: validates and encodes completely before touching destination, writes exclusively created same-directory `.tmp` (`O_CREAT | O_EXCL | O_WRONLY`), `fsync`s, checks cancellation, atomically publishes via POSIX `rename(2)`, and unlinks `.tmp` on any failure or cancellation.
- **`BackupPreviewPresenter`:**
  - Formats `BackupImportPreview`, `BackupExportBlockingReason`, `BackupErrorCategory`, and stale-plan diagnostics into EN/IT strings with native `.xcstrings` `one`/`other` plural rules using explicit language-bundle resolution (`en.lproj` / `it.lproj`).

---

## 4. Import Plan & Confirmation Lifecycle

1. **Single-pass immutable capture:** `prepareImport` reads external input once through `BackupInputReader`, decodes once through `BackupWireDecoder`, validates once through `BackupGraphValidator.validateImport`, releases raw `Data` and wire DTOs immediately, captures `WriteFence(generation, language, revision)` on `database`, and stores only the sealed `ValidatedBackupSnapshot` inside `PreparedBackupImportPlan` (no `URL`, `FileHandle`, or mutable buffer retained).
2. **Misuse-resistant confirmation (`BackupRestoreConfirmation`):**
   - No `Bool` flags or unvalidated DTO inputs exist on `applyRestore`.
   - `confirmReplaceAllPortableData(for: plan)` binds `planID`, `sourceVersion`, `exportedAt`, and `counts` to that specific plan and carries `importOnlyAcknowledgment == nil`.
   - When `plan.requiresImportOnlyConfirmation == true`, `applyRestore` rejects standard confirmation with `.confirmationInvalid(.importOnlyAcknowledgmentRequired(...))` before acquiring admission or mutating coordination state; callers must explicitly invoke `confirmReplaceAllPortableDataAllowingImportOnly(for:acknowledgingReasons:)` with the exact blocking reasons shown in the preview.
3. **Plan lifecycle & simultaneous sessions (`ImportPlanLedger` + DB fence):**
   - Multiple simultaneous preview sessions may be prepared concurrently while idle.
   - Committing Plan X marks Plan X `.consumed` and immediately transitions all other `.ready` plans registered on the same service/database to `.superseded(by: planX.id)`.
   - Cross-service plans and personal-data mutations occurring after preview are caught inside the transactional write boundary via `WriteFence(generation, language, revision)` → `.stalePlan(.generationChanged / .databaseMutated / .languageChanged)`.
   - Wrong-database plans (`plan.databaseID != database.instanceID`), cancelled plans (`.planCancelled`), consumed plans (`.planAlreadyConsumed`), failed plans (`.planFailedPreviously`), and unknown plans (`.unknownPlan`) are rejected before admission with zero DB writes.

---

## 5. Complete Atomic Replacement Transaction Design

All portable replacement writes execute synchronously inside a single SQLite `BEGIN IMMEDIATE` transaction via `AppDatabase.replaceDetailed` (zero async suspension, zero network I/O, single `DatabasePool` writer):

1. **Admission phase (Transaction 1, `.immediate`):** Acquires in-process `RestoreAdmission` actor + kernel BSD `O_EXLOCK | O_NONBLOCK` lockfile (`<dbPath>.restore.lock`), verifies even `generation` and non-exhausted headroom, commits `restore_state.generation = generation + 1` (odd).
2. **Replacement phase (Transaction 2, `.immediate`):**
   - Verifies `WriteFence` (`generation`, `language`, `revision`) against pre-admission `WriteState`.
   - **Stage 1 (Cleanup):** `PortableStore.clearPortableAndTechnicalTables(db)` clears `release_events`, `season_cache_state`, `media` (FK-cascading 12 dependent tables), and `foundation_media_items`.
   - **Stage 2 (Media):** Prepared-statement `INSERT INTO media`, recording flat `[MediaLocalID]` and `[MediaReference: MediaLocalID]` (`AUTOINCREMENT` regenerates strictly higher local IDs deterministically).
   - **Stage 3 (Aliases):** Prepared-statement `INSERT INTO media_aliases` preserving overlapping `MOVIE`/`SERIES` TMDB IDs and all aliases per entity (never merging by title/year).
   - **Stage 4 (Genres):** Prepared-statement `INSERT INTO media_genres` preserving exact `0...99` order, UTF-8 `BLOB` labels, and `Int64.max` / `NULL` genre identities.
   - **Stage 5 (Seasons & Episodes):** Prepared-statement inserts mapped via `[MediaReference: MediaLocalID]` and `[SeasonReference: Int]`, storing flat `[EpisodeLocalID]` + `[Int]` season indices (avoiding 500k-entry hash maps), preserving `declared_count` and explicit `is_known_empty` evidence while leaving `season_cache_state` empty.
   - **Stage 6 (Personal Facts):** Prepared-statement inserts into `library_membership`, `favorites`, `ratings`, `movie_viewing`, `series_completion`, `abandoned_series`, and `episode_viewing` (using exact `(Int64, Int32)` instants and `Int64` civil days).
   - **Stage 7 (Portable Preferences):** In-place `UPDATE portable_preferences WHERE singleton = 1` inside the same transaction.
   - **Stage 8 (D-02 Retention):** Prepared-statement inserts into `retained_media` from each entry's `ImportRetention`.
   - **Stage 9 (Derived Release Events):** `PortableStore.reconstructReleaseEvents` emits `MOVIE_RELEASE` (dated movies), `SEASON_PREMIERE` (dated seasons), and `EPISODE_AIRING` (dated episodes) once per local entity (`R-11` alias-safe).
   - **Stage 10 (Pre-Commit Integrity Check):** `PortableStore.verifyRestoredIntegrity` asserts exact row counts across all 9 portable tables, `retained_media`, `release_events`, zero rows in `season_cache_state`/`foundation_media_items`, and empty `PRAGMA foreign_key_check`.
   - **Commit Update:** `UPDATE restore_state SET generation = generation + 1, revision = revision + 1 WHERE singleton = 1` commits atomically with all restored rows (`generation` returns to even `+2`, `revision` increments `+1`).
3. **Technical timestamps policy (`BACKUP-004` / `R-07`):**
   - `v1_portable_persistence` stores fetch freshness exclusively in `season_cache_state`, which is cleared and left empty on restore so fetch timestamps and cache language remain strictly unknown (never fabricated from `exportedAt` or restore clock).
   - Non-freshness technical timestamps (`media_entries.created_at`, `metadata_updated_at`, `release_events.projected_at` on Android Room 9) do not exist as columns in `v1_portable_persistence`; when M4/M6 introduce them, restore will populate them from `snapshot.exportedAt`.

---

## 6. Table Classification, Cleanup Policy (`R-05`) & Deferred Obligations

| Table / Store | Class | Replacement Policy | Verified |
|---|---|---|---|
| `library_membership`, `abandoned_series`, `favorites`, `ratings`, `movie_viewing`, `series_completion`, `episode_viewing` | Portable (personal) | Cleared via `DELETE FROM media` FK cascade; rebuilt atomically from validated snapshot | Sentinel test + 11-stage rollback |
| `portable_preferences` | Portable (preferences) | Updated in-place (`singleton = 1`, `keep_portable_preferences` trigger blocks delete) in same transaction | Sentinel test + observation + rollback |
| `media`, `media_aliases`, `media_genres`, `seasons`, `episodes` | Associated metadata (+ coverage) | Cleared via `DELETE FROM media` FK cascade; rebuilt with regenerated `AUTOINCREMENT` IDs | Sentinel test + 11-stage rollback |
| `retained_media` | Imported retention (D-02 Option A) | Cleared via `DELETE FROM media` FK cascade; repopulated from new plan's `ImportRetention` | Sentinel + D-02 durability tests |
| `release_events` | Derived (`R-11`) | Explicitly deleted FIRST (`DELETE FROM release_events`), then locally reconstructed once per local entity | Sentinel + multi-alias tests |
| `season_cache_state`, `foundation_media_items` | Disposable technical | Explicitly deleted (`DELETE FROM ...`); left empty after restore (no fabricated freshness) | Sentinel + pre-commit verification |
| `restore_state` | Coordination infrastructure (`R-08`) | Never deleted (`keep_restore_state` trigger); `generation` advances `+1` (odd) on admission and `+1` (even) on commit (`revision += 1`) or rollback (`revision` unchanged) | Fencing + interruption tests |
| `grdb_migrations`, `sqlite_sequence` | Migration / SQLite infrastructure | Preserved untouched (`AUTOINCREMENT` sequence monotonically advances so regenerated local IDs never alias stale IDs) | Sentinel + repeat-replace tests |
| `AppSettingsStore` (`UserDefaults`), `KeychainTokenStore` (`Keychain`) | Device-local | Outside SQLite; never read, mirrored, or modified by restore or export | Isolated suite + test Keychain check |

**Deferred cleanup obligations for future migrations (documented in `PortableStore.swift`):** When future milestones add `media_details` (M4), `calendar_refresh_state`, `background_refresh_attempts`, `notification_deliveries` (M6), or `import_provenance_refs` / TV Time staging tables (M7), each new table MUST be added to `PortableStore.clearPortableAndTechnicalTables` and the full sentinel-cleanup/rollback test suite. No speculative future tables were created in M1.4.

---

## 7. Generation Fencing, Process Ownership & Interruption Recovery (`R-08`)

- **Process ownership & recovery assumptions:**
  - Single app-private SQLite WAL database (`DatabasePool`) using a sibling lockfile `<dbPath>.restore.lock` opened with `O_CREAT | O_RDWR | O_CLOEXEC | O_EXLOCK | O_NONBLOCK` (Darwin per-open-file-description BSD `flock`).
  - `O_EXLOCK` works both across separate `AppDatabase` handles in the same process and across separate OS processes (e.g., future app + widget/extension processes), and is unconditionally released by the Darwin kernel upon normal release or abnormal process termination (`SIGKILL` / OOM kill).
  - In-memory `DatabaseQueue` instances cannot be shared across processes and rely solely on the in-process `RestoreAdmission` actor.
  - Because `AppDatabase.init` checks `grdb_migrations` via a reader connection first (skipping unnecessary write locks when already migrated) and reads `restore_state.generation` before attempting `O_EXLOCK`, opening a second handle while a legitimate restore is active never deadlocks and never clears the live odd generation (`.activeRestoreOwnerDetected`).
  - Recovery NEVER replays an interrupted replacement automatically; it only clears abandoned odd coordination state (`generation += 1`) once `O_EXLOCK` proves no owner holds the restore lock.
- **Explicit interruption window handling:**
  1. *After restore entry (odd generation committed), before replacement begins:* old portable state intact, `generation` odd. On crash/reopen, `O_EXLOCK` succeeds → `generation` advances to even (`+2`), old state preserved.
  2. *During replacement (mid-delete/mid-insert, before SQLite commit):* SQLite WAL rolls back uncommitted writes on crash/reopen; `O_EXLOCK` succeeds → `generation` advances to even, 100% old state preserved, zero partial graph exposed.
  3. *After SQLite commit:* `generation` (`+2` even) and `revision` (`+1`) already committed atomically with the new graph. Reopen returns `.clean` with complete new data.
  4. *After rollback, before exit cleanup (`duringExitCleanup` failure or crash):* `defer` releases `O_EXLOCK` and `RestoreAdmission.end()` releases the actor; reopen or `recoverAbandonedRestoreIfNeeded()` recovers odd `generation` to even cleanly.
- **Real OS `SIGKILL` interrupted-process verification:**
  - Executed `python3 .../scratch/run_sigkill_recovery_test.py` driving the real compiled iOS `Bingee` `AppDatabase` binary on `iPhone 17` (`iOS 26.5`):
    1. `seed`: Swift `AppDatabase` created and seeded SQLite WAL database (`generation = 0`, 2 media + sentinels).
    2. Real OS child process (`PID=22746`) acquired BSD `flock` (`LOCK_EX | LOCK_NB`) on `<db>.restore.lock`, committed `generation = 1`, and started an uncommitted `BEGIN IMMEDIATE; DELETE FROM media; INSERT INTO media ...` transaction.
    3. `verify-active-owner`: Swift `AppDatabase.makeDatabase(at:)` opened the live DB while PID `22746` was alive → confirmed `initialRecoveryOutcome == .activeRestoreOwnerDetected`, `generation == 1` untouched, original 2 media rows intact.
    4. Host delivered `SIGKILL` (`kill -9 22746`, observed `returncode == -9`).
    5. `verify-after-sigkill`: Swift `AppDatabase.makeDatabase(at:)` reopened → acquired kernel-released `O_EXLOCK`, confirmed `initialRecoveryOutcome == .recoveredAbandonedGeneration(to: 2)`, `generation == 2`, original 2 media + sentinel rows intact, zero partial rows, `PRAGMA foreign_key_check` empty, `PRAGMA integrity_check == "ok"`.

---

## 8. Cancellation, Commit Boundary & Post-Commit Side-Effect Handling

| Boundary / Condition | Typed Result / Error | Database & Coordination State |
|---|---|---|
| Input acquisition / parse / decode / semantic failure | `BackupRestoreFailure.inputRejected(BackupFailure)` | Zero DB writes; `generation` & `revision` unchanged |
| Plan lifecycle / confirmation / staleness rejection | `.wrongDatabase`, `.unknownPlan`, `.planCancelled`, `.planAlreadyConsumed`, `.planFailedPreviously`, `.confirmationInvalid`, `.stalePlan`, `.restoreAlreadyInProgress` | Pre-admission checks: zero DB writes. Transactional fence mismatch: rollback + `generation +2`, `revision` unchanged |
| User cancellation **before** admission | `BackupRestoreOutcome.cancelledBeforeAdmission` | Zero DB writes; `generation` & `revision` unchanged |
| User cancellation **after** admission, **before** SQLite commit | `BackupRestoreOutcome.cancelledAfterAdmissionRolledBack(invalidatedGeneration:)` | Full SQLite rollback; `generation +2`, `revision` unchanged; `O_EXLOCK` & `RestoreAdmission` released |
| Storage failure before commit (pre-admission / lock error) | `BackupRestoreFailure.storageFailureBeforeCommit` | Zero DB writes; `generation` & `revision` unchanged |
| Mid-transaction SQLite / constraint / deferred FK / injected failure | `BackupRestoreFailure.transactionRolledBack(error:invalidatedGeneration:)` (or `.transactionRolledBackExitCleanupFailed`) | 100% atomic rollback; `generation +2` (or recoverable odd on cleanup failure), `revision` unchanged |
| Successful committed restore (incl. post-commit task cancel with succeeded handler) | `BackupRestoreOutcome.committed(summary)` (`wasCancelledAfterCommit` tracked) | Durably committed; `generation +2`, `revision +1` |
| Successful committed restore with post-commit side-effect error / cancel | `BackupRestoreOutcome.committedWithPostCommitFailure(summary, failure)` | Durably committed; never reported as rollback; zero compensating restore attempted |

Cancellation propagation into synchronous GRDB closures uses `withTaskCancellationHandler` + `OSAllocatedUnfairLock<Bool>` (iOS 16+, Swift 6 `Sendable`, zero unsafe annotations), polled at every stage boundary and every 256 rows inside large loops.

---

## 9. D-02 Option A Durable Import-Only Integration

- Restoring an import-only backup persists per-entity `retained_media (media_id, source_version, reason)` (`METADATA_ONLY`, `POSITIVE_SERIES_RUNTIME`) and full legacy >100k episode/progress rows atomically inside the replacement transaction.
- `BackupExportService.evaluateExportEligibility()` and `exportCanonicalV3()` evaluate live committed state dynamically on every call (never relying on a cached import-only Boolean or preview diagnostics):
  - **Ordinary disposable cache vs protected metadata-only:** Verified that `PortableStore.pruneDisposableCacheMedia` removes ordinary cache-only titles (`retention == nil`) while preserving protected `retained_media` entries; live export excludes disposable cache silently while blocking on protected metadata-only titles.
  - **Durability verified across:** database reopen, additive migration (`v99_test_additive_m14`), disposable cache pruning, unrelated local mutations (preference updates), failed replacement rollback, and repeated eligibility evaluations.
  - **Dynamic resolution:** Adding a personal fact to a retained metadata-only title dynamically clears `.metadataOnlyMedia` while keeping `.positiveSeriesRuntime`; removing that personal fact re-activates `.metadataOnlyMedia` (never silently demoted to disposable cache).
  - **Lossless byte ceiling:** Snapshots whose canonical v3 encoding exceeds `52,428,800` bytes (or custom ceiling in tests) block with `.encodedBytesExceedLimit` without modifying any destination file.
- **Documented future-release consideration (import-only data-recovery limitation):** Under approved D-02 Option A, a user whose database contains unresolved import-only facts (`> 100,000` legacy episodes/progress, imported metadata-only titles, positive imported series runtimes, or > 50 MiB canonical v3 encoding) cannot generate a portable v3 recovery export until those blocking facts are resolved locally (e.g., adding a personal fact or removing excess/non-reexportable items via future M2/M3 resolution actions). No unauthorized backup version or private local recovery format was introduced in M1.4; any future resolution workflow or format evolution requires explicit owner decision.

---

## 10. Consistent Live Export Strategy

- `BackupExportService` acquires **one** GRDB WAL read snapshot (`database.read`) reading `restore_state (generation, revision)` and streaming all portable tables + `retained_media` + `portable_preferences` via `PortableStore.extractPortableGraph` (6 queries total using `Row.fetchCursor` with positional column access).
- That exact in-memory graph is validated via `BackupGraphValidator.validateForExport` (skipping restore-device UTC+14 `watchedDate` cutoff, filtering ordinary disposable cache titles/seasons/episodes, preserving all out-of-library personal facts and protected D-02 blockers) and encoded via `CanonicalBackupV3Encoder.encode` using the injected export clock.
- Atomic file publication (`exportCanonicalV3(to:)`): produces complete validated bytes in memory first, writes an exclusively created hidden temporary file in the destination directory (`O_CREAT | O_EXCL | O_WRONLY`), calls `fsync(2)`, checks cancellation, atomically replaces destination via `rename(2)`, and unlinks the temporary file on any error or cancellation. Existing destination bytes remain untouched on blocked, oversized, failed, or cancelled exports.

---

## 11. Fault-Injection Matrix & Concurrency Verification Results

All tests executed and passed in `BackupFaultInjectionAndRecoveryTests` and `BackupConcurrencyAndLiveExportTests`:

| Fault / Scenario | Injected Point / Mechanism | Expected & Verified Outcome |
|---|---|---|
| Pre-commit stages 1–11 | `afterAdmission`, `duringPortableCleanup`, `afterMediaInsertion`, `afterAliasInsertion`, `afterGenreInsertion`, `duringSeasonAndEpisodeInsertion`, `duringPersonalFactInsertion`, `duringPreferenceReplacement`, `duringRetentionInsertion`, `duringReleaseEventReconstruction`, `beforeCommit` | `transactionRolledBack`, 100% row-by-row DB dump identical across all 16 tables + preferences, `generation +2`, `revision` unchanged, stale fence rejected, `PRAGMA foreign_key_check` empty, `PRAGMA integrity_check == "ok"`, reopen identical |
| Genuine SQLite constraint | `INSERT INTO ratings VALUES (99999, 11, ...)` mid-transaction | `transactionRolledBack` with `isSQLiteConstraintError == true`, 100% rollback, `generation +2` |
| Genuine deferred FK failure | `UPDATE seasons SET declared_count = 0, is_known_empty = 1` with existing episode before commit | Caught at pre-commit integrity / commit boundary, 100% rollback, `generation +2` |
| Pre-admission storage failure | Sibling `.restore.lock` replaced with directory | `storageFailureBeforeCommit`, 100% DB unchanged, `generation` & `revision` unchanged |
| Exit-cleanup interruption | Failure during cleanup + `duringExitCleanup` | `transactionRolledBackExitCleanupFailed`, data rolled back, odd generation `3`, lock & admission released, reopen recovers `3 → 4` |
| Post-commit side-effect failure | Failing `BackupPostCommitHandling` | `committedWithPostCommitFailure`, new data & preferences & `generation +2` / `revision +1` durably persisted across reopen |
| 10 concurrency & observation tests | Deterministic `SyncBarrier` / `AsyncBarrier` (zero sleeps) | Concurrent reader during restore, export during mutation, export concurrent with restore, queued stale-generation / stale-revision / stale-language writers, second overlapping restore, stale import preview after mutation, observer after rollback (never sees rolled-back state), observer after commit (sees complete post-replace state) — all **PASS** |

---

## 12. Genuine Android Reference Restore & Operational Swift Export Comparisons

Executed via `BackupOperationalFixturesAndDifferentialTests` (real GRDB `AppDatabase` seeded with all 16 sentinel tables → `BackupRestoreService` → independent direct GRDB SQL queries → operational `BackupExportService` at pinned fixture clock `2026-06-02T00:00:00Z`) and verified independently with unaltered `python3 ios-bootstrap-v2/backup/expected/compare.py`:

| Input | Input SHA-256 | Operational GRDB Export SHA-256 | Byte-Identical | `compare.py` Exit |
|---|---|---|---|---|
| `android-reference-minimal-v3.json` (`603 B`) | `7cbe42d74fba7ba97ff3cfc74146b7c729edb65a1d7f9be242c8b176c5cb88c4` | `7cbe42d74fba7ba97ff3cfc74146b7c729edb65a1d7f9be242c8b176c5cb88c4` | **YES** | `0` (`Portable facts match.`) |
| `android-reference-full-v3.json` (`5,506 B`) | `212d5f4b469650637e2483ed615a0b3190443defc14b090929799379ad16e2c2` | `212d5f4b469650637e2483ed615a0b3190443defc14b090929799379ad16e2c2` | **YES** | `0` (`Portable facts match.`) |
| `valid-minimal.json` (v1, `372 B`) | `64eca0e477593e63fd5ba5d4b3bbb75d67a8b09a3897b5f3587dafa5b4294c7e` | *(canonical v3, default v3 prefs)* | *(v1→v3 upgrade)* | `0` (`Portable facts match.`) |
| `valid-full.json` (v1, `1,757 B`) | `f11d6b40ad3a61bdc4055a2a2f02f78d9ec6b61bd01512e7a3da4154f249f497` | *(canonical v3, default v3 prefs)* | *(v1→v3 upgrade)* | `0` (`Portable facts match.`) |
| `valid-v2-parity.json` (v2, `9,179 B`) | `c1e2a3fcb7dca675aeb91777458a1203b8c23e9c01a1851f71030f22019af6c7` | *(canonical v3, default v3 prefs)* | *(v2→v3 upgrade)* | `0` (`Portable facts match.`) |

**Independent SQL assertions verified on `android-reference-full-v3.json`:** overlapping TMDB `1399` movie & series in distinct local IDs (regenerated monotonically across repeat replacement), `Luce 東京 🎬` UTF-8 scalar preservation, movie runtime `97`, ordered genres `["Dramma" (TMDB 18), "Etichetta legacy" (null)]`, out-of-library movie facts (`favoriteAddedAt` `.125001009Z`, rating `9`, `watchedDate` `2026-05-31`), season coverage (`11` complete, `12` known-empty, `31` partial), derived release events (`MOVIE_RELEASE` `2026-06-01` + `EPISODE_AIRING` ep `311` `2026-06-03`), zero rows in `season_cache_state`/`foundation_media_items`/`retained_media`, and empty `PRAGMA foreign_key_check`.

**Conformance scope note:** These results establish **local iOS operational persistence evidence** for `CONF-A`, `CONF-E`, and `CONF-F`. Formal cross-platform gate closure (`CONF-A`–`CONF-F`)—and especially `CONF-B`, `CONF-C`, and `CONF-D`, which require executing the pinned Android Room receiving paths on Windows WHPX per D-04—remains **PENDING** for M1.5.

---

## 13. Debug & Release (`-O`) Performance and Memory Measurements

Executed on **x86_64 iOS Simulator (`iPhone 17`, iOS `26.5` `23F77`, macOS `26.7.3`)**—**simulator measurements only; NOT physical-device memory safety proof**. Release measurements compiled `Bingee` with `-O -whole-module-optimization -swift-version 6` using a CLI-only `ENABLE_TESTABILITY=YES` override (`Config/Release.xcconfig` and `project.pbxproj` unchanged; verified via compiler log).

### 13.1 Debug (`-Onone`) Isolated Operational Benchmark (`145.7 s` total)

| Workload | Input | Acquire | Decode | Validate | Restore Tx | Extract | Eligibility | Export (incl. atomic file) | Exported | DB / WAL | RSS / Peak RSS | `phys_footprint` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `minimal-ref-v3` | `603 B` | `0.3 ms` | `0.3 ms` | `0.1 ms` | `5.0 ms` | `1.5 ms` | `1.6 ms` | `3.1 ms` | `603 B` | `4 KiB / 604 KiB` | `177 / 179 MiB` | `29 MiB` |
| `full-ref-v3` | `5,506 B` | `0.4 ms` | `2.0 ms` | `1.0 ms` | `6.6 ms` | `3.2 ms` | `3.5 ms` | `4.6 ms` | `5,506 B` | `4 KiB / 608 KiB` | `177 / 179 MiB` | `29 MiB` |
| `v3-100k-ep-100k-prog` | `22.6 MB` | `176.1 ms` | `11,497.3 ms` | `5,075.6 ms` | `5,264.9 ms` | `840.6 ms` | `3,292.0 ms` | `4,294.6 ms` | `29.5 MB` | `10.9 / 11.3 MiB` | `201 / 288 MiB` | `51 MiB` |
| `replace-over-100k-populated-db` | `5,506 B` | — | — | — | `726.2 ms` | — | — | — | — | `10.9 / 10.0 MiB` | `216 / 288 MiB` | `67 MiB` |
| `legacy-v2-120k-ep-120k-prog` | `27.1 MB` | `117.3 ms` | `6,859.8 ms` | `4,077.0 ms` | `5,846.1 ms` | `959.5 ms` | `3,957.1 ms` | *(blocked)* | `0 B` | `13.1 / 13.6 MiB` | `207 / 310 MiB` | `58 MiB` |
| `near-50mib-v3` (6k movies) | `47.9 MB` | `178.5 ms` | `1,853.6 ms` | `10,845.0 ms` | `1,324.6 ms` | `202.6 ms` | `11,372.9 ms` | `10,966.9 ms` | `48.5 MB` | `47.7 / 48.4 MiB` | `266 / 415 MiB` | `81 MiB` |

### 13.2 Optimized Release (`-O -whole-module-optimization`) Operational Benchmark (`33.1 s` total)

| Workload | Input | Acquire | Decode | Validate | Restore Tx | Extract | Eligibility | Export (incl. atomic file) | Exported | DB / WAL | RSS / Peak RSS | `phys_footprint` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `minimal-ref-v3` | `603 B` | `0.7 ms` | `2.1 ms` | `4.8 ms` | `4.4 ms` | `1.0 ms` | `0.8 ms` | `2.0 ms` | `603 B` | `4 KiB / 604 KiB` | `175 / 175 MiB` | `29 MiB` |
| `full-ref-v3` | `5,506 B` | `0.3 ms` | `0.7 ms` | `0.9 ms` | `4.0 ms` | `1.4 ms` | `1.1 ms` | `2.3 ms` | `5,506 B` | `4 KiB / 608 KiB` | `175 / 175 MiB` | `29 MiB` |
| `v3-100k-ep-100k-prog` | `22.6 MB` | `84.5 ms` | `698.0 ms` | `914.3 ms` | `5,604.1 ms` | `435.6 ms` | `1,682.5 ms` | `2,112.1 ms` | `29.5 MB` | `10.9 / 11.3 MiB` | `198 / 286 MiB` | `51 MiB` |
| `replace-over-100k-populated-db` | `5,506 B` | — | — | — | `960.9 ms` | — | — | — | — | `10.9 / 10.0 MiB` | `213 / 286 MiB` | `67 MiB` |
| `legacy-v2-120k-ep-120k-prog` | `27.1 MB` | `59.1 ms` | `595.8 ms` | `643.4 ms` | `4,087.5 ms` | `355.0 ms` | `1,011.2 ms` | *(blocked)* | `0 B` | `13.1 / 13.6 MiB` | `205 / 308 MiB` | `57 MiB` |
| `near-50mib-v3` (6k movies) | `47.9 MB` | `155.6 ms` | `507.2 ms` | `161.2 ms` | `1,716.9 ms` | `138.0 ms` | `298.6 ms` | `557.9 ms` | `48.5 MB` | `47.7 / 48.4 MiB` | `269 / 413 MiB` | `78 MiB` |

*(Temporary file-publication storage overhead equals the exported byte size (`29.5 MB` for 100k, `48.5 MB` for near-50MiB) and is removed atomically upon `rename(2)` or unlinked on error/cancel.)*

### 13.3 M1.3 `460 MiB` Peak RSS Investigation & Remediation

- **Root causes identified:**
  1. Baseline x86_64 iOS Simulator host process RSS is `~175 MiB` (while true `phys_footprint` starts at `29 MiB`).
  2. In M1.3 `BackupCodec.importBackup`, the raw input `Data` buffer (`23–50 MiB`) remained alive through both `decode` and `validateImport`, while `BackupWireDocument` and validator hash maps (`episodeByRef`, `episodePositionsBySeason`, intermediate arrays) remained alive during sorting and `CountingByteSink` measurement.
  3. M1.3's `BackupCorpusAndBoundaryTests` also accumulated `bytes-at-limit` (`52.4 MiB`), `progress-at-limit` (`23.4 MiB` + `30.3 MiB`), and `legacy-v2-150k` (`34.0 MiB`) in the same process/scope (`ru_maxrss = 455 MiB` when run together).
- **M1.4 mitigations applied (without reducing any contract limit):**
  - Scoped `acquired` `Data` inside `BackupCodec.importBackup` to free raw bytes immediately after decode.
  - Applied `consuming` parameter ownership and explicit `removeAll(keepingCapacity: false)` on validator hash maps & intermediate arrays prior to sorting and byte measurement.
  - Added non-trusting `fileSize <= maxBytes` capacity reservation in `BackupInputReader.acquire(fileURL:)` to eliminate doubling reallocation copies.
  - Used flat `[Int64]` local-ID arrays in `PortableStoreSnapshotIO` (avoiding 500k-entry dictionaries during restore) and `Row.fetchCursor` streaming during live snapshot extraction.
- **Observed reduction:** Isolated operational 100k-episode full restore + live export now peaks at **`286 MiB` RSS / `51 MiB` `phys_footprint`** in Release (down `174 MiB` from M1.3's `460 MiB` process peak), and near-50 MiB full restore + live export holds `phys_footprint` at **`78 MiB`**. Physical ARM64 device memory profiling under real iOS Jetsam limits remains **PENDING**.

---

## 14. M1.3 Defensive Parser Compatibility Audit & M1.5 Differential Procedure

All documented defensive bounds in `BackupLimits.swift` remain intact (no indiscriminate removal, D-02 unchanged). Five deterministic differential vectors (each well under `50 MiB`) were constructed and verified in `BackupOperationalFixturesAndDifferentialTests.defensiveParserLimitDifferentialVectorsEmitAndVerifySwiftBehavior`:

| Vector | Size | SHA-256 | Defensive Bound Tested | Swift M1.4 Outcome | Suspected Android Gson Outcome (Pending M1.5 Verification) |
|---|---:|---|---|---|---|
| `diff-depth-65-unknown.json` | `757 B` | `f1c8ab91d625bdcd602f3f08f30d0161b0427b8f96a844496988fa38c248732e` | `maxNestingDepth = 64` (65-deep unknown array) | `MALFORMED_JSON / NESTING_DEPTH_EXCEEDED` | Likely `ACCEPTED` (unknown field ignored) |
| `diff-numeric-token-1025-exact.json` | `1,928 B` | `d8ea0ce5b0a312be1dc887d9edc41d693d43f3ed5622e3a5c7249322e377af2a` | `maxNumericTokenBytes = 1,024` (`9.000...0`, 1,025 bytes on `rating`) | `MALFORMED_JSON / NUMERIC_TOKEN_TOO_LONG` | Likely `ACCEPTED` (`BigDecimal` exact `9`) |
| `diff-unknown-key-8193.json` | `8,811 B` | `4745e83189030933e683584eec45aa5706b4c3527d0fc79fb4ea3edb6cbf12be` | `maxObjectKeyUTF16Units = 8,192` (8,193-char unknown key) | `MALFORMED_JSON / OBJECT_KEY_TOO_LONG` | Likely `ACCEPTED` (unknown key ignored) |
| `diff-unknown-keys-4097.json` | `40,473 B` | `551f98e4d94c925ac3e516b7143e9d034605ec96d9f6ce4a1eae2528d772764c` | `maxUnknownKeysPerObject = 4,096` (4,097 unknown keys) | `MALFORMED_JSON / TOO_MANY_UNKNOWN_KEYS` | Likely `ACCEPTED` (unknown keys ignored) |
| `diff-unknown-values-1000001.json` | `2,000,631 B` | `9f8850fd1ec762422819035d3328fc829a408d1eee47de2539ce2f19463a10d0` | `maxSkippedUnknownValues = 1,000,000` (1,000,001 `0`s in unknown array) | `MALFORMED_JSON / TOKEN_COMPLEXITY_EXCEEDED` | Likely `ACCEPTED` (unknown array ignored) |

**M1.5 Android verification procedure (Windows WHPX host, pinned Android `f204d8ec`):**
1. Emit the 5 vectors deterministically using `TEST_RUNNER_BINGEE_DIFF_VECTORS_DIR=<dir> xcodebuild test ... -only-testing:BingeeTests/BackupOperationalFixturesAndDifferentialTests/defensiveParserLimitDifferentialVectorsEmitAndVerifySwiftBehavior\(\)` and verify SHA-256 hashes match the table above.
2. Execute `ios-bootstrap-v2/backup/reference/harness/CorpusProbe.java` (JDK 21, `-Xmx1g`, compiled pinned `f204d8ec` classes + Gson 2.13.1 + Kotlin stdlib 2.3.21) against `<dir>`.
3. Record observed Android outcomes for all 5 vectors and present any confirmed compatibility narrowing to the owner for explicit D-02 disposition (keep as approved hardening vs relax specific unknown-field bounds). Unresolved divergences remain explicitly **PENDING** owner approval.

---

## 15. Native Build, Test & Hygiene Evidence

### 15.1 Clean Native Builds (`generic/platform=iOS Simulator`, `CODE_SIGNING_ALLOWED=NO`)

| Scheme | Config | Exit | Swift Warnings | Other Warnings | Result |
|---|---|---:|---:|---|---|
| `Bingee` | Debug | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| `BingeeWidgets` | Debug | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| `Bingee` | Release | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| `BingeeWidgets` | Release | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |

### 15.2 Complete `BingeeTests` Regression Run (`iPhone 17`, `iOS 26.5` `23F77`, `-parallel-testing-enabled NO`)

- Command: `xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -parallel-testing-enabled NO -only-testing:BingeeTests`
- Exit code: `0` (**TEST SUCCEEDED**)
- `xcresulttool summary`: **`77/77` declarations passed (`248` individual executions including `8` parameterized tests = `179` runs, `0` failed, `0` skipped, `0` expected failures, total `260.610 s`)**.
- Suite breakdown (`14/14` suites passed):
  - `BingeeBootstrapTests`: `5/5` (`0.260 s`)
  - `PortableDomainTests`: `9/9` (`0.035 s`)
  - `PortableTimeTests`: `9/9` (`0.161 s`)
  - `PersistenceTests`: `3/3` (`1.025 s`, `82` SQL cases)
  - `PersistenceTransactionTests`: `5/5` (`0.344 s`)
  - `PortableRecordTests`: `5/5` (`0.591 s`)
  - `StrictJSONAndNumericTests`: `7/7` (`0.083 s`)
  - `BackupWireAndGraphValidationTests`: `6/6` (`0.043 s`)
  - `BackupExportAndEligibilityTests`: `6/6` (`22.907 s`)
  - `BackupCorpusAndBoundaryTests`: `3/3` (`101.996 s`)
  - `BackupOperationalRestoreTests`: `6/6` (`0.523 s`)
  - `BackupFaultInjectionAndRecoveryTests`: `7/7` (`1.274 s`, `11` fault stages)
  - `BackupConcurrencyAndLiveExportTests`: `2/2` (`0.297 s`)
  - `BackupOperationalFixturesAndDifferentialTests`: `4/4` (`131.061 s`)
- **UI tests (`BingeeUITests`):** Not re-run because M1.4 makes zero changes to SwiftUI views, `AppContainer`, `BingeeApp`, `RootTabView`, or `BingeeWidgets`.
- **Development-phase failures fixed prior to final pass (disclosed accurately):**
  1. `AppDatabase.swift`: `Darwin.flock` resolved to `struct flock`; replaced with atomic Darwin `O_CREAT | O_RDWR | O_CLOEXEC | O_EXLOCK | O_NONBLOCK` (backed by identical kernel BSD `flock`).
  2. `BackupRestoreService.swift`: Initial run failed `cancellationSemanticsBeforeAdmissionMidTransactionAndAfterCommit` (`1/19`) because `wasCancelledAfterCommit` was evaluated before `postCommitHandler` awaited; moved `BackupRestoreCommitSummary` construction after `postCommitHandler` finishes so post-commit cancellation is reported accurately.
  3. Test files: un-nested `#require` macros and hoisted throwing GRDB calls out of `#expect(try ...)` arguments; updated test env var prefix from `SIMCTL_CHILD_` to `TEST_RUNNER_` and added `()` suffix on Swift Testing function filters.

### 15.3 Additional Integrity & Hygiene Checks

- `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` → Exit `0` (`Verified 77 packaged files.`).
- `git -c core.autocrlf=false diff --check` → Exit `0`.
- Static SwiftData & unsafe-concurrency audit (`import SwiftData|ModelContainer|PersistedMediaItem|io.github.cydoniancitizen|@unchecked|nonisolated(unsafe)|@preconcurrency`) → `0` matches.
- Real OS `SIGKILL` recovery script (`run_sigkill_recovery_test.py`) → Exit `0` (`seed`, `verify-active-owner`, `kill -9` PID `22746`, `verify-after-sigkill` all passed).

---

## 16. Remaining Limitations, Deferred Responsibilities & M1.5 Readiness

- **Closed in M1.4:** `M1.08` (immutable plan, localized EN/IT preview, confirmation safety, cancellation, stale-plan fencing, atomic GRDB restore), `M1.09` (R-05 16-table cleanup, R-08 `O_EXLOCK` + odd/even generation & real `SIGKILL` recovery, R-07/R-11 alias-safe release events, D-02 durable import-only retention), `M1.10` (single-snapshot live GRDB v3 export, dynamic eligibility, atomic file publication), and persistence-level portions of `M1.11` (12-stage fault-injection matrix, concurrency/observation suite, Android reference restore & GRDB re-export verified with `compare.py`).
- **Explicitly deferred / PENDING:**
  - **M1.5 (`M1.11` cross-platform comparator closure, `M1.12`, formal `CONF-A`–`CONF-F`):** Executing operational Swift v3 exports through real pinned Android `1.3.1` (`f204d8ec`) Room receiving paths (`CONF-B`, `CONF-C`, `CONF-D`) via macOS Xcode ↔ Windows WHPX Android handoff (D-04), plus running `CorpusProbe.java` on the 5 defensive parser differential vectors for owner disposition.
  - **Hardware / OS matrix:** ARM64 macOS / Xcode `27.2` verification (D-01), physical-device Jetsam memory profiling for 50 MiB / 100k–500k workloads, and actual runtime execution on older **iOS 17 / iOS 18** simulators/devices.
  - **Later milestones (M2–M8):** Product tracking engine & conditional Undo (`M2`), SwiftUI backup screens / Files document picker / share sheet (`M3`), TMDB networking & `media_details` (`M4`), History & Statistics (`M5`), Calendar refresh & `UserNotifications` post-commit adapter (`M6`), TV Time ZIP import & WidgetKit (`M7`).
- **Readiness Verdict:** **M1.4 COMPLETE (`M1.08`, `M1.09`, `M1.10`, and persistence-level `M1.11` verified).** Ready for independent review and **M1.5 Cross-Platform Conformance (`CONF-A`–`CONF-F`)**.
