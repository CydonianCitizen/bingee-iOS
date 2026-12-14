# M1.5a · Native Swift conformance and Android handoff

**Date** 2026-12-11. **Scope** iOS preparation for `M1.11` and `M1.12`. The Android handoff was generated and verified. `M1.11` cross-platform closure, `M1.12` and M1.5 remain open.

| Route | Status |
|---|---|
| CONF-A | **Pass, scoped to M1.** Approved M1.4 iOS simulator evidence plus current operational Swift/GRDB rechecks on macOS. |
| CONF-B | Two deterministic Swift-origin inputs verified. Android Room restore and independent receiving assertions pending. |
| CONF-C | Both production Swift intermediate exports verified. Android receiving, repeat replacement and final writer comparison pending. |
| CONF-D | Two independent Swift-origin inputs verified. Android receive/re-export and actual iOS return leg pending. |
| CONF-E | Local database-level matrix verified. Pinned Android Room execution, legacy durability and import-only behavior pending. |
| CONF-F | Local zero-mutation, rollback and interruption verified. Pinned Android Room rejection, rollback and stale-confirmation evidence pending. |

## Source and runtime

The checkout began clean on iOS HEAD `8e021533384a845cccb96520cf6392b0917574dd`. This replaces the earlier M1 reports' base-commit-plus-working-tree descriptions for this checkout. SHA-256 verified 186 source/reference paths, including the Xcode project, tests and SwiftPM lockfile. The manifest includes the handoff's test runner and independent expected facts. Thirteen M1.4 production and test file hashes reproduced, and 133 staged host source/input files matched the iOS checkout byte-for-byte. The source manifest, Git status, diff, untracked source inventory and exact commands are packaged. No commit or push occurred. [Source provenance](../../conformance-runs/M1/ios-to-android/SOURCE_PROVENANCE.md)

