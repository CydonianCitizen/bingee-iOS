# M1.6-R2 · Restore recovery, SQL integrity and cancellation

M1 remains open for independent review. This run covers M1.03–04, the affected M1.08–10 service paths and the atomic replacement checks in M1.A4. The [first audit](M1.6-evidence/prior.md) and [second audit](M1_INDEPENDENT_AUDIT.md) retain their original assessments. The [active registry](../../IMPLEMENTATION_PLAN.md#active-independent-m1-findings) tracks subsequent remediation.

**Resolved in R2, pending independent review** — IA-04 / M16-F01, IA-06 / M16-F04 and IA-09, all P2. The original cases and required regressions passed. The two audit documents are hash-pinned. Status changes are in the active findings table of IMPLEMENTATION_PLAN.md.

| Run | Declarations | Executions passed | Failed / skipped | Performance |
|---|---:|---:|---:|---:|
| [Debug](M1_REMEDIATION_R2-evidence/Debug.json) · [tests](M1_REMEDIATION_R2-evidence/Debug.txt) | 105 + 2 UI | 288/288 | 0 / 0 | 169.723 s |
| [Optimized Release](M1_REMEDIATION_R2-evidence/Release.json) · [tests](M1_REMEDIATION_R2-evidence/Release.txt) | 105 + 2 UI | 288/288 | 0 / 0 | 20.202 s |
| [Release without artifact output](M1_REMEDIATION_R2-evidence/no-output.json) · [tests](M1_REMEDIATION_R2-evidence/no-output.txt) | 105 | 286/286 | 0 / 0 | 23.600 s |

All three runs passed the same Swift test names in 21 suites. The two complete runs include both UI cases. The no-output run omits the UI target by command. The simulator emitted 7, 4 and 2 SQLite unlink warnings respectively, with corresponding invalidated descriptors. See verification history below. The [bootstrap verifier](M1_REMEDIATION_R2-evidence/bootstrap.txt) passed all 77 files. git diff --check passed.

## Source and independent reproductions

Git base `8e021533384a845cccb96520cf6392b0917574dd` has local work from before R2. [Post-R1 manifest](M1_REMEDIATION_R2-evidence/POST_R1_SHA256SUMS) matches all 90 R1 inputs, SHA-256 of manifest `221b78dd6ac0fdccb29897c0624254111bb370f1468b03536d763e1bd99c841c`. [R2 manifest](M1_REMEDIATION_R2-evidence/SWIFT_SOURCE_SHA256SUMS) covers 92 files including untracked sources, project, tests, fixtures and Config, SHA-256 `d3b63ef119ed42e3d13167907ce85f7289d454cccee043ecde94a2884aff273e`. [Reversible source delta](M1_REMEDIATION_R2-evidence/R2.patch.gz) is relative to the actual post-R1 tree. No owner decision, Android source, bootstrap file, wire schema or historical artifact changed.

The [pre-edit host log](M1_REMEDIATION_R2-evidence/before.txt) records five probes in an isolated SwiftPM copy using real GRDB. Green baseline assertions include known-bad behavior. The [SQL log](M1_REMEDIATION_R2-evidence/sql-before) comes from the original audit probe. None of the following findings had been fixed by R0 or R1.

| Active finding and original case | Initial state, expected behavior and actual result before R2 |
|---|---|
| IA-04 / M16-F01 · AuditOnly.cleanup and liveAppDatabaseHandleWedgesPermanentlyAfterFailedExitCleanupOrCrashedPeer | Fresh memory queue, v0 + v1, no media, personal or technical rows, default English preferences, generation/revision 0/0. Prepare and confirm the immutable Android reference minimal v3 (Italian, DARK). Throw duringPortableCleanup then duringExitCleanup. The replacement rolled back and left 1/0 with no owner. A new fence should recover to 2/0. Instead it threw restoreActive. Export still returned 620 bytes at the sampled host clock. Only explicit recovery advanced to 2. This corrects the first audit's export claim. |
| IA-04 / M16-F01 · surviving peer | Same empty file-backed initial state. Open another connection, commit generation 1 without a lock, simulating death after admission. The already-open service rejected preparation with restoreAlreadyInProgress and both write and captureFence with restoreActive, still 1/0 English. A new operation should safely recover without relaunch. |
| IA-06 / M16-F04 · cached series | Same fresh memory state. PortableStore.insertMedia accepted TMDB SERIES 1, title Synthetic, runtime 45, no personal facts or retention. Live eligibility reported both metadata-only and runtime blockers. The ordinary insertion should reject this value before SQL. Adding SERIES 2 with title A and moving the only alias to local ID 2 also succeeded, leaving ID 1 without identity. |
| IA-06 / M16-F04 · direct SQL | [Exact v1 setup](M1.6-evidence/sql.py) uses WAL, foreign keys, default preferences, 0/0, local series 1 and movie 2 with the same Int64.max alias in their respective kinds, byte titles 6500cc81 and c3a9, runtime 45 retained from v3, membership, favorite, rating, season zero, episode, viewing and airing. After removing membership and rolling back a failed deferred commit, clearing runtime and deleting all aliases both succeeded. Each foreign_key_check was empty. Both commits should fail. |
| IA-09 · BarrierAudit.cancelAtCommit, second audit only | Fresh file pool, 0/0 English, same minimal v3. Stop inside beforeCommit. Independent WAL read saw 1/0 English. Cancel, release, await. Expected rollback to 2/0 English. Observed committed 2/1 Italian with wasCancelledAfterCommit true. The cancellation request preceded the durable change. |

## IA-04 / M16-F01 · Recovery and fences

AppDatabase.init used the correct recovery primitive. The live paths rejected odd generations without calling it. AppDatabase.captureFence now attempts one recovery on odd state and rereads all requested fields. This also covers BackupRestoreService.registerPreparedPlan. AppDatabase.writeOnce checks parity in the writer transaction. Only its private precondition error, before invoking the caller, can cause write to leave that transaction, recover independently and recheck once with the **original** WriteFence. A body error never triggers replay. A new owner winning the race can still cause a safe busy rejection.

RestoreAdmission protects the local owner. File-backed recovery acquires the existing nonblocking exclusive sidecar lock and rechecks the persisted generation inside a write. The in-memory queue has a single serialized writer. Only an odd value below Int64.max can advance by one. Recovery preserves revision, preferences, local IDs and all data. Concurrent attempts can observe clean or busy, with exactly one advancement. Admission still requires room for two generation steps and one revision. Fences check generation, language and revision as requested inside the write. A stale plan cannot acquire a fresh fence by applying it. Replacement itself never retries. Plan ledger failures, cancellations and R0 acknowledgement binding remain in effect. The lock assumes cooperating handles using the same sidecar path.

| Interruption boundary | Durable result and next operation |
|---|---|
| Before admission commits | No replacement writes. Cancellation before admission leaves the existing generation. |
| After admission or inside replacement | Odd generation is durable. Readers see the previous committed state. A normal failure rolls back the replacement. Process death releases the lock and SQLite discards uncommitted changes. |
| During rollback cleanup | Cleanup advances only generation. Failure reports both errors. New fence capture or write may recover the abandoned generation. No plan is replayed. |
| SQLite commit succeeds | Data, preferences, even generation and incremented revision commit together. The rollback cleanup hook runs only on failure. There is no separate success-side generation update. |
| After cleanup or commit before delivery | Lock and local admission are released. On process loss the database retains the last commit. An undelivered outcome cannot authorize another replacement. A post-commit handler failure returns committedWithPostCommitFailure. |

This implements BACKUP-004, D-03.3 and R-08. R-09 in the immutable risk list concerns notification delivery. It supplies no additional recovery rule here.

## IA-06 / M16-F04 · Persisted identity and retention

The v1 composite FK proved that each alias had a suitable owner. It did not require a media row to have any alias. The v1 retention triggers checked only changes to the reason row. PortableStore.insertMedia checked the implication from retention to runtime in one direction. PortableStoreSnapshotIO stages media, aliases and retention separately, so a last-alias check on every statement would reject valid transactions.

AppDatabase.requiredMigrationIDs and migrator append PortableSchema.integrityMigration (`v2_media_integrity`). Both existing migrations stay unchanged. Before backfill, inconsistent v1 identity, asymmetric runtime retention or mixed source versions throw PersistenceError.inconsistentMediaRequiresReview. The owner must determine the missing identity, original value or provenance before retrying. No deletion, synthesized runtime or automatic reclassification occurs. GRDB also checks foreign keys. A fresh install runs all three migrations.

* **Database enforcement.** PortableSchema.integritySQL creates one internal media_requirements row per owner. It points to one owned alias by a deferred composite FK backed by unique (media_id, external_id). Zero is an impossible external ID pending insertion. Triggers select another owned reference on removal. This reference has no wire ordering semantics. Alias UPDATE cannot change identity or owner. The v1 qualified primary key and media-kind FK still apply. Removing the last alias must be followed by an owned alias or whole-media deletion in the same transaction. The internal row cascades with media. It cannot be independently deleted or reassigned.
* **Runtime and protection.** A positive series runtime requires the matching retained_media composite key by commit. NULL deliberately disables that FK for movies and series without runtime. The reverse v1 checks still require an actual series value. Series runtime is immutable in place, including NULL transitions. Movie runtime remains editable. Retention reasons and version are protected while the owner exists. Two reasons from the same source may coexist. Metadata-only records retain their provenance when personal facts make them eligible again. Prune still excludes retained media. Intentional whole-media deletion and confirmed replacement cascade. No automatic resolution discards a protected value to achieve eligibility.
* **Supported APIs.** PortableStore.insertMedia now requires exact correspondence between positive series runtime and explicit import retention. Ordinary cache insertion must omit series runtime. Bulk restore uses the validated plan and deferred constraints. Only the typed path establishes provenance, validates text and orders aliases. SQL with foreign keys disabled, arbitrary DDL and direct delete/reinsert of whole entities fall outside this guarantee. No new personal mutation or export API was introduced.

The [direct probe](M1_REMEDIATION_R2-evidence/probe.py) applies production v1 SQL and the appended DDL with foreign keys enabled. [Results](M1_REMEDIATION_R2-evidence/sql-after) cover 29 rejected statements or transactions, including same-kind owner transfer, mixed kind, NULL shape, parent and position, retention, missing identities and missing runtime reason. A second reader saw the old rows during an invalid deferred transaction. Rollback restored the original dump. The extended cases check dump equality on every rejection, exact qualified aliases, delete/reinsert within one transaction, cascades, foreign_key_check and integrity_check. Release event scans remain tracked under IA-05.

## IA-09 · Cancellation and publication

The cancellation bridge already covered synchronous replacement work. Its final poll preceded the hook and coordination UPDATE. AppDatabase.performReplacementDetailed now checks inside admission and again **after** the hook and reversible update, just before returning .commit to GRDB. There is no suspension in either transaction. Cancellation observed up to the last poll rolls back. A request racing the handoff or SQLite COMMIT can still end in a commit. The continuation reports the actual SQLite outcome. BackupOperationalModels documents wasCancelledAfterCommit as an observation after success, without dating the request. This refines the pre-commit wording in [M1.4 section 8](M1_ATOMIC_BACKUP_SERVICES.md).

StrictJSONReader.countValue and BackupGraphValidator poll at 256-value or indexed row intervals in their main loops. CanonicalBackupV3Encoder checks during measurement and output. Cancellation propagates through the throwing measurement and evaluator instead of becoming a size blocker. BackupRestoreService handles cancellation during representability recheck and fence acquisition. BackupExportService maps cancellation to the typed export result. BackupInputReader checks chunk boundaries and PortableStoreSnapshotIO checks stages and row batches. A synchronous read, UTF-8 pass, individual token, sort, SQL statement or filesystem call may finish before the next check. There is no wall-time guarantee.

The last publication check follows staged write, fsync, close and the existing pre-publish hook. Successful same-directory rename is final. A nonthrowing publication observer and an encoding observer on the existing test injector permit deterministic cancellation. Before rename the service unlinks only its own unpublished temporary file. After success it returns the published result. Crash-time cleanup of orphan files and power-loss durability are outside these tests.

## Corrected reproductions and regression coverage

The [corrected host log](M1_REMEDIATION_R2-evidence/after.txt) records 14 passing Swift Testing declarations in six suites. The exact original cleanup now returns a fresh generation-2 fence and a subsequent explicit check reports clean. The simulated peer case permits preparation, a new empty write and fence capture, ending at 2/1 English. Cache insertion throws invalidRecord and the empty export has no blockers. The original beforeCommit barrier now returns cancelledAfterAdmissionRolledBack at 2/0 English. The admission cap of Int64.max−1 still fails safely. [Revision exhaustion](M1_REMEDIATION_R2-evidence/overflow.txt) separately verifies recovery with revision Int64.max, rejection of both writes and replacements, and complete sentinel preservation.

* **Real macOS termination.** [LivePeer.swift](M1_REMEDIATION_R2-evidence/LivePeer.swift) keeps the Swift pool open. The Python child in the existing interruption harness owns the sidecar, commits generation 1 and signals over a pipe while holding an uncommitted DELETE. The parent refuses a fresh fence, sends SIGKILL, waits for signal 9, then obtains generation 2 and revision 1 on that same handle. It compares all 18 app data tables including preferences and the new requirement rows and rejects the old fence. The unchanged verify-interruption.py separately ran seed, live-owner detection and cold reopen with child exit −9, 20 identical non-coordination tables including sqlite_sequence and grdb_migrations, and integrity ok. These are real child deaths with simulated replacement SQL. No iOS process was killed.
* **RestoreRecoveryR2Tests.swift.** Tests cover double-fault rollback over populated data, same-queue recovery, an old write and plan rejected before fresh success, concurrent attempts with one generation advancement, separate peer injections before preparation and ordinary write, and odd Int64.max. Barriers cover acquisition, admission, beforeCommit, encoding, staging and post-rename delivery. Independent reader dumps verify the old state. Publication checks use existing bytes, directory contents and a fixed-clock retry. The existing BackupFaultInjectionAndRecoveryTests also cover a locked owner, cold recovery, all 11 pre-commit faults, deferred SQL failure, cancellation before admission, during preference writes and during post-commit handling.
* **MediaIntegrityR2Tests.swift.** The real migrator stops at v1 and seeds all original data tables. After upgrade, every original row matches, the two new owner references are checked, pruning removes nothing, reopen still blocks export and a confirmed replacement regenerates local IDs. A separate connection joins aliases, ratings and viewing to verify MOVIE 77, rating 8 and watched nanoseconds 1. Retention clears with the old owners, FK checks pass and export succeeds. Four inconsistent upgrades preserve the v1 migration ledger and data. Direct mutations exercise both retained reasons and runtime, owner changes, deletion, prune and replacement.
* **Existing test expectations.** BingeeTests.swift, PersistenceTests.swift and BackupOperationalRestoreTests.swift now expect v2. The direct SQL seed gives the third series its own identity. BackupImportAcknowledgementTests.swift checks the extra populated sentinel table, total schema size and all 6,250 requirement rows. Original wire values, acknowledgements, byte limits and time limits are unchanged.

## Reproduction instructions

Run from the root. Environment was macOS 26.7.3 (25G342) x86_64, Xcode 26.5 (17F42), Swift 6.3.2 in Swift 6 mode, iPhone 17 Simulator iOS 26.5 (23F77), SQLite probe 3.51.0, GRDB 7.12.0 revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c`. Both app configurations build, sign and validate the embedded BingeeWidgets extension in the clean Bingee scheme. Simulator tests use English, US and the R1 generated fixture profile. Run [baseline.sh](M1_REMEDIATION_R2-evidence/baseline.sh) on an isolated post-R1 copy before the final host run. Reversing the archived delta in scratch reproduced all 90 original hashes. The host script reuses the scratch package and swaps in production Swift and current tests.

```bash
d=/private/tmp/r2
e=docs/run-reports/M1_REMEDIATION_R2-evidence
mkdir -p "$d"
cp -cR /private/tmp/r1/Packages "$d/Packages"
cp "$e"/{native,run,compile}.sh "$d/"
# From the isolated post-R1 tree with the R2 evidence scripts available
bash "$e/baseline.sh"
# From the R2 tree
bash "$e/host.sh"
bash "$e/overflow.sh"
python3 -B "$e/probe.py"
python3 -B ios-bootstrap-v2/backup/fixtures/generate.py --boundary "$d/generated"
bash "$d/native.sh" Debug build
bash "$d/native.sh" Debug focused -only-testing:BingeeTests/RestoreRecoveryR2Tests
bash "$d/native.sh" Release build
bash "$d/compile.sh" Release
bash "$d/run.sh" Debug
bash "$d/run.sh" Release
bash "$d/native.sh" Release no-output -only-testing:BingeeTests
python3 -B ios-bootstrap-v2/docs/run-reports/verify-package.py
git ls-files -co --exclude-standard -z 'Bingee*' Config | xargs -0 shasum -a256
git diff --check
```

The [native script](M1_REMEDIATION_R2-evidence/native.sh) uses the recorded simulator ID and pinned package cache. [run.sh](M1_REMEDIATION_R2-evidence/run.sh) invokes the sealed artifact verifier. Compilation of Release overlapped earlier Debug work. Tests use separate result bundles and output roots. The no-output command keeps fixture inputs available and omits the optional output environment variable.

## Verification history

[Clean Debug](M1_REMEDIATION_R2-evidence/Debug-build.txt) and [clean Release](M1_REMEDIATION_R2-evidence/Release-build.txt) passed for Bingee and BingeeWidgets. The [optimized test build](M1_REMEDIATION_R2-evidence/Release-compile.txt) confirms -O. The [focused Debug run](M1_REMEDIATION_R2-evidence/focused.json) passed all eight recovery and cancellation executions.

Failures, interruptions and diagnostics are retained separately from the completed runs.

* An initial checksum invocation from inside the evidence directories could not resolve repository-relative paths. From the repository root all 30 audit, 24 R0 and 27 R1 files passed. Both original audit document hashes matched.
* The [first corrected host run](M1_REMEDIATION_R2-evidence/host-first.txt) failed one new independent migration query. Both movie_viewing and media_aliases have kind. Qualifying media_aliases.kind fixed the assertion without changing production. The rerun passed the full host set. SwiftPM warned about five unhandled JSON files, GRDB Any/Sendable diagnostics and four redundant test #require calls.
* Two incomplete Debug actions were stopped during the corpus. [First](M1_REMEDIATION_R2-evidence/obsolete.txt) to update the old R0 table inventory for v2, [second](M1_REMEDIATION_R2-evidence/unqualified.txt) to compile the qualified migration query. The first interruption produced an Xcode DVT scheme-operation warning. A queued [Release action](M1_REMEDIATION_R2-evidence/overlap.txt) was stopped during package resolution while build-for-testing was active. These actions have no suite verdict. The final actions used fresh result paths and unchanged timeouts.
* Xcode warned about missing AppIntents metadata dependencies and redundant #require calls in BackupConcurrencyAndLiveExportTests.swift at lines 22, 31, 48 and 76. Simulator logs include unavailable UI intelligence XPC service, missing LLDB version metadata, onboarding lookup waits and SQLite fixture unlink/invalidated descriptor diagnostics. The latter persist in the existing concurrent export and observation tests under IA-10. No test isolation or teardown changes were made.

R0's original 52,254,638-byte file (SHA-256 `0b041fa09e64c30f6f05d6cfbf44c85c7bcecde3f33039831ccf1a510402a370`) expands to 52,992,138 canonical bytes. Both configurations measured the first excess at 52,432,014, rejected ordinary confirmation without changing the sentinel dump or coordination, committed all 6,250 favorites with explicit acknowledgement, then blocked live publication. Canonical 52,428,800 and 52,428,801 produced the expected pass and block. Plan mismatch, clock-width recheck, civil-day cutoff and safe retry, immutable acquisition, legacy limits and protected imported facts passed. R1's fixed-total width cases, cancellation during a wide skip, escaped duplicate keys, scalar-distinct Unicode, surrogate handling, exact numbers, sliced Data and file boundaries ran with the original defensive limits.

The operational performance test kept its five-minute limit. Debug and optimized Release took 169.723 and 20.202 seconds. The 100k episodes plus 100k progress input was 22,567,546 bytes and the output 29,467,805. Transaction times were 5,225.8 and 2,129.6 ms. Both blocked export of the retained 120k legacy graph and emitted 48,537,291 bytes for the near-limit 47,925,291-byte input. The separate 150k legacy codec import passed. Simulator timings and memory samples do not establish device limits.

## Conformance and remaining scope

[Debug comparison](M1_REMEDIATION_R2-evidence/Debug-compare.txt) and [Release comparison](M1_REMEDIATION_R2-evidence/Release-compare.txt) both exited 0. Each regenerated all eight representative Swift exports and checked them against the sealed bytes, including direct SQLite inspection of portable facts, parent links, technical state and release events.

| Routes | Minimal bytes | Full bytes | Both builds |
|---|---:|---:|---|
| CONF-A and CONF-C | 603 | 5,506 | Identical |
| CONF-B and CONF-D | 605 | 7,868 | Identical |

Each verifier checked 101 iOS and 166 corrected Android archive payload hashes, 41 matching projections, 20 CONF-E database cases, 21 CONF-F zero-mutation cases, the coherent-clock retry and exact numeric control. Two expected raw CONF-E comparisons exit 1 for the leading-zero reference and nonportable artwork. Their normalized comparisons pass. No CONF-A–D mismatch occurred. Android evidence is the archived corrected Room 9 reference tree `777a85099d909a8534f62523cfab3869019aa04b`, distinct from the original `f204d8ec23f43b10d6500093676f83369b8bcaf2`. No Android execution was repeated.

IA-05 / M16-F03, IA-07 / M16-F02, M16-F06, IA-08, IA-10, M16-F05 and M16-F07 remain open under their existing dispositions. CONF-G/H, the owner ARM64 environment, iOS 17/18 runs, physical-device memory and Room 10 prerequisites remain outstanding. No commit, push, distribution, M1 closure or M2 work.
