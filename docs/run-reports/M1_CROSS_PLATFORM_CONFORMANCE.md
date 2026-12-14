# M1.5 final cross-platform conformance review

**2026-12-11.** Both final `CONF-D` profiles passed on the iPhone 17 simulator against the corrected Android Room 9 candidate. The original evidence preserves the historical full-profile failure in Room and its rollback. The corrected candidate is recorded separately for this M1.5 run. The parser and civil cutoff dispositions and the open `CONF-E/F` requirements keep M1.5 open.

## Reference and execution provenance

| Reference | Identity and checks |
|---|---|
| Historical Android 1.3.1 build 12 | Git commit `f204d8ec23f43b10d6500093676f83369b8bcaf2`, Room schema 9, writer v3, readers v1–v3. Historical return 284,403 bytes, SHA-256 `3e5e6f9cb0adf726d86c09f0a12102ab6f19f8ff7edddb7b5d06a05635f9fb23`, 188 payloads verified. |
| Corrected Android Room 9 | Git **tree** `777a85099d909a8534f62523cfab3869019aa04b`, reconstructed from the historical commit with the sealed patch in an isolated index and object store. The return is 508,703 bytes, SHA-256 `4ae3e336602ceaf9b08f961d01b854434280470db259c844c5d5c5e3eb2f5e76`, 166 payloads verified. |
| Android source custody | Patch SHA-256 `e9aea17aece6fe4d8631ce62239068f9dbfdcdc2f948a952eb0b9d4d49579d0c`. `SOURCE_SHA256SUMS` SHA-256 `b0aa999f348dc74d1c6d712a140d3401743eef2f669716b4ad36e71fe7b176af`. All 523 archived source paths match with Windows Git line-ending settings. The parent is a commit. The candidate has no commit and the active Room 10 work is out of scope. |
| Genuine Swift handoff | iOS commit `8e021533384a845cccb96520cf6392b0917574dd`, with the M1.5a source manifest in the ZIP. Archive 1,024,873 bytes, SHA-256 `f6e9190e36727f0fd036dda3ecd26c772c527020562eb95bdbdb5d24a1715855`, 101 payloads verified. |

Archive sidecars, each manifest digest, all per-file digests and sizes, and the original failed evidence embedded in the correction ZIP were verified. The regenerated pinned full `CONF-B/D` rollback traces also match the preserved originals byte for byte. The original source reports and bootstrap remain available for reproducing historical results. [Corrected return](../../conformance-runs/M1/m1-conformance-android-to-ios-corrected.zip) · [Historical return](../../conformance-runs/M1/m1-conformance-android-to-ios.zip) · [Swift handoff](../../conformance-runs/M1/m1-conformance-ios-to-android.zip) · [Verification log](../../conformance-runs/M1/final-verification/reference-and-lint.log)

The Android return records a headless isolated Windows x64 WHPX AVD (Emulator 37.3.10.0, Android 17 API 37.2 Play image build 16416850, x86_64, normal app heap 192 MiB). Host tools were Temurin 21.0.12.1, Gradle 9.6.1 and ADB 37.0.3. Room 2.8.4 used SQLite 3.50.6, with independent host SQLite 3.50.4. The context was en-US, UTC, tzdata 2026c, restore noon on 2026-06-02 and ordinary fixture export midnight on that date. The legacy headroom replay used the same APKs on isolated API 33 x86_64 build 12342917 with a 384 MiB heap. The sealed `verification/commands.txt`, `native-commands.log`, `corrected-install.log`, `headroom-stage.log` and input inventory record selectors, staging, byte hashes and exit codes.

The application APK SHA-256 `ad8cccdb25124fa662b27ccfb45ac6c9bff526ad6cfc7e174943299db2b18c0d` and instrumentation APK SHA-256 `901960e170d64f543fc4a155111733503ffa6e739072334459000d8fb952a490` match both installation logs and the staged Windows APKs. The packaged SQL verifier was replayed on the 13 sealed Android database snapshots. It reproduced all seven assertion reports semantically. The regenerated reports use LF and the returned reports use CRLF. The archived reports and writer bytes retain their original digests. [Room SQL replay](../../conformance-runs/M1/final-verification/android-room-replay.log)

