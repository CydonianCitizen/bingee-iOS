# M2.3 — Collection Projections and Continue Watching

**Date:** 2026-12-14  
**Scope:** `M2.07` (Coherent offline collection projections, filtering, sorting, bounded dashboard previews, and six persisted portable display modes) and `M2.08` (Continue Watching projection with exact `R-01` ordering, deterministic civil-day refresh boundary, and atomic mark-next integrated with the existing `M2.2` / `R-13` conditional Undo boundary) on Swift 6 + GRDB `7.12.0`.  
**Authorization:** Owner authorized continued M2 development on Intel macOS (`x86_64` / Xcode `26.5`), implementing `M2.07` and `M2.08` only without reopening M1 remediation or executing postponed ARM64 verification. Verified M1 source manifest (`docs/run-reports/M1_REMEDIATION_R5-evidence/source.sha256`, SHA-256 `0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b`), all sealed M1 evidence, approved owner decisions, Android production code, portable format, and all 77 immutable bootstrap files remain untouched.

---

## 1. Implemented Files & Interfaces

**Git baseline:** Branch `main`, `HEAD = 328a865c66fc60e612f17e5eaee7b1633c997606` (uncommitted working tree carrying verified M1 R0–R5 baseline, M2.1, M2.2, and M2.3 changes).  
**Schema migrations:** Unchanged (`v0_foundation_bootstrap` → `v1_portable_persistence` → `v2_media_integrity` → `v3_release_event_indexes`). No new migration was required; all queries operate on existing primary and unique indexes.

| File | Role | SHA-256 |
|---|---|---|
| [CollectionProjectionModels.swift](../../Bingee/Domain/Values/CollectionProjectionModels.swift) | Pure domain models and policies independent of SwiftUI/GRDB: `CollectionKind`, `LibraryTrackingStatus`, `CollectionMediaFilter`, `CollectionSortOrder`, `CollectionFilter`, `ProgressFraction`, `CollectionItem`, `CollectionCounts`, `CollectionsDashboardPreview`, `CollectionsSnapshot`, `CollectionProjectionPolicy`, `ContinueWatchingEpisodeSummary`, `ContinueWatchingLastWatched`, `ContinueWatchingEntry`, `ContinueWatchingSnapshot`, `ContinueWatchingEpisodeCandidate`, `ContinueWatchingPolicy`, `ContinueWatchingMarkNextRejection`, `ContinueWatchingMarkNextOutcome`. | `017f4eb7b3d7ab3ac151de81ab62d5798711a48a100c62ecbaed5e9a14e2c74d` |
| [SeriesProgressModels.swift](../../Bingee/Domain/Values/SeriesProgressModels.swift) | Extracted `SeriesProgressPolicy.summarizeSeason(...)` and `SeriesProgressPolicy.evaluateSeries(seasonSummaries:isInLibrary:isAbandoned:historicalCompletion:)` so set-based SQL projections reuse the single authoritative M2.2 coverage/completion/tracking policy with zero duplication. | `7cc0a0844d02867397d817e3fb2a3aea979841d8865341528c23ab7815177b19` |
| [PortablePreferences.swift](../../Bingee/Domain/Values/PortablePreferences.swift) | Added `PortablePreferences.CollectionDisplayPreference` (6 existing slots), `DisplayModes` subscript / `updating(_:to:)`, and `PortablePreferences.updating(displayModes:)`. No new portable wire fields. | `1ecde57bc22145699154bf02d4d667f7f8a32927493a2ad8f94cfbe93acf05a7` |
| [AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift) | Added timer-free `ProjectionRefreshHub`, `RefreshableObservation<Element>` (synchronous GRDB cancellation on iterator deinit/cancel), and `observeRefreshable(refreshHub:shouldEmit:_:)` combining committed GRDB `ValueObservation` with deterministic civil-day/timezone invalidations. | `092df13901ccec2fc1449b2c55f0c8016722a936a9610c4b1a7232f3f02166e0` |
| [PersonalTrackingStore.swift](../../Bingee/Data/Persistence/PersonalTrackingStore.swift) | Added `refreshHub: ProjectionRefreshHub` and `refreshProjections()` invalidation boundary; exposed internal `decodePrimaryReference` and `decodeRating` helpers for extension reuse. | `31eb161c42b935cbd30f5a60bcbdd62e27c21740aa3a1fa046bc95a4d5b498d1` |
| [PersonalTrackingStore+SeriesTracking.swift](../../Bingee/Data/Persistence/PersonalTrackingStore+SeriesTracking.swift) | Exposed existing internal M2.2 helpers (`tmdbSeriesExternalID`, `fetchEpisodeViewing`, `fetchSeriesCompletion`, `fetchIsAbandoned`, `decodeSeasonCoverage`, `reconcileSeriesCompletion`) for direct reuse by M2.3 projections and atomic mark-next. | `ff8c63126b74185d92b3fc25a8589c7e3e6552d44ae73c816c263868e9e796db` |
| [PersonalTrackingStore+CollectionsAndContinueWatching.swift](../../Bingee/Data/Persistence/PersonalTrackingStore+CollectionsAndContinueWatching.swift) | Set-based SQLite projection queries, refreshable observations, six portable display-mode preference operations, Continue Watching projection, and atomic mark-next integrated with `EpisodeMarkUndoToken` / `undoEpisodeMark`. | `10122a6cc598a2d4ba3440ccb622af3178f3c8bfe5e8d72869bf3d120cfa4e40` |
| [CollectionsAndContinueWatchingM23Tests.swift](../../BingeeTests/Persistence/CollectionsAndContinueWatchingM23Tests.swift) | 9 real-SQLite and deterministic-clock regression tests covering all M2.07/M2.08 rules, concurrency, stale actions, rollback, observations, CONF-G/H fixtures, large-library timings, `EXPLAIN QUERY PLAN`, and v1/v2/v3 round-trips. | `44cff4564a05bae552ec9c51431588d4f7bae627639d5bb2dd2effa1f10e21b9` |
| [m23-collections-continue-watching-v3.json](../../BingeeTests/Fixtures/M23/m23-collections-continue-watching-v3.json) | Deterministic canonical v3 backup fixture prepared for M2.10 `CONF-G`/`CONF-H` collection & Continue Watching verification. | `8a9c9203858535cef6861e67f045b6c6f0f53f732411021b19864459f4ccca3c` |
| [m23-collections-continue-watching-expected.json](../../BingeeTests/Fixtures/M23/m23-collections-continue-watching-expected.json) | Independent deterministic expected projection oracle (Day 1 + Day 2 midnight rollover with zero DB write). | `3199c8b1482d8f2ec5e8fc5f7901acace88c336ccc11a47eb2f72bcb68b48c74` |

