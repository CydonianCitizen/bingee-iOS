# M2.2 — Episode and Season Tracking, Coverage, Completion and Date Editing

**Date:** 2026-12-14  
**Scope:** `M2.04` (Episode & season tracking, specials, bulk mark/unmark, mark-previous), `M2.05` (Regular season coverage, explicit known-empty evidence `R-07`, derived tracking shelf status, abandonment/resume, historical completion separation & reconciliation, manual completion date), `M2.06` (Exact compare-and-update episode watched-date editing with DST and nanosecond semantics `R-12`), and the reusable `R-13` conditional Undo boundary (`DOMAIN-CONTINUE-001`) on the existing Swift 6 + GRDB `7.12.0` offline SQLite persistence layer.  
**Authorization:** Owner authorized continued M2 development on Intel macOS (`x86_64` / Xcode `26.5`), implementing `M2.04`–`M2.06` only without reopening M1 remediation or executing postponed ARM64 verification. Verified M1 source manifest (`docs/run-reports/M1_REMEDIATION_R5-evidence/source.sha256`, SHA-256 `0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b`) and all sealed M1 evidence remain untouched.

---

## 1. Implemented Operations & Files

**Git baseline:** Branch `main`, `HEAD = 328a865c66fc60e612f17e5eaee7b1633c997606` (uncommitted working tree carrying verified M1 R0–R5 baseline, M2.1, and M2.2 changes).  
**Schema migrations:** Unchanged (`v0_foundation_bootstrap` → `v1_portable_persistence` → `v2_media_integrity` → `v3_release_event_indexes`). No new migration was required; all existing `CHECK`, `UNIQUE`, FK, `v2_media_integrity`, and `v3_release_event_indexes` invariants remain intact.

| File | Role | SHA-256 |
|---|---|---|
| [PersonalTrackingModels.swift](../../Bingee/Domain/Values/PersonalTrackingModels.swift) | Extended `PersonalTrackingError` with typed M2.2 validation/CAS/domain cases (`seasonNotFound`, `episodeNotFound`, `episodeNotWatched`, `futureEpisodeNotTrackable`, `watchedDateBeforeAirDate`, `unresolvableEpisodeLocalDate`, `staleEpisodeWatchedInstant`, `seriesCompletionNotFound`, `libraryMembershipRequired`) and `SeriesCompletionDateSelection`. | `10e8a20f821e9e7466f5a89d96bf89b2c379b1317b82f011bb2af0c3cf075a67` |
| [SeriesProgressModels.swift](../../Bingee/Domain/Values/SeriesProgressModels.swift) | Pure domain policies and projections: `EpisodeTrackabilityPolicy`, `SeasonCoverageStatus`, `SeasonProgressInput`, `SeasonProgressSummary`, `SeriesTrackingStatus`, `SeriesProgressEvaluation`, `SeriesProgressPolicy`, `EpisodeProgressEntry`, `SeasonProgressSnapshot`, `SeriesProgressSnapshot`, `BulkEpisodeMarkResult`, `EpisodeMarkUndoToken`, `EpisodeMarkResult`, `EpisodeUndoRejectionReason`, `EpisodeUndoOutcome`. | `fafd282929627547c39efa5001866c3c0106f15b23e13f7aafffa13e5b26c2b8` |
| [EpisodeWatchedDatePolicy.swift](../../Bingee/Domain/Values/EpisodeWatchedDatePolicy.swift) | Pure integer-second, nanosecond-exact, DST-aware civil-date validation and rebasing policy (`validate(targetDate:airDate:today:)`, `rebase(existingWatchedAt:to:in:)`) without `Foundation.Date` floating-point timestamp round trips. | `7feb3df1337dddc39237f1b64ac22fb333da1c116f2aa38f303bc6acbd56d40` |
| [AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift) | Added `CommittedWrite<Value>` and `writeConditionalDetailed(expecting:onEnqueued:_:)` so transactional writes atomically return post-commit `(generation, revision)` alongside conditional revision bumping. Existing `write` and `writeConditional` semantics are unchanged. | `9d749f2b15e157ba9cbbc9eaecffff138e8de567f9f5f548054a86c65edf0c2f` |
| [PersonalTrackingStore.swift](../../Bingee/Data/Persistence/PersonalTrackingStore.swift) | Exposed internal store helpers (`database`, `clock`, `timeZone`, `tmdbExternalID`, `resolveToday`, `resolveMediaID`, `fetchMembership`) for extension sharing without introducing a parallel tracking repository. | `ffaa3eadcb1184ca6c63c7a156fe8c2170a6f2eecb6b16f18b21181cc10c1579` |
| [PersonalTrackingStore+SeriesTracking.swift](../../Bingee/Data/Persistence/PersonalTrackingStore+SeriesTracking.swift) | Transactional GRDB/SQLite implementation of `M2.04`, `M2.05`, `M2.06`, and the reusable `R-13` conditional Undo boundary on `PersonalTrackingStore`. | `88288bd9ca5b4ad7e437109920cbe3877e83b2f1b30ded0c5df987a2c6ff3943` |
| [PersonalTrackingM22Tests.swift](../../BingeeTests/Persistence/PersonalTrackingM22Tests.swift) | 12 deterministic real-SQLite and pure-domain regression tests covering `M2.04`–`M2.06`, DST/nanoseconds, conditional Undo interleavings, rollback, committed observations, D-02 Option A retention, and canonical v3 round-trip. | `e0f880642d9ffe824b8abfb211a578f1c78d0ad6fd32eb5fa33fc7f2f959332f` |

