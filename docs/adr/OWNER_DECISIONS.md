# Owner Decisions · Bingee iOS

Active decision ledger derived from [ios-bootstrap-v2/docs/adr/OWNER_DECISIONS.md](../../ios-bootstrap-v2/docs/adr/OWNER_DECISIONS.md) and reconciled with the current iOS checkout (`e72fb5d3b19e61dd859b0836030fe0ba8fd0a87e`).

## Status Summary

| ID | Topic | Status | Gate Impact |
|---|---|---|---|
| **D-01** | iOS stack, target platforms & Xcode baseline | **Approved** (2026-12-09; repo alignment resolved) | M0 complete; apply `.xcconfig`/SPM at M1 kickoff |
| **D-02** | Backup compatibility profile & non-reexportable policy | **Approved** (2026-12-09; Option A — import-only UI) | M1 entry gate cleared |
| **D-03** | Corrective divergence policy (`R-01/02/07/08/11/13/14`) | **Approved** (2026-12-09; documented exceptions / iOS-only hardening) | M1 entry gate cleared; `CONF-G`/`H` oracle set |
| **D-04** | Reference runner, evidence policy & M1 authorization | **Approved** (2026-12-09; cross-machine handoff, M1 authorized) | M1 authorized to start |
| **D-02.1–D-02.3** | Defensive parser, exact numerics and civil-date export | **Approved** (2026-12-12) | Retain parser behavior and require the export-clock cutoff |
| **D-03.3** | Stale restore confirmation | **Approved** (2026-12-12) | Swift protection required for scoped `CONF-F` |
| **D-04.3–D-04.4** | Scoped legacy evidence and Room 10 release prerequisites | **Approved** (2026-12-12) | Scoped M1 acceptance with independent public-release requirements |
| **D-05** | iOS license, branding, release channel, App Group, ZIP library | **Deferred to M7/M8** (existing `LICENSE` and entitlements noted) | Blocks affected milestones (M7/M8) |

---

## D-01 · Native iOS Architecture & Environment (Approved 2026-12-09)

Confirmed by owner: existing native Swift/SwiftUI project, GRDB `7.12.0` (MIT), Swift 6 language mode, iOS/iPadOS `17.0+`, iPhone and iPad support. [Architecture](../../ARCHITECTURE.md)

**Approved repository configuration resolutions (to apply at M1 kickoff):**

1. **Canonical Bundle Identifier:** `com.cydoniancitizen.bingee` (replacing `io.github.cydoniancitizen.bingee` in `Config/Base.xcconfig`), with `BINGEE_APP_GROUP_ID = group.com.cydoniancitizen.bingee`.
2. **Swift 6 language mode:** Update `Config/Base.xcconfig` from `SWIFT_VERSION = 5.0` / `SWIFT_STRICT_CONCURRENCY = targeted` to Swift 6 language mode at M1 kickoff.
3. **Persistence scaffold:** Replace SwiftData starter files in `Bingee/Data/Persistence/` (`BingeeSchema.swift`, `ModelContainerFactory.swift`, `SwiftDataLibraryRepository.swift`) with GRDB `7.12.0` (MIT) via SwiftPM (`Package.resolved` tracked).
4. **App Group entitlement timing:** Retain `com.apple.security.application-groups = $(BINGEE_APP_GROUP_ID)` in `Config/Bingee.entitlements` and `Config/BingeeWidgets.entitlements` as a placeholder aligned to `group.com.cydoniancitizen.bingee` until final M7 App Group review (D-05).
5. **macOS / Xcode host strategy:** Develop and test M1 on the local macOS workspace (`x86_64`, macOS `26.7.3`, Xcode `26.5`, Swift `6.3.2`, iOS `26.5` simulators), with final verification on the owner-verified ARM64 macOS host (Xcode `27.2`, Swift `6.4.2`, iOS `27.2` simulators).

---

## D-02 · Compatibility Profile (Approved 2026-12-09)

