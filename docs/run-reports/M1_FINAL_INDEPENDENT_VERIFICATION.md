# M1.6-Final · Independent remediation verification

**BLOCKED — demonstrated defect or missing mandatory acceptance evidence.** 14 December 2026. Keep M1 open. The operational restore acknowledgement works. IA-07 remains open at the internal export boundary, IA-08 has a demonstrated intermittent Release assertion failure, M16-F07 has no owner disposition, and the mandatory D-01.5 run on the second Mac is outstanding. No milestone, source, test, decision, Android or prior evidence changes were made.

## Audited input

I used [AGENTS](../../AGENTS.md), the [active plan and registry](../../IMPLEMENTATION_PLAN.md), [architecture](../../ARCHITECTURE.md), [owner ledger](../adr/OWNER_DECISIONS.md), [BACKUP-001–005](../../ios-bootstrap-v2/backup/CONTRACT.md), [DOMAIN](../../ios-bootstrap-v2/specs/DOMAIN.md) and [conformance](../../ios-bootstrap-v2/audit/CONFORMANCE.md). I reconciled the [first audit](M1.6-evidence/prior.md), [second audit](M1_INDEPENDENT_AUDIT.md), [original probes](M1.6-evidence/commands), [R0](M1_REMEDIATION_R0.md), [R1](M1_REMEDIATION_R1.md), [R2](M1_REMEDIATION_R2.md), [R3](M1_REMEDIATION_R3.md), [R4](M1_REMEDIATION_R4.md), [crosswalk](M1_AUDIT_DISPOSITIONS.md) and [compatibility dispositions](M1_FINAL_COMPATIBILITY_DISPOSITIONS.md) against the current files and fresh runs. The architecture document's M0 checkout paragraph is historical.

