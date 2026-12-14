# M1.6 independent foundation, persistence and interoperability audit

**BLOCKED — remediation or missing mandatory evidence required.**

## Executive summary

One confirmed P1 blocks the recommendation to close M1. A production restore option bypasses the mandatory import-only warning. The same 6,250 favorites that required acknowledgement with default settings committed with ordinary confirmation when byte measurement was skipped. The live exporter then correctly refused delivery. No silent truncation or P0 was demonstrated. The defect is in informed consent before destructive replacement. It does not invalidate the measured CONF-A–F files.

Both clean builds succeeded. The Debug suite passed 265 of 266 executions. The performance test timed out twice. The assessment uses the current uncommitted sources. Earlier audit conclusions were tested against the implementation. For example, an abandoned odd generation blocks new fences but still allows export. M1 remains open for the owner. No production, test, fixture, decision, milestone or Android change was made.

## Snapshot and method

Audit date 2026-12-12. Git HEAD `8e021533384a845cccb96520cf6392b0917574dd` on macOS 26.7.3 x86_64. This is a working-tree assessment. [Initial status](M1.6-evidence/status) lists all 11 tracked changes and every untracked path. The source delta includes four backup files, localization, two modified tests, the untracked CorrectedAndroidReturnTests and five fixtures. The remaining delta includes the plan, ADR, handoff and reports. The pre-existing untracked [audit draft](M1.6-evidence/prior.md) is preserved byte for byte as received. Its verdict and numbering are superseded for this review.

[Source SHA-256](M1.6-evidence/sources) covers all 89 nonignored files under Bingee*, Config including the project and Package.resolved. [Document and handoff hashes](M1.6-evidence/documents) refer to the initial state. [Checksum results](M1.6-evidence/check) show zero mismatches for bootstrap 77, reference 8, outbound 102, historical return 189, corrected return 167, final verification 28 and remediation 9. All three ZIP sidecars match. The older 186 and 89 entry source inventories each differ in eight paths listed there. The final remediation inventory matches 89/89. Use the latter for D-02.3 and the current tests. Neither an archive checksum nor an earlier passing run authenticates a different source tree.

I compared the active ADR and plan against BACKUP-001–005, version notes, expected projections, DOMAIN, the risk registry and native route criteria. I traced service calls into the decoder, graph, database and sinks, then used independent generated values, malformed bytes, SQL, a second WAL connection, injected failures and comparisons of actual return files. Evidence under [M1.6-evidence](M1.6-evidence/) separates new runs from prior reports. Paths below omit Bingee/Data/Backup or Bingee/Data/Persistence for production files in those directories.

## Architecture and implementation

