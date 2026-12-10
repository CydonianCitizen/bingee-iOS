# Risk register

Evidence is scoped to the pinned Android source. Proposed corrective behavior requires D-03. No Swift regression below has run in this package.

## R-01 · Still present

Variable-width ISO text in MAX and descending watched_at order can put a whole second after a later fraction. Continue Watching’s last episode or row order can change. [LibraryDao.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/library/local/LibraryDao.kt) · [RoomConverters.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/library/local/RoomConverters.kt)

Evidence: Historical SQLite reproduction; current host sort probe.

Regression and disposition: M2/M5 sort signed seconds and nanos, stable tie break. Compare 0/3/6/9 digits, pre-epoch and equal instants. Android needs a coordinated query correction before unconditional CONF-H.

## R-02 · Still present

Replace rebuilds media, seasons and progress. Rich detail mapping requires a missing media_details row. Enrichment can fail offline. [DetailsCacheMappers.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/details/DetailsCacheMappers.kt) · [BackupDataStore.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupDataStore.kt) · [MediaDetailsViewModel.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/feature/details/MediaDetailsViewModel.kt)

Evidence: Static rich-cache dependency.

Regression and disposition: M2/M4 show essential restored title and local actions without credentials. Verify airplane mode, failed fetch and successful later enrichment. Android offline UI parity pending.

## R-03 · Still present (partially fixed)

Canonical numeric ID normalization now rejects or resolves zero-padding before graph validation. Literal distinct aliases of one work can still evade personal-row checks keyed by ref, collide in SQLite or change primary selection. A pure metadata entry and series runtime can fail round-trip eligibility. [BackupModels.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupModels.kt) · [BackupValidation.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupValidation.kt) · [BackupDataStore.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupDataStore.kt) · [BackupJsonCodec.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupJsonCodec.kt)

Evidence: Committed numeric-ID regressions. Remaining alias boundary established by source.

Regression and disposition: M1 test same type 001/1 versus cross type, distinct aliases, membership/progress/rating conflicts, duplicate members and oversized legacy. Preflight by resolved target; never merge conflicting facts. Android needs coordinated preflight.

## R-04 · Still present

Primary and foreign keys enforce existence. Several domain checks are in writers only. Direct SQL permits rating 11, mismatched progress type or nullable provenance without target. [9.json](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/schemas/com.cydoniancitizen.bingee.data.library.local.BingeeDatabase/9.json) · [RatingDao.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/library/local/RatingDao.kt)

Evidence: Historical DB audit; current Room DDL and host rating probe.

Regression and disposition: M1 enable foreign keys on every connection and add CHECK, transaction validation or composite relations. Inject failures and verify zero partial writes. Android hardening independent of wire.

## R-05 · Still present

Replace explicitly clears sixteen tables in one transaction. Cascades overlap some deletes; simplifying without verifying technical state risks leaks. [BackupDataStore.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupDataStore.kt) · [PortableSnapshotDao.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/library/local/PortableSnapshotDao.kt)

Evidence: Static delete sequence; previous host cascade experiment.

Regression and disposition: M1 test sentinel removal across portable and technical tables, retain device state, inject late constraint failure. Android simplification optional.

## R-06 · Still present

Prefix indexes coexist with composite unique indexes on seasons and episodes. Storage and query plan depend on actual workload. [9.json](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/schemas/com.cydoniancitizen.bingee.data.library.local.BingeeDatabase/9.json)

Evidence: Current DDL; historical size concern.

Regression and disposition: M1 use query plans and comparable populated DB sizes before adding redundant indexes. No Android work required for conformance.

## R-07 · Still present

A missing/null season episode array can map to zero rows and count, conferring empty-season evidence. [TmdbSeasonMappers.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/tmdb/series/TmdbSeasonMappers.kt) · [DefaultSeriesRepository.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/series/DefaultSeriesRepository.kt)

Evidence: Static nullable-array mapping.

Regression and disposition: M2/M4 test missing, null, [], positive expected count and stale rows. Retain old progress and require explicit empty evidence. Coordinate Android semantics before comparing fetched projections.

## R-08 · Still present