### Episode title correction

The historical production reader and validator accepted the input. The Room entity required a nonblank string, raised `IllegalArgumentException` during write, and the confirmation path reported `TRANSACTION_FAILED`. Reopen confirmed all 18 app tables and device state rolled back in both databases. The corrected patch covers 11 Kotlin paths, including two test files. It removes the Room and domain blank-string guards, preserves the exact title in the shared entity mapper, and uses an episode position or the existing localized fallback in Details, History, Home and system notifications. The reviewed patch touches neither wire codec nor schema, migration, preferences or provider behavior. The Room 9 column remains `TEXT NOT NULL`.

The corrected file-backed Android regression checks `""`, the exact UTF-8 bytes `20090ae28083` for space, tab, LF and EM SPACE, and `"An episode"`. It compares SQL, domain reads and actual v3 writer bytes on first commit, reopen and repeated replacement. JSON null independently fails as `INVALID_STRUCTURE`. The two corrected full routes also preserve episode `55111` as empty SQLite text. Writers and independent DB assertions cover the remaining portable graph.

| Android check | Result |
|---|---|
| JVM tests | 559 across 86 suites, 0 failures, errors or skips. The corrected production JVM corpus matched the original classifications for all 46 bootstrap inputs and the staged differential and legacy/invalid corpora. |
| Corrected native | 268 tests passed, including 174 persistence/migration/backup/repository, 80 presentation, 7 route and clock, 5 invalid/rollback, 1 normal-heap legacy and 1 headroom legacy. The last two tests cover 19 and 1 fixtures respectively. Two separately passing pinned regression tests assert the historical failure and are excluded from 268. |
| Build and formatting | `gradlew.bat --offline --console=plain spotlessCheck testDebugUnitTest lint assembleDebug assembleDebugAndroidTest` succeeded. The isolated formatting step and Spotless check passed. The returned installation logs bind both native environments to the same corrected APK hashes. |
| Lint | 0 errors, 28 warnings. The two XML inventories match by rule, severity, message and normalized location, including duplicate entries. All 28 predate the change. The warnings comprise 18 plurals, 3 dependency updates, 3 KTX suggestions and one each for target API, locale delivery, screen width and modifier placement. |
| Retries and limits | The first normal-heap legacy attempt stalled after five cases. A read-only SQLite/WAL copy confirmed the sixth destination retained its sentinel graph. A fresh instrumentation process completed all 19 with identical fixture bytes. The large v1 preview exceeded the normal heap. Two API 33 setup attempts stopped before executing the fixture, then the 384 MiB run restored and reopened all 100,001 episodes and 100,001 progress rows. The writer returned the expected `EXPORT_TOO_LARGE`. |

## Scoped acceptance matrix