Approved compatibility profile ([Backup contract](../../ios-bootstrap-v2/backup/CONTRACT.md)):

| Input Class | Approved Handling |
|---|---|
| **Canonical Android v3 & canonical Swift v3** | Restore and re-export all portable facts losslessly. Enforce identical schema, enums, byte limit (`52,428,800` bytes inclusive), and record caps. Enforce signed `Int64` max (`9223372036854775807`) for `genreId` and reject the v3 schema ceiling `9223372036854776000` (`R-15`). |
| **Valid legacy v1/v2** | Read using historical bounds (up to `500,000` episodes / `500,000` episode progress rows within 50 MiB) and v1/v2 defaults, preserving all accepted facts. Export canonical v3 only when representable without loss. |
| **Valid noncanonical input** | Allow proven deterministic normalizations: leading-zero positive TMDB IDs across all namespaces, exact integral numeric forms (`1e0`, `1.0`), and equivalent UTC/offset timestamps. Document parse-only equivalences separately. Disclose optional artwork normalization (non-TMDB in-limit URLs → `null`) and require resolution of import-only metadata before claiming round-trip equivalence. |
| **Invalid or ambiguous input** | Zero DB mutation before confirmation. Reject conflicting identities, invalid bounds, unreachable references, and non-TMDB/overflow values. Early rejection of duplicate JSON object members, malformed Unicode / unpaired surrogates, and resolved-key alias collisions (`R-03`). Preserve user data and surface an actionable error category. |
| **Accepted, non-reexportable** | Inputs accepted by Android readers but non-representable by canonical v3 writer: legacy record counts `> 100,000`, cache-only/metadata-only entries with no personal facts, positive series runtime, or any unapproved loss. Surface a diagnostic before commit/export, retain source facts, and block lossy export. |

**Owner decisions recorded for D-02 (2026-12-09):**
- [x] Approved the canonical, legacy, noncanonical, and strict invalid/ambiguous profiles above (including `R-15` `Int64.max` enforcement and early duplicate-key/alias-collision rejection).
- [x] Chosen handling for **accepted, non-reexportable inputs**: **Option A** — Explicit import-only UI (warn before commit, preserve imported facts locally, block lossy v3 export until resolved).

### D-02.1 · Defensive parser (Approved 2026-12-12)

Retain the existing Swift bounds and typed parse diagnostics. Android accepted four measured noncanonical inputs that Swift rejects.

| Retained bound | Measured noncanonical input rejected by Swift | Swift parse code |
|---|---|---|
| Nesting depth 64 including the root | Unknown field containing 65 nested arrays, total depth 66 | `NESTING_DEPTH_EXCEEDED` |
| Object key length 8,192 UTF-16 code units | Unknown key of 8,193 units | `OBJECT_KEY_TOO_LONG` |
| 4,096 unknown keys per object | Object with 4,097 unknown keys | `TOO_MANY_UNKNOWN_KEYS` |
| 1,000,000 skipped unknown values | Unknown array with 1,000,001 zero elements | `TOKEN_COMPLEXITY_EXCEEDED` |