### Implemented API Surface (`PersonalTrackingStore`)

- **M2.07 — Collection Projections & Dashboard Previews:**
  - `collectionsSnapshot(asOf:) -> CollectionsSnapshot`
  - `observeCollections(asOf:) -> RefreshableObservation<CollectionsSnapshot>`
  - `collectionItems(in:filter:asOf:) -> [CollectionItem]`
  - `observeCollectionItems(in:filter:asOf:) -> RefreshableObservation<[CollectionItem]>`
  - `collectionsDashboardPreview(limit:asOf:) -> CollectionsDashboardPreview` (default limit `7`)
  - `observeCollectionsDashboardPreview(limit:asOf:) -> RefreshableObservation<CollectionsDashboardPreview>`
  - `refreshProjections()` (deterministic timer-free civil-day/timezone invalidation boundary)
- **M2.07 — Persisted Portable Display Preferences:**
  - `portablePreferences() -> PortablePreferences` / `observePortablePreferences() -> AsyncValueObservation<PortablePreferences>`
  - `collectionDisplayModes() -> PortablePreferences.DisplayModes` / `observeCollectionDisplayModes() -> AsyncValueObservation<PortablePreferences.DisplayModes>`
  - `setCollectionDisplayMode(_:for:expecting:) -> PortablePreferences.DisplayModes`
- **M2.08 — Continue Watching & Atomic Mark-Next:**
  - `continueWatchingSnapshot(asOf:) -> ContinueWatchingSnapshot`
  - `observeContinueWatching(asOf:) -> RefreshableObservation<ContinueWatchingSnapshot>`
  - `markNextEpisodeWatched(for:requireExactRevision:expecting:) -> ContinueWatchingMarkNextOutcome`

