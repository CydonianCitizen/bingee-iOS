# M1.2 GRDB Persistence, Schema, and Transaction Foundation · Bingee iOS

**Date:** 2026-12-10  
**Scope:** M1.03 & M1.04 (Row 3 of [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md))  
**Status:** **COMPLETE / PASS** (cleared for **M1.3 Backup Codec**; `CONF-A`–`CONF-H`, M1.4 restore orchestrator, ARM64 Xcode 27.2 verification, and older-OS iOS 17/18 runtime checks remain **PENDING**)

---

## 1. Environment & Source Snapshot Provenance

| Component | Observed Value |
|---|---|
| Host OS / Arch | macOS `26.7.3` (`BuildVersion 25G342`) · `x86_64` |
| Xcode / Swift | `Xcode 26.5` (`17F42`) · `Apple Swift version 6.3.2 (swiftlang-6.3.2.1.108 clang-2100.1.1.101)` |
| iOS SDK & Simulator Runtime | `iOS 26.5` (`iphonesimulator26.5`, runtime `26.5 - 23F77`) |
| Simulators Verified | `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`), `iPad (A16)` (`94A513A1-186A-461E-8421-D3126E503F89`) |
| GRDB Dependency | `GRDB` `7.12.0` (MIT), SwiftPM revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c` (unchanged) |
| SQLite Version | Host macOS `sqlite3` / Python `sqlite3`: `3.51.0` · iOS `26.5` Simulator `libsqlite3.dylib`: `3.51.0` (deployment target iOS `17.0` ships SQLite `3.43.2`, which supports `STRICT`, virtual generated columns, row-value comparisons, partial indexes, and `sqlite_schema`) |
| Git Snapshot | Base commit `e72fb5d3b19e61dd859b0836030fe0ba8fd0a87e` (`main`, uncommitted M1.0 + M1.1 + M1.2 working tree; no commit or push executed) |
| Pinned Android Reference | `f204d8ec23f43b10d6500093676f83369b8bcaf2` (Android `1.3.1` build `12`, Room `9`, backup writer `v3`, readers `v1`–`v3`; unmodified) |
| Immutable Bootstrap Package | `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` → **PASS** (`Verified 77 packaged files.`) |
| Protected Files Unchanged | `AGENTS.md`, `ARCHITECTURE.md`, `M0_REPORT.md`, `docs/adr/OWNER_DECISIONS.md`, `ios-bootstrap-v2/` (`77/77`) |

---

## 2. New and Modified Files

| File | Change | Role | SHA-256 |
|---|---|---|---|
| [AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift) | Modified | Single app-private GRDB `DatabasePool`/`DatabaseQueue` root, migrations, `WriteFence`, `RestoreAdmission`, odd/even persisted generation recovery | `4fcf2cac5d1cc02cd4031c8a6e4114a000fec24dd7230d058986e7c30ee38daf` |
| [GRDBLibraryRepository.swift](../../Bingee/Data/Persistence/GRDBLibraryRepository.swift) | Modified | Preserves M1.0 shell compatibility while migrating `foundation_media_items` from `DOUBLE` epoch seconds to `STRICT` `(updated_s, updated_ns)` | `b31b0140654f1b55f18fe8f8c9805b55574264fae3d14038e82220d328e81c56` |
| [PortableSchema.swift](../../Bingee/Data/Persistence/PortableSchema.swift) | Added | Explicit `v1_portable_persistence` `STRICT` DDL, FKs, `CHECK`s, triggers, partial unique indexes, and singleton seed rows | `28535e85ae0f490d8935f47cd91d1fdcf7d75497d58505a483b32e8e37ca93f0` |
| [PortableStore.swift](../../Bingee/Data/Persistence/PortableStore.swift) | Added | Transaction-scoped mappings for media, aliases, genres, seasons, episodes, coverage, release events, typed D-02 retention, live export-eligibility inputs, disposable cache pruning, and replace cleanup | `c9245397884a655d63cbd20d67c18bb8fc7d3c4e7d3280ec6cfaac41efa6d317` |
| [PortablePersonalRecords.swift](../../Bingee/Data/Persistence/PortablePersonalRecords.swift) | Added | Transaction-scoped mappings for membership, favorites, ratings, movie viewing, series completion, abandonment, episode viewing, and portable preferences | `741edfc20597c4ef3d264f4c35406128a4a906958a9359d1ed707258947f57a8` |
| [BingeeTests.swift](../../BingeeTests/BingeeTests.swift) | Modified | Updated expected applied migration list to `["v0_foundation_bootstrap", "v1_portable_persistence"]` | `e693c05bbb45d8c26242fb1a85cb386ec84a98be9ee670a0663a21ac7174c420` |
| [PersistenceTests.swift](../../BingeeTests/Persistence/PersistenceTests.swift) | Added | M1.0→M1.2 migration, fresh-init table/index/query-plan verification, and 82 direct-SQL invalid-write assertions | `45c1d289124f3beaca379e3f71641e16dc0ffa99c944fe54a348d8f19af1d739` |
| [PortableRecordTests.swift](../../BingeeTests/Persistence/PortableRecordTests.swift) | Added | Exact instant/civil-date/Unicode/Int64.max round trips & sorting, namespace isolation, independent personal fact lifecycle, coverage vs freshness, R-11 alias-safe release events, D-02 retention + 100,001-episode stress | `47892e907d72682fffeadd29c52cf1bb10164cdbee7630a6527d8537fdf7fde1` |
| [PersistenceTransactionTests.swift](../../BingeeTests/Persistence/PersistenceTransactionTests.swift) | Added | `DatabasePool` read snapshot isolation, post-commit observation after rollback, late-failure replace rollback, concurrent queued stale-generation/language/revision fencing, sentinel cleanup, and interrupted-admission recovery | `26fdff81e0877964c61df8a7927675de11c728f1fbb7e2ea8e52a8d8a2ff911d` |
| [verify-m1-persistence.py](verify-m1-persistence.py) | Added | Independent host SQLite DDL verification, WAL isolation probe, and R-06 populated-DB index/plan/size measurements | `51f12889035911636cbe76e1f4aa8f9c1c866bc3233d385777f7710269b73744` |
| [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md) | Modified | Marked M1.2 (`M1.03` & `M1.04`, row 3) complete while keeping M1.3, M1.4, `CONF-A`–`CONF-H`, and iOS 17/18 runtime checks pending | *(updated with this report)* |
| [M1_GRDB_PERSISTENCE.md](M1_GRDB_PERSISTENCE.md) | Added | This M1.2 execution report | *(this document)* |

---

## 3. Persistence Architecture & Transaction Ownership

- **Single authoritative store:** `AppDatabase.makeDatabase(inMemory: false)` opens one app-private WAL-mode `GRDB.DatabasePool` at `Application Support/Bingee/bingee.sqlite`. Tests inject isolated temporary paths via `AppDatabase.makeDatabase(at:)` or in-memory `DatabaseQueue` via `AppDatabase.makeDatabase(inMemory: true)`.
- **Foreign keys & strict typing:** `Configuration.foreignKeysEnabled = true` enables `PRAGMA foreign_keys = ON` on every writer and reader connection. All M1.2 tables use SQLite `STRICT` mode.
- **Explicit migrations (no destructive fallback):**
  1. `v0_foundation_bootstrap` (preserved verbatim from M1.0).
  2. `v1_portable_persistence` (creates all portable, retention, derived, and technical tables, triggers, indexes, singleton rows, and migrates existing M1.0 `foundation_media_items` rows to `STRICT` integer `(updated_s, updated_ns)`).
- **Transaction ownership:** `AppDatabase` exclusively owns connection scheduling, serialized writes (`write(expecting:_:)`), atomic replacements (`replace(expecting:_:)`), snapshot reads (`read(_:)`), and post-commit observation (`observe(_:)`). All closures passed to `AppDatabase` are synchronous `(Database) throws -> Value`, preventing async suspension or remote I/O inside SQLite transactions. `PortableStore` operates purely within the caller's open `Database` transaction and maps directly to M1.1 domain value types, keeping persistence records separate from domain values and future M1.3 wire DTOs.
- **Concurrency & SwiftData audit:** Zero SwiftData imports or containers, zero `@unchecked Sendable`, zero `nonisolated(unsafe)`, and zero `@preconcurrency` annotations across the entire project.

---

## 4. Database Schema Inventory, Constraints & Deletion Policies

Every table in `v1_portable_persistence` is `STRICT` and retains rowids so GRDB `ValueObservation` tracks row changes accurately. Single-key 1:1 child tables use `INT NOT NULL PRIMARY KEY` (instead of `INTEGER PRIMARY KEY`, which aliases `ROWID` and silently ignores `NOT NULL` in SQLite).

| Table | Class | Primary Key & Uniqueness | Foreign Keys & Deletion Policy | Key `CHECK`s / Triggers |
|---|---|---|---|---|
| `media` | Associated metadata | `id INTEGER PK AUTOINCREMENT`; `UNIQUE (id, kind)` | Root entity (`DELETE` cascades to all dependent media/season/episode/personal/retention/derived rows) | `id > 0`; `kind IN ('MOVIE','SERIES')`; nonempty `title BLOB`; bounded `release_day`; `runtime_minutes` in `1…Int32.max`; `media_keep_kind` trigger forbids changing `kind` |
| `media_aliases` | Associated metadata | `PK (source, kind, external_id)` | `(media_id, kind) → media(id, kind)` `ON DELETE CASCADE` | `source = 'TMDB'`; `kind IN ('MOVIE','SERIES')`; `external_id > 0` |
| `media_genres` | Associated metadata | `PK (media_id, position)` | `media_id → media(id)` `ON DELETE CASCADE` | `position` in `0…99`; nonempty `name BLOB`; `(source IS NULL AND genre_id IS NULL)` or `(source = 'TMDB' AND genre_id > 0)` |
| `library_membership` | Portable personal | `PK (media_id INT NOT NULL)` | `media_id → media(id)` `ON DELETE CASCADE`. **Deleting membership does NOT delete `media`, `favorites`, `ratings`, `movie_viewing`, `series_completion`, `seasons`, `episodes`, or `episode_viewing`.** | Bounded `added_s`, `added_ns` |
| `abandoned_series` | Portable personal | `PK (media_id INT NOT NULL)` | `media_id → library_membership(media_id)` `ON DELETE CASCADE`; `(media_id, VIRTUAL 'SERIES') → media(id, kind)` `ON DELETE CASCADE` | Membership deletion automatically cascades and removes abandonment; movies and non-member series are rejected |
| `favorites` | Portable personal | `PK (media_id INT NOT NULL)` | `media_id → media(id)` `ON DELETE CASCADE` | Optional `(added_s, added_ns)` bounded; `(added_s IS NULL) = (added_ns IS NULL)` prevents partial timestamps |
| `ratings` | Portable personal | `PK (media_id INT NOT NULL)` | `media_id → media(id)` `ON DELETE CASCADE` | `value` in `1…10`; bounded `rated_*` & `updated_*`; `(updated_s, updated_ns) >= (rated_s, rated_ns)` |
| `movie_viewing` | Portable personal | `PK (media_id INT NOT NULL)` | `(media_id, VIRTUAL 'MOVIE') → media(id, kind)` `ON DELETE CASCADE` | Bounded `watched_s`, `watched_ns`, optional `watched_day`; rejects `SERIES` |
| `series_completion` | Portable personal | `PK (media_id INT NOT NULL)` | `(media_id, VIRTUAL 'SERIES') → media(id, kind)` `ON DELETE CASCADE` | Bounded `completed_s`, `completed_ns`, optional `watched_day`; independent of current season coverage; rejects `MOVIE` |
| `seasons` | Associated metadata & coverage | `id INTEGER PK AUTOINCREMENT`; `UNIQUE (source, external_id)`; `UNIQUE (media_id, position)`; `UNIQUE (id, is_known_empty)` | `(media_id, VIRTUAL 'SERIES') → media(id, kind)` `ON DELETE CASCADE` | `source = 'TMDB'`; `external_id > 0`; `position` in `0…Int32.max` (allows season 0 specials); `declared_count` nullable `0…Int32.max`; `is_known_empty IN (0,1)`; `is_known_empty = 0 OR (declared_count IS NOT NULL AND declared_count = 0)`; `seasons_keep_parent` trigger forbids reparenting |
| `episodes` | Associated metadata | `id INTEGER PK AUTOINCREMENT`; `UNIQUE (source, external_id)`; `UNIQUE (season_id, position)` | `(season_id, VIRTUAL 0) → seasons(id, is_known_empty)` `ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED` | `source = 'TMDB'`; `external_id > 0`; `position` in `1…Int32.max`; empty `title BLOB` permitted per BACKUP-001; bounded `air_day` and `runtime_minutes`; `episodes_keep_parent` trigger forbids reparenting; deferred FK allows legitimate intermediate states in compound writes while forbidding any committed known-empty season with episode rows |
| `episode_viewing` | Portable personal | `PK (episode_id INT NOT NULL)` | `episode_id → episodes(id)` `ON DELETE CASCADE` | Bounded `watched_s`, `watched_ns`; preserves watched specials and historical viewings regardless of future air dates |
| `portable_preferences` | Portable preferences | `PK (singleton INT NOT NULL)` | Singleton row (`singleton = 1`), updated in place | Valid enums (`theme`, `language`, 6 `LIST`/`GRID` modes), booleans (`0`/`1`), `lead_days IN (0,1,3,7)`; `keep_portable_preferences` trigger blocks deletion |
| `retained_media` | Imported retention (D-02 Option A) | `PK (media_id, reason)` | `media_id → media(id)` `ON DELETE CASCADE` | `source_version IN (1,2,3)`; `reason IN ('METADATA_ONLY','POSITIVE_SERIES_RUNTIME')`; insert/update triggers enforce `POSITIVE_SERIES_RUNTIME` only on `SERIES` with non-NULL `runtime_minutes` |
| `release_events` | Derived records (R-11) | `id INTEGER PK AUTOINCREMENT`; partial `UNIQUE` indexes per event target (`movie`, `season`, `episode`) | `(media_id, VIRTUAL required_media_kind) → media(id, kind)` `ON DELETE CASCADE`; `season_id → seasons(id)` `ON DELETE CASCADE`; `episode_id → episodes(id)` `ON DELETE CASCADE` | Valid `event_type` & target-column NULL shape; bounded `event_day`; insert/update triggers verify `season_id` belongs to `media_id` and `episode_id` belongs to `season_id`; partial unique indexes guarantee at most one event per local target regardless of alias count |
| `season_cache_state` | Disposable technical cache (R-07) | `PK (season_id INT NOT NULL)` | `season_id → seasons(id)` `ON DELETE CASCADE` | `language IN ('ENGLISH','ITALIAN')`; bounded `(fetched_s, fetched_ns)`; left empty on init/import (never fabricated) |
| `restore_state` | Technical fencing state (R-08) | `PK (singleton INT NOT NULL)` | Singleton row (`singleton = 1`), survives replacement | `generation >= 0`, `revision >= 0`; `keep_restore_state` trigger blocks deletion |
| `foundation_media_items` | Temporary M1.0 shell state | `PK (id TEXT NOT NULL)` | Independent temporary table (to be retired in M2/M3) | Upgraded to `STRICT` with bounded `(updated_s, updated_ns)`; cleared by replacement |

### Relationship Overview

- `media (id, kind)` is the stable local root for both portable metadata and personal facts, owning `1..N` aliases in `media_aliases`, `0..100` ordered rows in `media_genres`, and optional `0..1` rows in `library_membership`, `favorites`, `ratings`, `movie_viewing` (movies only), and `series_completion` (series only).
- `abandoned_series` depends on **both** `library_membership(media_id)` and `media(id, 'SERIES')`, enforcing that abandonment exists only for library-member series and vanishes automatically if library membership is removed.
- `seasons` belong immutably to `media(id, 'SERIES')`; `episodes` belong immutably to `seasons(id, is_known_empty = 0)`; `episode_viewing` attaches `0..1` watch instant to each `episodes(id)`.
- `season_cache_state` attaches disposable fetch freshness independently to `seasons(id)` without coupling cache freshness to `seasons.declared_count` or `seasons.is_known_empty`.

---

## 5. Exact Temporal, Numeric & Unicode Storage Strategy

- **Instants (`R-01`, `R-12`):** Stored as paired `INTEGER` columns `(*_s, *_ns)` representing signed floor `Int64` epoch seconds in `[-31_557_014_167_219_200, 31_556_889_864_403_199]` and `Int32` nanoseconds in `[0, 999_999_999]`. Zero `Double`, `REAL`, or `Foundation.Date` columns exist in the portable schema. SQL ordering uses `(s, ns, id)` (exact chronological order across pre-epoch negative seconds, 0/3/6/9 fractional digits, and 1-nanosecond deltas).
- **Civil dates (`R-12`):** Stored as exact signed `Int64` `epochDay` in `[-365_243_219_162, 365_241_780_471]`, matching M1.1 `CivilDate` and Java `LocalDate` extended Gregorian ranges with native integer chronological ordering.
- **Unicode scalar sequences (`R-12`):** Portable text columns (`media.title`, `original_title`, `overview`, `poster_url`, `media_genres.name`, `seasons.name/overview/poster_url`, `episodes.title/overview/still_url`) are stored as raw UTF-8 `BLOB`s (`Data(exactText.string.utf8)`). SQLite `BLOB` equality and ordering compare exact UTF-8 bytes without locale collation or Unicode normalization, keeping NFC (`\u{00E9}`) and NFD (`e\u{0301}`) distinct and preserving supplementary scalars (`\u{1F3A5}`) and embedded NUL (`\u{0}`).
- **Exact integers (`R-15`):** `STRICT` `INTEGER`/`INT` columns store 64-bit signed integers verbatim (`Int64.max == 9223372036854775807` verified with `typeof() == 'integer'`) and reject `REAL` fractions (`1.5`), non-numeric strings, blobs, `Int64.max + 1` (`9223372036854775808`), and the v3 schema ceiling (`9223372036854776000`). No unconditional 100,000-row v3 cardinality cap is imposed on `episodes` or `episode_viewing`, enabling valid legacy v1/v2 imports up to 500,000 rows under D-02 Option A.

---

## 6. Persistence Boundaries & Future Replacement Cleanup Policy

| Boundary Class | Location / Tables | Replacement (`BACKUP-005` / `R-05`) Policy |
|---|---|---|
| Portable personal data | `library_membership`, `abandoned_series`, `favorites`, `ratings`, `movie_viewing`, `series_completion`, `episode_viewing` | Cleared via `DELETE FROM media` cascade and rebuilt atomically inside `AppDatabase.replace` |
| Associated metadata | `media`, `media_aliases`, `media_genres`, `seasons`, `episodes` | Cleared via `DELETE FROM media` cascade and rebuilt atomically |
| Imported retention state | `retained_media` | Cleared via `DELETE FROM media` cascade and repopulated from the newly restored plan |
| Portable preferences | `portable_preferences` | Replaced in place (`UPDATE ... WHERE singleton = 1`) inside the same transaction |
| Derived records | `release_events` | Cleared explicitly before `DELETE FROM media` (`PortableStore.clearPortableAndTechnicalTables`) and reconstructed locally without network calls |
| Disposable technical state | `season_cache_state`, `foundation_media_items`, `restore_state` | `season_cache_state` and `foundation_media_items` cleared in the same transaction; `restore_state` is never deleted (generation advances by `+2` across entry/exit) |
| Device-local settings & credentials | `AppSettingsStore` (`UserDefaults`: onboarding, future font scale & local notification enablement), `KeychainTokenStore` (`Keychain`: TMDB bearer token) | Outside SQLite; untouched by portable replacement or rollback |

---

## 7. D-02 Option A Durable Retention Model

- `retained_media (media_id, source_version, reason)` durably records typed non-reexportable retention facts (`METADATA_ONLY`, `POSITIVE_SERIES_RUNTIME`) with source backup version (`1`, `2`, `3`) rather than a transient boolean flag.
- Ordinary disposable cached titles (inserted with `retention: nil`) are never entered into `retained_media`; `PortableStore.pruneDisposableCacheMedia(_:)` deletes disposable cache media lacking personal facts while leaving `retained_media` untouched.
- `PortableStore.exportEligibilityInputs(_:)` evaluates live committed state for downstream M1.3/M1.4 export-eligibility checks:
  - `metadataOnlyMedia`: `retained_media` rows with `reason = 'METADATA_ONLY'` that **still** have zero personal facts across membership, favorites, ratings, movie viewing, series completion, abandonment, and episode viewing (dynamically clearing once a user adds a personal fact).
  - `positiveSeriesRuntimes`: all `SERIES` rows with `runtime_minutes IS NOT NULL`, paired with their `RuntimeMinutes` and optional `sourceVersion`.
  - `recordCounts`: live counts across all 9 portable arrays (`media`, `seasons`, `episodes`, `library`, `movieProgress`, `seriesProgress`, `abandonedSeries`, `episodeProgress`, `ratings`), detecting legacy `> 100,000` episode/progress counts without ever truncating or discarding stored rows.

---

## 8. Transactions, Observation & Generation Fencing (`R-08`)

- **Snapshots & observation:** `DatabasePool` WAL mode gives readers consistent point-in-time snapshots across concurrent commits. `AppDatabase.observe(_:)` uses `ValueObservation.tracking` so observers receive only committed snapshots and never observe uncommitted or rolled-back writes.
- **Process-local vs persisted restore coordination:**
  - Process-local: `RestoreAdmission` actor immediately rejects overlapping `replace` attempts with `PersistenceError.restoreActive` without blocking on the writer queue and exposes `isRestoreActive()`.
  - Persisted: `restore_state.generation` uses even values for idle state and odd values for an active replacement, plus monotonic `restore_state.revision` incremented on every committed `write` and successful `replace`.
- **Two-phase admission on single writer:** `AppDatabase.replace` holds the single GRDB writer via `asyncWriteWithoutTransaction`:
  1. **Admission transaction** commits `generation = generation + 1` (odd). Readers immediately see `restoreActive` via `captureFence()` while still reading the pre-replacement committed data.
  2. **Replacement transaction** checks `WriteFence` (generation, optional language, optional revision) inside the transaction, executes `updates(db)`, and commits `generation = generation + 1, revision = revision + 1`.
  3. **Rollback exit:** If the replacement transaction fails (including late constraint violations or deferred FK violations at commit), all portable, preference, retention, derived, and technical mutations roll back completely, and the `catch` block advances `generation = generation + 1` to the next even number (`+2` total, `revision` unchanged). Every fence issued before or during the failed attempt is permanently invalidated (`PersistenceError.staleGeneration`).
  4. **Crash recovery:** `AppDatabase.init` advances any persisted odd generation to the next even number on reopen without altering any user facts.
- **In-transaction fencing:** `AppDatabase.write(expecting:_:)` checks `WriteFence` (`generation`, `language`, `revision`) exclusively **inside** `writer.write`, preventing queued stale operations (including future M4 locale-aware metadata writes and M2 conditional Undo) from committing merely because their fence matched before acquiring the writer.

---

## 9. Index Inventory, Query Plans & Populated-Database Measurements (`R-06`)

Executed via `python3 docs/run-reports/verify-m1-persistence.py` against `PortableSchema.swift` on macOS `26.7.3` (`x86_64`), Python `3.9.6`, SQLite `3.51.0` (matching iOS `26.5` Simulator `libsqlite3.dylib` `3.51.0`). Additional `EXPLAIN QUERY PLAN` assertions execute inside `BingeeTests` (`PersistenceTests.freshDatabaseInitializesAllExpectedTablesAndIndexPlans`) directly on the iOS Simulator SQLite runtime.

### 9.1 Index Inventory (Production Schema)

- **Constraint-backed unique/PK indexes (19):** `abandoned_series(media_id)`, `episode_viewing(episode_id)`, `episodes(source, external_id)`, `episodes(season_id, position)`, `favorites(media_id)`, `library_membership(media_id)`, `media(id, kind)`, `media_aliases(source, kind, external_id)`, `media_genres(media_id, position)`, `movie_viewing(media_id)`, `portable_preferences(singleton)`, `ratings(media_id)`, `release_events_unique_movie(media_id) WHERE event_type='MOVIE_RELEASE'`, `release_events_unique_season(season_id) WHERE event_type='SEASON_PREMIERE'`, `release_events_unique_episode(episode_id) WHERE event_type='EPISODE_AIRING'`, `restore_state(singleton)`, `retained_media(media_id, reason)`, `season_cache_state(season_id)`, `seasons(source, external_id)`, `seasons(media_id, position)`, `seasons(id, is_known_empty)`, `series_completion(media_id)` (plus temporary `foundation_media_items_chronology` on the M1.0 shell table).
- **Explicit non-unique indexes (2, empirically justified below):**
  - `media_aliases_owner` on `media_aliases(media_id)` (alias-set retrieval & media FK deletion path).
  - `episode_viewing_chronology` on `episode_viewing(watched_s, watched_ns, episode_id)` (exact chronological ordering without temp B-tree sort).
- **Omitted redundant prefix indexes (`R-06`):** Single-column `seasons(media_id)` and `episodes(season_id)` indexes present in Android Room 9 are intentionally omitted because `UNIQUE (media_id, position)` and `UNIQUE (season_id, position)` already serve both parent lookups and FK deletion paths.

### 9.2 Populated-Database Workloads & Size Measurements

| Metric | Large Library Workload | Legacy Over-v3 Stress Workload |
|---|---|---|
| Media (`SERIES` / `MOVIE`) | `2,000` (`500` / `1,500`) | `12,500` (`2,000` / `10,500`) |
| Aliases / Genres | `2,400` / `4,000` | `15,000` / `25,000` |
| Seasons / Episodes | `3,000` / `36,000` | `10,000` / `120,000` |
| Episode Viewings | `31,500` | `105,000` |
| Library / Abandoned / Favorites / Ratings | `1,600` / `57` / `666` / `500` | `10,000` / `228` / `4,166` / `3,125` |
| Movie Viewings / Series Completions / Retained / Release Events | `750` / `62` / `100` / `1,000` | `5,250` / `250` / `625` / `1,000` |
| Population + Commit Time | `0.280 s` | `0.837 s` |
| Checkpointed Size (WAL truncated) | `5,169,152` bytes (`4.93 MiB`) | `19,046,400` bytes (`18.16 MiB`) |
| Compacted (`VACUUM`) — Production Indexes | `4,894,720` bytes (`4.67 MiB`) | `17,948,672` bytes (`17.12 MiB`) |
| Compacted — If Redundant `seasons(media_id)` + `episodes(season_id)` Added | `5,304,320` bytes (**`+409,600` bytes saved**) | `19,361,792` bytes (**`+1,413,120` bytes saved**) |
| Compacted — Without `episode_viewing_chronology` | `4,423,680` bytes (`-471,040` bytes) | `16,220,160` bytes (`-1,728,512` bytes) |
| Compacted — Constraint Indexes Only (also without `media_aliases_owner`) | `4,395,008` bytes (`-28,672` bytes) | `16,064,512` bytes (`-155,648` bytes) |

### 9.3 Representative `EXPLAIN QUERY PLAN` & Median Timings (50 iterations)

| Access Path | `EXPLAIN QUERY PLAN` | Large Library (36k ep) | Legacy Stress (120k ep) |
|---|---|---|---|
| Qualified identity (`media_aliases`) | `SEARCH media_aliases USING INDEX sqlite_autoindex_media_aliases_1 (source=? AND kind=? AND external_id=?)` | `17.5 us` | `22.1 us` |
| Alias set (`media_aliases` with `media_aliases_owner`) | `SEARCH media_aliases USING INDEX media_aliases_owner (media_id=?)` | `19.2 us` | `24.4 us` |
| Alias set *(ablation: without `media_aliases_owner`)* | `SCAN media_aliases` | `131.1 us` | `807.8 us` |
| Seasons by parent (`ORDER BY position`) | `SEARCH seasons USING INDEX sqlite_autoindex_seasons_2 (media_id=?)` | `32.7 us` | `32.3 us` |
| Season by qualified ref | `SEARCH seasons USING INDEX sqlite_autoindex_seasons_1 (source=? AND external_id=?)` | `21.9 us` | `24.0 us` |
| Episodes by parent (`ORDER BY position`) | `SEARCH episodes USING INDEX sqlite_autoindex_episodes_2 (season_id=?)` | `45.4 us` | `45.1 us` |
| Episode by qualified ref | `SEARCH episodes USING INDEX sqlite_autoindex_episodes_1 (source=? AND external_id=?)` | `25.2 us` | `27.1 us` |
| Ordered genres (`ORDER BY position`) | `SEARCH media_genres USING INDEX sqlite_autoindex_media_genres_1 (media_id=?)` | `23.0 us` | `26.6 us` |
| Personal rating lookup | `SEARCH ratings USING INDEX sqlite_autoindex_ratings_1 (media_id=?)` | `17.7 us` | `20.6 us` |
| Episode chronology top-100 (`with episode_viewing_chronology`) | `SCAN episode_viewing USING COVERING INDEX episode_viewing_chronology` | `91.5 us` | `78.2 us` |
| Episode chronology top-100 *(ablation: without index)* | `SCAN episode_viewing` + `USE TEMP B-TREE FOR ORDER BY` | `12,351.2 us` | `43,869.6 us` |
| Membership delete (`DELETE FROM library_membership`) | `SEARCH library_membership ...` + `SEARCH abandoned_series USING COVERING INDEX ...` | *(write plan)* | *(write plan)* |
| Season / episode delete (`DELETE FROM seasons/episodes`) | Indexed `seasons`/`season_cache_state`/`episodes`/`episode_viewing` + `SCAN release_events` (partial unique indexes cannot cover unrestricted FK cascades; replacement clears `release_events` first, and M6 will measure calendar-populated delete paths before adding any non-partial index) | *(write plan)* | *(write plan)* |

---

## 10. Regression Traceability (`R-01`–`R-15`)

| Risk | M1.2 Persistence Coverage | Tests / Verification |
|---|---|---|
| **R-01** | Signed `(epochSeconds, nanoseconds)` storage and SQL ordering on `movie_viewing`, `episode_viewing`, `ratings`, `favorites`, `library_membership`, `foundation_media_items` | `PortableRecordTests.exactInstantsCivilDaysUnicodeAndInt64BoundariesSurviveStorageAndSorting` (includes `2026-06-01T12:00:00Z` vs `.125Z`, negative epochs, 1ns diffs) |
| **R-03** | Canonical TMDB IDs in independent namespaces, alias deduplication, and durable typed D-02 Option A retention (`METADATA_ONLY`, `POSITIVE_SERIES_RUNTIME`, legacy >100k counts) distinct from disposable cache | `PortableRecordTests.aliasesResolveOncePerTypeAndIndependentNamespacesCoexist`, `PortableRecordTests.retentionDistinguishesCacheSurvivesReopenMigrationAndResolvesDynamically` |
| **R-04** | `PRAGMA foreign_keys = ON` on every connection, `STRICT` tables, `CHECK` constraints, composite FKs with virtual columns, immutability & parent triggers | `PersistenceTests.rejectsInvalidDirectSQL` (82 parameterized direct-SQL cases), `verify-m1-persistence.py` (47 direct-SQL cases) |
| **R-05** | Sentinel coverage across all portable, retention, derived (`release_events`), and technical (`season_cache_state`, `foundation_media_items`) tables cleared by `clearPortableAndTechnicalTables`; late failure rollback restores 100% of rows and preferences while leaving `AppSettingsStore` (`UserDefaults`) untouched | `PersistenceTransactionTests.failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites` |
| **R-06** | No redundant `seasons(media_id)` or `episodes(season_id)` prefix indexes; `EXPLAIN QUERY PLAN` + populated-DB size & ablation benchmarks | `PersistenceTests.freshDatabaseInitializesAllExpectedTablesAndIndexPlans`, `verify-m1-persistence.py` |
| **R-07** | Coverage (`seasons.declared_count`, `is_known_empty`, stored rows) modeled separately from freshness (`season_cache_state`); deferred FK prevents known-empty + episodes at commit while allowing compound writes; zero fabricated freshness | `PortableRecordTests.coverageRequiresExplicitEmptyEvidenceAndChecksAtCommit` |
| **R-08** | Process-local `RestoreAdmission` + persisted odd/even `restore_state.generation` + `revision` + `language` checked inside write transactions; stale writes invalidated on both successful and rolled-back replacements; crash recovery on reopen | `PersistenceTransactionTests.failedAndSuccessfulReplacementInvalidateDelayedAndQueuedWrites`, `languageAndRevisionAreComparedInsideTheMutation`, `reopenRecoversAnInterruptedAdmissionWithoutTouchingFacts` |
| **R-11** | `release_events` keyed by local target via partial unique indexes (`movie`, `season`, `episode`) + composite kind FK + parent triggers so multiple aliases cannot duplicate a release event | `PortableRecordTests.aliasesResolveOncePerTypeAndIndependentNamespacesCoexist`, `PersistenceTests.rejectsInvalidDirectSQL` |
| **R-12** | Raw UTF-8 `BLOB` storage preserving NFC/NFD, supplementary scalars, and NUL; Java-compatible extended `PortableInstant` & `CivilDate` ranges verified across SQLite round trips and sorting | `PortableRecordTests.exactInstantsCivilDaysUnicodeAndInt64BoundariesSurviveStorageAndSorting` |
| **R-15** | Exact `Int64.max` (`9223372036854775807`) stored as SQLite `integer` on `media_genres.genre_id`, `media_aliases`, `seasons`, and `episodes`; `9223372036854775808` and v3 schema ceiling `9223372036854776000` rejected by `STRICT` | `PersistenceTests.rejectsInvalidDirectSQL`, `PortableRecordTests.exactInstantsCivilDaysUnicodeAndInt64BoundariesSurviveStorageAndSorting` |

---

## 11. Executed Commands, Build Results & Test Outcomes

### 11.1 Clean Native Builds (Generic iOS Simulator, `CODE_SIGNING_ALLOWED=NO`)

| Scheme | Config | Exit | Swift Warnings | Other Warnings | Result |
|---|---|---|---|---|---|
| `Bingee` | Debug | `0` | `0` | 1× expected `appintentsmetadataprocessor` (no `AppIntents.framework`) | **BUILD SUCCEEDED** |
| `BingeeWidgets` | Debug | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| `Bingee` | Release | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| `BingeeWidgets` | Release | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |

### 11.2 Unit & UI Test Runs (`BingeeTests` + `BingeeUITests`, `-parallel-testing-enabled NO`)

| Simulator (`iOS 26.5` `23F77`) | Command | Exit | Declarations | Individual Executions | Suite Breakdown |
|---|---|---|---|---|---|
| `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`) | `xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -parallel-testing-enabled NO` | `0` | `38/38` passed (`0` failed, `0` skipped) | `187` passed (`6` parameterized tests = `155` runs) | `BingeeBootstrapTests` `5/5` (`0.393s`), `PersistenceTests` `3/3` (`1.215s`, `82` SQL cases), `PersistenceTransactionTests` `5/5` (`0.415s`), `PortableDomainTests` `9/9` (`0.034s`), `PortableRecordTests` `5/5` (`0.801s`), `PortableTimeTests` `9/9` (`0.225s`), `BingeeUITests` `2/2` (`42.685s`) |
| `iPad (A16)` (`94A513A1-186A-461E-8421-D3126E503F89`) | `xcodebuild test-without-building -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=94A513A1-186A-461E-8421-D3126E503F89' -parallel-testing-enabled NO` | `0` | `38/38` passed (`0` failed, `0` skipped) | `187` passed (`6` parameterized tests = `155` runs) | `BingeeBootstrapTests` `5/5` (`1.435s`), `PersistenceTests` `3/3` (`5.204s`), `PersistenceTransactionTests` `5/5` (`1.029s`), `PortableDomainTests` `9/9` (`0.016s`), `PortableRecordTests` `5/5` (`3.568s`), `PortableTimeTests` `9/9` (`0.049s`), `BingeeUITests` `2/2` (`52.304s`) |

