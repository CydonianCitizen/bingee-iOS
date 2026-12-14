# M1.6 — Independent Foundation, Persistence and Interoperability Audit

**Verdict: PASS WITH NON-BLOCKING FINDINGS — explicit disposition required.**

Audit date: 2026-12-12. Auditor: independent audit agent. This report does not mark M1 complete; closure belongs to the owner.

## 1. Executive summary

- Zero P0 and zero P1 defects found. No credible personal-data loss path through the production restore/export services was reproduced.
- Seven confirmed non-blocking findings: five P2 (`M16-F01`–`M16-F05`) and two P3 (`M16-F06`, `M16-F07`). Each needs an owner disposition (fix before M1 closure, or traceable later fix).
- Independently verified: Swift 6 / complete concurrency / iOS 17.0 target in all targets and configurations; GRDB exactly 7.12.0 (`92a554cd…`); no SwiftData; no `@unchecked`, `nonisolated(unsafe)`, `@preconcurrency`; strict bounded parser; semantic validator; D-02 Option A retention; D-02.3 actual-clock export cutoff; single-transaction replace with rollback; CONF-A…CONF-F within approved M1 scope.
- Clean Debug and Release builds: 4/4 succeeded, 0 Swift warnings. Debug iPhone 17 suite: 92 declarations / 266 executions, 0 failures. Optimized Release iPad (A16) suite: 90 declarations / 264 executions, 0 failures. Fresh `SIGKILL` recovery and `verify-remediation.py` passed.
- Not verified on this host (explicit): ARM64 / Xcode 27.2 (D-01.5), iOS 17 and iOS 18 runtime execution, physical-device memory (Jetsam), live Android Room replay (no Java runtime), CONF-G/CONF-H, Room 10 release prerequisites (D-04.4).
- `M1.A5` is `PARTIALLY VERIFIED` only because D-01.5 final verification belongs on the owner's ARM64 / Xcode 27.2 host.
- `IMPLEMENTATION_PLAN.md` keeps M1 open and lists the pending items; it does not overstate executed evidence.

## 2. Audited source snapshot

- Git HEAD: `8e021533384a845cccb96520cf6392b0917574dd` (2026-12-11, "Complete M1.3-M1.4: backup codec and atomic restore/export services"), branch `main...origin/main`.
- Working tree is **dirty** (M1.5 uncommitted). Tracked modifications (11):
  `BackupDiagnostics.swift`, `BackupGraphValidator.swift`, `BackupPreviewPresentation.swift`, `CanonicalBackupV3Encoder.swift`, `Localizable.xcstrings`, `BackupWireAndGraphValidationTests.swift`, `ConfEConfFAndParserDifferentialTests.swift`, `IMPLEMENTATION_PLAN.md`, `conformance-runs/M1/ios-to-android/expected/ios-origin-full-facts.json`, `conformance-runs/M1/ios-to-android/harness/package.py`, `docs/adr/OWNER_DECISIONS.md`.
- Untracked source/test: `BingeeTests/Conformance/CorrectedAndroidReturnTests.swift`, five `BingeeTests/Conformance/Fixtures/M15/*.json` fixtures. Remaining untracked files are conformance-run artifacts (`conformance-runs/M1/**`, three sealed ZIPs + `.sha256`) and run reports (`M1_CONFORMANCE_IOS_PREPARATION.md`, `M1_CROSS_PLATFORM_CONFORMANCE.md`, `M1_FINAL_COMPATIBILITY_DISPOSITIONS.md`, others).
- A pre-audit SHA-256 of all 333 repository files was recorded outside the tree; the full list is kept in the audit scratch area (`scratch/provenance/FULL_REPO_MANIFEST.json`). All 89/89 entries of `final-remediation/SWIFT_SOURCE_SHA256SUMS` and 9/9 of `final-remediation/SHA256SUMS` match the working tree.
- Immutable bootstrap: `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` → `Verified 77 packaged files.`

### Toolchain

