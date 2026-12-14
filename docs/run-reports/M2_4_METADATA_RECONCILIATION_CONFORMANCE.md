# M2.4 · Metadata reconciliation and operational conformance

2026-12-14 · Intel macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Apple Swift 6.3.2 in Swift 6 mode, GRDB 7.12.0, iOS 26.5 Simulator. Base `328a865c66fc60e612f17e5eaee7b1633c997606` plus the existing uncommitted M2.1–3 work. The initial checkout also had M1 changes and two modified R1 trace files. These were left alone. No migration, wire, owner decision, Android or bootstrap changes. No ARM64 runtime verification.

## M2.09 implementation

[PersonalTrackingStore+Metadata.swift](../../Bingee/Data/Persistence/PersonalTrackingStore+Metadata.swift) adds `essentialDetails(for:)`, `reconcileMetadata(_:seasons:expecting:)`, `SeasonResponse` and `EpisodeResponse`. The offline reader loads portable metadata, ordered seasons and episodes in one database read. Existing tracking actions remain available without rich cache or credentials. [PersonalTrackingStore.swift](../../Bingee/Data/Persistence/PersonalTrackingStore.swift) exposes its metadata sanitizer and alias-aware merge internally. [PortableStore.swift](../../Bingee/Data/Persistence/PortableStore.swift) shares its existing field limits.

* An existing qualified media alias is required. A new lower-sorting alias may join it. Distinct local owners fail. Movie and series 3001 coexist. Title, similarity and year have no role. Only the existing persistence provider is accepted.
* Resolve the entire child batch against original keys. Look up source and ID globally per entity kind and position under the resolved local parent. One matching row keeps its key, no match inserts. Two different matches, wrong ownership, duplicate references, positions or resolved rows abort. New seasons use distinct temporary parent values during preflight. There is no deletion of omitted content.
* Supplied child rows describe their portable fields, including nullable dates. Base title metadata follows M2.1 merge semantics. Missing counts retain the prior declaration. Missing/null episode lists confer no new evidence. Only explicit [] with effective count zero and no retained rows establishes known-empty. Positive stored counts, future dates and trackability use the existing M2.2 evaluation.
* The write requires generation, language and revision. AppDatabase checks them inside the transaction. Updates retain local foreign keys and exact text bytes. Changed titles rebuild only their own dated movie, season and episode events from local rows once per subject. No fetch timestamps or completion writes occur. A replay returns false without advancing revision. GRDB observations follow commit. M2.3 reselects the next target and supports strict revision checking. Undo checks generation and mutation revision.

## SQLite and operational evidence

[MetadataM24Tests.swift](../../BingeeTests/Persistence/MetadataM24Tests.swift) uses real GRDB databases and production restore, tracking and export. The source fixtures and byte expectations are in [M24](../../BingeeTests/Fixtures/M24). The synthetic sequence runs in UTC, en_US, at 2026-06-15T12:00:00.123456789Z. It replaces successively from M2.1, M2.3 and M2.2 operational origins, then performs 26 further checkpoints. Each pair contains canonical v3 facts and ordered collection, Continue Watching and progress output. The golden files are Swift-derived. Independent checks cover group deltas, timestamp preservation, mark-next, display mode, semantic round trips and the existing M2.3 projection oracle.

* Steps 04–22 exercise membership, favorite, rating set/update/remove, movie mark/date/unmark/remark, bulk clear, Previous, unmark/mark, episode edit, bulk mark, completion date, abandon/resume and grid preference. M2.1–3 regressions also cover removal, clock rollback and exact timestamp ties.
* Step 23 preserves local season and episode IDs while rekeying 30011 → 901 and 300111 → 911. The latter keeps its edited watched instant despite moving into the future. Episode 300112 and omitted seasons remain. The observed series becomes Watching with 1/2 trackable watched and 1/2 future watched. Next is 913, last is 300112 at the exact pinned instant. The historical completion and its manual date survive. The release event references the original local episode and parent. Membership times, movie manual date, favorites, ratings, abandonment and preferences are unchanged across the refresh.
* Step 24 checks replay, stale revision, wrong language, conflicts, duplicates and rollback after inserting a new season then encountering an 8,193-unit child overview. Steps 25–29 mark next, undo, retain episodes under declared zero, move season and episode to free positions, reject stale strict mark and Undo, restore and reject a pre-restore fence. The final re-export is identical. A separate retained-import case preserves both D-02 reasons and runtime 48, checks missing episode evidence, and verifies a single dated event for a two-alias movie.
* CONF-H here covers progress, coverage, tracking, ordering and next/last only. History, statistics, calendar projections, notification candidates, TV Time and online retry remain outside this run.

