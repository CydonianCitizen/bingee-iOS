# M2.1 — Offline Library, Favorites, Ratings and Movie Tracking

**Date:** 2026-12-14  
**Scope:** `M2.01` (Membership & favorites), `M2.02` (Personal ratings), and `M2.03` (Movie tracking) on the existing Swift 6 + GRDB `7.12.0` offline SQLite persistence layer, independent of SwiftUI screens, networking, and TMDB requests.  
**Authorization:** Owner explicitly authorized starting M2 on the local Intel Mac (`x86_64` / Xcode `26.5`), postponing mandatory D-01.5 ARM64/Xcode `27.2` verification to a later session while preserving the verified M1 source manifest (`docs/run-reports/M1_REMEDIATION_R5-evidence/source.sha256`, SHA-256 `0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b`), all sealed M1 evidence, and open M1 closure items (including `M16-F07`).

---

## 1. Implemented Operations & Files

**Git baseline:** Branch `main`, `HEAD = 328a865c66fc60e612f17e5eaee7b1633c997606` (uncommitted working tree carrying verified M1 R0–R5 baseline plus M2.1 changes).  
**Schema migrations:** Unchanged (`v0_foundation_bootstrap` → `v1_portable_persistence` → `v2_media_integrity` → `v3_release_event_indexes`). No new migration was required.

| File | Role | SHA-256 |
|---|---|---|
| [PersonalTrackingModels.swift](../../Bingee/Domain/Values/PersonalTrackingModels.swift) | Domain error enum (`PersonalTrackingError`), `MovieWatchedDateSelection` (`.today`, `.releaseDate`, `.custom(CivilDate)`) with pure `resolve(releaseDate:today:)`, `LibraryMemberEntry`, `FavoriteEntry` with `DOMAIN-LIB-002` `domainOrder`, and `PortableInstant.civilDate(in:)` exact projection. | `a6a67bcce4951f394c8fb7672e992466da059e8b9dedb22db8826aab564dc08b` |
| [PersonalTrackingStore.swift](../../Bingee/Data/Persistence/PersonalTrackingStore.swift) | Offline-first `Sendable` GRDB transactional store for `M2.01`–`M2.03` with injected `clock: @Sendable () -> PortableInstant` (default `BackupSystemClock.now`) and `timeZone: @Sendable () -> TimeZone` (default `{ .autoupdatingCurrent }`). | `4cd6292f713c5b2b4e1c7025ee01610016356936d5a0004f784fc789f2d5b35d` |
| [AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift) | Added `writeConditional(expecting:onEnqueued:_:)` (advances `restore_state.revision` only when `didMutate == true` while preserving identical odd-generation recovery and in-transaction fence checks) and `observeDistinct(_:)` (`ValueObservation.tracking(fetch).removeDuplicates()`). | `a4c891107ab003c77735aeaa6296fba6c69c1c1cefe08974515b961297b6ab6f` |
| [PersonalTrackingM21Tests.swift](../../BingeeTests/Persistence/PersonalTrackingM21Tests.swift) | 10 deterministic production-path SQLite & backup round-trip tests covering `M2.01`–`M2.03`, rollback, fencing, observations, retention, and canonical export/restore. | `90143968ab3e7c7081bc6f6cfe3f0aa6b47bebe562fb60e9126567c7282d8963` |

### Implemented API Surface (`PersonalTrackingStore`)

- **M2.01 — Membership & Favorites:**
  - `addToLibrary(reference:expecting:) -> LibraryMembership`
  - `addToLibrary(metadata:expecting:) -> (localID: MediaLocalID, membership: LibraryMembership)`
  - `removeFromLibrary(reference:expecting:) -> Bool`
  - `membership(for:) -> LibraryMembership?` / `observeMembership(for:) -> AsyncValueObservation<LibraryMembership?>`
  - `memberships(kind:) -> [LibraryMemberEntry]` / `observeMemberships(kind:) -> AsyncValueObservation<[LibraryMemberEntry]>`
  - `addFavorite(reference:expecting:) -> Favorite` / `addFavorite(metadata:expecting:) -> (localID: MediaLocalID, favorite: Favorite)`
  - `removeFavorite(reference:expecting:) -> Bool`
  - `toggleFavorite(reference:expecting:) -> Favorite?`
  - `favorite(for:) -> Favorite?` / `observeFavorite(for:) -> AsyncValueObservation<Favorite?>`
  - `favorites(kind:) -> [FavoriteEntry]` / `observeFavorites(kind:) -> AsyncValueObservation<[FavoriteEntry]>`