### Implemented API Surface (`PersonalTrackingStore`)

- **M2.04 — Episode & Season Tracking:**
  - `markEpisodeWatched(reference:expecting:) -> EpisodeMarkResult`
  - `markEpisodeUnwatched(reference:expecting:) -> Bool`
  - `markSeasonWatched(reference:expecting:) -> BulkEpisodeMarkResult`
  - `markSeasonUnwatched(reference:expecting:) -> Int`
  - `markPreviousEpisodesWatched(before:expecting:) -> BulkEpisodeMarkResult`
  - `episodeViewing(for:) -> EpisodeViewing?` / `observeEpisodeViewing(for:) -> AsyncValueObservation<EpisodeViewing?>`
  - `seasonProgress(for:asOf:) -> SeasonProgressSnapshot?` / `observeSeasonProgress(for:asOf:) -> AsyncValueObservation<SeasonProgressSnapshot?>`
- **M2.05 — Coverage, Completion, Tracking Status, Abandonment & Resume:**
  - `seriesProgress(for:asOf:) -> SeriesProgressSnapshot?` / `observeSeriesProgress(for:asOf:) -> AsyncValueObservation<SeriesProgressSnapshot?>`
  - `seriesCompletion(for:) -> SeriesCompletion?` / `observeSeriesCompletion(for:) -> AsyncValueObservation<SeriesCompletion?>`
  - `setSeriesCompletionDate(_:for:expecting:) -> SeriesCompletion`
  - `clearSeriesCompletionDate(for:expecting:) -> SeriesCompletion?`
  - `abandonSeries(reference:expecting:) -> Bool`
  - `resumeSeries(reference:expecting:) -> Bool`
  - `isSeriesAbandoned(for:) -> Bool` / `observeIsSeriesAbandoned(for:) -> AsyncValueObservation<Bool>`
- **M2.06 — Exact Episode Watched-Date Editing:**
  - `editEpisodeWatchedDate(for:expectedWatchedAt:to:expecting:) -> EpisodeViewing`
- **R-13 Conditional Undo Boundary (`DOMAIN-CONTINUE-001`):**
  - `undoEpisodeMark(_:) -> EpisodeUndoOutcome`