## Native handoff

[Self-contained archive](M2_4-handoff.zip) includes the Swift trace source, deterministic inputs, outputs, M2.3 oracle, operation instructions, approved decisions, bootstrap comparator and verification script. Extract and run `python3 -B verify.py`, then `python3 -B verify.py /path/to/room-output` after native replay. The first command checks payload integrity and Swift evidence only. Compare every native checkpoint independently. Corrected Room 9 tree `777a85099d909a8534f62523cfab3869019aa04b` is the intended receiver. Keep Room 10 separate.

D-03 covers R-01 exact instant ordering, R-02 portable offline fallback, R-07 explicit emptiness, R-08 language fencing, R-11 event deduplication and R-13 conditional Undo. The pinned evidence used was bootstrap DOMAIN, FEATURE_MATRIX F-08/09/14/15, RISKS, CONTRACT and CONFORMANCE plus the existing corrected Room evidence. The pinned Kotlin repositories could not be retrieved through GitHub or found locally. Direct Kotlin inspection and native comparison remain outstanding. No new difference has been approved. No Android execution is claimed.

## Verification record

| Artifact | SHA-256 |
| --- | --- |
| M2_4-handoff.zip | `758e7ee997aa6a132afe077bcf5a4c35818cce65c8abcaf0f629fc8242908420` |
| source.sha256 (150 entries) | `8e82f1a1fa3a28b0c4bc09f057b9c07d3c9bf4abe44bffda14f4afb994287e27` |
| payload.sha256 (69 entries) | `8b0413214760c2d0ec0b526e27fd7f24271149b771b11eeccfed29bce34b6784` |
| 28-move.json and 29-restored.json | `4798aaa7a031ac5289f902b0dec3eae5377eafd701be9b8c8fd60f859088c952` |

Reproduction commands from the repository root, using separate empty output locations for runs. The local DerivedData directories were under `/private/tmp/bingee-m23-verify`. The two devices were iPhone 17 (focused) and iPhone 17 Pro (complete).

```bash
export TZ=UTC LC_ALL=en_US.UTF-8
export TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR=/private/tmp/m24/native
for i in 21 22 23 24; do export TEST_RUNNER_BINGEE_M${i}_COMPARE_EXPORT_DIR=/private/tmp/m24/final; done
d=/private/tmp/bingee-m23-verify
focused=EFA51C14-905F-4339-8D43-D3E4C129B624
serial=0D79025E-D99B-4CC0-A67B-9C36CB577311
runTests() {
  local config=$1 device=$2 path=$3
  shift 3
  xcodebuild test -scheme Bingee -configuration "$config" ENABLE_TESTABILITY=YES -destination "id=$device" -derivedDataPath "$path" -parallel-testing-enabled NO -testLanguage en -testRegion US "$@"
}
runTests Debug "$focused" "$d/dd-debug" -only-testing:BingeeTests/MetadataM24Tests
runTests Release "$focused" "$d/dd-release" -only-testing:BingeeTests/{MetadataM24Tests,CollectionsAndContinueWatchingM23Tests,PersonalTrackingM22Tests,PersonalTrackingM21Tests,PersistenceTests,PersistenceTransactionTests,PortableRecordTests,MediaIntegrityR2Tests,ReleaseEventIndexR3Tests,RestoreRecoveryR2Tests,BackupOperationalRestoreTests,BackupFaultInjectionAndRecoveryTests,BackupExportAndEligibilityTests}
for i in 21 22 23 24; do export TEST_RUNNER_BINGEE_M${i}_COMPARE_EXPORT_DIR=/private/tmp/m24/full; done
runTests Debug "$serial" "$d/dd-debug"
for c in Debug Release; do for s in Bingee BingeeWidgets; do
  xcodebuild clean build -scheme "$s" -configuration "$c" -destination 'generic/platform=iOS Simulator' -derivedDataPath "$d/clean-$(echo "$c" | tr A-Z a-z)"
done; done
```