Retain the 1,024-byte numeric token cap and 12,000,000-total-values cap. Both readers reject the supplied 1,025-byte numeric token. The total-value cap has no Android differential vector in this run. Swift distinguishes resource limits from syntax failures by code at the `PARSE` stage within `MALFORMED_JSON`. [Measured differential](../run-reports/M1_CROSS_PLATFORM_CONFORMANCE.md#parser-differential)

### D-02.2 · Exact numeric parsing (Approved 2026-12-12)

Retain exact integer conversion and range checks across all portable numeric fields, with canonical integer re-export. Swift accepts the tested 1,024-byte integral rating token as 9. The corrected Android production reader rejects the source token and accepts the actual canonical Swift output containing `"rating":9`. This is a receiving codec and validator result for that control. [Production reader evidence](../../conformance-runs/M1/final-verification/android-production-reader.log)

### D-02.3 · Civil-date export safety (Approved 2026-12-12)

Temporarily block export if the actual sampled `exportedAt` precedes the UTC+14 midnight of any movie or series `watchedDate` in the same committed portable snapshot. The latest of those midnights is the earliest safe export instant, and equality passes. Return both instants in a typed diagnostic before publishing bytes or a file. Sample the real clock again on retry and preserve every stored portable fact, including the original watched dates and exact instants. Restore keeps the BACKUP-002 receiving clock and local-day rule. [Final remediation evidence](../run-reports/M1_FINAL_COMPATIBILITY_DISPOSITIONS.md)

---

## D-03 · Corrective Divergence Policy (Approved 2026-12-09)

Approved iOS corrective behavior below with pinned Android `1.3.1` (`f204d8ec`) kept unchanged (documented projection/behavior exceptions or iOS-only hardening recorded for `CONF-G`/`CONF-H`). Unexpected discrepancies still block their gate. **No output that loses a supported portable fact may be waived as cosmetic.** Changes to exported facts require updated compatibility tests plus a coordinated Android change or explicit version/scope decision. [Risk register](../../ios-bootstrap-v2/audit/RISKS.md)

| Risk | Approved iOS Corrective Behavior | Target Milestone | Owner Disposition (Approved 2026-12-09) |
|---|---|---|---|
| **R-01** | Sort instants by signed `(epochSeconds, nanos)` with stable tie-break instead of lexical ISO text | M1, M2, M5 | [x] Documented `CONF-H` exception (Android `1.3.1` unchanged) |
| **R-02** | Render essential restored title metadata and local actions offline without requiring rich `media_details` cache | M2, M3, M4 | [x] Documented offline UI exception (Android `1.3.1` unchanged) |
| **R-07** | Require explicit empty `[]` episode array for known-empty season evidence; treat missing/`null` as unknown and preserve prior progress | M2, M4 | [x] Documented fetch exception (Android `1.3.1` unchanged) |
| **R-08** | Include locale in metadata coalescing and recheck restore generation + locale inside write transaction | M1, M4 | [x] iOS-only hardening (Android `1.3.1` unchanged) |
| **R-11** | Deduplicate calendar release events per event key at projection boundary while preserving all aliases | M6 | [x] Documented `CONF-H` exception (Android `1.3.1` unchanged) |
| **R-13** | Conditional Home Undo gated by expected restore generation and mutation revision | M2 | [x] iOS-only hardening (Android `1.3.1` unchanged) |
| **R-14** | Strict channel-specific semantic version grammar (anchored, overflow-safe, aligned with release channel stability flags) | M4, M7 | [x] iOS-only grammar (Android `1.3.1` unchanged) |

- [x] Approved D-03 corrective divergence set and per-item Android dispositions above.

### D-03.3 · Stale restore confirmation (Approved 2026-12-12)

Keep Swift plan-bound confirmation and transaction-bound generation and revision checks. Swift must reject a stale confirmation before replacement, preserving the intervening committed state. Android's acceptance of a stale preview after an intervening replacement is a separate Room 10 release prerequisite. Scoped `CONF-F` may use the demonstrated Room validation, rollback, cancellation and recovery evidence with the stale-preview and other recorded Android limitations. [Release prerequisites](../../IMPLEMENTATION_PLAN.md#room-10-release-prerequisites)

---

## D-04 · Reference Runner, Evidence Policy & M1 Authorization (Approved 2026-12-09)

1. **Pinned Android reference origin:** Approved CI-green committed Android `1.3.1` build `12` at `f204d8ec23f43b10d6500093676f83369b8bcaf2` (Room 9, backup writer v3, readers v1/v2/v3) executed on a fresh isolated local AVD as the authoritative reference origin. Uncommitted Android working-tree changes (including Room 10) remain excluded.
2. **Evidence & refresh policy:** Preserve exact production writer bytes, fixture/harness SHA-256 checksums, executed commands, and environment details. Require a second clean run for any baseline refresh. Store sanitized reference artifacts in the immutable `ios-bootstrap-v2/` package (or an owner-approved artifact store).
3. **Approved runner workflow for M1 `CONF-B`, `CONF-C`, `CONF-D`:**
   - The local macOS host (`x86_64`, macOS `26.7.3`) has **no Android SDK, `adb`, or `gradle`**.
   - **Selected workflow (a):** Cross-machine artifact handoff between the macOS Xcode host and the Windows WHPX Android emulator host (`Android Emulator 37.3.10.0`, API `37`, JDK `21`, Gradle `9.6.1`), preserving full commands, environment info, and SHA-256 checksums on every leg.

**Owner approvals recorded for D-04 (2026-12-09):**
- [x] Approved pinned Android `1.3.1` (`f204d8ec`) + isolated local AVD reference origin and refresh/artifact policy.
- [x] Confirmed cross-machine artifact handoff (macOS Xcode ↔ Windows WHPX Android) for M1 `CONF-B`/`CONF-C`/`CONF-D`.
- [x] Granted explicit authorization to start **M1** (SwiftPM GRDB `7.12.0` installation, `Config/Base.xcconfig` alignment, and `AGENTS.md` V2 link update; no Git commit requested yet).

### D-04.3 · Scoped legacy conformance (Approved 2026-12-12)

Accept the demonstrated `CONF-E` legacy receive and representable comparisons within the archived runtimes and heap settings. Require native Swift v1/v2 parsing, defaults, exact noncanonical normalization, reopen and lossless v3 export where representable. Require Swift Option A confirmation, durable retention and export blocking for the tested import-only cases. The Android normal-heap run received 19 cases. The large v1 preview and Room replay use the supplemental 384 MiB environment. Room retains import-only metadata and series runtime in SQL and its writer omits them. Universal operational legacy support remains unverified. [Scoped evidence](../run-reports/M1_CROSS_PLATFORM_CONFORMANCE.md#scoped-acceptance-matrix)

### D-04.4 · Release prerequisites (Approved 2026-12-12)

Defer the recorded Android compatibility remediations to the active Room 10 branch. Each item requires verification on that branch before interoperable public distribution. Retain the immutable historical Room 9 reference and the separate corrected Room 9 candidate as M1 evidence. Scoped M1 acceptance uses those artifacts alongside the native Swift regressions. Independent M1.6 audit and the remaining M1 environment gates retain their own acceptance requirements. [Release prerequisites](../../IMPLEMENTATION_PLAN.md#room-10-release-prerequisites)

---

## D-05 · Native Packaging & Deferred Decisions (M7 / M8)

Tracked here so no implicit decision is made during M0/M1:
- **iOS distribution license:** Repo root currently contains Apache 2.0 ([LICENSE](../../LICENSE)) from commit `fee09d7c`, while [ios-bootstrap-v2/licenses/README.md](../../ios-bootstrap-v2/licenses/README.md) specifies that iOS distribution licensing requires explicit owner confirmation. Confirm before public release.
- **Branding & font notices:** Confirm final iOS icon/branding packaging and SIL OFL 1.1 notice bundling if Inter/Oswald are shipped.
  - **Approved development branding source (2026-12-14, M3.1):** `bingee-icon.svg` (root `bingee-icon.svg` and immutable bootstrap `ios-bootstrap-v2/branding/bingee-icon.svg`, SHA-256 `8c621579bb609a742738a22b67f63248551650cba763c1b067e2e54009d6e934`) is the latest and authoritative owner-approved Bingee logo for development builds. It supersedes all previous branding assets, including `bingee_logo_mark.png` and `bingee_logo_approved_source.png`, which must not be reused. This is an approved development branding correction only, not a final distribution or licensing decision under D-05.
- **Release / update channel:** Confirm distribution channel (App Store vs. TestFlight/GitHub) before implementing F-37 update checker in M7.
- **App Group:** Confirm final App Group identifier and entitlement before M7 WidgetKit shared storage.
- **ZIP library:** Approve Swift ZIP dependency and license before M7 TV Time ZIP importer.