---

## 2. Domain Requirement Traceability

| Requirement | Enforcement & Implementation | Verification Coverage |
|---|---|---|
| **DOMAIN-LIB-003** | Exact 5-level series tracking-status precedence in `SeriesProgressPolicy.evaluateSeries`: (1) outside library → `nil`; (2) abandonment override → `.abandoned`; (3) zero watched regular episodes → `.watchLater`; (4) sufficient coverage + `>= 1` trackable regular episode + all trackable regular episodes watched → `.watched`; (5) otherwise → `.watching`. `abandonSeries` requires library membership (`libraryMembershipRequired`), `resumeSeries` deletes only `abandoned_series` while preserving watched facts, ratings, favorites, metadata, and `series_completion`. | `specialsAndOutOfLibraryProgressCoverageStatusAndReconciliation`, `partialCoverageKnownEmptyVsUnverifiedEmptyZeroTrackableAndFutureDayTransitions`, `abandonedCompletedSeriesResumeHistoricalCompletionPreservationAndManualCompletionDates`, `pureSeriesCoverageCompletionAndTrackingPrecedenceMatrix` |
| **DOMAIN-PROGRESS-001** | Trackability requires `airDate == nil || airDate <= today`; future episodes cannot receive new watched rows (`futureEpisodeNotTrackable`); existing watched rows survive provider `airDate` edits; repeated marks preserve `watchedAt` with `didMutate = false` and `undoToken = nil`; `markSeasonWatched` and `markPreviousEpisodesWatched` use one sampled timestamp and only stored eligible rows; `markSeasonUnwatched` deletes all watched rows in the selected season including previously-watched future rows; `markPreviousEpisodesWatched` traverses strictly earlier regular `(seasonNumber, episodeNumber)` positions, excludes target and specials, and never invents missing episodes; specials (`seasonNumber == 0`) are independently trackable. | `individualEpisodeMarkUnmarkIdempotenceFutureBlockingAndProviderDateChanges`, `seasonBulkMarkAndUnmarkWithMixedWatchedUnwatchedAndFutureEpisodes`, `markPreviousAcrossMultipleSeasonsExcludesTargetSpecialsFutureAndMissingEpisodes`, `specialsAndOutOfLibraryProgressCoverageStatusAndReconciliation` |
| **DOMAIN-PROGRESS-002 / R-07** | `SeasonCoverageStatus` distinguishes `.unknown` (including `declaredCount == 0` with `isKnownEmpty == false`), `.partial` (`stored != declared` or missing declared count), `.complete`, and `.knownEmpty` (`declaredCount == 0 && isKnownEmpty && stored == 0`). Full coverage requires `>= 1` known regular season and every known regular season complete; Season 0 never blocks or establishes regular completion. Future rows count toward `storedEpisodeCount` for coverage but are excluded from `trackableEpisodeCount`. Explicit regular progress mutations reconcile `series_completion` atomically via `SeriesProgressPolicy`; specials, reads, passage of time, metadata edits, abandonment/resume, and episode date edits never create or delete `series_completion`. | `partialCoverageKnownEmptyVsUnverifiedEmptyZeroTrackableAndFutureDayTransitions`, `specialsAndOutOfLibraryProgressCoverageStatusAndReconciliation`, `abandonedCompletedSeriesResumeHistoricalCompletionPreservationAndManualCompletionDates`, `pureSeriesCoverageCompletionAndTrackingPrecedenceMatrix` |
| **DOMAIN-PROGRESS-003** | `setSeriesCompletionDate` requires an existing `series_completion` row (`seriesCompletionNotFound`, never invents one), preserves `completedAt`, and validates against series `releaseDate` and local `today`. `clearSeriesCompletionDate` clears only `watched_day` while preserving `completedAt`. | `abandonedCompletedSeriesResumeHistoricalCompletionPreservationAndManualCompletionDates` |
| **DOMAIN-PROGRESS-004 / R-12** | `editEpisodeWatchedDate` requires an existing `episode_viewing` row and exact `expectedWatchedAt`, validates `airDate <= targetDate <= today`, delegates rebasing to pure `EpisodeWatchedDatePolicy.rebase`, executes SQL compare-and-update inside the write transaction (`WHERE episode_id = ? AND watched_s = ? AND watched_ns = ?`), preserves generation/revision fencing, and never touches `series_completion`. | `episodeDateRebasingPureDSTGapOverlapOffsetsSkippedDayAndNanoseconds`, `episodeDateEditingCompareAndUpdateStaleExpectedCompetingEditorsAndCompletionIndependence` |
| **DOMAIN-CONTINUE-001 / R-13** | `markEpisodeWatched` issues an `EpisodeMarkUndoToken` ONLY when `didInsert == true`, bound to qualified `EpisodeReference`, exact `watchedAt`, post-commit `restoreGeneration`, and post-commit `mutationRevision`. `undoEpisodeMark` atomically verifies generation, revision, episode identity, and exact `watchedAt` inside one write transaction, rejects stale Undo without mutating rows or revision, and reconciles `series_completion` consistently for regular episodes. | `conditionalUndoMarkEditUndoMarkRestoreUndoExistingProgressAndCompletionReconciliation`, `transactionRollbackAndCommittedObservationsAcrossEpisodeSeasonSeries` |
| **D-02 Option A / BACKUP-004** | Protected `retained_media` (`METADATA_ONLY`, `POSITIVE_SERIES_RUNTIME`) survives all M2.04–M2.06 and Undo mutations; episode/completion/abandonment facts export via canonical v3, restore via `BackupRestoreService`, re-export byte-identically, and match under independent `compare.py`. | `canonicalBackupExportRestoreRoundTripOfM22PersonalFactsAndRetainedMedia` |