| Item | Value |
|---|---|
| Host | macOS 26.7.3 (25G342), x86_64, Darwin 25.6.0 |
| Xcode | 26.5 (17F42) — **not** 27.2 |
| Swift | Apple Swift 6.3.2 (swiftlang-6.3.2.1.108) |
| SDKs | iphoneos26.5, iphonesimulator26.5, macosx26.5 |
| Simulator runtime | iOS 26.5 (23F77) only; no iOS 17/18 runtime |
| SQLite | 3.51.0 |
| GRDB | 7.12.0, revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c` |
| Java | not installed |

### Android references

- Historical baseline: commit `f204d8ec23f43b10d6500093676f83369b8bcaf2` (1.3.1 build 12, Room 9, writer v3).
- Corrected Room 9 reference: `source/reference.patch` SHA-256 `e9aea17aece6fe4d8631ce62239068f9dbfdcdc2f948a952eb0b9d4d49579d0c`, 11 Kotlin paths (2 tests + 9 model/entity/UI blank-episode-title fallbacks); no wire-codec, Room DDL, or migration change.

### Conformance artifacts

| Artifact | Bytes | SHA-256 | Internal sums |
|---|---|---|---|
| `m1-conformance-ios-to-android.zip` | 1,024,873 | `f6e9190e36727f0fd036dda3ecd26c772c527020562eb95bdbdb5d24a1715855` | 102/102 |
| `m1-conformance-android-to-ios.zip` | 284,403 | `3e5e6f9cb0adf726d86c09f0a12102ab6f19f8ff7edddb7b5d06a05635f9fb23` | 189/189 |
| `m1-conformance-android-to-ios-corrected.zip` | 508,703 | `4ae3e336602ceaf9b08f961d01b854434280470db259c844c5d5c5e3eb2f5e76` | 167/167 |

### SHA-256 manifest (implementation, tests, configuration, lockfile, key documents)

| Path | Bytes | SHA-256 |
|---|---|---|
| `AGENTS.md` | 3242 | `5f5d831841bd7737e032462c0b0bbc1cf11982d92e4330739f052860a8eaec4e` |
| `ARCHITECTURE.md` | 4901 | `d1f46215c84b645b0d00b64aa2d49e9c9e1673e5c89896ccda941c7f69697e72` |
| `Bingee.xcodeproj/project.pbxproj` | 25185 | `c2f9113e60c9399f34f10c2392add12a1f04882d3b230f7a4cb52d920534c28d` |
| `Bingee.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` | 388 | `b95a4d950be69c6a0e947ef29b00446a96f44ae2f8fa32dc38bbcc3b28cec620` |
| `Bingee.xcodeproj/xcshareddata/xcschemes/Bingee.xcscheme` | 3837 | `2b7c394df85967f41445a0d3d1177f0ff03061989f476eb77614c12fc791a747` |
| `Bingee.xcodeproj/xcshareddata/xcschemes/BingeeWidgets.xcscheme` | 4130 | `30616789da0b2f8e588e20f111602d683c132f23ba8c0a23abd80559817bbb7d` |
| `Bingee/App/AppContainer.swift` | 723 | `1f3601fff02ebf2e519c7fab4e660dec872490cdb3532c1399b61834275dc241` |
| `Bingee/App/BingeeApp.swift` | 438 | `b10cf87d9a1388112a29944c35502aafc55e6c14fc820716f9bc6be2a26f0fc0` |
| `Bingee/App/RootTabView.swift` | 801 | `6a7f80923b47f199808ebe0dd081434a2552b986aa7f64563890ab77774c2412` |
| `Bingee/Core/Components/EmptyStateCardView.swift` | 328 | `68e2764ccdb281cb329ccf0a8f63a5e1a40257a249461106babb7f8f7fc4034f` |
| `Bingee/Core/Errors/BingeeError.swift` | 222 | `3f90ef0a5271ae5786cf803a931483525f8bd0000defc7ee5fed1590b1e8da3f` |
| `Bingee/Core/Localization/L10n.swift` | 1648 | `521d1437f95604b0b04b78fadfc7eaeefc22238582638448b300625b0859d967` |
| `Bingee/Core/Models/MediaItem.swift` | 2552 | `98d454e5b8f34c9c6e261e98421683934dcdd64281ed9b0a5bbdc1df185f4beb` |
| `Bingee/Data/Backup/BackupDiagnostics.swift` | 10912 | `ab866666931706d3b928e995cc9d38f191d6c241d4e2a6fff59b77ecb99ebab1` |
| `Bingee/Data/Backup/BackupExportService.swift` | 11713 | `170c2576bce5d7ef70419a9f6568a6b90b04be236d99a5ae3c5777bc38d1b42c` |
| `Bingee/Data/Backup/BackupGraphValidator.swift` | 59280 | `e1935b0462582042004e91ae4e0ae659d07c3bf3b75c02de1e89ce869b5242b6` |
| `Bingee/Data/Backup/BackupInputReader.swift` | 11431 | `14241dc0156e5ee8e05c4aeaa98044014dfbf69ca70c12d3b207322891855d12` |
| `Bingee/Data/Backup/BackupLimits.swift` | 3138 | `9c35392bf0ef60d13ce488291bf77ec892bb0d8cdbc5769c200004e30b3d7f9c` |
| `Bingee/Data/Backup/BackupOperationalModels.swift` | 13263 | `b7f8d93dbb0c67ba5510ef1da0a33cbb8815ab1d91cf69b4153e130455721cf2` |
| `Bingee/Data/Backup/BackupPreviewPresentation.swift` | 8981 | `4c4a3d398ccf917b0fcf30bdb1cbe2667b5413bf4d4239c3b29fd88a869d1b5c` |
| `Bingee/Data/Backup/BackupRestoreService.swift` | 23552 | `992bd3f6bb542973c8ef901b13c6f68662f3bce481be67a92fa5b13b3e31b1e7` |
| `Bingee/Data/Backup/BackupWireDecoder.swift` | 61420 | `666cb5def6a1344482d5172f551a84faef87c05c10082fa3d237eaf6c7d10df3` |
| `Bingee/Data/Backup/CanonicalBackupV3Encoder.swift` | 34128 | `6c04163249931c933749c7758001e11034ac0ac27e8804ce0158408e2ffdb703` |
| `Bingee/Data/Backup/ExactJSONInteger.swift` | 8610 | `347b3f1e8c828f608d5888285ae81d0719ec0fb297257f665e876eb871caf52e` |
| `Bingee/Data/Backup/StrictJSONReader.swift` | 50172 | `a823b4bb00125949ea64a5541f95bbe0144ef1a845f8015995aaacfebc273956` |
| `Bingee/Data/Backup/TMDBArtworkPolicy.swift` | 4662 | `d6cb3084e521b8080183435ce40e92023767bdf99fb6594881222fc2af4b0af3` |
| `Bingee/Data/Backup/ValidatedBackupSnapshot.swift` | 6638 | `3e9c4b570e859c09dbcd457f9f73f5d1f61348d7b58205dd8029323b83c7b01f` |
| `Bingee/Data/Persistence/AppDatabase.swift` | 21983 | `a77474d521477e55d2ef14b777846e35274baa8452343e632ea70f6764750eb5` |
| `Bingee/Data/Persistence/GRDBLibraryRepository.swift` | 6109 | `b31b0140654f1b55f18fe8f8c9805b55574264fae3d14038e82220d328e81c56` |
| `Bingee/Data/Persistence/PortablePersonalRecords.swift` | 7928 | `741edfc20597c4ef3d264f4c35406128a4a906958a9359d1ed707258947f57a8` |
| `Bingee/Data/Persistence/PortableSchema.swift` | 13873 | `28535e85ae0f490d8935f47cd91d1fdcf7d75497d58505a483b32e8e37ca93f0` |
| `Bingee/Data/Persistence/PortableStore.swift` | 25064 | `bd143298245e49ee9cd9d64a7ec426b037eb3e7e43e21c8dd7f8a5ad1eac996c` |
| `Bingee/Data/Persistence/PortableStoreSnapshotIO.swift` | 31142 | `c253949a8d156926876b4f4d22e8b1f9012437363d0f6d1e62c3fb3574fb93fc` |
| `Bingee/Data/Security/KeychainTokenStore.swift` | 3056 | `0d7ede2fa802bfbb53f876dfa1342c9bae23064ae2f44337754b494c469bdd43` |
| `Bingee/Data/Settings/AppSettingsStore.swift` | 657 | `e4e1697177d84bcd9917c72982185e4f7beac4449b69096aab1baa3da8592ec9` |
| `Bingee/Data/TMDB/TMDBClient.swift` | 2206 | `3e79123cb124e3a5ead97ad1ebd57d6043c4e7f22bb1c63380edab6a804c3c70` |
| `Bingee/Domain/Repositories/CredentialRepository.swift` | 233 | `f39e4312457478fa1721d58e29aa2520f3e101330d67b247e1b38459705c7d4c` |
| `Bingee/Domain/Repositories/LibraryRepository.swift` | 270 | `0531ad49bfcdbfa354c937995fef138635a7aafb61f361fc31cbcabae6aeaa39` |
| `Bingee/Domain/Values/CivilDate.swift` | 5703 | `9ee9e83705ffe4e079b84cc87d39ee8b0c807383c2e21b1acf69b952c36e6774` |
| `Bingee/Domain/Values/ExactText.swift` | 1246 | `2a6ce6618e0cd66cbf654c4c3349b13a8728a959b7042a1889521ecd84f475f7` |
| `Bingee/Domain/Values/MediaIdentity.swift` | 5000 | `78eddc2967d08a0f4876a8376b7054c34d8548f97c810518258c1c90f716a18e` |
| `Bingee/Domain/Values/PersonalFacts.swift` | 3086 | `6d1fa0aaa89d6667d2626b694d855bc0ac83399aafac94e1151f2e24863f89b2` |
| `Bingee/Domain/Values/PortableInstant.swift` | 5190 | `fa78d1211b3e307323e4cc981425d824d9f86f0165e5befb12b390ffb1ebb29d` |
| `Bingee/Domain/Values/PortablePreferences.swift` | 2738 | `eb1a0984bf96e15886fe1d32b4ccdacf057780a6e46c3a18a38526022cd677e8` |
| `Bingee/Features/Details/MediaDetailView.swift` | 596 | `cb1620e3670363266415a9a42ab62929476dda509350a8d84ae0e36dfda897bd` |
| `Bingee/Features/Home/HomeView.swift` | 1525 | `bbb62302eb63b0554f0736827f289f31d92789d21bdb1709a8fd0bf00746080c` |
| `Bingee/Features/Onboarding/OnboardingView.swift` | 1153 | `cd50f89d2b31a52692e153bc8a1f31c16fb627bd7828bce3c245a2ccecfdbbb9` |
| `Bingee/Features/Search/SearchView.swift` | 472 | `6faacc5439552f4960e01f5cd203ff23a698a759917a903f15bc2356c342d6eb` |
| `Bingee/Features/Settings/SettingsView.swift` | 625 | `fb6f1e96692fbd1b08ab46712c0e44177c059c4168b35dc66be0e578ffebd175` |
| `Bingee/Features/YourBingee/YourBingeeView.swift` | 952 | `afd5116602926aed6efa04a9e5c410b4f36edee38c37d440cfc307d8fd699efd` |
| `Bingee/Resources/Localizable.xcstrings` | 33159 | `9887e69824d31a988742e8b62e0bc9f70dcfa263bbbb1607e9f15f5aa1d6b68b` |
| `BingeeTests/Backup/BackupConcurrencyAndLiveExportTests.swift` | 21721 | `06c9833b915f79f5370f33d648a86295ccec3381e8b937de98980b333850ced1` |
| `BingeeTests/Backup/BackupCorpusAndBoundaryTests.swift` | 26242 | `5f11d79e1bdafad9f0efde1cb7ed19ad47338c2de03fc267995dd67f15c5b7db` |
| `BingeeTests/Backup/BackupExportAndEligibilityTests.swift` | 23944 | `41550712689e71543d9b7460a73f5cac84cabf61dd054b2f7221f1b48e18f5db` |
| `BingeeTests/Backup/BackupFaultInjectionAndRecoveryTests.swift` | 32303 | `7bc5c9f6699961cf4287255149b441739fee3fb228948ed625c970f35efa864e` |
| `BingeeTests/Backup/BackupOperationalFixturesAndDifferentialTests.swift` | 42865 | `f58ac1fa34d762db05a1627a9adb1cfb004e4ab24fefb7daac400ab2e307cb3d` |
| `BingeeTests/Backup/BackupOperationalRestoreTests.swift` | 38919 | `fc03d81039d5189811cd45d4486d59c45bfd209290cfa27c1160aa7a9b8497f9` |
| `BingeeTests/Backup/BackupWireAndGraphValidationTests.swift` | 34477 | `1bbd089e84b3a404f989871abcd59b85ec18c58f8512b057b97b609af9c5bb68` |
| `BingeeTests/Backup/StrictJSONAndNumericTests.swift` | 27462 | `c92eb647ee01ff924ce7430152aab7cba1f0297dd0556cc73e5117d85a72182c` |
| `BingeeTests/BingeeTests.swift` | 9109 | `e693c05bbb45d8c26242fb1a85cb386ec84a98be9ee670a0663a21ac7174c420` |
| `BingeeTests/Conformance/ConfAAndConfCConformanceTests.swift` | 34877 | `3e747918c2945012d7f9083675de0b05de22804c72a81b1202cdadd0bd1be2be` |
| `BingeeTests/Conformance/ConfEConfFAndParserDifferentialTests.swift` | 48881 | `2be2edae85fbee020bba705cf4fc8e1016add23a1feccb8fc3d2f3d4f5f0c154` |
| `BingeeTests/Conformance/ConformanceHarnessSupport.swift` | 18863 | `ddf7cd9502746b1d17a9c2e0bd022eb95b1b378c33555ecd1a746919530e9c7f` |
| `BingeeTests/Conformance/CorrectedAndroidReturnTests.swift` | 21624 | `4f2f912b53acca5bb7e31b4584cfcc45510cd022fe9a1272b54cd9bf6c18c100` |
| `BingeeTests/Conformance/IOSOriginExportHarnessTests.swift` | 43274 | `1b3c300f388f06ea0dc800ef234e4e9de75feb09353249189e5d70bdcfdf8a91` |
| `BingeeTests/Domain/PortableDomainTests.swift` | 12328 | `fba6f66641b7fb5c406476f2fde8f403e3bfc3e40d256e332e6363f522501c42` |
| `BingeeTests/Domain/PortableTimeTests.swift` | 10216 | `7e6ac9c2b5a907f6484e008ba29a31f50a0d4f249e9d33c9a78e9b348b988961` |
| `BingeeTests/Fixtures/InMemoryLibraryRepository.swift` | 778 | `21a33fb8b1a4c04ce942ada072ff0b77d62687886b51cedbf1630b3d1f9ef0a7` |
| `BingeeTests/Persistence/PersistenceTests.swift` | 15685 | `45c1d289124f3beaca379e3f71641e16dc0ffa99c944fe54a348d8f19af1d739` |
| `BingeeTests/Persistence/PersistenceTransactionTests.swift` | 15967 | `26fdff81e0877964c61df8a7927675de11c728f1fbb7e2ea8e52a8d8a2ff911d` |
| `BingeeTests/Persistence/PortableRecordTests.swift` | 26452 | `47892e907d72682fffeadd29c52cf1bb10164cdbee7630a6527d8537fdf7fde1` |
| `BingeeUITests/BingeeUITests.swift` | 2159 | `cd3547131b2ab563974858e55048e5748112953dac6900d1f7607d1b10e9cd06` |
| `BingeeWidgets/BingeeWidgetsBundle.swift` | 151 | `cba2d9f643f79c03a1ed50597e0fad66430bf6ff2951623b2a8e4800d5fe5062` |
| `BingeeWidgets/ContinueWatchingWidget.swift` | 2143 | `89d9862a969f98a1e7544727ce145d08d5121a591ef3389e869588171f97d88d` |
| `Config/Base.xcconfig` | 544 | `e8aa57fe3c8faf847ed26924719d82f94aef79b2775f16805eb0a1149dca5b92` |
| `Config/Bingee.entitlements` | 299 | `7aab20bc854ec18eff830fe28aa7e6379b0eec9936c3d1cb28a84646d0dc6370` |
| `Config/BingeeWidgets-Info.plist` | 318 | `567714e28ae489b0ac30b44b10e76d6a347bc7547f80811535e4fec28f2ad9cf` |
| `Config/BingeeWidgets.entitlements` | 299 | `7aab20bc854ec18eff830fe28aa7e6379b0eec9936c3d1cb28a84646d0dc6370` |
| `Config/Debug.xcconfig` | 169 | `ec8bf1d6cb716381eff3b9f078aa7fd082490966142a869063e239615ec4b07a` |
| `Config/Release.xcconfig` | 142 | `3d2fb93a578e61864b9766532208ea1e87384f14c0796140939dc7e5eedc69bd` |
| `IMPLEMENTATION_PLAN.md` | 41244 | `f6ba6e156f3b2966770b50a47a5581eac5f4a99685c0f4d9a37e4c5b14c7bfd1` |
| `docs/adr/OWNER_DECISIONS.md` | 14643 | `1337d000dbe202d813973a6ff39204e4db7c4d404fa74cbc2027f5389f4cde52` |
| `ios-bootstrap-v2/MANIFEST.json` | 27240 | `eefeb4fba2a66c4474c9197f070d6745911598cbcad1c816980b689c60086c67` |
| `conformance-runs/M1/final-remediation/SWIFT_SOURCE_SHA256SUMS` | 10152 | `f4ec09581da22a231ad1be673ae0338ab67702b38857667c2b7a2ef8ddc419d0` |

The full 333-file manifest is kept in the out-of-tree audit scratch area. Remaining small rows (e.g. `M0_REPORT.md`, `Package.resolved`, reference JSON files) are in the same manifest.

## 3. Methodology

Risk-driven trace from public service interfaces (`BackupRestoreService`, `BackupExportService`, `AppDatabase`, `PortableStore`, `BackupCodec`) through validation, persistence, and serialization. All production sources and all 21 test files (~20,130 lines) were read. Evidence is out-of-tree:

- `scratch/m16_audit/adversarial_sql_probe.py`: direct SQL probes (UPDATE/DELETE bypasses, deferred FKs, NULL semantics, `EXPLAIN QUERY PLAN`, cascade timing) against the production schema extracted from `PortableSchema.swift`.
- `scratch/m16_audit/M16AdversarialAuditTests.swift`: Swift Testing harness compiled in an isolated package against unmodified `Bingee/` sources and pinned GRDB. 6/6 passed in 0.280 s.
- Existing repo scripts re-executed: `verify-m1-persistence.py`, `verify-interruption.py`, `verify-remediation.py`, `compare.py`, `verify-package.py`.
- Clean builds into isolated `-derivedDataPath`; native test suites on iPhone 17 (Debug) and iPad (A16) (Release).

Production code, tests, fixtures, ADRs, bootstrap and plan were not modified.

## 4. Architecture assessment

| Area | Assessment |
|---|---|
| Build config | All four targets × Debug/Release resolve `SWIFT_VERSION=6.0`, `SWIFT_STRICT_CONCURRENCY=complete`, `SWIFT_DEFAULT_ACTOR_ISOLATION=nonisolated`, `IPHONEOS_DEPLOYMENT_TARGET=17.0`, `TARGETED_DEVICE_FAMILY=1,2`, bundle ID `com.cydoniancitizen.bingee*`. VERIFIED. |
| Dependencies | GRDB exactly 7.12.0, resolved rev `92a554cd…`. No SwiftData symbols. 0 hits for `@unchecked`, `nonisolated(unsafe)`, `@preconcurrency`. |
| Layering | Domain values / persistence records / wire DTOs / presentation separated. One concrete defect: duplicate eligibility evaluators (F02). |
| Domain values | `PortableInstant` (negative epochs, nanosecond, Java endpoints, ±18h offsets, leap-second and `24:00:00` handling), `CivilDate` (extended years, `-0044-03-15`), `ExactText` (NUL, NFC≠NFD, supplementary scalars) probed; round-trip through restore → SQLite → export → restore preserves exact scalars. Int64 boundaries rejected/preserved correctly. VERIFIED. |
| Schema | STRICT tables, CHECK/UNIQUE/composite FK, deferred FK, kind immutability, parent/position integrity, independent retention, abandonment cascade: 47 repo-rejected mutations plus 11 additional audit rejections confirmed. Membership deletion preserves favorites/ratings/completion/episode viewing and cascades abandonment only. Gaps: F03, F04. |
| Parser/decoder | Strict UTF-8, full-document consumption, duplicate decoded members, surrogate validation, exact integer conversion, `maxTotalJSONValues` boundary (10 accepted, 11 rejected with `tokenComplexityExceeded`), resource failures distinguishable from malformed JSON. VERIFIED. |
| Semantic validator | Alias-resolved duplicates, ambiguous legacy refs, parents/positions, limits, civil-date cutoff, D-02 import-only diagnostics verified against corpus and differential tests. |
| Writer/eligibility | Live `BackupExportService` path: one snapshot, actual `exportedAt`, single clock sample, UTC+14 cutoff (equality accepted, one ns earlier rejected), byte limit via counting sink, deterministic output, destination preserved when blocked, dynamic recovery after clock fix. VERIFIED. Superseded API remains (F02); codec-level edges (F06). |
| Restore | Immutable plan, no DB write before confirmation, no file re-read, stale/consumed plan rejection, single transaction, full 16-table replacement, rollback comparison, committed state never reported as rolled back. VERIFIED, with F01 recovery gap. |
| Concurrency | `RestoreAdmission`, `WriteFence`, persistent generation/revision, `O_EXLOCK` ownership, `Int64.max` exhaustion (`generationExhausted`) verified. Cross-handle `SQLITE_BUSY` fails immediately and safely (no corruption). Real `SIGKILL` recovery passes at cold reopen. Host-process kill ≠ full iOS app termination. |
| Test quality | See F05, F07. |

## 5. Findings (ordered by severity)

None blocks M1 closure under the active plan. All are confirmed by executed evidence.

### M16-F01 — P2 — Live `AppDatabase` stays wedged after an abandoned odd restore generation

1. **ID:** M16-F01.
2. **Severity:** P2.
3. **Confidence:** High; confirmed by `M16AdversarialAuditTests.liveAppDatabaseHandleWedgesPermanentlyAfterFailedExitCleanupOrCrashedPeer` (passes, asserting the wedge).
4. **Where:** `Bingee/Data/Persistence/AppDatabase.swift` (init recovery ~75–79; `recoverAbandonedRestoreIfNeeded` ~160; `captureFence`/`write` ~135–145, 324–333, 382–389); `Bingee/Data/Backup/BackupRestoreService.swift` ~406–415.
5. **Root cause:** `recoverAbandonedRestoreState` only runs in `AppDatabase.init`. `recoverAbandonedRestoreIfNeeded()` has no production caller.
6. **Reproduction:** (a) inject faults at `.duringPortableCleanup` and `.duringExitCleanup` so `applyRestore` throws `.transactionRolledBackExitCleanupFailed`; or (b) open a second handle, set `restore_state.generation = 1` via raw connection (peer crash). On the already-open handle, call `prepareImport`, `write`, `captureFence`.
7. **Expected:** lock is free and no restore is active, so the handle self-recovers (generation advances to even). **Actual:** `restoreAlreadyInProgress` / `PersistenceError.restoreActive` forever; only explicit manual recovery (→ generation 2) or relaunch unblocks.
8. **Impact:** No data corruption; the app cannot write/restore/export until relaunch. M2+ UI would show a persistent failure.
9. **Refs:** Section 11 of M1.6 scope; D-04 recovery requirements; R-09-class restore atomicity.
10. **Remediation:** when a fence/write/restore sees an odd generation with `!restores.isActive`, call the existing recovery (non-blocking `O_EXLOCK` acquire, then generation +1) once, then retry.
11. **Tests:** same-handle post-cleanup-failure recovery; peer-crash with open handle; recovery refused while the lock is held by a live peer.
12. **Blocks M1:** No. Owner disposition required.

### M16-F02 — P2 — Superseded export-eligibility API disagrees with live export

1. M16-F02. 2. P2. 3. Confirmed (`legacyExportEligibilityInputsDisagreesWithLiveExporterInThreeConcreteWays`).
4. `Bingee/Data/Persistence/PortableStore.swift` ~54–58, 349–421 (`ExportEligibilityInputs`, `exportEligibilityInputs`); `Bingee/Data/Backup/CanonicalBackupV3Encoder.swift` ~85–109 (`BackupExportEligibilityEvaluator.evaluate(inputs:)`).
5. **Cause:** An early evaluator remained after `BackupExportService.evaluateExportEligibility()` became the real path.
6. **Repro:** insert 1 tracked movie + 1 disposable cached movie (`retention: nil`, no facts): `inputs.recordCounts.media == 2` vs live export `counts.media == 1`; clock before the UTC+14 cutoff: `evaluate(inputs:)` says exportable, live service blocks `.watchedDateCutoff`; tiny `maxEncodedBytes`: legacy says exportable.
7. **Expected:** one verdict. **Actual:** three disagreements (counts disposable cache; no clock cutoff; no byte measurement).
8. **Impact:** Latent. M1 export is unaffected. A future UI caller of the wrong API could falsely block at exactly the record cap or falsely allow an export that then fails.
9. D-02, D-02.3, M1.A3.
10. Delete `evaluate(inputs:)` and `exportEligibilityInputs` (or confine to tests); keep `BackupExportService.evaluateExportEligibility()` as the single source.
11. Tests asserting the sole public evaluator; a cap-boundary test with a disposable cache row.
12. Blocks: No.

### M16-F03 — P2 — Quadratic cascade scan on `release_events`

1. M16-F03. 2. P2. 3. Confirmed (`adversarial_sql_probe.py`, `EXPLAIN QUERY PLAN`: `SCAN release_events`).
4. `Bingee/Data/Persistence/PortableSchema.swift` ~192–212; `PortableStore.swift` ~425–443 (`pruneDisposableCacheMedia`).
5. **Cause:** `release_events` has only partial unique indexes (`WHERE event_type = …`). SQLite cannot use them for the unconditional `ON DELETE CASCADE` FK lookup on `media_id`/`season_id`/`episode_id`.
6. **Repro:** 20,000 episodes + 20,000 release events; `DELETE FROM episodes WHERE season_id=40 AND position<=2000`.
7. **Expected:** roughly linear deletion. **Actual:** 3,201.8 ms for 2,000 deletes (O(D×R)).
8. **Impact:** Full replace is unaffected (children deleted first). Cache pruning and M2/M4/M6 partial refreshes/deletes will stall on large libraries; MainActor risk if called there.
9. R-06.
10. Add plain leading-column indexes on `release_events(media_id)`, `(season_id)`, `(episode_id)` in a migration (re-measure R-06 size), or delete matching events first.
11. Query-plan assertion (`SEARCH`, not `SCAN`) and a timing-insensitive plan test.
12. Blocks: No (no M1 operation triggers it at scale); must be fixed before M2/M4 partial deletes.

### M16-F04 — P2 — Persistence write/trigger asymmetries

1. M16-F04. 2. P2. 3. Confirmed (Swift harness test 4 and SQL probe bypasses A–C).
4. `PortableStore.swift` ~122–164 (`insertMedia`); `PortableSchema.swift` ~26–34, 167–191; `BackupGraphValidator.swift` ~1093–1102.
5. **Cause:** (a) `insertMedia` accepts a SERIES with `runtime != nil` and `retention: nil`; (b) no trigger on `UPDATE OF runtime_minutes` guards or clears `retained_media(POSITIVE_SERIES_RUNTIME)`; (c) no ownership trigger on `media_aliases` UPDATE/DELETE.
6. **Repro:** (a) insert cached SERIES with runtime 45, no retention: `evaluateExportEligibility()` returns two blockers (`metadataOnlyMedia`, `positiveSeriesRuntime`) and all user exports are blocked. (b) With retention row present, `UPDATE media SET runtime_minutes = NULL` succeeds; `pruneDisposableCacheMedia` returns 0. (c) `DELETE FROM media_aliases WHERE media_id=3` leaves an alias-less media row, and `extractPortableGraph` throws `invalidRecord`.
7. **Expected:** invalid states unrepresentable. **Actual:** reachable with legitimate-looking APIs/SQL. `BackupRestoreService` never produces them.
8. **Impact:** Latent for M4 (TMDB `episode_run_time` mapping) and any M2/M3 mutation code: a single cached series could block all exports (not data loss).
9. D-02 Option A; R-06 invariants.
10. Reject SERIES runtime without `.positiveSeriesRuntime` retention in `insertMedia`; add a guard trigger on runtime clearing and `BEFORE UPDATE/DELETE` triggers on `media_aliases` when mutation code lands.
11. Negative tests for each of the three paths, plus extraction of every state reachable through `PortableStore` mutation APIs.
12. Blocks: No; must be dispositioned before M2/M3 mutation APIs land.

### M16-F05 — P2 — Test isolation and assertion gaps

1. M16-F05. 2. P2. 3. Confirmed from source and run logs.
4. `Bingee.xcodeproj/project.pbxproj` ~570, 581 (`TEST_HOST`); `BingeeApp.swift:5`; `BingeeTests/BingeeTests.swift` ~98, 193, 199; `BingeeUITests/BingeeUITests.swift` ~13–21, 55–61; `BackupOperationalRestoreTests.swift` ~192–231, 256–262; `ConfEConfFAndParserDifferentialTests.swift:617`; `PersistenceTransactionTests.swift` ~104–108, 138–141, 253; `BackupConcurrencyAndLiveExportTests.swift` ~22, 31, 48, 76, 227–233, 274–280.
5. **Cause/impact:** (a) unit tests launch the host app which opens the real simulator `bingee.sqlite` and `UserDefaults.standard`; UI tests mutate persistent defaults without a reset launch argument or locale pin (observed: `testAppLaunchesAndEntersOfflineShell` waited 3.0 s for `onboarding.continue_offline`); (b) Keychain tests swallow `saveToken` errors and skip the read check (the remediation script separately enforces `keychainStatus == "verified"`); (c) `runExportableDatabaseCase` asserts nothing in-process when `BINGEE_CONFORMANCE_OUT_DIR` is unset; (d) queued-writer tests release the gate right after spawning the `Task`, without proving the writer reached the queue; (e) `maxTotalJSONValues` and six of eight `BackupPreviewPresenter` blocker descriptions were untested in `BingeeTests`; (f) temp-directory cleanup removes files while pools remain open (`vnode unlinked while in use`), and four redundant `#require` warnings exist.
6. **Repro:** inspect the cited lines; see Debug log.
7. **Expected:** hermetic tests with deterministic synchronization. **Actual:** shared global state and non-failing paths.
8. **Impact:** Possible false confidence and flakiness; no production defect.
9. M1.A5, test-quality criteria.
10. Launch tests with an in-memory/unique store and a defaults suite; assert in-process; barrier on writer arrival; close pools before cleanup; add the missing boundary tests.
11. As listed in item 10 (the harness `M16AdversarialAuditTests` covers (e) already).
12. Blocks: No.