| Gate | Historical baseline | Corrected and Swift evidence | M1.5 disposition |
|---|---|---|---|
| CONF-A | Genuine Android minimal/full exports were produced in Room. M1.4 iOS simulator restored over sentinels, queried committed values and re-exported both byte-identically. | M1.5 repeated the iOS simulator GRDB restores and verified exact instants, civil dates, aliases, genres, settings, release events, device-local state and reopen. | **Pass, M1 scope.** |
| CONF-B | Minimal passed. Full failed at Room insertion after successful preflight, with verified rollback. | Corrected Room receives and repeats both genuine Swift writer profiles. Independent SQL and offline queries verify the portable graph, prefs, derived outputs and excluded state. Full writer bytes equal the Swift origin. | **Pass against the corrected candidate, M1 scope.** |
| CONF-C | Both historical Android → Swift → Android profiles passed. | The corrected Android receiver repeats both profiles. Genuine Android, Swift intermediate and first/repeat Room writer artifacts have identical bytes. Independent SQL checks committed facts and technical state. | **Pass, M1 scope.** |
| CONF-D | Minimal Android leg passed. Full rolled back before an Android export could be emitted. | Both corrected Room legs and both actual iOS receiving legs passed. Independent Room and GRDB checks, reopen, repeat, Keychain and UserDefaults assertions, and unaltered writer comparisons passed. | **Pass against the corrected candidate, M1 scope.** |
| CONF-E | Android normal heap received 19 cases. Large v1 needed headroom. Android canonical writer omitted metadata-only entries and positive series runtime. | Both implementations exercise v1/v2 with/without extensions, typed/untyped references, legacy defaults, exact offsets and integer normalization, artwork normalization, Unicode and legacy caps. Swift retains four Option A cases after reopen and blocks lossy delivery. Corrected Room repeats the 20 inputs and retains the import-only facts in SQL. | **Scoped legacy receive and representable comparisons pass. Swift Option A passes. Overall open** for the Android default-heap limitation and writer omissions, plus parser and cutoff disposition. |
| CONF-F | Native Android checked the 21-case corpus, late failure and cancellation rollback. It accepted a stale preview after an intervening replacement. | Swift preflight preserves the complete DB, rejects stale plans and rolls back faults. Corrected Room repeats the late trigger and cancellation, verifies all 18 committed tables after reopen, and replaces again. Duplicate-member preview was canceled. An alias-resolved rating collision rolls back at the Room constraint. Android memory pressure reports `MALFORMED_JSON` for a file classified `TOO_LARGE` by the production JVM codec. | **Scoped invalid/failure recovery passes. Overall open** for stale confirmation and the difference in resource classification. |

D-02 already allows exact integral spelling and equivalent offset instants, positive leading-zero TMDB identifier normalization, and unsupported in-limit artwork normalization. Swift requires early rejection of duplicate members and alias-resolved conflicts. D-03 records the approved iOS projection and hardening cases. The full corrected Android query still returns both `5501` and `95501` for one series in Continue Watching. The portable DB owner remains singular and both aliases are retained. User-visible projection conformance belongs to `CONF-H`. `CONF-G` and `CONF-H` remain pending. [Owner decisions](../adr/OWNER_DECISIONS.md) · [Conformance gates](../../ios-bootstrap-v2/audit/CONFORMANCE.md)

## CONF-D final Swift leg

The checked-in Swift test reads the exact sealed Android returns and uses an independent file-backed, 16-table sentinel database per profile. It prepares the actual file, confirms replacement, independently queries committed GRDB rows, closes and reopens, and repeats replacement. The first, reopened and repeated snapshots are checked against the independently specified Swift-origin facts. The oracle checks qualified aliases and ownership, off-library facts, progress, historical completion, timestamp pairs, civil days, ordered exact Unicode strings, `Int64.max`, parent links, episode coverage and all 13 preferences. It also checks foreign keys, integrity, exact release events and absence of the old sentinel graph, retention, freshness and shell rows. Operational memory and atomic file export use the pinned writer fixture clock.

| Profile | iOS-origin, Android-returned and Swift re-export SHA-256 | Byte equality | Immutable `compare.py` |
|---|---|---|---|
| Minimal, 605 bytes | `c19ef5480e4d1fa651475c72b74999559420f7ec9897e6ff5ec94dd3fb89059e` | All three operational files identical | Exit 0 against the genuine iOS origin, corrected Android return and independent expectations |
| Full, 7,868 bytes | `3669a17d593cf121e679f97238f52a610d699b12ba1b5c49bd3b5c89b2e715cf` | All three operational files identical | Exit 0 against the genuine iOS origin, corrected Android return and independent expectations |

The independent expected JSON is wrapped only as a comparand. Its serialization differs from the writer serialization. The comparison uses the unaltered operational files. Both profiles reopen cleanly at generation/revision 2/2 and repeat at 4/3. The supplementary Swift title regression verifies the exact whitespace UTF-8 bytes and the ordinary title, then confirms null fails with `UNEXPECTED_NULL` and zero mutation. The sealed full return itself contains the empty episode title and ordinary titles.