---

## 3. Coverage & Completion Policy

- **Per-season coverage (`SeasonCoverageStatus`):**
  - `.knownEmpty`: `declaredEpisodeCount == 0 && isKnownEmpty == true && storedEpisodeCount == 0` (`isComplete == true`).
  - `.complete`: `declaredEpisodeCount > 0 && storedEpisodeCount == Int(declaredEpisodeCount)` (`isComplete == true`).
  - `.partial`: `storedEpisodeCount > 0` and either `declaredEpisodeCount == nil` or `storedEpisodeCount != Int(declaredEpisodeCount)` (`isComplete == false`).
  - `.unknown`: `storedEpisodeCount == 0` without explicit known-empty evidence, including `declaredEpisodeCount == 0, isKnownEmpty == false` (`isComplete == false`).
- **Series coverage & completion (`SeriesProgressPolicy.evaluateSeries`):**
  - Regular seasons (`seasonNumber > 0`) are evaluated separately from Season 0 specials.
  - `hasSufficientCoverage` requires `!regularSeasons.isEmpty && regularSeasons.allSatisfy(\.hasCompleteCoverage)`.
  - Future episodes (`airDate > today`) count toward `storedRegularEpisodeCount` (and season coverage) while being excluded from `trackableRegularEpisodeCount`.
  - Previously-watched future-dated regular episodes are counted in `watchedRegularEpisodeCount` and `watchedFutureRegularEpisodeCount`, while excluded from `watchedTrackableRegularEpisodeCount`:
    - They prevent a series from falsely falling back to `.watchLater` (`watchedRegularEpisodeCount > 0`), and
    - They **never** falsely satisfy completion when an aired/undated regular episode remains unwatched (`watchedTrackableRegularEpisodeCount == trackableRegularEpisodeCount` is required alongside `trackableRegularEpisodeCount > 0` and `hasSufficientCoverage`).
  - Derived tracking status strictly follows the 5-step precedence: out of library (`nil`) → abandoned (`.abandoned`) → zero watched regular episodes (`.watchLater`) → derived complete (`.watched`) → otherwise (`.watching`).