Restore generation invalidates stale local IDs; in-flight metadata and language coalescing can cross the replace boundary. [RestoreGeneration.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/RestoreGeneration.kt) · [DefaultMediaDetailsRepository.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/details/DefaultMediaDetailsRepository.kt) · [DefaultSeriesRepository.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/series/DefaultSeriesRepository.kt)

Evidence: Static race hypothesis; consequences depend on interleaving.

Regression and disposition: M1/M4 hold fetch, change language or replace, release fetch; reject stale persistence inside the transaction, include locale in coalescing. Require deterministic Android reproduction before patch.

## R-09 · Still present

A 5-minute notification claim and OS publication cannot commit atomically. Crash after publication can retry an already delivered event. [DefaultNotificationDispatchCoordinator.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/notification/DefaultNotificationDispatchCoordinator.kt) · [0032-recoverable-notification-claims-room-v9.md](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/docs/adr/0032-recoverable-notification-claims-room-v9.md)

Evidence: Documented at-least-once window.

Regression and disposition: M6 use stable OS IDs, reconcile authorized pending and delivered requests after crash/restore/preferences change. Test lost acknowledgement, expired owner, delivery already dismissed. Retain Android limitation.

## R-10 · Still present

TV Time import provenance is local. Replace discards it. Import after restore can lack earlier reconciliation evidence. [TvTimeImportStore.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/imports/tvtime/TvTimeImportStore.kt) · [BackupDataStore.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupDataStore.kt)

Evidence: Static transaction boundary.

Regression and disposition: M7 reimport before and after portable restore, preserve personal facts and require review for ambiguous matches. Changing provenance portability requires coordinated format decision.

## R-11 · Still present

Calendar joins release events to every same-source parent ref. Two distinct aliases can project the same event twice. [ReleaseEventDao.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/library/local/ReleaseEventDao.kt)

Evidence: Current host probe executes observeActiveEvents query with two aliases.

Regression and disposition: M6 project one entry and count per event key. Preserve both refs. Add Android regression before fixing join.

## R-12 · Still present

Zone rules and Unicode equality differ by runtime. Civil dates must survive zone changes. Foundation Date and floating point lose fractional precision at some instants. [BackupValidation.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupValidation.kt) · [BackupJsonCodec.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/importexport/BackupJsonCodec.kt)

Evidence: UTC+14 cutoff added with pinned tests. Unicode and tzdata differences remain.

Regression and disposition: M1/M5 compare Unicode scalar sequences, signed epoch seconds and nanoseconds. Exercise DST gaps, offset changes, extended dates, one ns below and at inclusive cutoff. Record OS/tzdata for projections.

## R-13 · Still present

Home Undo clears episode progress by ID without checking the write it is undoing. A later edit/restore can supersede the mark. [HomeViewModel.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/feature/home/HomeViewModel.kt)

Evidence: Static interleaving hypothesis.

Regression and disposition: M2 conditional Undo using expected generation and mutation revision. Test mark/edit/undo and mark/replace/undo. Seek Android fix after reproducing.

## R-14 · Still present

Release parser searches for a numeric triplet anywhere in a tag. Stable API flags and a prerelease-looking suffix can disagree. [SemanticVersion.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/update/SemanticVersion.kt)

Evidence: Static Regex.find behavior.

Regression and disposition: M4/M7 choose an iOS-specific distribution channel before enabling update links. Test malformed suffix, overflow, prerelease flags and offline silence. Android stricter grammar requires separate approval.

## R-15 · Newly identified schema discrepancy

The pinned v3 schema lists a genre ID maximum of 9223372036854776000. The codec requires signed Int64, whose maximum is 9223372036854775807. Numeric validation against the schema alone can therefore accept a value that the app rejects. [Published v3 schema](../backup/schemas/bingee-backup-v3.schema.json)

The pinned JVM probe accepted the exact Int64 maximum and rejected the schema literal as INVALID_STRUCTURE. Swift M1 must exercise both and preserve the exact integer without Double. The packaged schema remains a source copy. A coordinated Android schema correction would document the existing runtime behavior without changing the wire version. [Corpus outcomes](../backup/expected/fixture-outcomes.json)