The iPhone 17 simulator verified its synthetic Keychain value, onboarding, font scale and notifications in both independent databases after replacement. SQLite 3.51.0 supplied the committed-row evidence. New operational Swift origins and both regenerated `CONF-A/C` outputs reproduced all six M1.5a handoff writer files byte for byte. [Final Swift comparisons](../../conformance-runs/M1/final-verification/swift-ios-comparisons.log) · [Swift CONF-D artifacts](../../conformance-runs/M1/final-verification/swift-ios/CONF-D/)

## Parser differential

The historical and corrected Android production JVM results agree on all five differentials and seven controls. No parser bound or wire behavior changed in this integration. Swift's typed parse codes distinguish defensive rejection from syntax failures within the existing `MALFORMED_JSON` category. The regression exercises `JSON_SYNTAX_ERROR` separately from `NUMERIC_TOKEN_TOO_LONG`. The original exact vectors also verify zero DB mutation and record the other subcodes.

| Vector or control | Swift | Corrected Android production JVM |
|---|---|---|
| Depth 66 including root | Rejected, `NESTING_DEPTH_EXCEEDED` | Accepted |
| Unknown key 8,193 UTF-16 units | Rejected, `OBJECT_KEY_TOO_LONG` | Accepted |
| 4,097 unknown keys | Rejected, `TOO_MANY_UNKNOWN_KEYS` | Accepted |
| Unknown array with 1,000,001 zero elements | Rejected, `TOKEN_COMPLEXITY_EXCEEDED` | Accepted |
| 1,025-byte exact rating token | Rejected, `NUMERIC_TOKEN_TOO_LONG` | Rejected, `INVALID_STRUCTURE` |
| 1,024-byte exact rating token | Accepted as integer 9 | Original token rejected, `INVALID_STRUCTURE` |
| Six other controls | Accepted, including depth 64, 8,192-unit key, 4,096 unknown keys and 1,000 unknown values | Accepted |

The four narrowings and one extension are measured compatibility deltas. Formal disposition requires explicit owner approval. The existing aggregate 12,000,000-value limit was outside the supplied differential.

Swift committed the long control's rating as integer `9` and operationally exported the JSON token `9`. The unmodified 1,041-byte Swift writer output has SHA-256 `658142804962da39a7a5d1c27ccdea184f3f0b651540ce2a8ff2c6db933e8f77`. The immutable `CorpusProbe.java` invoked `BackupJsonCodec` and `BackupValidator` from the exact sealed corrected Android production classpath and returned `ACCEPTED` for those Swift-produced bytes. The local replay used Temurin 21.0.13.1 on macOS, with all classpath hashes matching the Windows corrected run. This receiving check covers the production reader and validator. Native Room evidence remains the archived route and clock runs. [Production reader log](../../conformance-runs/M1/final-verification/android-production-reader.log)

## Civil-date cutoff

The corrected Android native temporal run preserves `2026-06-03` and its exact movie viewing instant. With coherent export and receiving clocks of `2026-06-02T12:00:00Z` and local day `2026-06-02` in UTC, the date is beyond the local day and its UTC+14 midnight at `2026-06-02T10:00:00Z` is within both bounds. Validation and repeat replacement pass. With the original export clock of `2026-06-02T00:00:00Z`, the same date and watch instant are preserved in writer bytes, and the same receiving context rejects the earlier envelope. The two Android artifacts and the independent SQLite assertion are kept in the correction archive.