---

## 2. Domain Requirement Traceability

| Requirement | Enforcement & Implementation | Verification Coverage |
|---|---|---|
| **DOMAIN-LIB-001 / 002** | Favorites are projected independently of library membership; co-membership across Favorites and any tracking collection (`watching`, `watchLater`, `watched`, `abandoned`) is preserved. Favorites default sort orders known `favorite.addedAt` newest first by exact `PortableInstant` (`R-01`), then unknown (`nil`), then root-locale case-folded title, exact Unicode scalar title, and qualified `MediaReference`. Text filter matches `title` and `originalTitle` case-insensitively with Unicode folding. All 4 sort modes (`.recentlyAddedDescending`, `.titleAscending`, `.ratingDescending`, `.progressDescending`) and 3 media filters (`.all`, `.moviesOnly`, `.seriesOnly`) stay independent of SwiftUI. Dashboard previews cap each collection at 7 items while reporting exact total counts. | `collectionMembershipCoMembershipOutOfLibraryFavoritesAbandonResumeAndSharedExternalIDs`, `filteringUnicodeSearchAllFourSortsMissingRatingsAndTimestampsAndDashboardPreviewLimit`, `deterministicConfGHFixturesAndImmutableParityProjectionMatchExpectedOracle` |
| **DOMAIN-LIB-003** | Only library members receive `LibraryTrackingStatus`; out-of-library titles have `trackingStatus == nil` and never enter tracking collections. Series status delegates directly to `SeriesProgressPolicy.evaluateSeries`: abandonment overrides all other states (excluding completed-but-abandoned series from `Watched` while preserving `series_completion` and Favorites), resume restores derived state, and historical `series_completion` never independently grants `Watched` membership. Movies derive `.watched` / `.watchLater` from membership + `movie_viewing`. Movie and series sharing the same TMDB external ID remain isolated. | `collectionMembershipCoMembershipOutOfLibraryFavoritesAbandonResumeAndSharedExternalIDs`, `partialCoverageKnownEmptyProgressFractionsAndCivilDayRolloverWithoutDatabaseWrite` |
| **DOMAIN-PROGRESS-001 / 002** | Reuses `EpisodeTrackabilityPolicy` and `SeriesProgressPolicy` (`SeasonCoverageStatus`, explicit `isKnownEmpty` `R-07`, future rows counted for coverage and excluded from trackable denominator). `ProgressFraction` returns exact `watchedTrackableRegular / trackableRegular` ONLY when `hasSufficientCoverage && trackableRegularEpisodeCount > 0` (`1/1` watched movie, `0/1` unwatched movie), and `nil` when coverage is partial/unknown, metadata is absent, or `trackableRegular == 0`. Civil-day rollover re-evaluates trackability, collection membership, fractions, and Continue Watching without mutating `series_completion` or `restore_state.revision`. | `partialCoverageKnownEmptyProgressFractionsAndCivilDayRolloverWithoutDatabaseWrite`, `filteringUnicodeSearchAllFourSortsMissingRatingsAndTimestampsAndDashboardPreviewLimit` |
| **DOMAIN-CONTINUE-001 / R-01 (D-03)** | Includes only library-member series with `trackingStatus == .watching`, `>= 1` watched trackable regular episode, and `>= 1` unwatched trackable regular episode. Excludes movies, abandoned, Watch Later, completed, caught-up partial series, Season 0 specials, and future episodes (`airDate > today`). Selects earliest unwatched regular episode by `(seasonNumber ASC, episodeNumber ASC)` (handling gaps and season boundaries) and latest watched regular episode by exact signed `(watched_s DESC, watched_ns DESC)` with highest `(seasonNumber DESC, episodeNumber DESC)` positional tie-break. Orders entries by `lastWatched.watchedAt` DESC (`R-01`), case-folded title ASC, exact title ASC, and `seriesReference` ASC. Verified against immutable `valid-v3-parity.json` / `parity-projection.json` (`series 1399`, `lastWatched = 112`, `next = 113`). | `continueWatchingGapsSeasonBoundariesSpecialsExactNanosecondsPositionalTiesAndExclusions`, `deterministicConfGHFixturesAndImmutableParityProjectionMatchExpectedOracle` |
| **DOMAIN-CONTINUE-001 / R-13 (D-03)** | `markNextEpisodeWatched` validates restore generation (and optional exact revision / `WriteFence`), re-evaluates Continue Watching eligibility and current next episode inside the write transaction, rejects stale targets/metadata/restores without silently marking another episode, atomically inserts `episode_viewing` and reconciles `series_completion`, and returns a standard `EpisodeMarkUndoToken` verified by existing `undoEpisodeMark(_:)`. | `atomicMarkNextConcurrencyStaleTargetsRestoreFencingConditionalUndoAndRollback` |
| **DOMAIN-PREF-001** | Reuses `PortablePreferences.DisplayModes` and SQLite `portable_preferences` for all six display modes (`watchedMovies`, `watchedTvSeries`, `watchLaterMovies`, `watchLaterTvSeries`, `favoritesMovies`, `favoritesTvSeries`; `LIST` / `GRID`), preserving unrelated preferences, skipping revision increments on no-op writes, surviving reopen and v3 export/restore, and honoring v1/v2 `LIST` defaults. Nothing stored in `UserDefaults`. | `collectionDisplayModesIndependentPersistenceObservationNoOpAndBackupRoundTrip` |