### M16-F06 — P3 — Codec-level D-02.3 edges

1. M16-F06. 2. P3. 3. Confirmed (`historicalWatchedDateSnapshotClaimsExportableYetDirectCodecEncodeBlocks`, presenter probe).
4. `BackupGraphValidator.swift` ~13–17, 781–790; `CanonicalBackupV3Encoder.swift` ~55–77, 156–177, 698–785; `BackupPreviewPresentation.swift` ~36–58.
5. **Cause/impact:** `BackupCodec.exportCanonicalV3(snapshot)` defaults `exportedAt` to the source snapshot's date and blocks a historical snapshot whose own `exportEligibility.isExportable == true`; byte measurement is skipped while the clock cutoff blocks (the byte-limit blocker appears only after the clock is fixed); `importBackup` measures preview eligibility with the hardcoded 52,428,800 limit rather than a custom `maxBytes`; the presenter omits text for three parse-only normalization counters.
6. Repro: the cited tests.
7. Expected: preview and encode agree and disclose all blockers. Actual: as above. Operational services are correct.
8. Impact: diagnostics only.
9. D-02.3.
10. Make the default `exportedAt` explicit at the call site or require it; report both blockers; forward limits; add three descriptions.
11. Direct-codec cutoff test; combined-blocker test; presenter coverage.
12. Blocks: No.