All four clean builds passed. A final clean Debug app build with `ARCHS=x86_64` also passed. Generic simulator builds include normal cross-compilation. All test runs used Intel. Initial sandboxed simctl failed to connect, then authorized CoreSimulator access succeeded. An initial trace compile exceeded Swift type-check time and gave a redundant try warning. Splitting collection iteration resolved both. The first trace selected an already active list setting. The final trace switches to grid. Initial Release failed 1/77 with missingParent for an alias sorting before the stored reference. Its app compile began before the alias guard change. The rerun explicitly recompiled PersonalTrackingStore+Metadata.swift. Final focused Debug passed 2/2 (0.970 s) and Release passed 77/77 across 13 suites (12.776 s, -O whole-module optimization). Both exercised the new alias case. Release and Debug traces matched the pinned files.

The complete serial Debug suite passed 157/157 declarations (155 Swift Testing in 29 suites, two UI XCTest). The xcresult summary reports 14 parameterized declarations with 195 runs, giving 338 individual executions. Zero failures, expected failures or skips. Xcode reported 937.167 s elapsed. Result bundle `Test-Bingee-2026.12.14_19-52-20-+0000.xcresult` was read with `xcrun xcresulttool get test-results summary --path …` after granting TestReport cache access. No Swift compiler warnings or SQLite unlink diagnostics on final runs. App Intents metadata extraction was skipped because the framework dependency was absent. The simulator also logged an unavailable UI intelligence XPC service. Neither prevented the UI tests from passing.

### Native backup boundaries

| Leg | Swift result | Pending |
| --- | --- | --- |
| A | Minimal and full genuine references restored over sentinels. Both re-exports matched with compare.py. | New native Android operation origins |
| B | Regenerated minimal and full iOS exports matched sealed bytes. 29 operational v3 checkpoints generated. | Native receipt and offline queries for new files |
| C | Both Android-origin Swift intermediates matched their inputs semantically. | Room replay and returns for new scenarios |
| D | Both existing corrected Room 9 returns passed Swift restore and independent comparison. Steps 28–29 passed Swift replace and re-export. | New native round trip and subsequent Swift receipt |

The unchanged comparator was run with `python3 -B compare.py BEFORE AFTER` on A/C against both bootstrap reference profiles, D against both M15 return fixtures, and the M2.1–3 origin/restored pairs. All nine comparisons passed. The three regenerated origins also matched the pinned inputs byte-for-byte. The extracted archive's verify.py passed against both focused and full outputs. The independent change checks include no portable mutation at 24 and 29. All 77 bootstrap sizes and SHA-256 values matched MANIFEST.json. No sealed M1 artifact was regenerated in place.

## Acceptance and readiness

| Gate | Evidence | State |
| --- | --- | --- |
| M2.A1 | Offline personal mutations, exact dates and timestamps, preservation and restore | Swift pass on Intel |
| M2.A2 | Offline essentials, metadata, coverage, collections, conditional actions, observation and rollback | Swift pass on Intel |
| M2.A3 | Operational G/H subset and applicable backup evidence | Open pending native cross-platform comparison |

M2.09 is complete on the authorized Intel scope. M2.10 remains open. The local interfaces are ready for M3 integration planning. M3 must refresh civil-day-dependent projections on foreground and significant-time-change events using `refreshProjections()`. No M3 implementation or release authorization is implied. Provider mapping, network work, coalescing and freshness remain M4.