---

## 3. Collection & Ordering Semantics

- **Portable identity:** Every `CollectionItem` and `ContinueWatchingEntry` identifies its work by qualified `MediaReference` (`Identifiable.id == primaryReference` / `seriesReference`). Disposable SQLite `MediaLocalID` values are never exposed as portable identity or used as sort tie-breakers.
- **Progress fraction (`ProgressFraction`):**
  - **Movie:** `1/1` when `movieViewing != nil`, `0/1` otherwise.
  - **Series:** `watchedTrackableRegularEpisodeCount / trackableRegularEpisodeCount` strictly when `hasSufficientCoverage && trackableRegularEpisodeCount > 0`. Partial coverage, unverified empty seasons (`declaredCount == 0, isKnownEmpty == false`), missing season metadata, and all-future seasons (`trackableRegular == 0`) yield `nil`—never substituting `stored` or `declared` counts or fabricating `0%`/`100%`.
  - Comparisons use exact `Int64` cross-multiplication (`Int64(lhs.watched) * Int64(rhs.total)` vs `Int64(rhs.watched) * Int64(lhs.total)`); rational ties (e.g. `1/2` and `2/4`) fall through cleanly to deterministic title/identity tie-breakers, and unknown (`nil`) progress sorts last.
- **Deterministic sorting & ties:**
  - Common tie-breaker chain: root-locale Unicode case-folded title (`folding(options: .caseInsensitive, locale: nil)`) ASC → exact Unicode scalar `ExactText` title ASC → qualified `MediaReference` ASC.
  - `.recentlyAddedDescending`: `membership.addedAt` DESC for tracking collections; `favorite.addedAt` known newest first then `nil` for Favorites (`DOMAIN-LIB-002`), always using exact `(epochSeconds, nanoseconds)` (`R-01`).
  - `.titleAscending`: common tie-breaker chain.
  - `.ratingDescending`: `10...1` DESC, unrated (`nil`) last, then common tie-breaker chain.
  - `.progressDescending`: exact `ProgressFraction` DESC, unknown (`nil`) last, then common tie-breaker chain.
- **Dashboard previews:** `CollectionsDashboardPreview` caps every collection slice at `limit` (default `7`) in canonical default order while exposing complete `CollectionCounts` from the same coherent snapshot.

---

## 4. Portable Display Preferences

- All six collection display modes (`watchedMovies`, `watchedTvSeries`, `watchLaterMovies`, `watchLaterTvSeries`, `favoritesMovies`, `favoritesTvSeries`) stay inside `portable_preferences` in SQLite via `PortableStore.preferences` / `PortableStore.setPreferences`.
- `setCollectionDisplayMode(_:for:expecting:)` runs inside `AppDatabase.writeConditional(expecting:)`:
  - Returns `(current.displayModes, didMutate: false)` when the requested mode already equals the stored value (no SQL `UPDATE`, no `restore_state.revision` increment).
  - Updates only the targeted slot while preserving `theme`, `language`, `hideEpisodeSpoilers`, the other 5 display modes, `notificationLeadDays`, `notifyMovieReleases`, `notifySeasonPremieres`, and `notifyEpisodeAirings`.
  - Rolls back atomically on SQLite failure without bumping `restore_state.revision`.
  - Verified across database reopen, `observeCollectionDisplayModes()`, canonical v3 backup export/restore round-trip, and v1/v2 `LIST` defaults (`valid-minimal.json`, `valid-v2-parity.json`).

