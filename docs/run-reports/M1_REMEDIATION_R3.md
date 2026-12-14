# M1.6-R3 · Export Eligibility, Database Indexing and Codec Consistency

M1 remains open for independent review. This remediation pass closes the remaining export-eligibility, `release_events` indexing, and codec/preview consistency findings across M1.03, M1.08, M1.09, M1.10, M1.A2, and M1.A3. Both original audit reports ([first audit](M1.6-evidence/prior.md) and [second audit](M1_INDEPENDENT_AUDIT.md)) and all historical reproduction evidence remain preserved byte for byte ([audit hashes](M1_REMEDIATION_R3-evidence/audit-reports.sha256)).

**Resolved in R3, pending independent review** — `IA-07 / M16-F02` (P2), `IA-05 / M16-F03` (P2), and `M16-F06` (P3). Status updates are recorded in the [active finding registry](../../IMPLEMENTATION_PLAN.md#active-independent-m1-findings).

| Run | Declarations | Executions passed | Failed / skipped | 5-min Perf Test | IA-01 (6,250 favs) |
|---|---:|---:|---:|---:|---:|
| [Debug](M1_REMEDIATION_R3-evidence/Debug.json) · [log](M1_REMEDIATION_R3-evidence/Debug.txt) | 118 + 2 UI | 301 / 301 | 0 / 0 | 133.242 s | 39.739 s |
| [Optimized Release](M1_REMEDIATION_R3-evidence/Release.json) · [log](M1_REMEDIATION_R3-evidence/Release.txt) | 118 + 2 UI | 301 / 301 | 0 / 0 | 16.357 s | 3.586 s |
| [Release without artifact output](M1_REMEDIATION_R3-evidence/no-output.json) · [log](M1_REMEDIATION_R3-evidence/no-output.txt) | 118 | 299 / 299 | 0 / 0 | 16.017 s | 3.144 s |

All 4 clean simulator builds (`Bingee` and `BingeeWidgets` × Debug and Release) succeeded with zero Swift compiler warnings ([build summaries](M1_REMEDIATION_R3-evidence/)). All 8 representative `CONF-A–D` artifacts matched the sealed bytes in both Debug and Release ([Debug compare](M1_REMEDIATION_R3-evidence/Debug-compare.txt), [Release compare](M1_REMEDIATION_R3-evidence/Release-compare.txt)). The immutable bootstrap verifier confirmed all 77 files ([bootstrap check](M1_REMEDIATION_R3-evidence/bootstrap.txt)).

---

## 1. Active finding registry and reconciliation

The two independent audits used distinct identifier namespaces (`IA-01…IA-10` in the second audit vs `M16-F01…M16-F07` in the preserved first audit). The active registry in `IMPLEMENTATION_PLAN.md` maps the R3 scope as follows:

| Active finding ID | Severity | Scope & reconciliation | Post-R2 / pre-R3 tree state (`328a865c`) | R3 disposition |
|---|---|---|---|---|
| **IA-07 / M16-F02** | P2 | Superseded/incomplete export-eligibility API (`ExportEligibilityInputs`, `exportEligibilityInputs`, `BackupExportEligibilityEvaluator.evaluate(inputs:)`) and conflated import-only vs temporary clock status. | Obsolete APIs and `BackupDiagnostics` separation had already landed in commits `9b65d0d` and `257007a`; however, commit `59788b2` introduced an internal `measureByteLimit: Bool = true` opt-out on `BackupExportEligibilityEvaluator.evaluate` and `BackupGraphValidator.validateForExport` that could produce an unmeasured `BackupExportEligibility(blockingReasons: [])` (`isExportable == true`) and left `encodeWithSnapshot`'s returned `estimatedEncodedBytes` as `nil`. | **Resolved in R3.** Removed `measureByteLimit` opt-out from both APIs; kept single-pass encoding via non-eligibility `PreparedExportGraph` + `NonByteEvaluation`; verified full test matrix. |
| **IA-05 / M16-F03** | P2 | Unconditional `ON DELETE CASCADE` lookups on `release_events(media_id, season_id, episode_id)` performing full `SCAN release_events` despite partial unique indexes. | Migration `v3_release_event_indexes` and `ReleaseEventIndexR3Tests.swift` had already landed in commit `9b65d0d`, but before/after SQLite query plans, 20k-episode deletion timing, R-06 dense-event storage overhead, and direct v3 SQL integrity probes had not been measured and sealed. | **Resolved in R3.** Confirmed `v3_release_event_indexes` migration, preserved partial unique indexes, reproduced before/after plans and 319× cascade speedup, updated R-06 measurements, and verified 29/29 direct SQL rejection probes on v3. |
| **M16-F06** | P3 | Codec-level D-02.3 edges and preview consistency: implicit source `exportedAt` default on direct codec encode, skipped byte measurement when cutoff blocks, custom limit forwarding, and 3 omitted parse-only normalization presenter notices. | Explicit `exportedAt`, combined cutoff+byte measurement, clamped custom-limit forwarding across all 4 `BackupCodec.importBackup*` overloads, localized descriptions for all 7 normalizations and all 8 blockers, and `ExportEligibilityAndCodecR3Tests.swift` had already landed in commits `9b65d0d`..`328a865c`, minus the `measureByteLimit` seam above and explicit `encodeWithSnapshot` verified-byte assertion. | **Resolved in R3.** Closed the remaining `measureByteLimit` seam, verified `encodeWithSnapshot` returns `estimatedEncodedBytes == data.count`, and verified all codec, custom-limit, clock-recovery, and presenter regressions. |

---

## 2. Post-R2 baseline and source snapshot

- **Git HEAD:** `328a865c66fc60e612f17e5eaee7b1633c997606` (branch `main`, containing `9b65d0d` plus 16 subsequent fix/refactor commits `84acac8`…`328a865`).
- **Pre-R3 dirty working tree:** `BingeeTests/Backup/BackupExportAndEligibilityTests.swift` (pre-existing local split of nested `#require` calls) and pre-existing CRLF diffs on `docs/run-reports/M1_REMEDIATION_R1-evidence/{beforeOnone,retry}.bt` (preserved untouched).
- **Pre-R3 source manifest (96 files under `Bingee*` and `Config`):** [PRE_R3_SHA256SUMS](M1_REMEDIATION_R3-evidence/PRE_R3_SHA256SUMS) (SHA-256 `d81ef342fe331b7e6aed6904a6af63b485f570c6cf81063c37a22b765a8416bb`).
- **Final R3 source manifest (96 files under `Bingee*` and `Config`):** [SWIFT_SOURCE_SHA256SUMS](M1_REMEDIATION_R3-evidence/SWIFT_SOURCE_SHA256SUMS) (SHA-256 `a9b49a7057709cd514c0a9588f7a870a7002a448843176b42386d270ab83cbdd`).
- **Files modified during this R3 verification pass (3 code/test files):**
  - `Bingee/Data/Backup/BackupGraphValidator.swift` — added `PreparedExportGraph` (carries no `BackupExportEligibility`), split `prepareExportGraph(_:exportedAt:)` from `validateForExport(_:exportedAt:maxEncodedBytes:)`, and removed `measureByteLimit: Bool`.
  - `Bingee/Data/Backup/CanonicalBackupV3Encoder.swift` — removed `measureByteLimit: Bool` from `BackupExportEligibilityEvaluator.evaluate(...)`, introduced `fileprivate struct NonByteEvaluation` + `evaluateNonByte` / `finishEvaluation`, updated `CanonicalBackupV3Encoder.encode` and `encodeWithSnapshot` so exportable graphs still serialize once while returning verified `estimatedEncodedBytes == data.count` and blocked paths evaluate non-byte blockers once plus byte measurement once.
  - `BingeeTests/Backup/ExportEligibilityAndCodecR3Tests.swift` — added explicit assertion verifying `CanonicalBackupV3Encoder.encodeWithSnapshot` matches `BackupCodec.validateForExport` and returns `estimatedEncodedBytes == data.count` at exact configured byte limits.

### Per-finding reproduction and root-cause matrix

| Finding | Original audit reproduction | Current reproduction result | Root cause & minimal correction | Affected files & symbols | Relationship to R0–R2 |
|---|---|---|---|---|---|
| **IA-07 / M16-F02** | `PortableStore.exportEligibilityInputs` + `BackupExportEligibilityEvaluator.evaluate(inputs:)` counted disposable cache rows, ignored D-02.3 UTC+14 cutoff, and omitted canonical byte measurement; `BackupExportEligibility.isImportOnly` returned true for temporary cutoff alone. | Zero references remain to `ExportEligibilityInputs`, `exportEligibilityInputs`, or `evaluate(inputs:)` (`grep` = 0 hits). `BackupExportService.evaluateExportEligibility()` agrees with `exportCanonicalV3()` across disposable cache, 50,000/50,001 media boundary, 100,001 legacy counts, metadata-only, positive series runtime, cutoff, and byte ceiling. Internal `measureByteLimit: Bool` seam introduced post-R2 (`59788b2`) was still present. | Removed `measureByteLimit: Bool` from `BackupExportEligibilityEvaluator.evaluate` and `BackupGraphValidator.validateForExport` so no eligibility API can mark an unmeasured graph exportable. | `PortableStore.swift`, `CanonicalBackupV3Encoder.swift` (`BackupExportEligibilityEvaluator`, `CanonicalBackupV3Encoder`), `BackupGraphValidator.swift` (`PreparedExportGraph`, `validateForExport`), `BackupExportService.swift`, `BackupDiagnostics.swift`, `ExportEligibilityAndCodecR3Tests.swift`. | Completes R0's mandatory authoritative byte measurement by ensuring no secondary or partial eligibility API can bypass byte checks or disagree with live export. |
| **IA-05 / M16-F03** | `M1.6-evidence/sql.py` and `adversarial_sql_probe.py`: `DELETE FROM media/seasons/episodes WHERE id = 1` showed `SCAN release_events`; deleting 2,000 of 20,000 episodes with 20,000 release events took 3,201.8 ms. | Re-executed against production DDL at `v2_media_integrity` (before v3) vs `v3_release_event_indexes` (after v3) on SQLite 3.51.0: all 7 `release_events` cascade/lookup plans changed from `SCAN release_events` to `SEARCH release_events USING [COVERING] INDEX release_events_{media,season,episode}`; 2,000-episode cascade delete dropped from **4,728.77 ms** median to **14.81 ms** median (**319× faster**). | SQLite cannot use partial unique indexes (`WHERE event_type = …`) for unconditional `ON DELETE CASCADE` FK probes. Appended non-destructive migration `v3_release_event_indexes` creating nonpartial leading-column indexes on `(media_id)`, `(season_id)`, and `(episode_id)` while preserving all 3 partial unique indexes and all `v2_media_integrity` constraints. | `PortableSchema.swift` (`releaseEventIndexMigration`, `releaseEventIndexSQL`), `AppDatabase.swift` (`migrator`), `ReleaseEventIndexR3Tests.swift`, `PersistenceTests.swift`. | Appends cleanly after R2's `v2_media_integrity` without modifying `v0`, `v1`, or `v2`; all 29 R2 direct SQL integrity probes still pass on v3. |
| **M16-F06** | Direct `BackupCodec.exportCanonicalV3(snapshot)` defaulted `exportedAt` to source snapshot's historical timestamp; byte measurement was skipped while cutoff blocked; `importBackup` used hardcoded 50 MiB instead of custom `maxBytes`; `BackupPreviewPresenter` omitted text for `nonCanonicalNumericCount`, `nonCanonicalInstantCount`, and `legacyGenreIdentityOmittedCount`. | Verified in `ExportEligibilityAndCodecR3Tests`: explicit `exportedAt` required on all codec export APIs; combined cutoff + byte-limit blockers reported simultaneously; all 4 `BackupCodec.importBackup*` overloads clamp and forward `maxBytes`; all 7 normalizations and all 8 blockers localize in EN and IT. | Closed remaining `measureByteLimit` seam and verified `encodeWithSnapshot` produces measured `estimatedEncodedBytes == data.count`. No further codec or presenter gaps found. | `CanonicalBackupV3Encoder.swift` (`BackupCodec`, `CanonicalBackupV3Encoder`, `BackupExportEligibilityEvaluator`), `BackupGraphValidator.swift`, `BackupDiagnostics.swift`, `BackupPreviewPresentation.swift`, `Localizable.xcstrings`, `ExportEligibilityAndCodecR3Tests.swift`. | Extends R0's custom-ceiling and temporary-vs-structural separation cleanly across direct codec and presenter boundaries. |

---

## 3. Authoritative export eligibility and removed obsolete APIs

- **Removed obsolete APIs (confirmed 0 hits in `Bingee/` and `BingeeTests/`):**
  - `PortableStore.ExportEligibilityInputs`
  - `PortableStore.exportEligibilityInputs(_:)`
  - `BackupExportEligibilityEvaluator.evaluate(inputs:)`
  - `measureByteLimit: Bool` opt-out parameter on `BackupExportEligibilityEvaluator.evaluate` and `BackupGraphValidator.validateForExport`
- **Single authoritative architecture:**
  - **Live database eligibility:** `BackupExportService.evaluateExportEligibility()` samples one clock instant, extracts one consistent committed GRDB snapshot via `PortableStore.extractPortableGraph`, validates/filters disposable cache via `BackupGraphValidator.validateForExport`, and evaluates all structural + temporal + canonical-byte rules via `BackupExportEligibilityEvaluator.evaluate`.
  - **Live export execution:** `BackupExportService.exportCanonicalV3()` and `exportCanonicalV3(to:)` delegate to `CanonicalBackupV3Encoder.encodeWithSnapshot`, which validates/filters via `BackupGraphValidator.prepareExportGraph`, checks non-byte blockers once via `BackupExportEligibilityEvaluator.evaluateNonByte`, measures canonical bytes via `finishEvaluation` when blocked (producing the exact same `BackupExportEligibility` as `evaluateExportEligibility()`), or writes directly into bounded `DataByteSink` in a single pass when exportable (attaching `estimatedEncodedBytes: data.count` to the sealed snapshot).
  - **Incoming import plans (R0 preserved):** `BackupGraphValidator.validateImport` evaluates structural v3 representability of the incoming graph (`enforceWatchedDateCutoff: false`, measuring canonical bytes against `max(context.restoreInstant, earliestSafeExportAt)` and clamping caller `maxEncodedBytes` at `BackupLimits.maxEncodedBytes`), independent of any live database rows.
  - **Clear separation of concerns:** `BackupExportEligibility` distinguishes `importOnlyReasons` (`isImportOnly` — drives mandatory pre-commit D-02 acknowledgement) from `temporaryReasons` (`isTemporarilyBlocked` — D-02.3 `.watchedDateCutoff`, never triggers import-only warning and clears automatically when the clock recovers).

---

## 4. Release-event indexing, migration rationale, and R-06 measurements

### Migration `v3_release_event_indexes`

Appended after `v2_media_integrity` in `AppDatabase.migrator` (`v0_foundation_bootstrap` → `v1_portable_persistence` → `v2_media_integrity` → `v3_release_event_indexes`). Previously applied migrations (`v0`, `v1`, `v2`) are untouched.

```sql
CREATE INDEX release_events_media ON release_events (media_id);
CREATE INDEX release_events_season ON release_events (season_id);
CREATE INDEX release_events_episode ON release_events (episode_id);
```

- All three existing partial unique indexes (`release_events_unique_movie`, `release_events_unique_season`, `release_events_unique_episode`) and alias-safe constraints remain intact.
- No redundant prefix indexes were added on `seasons(media_id)` or `episodes(season_id)` (verified by `PersistenceTests.freshDatabaseInitializesAllExpectedTablesAndIndexPlans`).
- Non-destructive index creation alters zero portable rows (`ReleaseEventIndexR3Tests.upgradesFromV2V1AndV0PreserveAllFactsRetentionPruneAndRestore` verifies identical full-database dump before/after upgrade from `v2_media_integrity`, full chain upgrade from `v0`, failed `v2` recovery before `v3`, reopen, retention preservation, partial cache pruning, repeated atomic replacement, `PRAGMA foreign_key_check`, and `PRAGMA integrity_check`).
- All 29 direct SQL integrity probes from R2 still reject invalid mutations on the v3 schema ([v3 SQL probe](M1_REMEDIATION_R3-evidence/sql-v3-probe.txt)).

### Before / after query plans (SQLite 3.51.0)

Source: [r3_index_benchmark.py](M1_REMEDIATION_R3-evidence/r3_index_benchmark.py) · [index-benchmark.json](M1_REMEDIATION_R3-evidence/index-benchmark.json)

| Statement | Before (`v2_media_integrity`) `release_events` plan | After (`v3_release_event_indexes`) `release_events` plan |
|---|---|---|
| `DELETE FROM media WHERE id = 1` | `SCAN release_events` | `SEARCH release_events USING INDEX release_events_media (media_id=?)` |
| `DELETE FROM seasons WHERE id = 40` | `SCAN release_events` | `SEARCH release_events USING COVERING INDEX release_events_season (season_id=?)` |
| `DELETE FROM episodes WHERE id = 1` | `SCAN release_events` | `SEARCH release_events USING COVERING INDEX release_events_episode (episode_id=?)` |
| `DELETE FROM episodes WHERE season_id = 40 AND position <= 2000` | `SCAN release_events` | `SEARCH release_events USING COVERING INDEX release_events_episode (episode_id=?)` |
| `SELECT * FROM release_events WHERE media_id = 1` | `SCAN release_events` | `SEARCH release_events USING INDEX release_events_media (media_id=?)` |
| `SELECT * FROM release_events WHERE season_id = 40` | `SCAN release_events` | `SEARCH release_events USING INDEX release_events_season (season_id=?)` |
| `SELECT * FROM release_events WHERE episode_id = 1` | `SCAN release_events` | `SEARCH release_events USING INDEX release_events_episode (episode_id=?)` |

### Original M16-F03 workload (20,000 episodes + 20,002 release events; delete 2,000 episodes)

| Metric | Before (`v2_media_integrity`) | After (`v3_release_event_indexes`) | Delta |
|---|---:|---:|---:|
| Insert 20k episodes + 20,002 events (median of 3) | 122.40 ms | 140.74 ms | +18.34 ms (+15.0%) |
| Delete 2,000 episodes cascade (median of 3) | **4,728.77 ms** (4,728.8 / 4,689.2 / 4,789.2) | **14.81 ms** (28.9 / 14.8 / 14.3) | **−4,713.96 ms (319× faster)** |
| Remaining episodes / release events | 18,000 / 18,002 (18,000 ep + 1 season + 1 movie) | 18,000 / 18,002 (18,000 ep + 1 season + 1 movie) | Identical; FK & integrity `ok` |
| Pre-delete DB size (checkpointed / VACUUMed) | 2,453,504 B / 2,351,104 B | 3,084,288 B / 2,908,160 B | +630,784 B / +557,056 B |
| Post-delete DB size (VACUUMed) | 2,146,304 B | 2,654,208 B | +507,904 B |
| Per-index storage via `dbstat` (pre-delete) | partial unique: 212,992 B (`ep` 204,800 + `mv` 4,096 + `sn` 4,096) | + nonpartial: **557,056 B** (`media` 167,936 + `season` 184,320 + `episode` 204,800) | Exact match to VACUUM delta |

### Updated R-06 populated-database storage and insertion measurements

| Workload | `release_events` rows | Before v3 (VACUUM) | After v3 (VACUUM) | Index storage cost | Populate time delta |
|---|---:|---:|---:|---:|---:|
| 36k episodes (sparse baseline, M1.2 shape) | 1,000 | 4,915,200 B | 4,960,256 B | +45,056 B (+0.92%) | −12.92 ms (259.4 → 246.5 ms) |
| 36k episodes (dense episode airings) | 37,000 | 6,529,024 B | 7,659,520 B | +1,130,496 B (+17.31%) | +184.10 ms (403.2 → 587.3 ms) |
| 120k episodes (dense episode airings) | 121,000 | 21,147,648 B | 25,157,632 B | +4,009,984 B (+18.96%) | +184.40 ms (1,298.1 → 1,482.5 ms) |

Regression tests (`ReleaseEventIndexR3Tests` and `PersistenceTests`) assert `EXPLAIN QUERY PLAN` (`SEARCH`, never `SCAN release_events`) and integrity rather than wall-clock thresholds.

---

## 5. Codec timestamp, combined blockers, custom limits, and preview consistency

- **Explicit export timestamps:** `CanonicalBackupV3Encoder.encode`, `CanonicalBackupV3Encoder.encodeWithSnapshot`, `BackupCodec.validateForExport`, and both `BackupCodec.exportCanonicalV3` overloads require an explicit `exportedAt: PortableInstant`. New exports use the supplied clock; historical timestamps must be requested explicitly and never alter stored personal civil dates.
- **Combined temporal + byte blockers & custom limits:** `BackupExportEligibilityEvaluator.evaluate` evaluates canonical byte length against `max(exportedAt, earliestSafeExportAt)` even when `.watchedDateCutoff` blocks, reporting both blockers together. All 4 `BackupCodec.importBackup*` overloads, `BackupCodec.validateForExport`, `BackupRestoreService`, and `BackupExportService` clamp caller-supplied byte limits via `min(limit, BackupLimits.maxEncodedBytes)` so test limits can tighten bounds without weakening the 52,428,800-byte protocol ceiling.
- **Preview & diagnostics (`BackupPreviewPresenter` + `Localizable.xcstrings`):** Verified singular and plural EN/IT localization for all 7 `BackupNormalizationSummary` counters (including `nonCanonicalNumericCount`, `nonCanonicalInstantCount`, and `legacyGenreIdentityOmittedCount` previously omitted under M16-F06) and all 8 `BackupExportBlockingReason` cases, preserving distinctions across malformed JSON syntax, D-02.1 defensive parser limits (`isDefensiveParserLimit`), accepted normalizations, structural import-only blockers (`isImportOnly`), and temporary clock blockers (`isTemporarilyBlocked`).

---

## 6. R0–R2 guarantee preservation and native verification

- **Environment:** macOS `26.7.3` (`25G342`), `x86_64`, Xcode `26.5` (`17F42`), Apple Swift `6.3.2` (Swift 6 language mode, complete concurrency checking, `nonisolated` default), iOS Simulator `26.5` (`23F77`) `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`), SQLite `3.51.0`, GRDB `7.12.0` (`92a554cd0d5e8d67cb18993c6054e73fe42c066c`), `TZ=UTC`, `LC_ALL=en_US.UTF-8`.
- **Clean builds (4/4 passed, 0 Swift warnings):** `Bingee` Debug, `Bingee` Release (`-O -whole-module-optimization`), `BingeeWidgets` Debug, `BingeeWidgets` Release. Each build emitted only the existing `appintentsmetadataprocessor` warning (no `AppIntents.framework` dependency yet).
- **Optimized test build verification:** [Release-compile.txt](M1_REMEDIATION_R3-evidence/Release-compile.txt) confirms `-O`, `-whole-module-optimization`, and `-enable-testing`. Existing 4 redundant `#require` warnings in `BackupConcurrencyAndLiveExportTests.swift` (lines 22, 31, 48, 76) remain untouched for R4.
- **Native test executions (24 Swift Testing suites + 2 UI tests; 0 failures, 0 skips, 0 retries):**
  - **Debug (with artifact output):** 120 declarations / **301 executions passed**; 5-minute performance test passed in **133.242 s** (v3 100k tx `4,681.2 ms`, export `3,828.4 ms`, footprint `57 MiB`; near-50-MiB `47,925,291 B` → `48,537,291 B`, footprint `81 MiB`); original IA-01 6,250-favorite test passed in **39.739 s**; `ExportEligibilityAndCodecR3Tests` **20.283 s**; `ReleaseEventIndexR3Tests` **0.400 s**; `MediaIntegrityR2Tests` **0.482 s**; `RestoreRecoveryR2Tests` **0.377 s**.
  - **Optimized Release (with artifact output):** 120 declarations / **301 executions passed**; 5-minute performance test passed in **16.357 s** (v3 100k tx `1,370.1 ms`, export `870.3 ms`, footprint `58 MiB`; near-50-MiB export `368.6 ms`, footprint `75 MiB`); IA-01 **3.586 s**; `ExportEligibilityAndCodecR3Tests` **4.292 s**; `ReleaseEventIndexR3Tests` **0.353 s**; `MediaIntegrityR2Tests` **0.369 s**; `RestoreRecoveryR2Tests` **0.289 s**.
  - **Optimized Release (without `BINGEE_CONFORMANCE_OUT_DIR`, `-only-testing:BingeeTests`):** 118 declarations / **299 executions passed**; 5-minute performance test passed in **16.017 s**; IA-01 **3.144 s**.