| Environment | Observed |
|---|---|
| Historical approved iOS M1.4 | iPhone 17, iOS 26.5 build 23F77, SQLite 3.51.0. 77 declarations, 248 executions, zero failures or skips. |
| Current native macOS execution | macOS 26.7.3 build 25G342, x86_64, Xcode 26.5 build 17F42, Swift 6.3.2 in Swift 6 mode, macOS SDK 26.5, SQLite 3.51.0. GRDB 7.12.0 revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c`. |
| Current iOS simulator attempts | iOS simulator SDK 26.5 build 23F73. Two Xcode attempts blocked by CoreSimulator and Xcode package-cache sandbox access. Zero current iOS simulator tests launched. |
| Deterministic context | Export `2026-06-02T00:00:00Z`, restore `2026-06-02T12:00:00Z`, UTC civil day `2026-06-02`. Process env `TZ=UTC`, `LC_ALL=en_US.UTF-8`. Foundation reported GMT, locale `en_001` and tzdata `2026f`; host wall clock used Pacific PST. |
| Pinned Android source | Android 1.3.1 build 12, `f204d8ec23f43b10d6500093676f83369b8bcaf2`, Room 9, writer v3, readers v1/v2/v3. The immutable reference provenance records the Android 17 API 37 original run. |

## CONF-A and CONF-C

M1.4 restored the two actual pinned Room exports over sentinels in the iOS simulator, queried committed facts and operationally re-exported both byte-identically. The current native macOS run used the same Swift services, pinned GRDB and fresh isolated databases with 16-table sentinels. Both restored successfully, reopened cleanly with identical inspected facts, and repeated replace from generation/revision 2/2 to 4/3. The memory and file writer results matched each original. The independent clean-db CONF-C inputs used the same production file publisher.

The direct row checks include qualified identities and aliases, distinct movie and series 1399 rows, off-library favorites/rating/movie progress and independent series completion, full timestamp pairs, civil watched days, Unicode scalar sequences, ordered genres, specials, partial season 31, explicitly empty season 12, all portable preferences and excluded technical/cache tables. M1 rebuild produced exactly the movie 1399 release and episode 311 airing. UserDefaults survived. The current host could not write to the isolated test Keychain namespace, which is recorded in both assertion reports. The approved M1.4 evidence supplies the iOS device-local coverage. History, statistics, Continue Watching, full calendar eligibility and notification conformance remain future projection gates. [M1.4 operational evidence](M1_ATOMIC_BACKUP_SERVICES.md) · [CONF-A evidence](../../conformance-runs/M1/ios-to-android/CONF-A/README.md)

## Genuine Swift-origin inputs

The test-only Swift harness created independent, file-backed GRDB databases via `AppDatabase` and `PortableStore`. The origin paths never use a backup reader. The minimal source committed only portable preferences. The full source committed portable metadata, aliases, independent personal facts and preferences, then edited two previously inserted ratings in a second transaction. Where M2 mutation use cases are absent, it uses existing transaction APIs with validated values. The test verifies persisted edits and rating timestamp endpoints. It supplies no M2 mutation parity claim.

The full profile covers overlapping movie, series, season and episode IDs, all portable fact classes, ordered canonical and legacy genres, distinct NFC/NFD scalars, specials, partial/complete/known-empty and unknown coverage, an empty episode title, a signed pre-epoch -1 ns instant, pre-epoch and negative-year civil dates, `Int64.max` external/genre IDs, `Int32.max` movie/episode runtimes and rating endpoints. Raw SQLite rows, metadata, all preferences, technical flags and the local sentinel-backed receiving outputs matched the independent facts. The source's absent declaration for season 5513 appears as wire count 0 with `isKnownEmpty=false` and remains unknown. M1 derived release events were independently checked after restore. The two artifacts repeated byte-identically in separate runs. Production `BackupExportService` generated all four backups. [Harness and expected facts](../../conformance-runs/M1/ios-to-android/README.md)

| Backup file under handoff | Bytes | SHA-256 |
|---|---:|---|
| `CONF-B/ios-origin-minimal-v3.json` | 605 | `c19ef5480e4d1fa651475c72b74999559420f7ec9897e6ff5ec94dd3fb89059e` |
| `CONF-B/ios-origin-full-v3.json` | 7,868 | `3669a17d593cf121e679f97238f52a610d699b12ba1b5c49bd3b5c89b2e715cf` |
| `CONF-C/conf-c-android-origin-minimal-after-ios.json` | 603 | `7cbe42d74fba7ba97ff3cfc74146b7c729edb65a1d7f9be242c8b176c5cb88c4` |
| `CONF-C/conf-c-android-origin-full-after-ios.json` | 5,506 | `212d5f4b469650637e2483ed615a0b3190443defc14b090929799379ad16e2c2` |

The CONF-C values are also the hashes of the corresponding immutable Android original inputs. Unmodified `compare.py` returned 22 matches. Two expected raw comparisons returned exit 1 and preserved the diffs for leading-zero IDs and unsupported artwork. Their separately defined canonical comparands matched. Exact UTC/offset equivalence, legacy preference default materialization, root/schema framing, and qualified alias selection followed the contract. The iOS-origin expected documents were wrapped for comparison only. Independent direct SQL inspection checked graph fields, exact dates and timestamps, scalar-level data, exclusion and derived facts. No unexpected portable fact loss was observed. [Comparator commands and output](../../conformance-runs/M1/ios-to-android/verification/comparisons.log)

## CONF-E and CONF-F

- **CONF-E** exercised 20 actual Swift restore cases. Sixteen exportable cases verified v1/v2 with and without extensions, typed and inferred untyped references, legacy defaults, equivalent offsets and accepted noncanonical and numeric/civil/Unicode boundaries. Four import-only cases verified exact acknowledgement, zero mutation before it, retention after reopen and dynamic export blocking for positive series runtime, metadata-only facts and legacy over-v3 episode/progress counts. The v1 workload committed 100,001 episodes and progress rows. The v2 workload committed 100,001 episodes. The historical 500,000-per-array cap remains subject to 50 MiB. No at-cap operational pass is claimed. Room defaults, data durability and the pinned Android treatment of the import-only inputs remain pending. [CONF-E evidence and instructions](../../conformance-runs/M1/ios-to-android/CONF-E/README.md)
- **CONF-F** exercised 21 production restore-preflight rejections against a sentinel DB, including malformed, oversize, invalid references, invalid numerics and two preflight divergences under D-02. Direct DB snapshots, generation, revision and device-local defaults stayed equal. The current GRDB regression checked stale/cancelled plans, immediate/deferred SQLite failures, staged rollback, failed exit cleanup, committed post-commit failure handling and device-local exclusion. A child process held a real lock and uncommitted replacement, then exited by SIGKILL. A second handle detected the active owner and reopened after interruption at generation 2 with all 19 non-coordination tables unchanged and integrity OK. Android's prior corpus is codec/validator evidence. The pinned Room rollback, stale confirmation and invalid-input zero-mutation evidence remain pending. [CONF-F evidence and instructions](../../conformance-runs/M1/ios-to-android/CONF-F/README.md)

## Defensive parser differential

All five emitted payloads matched the original M1.4 byte counts and SHA-256 values. Swift rejected depth, numeric-token length, key length, unknown-key count and unknown-value budget with their recorded diagnostics. All seven controls restored and exported operationally. The unknown-field vectors have the ordinary valid remainder. The global 12,000,000-value limit remains in force and has no separate original vector here. The pinned Android JVM probe must record results for all five and all controls. Any new compatibility narrowing requires owner disposition. D-02 and the defensive bounds were preserved. [Exact vector inventory](../../conformance-runs/M1/ios-to-android/parser-differential/vectors.json)

## Verification and next gate

The current native macOS regression ran 83 declarations in 17 suites, 254 executions including 179 parameterized cases. The initial result was 82 passing declarations and one failure because the standalone runner lacked the compiled string catalog. The focused EN/IT test passed after compiling the original catalog into the test-only runner bundle. There were zero unresolved executed test failures. An additional duplicate runner diagnostic was interrupted after verification and excluded from totals. Seven targeted conformance declarations passed, including repeated origin and parser verification. One macOS bootstrap test was filtered out because it opens the user's default database path. The current host could not run iOS UI tests or a Keychain write. M1.4 supplies the approved iOS simulator baseline. Bootstrap manifest 77/77 and Android reference checksums 8/8 verified. [Test and retry evidence](../../conformance-runs/M1/ios-to-android/verification/native-test-summary.json)

The pinned Android agent must execute the Room and codec paths in the receiver instructions, return independent committed facts and repeat writer bytes, and record divergences. iOS still needs the actual CONF-D return leg. ARM64 Xcode 27.2 and physical-device memory profiling remain pending. iOS 17 and 18 runtime verification remains pending. [Android handoff instructions](../../conformance-runs/M1/ios-to-android/harness/ANDROID.md)

- Directory `conformance-runs/M1/ios-to-android/` contains the manifest, payload checksums, route evidence, exact vectors, Swift harness, independent expected facts and verification logs. [Manifest](../../conformance-runs/M1/ios-to-android/MANIFEST.json) · [Payload checksums](../../conformance-runs/M1/ios-to-android/SHA256SUMS)
- ZIP `conformance-runs/M1/m1-conformance-ios-to-android.zip` is 1,024,873 bytes. SHA-256 `f6e9190e36727f0fd036dda3ecd26c772c527020562eb95bdbdb5d24a1715855`. Two isolated extraction checks verified all 101 payload files, manifest and checksums. [ZIP](../../conformance-runs/M1/m1-conformance-ios-to-android.zip) · [ZIP checksum](../../conformance-runs/M1/m1-conformance-ios-to-android.zip.sha256)