### M16-F07 — P3 — Test-only seams ship in Release; busy-timeout note for M7

1. M16-F07. 2. P3. 3. Confirmed by static review and the busy-contention test.
4. `AppDatabase.swift` ~31–45, 147–165, 208, 397–457, 538–578; `BackupOperationalModels.swift` ~310–354; `BackupRestoreService.swift` ~14, 33–47, 172–179, 297–380; `BackupExportService.swift` ~13, 28–38, 202–204; `StrictJSONReader.swift` ~5–17, 166–183, 578–710; `BackupInputReader.swift` ~10–25.
5. **Cause:** no `#if DEBUG` anywhere; fault injectors (nil in production initializers), `parseDocument`, `MemoryBackupByteSource`, etc. compile into Release. GRDB default 0 ms busy timeout makes cross-handle writes fail immediately with `SQLITE_BUSY` (verified, safe failure).
6. Repro: grep for `#if DEBUG` (0 hits); cross-handle write test.
7. Expected: test seams isolated; busy policy chosen deliberately. Actual: seams present but inert.
8. Impact: small attack-surface/maintenance cost; M7 App Group sharing needs a busy policy and `0xdead10cc` avoidance.
9. M1.A1, D-01; M7 planning.
10. Restrict seams to test builds where practical; record the busy/lock policy before M7.
11. Release-build symbol check; multi-handle contention test with the chosen policy.
12. Blocks: No.