The Swift regression restored the coherent file to GRDB and exported the same committed snapshot using each sampled clock. The noon export is byte-identical to the corrected Android noon artifact, SHA-256 `1037ff6c3af03fe6fe020ceec3ff4fd6e664ab7be67fca935082f16f671be64f`. It restores into a second Swift database and retains epoch day 20607. The rolled-back clock produces bytes matching the original Android clock case, SHA-256 `6f6f97c804179631426dfd23546eef03cb2851e974a2f61ea98ea6339930443d`. Swift restore rejects those bytes as `VALIDATION/FUTURE_WATCHED_DATE` before mutation. The corrected Android production reader independently accepts the actual Swift noon export and rejects the actual rollback export as `VALIDATION`. The immutable comparator reports equal portable facts across the two envelopes.

The proposed lossless policy is to preflight the snapshot against the actual sampled export clock. If a retained movie or series watched date has a UTC+14 midnight after that instant, block publication with a typed diagnostic and report the earliest safe export instant. Preserve the committed civil dates and use the actual clock for every retry. A receiver whose own clock is behind the cutoff may still need to correct its clock. This is a proposal for the owner. The approved `BACKUP-002` contract and both writer artifacts are preserved. [Backup contract](../../ios-bootstrap-v2/backup/CONTRACT.md)

## Swift verification and audit readiness

The final iOS source snapshot is HEAD `8e021533384a845cccb96520cf6392b0917574dd` plus the new conformance test and five byte-verified test inputs. The 89 app, widget, test, fixture, project and configuration paths are captured by SHA-256. Manifest digest `064586e32d7e88250732199deecac1e3416d4d11174e67fc09be3eac4f3c15f0`. Production Swift sources and settings match HEAD. The workspace also held the pre-existing M1.5a documentation and handoff changes. [Source status](../../conformance-runs/M1/final-verification/swift-source-status.txt) · [Source hashes](../../conformance-runs/M1/final-verification/SWIFT_SOURCE_SHA256SUMS)

The iOS build host is x86_64 macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2 and iOS Simulator SDK 26.5. The native run uses iPhone 17, iOS 26.5 (23F77), UTC, en-US and injected clocks. The project keeps Swift 6, complete concurrency checking, explicit nonisolated default and minimum iOS 17.0. GRDB is pinned to 7.12.0, Git revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c`.

The main build and test commands use isolated build directories and SwiftPM's pinned checkout.

```sh
scratch=/private/tmp/bingee-m15-final
xcodebuild -project Bingee.xcodeproj -scheme Bingee -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$scratch/xcode-debug" \
  -clonedSourcePackagesDirPath "$scratch/xcode-packages" -disableAutomaticPackageResolution \
  -skipPackageUpdates CODE_SIGNING_ALLOWED=NO clean build
xcodebuild -project Bingee.xcodeproj -scheme Bingee -configuration Release \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$scratch/xcode-release" \
  -clonedSourcePackagesDirPath "$scratch/xcode-packages" -disableAutomaticPackageResolution \
  -skipPackageUpdates -jobs 4 CODE_SIGNING_ALLOWED=NO clean build
env TZ=UTC LC_ALL=en_US.UTF-8 TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR="$scratch/swift-output" \
  xcodebuild -project Bingee.xcodeproj -scheme Bingee -configuration Debug \
  -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -derivedDataPath "$scratch/xcode-debug" \
  -clonedSourcePackagesDirPath "$scratch/xcode-packages" -disableAutomaticPackageResolution \
  -skipPackageUpdates -parallel-testing-enabled NO -testLanguage en -testRegion US -jobs 4 \
  -only-testing:BingeeTests -resultBundlePath "$scratch/native.xcresult" test
python3 -B ios-bootstrap-v2/docs/run-reports/verify-package.py
python3 -B ios-bootstrap-v2/backup/fixtures/generate.py --boundary "$scratch/generated"
git diff --check
```

The first sandboxed Debug invocation stopped at SwiftPM manifest loading because Xcode could not write its module and diagnostics caches. CoreSimulator was also inaccessible in that attempt. The approved retry reached the simulator SDK and used the pinned GRDB checkout in a fresh scratch package directory.

The clean Debug and Release builds succeeded for the Bingee app and its widget target. Each build emitted one AppIntents metadata warning. Neither emitted a Swift compiler warning. The Debug test build emitted four pre-existing redundant `#require` macro warnings in `BackupConcurrencyAndLiveExportTests.swift`. The app-hosted test run also recorded the Simulator's `com.apple.uiintelligencesupport.agent` XPC message. [Build summaries](../../conformance-runs/M1/final-verification/xcode-build-summaries.log)