---

## 5. Coherent Snapshot & Observation Design

- Every snapshot (`CollectionsSnapshot`, `CollectionsDashboardPreview`, `ContinueWatchingSnapshot`) is assembled inside a **single GRDB read transaction**, reading `restore_state (generation, revision)` alongside the media/progress rows so snapshots never combine incompatible generations or revisions.
- **Timer-free civil-day invalidation:** `ProjectionRefreshHub` + `RefreshableObservation<Element>` pair GRDB `ValueObservation.tracking(fetch)` with deterministic `store.refreshProjections()` calls. On local midnight rollover or timezone changes with zero DB mutations, `refreshProjections()` executes `writer.asyncRead` on GRDB's reader pool, re-evaluates `today = resolveToday(clock(), timeZone: timeZone())`, enforces monotonic `(restoreGeneration, mutationRevision)` acceptance so late reads cannot regress newer commits, deduplicates equal snapshots, and emits immediately without timers or OS background services.
- **Teardown safety (IA-10):** `RefreshableObservation.Iterator` owns a cancel handle whose `deinit` synchronously cancels the GRDB `AnyDatabaseCancellable` and unregisters from `ProjectionRefreshHub`, yielding `0` `vnode unlinked` / `invalidated open` diagnostics across all test runs.

---

## 6. Atomic Mark-Next & Conditional Undo Semantics

- `markNextEpisodeWatched(for:requireExactRevision:expecting:)` executes inside `AppDatabase.writeConditionalDetailed(expecting:)`:
  1. Verifies `restore_state.generation == entry.snapshotGeneration` (rejecting with `.staleRestoreGeneration` after both successful and failed/rolled-back restores).
  2. When `requireExactRevision == true`, verifies `restore_state.revision == entry.snapshotRevision` (`.staleMutationRevision`).
  3. Resolves the series and verifies active library membership and non-abandonment.
  4. Re-evaluates `SeriesProgressPolicy.evaluateSeries` and `ContinueWatchingPolicy.selectEpisodes` as of current `today` inside the write transaction.
  5. Verifies the current eligible next episode strictly matches `entry.nextEpisode.reference` (rejecting with `.targetEpisodeMismatch` or `.seriesNotEligible`—never silently marking a different episode).
  6. Inserts into `episode_viewing`, calls existing `Self.reconcileSeriesCompletion`, and advances `restore_state.revision` atomically.
  7. Returns `EpisodeMarkUndoToken` bound to `(episode, watchedAt, postCommitGeneration, postCommitRevision)` only when a new row was inserted.
- Undo delegates 100% to existing M2.2 `PersonalTrackingStore.undoEpisodeMark(_:)`: rejects after conflicting edits (`.staleMutationRevision`), replaced database generations (`.staleRestoreGeneration`), or mismatched timestamps without touching unrelated facts, and reverses both `episode_viewing` and `series_completion` atomically when valid.

---

## 7. Query Plans & Large-Library Performance Evidence

Populated synthetic SQLite dataset: **500 library titles** (200 movies + 300 series × 4 seasons × 10 episodes = **12,000 episodes**, ~6,300 episode viewings, 100 favorites, 30 abandoned, 30 partial-coverage caught-up series, 120 Continue Watching eligible series) plus **100 disposable cache-only media rows** outside library/favorites.

### `EXPLAIN QUERY PLAN` (SQLite `3.51.0`, existing `v0`–`v3` indexes only)

