# M1.1 Exact Domain Value Types · Bingee iOS

**2026-12-10 · M1.02 · Complete**

Four clean native builds and all 23 simulator unit tests passed on the verified M1.0 + M1.1 snapshot. Windows checks verified the immutable reference package and reproduced JVM value semantics.

## Source snapshot

- iOS base is `main` at `e72fb5d3b19e61dd859b0836030fe0ba8fd0a87e` with the approved, uncommitted M1.0 foundation. The existing Xcode project uses file-system-synchronized app and test groups. The app composition, GRDB code, GRDB `7.12.0` pin at `92a554cd0d5e8d67cb18993c6054e73fe42c066c`, widget, navigation and existing tests were preserved. [M1.0 verification](M1_FOUNDATION_VERIFICATION.md)
- Android reference is `f204d8ec23f43b10d6500093676f83369b8bcaf2`, Android 1.3.1 build 12, Room 9, writer v3, readers v1–v3. This increment used the packaged pinned codec/validator results and independently ran JDK 21 value probes. [Reference provenance](../../ios-bootstrap-v2/backup/reference/PROVENANCE.md) · [Android run report](../../ios-bootstrap-v2/docs/run-reports/ANDROID.md)
- M1.1 changes are uncommitted. The run report and implementation plan are the only documentation changes.

## Files and domain API

| File | API and boundary |
|---|---|
| [MediaIdentity.swift](../../Bingee/Domain/Values/MediaIdentity.swift) | `ExternalIdentifier` stores a provider and canonical text. `ExternalIDSpelling` captures the literal separately. `MediaReference` qualifies by the existing `MediaKind`, whose portable names leave its foundation storage values intact. `MediaAliases` accepts a nonempty same-kind set through a duplicate-checking initializer and selects the lexicographically first reference by provider and canonical ID. Season and episode references use distinct types and their placement values carry explicit parents and typed positions. Local IDs use separate signed `Int64` namespaces. |
| [PortableInstant.swift](../../Bingee/Domain/Values/PortableInstant.swift) | `PortableInstant` is an immutable pair of signed `Int64` epoch seconds and normalized `Int32` nanoseconds. It exposes exact comparison, hashing, checked addition, ISO parsing and canonical UTC output. `PortableWatchDatePolicy` checks the restore-day fast path and the inclusive minimum of the two instants for later days. |
| [CivilDate.swift](../../Bingee/Domain/Values/CivilDate.swift) | `CivilDate` stores one validated `Int64` epoch day in Java LocalDate's range. It exposes year, month and day, exact ISO I/O, checked day addition and UTC+14 midnight conversion. The Gregorian date arithmetic is shared with the instant parser. |
| [ExactText.swift](../../Bingee/Domain/Values/ExactText.swift) | `ExactText` retains the source `String` and uses its UTF-8 bytes for scalar-exact equality, hashing and deterministic ordering. `utf16Count` supplies the contract unit. Portable title and genre labels also enforce bounds and Kotlin/JVM blank semantics. |
| [PersonalFacts.swift](../../Bingee/Domain/Values/PersonalFacts.swift) | `LibraryMembership`, `Favorite`, `PersonalRating`, `MovieViewing`, `EpisodeViewing` and `SeriesCompletion` are independent historical facts. The rating holds both instants in order and a score in 1…10. `RuntimeMinutes` requires a positive `Int32`. `GenreIdentity` qualifies a positive signed `Int64`; `GenreLabel` can carry a legacy label with absent identity. `SeasonCoverage` keeps count and explicit empty evidence separate from fetch freshness. |
| [MediaItem.swift](../../Bingee/Core/Models/MediaItem.swift) | Added `MediaItem.PortableMetadata` as a component of the existing model. It retains ordered genres, exact labels, metadata without personal facts, and positive series runtime accepted by the reader. The existing foundation summary stays available through the same initializer and properties. |
| [PortablePreferences.swift](../../Bingee/Domain/Values/PortablePreferences.swift) | `PortablePreferences` carries theme, language, spoilers, six display modes, three notification flags and lead days 0/1/3/7. Legacy appearance defaults are materialized by the initializer. |
| [PortableTimeTests.swift](../../BingeeTests/Domain/PortableTimeTests.swift), [PortableDomainTests.swift](../../BingeeTests/Domain/PortableDomainTests.swift) | Added 18 Swift Testing test declarations with table-driven boundaries and 256 seeded date and instant round trips. The native run passed all 18 alongside the 5 existing foundation tests. |
| [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md), this report | Updated M1.02 status and retained pending downstream work. |