## 6. Reproduction evidence

- `python3 docs/run-reports/verify-m1-persistence.py` → exit 0 (47 rejected mutations, WAL isolation, R-06 sizes: 36k episodes 4.67 MiB, 120k episodes 17.12 MiB; omitting redundant prefix indexes saved 409,600 B / 1,413,120 B).
- `adversarial_sql_probe.py` → exit 0: 11 additional UPDATE/deferred-FK rejections, membership-delete preservation, bypasses A (runtime clear), B (alias delete), C (alias reparent), cascade scan 3,201.8 ms.
- `M16AdversarialAuditTests` → 6/6 passed in 0.280 s (wedge, eligibility disagreement, codec contradiction, series-runtime poisoning, `SQLITE_BUSY`, domain/parser/Unicode/overflow/presenter battery).
- `verify-interruption.py` → PASS: `childExit -9`, 19 non-coordination tables unchanged row for row, recovered generation 2, `integrity_check` ok.

## 7. Native build and test results

| Run | Result |
|---|---|
| Clean builds Bingee, BingeeWidgets × Debug, Release (iOS Simulator, signing off) | 4/4 BUILD SUCCEEDED, 0 Swift warnings |
| Debug, iPhone 17 (iOS 26.5), BingeeTests + BingeeUITests | TEST SUCCEEDED; 92 declarations / 266 executions; 0 failed, 0 skipped |
| Release (`-O`, WMO, testability), iPad (A16), BingeeTests | TEST SUCCEEDED; 90 declarations / 264 executions; 0 failed, 0 skipped; 4 redundant `#require` warnings |
| `verify-remediation.py` + `compare.py` (Debug and Release) | PASS: byte-identical CONF-A–D, 20 CONF-E cases, 21 CONF-F zero-mutation cases, D-02.3 coherent-clock retry, canonical long-integral control |
| `verify-package.py` | 77 packaged files verified |

