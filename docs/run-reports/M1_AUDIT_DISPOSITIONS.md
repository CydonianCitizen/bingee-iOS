# M1.6 Consolidated Audit Disposition Addendum

This addendum consolidates and reconciles both preserved independent M1.6 audit reports ([first audit](M1.6-evidence/prior.md) and [second audit](M1_INDEPENDENT_AUDIT.md)) with the executed remediation series ([R0](M1_REMEDIATION_R0.md), [R1](M1_REMEDIATION_R1.md), [R2](M1_REMEDIATION_R2.md), [R3](M1_REMEDIATION_R3.md), [R4](M1_REMEDIATION_R4.md)) against the true task identities and acceptance criteria in [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md) and [OWNER_DECISIONS.md](../adr/OWNER_DECISIONS.md).

Both original independent audit reports remain preserved byte for byte (`prior.md` SHA-256 `3b7fc8a7…`, `M1_INDEPENDENT_AUDIT.md` SHA-256 `b739ae86…`). **M1 remains open**; closure belongs exclusively to the owner after targeted independent final review and mandatory D-01.5 ARM64 / Xcode `27.2` verification.

**R5 update.** [Independent verification](M1_FINAL_INDEPENDENT_VERIFICATION.md) passed IA-01 through IA-06, IA-09 and IA-10. Those results supersede the earlier pending-review wording below. [R5](M1_REMEDIATION_R5.md) addresses the two residual blockers. IA-07 and IA-08 remain pending targeted independent verification, including their effects on M1.07, M1.10, M1.12, M1.A3 and M1.A5. M16-F07 remains with the owner.

---

## 1. Unified finding crosswalk (`IA-01…IA-10` ↔ `M16-F01…M16-F07`)

