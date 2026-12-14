# M1.5 Final Compatibility Dispositions

The owner approved D-02.1, D-02.2, D-02.3, D-03.3, D-04.3 and D-04.4 on 2026-12-12. This report applies those decisions to the Android evidence sealed during the cross-platform review and the final Swift export-safety regression run. [Owner decision ledger](../adr/OWNER_DECISIONS.md) · [Cross-platform review](M1_CROSS_PLATFORM_CONFORMANCE.md)

**M1.5 passed and is ready for independent audit.** M1.11 and M1.12 are closed in the approved M1 scope. Both native regression runs and both clean builds passed. The regenerated Swift legs preserve `CONF-A–D` and the revised `CONF-E/F` criteria are satisfied.

## Export eligibility

The operational exporter takes one exact clock sample per attempt. It reads the portable facts, preferences, restore generation and revision in one committed GRDB read snapshot. The shared eligibility evaluator calculates the latest UTC+14 midnight of the movie and series `watchedDate` values it would write. An earlier sample returns `watchedDateCutoff(exportedAt:earliestSafeExportAt:)`. The bytes and file entry points return the same typed blocker. The encoder reevaluates when a caller overrides `exportedAt` and uses that timestamp in the envelope when eligible. File staging and destination creation start after encoding succeeds.

The boundary is inclusive. A retry samples the clock again and reevaluates the committed data. Movie and series instants, episode progress, original civil dates, aliases, metadata and preferences stay intact. The receiving BACKUP-002 clock and local-day rule remains in effect, including the local-day path for historical files. Import-only confirmation continues to reflect the D-02 authoring constraints on v3 content. [Backup contract](../../ios-bootstrap-v2/backup/CONTRACT.md)

| Regression | Expected result |
|---|---|
| Movie, series, and mixed movie/series dates | One nanosecond early blocks with the latest required midnight. Equality and one nanosecond later produce exact expected bytes. |
| Live eligibility and encoder timestamp override | Each operational check and export samples once. An early override blocks and a safe override of an earlier blocked snapshot succeeds. |
| No movie or series watched dates | An earlier clock permits export and preserves all personal instants exactly. |
| File publication during clock rollback | The existing destination retains its bytes. The missing destination and its parent stay absent. The full database dump is identical. |
| Clock recovery and independent restore | The same exporter resumes on a safe clock. Its output matches the coherent Android artifact, restores over sentinels, and re-exports byte-identically. The historical early-clock fixture still fails without mutation when the receiver's local day is earlier than the watched date. |

## Scoped conformance acceptance

| Gate | Result and approved evidence | Android scope |
|---|---|---|
| CONF-A | **Pass, M1 scope.** Both genuine Android v3 backups passed Swift restore, reopen, repeat, independent SQLite checks and byte-identical re-export. | Historical Android 1.3.1 build 12, Room 9, commit `f204d8ec23f43b10d6500093676f83369b8bcaf2`. |
| CONF-B | **Pass, M1 scope.** Both Room receives verified the portable graph, preferences and offline projections. Regenerated Swift writer bytes matched the sealed inputs. | Corrected Room 9 tree `777a85099d909a8534f62523cfab3869019aa04b`. The historical full profile still documents rollback at the episode-title insertion. |
| CONF-C | **Pass, M1 scope.** Both Android-origin round trips and repeat replacements passed with independent database assertions. Regenerated Swift intermediate files matched the exact Android inputs and sealed intermediates. | Historical and corrected Room 9 evidence. |
| CONF-D | **Pass, M1 scope.** Both corrected Room returns passed Swift restore, reopen, repeated replace, independent SQLite and byte-identical re-export. | Corrected Room 9 evidence. The historical full-profile failure remains in the original return. |
| CONF-E | **Pass, D-04.3 scope.** Swift verified 20 native database cases covering v1/v2 extensions and defaults, typed/untyped references and normalized portable facts. All 16 representable exports matched the corresponding Room writer outputs semantically. Four import-only cases retained their facts on reopen with explicit confirmation and blocked export. | 19 normal-heap cases. The native commit and SQL checks for the 100,001-episode/progress v1 input require the 384 MiB API 33 replay. Room SQL retains the metadata-only and runtime facts that the Android v3 writer omits. Universal operational legacy support remains unverified. |
| CONF-F | **Pass, D-03.3 and D-04.4 scope.** Swift verified 21 strict preflight rejections with zero mutation, stale confirmation rejection, late rollback over portable and technical rows and preferences, cancellation, recovery and subsequent replacement. Existing native Room evidence verifies invalid-input and late-trigger/cancellation rollback and subsequent replacement. | Room 9 accepts a stale preview after replacement. Duplicate members can reach preview and alias-resolved personal conflicts can reach a Room constraint. The native v3 progress-cap allocation failure reports `MALFORMED_JSON`, while the sealed production JVM reports `TOO_LARGE`. |