### Performance (x86_64 simulator; `phys_footprint` is not physical-device Jetsam evidence)

| Case (Release iPad) | Key timings | `phys_footprint` |
|---|---|---|
| v3, 100k episodes + 100k progress (22.6 MB in / 29.5 MB out) | decode 1,585 ms, validate 1,821 ms, restore tx 3,275 ms, export 1,331 ms | 54 MiB |
| legacy v2 120k | decode 750 ms, validate 790 ms, restore tx 3,498 ms | 60 MiB |
| near-50-MiB v3 (47.9 MB in / 48.5 MB out) | acquire 114 ms, decode 196 ms, restore tx 1,617 ms, export 508 ms; DB 47.7 MiB, WAL 48.4 MiB | 79 MiB |

Debug equivalents were slower (e.g. near-50-MiB export 11.7 s) with `phys_footprint` 54/60/86 MiB. No quadratic behavior was found in parser, validator, or restore; the only quadratic path is F03. The simulator process also reported RSS 204–206 MiB and `ru_maxrss` up to 453 MiB, which is not a device measure. Limits were not altered.

## 8. M1.01–M1.12 verification matrix

All rows are VERIFIED within the approved M1 scope on this host, with the stated caveats; evidence is the source review, the 92/90-declaration suites, and the conformance artifacts.