* Config/Base.xcconfig lines 6–14 and the project configurations select Swift 6, complete checking, explicit nonisolated default, iOS/iPadOS 17.0, family 1/2 for the app, and com.cydoniancitizen.bingee. Project lines 656–670 and the checkout agree on exact GRDB 7.12.0, revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c`. SwiftUI owns presentation. No active SwiftData or unchecked Sendable, unsafe isolation or preconcurrency escape found. AppContainer.swift:3–21 constructs the database synchronously on MainActor and traps on open failure. Large restore operations run through async services and GRDB. The injected GRDBLibraryRepository.swift:12–60 still reads/writes foundation_media_items. The portable services use PortableStore. A restored library cannot be verified through those shell queries. M2 must use the portable tables for tracking, as R-02 requires.
* MediaIdentity.swift:10–85 separates spelling from canonical positive Int64, qualifies by kind and orders literal aliases. ExactText.swift:1–27 hashes and compares UTF-8 bytes. PortableRecordTests.swift:7,146,235 exercises SQL storage and independent personal facts. CivilDate and PortableInstant use integer days and seconds/nanos. [Swift probe](M1.6-evidence/main.swift) checked 20,001 signed samples, UTC+14 arithmetic, epoch borrow, overflow, invalid 1900 leap day, Java endpoints, and exact exponent conversions. [Results](M1.6-evidence/values) include both Int64 extrema. The initial harness emitted illegal 0000.0e-3 for zero and trapped on try! after correct rejection. Only the generator was corrected.
* AppDatabase.swift:55–80,98–121,453–478 migrates v0 then installs STRICT v1 and converts shell timestamps. Pool and memory queue enable FKs. PersistenceTests.swift:7,49 covers upgrade and fresh creation. [SQL results](M1.6-evidence/sql) independently reject eight invalid writes including half-null timestamps, fractional positions, inverted rating time, mismatched kind and false empty coverage. Identical Int64.max identifiers in both kinds coexist. BLOBs retain NUL and combining marks. Removing membership leaves favorite, rating, retention and episode history. Abandonment alone references membership with cascade. Composite deferred season coverage is separate from cache language/freshness. A failed deferred commit after deleting media and changing language restored the complete SQL dump, while the independent reader continued to see the old rows. [Persistence rerun](M1.6-evidence/persist) adds 47 rejected mutations and both populated plans. SQL alone permits invalid UTF-8 BLOBs. The typed writer is part of the trust boundary.
* BackupInputReader.swift:32–202 counts bytes through the extra sentinel read. StrictJSONReader.swift:138–164,309–382,454–565,805–1112 validates UTF-8, document end, decoded keys, number grammar and surrogate pairs. BackupWireDecoder.swift:135–242 defers data if the version comes later. Lines 263–326,465,527,955–990 apply version caps, genre presence, nullable paired identity and legacy preference defaults. ExactJSONInteger uses checked magnitude and scale. The [optimized parser run](M1.6-evidence/bench) distinguishes escaped duplicates, trailing bytes, bad surrogates, syntax and numeric limits, accepting scalar-distinct keys, NUL and supplementary text. D-02.1 resource codes under MALFORMED_JSON and D-02.2 exact integral forms are intentional. The 12M total-value ceiling lacks an Android differential.
* BackupGraphValidator.swift:24–246,327–671 resolves qualified aliases and ambiguous legacy references before indexing facts, checks season/episode positions, empty evidence, favorite and rating consistency, UTC+14 and lead time. Ordered genre labels survive. TMDBArtworkPolicy applies the exact prefix, size and filename allowlist. Unsupported in-limit artwork is disposable. Oversize is rejected. Imported metadata-only and series runtime rows carry reasons. PortableStore.swift:425–459 excludes retained and personally linked media from pruning. BackupOperationalRestoreTests.swift:344,489 checks release reconstruction, cache cleanup, mutation and reopen. Over-v3 legacy counts block encoding without trimming data.
* BackupExportService.swift:42–135,142–240 samples one clock per operation and reads graph and counters in one GRDB snapshot. BackupGraphValidator.swift:1093–1122 includes independent and episode-only facts. CanonicalBackupV3Encoder.swift:23–80,156–199,262–516 measures and writes the sorted graph with the actual envelope timestamp. Latest UTC+14 midnight governs delivery, equality passes. CorrectedAndroidReturnTests.swift:131,212,274 covers minus one nanosecond, retry, unchanged files, both kinds and absent dates. Import validation leaves this temporary blocker out of the stored plan. Publication uses an exclusive same-directory temporary file, fsync, close, rename and deferred unlink. This verifies ordinary failure handling. Power loss and orphan cleanup after SIGKILL during publication remain untested.
* BackupRestoreService.swift:53–125,153–230,287–394,406–453 retains validated values, checks instance, ledger and preview, and replaces data, preferences, retention and events in one transaction. File mutation after preview does not affect the snapshot. AppDatabase.swift:167–180,206–247,291–395 checks fences inside writes, admits odd generation separately, advances generation and revision with replacement, and advances generation alone after rollback. Guarded counters reject overflow. The last cancellation check precedes the commit hook. Cancellation racing commit can yield committed data. The continuation reports actual transaction outcome and post-commit failures remain separate. RestoreAdmission is local. The nonblocking exclusive sidecar lock at lines 552–577 covers participating file-backed owners sharing the same path. Recovery rechecks under lock. This does not establish safety for arbitrary direct SQLite writers or alternate sidecar paths.

## Native runs and resource evidence

[Commands](M1.6-evidence/commands), [build diagnostics](M1.6-evidence/build), [first result bundle summary](M1.6-evidence/initial-summary.json) and [native extracts](M1.6-evidence/native) are provided. Xcode 26.5 17F42, Swift 6.3.2, simulator SDK 26.5, fresh iPhone 17 iOS 26.5 23F77, SQLite 3.51.0. Both clean scheme builds included the widget and exited 0. AppIntents metadata warnings remained. The test target emitted four redundant #require warnings. The isolated SwiftPM build also emitted cache and GRDB Sendable warnings. No assertions, time limits or warnings were disabled.

**First Debug suite exited 65.** 91/92 declarations, 265/266 executions passed, zero skipped. Both UI cases passed. BackupOperationalFixturesAndDifferentialTests.swift:423 exceeded 300 seconds, reported at 320.042 seconds. Xcode restarted the runner during CONF-E after the timeout and CONF-E passed in 131.823 seconds. The summary attributes the only failure to the performance test. Heavy host load accompanied this run. Causation is unproven.

The current Debug 100k episodes plus 100k progress workload read 22,567,546 bytes and exported 29,467,805. The transaction took 23.353 s, WAL reached 11,898,592 bytes, RSS was 184 MiB, process peak 434 MiB and sampled footprint 51 MiB. The [earlier measurements](M1_ATOMIC_BACKUP_SERVICES.md) at lines 227–259 report Release 100k transaction 5.604 s, export 2.112 s, legacy 120k export blocked, near-limit 47.9 MB input to 48.5 MB output with 47.7 MiB DB, 48.4 MiB WAL and 78 MiB footprint. The Debug near-limit export there took 10.967 s. Input storage, wire arrays, lookup maps, extracted graph and output can overlap. Staging adds output-sized disk use. No device Jetsam conclusion is possible. The synthetic IA-01 probe retains two plans deliberately and is unsuitable for peak memory comparison.

The matching final-remediation Debug iPhone and optimized Release iPad summaries record 266 and 264 successful executions respectively. They are historical evidence. This review rebuilt Release and reran the full Debug suite locally. It did not repeat the entire optimized iPad suite. The historical native-execution.log retains earlier cutoff and legacy failures. The new isolated host ran four audit tests including failed cleanup, commit race, import-only bypass and generation Int64.max−1 rejection. Only source inspection covers revision exhaustion and some cancellation points. Real iOS SIGKILL, simultaneous arbitrary processes and every possible I/O fault were not independently exercised.

**Targeted retry also failed with exit 65.** [Retry evidence](M1.6-evidence/retry) uses the identical Debug binary on the same device. Three of four tests passed. The same 300-second timeout was reported after 354.094 s. Both attempts completed 100k export and replacement over the populated database. Neither provided a fresh complete legacy 120k and near-50-MiB operational measurement series. The 52 MB independent restore is separate. This repeatable verification gap keeps M1.12 partial in this review. Reproduce on an idle host with unchanged limits, isolate phase costs and retain both failures before making a new full-pass claim.

## Findings in severity order

### IA-01 · P1 · Import-only acknowledgement can be bypassed before replacement

**Confirmed with high confidence. Blocks M1 under D-02 Option A, BACKUP-002/004 and plan lines 53,68.** The option is available to app code. No current production caller explicitly disables it. It is not a switch an untrusted JSON document can select.

1. Run [AuditOnly.bytePreview](M1.6-evidence/AuditOnly.swift) with the isolated host harness described in [commands](M1.6-evidence/commands). Start from the minimal v3 reference, add 6,250 unique favorite movies with 8,192 ASCII title units and omit optional null metadata. The valid input occupies 52,254,638 bytes. Canonicalization materializes those fields.
2. Prepare twice with BackupRestoreService.prepareImport(data:), first normally and then with checkEncodedByteLimit set to false. Use confirmReplaceAllPortableData without import-only acknowledgement for the latter and read live eligibility after commit.
3. Expected both previews to warn and reject ordinary confirmation before any replace. [Actual host log](M1.6-evidence/host) shows true then false, committed generation 2 and revision 1 with empty blockers and no byte estimate. The live service observed at least 52,432,021 bytes against 52,428,800. This is a lower bound. Passing audit assertions reproduce the defect.

BackupRestoreService.swift:53–125 forwards the option on all three entry points. BackupGraphValidator.swift:781–790 and CanonicalBackupV3Encoder.swift:59–81 treat an unmeasured result as blocker-free. BackupDiagnostics.swift:253–263 and ValidatedBackupSnapshot.swift:124–129 derive readiness from that empty list. BackupRestoreService.validateConfirmation:425–453 therefore accepts an ordinary replacement. The previous database can be replaced without warning that the new one cannot be backed up in v3. The final byte sink still protects the destination.

Require a complete eligibility result before registering every operational plan. Keep measurement shortcuts internal to paths that cannot produce confirmable plans. Pass the same effective ceiling through both stages. Add data, file and chunk-source regressions for exact equality and canonical expansion, rejecting ordinary confirmation with unchanged dump, then acknowledging explicitly, reopening and checking retention and blocked file publication.

### IA-02 · P2 · Wide ignored objects amplify work and delay cancellation

Confirmed, high confidence. StrictJSONReader.swift:454–565, especially the switch over stack[lastIdx], local seenKeys insertion and reassignment. BackupWireDecoder.swift:176–188 reaches this on unknown fields and deferred data. The stack still owns the old Set during mutation, forcing copy-on-write. Neither the skip loop nor the synchronous decode/graph passes poll cancellation. BackupRestoreService.swift:58–74,83–98 checks around them.

Run parser/run.sh and compare equal totals of 65,536 keys. At widths 256, 512, 1,024, 2,048 and 4,096 the optimized host took 0.264, 0.371, 0.810, 1.367 and 2.288 seconds respectively for 693–769 KB while builds were running. Timings are illustrative. Cost should broadly track bytes and values. Repeated set copies instead grow quadratically within each object's allowed width. A valid ignored field can delay a cancelled import. D-02.1 approves the bounds, not this overhead. Mutate a uniquely held set, add periodic cancellation checks and test fixed-total varying widths, cancellation during a wide skip and escaped duplicates at the last key. No independent closure block.

### IA-03 · P2 · Memory source traps on sliced Data

Confirmed, high confidence. BackupInputReader.swift:10–23 MemoryBackupByteSource.readChunk assumes indices start at zero. Run the final line of [parser probe](M1.6-evidence/parser/main.swift) after constructing Data([0,49,50]).dropFirst(). Expected one byte 49. The optimized child terminated with illegal instruction on range 0..<1 with startIndex 1. This is a process crash for the incremental adapter under BACKUP-002. The ordinary file and direct Data routes do not use it. Index relative to startIndex and bound the requested length by remaining count before adding. Test empty, sliced, multi-chunk and Int.max requests. No independent block given current usage in StrictJSONAndNumericTests.swift:109 only.

### IA-04 · P2 · Failed exit cleanup leaves a live database unable to write

Confirmed with high confidence in AuditOnly.cleanup using the real GRDB queue. AppDatabase.swift:75–79,135–165,167–175,254–289,324–333,379–389. Inject duringPortableCleanup and duringExitCleanup together, then capture another fence on the same handle. Expected retries to work once ownership is released. An abandoned odd generation continues to reject writes and restore preparation. The actor is idle and the safe recovery method has no production retry caller. Reads including ordinary export remain possible. Reopen or explicit recovery advances to even. This is an availability defect under R-08, without evidence of lost facts. Invoke the existing lock-protected recovery on explicit retry, then recapture state, never reuse stale fences. Test same handle, a surviving peer and a still-locked active owner. No independent block given cold reopen recovery.

### IA-05 · P2 · Cascades repeatedly scan release_events

Confirmed, high confidence. PortableSchema.swift:193–211 defines partial unique indexes by event type. FK probes on parent deletion lack those predicates. Run sql.py and inspect EXPLAIN for DELETE by primary key on media, seasons and episodes. All three show SCAN release_events where indexed lookup is expected. R-06 populated measurements used only 1,000 events even at 120k episodes. Per-parent scans compound during partial eviction. PortableStore.swift:450–458 clears events first during replace. Add leading FK indexes or equivalent measured deletion strategy, verify search plans and remeasure space on dense events. No independent block for M1 replace.

### IA-06 · P2 · Invariants can drift through lower-level writes

Confirmed by SQL and source, high confidence. PortableSchema.swift:26–34,167–191 checks retention when its own row changes. PortableStore.swift:122–164,425–444 permits series runtime without an explicit retention reason and relies on retention for pruning. Clear runtime on retained series or delete the last alias in sql.py. Both succeed with clean FK checks despite inconsistent retention or missing identity. Conversely a cached positive series runtime enters BackupGraphValidator.swift:1093–1102 even without retention and blocks export until removed. Expected protected imports to keep their required value and disposable cache to stay out of eligibility. Current restore installs reasons in the transaction. No ordinary M1 user action demonstrated these SQL bypasses. Define explicit resolution operations and guard runtime and last-alias changes while allowing intentional whole-media deletion. Test update, owner transfer, prune, deletion, replacement and re-export. D-02, R-03. No independent block, disposition before new mutation APIs.

### IA-07 · P2 · Incomplete eligibility can be mistaken for a final verdict

High confidence from source. PortableStore.swift:349–425 counts all stored rows. CanonicalBackupV3Encoder.swift:86–109 evaluate(inputs:) has neither clock nor encoded bytes. For a personally linked movie whose watched day is ahead of the sampled export cutoff it returns no blocker while BackupExportService.swift:42–78 blocks. With 50,001 disposable movie rows the count check instead overblocks compared with filtered live extraction. BackupDiagnostics.swift:253–263 also labels every nonempty reason list import-only, including a temporary clock blocker. Expected callers to distinguish a partial screen and transient clock failure from enduring import-only status. Live publication rechecks and persists no temporary flag. Remove or narrow the partial API and separate transient reasons. Test both examples and clock recovery against actual serialization. D-02.3, no independent block.

### IA-09 · P2 · Cancellation before COMMIT can be recorded as post-commit

Confirmed with high confidence. AppDatabase.performReplacementDetailed:351–377 checks cancellation before the beforeCommit hook, then updates coordination and commits without checking again. BackupRestoreService.swift:231 combines the late observation with Task.isCancelled. [BarrierAudit.cancelAtCommit](M1.6-evidence/BarrierAudit.swift) pauses at that hook, reads generation 1/revision 0/English on a second connection, cancels and then releases. [Result](M1.6-evidence/second) is a committed Italian database at generation 2/revision 1 with wasCancelledAfterCommit true. M1_ATOMIC_BACKUP_SERVICES.md:156 predicts rollback until SQLite commit. The outcome accurately reports durability but the flag cannot date the request. The hook widens a real scheduling window. BACKUP-004 atomicity holds. This is a cancellation and reporting gap, not evidence that a committed restore is reported as rolled back. No independent block. Define the irreversible handoff, check cancellation immediately before it, and describe post-commit observation accurately. Retain the barrier test alongside tests cancelling during preference write and in post-commit handling.

### IA-08 · P3 · Some green tests do not establish the stated condition

Confirmed from source. BackupConcurrencyAndLiveExportTests.swift:227–233,274–280 creates tasks then releases gates without proving enqueue. BackupOperationalRestoreTests.swift:254–263 and CorrectedAndroidReturnTests.swift:28–38 permit a Keychain write failure to skip preservation. ConfEConfFAndParserDifferentialTests.swift:590–633 checks DB callbacks and successful export but without artifact output has no independent full byte/fact oracle there. Run without BINGEE_CONFORMANCE_OUT_DIR and inspect these branches. Expected deterministic queue order and explicit capability evidence. Stale rejection may occur entirely after completion, and successful serialization alone misses omissions. Use an arrival signal, require verified Keychain status for credential claims and run an independent comparator or fixed expected projection in-process. Retain the external sealed checks. R-05/R-08 and verification quality. No independent block.

### IA-10 · P3 · Test cleanup unlinks open SQLite files

Confirmed by native diagnostics. BingeeTests/Persistence/PersistenceTests.swift:230–236 withDatabaseLocation unconditionally removes the temporary directory on scope exit. BackupConcurrencyAndLiveExportTests.swift:11–13,168 onward opens pools in that scope. Run the Debug suite and inspect the SQLite messages during these tests. Expected clean shutdown. SQLite reports vnode unlinked while in use and invalidated open descriptors. Tests can pass despite invalid fixture teardown. No production corruption established. Ensure tasks and observations finish and pools close before deleting fixtures, then check repeated runs for these messages. R-05 evidence quality. No independent block.

## Conformance evidence

[Direct byte comparisons and Room summary](M1.6-evidence/routes) and [comparison code](M1.6-evidence/routes.py) cover both sizes and repeated exports. Historical Android 1.3.1 build 12 Room 9 parent `f204d8ec23f43b10d6500093676f83369b8bcaf2` remains distinct from proposed uncommitted Room 9 tree `777a85099d909a8534f62523cfab3869019aa04b`. Checked corrected source/proposed-reference.txt against the patch and source-list digests, changed paths and correction notes. The patch removes blank-title guards, preserves raw titles and adjusts presentation. Neither complete Android source tree nor an independent Windows build was available for Git tree reconstruction. Android execution below is archived Windows WHPX/API 37 instrumentation evidence, not a local rerun. See corrected harness/M15ReceivingTest.kt:107–153,201–217,312 onward, verification/commands.txt, corrected-routes.log, comparisons.log and CONF-*/Room assertions. The harness delegates to production validation, restore and createPortableBackup. Independent SQL and projection outputs constrain round-trip blind spots.

| Route | Assessment under D-03/D-04 | Specific evidence |
|---|---|---|
| CONF-A | VERIFIED | Bootstrap reference/harness seeds and PROVENANCE, outbound CONF-A verification files. Android 603/5,506 byte originals equal Swift re-exports over sentinel databases. |
| CONF-B | VERIFIED | IOSOriginExportHarnessTests.swift:21,132,269 seeds real GRDB. Historical full input rolled back on empty episode 55111. Corrected Room assertion files show FK and integrity checks and technical cleanup. |
| CONF-C | VERIFIED | Both Android originals equal Swift intermediate, corrected Room writer and repeated output. |
| CONF-D | VERIFIED | Both seeded Swift files equal corrected return and repeat. CorrectedAndroidReturnTests.swift:12–72 pins return hashes, restores over sentinels, reopens, repeats and compares file bytes. Historical full failure stands. |
| CONF-E | VERIFIED | D-04.3 only. Final remediation comparisons.log records 20 Swift DB cases. Corrected CONF-E/NORMALIZATIONS.md preserves raw leading-zero and artwork differences and explains offset/default oracles. Android received 19 normal-heap cases plus the supplemental 384 MiB large-v1 run. Room SQL retains metadata/runtime that its writer omits. No universal legacy claim. |
| CONF-F | VERIFIED | Scoped D-03.3/D-04.4. Final comparisons.log identifies 21 Swift negative cases. Corrected CONF-F/late-rollback.txt records all 18 tables and device state unchanged after abort/reopen, cancellation and retry. stale-preview.txt records Android accepting obsolete confirmation. Swift rejects stale revisions. |

These results apply to the exercised profiles. No vector in the sealed routes tests every combination of service options. Original raw failures and later successful runs remain separate. The host interruption log under ios-to-android/verification records child exit -9, 19 unchanged non-coordination tables, generation 2 and integrity ok. That is macOS process recovery. The fallback in BackupFaultInjectionAndRecoveryTests.swift:445 cannot establish iOS app termination recovery.

## Risk coverage

| Risk | Status | Evidence and remaining boundary |
|---|---|---|
| R-01 | VERIFIED | Signed tuple order and episode_viewing_chronology, PortableRecordTests:7. Android textual ordering remains separate. |
| R-02 | DEFERRED BY APPROVED SCOPE | Essential metadata persists. Offline Details and shell integration M2–4. |
| R-03 | PARTIALLY VERIFIED | Graph alias collision checks and retained rows pass. Finding IA-01 concerns disclosure. |
| R-04 | VERIFIED | PortableSchema:60–91 and SQL rejects including paired null and monotonic update. |
| R-05 | VERIFIED | PortableStore:450 and BackupOperationalRestoreTests:235,692,737. Future technical tables must join cleanup when introduced. |
| R-06 | PARTIALLY VERIFIED | Populated plans reproduced, cascade scans IA-05. |
| R-07 | VERIFIED | PortableSchema:94–130 and PortableRecordTests:292, cache state independently cleared. Provider refresh comes later. |
| R-08 | PARTIALLY VERIFIED | PersistenceTransactionTests:72,177 and fault tests. Live abandoned generation and scheduling gaps below. |
| R-09 | DEFERRED BY APPROVED SCOPE | Notification reconciliation M6. |
| R-10 | DEFERRED BY APPROVED SCOPE | TV Time provenance and reimport M7. |
| R-11 | VERIFIED | Unique per-target release indexes, parent triggers and BackupOperationalRestoreTests:344. Calendar projection M6. |
| R-12 | VERIFIED | Integer time, byte equality and cutoff regressions on current runtime. Cross-runtime projection pending. |
| R-13 | DEFERRED BY APPROVED SCOPE | Conditional Undo M2. |
| R-14 | DEFERRED BY APPROVED SCOPE | Version grammar and release channel M4/M7. |
| R-15 | VERIFIED | ExactJSONInteger, independent extrema and StrictJSONAndNumericTests:299,370. |

Additional registry items (IMPLEMENTATION_PLAN.md:106–130) remain explicit. Swift parser differences are approved. Room 10 verification is DEFERRED BY APPROVED SCOPE for M1, mandatory before interoperable public distribution. D-04.4(a–h) respectively require title fidelity including blank vs null, real-clock cutoff safety, supported heap and diagnostic accuracy including ART allocation vs JVM TOO_LARGE, lossless legacy eligibility, stale plan rejection, duplicate decoded members, resolved alias conflicts and one Continue Watching row for aliases 5501/95501. Preserve Room 10 undo_token and adapt conflicting history/test hunks per source/ROOM10_PORT.md. None was established on the active branch.

CONF-G/H are DEFERRED BY APPROVED SCOPE. ARM64/Xcode 27.2 final verification, iOS 17 and 18 runtime execution and physical-device memory safety are NOT VERIFIED. D-01 permits local development and specifies a final ARM run. The plan at lines 62–63,87–90 does not list these as local M1 exit tests. Keep them pending, including the final host obligation. Neither owner environment evidence nor a deployment target constitutes execution.

## Acceptance assessment

The active plan groups the work in four rows (lines 65–70), increment summaries and an exit paragraph at line 90. It does not define separate M1.A1–A5 texts. The identifiers below index that content for review. The groupings are an audit crosswalk, not new owner criteria. In particular lines 61–62 identify M1.11 with scoped conformance and M1.12 with verification.

| Task | Status | Basis |
|---|---|---|
| M1.01 | VERIFIED | Project, pin, simulator build flags and clean builds above |
| M1.02 | VERIFIED | Values probe, PortableDomainTests, PortableTimeTests, PortableRecordTests |
| M1.03 | PARTIALLY VERIFIED | v0 migration, fresh STRICT SQL, IA-05/06 |
| M1.04 | PARTIALLY VERIFIED | WAL isolation, records, observation, recovery gap IA-04 |
| M1.05 | PARTIALLY VERIFIED | Strict JSON and acquisition, adapter crash and wide object IA-02/03 |
| M1.06 | VERIFIED | Version dispatch, 46-case corpus, D-02.1/2 differentials |
| M1.07 | VERIFIED | Graph validation, typed alias preflight, personal consistency and retention |
| M1.08 | FAILED | Operational plan and preview omit a required blocker in IA-01 |
| M1.09 | PARTIALLY VERIFIED | Atomic replacement and stale fences work, confirmation boundary IA-01 |
| M1.10 | PARTIALLY VERIFIED | Live writer and publication pass, divergent assessment IA-07 |
| M1.11 | VERIFIED | Scoped CONF-A–F in route table, historical failures retained |
| M1.12 | PARTIALLY VERIFIED | Matching final remediation source seal and native summaries, independent builds and initial Debug timeout above |

| Acceptance grouping | Status | Evidence |
|---|---|---|
| M1.A1 Foundation | VERIFIED | D-01 local stack, project and lockfile |
| M1.A2 Portable values, storage and measurements | PARTIALLY VERIFIED | Domain battery, SQL and R-06, IA-05/06 |
| M1.A3 Backup contract | FAILED | D-02 Option A exception IA-01 despite correct default path |
| M1.A4 Atomic replace, fencing and recovery | PARTIALLY VERIFIED | Deferred failure dump, fault injection, IA-04 and cancellation boundary |
| M1.A5 Reproducible verification and interoperability | PARTIALLY VERIFIED | D-04 scoped routes, test limitations IA-08, outstanding environment checks |

The plan accurately separates historical and corrected Android, later release obligations and M1.5 verification. Its line 53 claim of separate exact acknowledgement needs qualification for IA-01. Line 47's O(N) description applies to indexed resolution only. Sorting for canonical output and ignored-object scanning require separate accounting.

## Remediation order and closure recommendation

1. Close IA-01 at the operational plan boundary. Repeat the 6,250-favorite vector, full rollback comparison, import-only reopen tests, canonical writer limits and affected native routes. Seal the changed source and evidence together.
2. Resolve or explicitly track the cancellation boundary, parser work, live recovery, slice trap, retention, eligibility and FK plans. Preserve the existing profile and owner decisions. Prioritize recovery and retention before adding mutation callers.
3. Strengthen queue-order, teardown, Keychain and in-process conformance assertions. Keep deferred runtime and Room 10 work visible through release.

**BLOCKED — remediation or missing mandatory evidence required.** The owner retains the closure decision. This audit neither closes M1 nor starts M2.