- **M2.02 — Personal Ratings:**
  - `rating(for:) -> PersonalRating?` / `observeRating(for:) -> AsyncValueObservation<PersonalRating?>`
  - `setRating(_:for:expecting:) -> PersonalRating` / `setRating(_:metadata:expecting:) -> (localID: MediaLocalID, rating: PersonalRating)`
  - `removeRating(for:expecting:) -> Bool`
- **M2.03 — Movie Tracking:**
  - `movieViewing(for:) -> MovieViewing?` / `observeMovieViewing(for:) -> AsyncValueObservation<MovieViewing?>`
  - `markMovieWatched(reference:watchedDate:expecting:) -> MovieViewing` / `markMovieWatched(metadata:watchedDate:expecting:) -> (localID: MediaLocalID, viewing: MovieViewing)`
  - `setMovieWatchedDate(_:for:expecting:) -> MovieViewing`
  - `clearMovieWatchedDate(for:expecting:) -> MovieViewing?`
  - `markMovieUnwatched(for:expecting:) -> Bool`

---

## 2. Domain Requirement Traceability

| Requirement | Enforcement & Implementation | Verification Coverage |
|---|---|---|
| **DOMAIN-ID-001** | Qualified `(provider, mediaType, externalID)` lookup via `media_aliases (source, kind, external_id)` with TMDB-only runtime enforcement (`unsupportedProvider` for IMDb/TVDB/TV_TIME), normalized leading-zero IDs via `ExternalIdentifier`, stable `MediaLocalID` preserved on re-add/coalesce, alias conflict rejection (`conflictingMediaIdentity`), and independent movie/series rows sharing the same TMDB ID. | `membershipAndFavoriteIdempotenceLeadingZerosAndAliases`, `movieAndSeriesWithSameTMDBIDRemainCompletelyIndependent`, `transactionRollbackStaleFencesAndUnsupportedProvidersLeaveStateIntact` |
| **DOMAIN-LIB-001** | Atomic persistence of basic metadata + membership (`addToLibrary(metadata:)`), coalescing existing optional fields without overwriting imported `runtime_minutes` on series or richer existing fields, stripping unsupported non-TMDB poster URLs per `TMDBArtworkPolicy`, preserving `addedAt` on repeat adds, and deleting only `library_membership` (cascading `abandoned_series` via FK) while preserving favorites, ratings, viewing progress, completion, metadata, and `retained_media`. | `membershipAndFavoriteIdempotenceLeadingZerosAndAliases`, `removingMembershipClearsAbandonmentAndPreservesAllPersonalFactsAndRetention` |
| **DOMAIN-LIB-002** | Favorites operate independently of library membership; favorite-on records exact `PortableInstant`, repeated favorite-on preserves existing timestamp (including legacy `nil`), favorite-off deletes row and clears timestamp; `favorites(kind:)` / `observeFavorites(kind:)` sort by known `addedAt` newest first using exact `(epochSeconds, nanoseconds)` (`R-01`), then unknown (`nil`), then case-folded title, exact title, primary `MediaReference`, and `MediaLocalID`. | `membershipAndFavoriteIdempotenceLeadingZerosAndAliases`, `outOfLibraryFactsAndDomainFavoriteSorting` |
| **DOMAIN-RATING-001** | Enforces integer `1...10` at domain boundary (`invalidRating`) and SQLite `CHECK`; independent of membership and viewing; initial set records `ratedAt == updatedAt == now`; update preserves `ratedAt` and clamps `updatedAt = max(previousUpdatedAt, now)` across clock rollbacks; same value is a true no-op (no SQL `UPDATE`, no revision bump); removal deletes only `ratings`; failed writes leave prior committed state untouched. | `ratingBoundariesTimestampPreservationNoOpAndClockRollback` |
| **DOMAIN-PROGRESS-003** | Movie-only enforcement (`invalidMediaKind` for `.tvSeries`); `markMovieWatched` sets current exact `PortableInstant` and preserves existing manual `watchedDate` when omitted; `setMovieWatchedDate` preserves existing `watchedAt` when watched or creates a `movie_viewing` row at `now` when absent; `clearMovieWatchedDate` clears only `watched_day` preserving `watchedAt`; `markMovieUnwatched` deletes only `movie_viewing`. | `movieMarkUnmarkManualDatesTimeZonesAndInvalidDateRejection`, `movieAndSeriesWithSameTMDBIDRemainCompletelyIndependent` |
| **DOMAIN-PROGRESS-004** | `MovieWatchedDateSelection` supports `.today`, `.releaseDate`, and `.custom(CivilDate)` resolved against known `media.release_day` and local `today` derived from injected `clock()` + `timeZone()` via integer-exact `PortableInstant.civilDate(in:)` (preserving pre-epoch sub-second values and DST boundaries). Rejects `date > today`, `date < releaseDate`, and `.releaseDate` when unknown without mutating DB state. | `portableInstantCivilDateProjectionAndSelectionBoundaries`, `movieMarkUnmarkManualDatesTimeZonesAndInvalidDateRejection` |
| **D-02 Option A / BACKUP-004** | Protected `retained_media` (`METADATA_ONLY`, `POSITIVE_SERIES_RUNTIME`) survives all M2.01–M2.03 mutations; adding/removing personal facts dynamically updates `BackupExportService.evaluateExportEligibility()`; newly created M2.1 personal facts export via canonical v3, restore via `BackupRestoreService`, re-export byte-identically, and match under independent `compare.py`. | `removingMembershipClearsAbandonmentAndPreservesAllPersonalFactsAndRetention`, `newlyCreatedPersonalFactsExportRestoreRoundTripAndRespectRetainedEligibility` |