### 11.3 Additional Verification Commands

| Check | Command | Outcome |
|---|---|---|
| Host SQLite DDL, WAL & R-06 benchmark | `python3 docs/run-reports/verify-m1-persistence.py` | **PASS** — 47 rejected SQL mutations, WAL snapshot/rollback verified, both workloads measured |
| Immutable bootstrap integrity | `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` | **PASS** — `Verified 77 packaged files.` |
| Diff hygiene | `git -c core.autocrlf=false diff --check` | **PASS** — exit `0` |
| Static SwiftData / unsafe concurrency audit | `grep -rnE "import SwiftData\|ModelContainer\|PersistedMediaItem\|io\.github\.cydoniancitizen\|@unchecked\|nonisolated\(unsafe\)\|@preconcurrency" Bingee BingeeTests BingeeUITests BingeeWidgets Config Bingee.xcodeproj/project.pbxproj` | **PASS** — `0` matches |

---

## 12. Remaining Limitations, Deferred Responsibilities & M1.3 Readiness

- **Not yet implemented (deferred per plan):**
  - **M1.3 Backup Codec:** Bounded UTF-8 JSON scanner/parser (`≤ 52,428,800` bytes), exact non-`Double` numeric conversion (`1e0`, `1.0`, `R-15`), duplicate JSON member / unpaired surrogate rejection, structural + relational validator (`BACKUP-001`/`002`), canonical compact v3 writer (`BACKUP-003`), full fixture + `generate.py --boundary` suite.
  - **M1.4 Restore & Conformance:** Full restore orchestrator, immutable preview plan, D-02 Option A pre-commit import-only confirmation and lossless export blocking, and cross-platform conformance legs **`CONF-A`–`CONF-F`** (note: persistence-only rollback/fencing tests cover only the persistence slice of `CONF-F`, not full `CONF-F` completion).
  - **M2–M8:** Feature tracking mutations & conditional Undo (`R-13`), rich TMDB details cache (`R-02`) & network refresh (`M4`), History & Statistics (`M5`), Release Calendar UI/refresh & Notification claims (`M6`, `R-09`), TV Time provenance & WidgetKit (`M7`, `R-10`), and retirement of temporary `foundation_media_items` shell table (`M2`/`M3`).
- **Pending environment gates:** Actual runtime execution on older **iOS 17 / iOS 18** simulators/devices and final **ARM64 / Xcode 27.2** verification (per D-01) remain **PENDING**. All cross-platform conformance routes **`CONF-A`–`CONF-H`** remain **PENDING**.
- **Readiness Verdict:** **M1.2 (`M1.03` & `M1.04`) COMPLETE.** The GRDB persistence schema, typed domain mappings, D-02 retention model, and transactional generation fencing are verified and ready for **M1.3 Backup Codec**.