TMDB normalization accepts only ASCII digits in a string of at most 8,192 UTF-16 units. It removes leading zeros and requires the remaining decimal integer to fit signed `Int64`. Other providers retain opaque identifiers. Existing portable v1–v3 references support TMDB only. Same-kind normalized alias collisions fail before a set can hide them. Aliases identify ownership through provider, type and identifier. The backup validator still needs to verify the declared wire primary and reject graph collisions across entities and facts.

## Compatibility evidence

| Risk | Regressions and independent oracle |
|---|---|
| R-01 | `exactChronologicalOrderAndHashing` covers whole seconds and 3/6/9-digit fractions, pre-epoch values and equal offsets. `normalizationAndCheckedArithmetic` exercises one nanosecond across epoch, opposite signed adjustments, normalized nanos, Java endpoints and `Int64` overflow. Pinned SQL evidence shows the lexical order divergence. [Host SQL evidence](../../ios-bootstrap-v2/docs/run-reports/HOST_SQL.md) |
| R-03 | Identity tests compare `001` to `1` in media and child namespaces, isolate movie from series, preserve two literal spellings, keep non-TMDB text opaque and select `1`, `10`, `2` in that order. The metadata test preserves series runtime and metadata-only construction. [Pinned outcomes](../../ios-bootstrap-v2/backup/expected/fixture-outcomes.json) |
| R-12 | Time tables use OpenJDK 21 canonical strings, seconds and epoch days. Tests include leap years with year zero and negative years, invalid dates and times, UTC offsets, 24:00 and leap seconds, and range extrema. Restore policy tests exercise both cutoff inputs at equality and one nanosecond early, plus the local-day branch. Exact text tests distinguish NFC/NFD, retain supplementary and combining scalars and verify UTF-16 length. [Backup contract](../../ios-bootstrap-v2/backup/CONTRACT.md) |
| R-15 | Genre identity accepts `9223372036854775807` and rejects zero and negative IDs. Checked `Int64` conversion rejects both `9223372036854775808` and `9223372036854776000`. Values and tests use integer types throughout. The pinned codec accepted the exact maximum and rejected the schema literal. [Pinned corpus](../../ios-bootstrap-v2/docs/run-reports/ANDROID_CORPUS.tsv) |

The JVM probe confirmed floor seconds `-1` and nanos `999999999` immediately before epoch. Instant limits were `(-31557014167219200, 0)` and `(31556889864403199, 999999999)`. LocalDate epoch-day limits were `-365243219162` and `365241780471`. Extended date formatting uses a leading plus for positive years above 9999. The accepted spellings tested include offsets up to ±18:00 with optional offset seconds, lowercase `t` and `z`, an empty fraction after the decimal separator, and signed extended years with leading zeros under Java's width rules. A local `23:59:60` label maps to second 59 with its fraction preserved, and all-zero `24:00:00` maps to the next day before offset conversion. Canonical time emits uppercase UTC with zero, three, six or nine fractional digits. [OpenJDK formatter](https://raw.githubusercontent.com/openjdk/jdk21u/master/src/java.base/share/classes/java/time/format/DateTimeFormatterBuilder.java)

The JVM also confirmed distinct NFC/NFD string values and two UTF-16 code units for a single supplementary scalar. Swift tests cover the same distinction and byte preservation. Instant and civil date implementations use integer arithmetic throughout. Presentation adapters can be introduced when presentation needs them.