---

## 3. Transaction & Observation Semantics

- **Transactional personal writes & rollback:** Every mutation executes inside a single GRDB `DatabasePool` write transaction via `AppDatabase.writeConditional(expecting:)`. Any domain error (invalid rating, invalid civil date, missing release date, missing title, conflicting aliases) or SQLite error/trigger abort rolls back all statements in the transaction (including newly inserted `media` / `media_aliases` / `media_genres`) and leaves `restore_state.revision` unchanged.
- **No-op purity:** Idempotent calls (repeat `addToLibrary`, repeat `addFavorite`, same-value `setRating`, same-date `setMovieWatchedDate`, `clearMovieWatchedDate` when already cleared, `remove*` when absent) return `didMutate == false`, execute no `INSERT`/`UPDATE`/`DELETE` on portable tables, and do not advance `restore_state.revision`—while still checking `WriteFence` inside the transaction.
- **Restore generation & revision fencing:** All write APIs accept `expecting fence: WriteFence? = nil`. `AppDatabase.writeConditional` verifies even restore generation (with abandoned odd-generation recovery), expected `generation`, expected `language`, and expected `revision` inside the write transaction, rejecting stale operations after both successful and failed/rolled-back restores (`PersistenceError.staleGeneration` / `.staleRevision`).
- **Observation consistency:** All read observers (`observeMembership`, `observeMemberships`, `observeFavorite`, `observeFavorites`, `observeRating`, `observeMovieViewing`) use `AppDatabase.observeDistinct` (`ValueObservation.tracking(fetch).removeDuplicates()`). Observers emit only committed snapshots, suppress spurious duplicate emissions when unrelated `media_aliases` rows change, never emit rolled-back writes, and observe mutations through any alias of the same qualified work.

---

## 4. Verification Results & Limitations

### Host Environment

- **Host:** macOS `26.7.3` (`25G342`), `x86_64` (Intel Mac)
- **Toolchain:** Xcode `26.5` (`17F42`), Apple Swift `6.3.2` (`swiftlang-6.3.2.1.108`, `-swift-version 6`), GRDB `7.12.0` (`92a554cd0d5e8d67cb18993c6054e73fe42c066c`), SQLite `3.51.0`
- **Simulator:** `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`, iOS `26.5` `23F77`)
- **Test environment:** `TZ=UTC`, `LC_ALL=en_US.UTF-8`, `-testLanguage en -testRegion US`

### Executed Verification Commands & Outcomes

