# M1.6 — Targeted Independent R5 Verification

**Date:** 2026-12-14  
**Scope:** Targeted independent verification of **IA-07 / M16-F02** and **IA-08 / M16-F05** after [M1.6-R5](M1_REMEDIATION_R5.md), together with directly affected acceptance guarantees (`M1.07`, `M1.09`, `M1.12`, `M1.A3`, `M1.A5`), R4 manifest addendum integrity, test-count reconciliation, and ARM64/Xcode 27.2 readiness.

| Finding | Independent R5 Verdict | Summary |
|---|---|---|
| **IA-07 / M16-F02** | **PASS** | Unchecked seal and empty-blocker constructor removed; all 3 unchanged `SealProbe.swift` calls and 15/15 isolated adversarial construction/mutation probes fail at compile time in Debug and Release; non-TMDB providers (IMDb/TVDB/TV_TIME) rejected across all graph and snapshot writer paths; `isExportable` requires canonical byte measurement matching actual output; IA-01 6,250-favorite regression and sealed `CONF-A–D` outputs preserved. |
| **IA-08 / M16-F05** | **PASS** | Delayed CFNetwork cancellation-callback root cause confirmed; per-session UUID header routing in `StubTMDBURLProtocol` deterministically isolates closed/cancelled, overlapping, and unrouted requests (4/4 standalone probe); `200/200` optimized Release executions (`80/80` credential-test executions across `iPhone 17` and `iPad (A16)`) passed with `0` failures, `0` weakened assertions, `0` artificial delays, intact Keychain checks, and byte-identical production credential code. |

**Milestone Status:** **M1 remains OPEN.** All ten independent audit findings (`IA-01`–`IA-10`) and `M16-F01`–`M16-F06` are now independently verified **PASS** on the local `x86_64` / Xcode `26.5` host. Closure still requires: (1) explicit owner disposition of **M16-F07**, (2) mandatory **D-01.5** full verification on the owner's ARM64 macOS / Xcode `27.2` / Swift `6.4.2` / iOS `27.2` host, and (3) explicit owner M1 closure approval. No production code, tests, historical evidence, owner decisions, or immutable bootstrap files were modified.

---

## 1. Independently Verified Source Snapshot & Provenance

Sources reviewed: [AGENTS.md](../../AGENTS.md), [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md), [OWNER_DECISIONS.md](../adr/OWNER_DECISIONS.md), [M1_FINAL_INDEPENDENT_VERIFICATION.md](M1_FINAL_INDEPENDENT_VERIFICATION.md), original independent reproduction artifacts ([SealProbe.swift](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SealProbe.swift), [provider.log](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/provider.log), [retry.sh](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/retry.sh), [alone.sh](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/alone.sh)), [M1_REMEDIATION_R5.md](M1_REMEDIATION_R5.md), [M1_REMEDIATION_R5-evidence/](M1_REMEDIATION_R5-evidence/), and [M1_AUDIT_DISPOSITIONS.md](M1_AUDIT_DISPOSITIONS.md).

- **Git baseline:** Branch `main`, `HEAD = 328a865c66fc60e612f17e5eaee7b1633c997606`, uncommitted working tree carrying R0–R5 changes (verified untouched before and after this run).
- **R5 source manifest:** [`docs/run-reports/M1_REMEDIATION_R5-evidence/source.sha256`](M1_REMEDIATION_R5-evidence/source.sha256) (SHA-256 `0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b`). Independent recursive discovery across `Bingee/`, `BingeeWidgets/`, `BingeeTests/`, `BingeeUITests/`, `Bingee.xcodeproj/` (excluding `xcuserdata`), and `Config/` matched **97/97** files with `0` extra, `0` missing, and `0` hash mismatches.
- **Exact R4 → R5 implementation delta** (compared against [`M1_FINAL_INDEPENDENT_VERIFICATION-evidence/implementation.sha256`](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/implementation.sha256), 96 → 97 files):
  - **Added (1):** `BingeeTests/Backup/ExportBoundaryR5Tests.swift`
  - **Removed (0):** none
  - **Modified production files (8, all in `Bingee/Data/Backup/`):** `BackupDiagnostics.swift`, `BackupExportService.swift`, `BackupGraphValidator.swift`, `BackupOperationalModels.swift`, `BackupRestoreService.swift`, `BackupWireDecoder.swift`, `CanonicalBackupV3Encoder.swift`, `ValidatedBackupSnapshot.swift`
  - **Modified test files (6):** `BingeeTests/Backup/BackupCorpusAndBoundaryTests.swift`, `BackupImportAcknowledgementTests.swift`, `BackupOperationalFixturesAndDifferentialTests.swift`, `BackupWireAndGraphValidationTests.swift`, `ExportEligibilityAndCodecR3Tests.swift`, `BingeeTests/TMDBClientTests.swift`
  - **Production credential code unchanged since R4:** `Bingee/Data/TMDB/TMDBClient.swift` (`6e2cfcae89a2…`) and `Bingee/Data/Security/KeychainTokenStore.swift` (`3436a0d17f82…`) are byte-for-byte identical to R4.