| Query | Plan Summary (verified zero full scans of `media`, `seasons`, `episodes`, `episode_viewing`) |
|---|---|
| `collectionCandidates` | `SCAN library_membership USING COVERING INDEX` `UNION` `SCAN favorites USING COVERING INDEX` → `SEARCH m USING INTEGER PRIMARY KEY` → `SEARCH l/f/r/mv/sc/ab` by PK → `SEARCH a USING COVERING INDEX media_aliases_owned_ref (media_id=?)` |
| `collectionSeriesSeasons` | `SCAN l/f USING COVERING INDEX` → `SEARCH m USING COVERING INDEX sqlite_autoindex_media_1` → `SEARCH s USING INDEX sqlite_autoindex_seasons_2 (media_id=?)` → `SEARCH e USING INDEX sqlite_autoindex_episodes_2 (season_id=?)` → `SEARCH ev USING COVERING INDEX` |
| `continueWatchingSeriesHeaders` | `SCAN l USING COVERING INDEX` → `SEARCH m USING INTEGER PRIMARY KEY` → `SEARCH ab/sc` by PK → `SEARCH a USING COVERING INDEX media_aliases_owned_ref (media_id=?)` |
| `continueWatchingSeriesSeasons` | `SCAN l USING COVERING INDEX` → `SEARCH m` → `SEARCH ab` → `SEARCH s (media_id=?)` → `SEARCH e (season_id=?)` → `SEARCH ev` |
| `continueWatchingNextEpisodes` | `CO-ROUTINE ranked_next` → `SCAN l USING COVERING INDEX` → `SEARCH m` → `SEARCH ab` → `SEARCH s (media_id=? AND position>?)` → `SEARCH e (season_id=?)` → `SEARCH ev` |
| `continueWatchingLastWatchedEpisodes` | `CO-ROUTINE ranked_last` → `SCAN l USING COVERING INDEX` → `SEARCH m` → `SEARCH ab` → `SEARCH s (media_id=? AND position>?)` → `SEARCH e (season_id=?)` → `SEARCH ev` |

### Measured Execution Times (Intel `x86_64` iPhone 17 Simulator, iOS `26.5`)

