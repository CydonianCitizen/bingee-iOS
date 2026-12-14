# M1.6-R1 · Wide ignored objects and sliced input

M1 remains open for review. Scope is M1.05, [IA-02 and IA-03](M1_INDEPENDENT_AUDIT.md#ia-02--p2--wide-ignored-objects-amplify-work-and-delay-cancellation). The [first audit](M1.6-evidence/prior.md) uses M16-F identifiers. All 30 second-audit evidence checks and 24 [R0](M1_REMEDIATION_R0.md) evidence checks passed. The pre-edit tree matched all 90 R0 source hashes at Git base `8e021533384a845cccb96520cf6392b0917574dd`. The [R1 manifest](M1_REMEDIATION_R1-evidence/SWIFT_SOURCE_SHA256SUMS) differs in the two readers and StrictJSONAndNumericTests.swift only. Local changes predating R1 are included in both snapshots.

## IA-02 · P2

The independent [probe](M1.6-evidence/parser/main.swift) lines 3–12 uses StrictJSONReader.withReader and skipValue on a compact array with 65,536 integer zero values. Each object starts again at key0 and ends at key(width−1). Count one array and 65,536 / width object values in addition to the integers. [Input sizes and SHA-256](M1_REMEDIATION_R1-evidence/hashes) cover both probes and the three large operational fixtures.

Seconds per parse including UTF-8 validation and trailing-data check, excluding construction. Original column is the [second audit](M1.6-evidence/bench), optimized under load. Other columns use identical host probe sources compiled with debug symbols and either -Onone or -O. These are individual samples.

| Width | Bytes | Original | Debug R0 | Debug R1 | Optimized R0 | Optimized R1 |
|---:|---:|---:|---:|---:|---:|---:|
|256|693249|0.264|0.458|0.378|0.079|0.040|
|512|707073|0.371|0.609|0.511|0.128|0.036|
|1024|715521|0.810|0.821|0.410|0.240|0.035|
|2048|750977|1.367|1.323|0.419|0.461|0.038|
|4096|768705|2.288|2.194|0.407|0.861|0.039|

The complete child, including generation, grammar controls and IA-03, took 5.42 → 2.15 s Debug and 1.78 → 0.21 s optimized. Maximum RSS in bytes was 8,273,920 → 7,950,336 and 8,032,256 → 7,860,224 respectively. These process peaks include startup and successive cases. They cannot isolate individual allocations.

**Source trace.** At pre-edit StrictJSONReader.swift:454–565, switching on stack[lastIdx] copied the enum payload into a local Set while the stack retained its storage. Inserting a new key detached the shared buffer and reassignment repeated the pattern on the next member. Copying prefixes of lengths 0 through w−1 entails quadratic cumulative copying within width w. BackupWireDecoder.swift:176–188 skips both deferred data and unrecognized fields. Deferred data can be decoded again once the envelope is known. The reproduction needs only one pass. Neither exact integer conversion nor graph indexing and sorting runs here. It scans the numeric grammar and decodes each key into ExactText. String conversion and scalar-exact UTF-8 hashing still cost work proportional to key bytes. They do not explain repeated copying of earlier keys.

SkipFrame.object now holds one private SkippedObject per open object. Its set stays in place. Emptiness identifies the first member. Duplicate detection still precedes the 4,096-key guard, including the escaped duplicate after a full object. Expected amortized set work for bounded keys is linear in member count under ordinary hashing. The measurements show the width penalty disappeared on this vector. They prove no worst-case time bound for the whole codec. The separate diagnostic materializer is outside this path.

The skip loop now checks Task cancellation at multiples of 256 total values, including zero, with a deterministic throwing check for testing. This bounds the polling interval in values during a large skip, without a wall-time guarantee for individual tokens. The service checks surrounding synchronous work remain in place. No transaction or graph cancellation changes. The original duplicate, NFC/NFD, surrogate, trailing comma, trailing document, 1,025-digit and valid NUL/emoji controls retained their results.

## IA-03 · P2

The [original final lines](M1.6-evidence/parser/main.swift) retain a Data view over bytes [0,49,50] with indices 1..<3. A one-byte request should return 49. The audit saw illegal instruction in optimized code. Post-R0 both configurations trapped with EXC_BAD_INSTRUCTION at Foundation.Data._Representation.subscript.getter → MemoryBackupByteSource.readChunk (BackupInputReader.swift:21:25) → main.swift:19:15. See [Debug stack](M1_REMEDIATION_R1-evidence/beforeOnone.bt) and [optimized retry](M1_REMEDIATION_R1-evidence/retry.bt). The first optimized LLDB attach could not pause the process. Initial sandbox time runs lacked sysctl access and were repeated with full process metrics.

The old implementation at lines 10–23 retained the bytes but used a zero-relative range 0..<1 on the slice. Its offset + maxBytes could also overflow after a prior read. The private cursor now starts at data.startIndex and advances only by the lesser of requested and remaining bytes. The Data value owns its storage throughout. Nonpositive requests leave the cursor alone. EOF returns empty Data. No caller supplies offsets. Both original probes now print one byte and exit normally. Native assertions check 49, then 50 with Int.max, then EOF.

BackupInputReader.acquire(from:) and acquire(fileURL:) now share requestSize to avoid forming Int.max + 1 in sentinel arithmetic, reject negative budgets with byteLimitExceeded and bound individual requests. The direct Data and file paths never used the sliced adapter. Acquisition accepts empty bytes, then the parser reports truncatedInput. Split UTF-8, truncated JSON, cancellation after a chunk, exact and excessive limits exercise both streaming routes. No new unsafe memory or concurrency operations.

## Native workloads and R0 guarantees

The unchanged five-minute test in BackupOperationalFixturesAndDifferentialTests.swift:423 passed in 167.574 s Debug and 18.545 s Release. R0 recorded 217.572 and 24.363 s. The two audit timeouts remain historical evidence. These runs differ in system load and include SQLite and export work. They cannot attribute the timing changes to the skipper.

Each timing cell shows Debug / Release milliseconds. R0 decode comes from the archived native logs. R1 process peak RSS was 454 / 438 MiB at all three sample points, already reached in the corpus. Footprint is a point sample in MiB. Simulator measurements do not establish device memory safety.

| Workload | Bytes in → out | R0 decode | R1 decode | R1 transaction | R1 export | Footprint |
|---|---|---|---|---|---|---|
| v3 100,000 episodes + 100,000 progress | 22,567,546 → 29,467,805 | 8708 / 443.3 | 6930.8 / 397.1 | 6510.8 / 2478.4 | 6653.9 / 1158.3 | 54 / 62 |
| v2 120,000 of each | 27,147,294 → blocked | 12552.8 / 636.8 | 8428.6 / 494.7 | 6706.7 / 1793.0 | import-only | 60 / 66 |
| v3 6,000 movies with 7,800-character overviews | 47,925,291 → 48,537,291 | 3126.5 / 177.4 | 2123.1 / 142.9 | 1572.3 / 1197.8 | 26202 / 586 | 85 / 77 |

The independent codec workload also imported 150,000 legacy episodes and progress rows each (34,017,294 bytes) in 20,597.5 / 1,162.9 ms. Corpus, defensive and exact numeric differential tests ran in both builds.

**IA-01.** The original 6,250 favorites, each with 8,192 ASCII x title characters, produced 52,254,638 bytes, SHA-256 `0b041fa09e64c30f6f05d6cfbf44c85c7bcecde3f33039831ccf1a510402a370`. The unmodified regression passed in 47.290 / 2.476 s. Canonical size is 52,992,138 with a first crossing at 52,432,014. Authoritative preview required acknowledgement. Ordinary confirmation preserved the complete SQL dump, coordination state and local settings. Acknowledged replacement survived reopen, with all favorites and aliases checked. Live export blocked and preserved destination bytes. The exact 52,428,800 and +1 cases, source deletion after immutable preparation, plan identity, changed clock width, legacy overflow and temporary civil cutoff with coherent-clock recovery all passed. Both corrected R0 expectations ran in the complete Debug suite.

## Reproduction and environment

macOS 26.7.3 (25G342), x86_64, Xcode 26.5 (17F42), Swift 6.3.2, iPhone 17 iOS Simulator 26.5 (23F77), UTC fixture clocks and en-US test settings. Config/Base.xcconfig retains iOS 17.0, Swift 6, complete concurrency checking and nonisolated default. GRDB 7.12.0 checkout matched Package.resolved at `92a554cd0d5e8d67cb18993c6054e73fe42c066c`. Both app and widget clean builds passed. Release tests and app compiled with -O. No deployment, dependency, timeout or project changes.

Run from the root with a fresh scratch directory. The [evidence directory](M1_REMEDIATION_R1-evidence/) includes scripts, raw timing logs, stack traces, build extracts, test summaries and comparison logs. The archived probe uses the audit diagnostics subset and version stub. For before runs use the R0 manifest, then repeat against R1. For the supplementary series put the two original reader files from Git HEAD under old and the evidence main.swift under scale in scratch.

```bash
d=/private/tmp/r1
e=docs/run-reports/M1_REMEDIATION_R1-evidence
mkdir -p "$d"/{old,scale}
cp "$e/main.swift" "$d/scale/"
for f in BackupInputReader StrictJSONReader; do
  git show 8e021533384a845cccb96520cf6392b0917574dd:Bingee/Data/Backup/$f.swift >"$d/old/$f.swift"
done
bash "$e/probe.sh" before
# Repeat on R1
bash "$e/probe.sh" after
for opt in Onone O; do
  xcrun lldb -b -o run -k bt "$d/before$opt"
  for phase in before after; do /usr/bin/time -l "$d/$phase$opt"; done
done
bash "$e/scale.sh"
python3 -B ios-bootstrap-v2/backup/fixtures/generate.py --boundary "$d/generated"
for c in Debug Release; do
  bash "$e/native.sh" "$c" build
  bash "$e/native.sh" "$c" "$c"
  python3 -B conformance-runs/M1/final-remediation/verify-remediation.py "$PWD" "$d/artifacts-$c" "$d/generated"
done
bash "$e/native.sh" Release no-output -only-testing:BingeeTests
for opt in Onone O; do
  for phase in old new; do /usr/bin/time -l "$d/$phase$opt"; done
done
python3 -B ios-bootstrap-v2/docs/run-reports/verify-package.py
git diff --check
```

## Additional scaling series

Each array contains 1, 2, 4, 8 or 16 objects of width 4,096. Times in seconds use ContinuousClock around parsing alone. The old and new binaries used the same compiler, flags, host and inputs. See [Debug before](M1_REMEDIATION_R1-evidence/oldOnone.time), [Debug after](M1_REMEDIATION_R1-evidence/newOnone.time), [optimized before](M1_REMEDIATION_R1-evidence/oldO.time) and [optimized after](M1_REMEDIATION_R1-evidence/newO.time) for per-input hashes and whole-process memory.

| Keys | Bytes | Debug R0 | Debug R1 | Optimized R0 | Optimized R1 |
|---:|---:|---:|---:|---:|---:|
|4096|48045|0.1233|0.0264|0.0636|0.0030|
|8192|96089|0.2618|0.0513|0.1240|0.0047|
|16384|192177|0.5432|0.0983|0.2592|0.0090|
|32768|384353|1.0492|0.1987|0.5564|0.0200|
|65536|768705|2.1617|0.3978|1.1245|0.0517|

Both revisions roughly track object count at fixed width. Doubling the number of objects repeats the same per-object cost. The fixed-total series isolates the extra cost of widening individual objects. No timing threshold was added.

## Results and review status

| Run | Declarations | Executions passed | Failed / skipped |
|---|---:|---:|---:|
| [Debug](M1_REMEDIATION_R1-evidence/Debug.json) | 97 + 2 UI | 274 | 0 / 0 |
| [Optimized Release](M1_REMEDIATION_R1-evidence/Release.json) | 97 + 2 UI | 274 | 0 / 0 |
| [Release BingeeTests without output](M1_REMEDIATION_R1-evidence/no-output.json) | 97 | 272 | 0 / 0 |

All 19 Swift Testing suites ran each time. The same test names passed without BINGEE_CONFORMANCE_OUT_DIR, including the performance test in 18.620 s. Generated fixture inputs remained available. Inspection of the corpus, operational and conformance output branches found no correctness assertions conditional on artifact output. The new tests in StrictJSONAndNumericTests.swift cover the five original widths and value counts, escaped final duplicate versus excess unique key, cancellation on a second poll, slice indices and EOF, one-byte file and memory chunks, and 52,428,800 versus 52,428,801 actual bytes. The timing probes supply the performance comparison independently of the functional assertions.

Initial sandbox simulator discovery failed. Native runs used the available CoreSimulator service outside that restriction. One prematurely started Debug test action overlapped clean build preparation and was interrupted before tests ran. The complete rerun followed the Debug build. Some early Debug corpus work overlapped Release compilation. No completed test action recorded failures or timeouts. AppIntents metadata extraction warned about the absent framework dependency. Both test builds warned about redundant #require calls at BackupConcurrencyAndLiveExportTests.swift:22,31,48,76. Simulator XPC and SQLite unlink diagnostics persisted. No new reader compiler warnings were observed.

[Debug comparison](M1_REMEDIATION_R1-evidence/Debug-compare.txt) and [Release comparison](M1_REMEDIATION_R1-evidence/Release-compare.txt) both exited 0. Each matched all eight operational Swift CONF-A–D exports against the sealed bytes. A/C minimal and full were 603 and 5,506 bytes, B/D were 605 and 7,868. Each verifier checked 101 and 166 archive payload hashes, 41 semantic matches, two expected raw normalization differences (leading-zero alias and artwork), 20 CONF-E database cases, 21 CONF-F zero-mutation cases and the coherent-clock retry. Android evidence was reused. The bootstrap verifier confirmed 77 packaged files and git diff --check passed.

**IA-02 and IA-03 resolved in R1, pending independent review.** IA-01 remains verified in R0 and passed again. IA-04 through IA-10 and M16-F01 through M16-F07 retain their [existing dispositions](../../IMPLEMENTATION_PLAN.md#active-independent-m1-findings). Owner-environment and physical-device verification, iOS 17/18 runs, CONF-G/H and Room 10 prerequisites remain outstanding. No commit, push, milestone closure or M2 work.