- **Simulator diagnostics (preserved for R4 under IA-10):** SQLite fixture teardown `vnode unlinked while in use` / `invalidated open` messages occurred 2 times in Debug, 3 times in Release, and 2 times in Release no-output. Not suppressed.

---

## 7. Sealed conformance and repository checks

Both Debug and Release artifact verifications (`verify-remediation.py`) exited **0** ([Debug-compare.txt](M1_REMEDIATION_R3-evidence/Debug-compare.txt), [Release-compare.txt](M1_REMEDIATION_R3-evidence/Release-compare.txt), [conformance-sha256.txt](M1_REMEDIATION_R3-evidence/conformance-sha256.txt)):

| Sealed route | Minimal bytes & SHA-256 | Full bytes & SHA-256 | Debug & Release |
|---|---|---|---|
| **CONF-A** & **CONF-C** Swift legs | 603 · `7cbe42d74fba7ba97ff3cfc74146b7c729edb65a1d7f9be242c8b176c5cb88c4` | 5,506 · `212d5f4b469650637e2483ed615a0b3190443defc14b090929799379ad16e2c2` | Byte-identical |
| **CONF-B** Swift origin & **CONF-D** Swift return | 605 · `c19ef5480e4d1fa651475c72b74999559420f7ec9897e6ff5ec94dd3fb89059e` | 7,868 · `3669a17d593cf121e679f97238f52a610d699b12ba1b5c49bd3b5c89b2e715cf` | Byte-identical |