The full iPhone 17 `BingeeTests` run exited 0 with **88 declarations across 18 suites and 260 executions**. There were 181 executions across nine parameterized declarations, zero failures, zero skips and zero expected failures. The run covered the 46-case corpus, legacy and Option A persistence, the parser differential, both final returns, civil-date rollback, scalar-exact storage, fault injection, cancellation and concurrent readers, exports and restore generation fencing. `BingeeUITests` was outside the selected test target. The first sandboxed `xcresulttool` read failed to write its TestReport cache. Its approved retry produced the summary. [Simulator test log](../../conformance-runs/M1/final-verification/swift-ios-test.log) · [Xcode test summary](../../conformance-runs/M1/final-verification/swift-ios-test-summary.json)

The supplemental macOS native run passed four new declarations with five executions. Its isolated UserDefaults check passed. The host Keychain write returned `-50` for both profiles. The macOS test build emitted the same four pre-existing Swift warnings, along with SwiftPM cache-access and unhandled source-relative JSON fixture notices. The separate real-process recovery test observed an active owner, sent SIGKILL to the child with an uncommitted transaction, and reopened at generation 2 with all 19 non-coordination tables unchanged and integrity OK. [Focused Swift tests](../../conformance-runs/M1/final-verification/swift-host-focused-tests.log) · [Swift SQL and comparator log](../../conformance-runs/M1/final-verification/swift-host-comparisons.log) · [Interruption evidence](../../conformance-runs/M1/final-verification/interruption.log)

```sh
harness=conformance-runs/M1/ios-to-android/harness
bash "$harness/run-macos.sh" "$PWD" "$scratch/xcode-packages/checkouts/GRDB.swift" \
  "$scratch/host-build" "$scratch/host-output" --filter CorrectedAndroidReturnTests
python3 -B "$harness/verify-interruption.py" "$scratch/host-build"
python3 -B conformance-runs/M1/final-verification/verify-m15.py --swift-output "$scratch/host-output"
java21="$scratch/jdk/jdk-21.0.13.1+2/Contents/Home/bin/java"
"$java21" -Xmx1g -Duser.timezone=UTC -Duser.language=en -Duser.country=US \
  -cp "$scratch/android-jvm/*" ios-bootstrap-v2/backup/reference/harness/CorpusProbe.java \
  "$scratch/host-output/parser-differential/swift-canonical-long-integral-control.json" \
  "$scratch/host-output/civil-date"
```

Bootstrap verification matched 77 package SHA-256 entries and all eight Android reference checksums. The macOS checksum tool initially treated the immutable CR line endings as filename characters. Stripping CR from the checksum stream verified all eight without changing any input. The Python boundary generator and original-handoff verifier reproduced 22 semantic matches and both expected raw normalization diffs. The self-contained Swift corpus uses repository source paths. Query-plan and populated-database `R-06` gates retain their M1.2 evidence. [Bootstrap and fixtures](../../conformance-runs/M1/final-verification/bootstrap-and-fixtures.log) · [M1.2 measurements](M1_GRDB_PERSISTENCE.md)

The `CONF-A–D` operational comparator work is complete within the scopes in the matrix. The remaining `M1.11/M1.12` requirements, M1.5 and M1 stay open. The evidence package is ready for independent review. Formal M1.6 readiness awaits disposition of the Android legacy and stale-preview gaps, the parser profile and the civil cutoff, plus independent audit authorization. ARM64 Xcode 27.2, physical-device memory measurements and actual iOS 17/18 execution remain pending. The approved owner decision ledger and immutable bootstrap are preserved.