| Task | Status | Evidence / caveat |
|---|---|---|
| M1.01 Project/toolchain baseline | VERIFIED | Resolved build settings; GRDB pin. Xcode 27.2 not run (see A5). |
| M1.02 Domain values | VERIFIED | `PortableInstant`, `CivilDate`, `ExactText`, identity tests + harness battery. |
| M1.03 SQLite schema/migrations | VERIFIED | Schema probes; findings F03, F04 are non-blocking gaps. |
| M1.04 Persistence services | VERIFIED | Transaction tests, fence/generation tests; F01. |
| M1.05 Strict reader | VERIFIED | `StrictJSONAndNumericTests`, boundary probe. |
| M1.06 Wire decoder v1/v2/v3 | VERIFIED | Corpus and differential tests vs BACKUP-001. |
| M1.07 Semantic validator | VERIFIED | Graph validation tests; D-02 diagnostics. |
| M1.08 Canonical v3 writer | VERIFIED | Byte-identical representative artifacts; F06 codec edge. |
| M1.09 Export eligibility D-02/D-02.3 | VERIFIED (live path) | `BackupExportService`; F02, F06 are latent. |
| M1.10 Atomic restore | VERIFIED | Fault-injection and rollback comparisons. |
| M1.11 Concurrency/recovery | VERIFIED with F01 | SIGKILL cold-reopen recovery; live-handle gap is F01. |
| M1.12 Conformance CONF-A–F and reports | VERIFIED | Section 10. |