| Finding ID (Second / First Audit) | Severity | Summary | Remediation Pass | Current Status |
|---|---|---|---|---|
| **IA-01** *(second audit only)* | P1 | Operational `checkEncodedByteLimit: false` bypass of mandatory D-02 import-only acknowledgement | [R0](M1_REMEDIATION_R0.md) | Remediated & verified; pending independent final review |
| **IA-02** *(second audit only)* | P2 | O(w²) CoW Set copying on wide ignored JSON objects & missing skip-loop cancellation checks | [R1](M1_REMEDIATION_R1.md) | Remediated & verified; pending independent final review |
| **IA-03** *(second audit only)* | P2 | `MemoryBackupByteSource` index trap on sliced `Data` (`startIndex > 0`) | [R1](M1_REMEDIATION_R1.md) | Remediated & verified; pending independent final review |
| **IA-04 / M16-F01** | P2 | Live `AppDatabase` handle wedged permanently on abandoned odd restore generation | [R2](M1_REMEDIATION_R2.md) | Remediated & verified; pending independent final review |
| **IA-05 / M16-F03** | P2 | Full `SCAN release_events` on `ON DELETE CASCADE` despite partial unique indexes | [R3](M1_REMEDIATION_R3.md) | Remediated & verified (`v3_release_event_indexes`, 319× cascade speedup); pending independent final review |
| **IA-06 / M16-F04** | P2 | Persistence trigger/API asymmetries (unretained series runtime, runtime clearing, last-alias deletion) | [R2](M1_REMEDIATION_R2.md) | Remediated & verified (`v2_media_integrity`); pending independent final review |
| **IA-07 / M16-F02** | P2 | Incomplete eligibility, unchecked snapshot seal and unsupported IMDb writer path | [R3](M1_REMEDIATION_R3.md) and [R5](M1_REMEDIATION_R5.md) | Remediated locally, pending targeted independent verification |
| **IA-09** *(second audit only)* | P2 | Cancellation observed before SQLite `COMMIT` handoff could commit and report post-commit cancellation | [R2](M1_REMEDIATION_R2.md) | Remediated & verified (final cooperative check right before GRDB `.commit`); pending independent final review |
| **M16-F06** *(first audit only)* | P3 | Direct codec implicit `exportedAt` default, skipped byte check when cutoff blocks, custom limit forwarding, 3 missing normalization descriptions | [R3](M1_REMEDIATION_R3.md) | Remediated & verified; pending independent final review |
| **IA-08 / M16-F05 (a–e)** | P2 / P3 | Isolation and assertion gaps, including cross-session contamination of the optimized credential counter | [R4](M1_REMEDIATION_R4.md) and [R5](M1_REMEDIATION_R5.md) | Remediated locally, pending targeted independent verification |
| **IA-10 / M16-F05 (f)** | P2 / P3 | SQLite `vnode unlinked while in use` / `invalidated open fd` during fixture teardown | [R4](M1_REMEDIATION_R4.md) | Remediated & verified (`0/0` diagnostics across all 20 focused, UI, and full-suite runs); pending independent final review |
| **M16-F07** *(first audit only)* | P3 | Test-only fault/enqueue seams compiled in Release builds; GRDB `0 ms` SQLite busy timeout policy | [R4](M1_REMEDIATION_R4.md#7-m16-f07--release-test-seams-and-sqlite-busy-policy-proposed-dispositions) | **OPEN — proposed owner dispositions (M7 busy/App Group/lock policy; M8 final seam isolation & Release artifact review). Not approved on owner's behalf.** |

---

## 2. Reconciled `M1.01–M1.12` verification matrix

### Audit crosswalk correction note

Both original independent audit reports shifted several task labels relative to the actual increment definitions recorded in [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md) lines 37–62 and the M1.0–M1.5 execution reports:
- The **first audit** (`prior.md` §8) shifted `M1.06`–`M1.11` by one (labeling `M1.06` Wire decoder, `M1.07` Semantic validator, `M1.08` Canonical v3 writer, `M1.09` Export eligibility, `M1.10` Atomic restore, and `M1.11` Concurrency/recovery).
- The **second audit** (`M1_INDEPENDENT_AUDIT.md`) similarly split `M1.05`/`M1.06` across reader vs. version dispatch, shifted `M1.07` to Graph validation, and assigned `M1.10` to Live writer/publication instead of Integrity & fault injection.

The table below restores the **exact active `IMPLEMENTATION_PLAN.md` task identities** without altering, renaming, or weakening any milestone requirement, and associates each task with its post-R4 verified evidence.

| Task | True Active Identity (`IMPLEMENTATION_PLAN.md`) | Prior Audit Status (1st / 2nd) | Post-R4 Local Status (x86_64 Xcode 26.5) | Reconciled Evidence & Caveats |
|---|---|---|---|---|
| **M1.01** | Project foundation (M1.0) | VERIFIED / VERIFIED | **VERIFIED (local); D-01.5 ARM64 pending** | `Config/Base.xcconfig` Swift 6 / complete concurrency / `nonisolated` / iOS 17.0 / `com.cydoniancitizen.bingee`; GRDB `7.12.0` (`92a554cd…`); no SwiftData; 4/4 clean builds + 2/2 test builds with `0` Swift warnings; `M16-F07` open with proposed M7/M8 owner dispositions. |
| **M1.02** | Exact domain types (M1.1) | VERIFIED / VERIFIED | **VERIFIED** | `PortableDomainTests`, `PortableTimeTests`, `PortableRecordTests`, independent 20,001-sample audit probe; exact `(seconds, nanos)`, proleptic Gregorian `CivilDate`, scalar-exact `ExactText`, canonical positive `Int64` TMDB IDs. |
| **M1.03** | Initial SQLite schema (M1.2) | VERIFIED (F03/F04) / PARTIAL (IA-05/06) | **VERIFIED (pending review)** | `v0_foundation_bootstrap` → `v1_portable_persistence` → `v2_media_integrity` (R2, `IA-06/M16-F04`) → `v3_release_event_indexes` (R3, `IA-05/M16-F03`); 29/29 v3 direct SQL rejection probes; all `release_events` cascade plans use `SEARCH`; dense-event R-06 sizes measured. |
| **M1.04** | Transaction and observation layer (M1.2) | VERIFIED (F01) / PARTIAL (IA-04) | **VERIFIED (pending review)** | WAL snapshot isolation, post-commit `ValueObservation`, `WriteFence`, live abandoned-generation self-recovery (R2, `IA-04/M16-F01`), deterministic `onEnqueued` queue-order proofs & clean `AppDatabase.close()` teardown with `0` unlink diagnostics (R4, `IA-08/IA-10/M16-F05`). |
| **M1.05** | Wire reader (M1.3) | VERIFIED / PARTIAL (IA-02/03) | **VERIFIED (pending review)** | Bounded UTF-8 acquisition (`≤ 52,428,800 B`), strict iterative RFC 8259 parser, `ExactJSONInteger`, versioned v1/v2/v3 wire decoder, O(w) `SkippedObject` + skip-loop cancellation (R1, `IA-02`), slice-safe `MemoryBackupByteSource` (R1, `IA-03`), exact `maxTotalJSONValues`/`maxSkippedUnknownValues`/`maxObjectKeyUTF16Units`/`maxNumericTokenBytes` boundary tests (R4). |
| **M1.06** | Semantic validator (M1.3) | *(shifted in both audits)* | **VERIFIED (pending review)** | O(N) indexed graph resolution, early alias-resolved personal collision rejection, TMDB artwork allowlist, D-02.1/D-02.2/D-02.3 rules, 46/46 corpus + `generate.py --boundary`, `PreparedExportGraph` separation (R3, `IA-07/M16-F02`). |
| **M1.07** | v3 writer (M1.3) | *(shifted in both audits)* | **VERIFIED (pending review)** | Canonical compact UTF-8 v3 encoder, exact lexicographic sorting, explicit `exportedAt`, combined UTC+14 cutoff + byte-ceiling blockers, verified `estimatedEncodedBytes == data.count` (R3, `M16-F06`), byte-identical `CONF-A–D` outputs. |
| **M1.08** | Immutable import plan and preview (M1.3/M1.4) | *(shifted)* / FAILED (IA-01) | **VERIFIED (pending review)** | Single-read immutable `PreparedBackupImportPlan`, mandatory canonical byte measurement on all operational entry points (R0, `IA-01`), clamped custom-limit forwarding across all 4 `BackupCodec.importBackup*` overloads, EN/IT singular/plural localization for all 7 normalizations & all 8 blockers (R3, `M16-F06`). |
| **M1.09** | Atomic replace and export service (M1.4) | *(shifted)* / PARTIAL (IA-01, IA-07) | **VERIFIED (pending review)** | Plan-bound `BackupRestoreConfirmation` with exact D-02 acknowledgement (R0, `IA-01`), single-transaction 16-table sentinel replace, sole authoritative `BackupExportService.evaluateExportEligibility()` path (R3, `IA-07/M16-F02`), atomic temp-file publication, unconditional Keychain & UserDefaults preservation (R4). |
| **M1.10** | Integrity and fault injection (M1.4) | *(shifted in both audits)* | **VERIFIED (pending review)** | 11 pre-commit fault stages + immediate/deferred FK rollback dumps, final cooperative cancellation check immediately before GRDB `.commit` (R2, `IA-09`), live-handle & cold-reopen `SIGKILL` recovery (`IA-04/M16-F01`), `v2_media_integrity` & `v3_release_event_indexes` migration integrity. |
| **M1.11** | Independent semantic comparator (M1.3–M1.5) | *(shifted)* / VERIFIED | **VERIFIED (approved M1 scope)** | All 8 sealed `CONF-A–D` Swift legs regenerated byte-identically in Debug & Release; `verify-remediation.py` + `compare.py` exit `0` (41 semantic matches, 2 expected raw normalization exits, 20 `CONF-E` DB cases, 21 `CONF-F` zero-mutation cases); in-process semantic/canonical verification now executes even without `BINGEE_CONFORMANCE_OUT_DIR` (R4, `IA-08`). |
| **M1.12** | Native interoperability harness (M1.5) | VERIFIED / PARTIAL (Debug timeout) | **VERIFIED (local); D-01.5 ARM64 pending** | Clean Debug/Release builds (`0` Swift warnings); full Debug (`301/301`, 5-min perf `136.071 s`), full Release (`301/301`, 5-min perf `15.913 s`), 2× consecutive Release no-output (`299/299` each, `15.953 s` / `15.587 s`), 10× focused runs (`390/390`), 6× iPhone 17 & iPad (A16) UI runs (`12/12`), `0` SQLite unlink diagnostics, `77/77` immutable bootstrap verified. |

---

## 3. Reconciled `M1.A1–M1.A5` acceptance matrix

*(Audit crosswalk indexing the active `IMPLEMENTATION_PLAN.md` rows 1–4, increment gates, and line 90 exit criteria; no new or weakened owner criteria introduced.)*

| Acceptance Grouping | Prior Audit Status (1st / 2nd) | Post-R4 Status | Reconciled Basis & Remaining Closure Conditions |
|---|---|---|---|
| **M1.A1 · Foundation & Architecture** | VERIFIED / VERIFIED | **VERIFIED (local); `M16-F07` disposition & D-01.5 ARM64 pending** | Approved Swift 6 / iOS 17.0 / GRDB 7.12.0 / canonical bundle ID baseline, zero SwiftData, zero unsafe concurrency annotations, 0 Swift warnings across all targets; `M16-F07` proposed M7/M8 owner dispositions tracked open. |
| **M1.A2 · Portable Representation, Persistence & R-06** | VERIFIED / PARTIAL (IA-05/06) | **VERIFIED (pending independent final review)** | Exact domain types, `v0`→`v1`→`v2_media_integrity`→`v3_release_event_indexes` schema & upgrades, 29/29 v3 SQL probes, indexed `release_events` cascade plans (`SEARCH`), updated R-06 sparse and dense-event storage/timing measurements. |
| **M1.A3 · Backup Read/Write Contract (BACKUP-001…004, D-02)** | VERIFIED / FAILED (IA-01) | **VERIFIED (pending independent final review)** | Mandatory canonical byte measurement on all restore plans (`IA-01`), linear wide-object skip (`IA-02`), slice-safe streaming (`IA-03`), sole authoritative live eligibility path (`IA-07/M16-F02`), explicit codec `exportedAt` / combined blockers / clamped custom limits / all 7 normalizations & 8 blockers localized (`M16-F06`), exact parser-limit boundary tests (`M16-F05`). |
| **M1.A4 · Atomic Replace, Fencing, Cancellation & Recovery (BACKUP-004/005, R-05/R-08)** | VERIFIED / PARTIAL (IA-04, IA-09) | **VERIFIED (pending independent final review)** | Single-transaction 16-table sentinel replace, unconditional device-local `UserDefaults` & Keychain preservation, live-handle abandoned odd-generation recovery + cold `SIGKILL` recovery (`IA-04/M16-F01`), final cooperative cancellation before GRDB `.commit` (`IA-09`), deterministic enqueue proofs (`IA-08`). |
| **M1.A5 · Reproducible Verification, Hermeticity & Interoperability (D-04, D-01.5)** | PARTIAL / PARTIAL | **PARTIALLY VERIFIED — mandatory D-01.5 ARM64/Xcode `27.2` & independent final review pending** | Local x86_64/Xcode `26.5` verification complete (Debug, Release, 2× Release no-output, 10× focused, 6× iPhone/iPad UI, `0` Swift warnings, `0` SQLite teardown diagnostics, sealed `CONF-A–D` byte equality, `CONF-E/F`, `77/77` bootstrap). **D-01.5 final verification on the owner's ARM64 / Xcode `27.2` host remains mandatory for M1 closure.** |

---

## 4. Mandatory M1 closure checks vs. approved deferred verification

### Mandatory before M1 closure (must be completed before marking M1 complete or authorizing M2)

1. **Targeted independent final review of R0–R4** verifying remediation of `IA-01`–`IA-10` and `M16-F01`–`M16-F06` against the sealed post-R4 source manifest (`d8e65600…`).
2. **Owner disposition of `M16-F07`** (accept, modify, or reject the proposed M7 busy/App Group/lock policy and M8 Release test-seam isolation dispositions; never auto-approved by agents).
3. **D-01.5 final host verification on ARM64 macOS / Xcode `27.2` / Swift `6.4.2` / iOS `27.2` simulators** (`OWNER_DECISIONS.md` D-01.5) — decides final closure of `M1.A5` and M1.

### Approved deferred verification (explicitly outside local M1 closure scope, tracked to target milestones)

| Deferred Requirement | Governing Decision / Plan Reference | Target Gate |
|---|---|---|
| **iOS 17 & iOS 18 runtime execution** | `IMPLEMENTATION_PLAN.md` lines 88, 102 (SDK 26.5/27.2 verifies build compatibility only) | M3 / M8 (before public release) |
| **Physical ARM64 device Jetsam memory profiling** | `IMPLEMENTATION_PLAN.md` lines 50, 63 (simulator `phys_footprint` is not device Jetsam evidence) | Pre-release / M8 |
| **`CONF-G` & `CONF-H` cross-platform mutation & projection parity** | `IMPLEMENTATION_PLAN.md` lines 96, 99, 102; `D-03` | M2, M5, M6, M8 |
| **Android Room 10 release prerequisites `D-04.4(a–h)`** | `OWNER_DECISIONS.md` D-04.4; `IMPLEMENTATION_PLAN.md` lines 133–147 | Before interoperable public distribution / M8 |
| **D-05 packaging approvals** (iOS distribution license, branding/font notices, release channel, App Group, ZIP library) | `OWNER_DECISIONS.md` D-05 | M7 / M8 |
| **Proposed `M16-F07` follow-ups** (SQLite busy policy / App Group / `0xdead10cc`; Release archive test-seam isolation) | Pending owner approval of Section 7 of [R4](M1_REMEDIATION_R4.md) | Proposed M7 & M8 |