- **Evidence seals verified:**
  - R5 evidence manifest (`M1_REMEDIATION_R5-evidence/SHA256SUMS`): **77/77 OK**.
  - Prior independent verification manifest (`M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SHA256SUMS`): **105/105 OK** (all prior evidence preserved unchanged).
  - Immutable bootstrap package (`python3 -B ios-bootstrap-v2/docs/run-reports/verify-package.py`): **Verified 77 packaged files.**
- **Verification host environment:** macOS `26.7.3` (`25G342`) `x86_64`, Xcode `26.5` (`17F42`), Apple Swift `6.3.2` (`-swift-version 6`), iOS Simulator SDK `26.5` (`23F73`), SQLite `3.51.0`, GRDB `7.12.0` pinned checkout revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c`, simulators `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`) and `iPad (A16)` (`94A513A1-186A-461E-8421-D3126E503F89`), `TZ=UTC`, `LC_ALL=en_US.UTF-8`, `-testLanguage en -testRegion US`. Isolated scratch directory `/private/tmp/m1-r5-verify` with fresh derived data per configuration and freshly generated boundary fixtures (`ios-bootstrap-v2/backup/fixtures/generate.py --boundary`).

---

## 2. IA-07 — Export Construction Invariants (**PASS**)

### 2.1 Direct Source & Construction-Boundary Inspection

All remaining constructors, factories, and successful result sites across `Bingee/` were audited directly:

| Type / Boundary | Enforcement Mechanism | Verified Invariant |
|---|---|---|
| `BackupValidationSeal` & `PreparedExportGraph.seal(exportEligibility:)` | **Removed** from entire codebase. | Zero references in `Bingee/` or `BingeeTests/`. |
| `BackupExportEligibility` ([CanonicalBackupV3Encoder.swift](../../Bingee/Data/Backup/CanonicalBackupV3Encoder.swift#L6-L36)) | Public/internal initializer is `init(blockedBy first: _ others:)` (always sets non-empty `blockingReasons` and `estimatedEncodedBytes = nil`). Full `init(blockingReasons:estimatedEncodedBytes:)` is `fileprivate`. | `isExportable` (`blockingReasons.isEmpty && estimatedEncodedBytes != nil`) can **only** be `true` when minted inside `CanonicalBackupV3Encoder.swift` by `NonByteEvaluation.measured(maxEncodedBytes:)` after `measureEncodedBytes` returns `.withinLimit`, or by `encodeWithSnapshot` after `encodePrepared` succeeds with `estimatedEncodedBytes: data.count`. |
| `ValidatedBackupSnapshot` ([CanonicalBackupV3Encoder.swift](../../Bingee/Data/Backup/CanonicalBackupV3Encoder.swift#L39-L69)) | `fileprivate let graph: BackupGraphValidator.PreparedExportGraph` makes the synthesized initializer `fileprivate`; `exportEligibility` is immutable `let`. | Constructible only via `PreparedExportGraph.measuredSnapshot(maxEncodedBytes:)` or `CanonicalBackupV3Encoder.encodeWithSnapshot` (both inside `CanonicalBackupV3Encoder.swift`). |
| `BackupGraphValidator.PreparedExportGraph` ([BackupGraphValidator.swift](../../Bingee/Data/Backup/BackupGraphValidator.swift#L789-L827)) | Explicit `fileprivate init(...)`; carries immutable `nonTMDBBlockers`. | Constructible only inside `BackupGraphValidator.swift` via `validateImport` (all refs & genres checked TMDB-only via `parseDeclaredTMDBIdentifier` / `parseLookupTMDBIdentifier` / `provider == .tmdb`) or `prepareExportGraph` (checks all included media aliases, genres, seasons, and episodes for `provider != .tmdb` and records `nonTMDBBlockers`). |
| Direct snapshot & graph writers ([CanonicalBackupV3Encoder.swift](../../Bingee/Data/Backup/CanonicalBackupV3Encoder.swift#L216-L298), [BackupCodec](../../Bingee/Data/Backup/CanonicalBackupV3Encoder.swift#L866-L900)) | `encode(snapshot, exportedAt:maxEncodedBytes:)` and `encodeWithSnapshot(graph, ...)` both funnel through `private encodePrepared`. | Re-evaluates `NonByteEvaluation(graph, at: exportedAt)` (including `graph.nonTMDBBlockers`, record caps, metadata-only retention, positive series runtime, and UTC+14 cutoff), clamps `maxEncodedBytes` to `BackupLimits.maxEncodedBytes` (`52,428,800`), writes through bounded `DataByteSink`, and returns `estimatedEncodedBytes == data.count` on success. |
| `BackupWireDocument` ([BackupWireDecoder.swift](../../Bingee/Data/Backup/BackupWireDecoder.swift#L5-L22)) | `fileprivate init(...)`; `BackupWireDecoder.decode(_:)` re-runs bounded acquisition and strict UTF-8 scan. | Prevents splicing unvalidated DTOs into `BackupGraphValidator.validateImport`. |
| `BackupExportResult` & `BackupFileExportResult` ([BackupExportService.swift](../../Bingee/Data/Backup/BackupExportService.swift#L7-L28)) | Moved into `BackupExportService.swift` with `fileprivate let encodedData` / `fileprivate let publishedByteCount`. | External callers cannot synthesize fake operational export results; `publishedByteCount` is bound to `exported.data.count` only after atomic `rename`. |
| `PreparedBackupImportPlan` ([BackupRestoreService.swift](../../Bingee/Data/Backup/BackupRestoreService.swift#L503-L530)) | `fileprivate init(...)` only via `registerPreparedPlan`; `validateCurrentRepresentability` uses `snapshot.reassess(at: now, maxEncodedBytes:)` when safe-envelope ISO-8601 byte width changes. | `BackupImportPreview` remains pure presentation data and cannot authorize restore or export bytes. |

### 2.2 Original Independent Reproductions & Compile-Negative Verification

Executed against freshly built isolated `Release` (`-O -whole-module-optimization -swift-version 6`) and `Debug` (`-Onone -swift-version 6`) simulator modules via `xcrun swiftc -typecheck`:

1. **Positive control (`ExportBoundaryR5Tests.swift` + `Helpers.swift`):** Passed (`exit 0`) in both Debug and Release.
2. **Original unchanged [`SealProbe.swift`](M1_FINAL_INDEPENDENT_VERIFICATION-evidence/SealProbe.swift):** Rejected at compile time in both Debug and Release at all three `.seal(exportEligibility:)` sites (`lines 10, 26, 41`):
   - `error: value of type 'BackupGraphValidator.PreparedExportGraph' has no member 'seal'`
   - `error: cannot infer contextual base in reference to member 'init'`
3. **R5 [`Forbidden.swift`](M1_REMEDIATION_R5-evidence/Forbidden.swift):** All 8 forged construction attempts rejected in both Debug and Release.
4. **Expanded independent compile-negative suite (15 isolated single-statement `.swift` files against Release `@testable import Bingee`):** **15/15 rejected**:
   - `BackupValidationSeal()` → `cannot find 'BackupValidationSeal' in scope`
   - `g.seal(exportEligibility: v)` → `has no member 'seal'`
   - `BackupExportEligibility(blockingReasons: [])` / `(blockingReasons: [], estimatedEncodedBytes: nil)` / `(blockingReasons: [], estimatedEncodedBytes: 613)` → extraneous/extra argument errors (only `init(blockedBy:_:)` visible)
   - `ValidatedBackupSnapshot(graph: g, exportEligibility: v)` → `inaccessible due to 'fileprivate' protection level`
   - `BackupGraphValidator.PreparedExportGraph(...)` → `inaccessible due to 'fileprivate' protection level`
   - `BackupExportEligibilityEvaluator.NonByteEvaluation(...)` → `inaccessible due to 'fileprivate' protection level`
   - `CanonicalBackupV3Encoder.measureEncodedBytes(...)` → `inaccessible due to 'fileprivate' protection level`
   - `CanonicalBackupV3Encoder.encodePrepared(...)` → `inaccessible due to 'private' protection level`
   - `BackupWireDocument(...)`, `BackupExportResult(...)`, `BackupFileExportResult(...)`, `PreparedBackupImportPlan(...)` → all `inaccessible due to 'fileprivate' protection level`
   - `ms.exportEligibility = v` → `cannot assign to property: 'exportEligibility' is a 'let' constant`

### 2.3 Runtime Reproduction & Acceptance Controls (Debug & Release)

- **Scenario 1 (unmeasured & retained v2 metadata-only graphs):** Verified live on `iPhone 17` via `ExportBoundaryR5Tests.sealProbeRequiresActualBytesAndBindsTimestamp()` in both Debug (`0.002 s`) and Release (`0.001 s`): empty graph requires actual measurement (`613` bytes, `encoded.data.count == 613 == estimatedEncodedBytes`), tight `612`-byte limit blocks both `measuredSnapshot` and `CanonicalBackupV3Encoder.encode(snapshot, ...)`, `+1 ns` timestamp (`623` bytes) blocks under `613`-byte limit and reassesses to `623`, and retained v2 metadata-only movie (`905` bytes) requires import-only acknowledgement and blocks `BackupCodec.exportCanonicalV3(protected, exportedAt: t)`.
- **Scenario 2 (unsupported IMDb / TVDB / TV_TIME references):** Verified live via `ExportBoundaryR5Tests.unsupportedSourcesCannotEscapeThroughAnyWriter()` (`0.013 s` Debug / `0.012 s` Release) and `BackupExportAndEligibilityTests.writerRejectsUnapprovedNonTMDBProviderLoss()`: all three unsupported providers (`IMDB`, `TVDB`, `TV_TIME`) are blocked with `.unsupportedExternalProvider` across `BackupCodec.exportCanonicalV3(graph)`, `BackupCodec.exportCanonicalV3(snapshot)`, `CanonicalBackupV3Encoder.encode(graph)`, `CanonicalBackupV3Encoder.encode(snapshot)`, and `CanonicalBackupV3Encoder.encodeWithSnapshot(graph)`, including combined provider + byte-limit blockers (`2` reasons) and zero emitted bytes. Disposable non-TMDB cache rows remain cleanly excluded (`excludedDisposableCacheDoesNotBlockOrFailExport`).
- **Original IA-01 6,250-favorite regression & plan-bound acknowledgement:** Verified live in `BackupImportAcknowledgementTests` in both Release (`3.450 s`) and Debug (`40.738 s`):
  - Input `52,254,638` B (SHA-256 `0b041fa09e64c30f6f05d6cfbf44c85c7bcecde3f33039831ccf1a510402a370`), canonical expansion `52,992,138` B, writer lower bound `52,432,014` B (`limit: 52,428,800`).
  - Ordinary confirmation rejected with 18-table DB dump, coordination fence, `UserDefaults`, and Keychain unchanged; explicit plan-bound acknowledgement committed (`generation = 2`, `revision = 2`, 6,250 favorites preserved across reopen); live export blocked preserving destination sentinel.
  - Paired inclusive ceiling cases (`52,428,800` accepted and exported with `data.count == 52,428,800`; `52,428,801` requires import-only acknowledgement) and clock-width re-confirmation tests passed in both configurations.
- **Temporary vs. import-only restrictions:** Verified in `ExportEligibilityAndCodecR3Tests` and `CorrectedAndroidReturnTests` (UTC+14 `watchedDate` cutoff alone is temporary, never import-only; combined cutoff + byte-limit reports both reasons).

---

## 3. IA-08 — Credential Test Isolation (**PASS**)

### 3.1 Confirmed Root Cause & Isolation Review

- **Root cause:** In the pre-R5 `TMDBClientTests`, `validateReadAccessTokenMapsTransportErrorsAndPropagatesCancellation()` launched a pre-cancelled `Task` invoking `session.data(for:)`. Even after `CancellationError` returned and `invalidateAndCancel()` ran, CFNetwork's background `RunloopBlockContext` (`+[__CFN_CoreSchedulingSetRunnable _run:]`, preserved in [`stack.txt`](M1_REMEDIATION_R5-evidence/stack.txt)) could still invoke `StubTMDBURLProtocol.startLoading()` after the next test (`defaultCredentialRepositoryRejectsInvalidFormatAndUnauthorizedWithoutSaving`) had replaced the single shared static `requestHandler`, incrementing the credential test's `hitCount` from `0→1` or `1→2` (reproduced pre-fix in [`before-tmdb.log`](M1_REMEDIATION_R5-evidence/before-tmdb.log) and [`trace-pad.log`](M1_REMEDIATION_R5-evidence/trace-pad.log) with host `cancel.invalid`).
- **R5 fix ([TMDBClientTests.swift](../../BingeeTests/TMDBClientTests.swift#L9-L56)):**
  - `StubSession` assigns a unique `UUID().uuidString` to `config.httpAdditionalHeaders["X-Bingee-Test-Session"]` and registers its handler under that route key in `StubTMDBURLProtocol.handlers: OSAllocatedUnfairLock<[String: Handler]>`.
  - `StubSession.close()` removes `handlers[id] = nil` and calls `session.invalidateAndCancel()`.
  - `StubTMDBURLProtocol.startLoading()` extracts the immutable `X-Bingee-Test-Session` header and looks up `handlers[id]`; missing or deregistered routes fail closed immediately with `URLError(.badServerResponse)` without touching any other session's handler or the network.
- **Assertion & production-code integrity:**
  - Zero weakened assertions, zero suppressed errors, zero `sleep`/`Task.sleep`/polling/retries, and zero Keychain entitlement skips.
  - Cleanup was strengthened: `cleanUp(_ store:)` executes `deleteToken()`, verifies `#expect(try store.readToken() == nil)`, and calls `Issue.record(...)` on any error.
  - Genuine Keychain integration assertions (initial empty read, invalid format without network hit, 401 with `hitCount == 1` and empty store, sanitized 200 save/read, `clearToken()`, and independent sibling namespace survival) remain intact.
  - Production `TMDBClient.swift` and `KeychainTokenStore.swift` are byte-for-byte unchanged from R4.