## 9. M1.A1–M1.A5 acceptance matrix

| Criterion | Status | Notes |
|---|---|---|
| M1.A1 Foundation/architecture | VERIFIED | Build settings, no SwiftData, no unsafe concurrency annotations. |
| M1.A2 Portable representation and persistence | VERIFIED | Domain probes, schema probes, restore/export round trips. |
| M1.A3 Backup read/write contract | VERIFIED | Parser, validator, canonical writer, D-02 Option A, D-02.3. |
| M1.A4 Atomic restore and recovery | VERIFIED | Transaction, rollback, SIGKILL; F01 non-blocking disposition. |
| M1.A5 Verification and reporting | PARTIALLY VERIFIED | Local verification complete; D-01.5 final run on ARM64 / Xcode 27.2 pending. |

### Explicit pending items

| Item | Status |
|---|---|
| ARM64 / Xcode 27.2 | NOT VERIFIED (owner host per D-01.5; decides A5 closure) |
| iOS 17 and iOS 18 runtime execution | NOT VERIFIED / DEFERRED BY APPROVED SCOPE (plan lines 88, 102; only iOS 26.5 runtime installed) |
| Physical-device memory safety | NOT VERIFIED / DEFERRED BY APPROVED SCOPE (plan lines 50, 63) |
| CONF-G, CONF-H | DEFERRED BY APPROVED SCOPE (M2/M5/M6/M8) |
| Android Room 10 remediation and release prerequisites (D-04.4 a–h) | DEFERRED BY APPROVED SCOPE (pre-distribution / M8) |

## 10. CONF-A–CONF-F evidence assessment

- All three sealed ZIPs: outer SHA-256 and every internal `SHA256SUMS` entry verified (102, 189, 167 entries).
- Provenance: Android-origin and iOS-origin exports come from the pinned `f204d8ec` baseline and the corrected Room 9 reference (patch hash above). The historical baseline outcomes and the corrected reference are kept distinct; the blank-episode-title difference is documented in `M1_FINAL_COMPATIBILITY_DISPOSITIONS.md` and approved in the owner decisions.
- Post-conformance Swift changes: all 89 files in `SWIFT_SOURCE_SHA256SUMS` match the working tree, so sealed evidence is not invalidated. I also reran the native Swift routes (Debug and Release) and `verify-remediation.py` fresh: PASS.
- The harness runs the production persistence and backup services (host package compiles the repo's own sources), not a parallel implementation.
- Limitation: no Java runtime here, so I verified Android reader logs and classpath digests rather than replaying Room live.

| CONF | Status |
|---|---|
| A, B (iOS → Android) | VERIFIED (sealed artifacts + fresh Swift reruns) |
| C, D (Android → iOS, corrected return) | VERIFIED (fresh byte-identical comparison) |
| E (20 hostile/boundary cases) | VERIFIED |
| F (21 zero-mutation failure cases) | VERIFIED |
| G, H | DEFERRED BY APPROVED SCOPE |

## 11. Risk coverage matrix

| Risk | Status |
|---|---|
| R-01 … R-05, R-07 … R-15 | Covered within M1 scope by the evidence above (identity, time, Unicode, parser limits, restore atomicity, export safety, Android parity, concurrency, performance within simulator measurements). Physical-device and iOS 17/18 aspects remain deferred. |
| R-06 (indexing/size) | PARTIALLY VERIFIED: sizes measured; F03 is a new concrete scalability problem. |
| R-physical memory | NOT VERIFIED (simulator only). |
| M1.5/M1.6 additions | F01–F07 above. |

## 12. Approved limitations and deferred requirements

Approved defensive parser restrictions (D-02.1, D-02.2), D-02 import-only retention, D-02.3 cutoff blocking, the corrected Room 9 blank-episode-title disposition, and deferred items in Section 9 are treated as approved and not reported as defects. No undocumented portable-fact loss was found.

## 13. Recommended remediation order

1. F01 (smallest: one recovery call in the odd-generation path).
2. F02 (delete the dead evaluator).
3. F04 and F03 (guards and the three `release_events` indexes) before M2/M4 mutation code.
4. F05 test hermeticity.
5. F06, then F07 (before M7).

## 14. Final closure recommendation

**PASS WITH NON-BLOCKING FINDINGS — explicit disposition required.**

The owner must disposition F01–F07 (fix now or schedule), and decide when to run the D-01.5 ARM64 / Xcode 27.2 verification. This audit does not mark M1 complete and does not authorize M2 on the owner's behalf.