## Executed on Windows

Windows 11 x64 26H2 build 26300.9974, PowerShell, Python 3.15.0, Temurin OpenJDK 21.0.12.1+1. The source probe at `$env:TEMP/BingeeM11Probe.java` used `Instant.parse`, `LocalDate.parse`, `String.equals`, UTF-16 length and `BigDecimal.longValueExact`. Its source SHA-256 was `18a809aca7b08d9ce9dad97c6e0ff240257031e810aff680f1840fc44eec8ad0`.

| Command | Result |
|---|---|
| `git rev-parse HEAD` and `git status --short --branch` | Matched the source snapshot and scoped working-tree changes above. |
| `git -c core.autocrlf=false diff --check` | Exit 0. |
| `python ios-bootstrap-v2/docs/run-reports/verify-package.py` | Exit 0, 77 files verified. |
| `python ios-bootstrap-v2/backup/expected/compare.py ios-bootstrap-v2/backup/reference/harness/full.json ios-bootstrap-v2/backup/reference/android-reference-full-v3.json` | Exit 0, portable facts match. |
| `python ios-bootstrap-v2/backup/expected/compare.py ios-bootstrap-v2/backup/reference/harness/minimal.json ios-bootstrap-v2/backup/reference/android-reference-minimal-v3.json` | Exit 0, portable facts match. |
| `java -version` and `java "$env:TEMP/BingeeM11Probe.java"` | Exit 0. Evaluated 22 instant strings, 9 civil date strings, Unicode and both genre ceilings. Observed the compatibility results above. |
| `Get-Command swift,swiftc,xcodebuild -ErrorAction SilentlyContinue` | Commands unavailable on Windows. The owner supplied the macOS results below. |

## Native verification

The owner ran the gate from the project root on macOS 26.7.3 (25G342), x86_64, with Xcode 26.5 (17F42), Swift driver 1.148.6 and Apple Swift 6.3.2 (`swiftlang-6.3.2.1.108 clang-2100.1.1.101`, target `x86_64-apple-macosx26.0`). The simulator SDK was `iphonesimulator26.5`. Tests ran on iPhone 17 (`EFA51C14-905F-4339-8D43-D3E4C129B624`, iOS 26.5 build 23F77, x86_64). Git HEAD matched the M1.0 + M1.1 source snapshot described above.

The clean builds targeted `generic/platform=iOS Simulator` with `CODE_SIGNING_ALLOWED=NO`. Logs are in the macOS run directory `~/.gemini/antigravity-cli/brain/5bb6b77d-d98d-4fa3-914d-1fba343d31c6/scratch/m11_logs/`.

| Scheme | Configuration | Result | Log |
|---|---|---|---|
| `Bingee` | Debug | `BUILD SUCCEEDED`, exit 0 | `Bingee-Debug.log` |
| `BingeeWidgets` | Debug | `BUILD SUCCEEDED`, exit 0 | `BingeeWidgets-Debug.log` |
| `Bingee` | Release | `BUILD SUCCEEDED`, exit 0 | `Bingee-Release.log` |
| `BingeeWidgets` | Release | `BUILD SUCCEEDED`, exit 0 | `BingeeWidgets-Release.log` |

The builds emitted zero Swift warnings from the project. The informational `appintentsmetadataprocessor` warning for absent `AppIntents.framework` was present.

The Debug run of `BingeeTests` used `-parallel-testing-enabled NO` and returned `TEST SUCCEEDED`, exit 0, in `unit.log`. Swift Testing recorded 23 tests in 3 suites passing in 0.565 seconds. `xcresulttool` reported 23 passed, 0 failed, 0 skipped and 0 expected failures. There were 91 individual executions including 73 cases across 5 parameterized tests.

| Suite | Passed | Duration | Parameterized cases |
|---|---|---|---|
| `BingeeBootstrapTests` | 5/5 | 0.295 s | |
| `PortableDomainTests` | 9/9 | 0.046 s | 13 invalid TMDB identifier cases |
| `PortableTimeTests` | 9/9 | 0.222 s | 17 valid instants, 16 invalid instants, 11 valid civil dates and 16 invalid civil dates |