---

## 4. Historical Completion Preservation

- `SeriesProgressEvaluation` exposes `isDerivedComplete` and `historicalCompletion: SeriesCompletion?` as independent fields.
- Read-only projections (`seriesProgress`, `observeSeriesProgress`), passage of time (local civil day crossing a future episode's `airDate`), metadata updates (new regular seasons/episodes, coverage upgrades, `airDate` edits), library add/remove, abandonment/resume, ratings/favorites, special-episode operations, and episode watched-date edits **never** create, modify, or erase `series_completion`.
- `reconcileSeriesCompletion` runs **only** inside mutating explicit regular-episode progress transactions (`markEpisodeWatched`, `markEpisodeUnwatched`, `markSeasonWatched`, `markSeasonUnwatched`, `markPreviousEpisodesWatched`, `undoEpisodeMark` on regular seasons):
  - When derived completion holds: preserves any existing `series_completion` (`completedAt` and manual `watchedDate`) unchanged, or inserts `(completedAt: sampledOperationTimestamp, watchedDate: nil)` when absent.
  - When derived completion no longer holds after an explicit regular progress mutation: deletes `series_completion`.
- Manual completion date editing (`setSeriesCompletionDate`) requires an existing `series_completion` record (`seriesCompletionNotFound` if absent), validates against known `releaseDate` and local `today`, and preserves exact `completedAt`.

---

## 5. DST & Nanosecond Semantics (`EpisodeWatchedDatePolicy`)

- Authoritative timestamps remain `(epochSeconds: Int64, nanoseconds: Int32)` throughout; `Foundation.Date` is never used to store or round-trip sub-second nanoseconds.
- `TimeZone.secondsFromGMT(for:)` is queried only at exact integer epoch seconds (bounded within `±2^53` exact IEEE-754 integer-second range) and `existingWatchedAt.nanoseconds` (`0...999_999_999`) is carried verbatim onto the rebased instant.
- **Unambiguous local wall time:** resolves the unique UTC `epochSeconds` satisfying `u + offset(u) == targetLocalSeconds`.
- **DST autumn overlap:** finds all exact UTC occurrences in the ±19-hour bracket sorted chronologically; preserves `originalOffset` when valid on `targetDate`, otherwise selects the earlier occurrence (verified for both EDT `-04:00` and EST `-05:00` in `America/New_York` `2026-11-01`, plus invalid-prior-offset fallback to earlier `+14:00` in `Pacific/Apia` `2012-04-01`).
- **DST spring gap:** locates the exact transition second via integer binary search, shifts forward by `gapDuration = offsetAfter - offsetBefore`, and accepts **only** if the shifted civil day remains `targetDate` (verified for 1-hour `America/New_York` `2026-03-08` and 30-minute `Australia/Lord_Howe` `2026-10-04`).
- **Skipped civil days & midnight-crossing gaps:** rejects entirely skipped civil days (`Pacific/Apia` `2011-12-30`) and partial-day gaps pushing past midnight (`America/Godthab` `2025-03-29` `23:30` → `2025-03-30` `00:30`) with `PersonalTrackingError.unresolvableEpisodeLocalDate` without modifying persisted state.

---

## 6. Conditional Undo Contract (`R-13`)

- `markEpisodeWatched` issues `EpisodeMarkUndoToken(episode:watchedAt:restoreGeneration:mutationRevision:)` strictly when a new `episode_viewing` row was inserted (`didInsert == true`). Repeat marks on already-watched episodes return `didInsert == false`, `undoToken == nil`, and do not bump `restore_state.revision`.
- `undoEpisodeMark(_:)` executes inside a single `AppDatabase.writeConditional` transaction:
  1. Recovers any abandoned odd restore generation (or throws `PersistenceError.restoreActive` if a live restore holds ownership).
  2. Verifies `restore_state.generation == token.restoreGeneration` (rejects with `.staleRestoreGeneration` after both successful and failed/rolled-back restores).
  3. Verifies `restore_state.revision == token.mutationRevision` (rejects with `.staleMutationRevision` after any intervening edit, mark, unmark, rating, membership change, or prior Undo).
  4. Resolves the qualified TMDB episode and verifies the persisted viewing row exists with exact `(watched_s, watched_ns) == token.watchedAt`.
  5. Deletes via compare-and-delete (`DELETE FROM episode_viewing WHERE episode_id = ? AND watched_s = ? AND watched_ns = ?`), reconciles `series_completion` for regular episodes, and advances `restore_state.revision` atomically.
- Every rejection returns `EpisodeUndoOutcome.rejected(reason)` with `didMutate == false`, preserving all committed data and leaving `restore_state.revision` unchanged.

---

## 7. Transaction & Observation Guarantees

- Every M2.04–M2.06 mutation executes inside a single GRDB write transaction via `AppDatabase.writeConditional` / `writeConditionalDetailed`, enforcing in-transaction `WriteFence` checks (`generation`, `revision`, `language`) and advancing `restore_state.revision` only when `didMutate == true`.
- Mid-transaction failures (including injected SQLite triggers aborting `series_completion` insert/delete) roll back all `episode_viewing`, `series_completion`, and `restore_state.revision` changes atomically.
- All observers (`observeEpisodeViewing`, `observeSeasonProgress`, `observeSeriesProgress`, `observeSeriesCompletion`, `observeIsSeriesAbandoned`) use `AppDatabase.observeDistinct` (`ValueObservation.tracking(fetch).removeDuplicates()`), track `seasons` / `episodes` / `episode_viewing` / `library_membership` / `abandoned_series` / `series_completion` cleanly across aliases, emit only committed snapshots, and never emit rolled-back writes.

---

## 8. Verification Results & Limitations

### Host Environment

- **Host:** macOS `26.7.3` (`25G342`), `x86_64` (Intel Mac)
- **Toolchain:** Xcode `26.5` (`17F42`), Apple Swift `6.3.2` (`-swift-version 6`), GRDB `7.12.0` (`92a554cd0d5e8d67cb18993c6054e73fe42c066c`), SQLite `3.51.0`
- **Simulator:** `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`, iOS `26.5` `23F77`)
- **Test environment:** `TZ=UTC`, `LC_ALL=en_US.UTF-8`, `-testLanguage en -testRegion US`