- Verified 101 iOS-origin and 166 corrected Android archive payload hashes, 41 semantic matches, 2 expected raw normalization exits (leading-zero alias and unsupported artwork), 20 `CONF-E` database cases, 21 `CONF-F` zero-mutation cases, coherent-clock retry (`1037ff6c…`), and canonical long-integral numeric control (`65814280…`).
- Historical Android baseline (`f204d8ec…`), corrected Room 9 reference (`777a8509…`), original failed conformance evidence, and D-02/D-03/D-04 owner decisions are preserved untouched.
- Immutable bootstrap verified: **77 / 77 packaged files** (`verify-package.py`).
- `git diff --check`: zero issues across all modified Swift source, test, plan, and R3 report files (the only whitespace notices belong to the pre-existing dirty LLDB CRLF traces in `docs/run-reports/M1_REMEDIATION_R1-evidence/{beforeOnone,retry}.bt`, which were left untouched).

---

## 8. Remaining open findings and scope boundaries

- **Open for R4:** `IA-08` (P3), `IA-10` (P3), `M16-F05` (P2), and `M16-F07` (P3) — test isolation/assertion gaps, SQLite teardown unlink diagnostics, redundant `#require` warnings, and test-only seam / busy-timeout disposition.
- **Pending outside R3:** Independent review of R0–R3, `CONF-G/H`, D-01.5 owner ARM64 / Xcode 27.2 verification, iOS 17/18 runtime execution, physical-device memory profiling, and Room 10 release prerequisites (`D-04.4`).
- No commit, push, M1 closure, R4 refactor, or M2 work was performed.