- Branch `main`, HEAD `328a865c66fc60e612f17e5eaee7b1633c997606`. [Pre-run porcelain inventory](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/status) has 29 unstaged tracked modifications (5 production, 20 unit, 1 UI, plan, 2 R1 backtraces), no staged entries and 56 untracked report/evidence files. No untracked implementation, configuration or test inputs. No local signing override.
- [96 source hashes](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/implementation.sha256) include 48 application, 4 widget, 32 unit/fixture, 1 UI, 4 project/scheme/lock and 7 Config files. Independent inventory matches R4, SHA-256 `d8e656001ae9ecc83a4010411615bdbd6c8b0383e1eed9717198e9f5703d1bbe`. [Complete handoff](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/source) covers 521 files before this report, SHA-256 `46f5c7f3c743a245344d001a9fbaf6fbd7e0f73cc7e098b26fb33839b07e30dc`.
- Both audit report hashes match. Original evidence 30/30, R0 24/24, R1 27/27 including both working-copy backtraces, R2 36/36, R3 21/21. **R4 seal exception** — running `shasum -a 256 -c SHA256SUMS` inside R4 yields 30 payload matches and one failure. Its self-entry expects `8011e197e52b6572d0a8f6f4eb792be6c16b47d11a85a0248cba9ab187790298`, actual `3e9f6abe96df7ed46fc83ed64b41ccbb4b7f60f9fdc17b721945ba6b3d886623`. The self-entry cannot establish the file's integrity. Preserve it and use the new external manifest. This is a nonblocking evidence defect with no observed payload mismatch.
- [Manifest comparison](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/history) covers the separate R0 Debug and final lists (90 each, two test changes), R1 (90, three changes), R2 (92), R3 and R4 (96 each). R1 equals pre-R2 and R3 equals pre-R4. Pre-R3 differs from HEAD in one test after intervening commits. R3 changed three files and R4 changed 21. Earlier dirty source versions are attested by their sealed lists where historical bytes are unavailable. Only the current snapshot was rebuilt. A final rehash matched all 521 original files. Run `shasum -a 256 -c docs/run-reports/M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SHA256SUMS` from the repository root. The [evidence seal](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SHA256SUMS) covers the report and its supporting files, excluding the seal itself.
- [Environment](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/env) macOS 26.7.3 (25G342) x86_64, Xcode 26.5 (17F42), Swift 6.3.2 in Swift 6 mode, iOS Simulator SDK 26.5 (23F73), SQLite 3.51.0, GRDB 7.12.0 clean checkout and Package.resolved revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c`. UTC and en_US.UTF-8 in the native driver, English/US test settings. Simulator iOS 26.5 on iPhone 17 (EFA51C14-905F-4339-8D43-D3E4C129B624) and iPad A16 (94A513A1-186A-461E-8421-D3126E503F89). Exact device builds in the result summaries.

## IA-07 · Reproducible residual defect

[Standalone probe](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SealProbe.swift) and [results](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/provider.log) use SwiftPM on macOS against a copy of the exact production core. The additional test bundle accesses internal symbols via `@testable`. The same symbols are module-visible to application code. The probe records outcomes, so a green probe invocation does not imply a correct verdict.

1. `BackupGraphValidator.prepareExportGraph` returns a sorted graph. [BackupGraphValidator.swift](../../Bingee/Data/Backup/BackupGraphValidator.swift#L815) exposes `prepared.seal(exportEligibility: .init(blockingReasons: []))`. It issues the file-private validation witness for any supplied verdict. [BackupDiagnostics.swift](../../Bingee/Data/Backup/BackupDiagnostics.swift#L223) defaults the count to nil and defines exportability solely from empty blockers.
2. That call reported true/nil on a graph whose measured and actual size was 613 bytes (612 limit correctly refused by normal validation). A retained v2 metadata-only movie also reported true/nil. Normal evaluation measured 905 and blocked it. The snapshot writer rechecked retention and refused it.
3. For the existing unsupported-provider scenario, a synthetic favorite with IMDb ID `tt0133093`, preparation reported an unsupported reference. Normal graph export blocked it. The manual seal discarded this blocker. [Snapshot encoding](../../Bingee/Data/Backup/CanonicalBackupV3Encoder.swift#L188) trusts the supplied eligibility for persistent provider blockers. `BackupCodec.exportCanonicalV3(manual, exportedAt: t)` returned **936 bytes** with `"source":"IMDB"` in both references. BACKUP-001 permits TMDB only.
4. Production callers found by source search use measured evaluation or the actual bounded output count. No observed UI, restore or live GRDB publication bypass. This reproduces a false validated result and invalid codec bytes at an internal API boundary. **Keep IA-07/M16-F02 open** until callers cannot supply unchecked eligibility, provider restrictions survive snapshot encoding and these controls pass with optimized coverage. No patch was applied.

## Findings and interaction checks

| ID | Independent result | Verification |
|---|---|---|
| IA-01 | Pass | [Independent vector](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/vector.py) reproduced SHA-256 `0b041fa09e64c30f6f05d6cfbf44c85c7bcecde3f33039831ccf1a510402a370`, 52,254,638 bytes. Six null fields add 118 bytes per movie, yielding 52,992,138 at the pinned clock. The writer stops at a lower bound of 52,432,014. The original opt-out no longer compiles. The [native equivalent](../../BingeeTests/Backup/BackupImportAcknowledgementTests.swift) proves ordinary rejection with 18-table dump, fence, defaults and credentials unchanged. Exact plan-bound acknowledgement committed generation/revision 2/2. Reopen verified all 6,250 titles, IDs, favorites, preferences, row counts and integrity. Export refusal preserved the destination sentinel. |
| IA-02 | Pass | [Original width sweep](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/parser) over 65,536 values reached 4,096 keys / 768,705 bytes in 0.196 s optimized and 1.027 s Debug under build load. Three optimized [repeat samples](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/opt-repeat) took 0.361, 0.059 and 0.140 s at width 4,096. Historical optimized sample 2.288 s. These are elapsed times, with no universal performance claim. One reference-owned set per skipped object eliminates repeated prefix copies. Cancellation polls every 256 values. Escaped duplicate, surrogate, comma, trailing document and 1,025-digit failures persisted. Scalar-distinct NFC/NFD and escaped NUL/emoji passed. Native controls exercise D-02.1 including reduced-budget total/skip boundaries and production constants. |
| IA-03 | Pass | The archived parser main ran unchanged with the relocated test adapter compiled alongside it, dropping only its redundant module import. Slice start 1 returned one byte in both modes. Native assertions check 49 then 50 with Int.max, EOF, split UTF-8, cancellation and actual limits. |
| IA-04 | Pass | [Live peer and cold process](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/process.txt) exercised real child SIGKILL. A held sidecar refused recovery at generation 1. The surviving pool reached 2/revision 1, preserved 18 tables and rejected the old fence. Cold reopen preserved 20 non-coordination tables and integrity. R2 tests cover failed exit cleanup, concurrent recovery, exhaustion and stale plans. |
| IA-05 | Pass | [Seven plans](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/sql) all SEARCH. Parent deletes use media, season and episode indexes respectively, the range delete uses episode, and the three direct lookups use their matching leading columns. All three partial unique indexes remain. [Benchmark](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/index.json) on 20,000 episodes and 20,002 events, deleting 2,000, gave median 11,518.13 → 38.85 ms across three trials per schema under load. R-06 vacuum size increments were 45,056 B sparse 36k, 1,130,496 B dense 36k and 4,009,984 B dense 120k. |
| IA-06 | Pass | [SQL driver](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/sql.py) uses the original 8 and R2 21 rejection statements against an actual GRDB-migrated store. All 29 rejected. The [47-statement M1.2 set](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/extra.py) also rejected every mutation with identical dumps. The scratch seed adds a required alias for series 3 and commits the seed as one unit. Deferred alias replacement succeeded, ownership transfer, missing identity, runtime clearing, unretained series runtime and protected retention mutations failed. Foreign keys, cascade and integrity passed. Native tests exercise fresh v0→v1→v2→v3, populated upgrades, ambiguous rollback, exact facts and pruning. |
| IA-07 | **Partial, blocker** | Obsolete inputs/evaluator and measurement opt-outs absent. Live eligibility uses a committed snapshot and sampled clock. Exact count and combined cutoff/byte tests pass through the intended services. The internal seal counterexample above remains. |
| IA-08 | **Partial, blocker** | Ordinary startup retains disk storage, standard defaults, production credential repository and system appearance. Unit/UI launch conditions select memory, UUID defaults and Keychain services. UI tests force onboarding, locale, light/dark launches and offline navigation. Keychain save/read/update, sibling isolation and cleanup checks execute without entitlement skips. GRDB enqueue callbacks follow submission before gate release. The optimized TMDB stub-count failure below prevents a hermeticity pass. |
| IA-09 | Pass | Original BarrierAudit with only the fixture path relocated cancelled at beforeCommit. Generation 1→2, revision 0, English, cancelledAfterAdmissionRolledBack. The final cancellation test follows the coordination update immediately before GRDB commit. Native fault dumps, post-commit, cancellation and file publication tests distinguish rollback from durable success. |
| IA-10 | Pass on observed runs | Awaited task results and iterator teardown precede synchronous writer close and directory cleanup in the affected tests. Failed initialization closes the new pool. The independent two-handle control closed B then fenced and wrote through A, reaching revision 1. Test cleanup frequently uses `try?`, so successful runs and native logs supply additional evidence. |

**Cross-checks.** All three [restore inputs](../../Bingee/Data/Backup/BackupRestoreService.swift) (data, file, byte source) validate before private registration. The plan initializer is file-private and its ledger, exact reasons and fence are checked at apply. The R3 issue cannot manufacture an operational import plan. The inclusive 52,428,800 and +1 tests connect R1 parsing to R0 measurement. A temporary UTC+14 cutoff alone never requests import-only acknowledgement. Recovery retries only a failed odd-generation precondition before the update closure and keeps the original fence. No personal mutation is replayed. A stale plan remains stale after recovery. The successful commit reports its durable result even if cancellation arrives later. V3 adds indexes after v2 and the SQL probes exercise both together. The extra close control and unchanged ordinary launch branch address R4 ownership. Release testing uses the production paths with testability enabled.

**First audit.** M16-F01 maps to IA-04, F02 to IA-07, F03 to IA-05, F04 to IA-06, F05 to IA-08/10. F01, F03 and F04 pass locally. F02 and F05 remain partial. F06 passes for explicit timestamps, custom ceilings, simultaneous byte/time reasons, and all seven normalization and eight blocker descriptions in English and Italian. F07 remains open separately.

## Native runs and assertion evidence

See [build flags and log hashes](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/native-results.txt), [native driver](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/native.sh), [trace](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/native.trace), [expanded selections](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/repeat.sh) and [retry driver](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/retry.sh). Commands ran from the repository root with scratch `/private/tmp/final.f88ck9`. I copied the existing pinned Xcode SourcePackages cache from `~/Library/Developer/Xcode/DerivedData/Bingee-djqinbsegbmmrebgmszcbmfuihuf/SourcePackages` before invoking the driver. Fresh derived data per configuration, sequential clean builds per scheme, build-for-testing then test-without-building with parallel testing disabled. `Bingee` and `BingeeWidgets` clean builds succeeded in both configurations. Test builds passed. Release app, widget, unit and UI targets used `-O -whole-module-optimization` with testability enabled. Swift Testing exercised production GRDB, parser, validator, writer and restore code in the application host.

| Run | Device executions passed / total | Unchanged 5-minute regression | IA-01 |
|---|---:|---:|---:|
| [Debug iPhone](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Debug.json) | 301/301 | 150.139 s | 45.496 s |
| [Release iPhone first](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Release.json) | **300/301** | 20.039 s | 3.664 s |
| [Release iPhone retry](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Release-retry.json) | 301/301 | 26.103 s | 5.186 s |
| [Release unit, optional outputs unset](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/no-output.json) | 299/299 | 19.332 s | 3.481 s |
| iPad UI [Debug](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Debug-ipad.json) and [Release](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/ipad.json) | 2/2 each | — | — |
| Focused teardown, queue and TMDB, 3 runs per configuration | 10/10 each | — | — |
| Expanded 9 suites, 3 runs per configuration | 119/119 each | — | — |

The complete plan contains 118 Swift declarations in 24 suites plus 2 UI tests. Device execution counts include individual parameter cases. Zero skipped or expected failures. Both UI tests passed on each device in each configuration. They require the onboarding button and exercise offline entry, search, collection, settings, no-token status and home across light/dark launches. The first focused selection included an unmatched `BingeeTests/BingeeTests` selector. The three matched suites included both original SQLite groups. Expanded runs explicitly selected `BingeeBootstrapTests`, Keychain, restore, conformance and persistence suites. All 20 native test logs and six build logs were scanned without diagnostic filtering or suppression. No `vnode unlinked` or `invalidated open` messages were found.

**IA-08 / M16-F05 residual.** The [first Release log](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Release.log) records one failed expectation at [TMDBClientTests.swift line 145](../../BingeeTests/TMDBClientTests.swift#L145). After invalid-format preflight and a synthetic 401, the locked hit counter was 2, expected 1. The test uses a class-wide mutable handler shared by ephemeral sessions. The preceding cancellation case and this case replace that handler. Each read/write is locked, but the log does not identify which request caused the extra callback. The repository code calls validation once. The result establishes an intermittent assertion failure. It does not establish a production duplicate request, credential leak or Keychain malfunction. The complete retry passed and [its comparison](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Release-retry.compare) matched. In [ten optimized suite iterations](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Release-tmdb.log) the first iteration reproduced both line 140 (1 instead of 0 after malformed input) and line 145 (2 instead of 1 after the 401). The final Swift Testing line says passed, but xcodebuild failed and [xcresult](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Release-tmdb.json) counted 29/30. The same credential test [alone](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Release-alone.json) passed 10/10. The extra count appeared before the expected request in that first iteration. Preserve the failure and isolate request attribution before closing IA-08. A successful retry cannot establish deterministic behavior.

I inspected the actual assertion paths and matched them to the named executions. The 401 assertion is nonfatal. The same test goes on to require empty storage, a successful sanitized save/read/clear and sibling namespace survival. CONF-A emitted true Keychain verification for both profiles and CONF-D reported verified. The [no-output log](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/no-output.log) includes these suites, both origin exports, E/F and the credential tests. In [CONF-E](../../BingeeTests/Conformance/ConfEConfFAndParserDifferentialTests.swift#L645), clock, canonical bytes, all reimported collections/preferences, no normalizations and second-cycle equality precede the output branch. Both iOS origins require sealed hash and length in-process. This evidence combines executed cases, positive artifacts and code inspection. It does not count every successful assertion as a separate test.

- The Release 100k case wrote 29,467,805 bytes, with transaction 1,532.9 ms and export 1,486.0 ms. Near 50 MiB, Debug/Release sampled footprint was 75/78 MiB. Simulator memory is not device evidence.
- Xcode emitted ten metadata-skipped warnings for missing AppIntents.framework and no Swift compiler warnings. Runtime messages included simulator UI intelligence XPC lookup, launch-screen guidance, launch measurement and debugger-version notices. The separate SwiftPM host build warned about five unhandled JSON resources and GRDB EncodableRecord/FetchableRecord `Any` sendability. Sandbox simctl initially could not connect. Native tools were run with simulator access. Two cleanup requests found the iPad already shut down (405). The first audit’s named adversarial SQL script was unavailable as a separate file. Its reported bypasses were checked through the surviving SQL probes and regression cases. The initial SQL scratch copy omitted the WAL and failed before probes with “no such table”. SQLite online backup included the committed schema and the probes then ran. Earlier audit timeouts, historic rollback and all prior remediation evidence remain untouched.

## Conformance

The [archive checks](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/archives) verified all 188 historical Android, 166 corrected Android and 101 Swift-origin payloads, with archive, manifest, size and digest checks. Historical Android 1.3.1 build 12 Room 9 commit `f204d8ec23f43b10d6500093676f83369b8bcaf2` remains the reference, including its full B/D episode-title rollback. The corrected Room 9 candidate is Git **tree** `777a85099d909a8534f62523cfab3869019aa04b` over that parent with the archived patch. See [Android runtime, command and reconstruction evidence](M1_CROSS_PLATFORM_CONFORMANCE.md). No Android rerun or substitution of Room 10. The new internal counterexample does not change any sealed exchange input.

[Debug](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Debug.compare) and [Release](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Release.compare) each regenerated the eight Swift legs via operational services. The verifier compared actual bytes against sealed counterparts, including both D returns. [All lengths and SHA-256 digests](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/routes.txt) accompany the output files. The [runtime record](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/Debug/CONF-A/ios-runtime.json) reports iOS 26.5 build 23F77, SQLite 3.51.0, en_US, US/Pacific, tzdata 2026f, validation GMT, reference export 2026-06-02 00:00 UTC and restore 12:00 UTC. Individual routes use their own pinned clocks.

| Route | Minimal / full bytes | Result |
|---|---:|---|
| A · genuine Android to Swift over sentinels | 603 / 5,506 | Exact re-export after restore and reopen |
| B · independent Swift GRDB origin | 605 / 7,868 | Exact corrected Room inputs |
| C · Android via Swift | 603 / 5,506 | Exact Swift intermediate |
| D · corrected Room back to Swift | 605 / 7,868 | Exact return and original Swift bytes, SQL checks at first commit, reopen and repeat |
| E · scoped legacy | 20/20 | Reopen, 16 representable exports, four protected import-only cases. Android evidence limited to 19 normal-heap receives and the supplemental 384 MiB large-v1 case. |
| F · scoped rejection | 21/21 | Zero database mutation. Separate native late rollback and stale-confirmation tests apply D-03.3. |

Each comparison produced 41 semantic matches and two expected raw exit-1 differences (leading-zero identity and discarded artwork). The coherent-clock retry and 1,024-byte numeric token canonical control matched. The unchanged bootstrap verifier reported **77/77** packaged files. The eight paths establish the approved M1 interoperability profile only.

## Plan and acceptance reconciliation

The [active plan](../../IMPLEMENTATION_PLAN.md#M1-increments-portable-core-backup-persistence--conformance-af) assigns work by increment and rows 1–4, then sets exit criteria. The addendum's A1–A5 are audit groupings. M1.01 is the M1.0 foundation gate. M1.03/04 map to row 3, M1.05–07 to row 2, M1.08 and M1.11 span increments. This avoids the shifted reader, writer and recovery numbering in the original audits. Historical completion statements describe then-current runs.

| Task | Active scope | Final assessment on this snapshot |
|---|---|---|
| M1.01 | Project foundation | Local pass. Swift 6, complete checks, nonisolated default, iOS 17, app ID `com.cydoniancitizen.bingee`, pinned GRDB. D-01.5 pending. |
| M1.02 | Exact domain types | Local pass. Typed aliases, parentage, independent personal facts, scalar-exact text, integer instants and Gregorian dates in domain, time and portable record suites. |
| M1.03 | Initial SQLite schema | Local pass. Fresh installation and populated upgrades, R-06 sizes and plans, retention, coverage separated from freshness, alias-safe events. |
| M1.04 | Transactions and observations | Local pass. WAL snapshots, committed observations, generation/revision/language fences, live and cold recovery. |
| M1.05 | Wire reader | Local pass. Bounded acquisition, strict v1–3 decoding, exact numbers, original width and slice controls. |
| M1.06 | Semantic validator | Local pass for import, qualified references, relational collisions, artwork, defaults, bounds and dates in the 46-case corpus and differential tests. |
| M1.07 | Canonical v3 writer | **Partial**. Ordinary writer passes ordering, explicit time, byte and representability checks. IA-07 invalid snapshot output blocks acceptance. |
| M1.08 | Immutable import plan and preview | Local pass. Single acquisition, typed warnings, EN/IT counts and plan-bound acknowledgement. |
| M1.09 | Atomic replace and export service | Operational path passes. Transactional data/preferences, excluded local state, coherent snapshot and atomic file refusal. Preserve this coverage when closing IA-07. |
| M1.10 | Integrity and fault injection | Local pass. Eleven pre-commit stages, immediate/deferred SQLite failures, dump equality, cancellation and ownership. |
| M1.11 | Independent semantic comparator | Pass in D-04 scope only. Sealed A–D and scoped E/F comparisons above. |
| M1.12 | Native interoperability harness | Scoped interoperability passes. Release reproducibility remains open under IA-08. ARM64/Xcode 27.2 still required. |

| Acceptance | Basis | Status |
|---|---|---|
| M1.A1 | Foundation and architecture | Local baseline passes. F07 owner decision and D-01.5 pending. |
| M1.A2 | Portable representation, persistence, R-06 | Local pass including SQL, migration, identity, exact values and cost measurements. |
| M1.A3 | BACKUP-001–004 and D-02 | **Blocked** by IA-07. IA-01 mandatory warning and explicit import are verified. |
| M1.A4 | Atomic replace, fencing, cancellation, recovery | Local pass including post-commit outcomes and real interruption. |
| M1.A5 | Reproducibility, hermeticity and interoperability | **Partial**. IA-08 first-run failure unresolved. R4 self-hash exception recorded. D-01.5 pending. |

## M16-F07 and later gates

No explicit F07 approval was found in the [owner decisions](../adr/OWNER_DECISIONS.md). The [active registry](../../IMPLEMENTATION_PLAN.md#active-independent-m1-findings) traces both proposals to M7/M8 and explicitly requires disposition. These are proposals, with owner disposition required for closure. No separate current production failure from these seams or contention policy was demonstrated.

- **M7 proposal** — define SQLite busy handling, test cross-process contention and the acquisition/release lifecycle of the sidecar ownership lock in the App Group, including background suspension and `0xdead10cc`. Current app-private operation and SIGKILL checks cannot establish safe suspended shared-container operation.
- **M8 proposal** — exclude production-unnecessary fault, enqueue and test-launch seams from distribution archives, inspect built symbols and retain optimized Release test coverage. Testable Release runs establish no distribution archive exclusions.
- **Later work** — CONF-G/H remain outside M1, with domain/projection work in M2/M5/M6 and full release parity in M8. iOS 17/18 runtime checks remain for M3/M8 and physical-device memory/Jetsam evidence for release. D-05 packaging approvals remain at M7/M8. D-04.4(a–h) requires active Room 10 evidence before interoperable public distribution for episode titles, civil-day clocks, default heap, legacy export protection, stale plans, duplicate members, alias collisions and Continue Watching. No Room 10 or new Android execution is claimed.

## Exact ARM64 handoff

The [inventory](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/source) binds the project, tests, configuration, SwiftPM lock, immutable package, sealed interchange archives, harness, original failures and working documents. Transfer the actual files with their relative paths. A fresh checkout of HEAD alone misses 26 changed project inputs and the untracked reports. Commands below assume the repository root and a separate empty scratch directory. Keep the report and evidence beside the archive. I prepared and checked a local archive at `/private/tmp/final.f88ck9/handoff.tar.gz` (SHA-256 `ae2c1801cbde08e02175a23277bc0be284349decb327834b38072bc367a807fe`). All 521 members match. No external transfer was made. The source manifest deliberately excludes this new report and evidence.

```bash
# Sending Mac, before any subsequent edits
e=docs/run-reports/M1_FINAL_INDEPENDENT_VERIFICATION-evidence
shasum -a 256 -c "$e/source"
cut -c67- "$e/source" > /private/tmp/m1-final-paths.txt
COPYFILE_DISABLE=1 tar -czf /private/tmp/m1-final.tar.gz -T /private/tmp/m1-final-paths.txt
# Transfer the archive, report and evidence separately through the owner's channel.
```

On the receiving Mac, extract into an empty directory and set `e` to the absolute evidence directory. Validate the manifest digest above independently. Use the owner environment ARM64, Xcode 27.2 (27B52), Swift 6.4.2, iOS 27.2 iPhone 17 and iPad A16. Set PHONE and PAD to those simulator UUIDs. Retain the output directory including failures.

```bash
set -eu
uname -m
sw_vers
xcodebuild -version
swift --version
xcrun --sdk iphonesimulator --show-sdk-version
xcrun simctl list devices available
shasum -a 256 "$e/source"
shasum -a 256 -c "$e/source"
python3 -B ios-bootstrap-v2/docs/run-reports/verify-package.py
d=$(mktemp -d /private/tmp/M1-final.XXXXXX)
cp "$e"/*.sh "$e"/*.py "$e"/SealProbe.swift "$d/"
export PHONE PAD
test -n "$PHONE" && test -n "$PAD"
xcodebuild -resolvePackageDependencies -project Bingee.xcodeproj -scheme Bingee \
  -clonedSourcePackagesDirPath "$d/Packages" -onlyUsePackageVersionsFromResolvedFile
test "$(git -C "$d/Packages/checkouts/GRDB.swift" rev-parse HEAD)" = 92a554cd0d5e8d67cb18993c6054e73fe42c066c
bash -x "$d/native.sh" >"$d/native.trace" 2>&1
bash "$d/repeat.sh" Debug
bash "$d/repeat.sh" Release
bash "$d/compare.sh"
bash "$d/retry.sh" Release
bash "$d/alone.sh" Release
python3 -B "$d/conformance.py" Debug Release
bash "$d/host.sh"
python3 -B "$d/sql.py"
python3 -B "$d/extra.py"
bash "$d/supplement.sh"
python3 -B "$d/vector.py"
bash "$d/parser.sh"
python3 -B docs/run-reports/M1_REMEDIATION_R3-evidence/r3_index_benchmark.py
shasum -a 256 -c "$e/source"
```

Run the parser script with ripgrep installed. Inspect each xcresult device count, skipped/failure fields, warning and raw diagnostic lines, five-minute test, Keychain assertions and output hashes. The native driver continues after test failures to collect evidence. Its exit code alone is insufficient. Verify Debug/Release app and widget builds and launches, optimized test flags, UI on both devices, unchanged sealed bytes, 20/21 E/F outcomes and 77 package entries. Record actual versions, clock, locale, failures and retries. The seal probe is diagnostic. A corrected build must prevent the demonstrated false verdict and unsupported bytes. If source changes, issue a fresh manifest and reverify the affected paths and mandatory platform gate on the actual candidate.

**Recommendation.** Keep M1 open for IA-07 and IA-08 resolution and targeted recheck, explicit F07 disposition, mandatory D-01.5 evidence and final owner approval. Do not treat prior environment launch evidence as execution of this snapshot.