### 3.2 Independent Deterministic Callback-Isolation Probe

Compiled and executed standalone in optimized Swift 6 (`xcrun swiftc -O -swift-version 6 -parse-as-library /private/tmp/m1-r5-verify/ia08_deterministic.swift`) using the verbatim `StubTMDBURLProtocol` and `StubSession` implementation:

1. **Closed/cancelled Session A delayed `startLoading()` while Session B active:** Failed closed with `URLError.badServerResponse`; `hitsA == 0`, `hitsB == 0` (**PASS**).
2. **Still-open Session C delayed `startLoading()` while Session B active:** Routed exclusively to Session C (`URLError.cancelled`); `hitsC == 1`, `hitsB == 0` (**PASS**).
3. **Request missing `X-Bingee-Test-Session` header:** Failed closed with `URLError.badServerResponse`; `hitsB == 0` (**PASS**).
4. **Live `URLSession` request on Session B:** Received HTTP `401`; `hitsB == 1` (**PASS**).

### 3.3 Independent Optimized Release Repetition Evidence (`200/200` Passed)

Executed against our fresh isolated Release build (`Bingee`, `BingeeWidgets`, `BingeeTests`, `BingeeUITests` all verified `-O -whole-module-optimization -swift-version 6 -target x86_64-apple-ios17.0-simulator -enable-testing`) with `-parallel-testing-enabled NO` and no simulator resets between runs:

| Independent Release Invocation | Simulator | Iterations | Device Executions Passed / Total | Failed / Skipped | SQLite Unlink Diagnostics |
|---|---|---:|---:|---:|---:|
| Original `retry.sh` suite procedure (`-only-testing:BingeeTests/TMDBClientTests`) | `iPhone 17` | 20 | **80 / 80** *(20 cred-after-cancel)* | 0 / 0 | 0 |
| Original `alone.sh` failing credential test ID alone | `iPhone 17` | 40 | **40 / 40** | 0 / 0 | 0 |
| Suite procedure on `iPad (A16)` *(pre-fix trace repro host)* | `iPad (A16)` | 20 | **80 / 80** *(20 cred-after-cancel)* | 0 / 0 | 0 |
| **Total independent optimized Release IA-08 executions** | `iPhone 17` & `iPad (A16)` | **80** | **200 / 200** *(80 credential-test runs)* | **0 / 0** | **0** |

Every log ended with `** TEST EXECUTE SUCCEEDED **` and `0` recorded issues.

---

## 4. Evidence Integrity, R4 Manifest Disposition & Test-Count Reconciliation

### 4.1 Historical R4 Manifest Disposition

Independently reproduced inside `docs/run-reports/M1_REMEDIATION_R4-evidence/`:

- `shasum -a 256 -c SHA256SUMS`: **30/30** payload entries `OK`; only self-entry `SHA256SUMS` returns `FAILED`.
- Actual digest of preserved `M1_REMEDIATION_R4-evidence/SHA256SUMS`: `3e9f6abe96df7ed46fc83ed64b41ccbb4b7f60f9fdc17b721945ba6b3d886623` (identical to the digest recorded in [M1_FINAL_INDEPENDENT_VERIFICATION.md](M1_FINAL_INDEPENDENT_VERIFICATION.md#L11), proving historical evidence was not modified).
- Digest of prefix before the `SHA256SUMS` self-line (`sed '/  SHA256SUMS$/,$d' SHA256SUMS | shasum -a 256`): `8011e197e52b6572d0a8f6f4eb792be6c16b47d11a85a0248cba9ab187790298` — exact match to the recorded self-entry, confirming self-inclusion during generation.
- `diff -u <(grep -v '  SHA256SUMS$' M1_REMEDIATION_R4-evidence/SHA256SUMS) M1_REMEDIATION_R5-evidence/R4-payloads-v2.sha256`: **0 lines difference** (only the self-entry omitted).
- `(cd docs/run-reports/M1_REMEDIATION_R4-evidence && shasum -a 256 -c ../M1_REMEDIATION_R5-evidence/R4-payloads-v2.sha256)`: **30/30 OK**.

**Disposition:** **RESOLVED (non-blocking historical manifest addendum accepted).** Historical R4 files remain untouched; external [`R4-payloads-v2.sha256`](M1_REMEDIATION_R5-evidence/R4-payloads-v2.sha256) (sealed in R5 `SHA256SUMS`) cleanly verifies all 30 original R4 payloads.

### 4.2 Exact Test-Count Reconciliation (R4 → R5)

Reconciled directly from source `@Test` / `XCTest` declarations and both `Debug.log` / `Debug.json` (`xcresulttool`) artifacts:

| Metric | R4 Baseline | R5 Current | Delta |
|---|---:|---:|---:|
| Swift Testing suites | 24 | 25 | +1 (`ExportBoundaryR5Tests`) |
| Non-parameterized Swift Testing declarations | 104 | 108 | +4 |
| Parameterized Swift Testing declarations | 14 | 14 | 0 |
| Parameterized individual test cases *(across the 14 declarations)* | 195 | 195 | 0 |
| Total Swift Testing declarations | 118 | 122 | +4 |
| XCTest UI declarations (`BingeeUITests`) | 2 | 2 | 0 |
| **Total test declarations (`xcresult` `totalTestCount`)** | **120** | **124** | **+4** |
| **Total individual device executions (`xcresult` `passedTests`)** | **301** | **305** | **+4** |
| Skipped tests | 0 | 0 | 0 |
| Removed declarations / decreased parameterized cases | — | **0 / 0** | None removed |

- **Exact 4 declarations added in R5 (+4 executions):**
  1. `ExportBoundaryR5Tests.sealProbeRequiresActualBytesAndBindsTimestamp()`
  2. `ExportBoundaryR5Tests.unsupportedSourcesCannotEscapeThroughAnyWriter()`
  3. `ExportBoundaryR5Tests.duplicateDomainDeclarationCannotBecomeASnapshot()`
  4. `TMDBClientTests.overlappingSessionsRouteOnlyToTheirOwnHandlers()`
- **Exact 14 parameterized declarations (195 cases, unchanged R4 → R5):** `rejectsInvalidDirectSQL(_:)` (82), `instantParsing(_:)` (17), `rejectsInvalidCivilDate(_:)` (16), `rejectsInvalidInstant(_:)` (16), `rejectsInvalidTMDBIdentifier(_:)` (13), `rejectsMalformedUTF8Sequences(_:)` (13), `civilDates(_:)` (11), `preCommitFaultAtEveryStageRollsBackIdenticallyAndInvalidatesGeneration(_:)` (11), `ambiguousUpgradeRollsBack(_:)` (4), `exportCancellation(_:)` (3), `exportCutoffUsesLatestWatchedDateAndActualTimestamp(...)` (3), `cancellationThroughCommitHandoff(_:)` (2), `confDReturnsThroughProductionRestoreAndExport(...)` (2), `protocolCeilingIsInclusive(extraByte:)` (2).

---

## 5. Targeted Cross-Remediation Regressions, Conformance & R5 Evidence Review

### 5.1 Independent Debug & Release Targeted Regressions

Executed the 13 production-path export, restore, parser, IA-01, credential, and conformance suites (`ExportBoundaryR5Tests`, `ExportEligibilityAndCodecR3Tests`, `BackupExportAndEligibilityTests`, `BackupConcurrencyAndLiveExportTests`, `BackupImportAcknowledgementTests`, `BackupOperationalRestoreTests`, `BackupWireAndGraphValidationTests`, `StrictJSONAndNumericTests`, `TMDBClientTests`, `ConfAAndConfCConformanceTests`, `IOSOriginExportHarnessTests`, `CorrectedAndroidReturnTests`, `ConfEConfFAndParserDifferentialTests`) on `iPhone 17` (`iOS 26.5`) in both configurations with fresh derived data and `TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR` set:

| Run | Compiler Flags | Declarations Passed | Device Executions Passed | Failed / Skipped | IA-01 Time | Swift Warnings | SQLite Unlink |
|---|---|---:|---:|---:|---:|---:|---:|
| Fresh Release targeted (13 suites) | `-O -whole-module-optimization -swift-version 6` | **59 / 59** | **75 / 75** | 0 / 0 | `3.450 s` | 0 | 0 |
| Fresh Debug targeted (13 suites) | `-Onone -swift-version 6` | **59 / 59** | **75 / 75** | 0 / 0 | `40.738 s` | 0 | 0 |

*(Note: Xcode `build-for-testing` logged the known 3 `appintentsmetadataprocessor` AppIntents-absent notices and `0` Swift compiler warnings in both Debug and Release.)*

### 5.2 Sealed Conformance Artifacts & Bootstrap Verification

Running `python3 -B conformance-runs/M1/final-remediation/verify-remediation.py` against both our freshly regenerated Release and Debug conformance output directories exited `0` with identical results (`41` semantic `Portable facts match.` / `exit 0` comparisons, `2` expected raw normalization `exit 1` differences, `20` `CONF-E` database cases, `21` `CONF-F` zero-mutation cases, safe-clock retry `1037ff6c…`, canonical numeric control). All 8 sealed `CONF-A–D` artifacts matched byte-for-byte across sealed repository references, R5 Debug/Release evidence, and our fresh independent Debug/Release runs:

| Artifact | Bytes | Verified SHA-256 (Sealed = R5 = Fresh Debug = Fresh Release) |
|---|---:|---|
| `CONF-A/conf-a-minimal-ios-reexport.json` | 603 | `7cbe42d74fba7ba97ff3cfc74146b7c729edb65a1d7f9be242c8b176c5cb88c4` |
| `CONF-A/conf-a-full-ios-reexport.json` | 5,506 | `212d5f4b469650637e2483ed615a0b3190443defc14b090929799379ad16e2c2` |
| `CONF-B/ios-origin-minimal-v3.json` | 605 | `c19ef5480e4d1fa651475c72b74999559420f7ec9897e6ff5ec94dd3fb89059e` |
| `CONF-B/ios-origin-full-v3.json` | 7,868 | `3669a17d593cf121e679f97238f52a610d699b12ba1b5c49bd3b5c89b2e715cf` |
| `CONF-C/conf-c-android-origin-minimal-after-ios.json` | 603 | `7cbe42d74fba7ba97ff3cfc74146b7c729edb65a1d7f9be242c8b176c5cb88c4` |
| `CONF-C/conf-c-android-origin-full-after-ios.json` | 5,506 | `212d5f4b469650637e2483ed615a0b3190443defc14b090929799379ad16e2c2` |
| `CONF-D/conf-d-minimal-after-swift.json` | 605 | `c19ef5480e4d1fa651475c72b74999559420f7ec9897e6ff5ec94dd3fb89059e` |
| `CONF-D/conf-d-full-after-swift.json` | 7,868 | `3669a17d593cf121e679f97238f52a610d699b12ba1b5c49bd3b5c89b2e715cf` |

Immutable bootstrap check: `python3 -B ios-bootstrap-v2/docs/run-reports/verify-package.py` → `Verified 77 packaged files.`

### 5.3 Review of Complete R5 Native Test Evidence

Reviewed [`M1_REMEDIATION_R5-evidence/native.txt`](M1_REMEDIATION_R5-evidence/native.txt), `Debug.log`/`Release.log`/`Release-no-output.log`, `Debug-ipad.json`/`Release-ipad.json`, `Debug.compare`/`Release.compare`, `Debug-seal.txt`/`Release-forge.txt`, and `SHA256SUMS` (77/77 OK):
- Clean `Bingee` and `BingeeWidgets` builds passed in Debug and Release (`0` Swift warnings).
- Complete post-fix native runs passed `124/124` declarations (`305/305` executions, `0` failed, `0` skipped, `0` SQLite unlink diagnostics) in Debug, Release with outputs, and consecutive Release without `BINGEE_CONFORMANCE_OUT_DIR`, plus `2/2` iPad UI runs in Debug and Release.
- No further exhaustive `x86_64` regression cycle is required because all R5 changes are confined to the verified backup export-boundary files and `TMDBClientTests.swift`.

---

## 6. Final `IA-01`–`IA-10` Verification Status

| Finding | First-Audit Mapping | Prior Independent Status | Final Local Status (`x86_64` / Xcode `26.5`) | Verification Basis |
|---|---|---|---|---|
| **IA-01** | *(2nd audit only)* | Pass | **PASS** | Prior audit + R5 re-verified (`BackupImportAcknowledgementTests` Debug & Release) |
| **IA-02** | *(2nd audit only)* | Pass | **PASS** | Prior audit (parser source unchanged in R5; `StrictJSONAndNumericTests` re-verified) |
| **IA-03** | *(2nd audit only)* | Pass | **PASS** | Prior audit (byte source unchanged in R5; `BackupImportAcknowledgementTests` streaming re-verified) |
| **IA-04** | **M16-F01** | Pass | **PASS** | Prior audit (persistence/locking unchanged in R5) |
| **IA-05** | **M16-F03** | Pass | **PASS** | Prior audit (`v3_release_event_indexes` unchanged in R5) |
| **IA-06** | **M16-F04** | Pass | **PASS** | Prior audit (`v2_media_integrity` unchanged in R5) |
| **IA-07** | **M16-F02** | Partial, blocker | **PASS** | **Verified in this report (§2):** compile-negative + live Debug/Release + sealed outputs |
| **IA-08** | **M16-F05 (a–e)** | Partial, blocker | **PASS** | **Verified in this report (§3):** deterministic probe + 200/200 optimized Release runs |
| **IA-09** | *(2nd audit only)* | Pass | **PASS** | Prior audit (restore commit cancellation unchanged in R5) |
| **IA-10** | **M16-F05 (f)** | Pass on observed runs | **PASS** | Prior audit + `0` unlink diagnostics across all R5 and independent verification logs |
| **M16-F06** | *(1st audit only)* | Pass | **PASS** | Prior audit + `ExportEligibilityAndCodecR3Tests` re-verified in Debug & Release |

---

## 7. `M16-F07` Owner Disposition Status

**Status: OPEN — Owner disposition still required.**  
No approval for `M16-F07` has been recorded in [OWNER_DECISIONS.md](../adr/OWNER_DECISIONS.md). As documented in [M1_AUDIT_DISPOSITIONS.md](M1_AUDIT_DISPOSITIONS.md) and [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md#active-independent-m1-findings):
- **Proposed M7 disposition:** Define SQLite busy timeout policy, cross-process `O_EXLOCK`/App Group contention testing, and background suspension / `0xdead10cc` handling before enabling WidgetKit shared storage.
- **Proposed M8 disposition:** Gate remaining test-only fault/enqueue/UI-launch seams out of distribution Release archives while retaining Release testing functionality.

Neither proposal is approved on the owner's behalf. Explicit owner disposition remains a mandatory M1 closure item.

---

## 8. Readiness for Mandatory ARM64 / Xcode `27.2` Verification (`D-01.5`)

**Local `x86_64` verification gate: READY FOR ARM64 HANDOFF.**

All local `x86_64` blockers (`IA-07` and `IA-08`) are independently closed, the R5 source manifest (`source.sha256`, SHA-256 `0e22e406f9bfb47e59c1b782eca02cff516960cbbbfb45cf7cb79b0779afee3b`) is clean and reproducible, and all 77 immutable bootstrap files and 8 sealed `CONF-A–D` artifacts are verified intact.

**Mandatory actions required before closing M1 or starting M2:**
1. **Transfer the exact R5 working tree** (bound by `M1_REMEDIATION_R5-evidence/source.sha256` plus the sealed conformance archives, immutable `ios-bootstrap-v2/`, and reports — note `HEAD` alone lacks the uncommitted R0–R5 changes) to the owner's ARM64 macOS host (`Xcode 27.2` / `27B52`, `Swift 6.4.2`, `iOS 27.2` `iPhone 17` and `iPad (A16)` simulators).
2. **Execute complete D-01.5 ARM64 verification** on that candidate:
   - Verify `source.sha256` (97/97) and `verify-package.py` (77/77), resolve pinned GRDB `7.12.0` (`92a554cd0d5e8d67cb18993c6054e73fe42c066c`), clean Debug and Release builds for `Bingee` and `BingeeWidgets` (`0` Swift warnings).
   - Run the complete Debug (`124/124`, `305/305`), complete Release with outputs (`124/124`, `305/305`), consecutive Release without `BINGEE_CONFORMANCE_OUT_DIR` (`124/124`, `305/305`), iPad UI Debug/Release (`2/2` each), compile-negative checks (`SealProbe.swift` + `Forbidden.swift`), optimized Release `TMDBClientTests` repetition (`≥ 10` suite iterations + focused credential repetitions), `verify-remediation.py` on regenerated Debug/Release outputs, and scan all logs for `0` SQLite teardown unlink diagnostics.
3. **Record explicit owner disposition for `M16-F07`** in `docs/adr/OWNER_DECISIONS.md`.
4. **Preserve approved later release gates** (`CONF-G/H`, iOS 17/18 older-OS runtime execution, physical ARM64 device Jetsam profiling, D-05 packaging approvals, and Android Room 10 `D-04.4(a–h)` prerequisites).