| Check | Command | Result |
|---|---|---|
| Immutable bootstrap | `python3 -B ios-bootstrap-v2/docs/run-reports/verify-package.py` | **PASS** — `Verified 77 packaged files.` |
| Genuine Android v3 reference seals | `(cd ios-bootstrap-v2/backup/reference && tr -d '\r' < SHA256SUMS \| shasum -a 256 -c -)` | **PASS** — `8/8 OK` |
| Sealed M1 evidence & conformance manifests | `shasum -a 256 -c` on `M1_REMEDIATION_R5-evidence/SHA256SUMS` (`77/77`), `M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SHA256SUMS` (`105/105`), `conformance-runs/M1/{final-remediation,ios-to-android,final-verification}/SHA256SUMS`, plus `source.sha256` hash check (`0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b`) | **PASS** — `0` mismatches; all M1 evidence preserved untouched |
| Focused M2.1 suite | `TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_M21_COMPARE_EXPORT_DIR=/private/tmp/bingee-m21-verify/compare xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath /private/tmp/bingee-m21-verify/dd-debug -testLanguage en -testRegion US -only-testing:BingeeTests/PersonalTrackingM21Tests` | **PASS** — `10/10` passed, `0` failed |
| Clean Debug builds (`Bingee`, `BingeeWidgets`) | `xcodebuild clean build -project Bingee.xcodeproj -scheme {Bingee,BingeeWidgets} -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath /private/tmp/bingee-m21-verify/clean-debug` | **PASS** — `BUILD SUCCEEDED`, `0` Swift warnings |
| Clean Release builds (`Bingee`, `BingeeWidgets`) | `xcodebuild clean build -project Bingee.xcodeproj -scheme {Bingee,BingeeWidgets} -configuration Release -destination 'generic/platform=iOS Simulator' -derivedDataPath /private/tmp/bingee-m21-verify/clean-release` | **PASS** — `BUILD SUCCEEDED`, `0` Swift warnings |
| Complete Debug regression suite (`BingeeTests` + `BingeeUITests`) | `TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_M21_COMPARE_EXPORT_DIR=/private/tmp/bingee-m21-verify/compare-final xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath /private/tmp/bingee-m21-verify/dd-debug -resultBundlePath /private/tmp/bingee-m21-verify/full-debug.xcresult -parallel-testing-enabled NO -testLanguage en -testRegion US` | **PASS** — `134/134` test declarations (`315` individual executions: `132` Swift Testing tests across `26` suites + `2` XCTest UI tests), `0` failed, `0` skipped, `0` SQLite teardown `vnode unlinked` / `invalidated open` diagnostics |
| Independent `compare.py` on M2.1 round-trip | `python3 -B ios-bootstrap-v2/backup/expected/compare.py /private/tmp/bingee-m21-verify/compare-final/m21-origin-v3.json /private/tmp/bingee-m21-verify/compare-final/m21-restored-v3.json` | **PASS** — `Portable facts match.`; both files `3,351` bytes, identical SHA-256 `b3ae34c0589b409064eb18775a36985041c9b510c4f99d0549ef64cb96557ee9` |

### Limitations & Deferred Checks

- **D-01.5 ARM64 / Xcode `27.2` verification:** Postponed by owner authorization to a later session; not executed on ARM64 macOS / Xcode `27.2` / Swift `6.4.2` / iOS `27.2`.
- **M1 closure items:** `M16-F07` owner disposition, mandatory D-01.5 verification, and explicit owner M1 closure approval remain open.
- **Older-OS runtime & physical-device memory:** iOS `17`/`18` runtime execution and physical ARM64 Jetsam profiling remain pending.
- **Cross-platform `CONF-G` / `CONF-H` & Android Room 10:** Not repeated in this increment; deferred to full M2/M8 cross-platform verification.
- **Serial execution note:** An initial parallel full-suite invocation stalled when CoreSimulator timed out booting a second clone (`DVTCoreSimulatorAdditionsErrorDomain`); running serially (`-parallel-testing-enabled NO`) on the booted `iPhone 17` simulator completed cleanly in one pass.

---

## 5. Remaining M2 Tasks (Pending Owner Authorization)

- **M2.04+ (not started):**
  - Episode tracking, specials (Season 0), bulk season mark/unmark, and mark-previous (`DOMAIN-PROGRESS-001`, `F-14`, `F-15`).
  - Regular season coverage, explicit known-empty evidence (`R-07`), and independent series completion reconciliation + manual completion date (`DOMAIN-PROGRESS-002`, `DOMAIN-PROGRESS-003`, `F-14`, `F-16`).
  - Series abandonment/resume and derived library tracking shelf states (`DOMAIN-LIB-003`, `F-22`).
  - Continue Watching projection with exact `(seconds, nanos)` sorting (`R-01`) and in-transaction generation/revision-fenced conditional Undo (`DOMAIN-CONTINUE-001`, `F-04`, `R-13`).
  - Offline essential Details fallback without credentials (`DOMAIN-METADATA-002`, `R-02`).
  - `CONF-G` / `CONF-H` M2 verification slices.