### Executed Verification Commands & Outcomes

| Check | Command | Result |
|---|---|---|
| Immutable bootstrap (77 files) | `python3 -B ios-bootstrap-v2/docs/run-reports/verify-package.py` | **PASS** — `Verified 77 packaged files.` |
| Genuine Android v3 reference seals | `(cd ios-bootstrap-v2/backup/reference && tr -d '\r' < SHA256SUMS \| shasum -a 256 -c -)` | **PASS** — `8/8 OK` |
| Sealed M1 evidence & conformance manifests | `shasum -a 256` on `M1_REMEDIATION_R5-evidence/source.sha256` (`0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b`), `M1_REMEDIATION_R5-evidence/SHA256SUMS` (`77/77`), `M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SHA256SUMS` (`105/105`), and `conformance-runs/M1/{final-remediation,ios-to-android,final-verification}/SHA256SUMS` | **PASS** — `0` mismatches; all sealed M1 artifacts preserved untouched |
| Focused M2.2 suite (Debug) | `TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_M22_COMPARE_EXPORT_DIR=/private/tmp/bingee-m22-verify/compare-debug xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath /private/tmp/bingee-m22-verify/dd-debug -parallel-testing-enabled NO -testLanguage en -testRegion US -only-testing:BingeeTests/PersonalTrackingM22Tests` | **PASS** — `12/12` passed (`1.102s`), `0` failed, `0` Swift warnings |
| Focused M2.2 + affected persistence/backup/recovery suites (optimized Release) | `TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_M22_COMPARE_EXPORT_DIR=/private/tmp/bingee-m22-verify/compare-release xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Release ENABLE_TESTABILITY=YES -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath /private/tmp/bingee-m22-verify/dd-release -parallel-testing-enabled NO -testLanguage en -testRegion US -only-testing:BingeeTests/{PersonalTrackingM22Tests,PersonalTrackingM21Tests,PersistenceTests,PersistenceTransactionTests,PortableRecordTests,MediaIntegrityR2Tests,ReleaseEventIndexR3Tests,RestoreRecoveryR2Tests,BackupOperationalRestoreTests,BackupFaultInjectionAndRecoveryTests,BackupExportAndEligibilityTests}` | **PASS** — `66/66` tests across `11` suites passed (`12.580s`), `0` failed, `0` Swift warnings, `0` SQLite teardown diagnostics |
| Clean Debug builds (`Bingee`, `BingeeWidgets`) | `xcodebuild clean build -project Bingee.xcodeproj -scheme {Bingee,BingeeWidgets} -configuration Debug -destination 'generic/platform=iOS Simulator'` | **PASS** — `BUILD SUCCEEDED`, `0` Swift warnings |
| Clean Release builds (`Bingee`, `BingeeWidgets`) | `xcodebuild clean build -project Bingee.xcodeproj -scheme {Bingee,BingeeWidgets} -configuration Release -destination 'generic/platform=iOS Simulator'` | **PASS** — `BUILD SUCCEEDED`, `0` Swift warnings |
| Complete Debug regression suite (`BingeeTests` + `BingeeUITests`) | `TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_M21_COMPARE_EXPORT_DIR=/private/tmp/bingee-m22-verify/compare-final TEST_RUNNER_BINGEE_M22_COMPARE_EXPORT_DIR=/private/tmp/bingee-m22-verify/compare-final xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath /private/tmp/bingee-m22-verify/dd-debug -resultBundlePath /private/tmp/bingee-m22-verify/full-debug.xcresult -parallel-testing-enabled NO -testLanguage en -testRegion US` | **PASS** — `146/146` test declarations (`327` individual executions: `144` Swift Testing tests across `27` suites + `2` XCTest UI tests), `0` failed, `0` skipped, `0` SQLite teardown `vnode unlinked` / `invalidated open` diagnostics |
| Independent `compare.py` (M2.2 & M2.1 round-trips) | `python3 -B ios-bootstrap-v2/backup/expected/compare.py .../m22-origin-v3.json .../m22-restored-v3.json` (and `m21-*`) | **PASS** — `Portable facts match.` M2.2: `4,966` bytes, identical SHA-256 `0e9761e8730e2123568f98fe20d450a3284524aeb6324a27e91d8dd2e6467933` (both Debug & Release); M2.1: `3,351` bytes, identical SHA-256 `b3ae34c0589b409064eb18775a36985041c9b510c4f99d0549ef64cb96557ee9` |

### Limitations & Deferred Scope

- **Postponed platform & M1 closure items:** D-01.5 ARM64 macOS / Xcode `27.2` / Swift `6.4.2` / iOS `27.2` verification, `M16-F07` owner disposition, explicit M1 closure approval, older-OS iOS `17`/`18` runtime execution, physical-device memory profiling, and Android Room 10 / `CONF-G` / `CONF-H` cross-platform verification remain **PENDING** and were intentionally not executed in this increment.
- **Out-of-scope M2 work (`M2.07+`):** Continue Watching full projection and atomic mark-next integration (`M2.08`), full collection filtering/sorting projections (`M2.07`), offline essential Details projection (`DOMAIN-METADATA-002` / `R-02`), SwiftUI views, and TMDB networking were intentionally excluded from this increment.