| Operation (500 library titles / 12,000 episodes / 100 cache-only) | Debug (`-Onone`) | Optimized Release (`-O -whole-module-optimization`) |
|---|---|---|
| `collectionsSnapshot()` (all 5 collections, coverage, fractions, default sort) | `68.75 ms` | `33.74 ms` |
| `cols.items(in: .watching, filter: ...)` (search + `.progressDescending`) | `2.11 ms` | `1.97 ms` |
| `continueWatchingSnapshot()` (120 eligible series, exact `R-01` ordering) | `74.86 ms` | `53.69 ms` |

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
| Sealed M1 evidence & conformance manifests | `shasum -a 256` on `M1_REMEDIATION_R5-evidence/source.sha256` (`0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b`), `M1_REMEDIATION_R5-evidence/SHA256SUMS` (`77/77`), `M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SHA256SUMS` (`105/105`), and `conformance-runs/M1/{final-remediation,ios-to-android,final-verification}/SHA256SUMS` | **PASS** — `0` mismatches |
| Focused M2.3 suite (Debug) | `TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_M23_COMPARE_EXPORT_DIR=/private/tmp/bingee-m23-verify/compare-debug xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath /private/tmp/bingee-m23-verify/dd-debug -parallel-testing-enabled NO -testLanguage en -testRegion US -only-testing:BingeeTests/CollectionsAndContinueWatchingM23Tests` | **PASS** — `9/9` passed (`1.486s`), `0` Swift warnings, `0` teardown diagnostics |
| Focused M2.3 + affected M2.1/M2.2/persistence/backup suites (optimized Release) | `TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_M23_COMPARE_EXPORT_DIR=/private/tmp/bingee-m23-verify/compare-release xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Release ENABLE_TESTABILITY=YES -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath /private/tmp/bingee-m23-verify/dd-release -parallel-testing-enabled NO -testLanguage en -testRegion US -only-testing:BingeeTests/{CollectionsAndContinueWatchingM23Tests,PersonalTrackingM22Tests,PersonalTrackingM21Tests,PersistenceTests,PersistenceTransactionTests,PortableRecordTests,MediaIntegrityR2Tests,ReleaseEventIndexR3Tests,RestoreRecoveryR2Tests,BackupOperationalRestoreTests,BackupFaultInjectionAndRecoveryTests,BackupExportAndEligibilityTests}` | **PASS** — `75/75` passed across `12` suites (`8.610s`), `0` Swift warnings, `0` teardown diagnostics |
| Clean Debug builds (`Bingee`, `BingeeWidgets`) | `xcodebuild clean build -project Bingee.xcodeproj -scheme {Bingee,BingeeWidgets} -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath /private/tmp/bingee-m23-verify/clean-debug` | **PASS** — `BUILD SUCCEEDED`, `0` Swift warnings |
| Clean Release builds (`Bingee`, `BingeeWidgets`) | `xcodebuild clean build -project Bingee.xcodeproj -scheme {Bingee,BingeeWidgets} -configuration Release -destination 'generic/platform=iOS Simulator' -derivedDataPath /private/tmp/bingee-m23-verify/clean-release` | **PASS** — `BUILD SUCCEEDED`, `0` Swift warnings |
| Complete Debug regression suite (`BingeeTests` + `BingeeUITests`) | `TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_M21_COMPARE_EXPORT_DIR=/private/tmp/bingee-m23-verify/compare-final TEST_RUNNER_BINGEE_M22_COMPARE_EXPORT_DIR=/private/tmp/bingee-m23-verify/compare-final TEST_RUNNER_BINGEE_M23_COMPARE_EXPORT_DIR=/private/tmp/bingee-m23-verify/compare-final xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath /private/tmp/bingee-m23-verify/dd-debug -resultBundlePath /private/tmp/bingee-m23-verify/full-debug.xcresult -parallel-testing-enabled NO -testLanguage en -testRegion US` | **PASS** — `155/155` test declarations (`336` individual executions: `153` Swift Testing tests across `28` suites + `2` XCTest UI tests), `0` failed, `0` skipped, `0` Swift warnings, `0` SQLite teardown diagnostics |
| Independent `compare.py` (M2.3, M2.2, M2.1 round-trips) | `python3 -B ios-bootstrap-v2/backup/expected/compare.py .../m2{1,2,3}-origin-v3.json .../m2{1,2,3}-restored-v3.json` | **PASS** — `Portable facts match.` M2.3: `2,185` bytes, SHA-256 `36ebcf78dcbcad2eb7589a2cf9eb7c55300a81915634965be998075a06fff109` (Debug & Release identical); M2.2: `4,966` bytes, SHA-256 `0e9761e8730e2123568f98fe20d450a3284524aeb6324a27e91d8dd2e6467933`; M2.1: `3,351` bytes, SHA-256 `b3ae34c0589b409064eb18775a36985041c9b510c4f99d0549ef64cb96557ee9` |

### Limitations & Deferred Scope

- **Postponed platform & M1 closure items:** D-01.5 ARM64 macOS / Xcode `27.2` / Swift `6.4.2` / iOS `27.2` verification, `M16-F07` owner disposition, explicit M1 closure approval, older-OS iOS `17`/`18` runtime execution, physical-device memory profiling, and Android Room 10 verification remain **PENDING** and were intentionally not executed in this increment.
- **Out-of-scope work:** SwiftUI screens, full `AppContainer` UI integration, TMDB networking, remote metadata refresh, full history/statistics, calendar/notifications, widgets, and cross-platform `CONF-G`/`CONF-H` campaign execution were excluded from this increment.

---

## 9. Remaining M2 Work (`M2.09` & `M2.10` — Pending Owner Authorization)

- **`M2.09` — Offline Essential Details & Metadata Reconciliation Boundary:** Essential restored title/season/episode Details fallback without rich `media_details` cache or TMDB credentials (`DOMAIN-METADATA-002`, `R-02`), plus local metadata reconciliation invariants preserving personal facts and explicit known-empty evidence (`R-07`).
- **`M2.10` — M2 Cross-Platform `CONF-G` / `CONF-H` Verification Slices:** Execute the M2 domain-operation (`CONF-G`) and derived-projection (`CONF-H`) slices (building on the deterministic `BingeeTests/Fixtures/M23/` fixtures and `valid-v3-parity.json` / `parity-projection.json`), explicitly recording approved `D-03` `R-01`/`R-02`/`R-07`/`R-13` dispositions.