All nine reported macOS file hashes matched SHA-256 computed in the Windows workspace.

```text
9ee9e83705ffe4e079b84cc87d39ee8b0c807383c2e21b1acf69b952c36e6774  Bingee/Domain/Values/CivilDate.swift
2a6ce6618e0cd66cbf654c4c3349b13a8728a959b7042a1889521ecd84f475f7  Bingee/Domain/Values/ExactText.swift
78eddc2967d08a0f4876a8376b7054c34d8548f97c810518258c1c90f716a18e  Bingee/Domain/Values/MediaIdentity.swift
6d1fa0aaa89d6667d2626b694d855bc0ac83399aafac94e1151f2e24863f89b2  Bingee/Domain/Values/PersonalFacts.swift
fa78d1211b3e307323e4cc981425d824d9f86f0165e5befb12b390ffb1ebb29d  Bingee/Domain/Values/PortableInstant.swift
eb1a0984bf96e15886fe1d32b4ccdacf057780a6e46c3a18a38526022cd677e8  Bingee/Domain/Values/PortablePreferences.swift
fba6f66641b7fb5c406476f2fde8f403e3bfc3e40d256e332e6363f522501c42  BingeeTests/Domain/PortableDomainTests.swift
7e6ac9c2b5a907f6484e008ba29a31f50a0d4f249e9d33c9a78e9b348b988961  BingeeTests/Domain/PortableTimeTests.swift
98d454e5b8f34c9c6e261e98421683934dcdd64281ed9b0a5bbdc1df185f4beb  Bingee/Core/Models/MediaItem.swift
```

## Native gate commands

Run from the macOS copy of the M1.0 working tree with this increment applied. Use an installed iPhone 17 simulator. If the name differs, use an available device listed by `simctl` or replace the destination with `id=<UDID>`. Retain the toolchain versions, build log results and unit test summary.

```bash
(
set -e
set -o pipefail
m11_logs=$(mktemp -d)
printf 'Results: %s\n' "$m11_logs"
sw_vers
uname -m
xcodebuild -version
xcrun swift --version
xcodebuild -showsdks
xcrun simctl list devices available
git rev-parse HEAD
git status --short --branch
shasum -a 256 Bingee/Domain/Values/*.swift BingeeTests/Domain/*.swift Bingee/Core/Models/MediaItem.swift
for config in Debug Release; do
  for scheme in Bingee BingeeWidgets; do
    xcodebuild clean build -project Bingee.xcodeproj -scheme "$scheme" \
      -configuration "$config" -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath "$m11_logs/DerivedData" CODE_SIGNING_ALLOWED=NO \
      | tee "$m11_logs/$scheme-$config.log"
  done
done
xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO \
  -derivedDataPath "$m11_logs/DerivedData" \
  -only-testing:BingeeTests -resultBundlePath "$m11_logs/unit.xcresult" \
  | tee "$m11_logs/unit.log"
xcrun xcresulttool get test-results summary --path "$m11_logs/unit.xcresult"
)
```

UI regressions were conditional on changing shared behavior or composition. The increment adds domain APIs and unit tests without altering those paths. The M1.0 simulator results remain historical.

## Readiness and deferred work

M1.1 is complete. The verified value APIs are ready for M1.2 schema mappings and constraints. M1.2 remains pending and also owns durable import-only provenance, uniqueness and parent foreign keys, coverage consistency with stored episodes, conditional abandonment, and transactional mutation. M1.3 owns exact JSON numbers, malformed UTF-8 and surrogate and duplicate-member rejection, wire limits and graph validation, and lossless-writer eligibility. The history date edit, DST gap and overlap rules, time-zone projections, and calendar UI remain with their planned increments. `CONF-A`–`CONF-H` and older iOS runtime checks remain pending.