The sealed Android returns cover the 21-case invalid corpus and a native late-trigger abort and cancellation at release-event reconstruction. The independent replay checked all 18 committed app tables and device state on reopen and verified a later successful replacement. Swift also retains its real-process interruption and generation-fencing evidence. The corrected Room 9 tree and original commit serve separate roles in the matrix. [Sealed Android returns and SQLite evidence](M1_CROSS_PLATFORM_CONFORMANCE.md#reference-and-execution-provenance)

### Parser and exact numeric disposition

D-02.1 retains each parser bound. The four measured Swift acceptance narrowings are depth 64 including the root, key length 8,192 UTF-16 units, 4,096 unknown keys per object and 1,000,000 skipped unknown values. At the tested excesses, Swift reports `NESTING_DEPTH_EXCEEDED`, `OBJECT_KEY_TOO_LONG`, `TOO_MANY_UNKNOWN_KEYS` and `TOKEN_COMPLEXITY_EXCEEDED` respectively. The 1,025-byte numeric token produces `NUMERIC_TOKEN_TOO_LONG`. These codes are distinct from `JSON_SYNTAX_ERROR` at stage `PARSE` within `MALFORMED_JSON`. The parser's 12,000,000-total-values cap remains outside the supplied Android differential.

D-02.2 retains exact portable integer parsing and signed range checks. Swift commits the 1,024-byte integral rating as 9 and exports `"rating":9`. The corrected production Android reader and validator accepted the exact 1,041-byte canonical Swift output with SHA-256 `658142804962da39a7a5d1c27ccdea184f3f0b651540ce2a8ff2c6db933e8f77`. The acceptance is specific to the tested canonical bytes. [Differential and controls](M1_CROSS_PLATFORM_CONFORMANCE.md#parser-differential)

## Android release prerequisites

D-04.4 requires Room 10 native verification for episode-title persistence, clock-safe export, legacy heap and resource reporting, legacy lossless export eligibility, stale confirmation, duplicate members, alias-resolved conflicts and the Continue Watching alias projection. The register records the acceptance check for each item. Every item remains pending for interoperable public distribution. [Active risk register and release prerequisites](../../IMPLEMENTATION_PLAN.md#room-10-release-prerequisites)

## Verification environment and commands

The Swift run uses Git HEAD `8e021533384a845cccb96520cf6392b0917574dd` plus the uncommitted M1.5 remediation and the previously prepared conformance files. The host is x86_64 macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2 and iOS Simulator SDK 26.5. GRDB resolves to 7.12.0 at `92a554cd0d5e8d67cb18993c6054e73fe42c066c`. Both iPhone 17 and iPad (A16) use the iOS 26.5 runtime. The iPhone's raw DB evidence reports SQLite 3.51.0. Tests use en-US, UTC and injected fixture clocks. The deployment target remains iOS/iPadOS 17.0. [Source hashes](../../conformance-runs/M1/final-remediation/SWIFT_SOURCE_SHA256SUMS)

The build commands use isolated derived data and a copy of the pinned, already resolved SwiftPM checkout. The Debug iPhone run includes both `BingeeTests` and `BingeeUITests` and uses the Python-generated boundary fixtures. The Release iPad run selects the complete `BingeeTests` target with its self-contained corpus generator. `ENABLE_TESTABILITY=YES` enables the optimized test build to use the app's internal interfaces.

```sh
scratch=/private/tmp/bingee-m15-remediation.V6NF0k
for configuration in Debug Release; do
  xcodebuild -project Bingee.xcodeproj -scheme Bingee -configuration "$configuration" \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$scratch/$configuration" \
    -clonedSourcePackagesDirPath "$scratch/packages" -disableAutomaticPackageResolution \
    -skipPackageUpdates -jobs 4 CODE_SIGNING_ALLOWED=NO clean build
done
python3 -B ios-bootstrap-v2/docs/run-reports/verify-package.py
python3 -B ios-bootstrap-v2/backup/fixtures/generate.py --boundary "$scratch/generated"
python3 -B conformance-runs/M1/final-verification/verify-m15.py \
  --swift-output conformance-runs/M1/final-verification/swift-ios
env TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR="$scratch/swift-final" \
  TEST_RUNNER_BINGEE_GENERATED_FIXTURES_DIR="$scratch/generated" \
  xcodebuild -project Bingee.xcodeproj -scheme Bingee -configuration Debug \
  -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath "$scratch/Debug" \
  -clonedSourcePackagesDirPath "$scratch/packages" -disableAutomaticPackageResolution \
  -skipPackageUpdates -parallel-testing-enabled NO -test-timeouts-enabled NO \
  -testLanguage en -testRegion US -jobs 4 -resultBundlePath "$scratch/Debug-final.xcresult" test
env TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR="$scratch/swift-release" \
  xcodebuild -project Bingee.xcodeproj -scheme Bingee -configuration Release \
  -destination 'id=94A513A1-186A-461E-8421-D3126E503F89' -derivedDataPath "$scratch/Release" \
  -clonedSourcePackagesDirPath "$scratch/packages" -disableAutomaticPackageResolution \
  -skipPackageUpdates -parallel-testing-enabled NO -testLanguage en -testRegion US -jobs 4 \
  ENABLE_TESTABILITY=YES -only-testing:BingeeTests -resultBundlePath "$scratch/Release-final.xcresult" test
python3 -B conformance-runs/M1/final-remediation/verify-remediation.py \
  "$PWD" "$scratch/swift-final" "$scratch/generated"
python3 -B conformance-runs/M1/final-remediation/verify-remediation.py \
  "$PWD" "$scratch/swift-release" "$scratch/generated"
java21=/private/tmp/bingee-m15-final/jdk/jdk-21.0.13.1+2/Contents/Home/bin/java
"$java21" -Xmx1g -Duser.timezone=UTC -Duser.language=en -Duser.country=US \
  -cp '/private/tmp/bingee-m15-final/android-jvm/*' ios-bootstrap-v2/backup/reference/harness/CorpusProbe.java \
  "$scratch/swift-final/parser-differential/swift-canonical-long-integral-control.json" \
  "$scratch/swift-final/civil-date/swift-coherent-clock.json" \
  "$scratch/swift-final/CONF-E/ios-export-generated-future-date-at-cutoff.json"
git diff --check
```

### Results and evidence

- Both clean builds succeeded for `Bingee` and `BingeeWidgets`, with zero Swift compiler warnings. Xcode emitted an AppIntents metadata warning in each build.
- The final Debug iPhone run passed 90 Swift Testing declarations in 18 suites and both XCTest UI tests. Xcode recorded 266 executions with zero failures, skips or expected failures. The 46-case corpus used the Python-generated fixtures. The 20-case Swift legacy matrix, 21-case zero-mutation matrix, stale plans, 12-stage fault injection, parser differential controls and temporal export checks passed. [Debug test summary](../../conformance-runs/M1/final-remediation/debug-test-summary.json)
- The final optimized Release iPad run passed all 90 Swift Testing declarations in 18 suites. Xcode recorded 264 executions with zero failures, skips or expected failures. The self-contained 46-case corpus and the iPad's independent artifact comparison also passed with normal test time limits. [Release test summary](../../conformance-runs/M1/final-remediation/release-test-summary.json) · [Release comparisons](../../conformance-runs/M1/final-remediation/release-comparisons.log)
- The first Debug run reached the 300-second benchmark and 180-second legacy test limits. Both first runs also exercised an older assertion permitting an unsafe timestamp. The test now checks the typed blocker and exact export at the cutoff. The final Debug run disabled Xcode's per-test timer for that invocation. The same benchmark and legacy matrix completed in 196.824 and 49.434 seconds. Existing test-build diagnostics included redundant `#require` warnings. Simulator logs also contained an XPC diagnostic and SQLite temporary-database unlink messages. [Native execution log](../../conformance-runs/M1/final-remediation/native-execution.log)
- The unaltered comparator returned 41 matches and the two expected raw normalization exits for leading-zero IDs and unsupported artwork. The regenerated Swift legs match the sealed `CONF-A–D` backups byte for byte. `CONF-D` also passed independent SQLite assertions at first commit, reopen and repeat, with Keychain verified in each profile. The 16 representable Swift `CONF-E` outputs matched the corresponding corrected Room outputs. The operational cutoff fixture now carries `2026-06-02T10:00:00Z` in its envelope. Its portable facts match the historical artifact. The `CONF-F` zero-mutation results are byte-identical to the sealed Swift results. [Independent comparison log](../../conformance-runs/M1/final-remediation/comparisons.log)
- The fresh coherent-clock retry reproduced the 5,506-byte Android writer file with SHA-256 `1037ff6c3af03fe6fe020ceec3ff4fd6e664ab7be67fca935082f16f671be64f`. The pinned classpath digests match the corrected Room 9 production JVM run. Its reader accepted the fresh canonical rating, coherent clock and exact-cutoff exports. The reader also reproduced the original vectors and controls and rejected the preserved historical early-clock export. [Android production reader replay](../../conformance-runs/M1/final-remediation/android-jvm.log)
- Bootstrap verification matched 77 package files and eight reference checksums. The three sealed conformance handoffs matched their archive and payload checksums, including 101 Swift origin, 188 historical Android and 166 corrected Android payloads. The nested historical return, two reproduced rollback traces and five sealed Swift fixture inputs also matched. [Archive verification](M1_CROSS_PLATFORM_CONFORMANCE.md#reference-and-execution-provenance)

The final evidence inventory includes the execution excerpts, Xcode result summaries, independent comparisons, source hashes and production Android reader replay. [Evidence checksums](../../conformance-runs/M1/final-remediation/SHA256SUMS)

## Pending work

M1 remains open. The independent M1.6 audit, `CONF-G/H`, ARM64/Xcode 27.2 verification, actual iOS 17/18 runtime execution, physical-device memory verification and the Room 10 release prerequisites are pending. Work ended at M1.5 with the changes in the working tree. [Implementation plan](../../IMPLEMENTATION_PLAN.md)
