# M1.3 Exact Backup Codec, Semantic Validation, and Canonical V3 Writer · Bingee iOS

**Date:** 2026-12-10  
**Scope:** `M1.05`, `M1.06`, and `M1.07` (Row 2 of [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md)), together with the codec-side portions of `M1.08` and `M1.11`  
**Status:** **COMPLETE / PASS** (`M1.05`, `M1.06`, `M1.07` closed; `M1.08` and `M1.11` partially covered and remain **PENDING** full persistence/confirmation/conformance closure in M1.4; `CONF-A`–`CONF-H`, ARM64 Xcode 27.2 verification, and older-OS iOS 17/18 runtime checks remain **PENDING**)

---

## 1. Source Snapshot Provenance & Environment

| Component | Observed Value |
|---|---|
| Host OS / Arch | macOS `26.7.3` (`BuildVersion 25G342`) · `x86_64` |
| Xcode / Swift | `Xcode 26.5` (`17F42`) · `Apple Swift version 6.3.2 (swiftlang-6.3.2.1.108 clang-2100.1.1.101)` |
| iOS SDK & Simulator Runtime | `iphonesimulator26.5` · `iPhone 17` (`EFA51C14-905F-4339-8D43-D3E4C129B624`, iOS `26.5` build `23F77`, `x86_64`) |
| GRDB Dependency | `GRDB` `7.12.0` (MIT), SwiftPM revision `92a554cd0d5e8d67cb18993c6054e73fe42c066c` (unchanged) |
| Git Snapshot | `HEAD` at `6874f38f9d0acc0836b46c11bae7eac7b0017422` (`main`). Working tree contains pre-existing uncommitted Xcode 26.5 project/scheme edits (`Bingee.xcodeproj/project.pbxproj`, `Bingee.xcscheme`, `BingeeWidgets.xcscheme`) plus this M1.3 increment (uncommitted; no commit or push executed). |
| Pinned Android Reference | `f204d8ec23f43b10d6500093676f83369b8bcaf2` (Android `1.3.1` build `12`, Room `9`, backup writer `v3`, readers `v1`–`v3`; unmodified) |
| Immutable Bootstrap Package | `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` → **PASS** (`Verified 77 packaged files.`) |
| Protected / Unchanged Files | `AGENTS.md`, `ARCHITECTURE.md`, `M0_REPORT.md`, `docs/adr/OWNER_DECISIONS.md`, `ios-bootstrap-v2/` (`77/77`), `Bingee/Domain/`, `Bingee/Data/Persistence/`, UI & widget targets |

---

## 2. New and Modified Files

| File | Change | Role | SHA-256 |
|---|---|---|---|
| [BackupLimits.swift](../../Bingee/Data/Backup/BackupLimits.swift) | Added | Contract byte/string/URL/record limits (`BACKUP-001`/`002`) and documented defensive parser bounds | `9c35392bf0ef60d13ce488291bf77ec892bb0d8cdbc5769c200004e30b3d7f9c` |
| [BackupDiagnostics.swift](../../Bingee/Data/Backup/BackupDiagnostics.swift) | Added | Canonical 11-category `BackupErrorCategory`, `BackupFailureStage`, presentation-independent `BackupDiagnosticCode`, `BackupFailure`, bounded `BackupNormalizationSummary`, D-02 `BackupExportBlockingReason` & `BackupExportEligibility`, `BackupExportError` | `a526a5f76f05f7c00cb416656be0c74b5811242e9f6ed5394ee6a14003ec0b5f` |
| [BackupInputReader.swift](../../Bingee/Data/Backup/BackupInputReader.swift) | Added | Bounded incremental acquisition (`≤ 52,428,800` bytes inclusive on actual bytes read) for `Data`, `URL`, and `BackupByteSource` with cancellation and zero-copy strict RFC 3629 UTF-8 validation | `86338434dabb78f378e3a08afcfd7058176832e7199ac5761208ba321e3559d4` |
| [ExactJSONInteger.swift](../../Bingee/Data/Backup/ExactJSONInteger.swift) | Added | Exact non-`Double` `Int64`/`Int32` conversion from raw RFC 8259 numeric token bytes in O(len) time / O(1) space without exponent expansion (`R-15`) | `347b3f1e8c828f608d5888285ae81d0719ec0fb297257f665e876eb871caf52e` |
| [StrictJSONReader.swift](../../Bingee/Data/Backup/StrictJSONReader.swift) | Added | Strict iterative RFC 8259 streaming reader and optional `StrictJSONValue` materializer with duplicate-key detection at every nesting level (including escaped keys and ignored unknown fields), surrogate-pair checks, exact scalar preservation, and defensive bounds | `a823b4bb00125949ea64a5541f95bbe0144ef1a845f8015995aaacfebc273956` |
| [TMDBArtworkPolicy.swift](../../Bingee/Data/Backup/TMDBArtworkPolicy.swift) | Added | Exact byte-level TMDB artwork allowlist (`https://image.tmdb.org/t/p/{w300,w342,w500,w780}/[A-Za-z0-9._-]+\.(jpg\|jpeg\|png\|webp)` case-insensitive extension) distinguishing 2,048 UTF-16 unit overflow from in-limit stripping | `d6cb3084e521b8080183435ce40e92023767bdf99fb6594881222fc2af4b0af3` |
| [BackupWireDecoder.swift](../../Bingee/Data/Backup/BackupWireDecoder.swift) | Added | Persistence- and UI-independent wire DTOs and single-pass streaming v1/v2/v3 decoder with envelope precedence (`WRONG_FORMAT`/`UNSUPPORTED_VERSION` regardless of root key order) and version-specific defaults | `666cb5def6a1344482d5172f551a84faef87c05c10082fa3d237eaf6c7d10df3` |
| [ValidatedBackupSnapshot.swift](../../Bingee/Data/Backup/ValidatedBackupSnapshot.swift) | Added | `RestoreValidationContext`, `PortableBackupGraph`, sealed immutable `Sendable` `ValidatedBackupSnapshot`, and headless `BackupImportPreview` | `3e9c4b570e859c09dbcd457f9f73f5d1f61348d7b58205dd8029323b83c7b01f` |
| [BackupGraphValidator.swift](../../Bingee/Data/Backup/BackupGraphValidator.swift) | Added | Sealed O(N) indexed semantic graph validator for import (`validateImport`) and export (`validateForExport`), TMDB normalization, early alias-resolved collision rejection (`D-02`/`D-03`), UTC+14 cutoff vs export skip, and D-02 Option A retention tagging | `814875e0ec2aa8a01e247d7061f3b349f9df2872770eff8a64db2ad79a40fa2d` |
| [CanonicalBackupV3Encoder.swift](../../Bingee/Data/Backup/CanonicalBackupV3Encoder.swift) | Added | `BackupExportEligibilityEvaluator` (snapshot + M1.2 `PortableStore.ExportEligibilityInputs`), canonical compact UTF-8 v3 writer with bounded `DataByteSink` / zero-allocation `CountingByteSink`, and stateless `BackupCodec` facade | `eae7a28e48ca8d03ca4b79bfb06c9491ba49c06eb13e0311f36fe030ef4be39d` |
| [StrictJSONAndNumericTests.swift](../../BingeeTests/Backup/StrictJSONAndNumericTests.swift) | Added | Bounded acquisition, unreadable vs oversized, cancellation, immutable plan isolation, 13 malformed UTF-8 cases, duplicate/escaped/scalar-distinct keys, surrogates, hostile depth/exponents/tokens, exact Int32/Int64 vectors across all portable integer fields | `c92eb647ee01ff924ce7430152aab7cba1f0297dd0556cc73e5117d85a72182c` |
| [BackupWireAndGraphValidationTests.swift](../../BingeeTests/Backup/BackupWireAndGraphValidationTests.swift) | Added | Envelope key order, v1/v2/v3 omission vs explicit `null`, legacy preference defaults, UTF-16 code-unit limits, blank labels, empty episode titles, alias graph resolution & early collision rejection, UTC+14 inclusive boundaries & Honolulu/Kiritimati timezone context, artwork allowlist | `22e6efa1a06015b7ac41908cea21fc75265f68f32df25efcc9af81d56363e938` |
| [BackupExportAndEligibilityTests.swift](../../BingeeTests/Backup/BackupExportAndEligibilityTests.swift) | Added | D-02 Option A metadata-only, positive series runtime, combined retention, M1.2 `ExportEligibilityInputs` reconciliation, disposable cache vs protected metadata-only isolation, canonical lexicographic ordering, 3-cycle round-trip stability, exact & real 50 MiB writer byte-ceiling blocking | `41550712689e71543d9b7460a73f5cac84cabf61dd054b2f7221f1b48e18f5db` |
| [BackupCorpusAndBoundaryTests.swift](../../BingeeTests/Backup/BackupCorpusAndBoundaryTests.swift) | Added | Complete 46-case fixture + boundary corpus (Python-generated and self-contained CI modes with exact SHA-256 verification), genuine Android v3 reference round trips, and 100k-v3 / 150k-legacy-v2 timing & RSS measurements | `eab4299f51f5bd48ad2f0f681e184686936d6a9cb2dfef221377a9896005be26` |
| [IMPLEMENTATION_PLAN.md](../../IMPLEMENTATION_PLAN.md) | Modified | Marked M1.3 (`M1.05`, `M1.06`, `M1.07`) complete and recorded partial codec coverage for `M1.08` & `M1.11` while keeping M1.4 and all `CONF-*` gates pending | *(updated with this report)* |
| [M1_BACKUP_CODEC.md](M1_BACKUP_CODEC.md) | Added | This M1.3 execution report | *(this document)* |

---

## 3. Codec Architecture, Parser Strategy & Documented Defensive Limits

The codec separates acquisition, strict parsing, exact numeric decoding, versioned wire decoding, semantic graph validation, immutable snapshot/preview creation, D-02 export eligibility evaluation, and canonical v3 serialization with zero database, network, UI, credential, or third-party dependencies. Wire DTOs live strictly in `Bingee/Data/Backup/` and reuse M1.1 domain value types (`ExternalIdentifier`, `MediaReference`, `MediaAliases`, `PortableInstant`, `CivilDate`, `ExactText`, `GenreLabel`, `PersonalRating`, `SeasonCoverage`, `PortablePreferences`, `MediaItem.PortableMetadata`) and M1.2 persistence descriptors (`PortableStore.ImportVersion`, `ImportRetention`, `PortableRecordCounts`, `MediaFacts`, `ExportEligibilityInputs`).

### 3.1 Bounded Input Acquisition (`BackupInputReader`)
- Enforces the inclusive `52,428,800`-byte (50 MiB) ceiling strictly on **actual bytes read** in bounded 64 KiB chunks (`FileHandle`, `BackupByteSource`, or `Data`), rejecting `52,428,801` bytes with `TOO_LARGE / BYTE_LIMIT_EXCEEDED` without trusting file metadata or allocating unbounded buffers.
- Distinguishes unreadable inputs (`UNREADABLE / FILE_UNREADABLE`: missing file, directory URL, non-file URL, stream I/O failure) from oversized inputs (`TOO_LARGE`).
- Validates UTF-8 strictly per RFC 3629 directly on raw bytes (8-byte ASCII fast-path; rejects overlong sequences, UTF-8 encoded UTF-16 surrogates `0xED 0xA0..0xBF`, code points `> U+10FFFF`, stray continuation bytes, truncated sequences, and `0xC0`/`0xC1`/`0xF5..0xFF`) without copying the 50 MiB input into a `String`.
- Supports cooperative cancellation (`isCancelled` / `Task.checkCancellation()`) and never retains external file references in the immutable `ValidatedBackupSnapshot`.

### 3.2 Strict Iterative JSON Parser (`StrictJSONReader`)
- Neither `Foundation.JSONSerialization` nor `JSONDecoder` is used: `StrictJSONReader` parses directly from the validated UTF-8 byte buffer with **zero intermediate AST** during backup decoding (eliminating per-object dictionaries on 100k–500k records) and uses explicit stack frames for skipping unknown values and materializing `StrictJSONValue` trees (zero Swift recursion).
- Enforces strict RFC 8259 grammar: rejects leading BOM, comments, trailing commas, single quotes, unquoted keys, `NaN`/`Infinity`, leading zeros on numbers, unescaped control bytes (`0x00`–`0x1F`), invalid escapes, unpaired high/low surrogates (`\uD800`–`\uDFFF`), and trailing tokens/documents after root close.
- **Duplicate member detection:** Known keys on typed objects are tracked via a 64-bit bitmask after full escape decoding (zero heap allocation); unknown keys and nested skipped objects are tracked via `Set<ExactText>` (exact UTF-8 byte hashing). Consequently, `{"title":"A","\u0074itle":"B"}` and `{"é":1,"\u00e9":2}` fail with `MALFORMED_JSON / DUPLICATE_OBJECT_MEMBER`, while canonically equivalent but scalar-distinct Unicode keys (`"é"` vs `"e\u0301"`) remain distinct.
- **Documented defensive limits beyond Android Gson (never narrowing valid compatibility):**

| Defensive Bound | Value | Justification |
|---|---|---|
| `maxNestingDepth` | `64` | Valid Bingee backup JSON peaks at depth 6; 64 preserves 10× headroom for additive unknown objects while blocking stack/heap depth attacks. |
| `maxNumericTokenBytes` | `1,024` bytes | Comfortably accommodates any decimal/scientific spelling of signed 64-bit integers while rejecting huge-token DoS payloads anywhere in the document. |
| `maxObjectKeyUTF16Units` | `8,192` UTF-16 units | Matches the general portable string limit and bounds duplicate-key set memory on unknown fields. |
| `maxUnknownKeysPerObject` | `4,096` keys | Generous headroom for additive forward-compatible fields while preventing hash-table explosion on hostile unknown objects. |
| `maxTotalJSONValues` | `12,000,000` values | Exceeds any valid 50 MiB Bingee backup while capping dense adversarial value floods. |
| `maxSkippedUnknownValues` | `1,000,000` values | Bounds CPU/memory spent scanning ignored unknown subtrees without affecting valid `data` payloads (deferred root `data` skips do not count as unknown). |
| `maxDetailedNormalizationNotices` | `256` detailed entries | Exact summary counters always track 100% of normalizations while capping detailed path arrays so 100k+ record backups cannot allocate unbounded notice lists. |

---

## 4. Exact Numeric Decoding (`ExactJSONInteger`, `R-15`)

- Preserves raw RFC 8259 number bytes until exact conversion; `Double` and `Float` are never used anywhere in the codec or writer.
- `ExactJSONInteger.parseInt64` and `parseInt32` run in **O(tokenLength) time and O(1) memory** with checked `addingReportingOverflow` / `multipliedReportingOverflow` arithmetic and zero exponent expansion:
  1. Parses sign, integer digits, optional fraction digits, and optional exponent (rejecting exponent values outside signed `Int32` range as `EXCESSIVE_EXPONENT`, matching Java `BigDecimal`'s 32-bit scale limit and preventing adversarial exponent DoS).
  2. Locates first and last nonzero digits across the combined integer + fraction stream. If all digits are zero (`0`, `-0`, `0.0`, `-0.0`, `0e0`, `0e100`, `-0.0e-100`, `0e1000000`), returns exact `0` immediately.
  3. Computes exact place weight `netExponent = (intDigits - 1 - lastNonZero) + exponent`. If `netExponent < 0`, rejects as `INVALID_STRUCTURE / NON_INTEGRAL_NUMBER` (`1.5`, `100e-3`, `1e-999999`).
  4. If `significantCount + netExponent > 19`, immediately rejects as `INVALID_STRUCTURE / INTEGER_OVERFLOW` (`1e19`, `1e999999`) before any multiplication loop.
  5. Accumulates exact unsigned magnitude in `UInt64` (at most 19 decimal digits) and checks exact `Int64` / `Int32` signed bounds: accepts `9007199254740993`, `Int32.min`/`Int32.max`, `Int64.min`/`Int64.max`, `9223372036854775807.0`, `9.223372036854775807e18`, `-9.223372036854775808e18`; rejects `9223372036854775808` and the erroneous v3 schema ceiling `9223372036854776000` (`R-15`) as `INVALID_STRUCTURE / INTEGER_OVERFLOW`.
- Covers every portable integer field (`schemaVersion`, `rating`, media/episode `runtimeMinutes`, `seasonNumber`, `episodeNumber`, `episodeCount`, `notificationLeadDays`, `genreId`) and cleanly separates structural conversion rejection (`INVALID_STRUCTURE`: fractional, overflow, quoted number, boolean, explicit null) from subsequent field-specific semantic rejection (`VALIDATION`: `rating: 11`, `runtimeMinutes: 0`, `genreId: 0`, `seasonNumber: -1`, `episodeNumber: 0`, `notificationLeadDays: 2`).

---

## 5. Complete Wire Field Coverage & Version-Specific Defaults (`BACKUP-001`)

| Record | Fields & Modes (`R` required, `N` optional/nullable, `D` defaulted / explicit `null` rejected) | Version & Normalization Rules |
|---|---|---|
| Root | `formatId` (R `"bingee-backup"`), `schemaVersion` (R Int32 `1...3`), `exportedAt` (R `PortableInstant`), `data` (R object) | Key-order independent: `WRONG_FORMAT` and `UNSUPPORTED_VERSION` take precedence even when `data` precedes envelope fields. Trailing data always fails `MALFORMED_JSON`. |
| `data` | `media` (R ≤50k), `seasons` (R ≤100k), `episodes` (R ≤100k v3 / ≤500k v1–v2), `library` (R ≤50k), `movieProgress` (R ≤50k), `seriesProgress` (D `[]`, ≤50k), `abandonedSeries` (D `[]`, ≤50k), `episodeProgress` (R ≤100k v3 / ≤500k v1–v2), `ratings` (R ≤50k), `preferences` (R object) | Array caps enforced while streaming (`TOO_LARGE`); explicit `null` on `seriesProgress` or `abandonedSeries` fails `INVALID_STRUCTURE`. |
| Ref (`K`) | `source` (R `"TMDB"`), `externalId` (R String ≤8,192 UTF-16) | Leading zeros normalized on positive `Int64` ASCII decimal strings before graph resolution. |
| `media` | `primaryRef` (R K), `externalRefs` (R K[1...50,000]), `mediaType` (R `MOVIE`/`SERIES`), `title` (R nonblank ≤8,192), `originalTitle` (N ≤8,192), `overview` (N ≤8,192), `posterUrl` (N U ≤2,048), `releaseDate` (N C), `isFavorite` (D `false`), `favoriteAddedAt` (N T, only when favorite), `runtimeMinutes` (N Int32 >0), `genres` (D `[]` in v1, R in v2/v3, ≤100) | Legacy extensions (`runtimeMinutes`, `genres`, `isFavorite`, `favoriteAddedAt`) preserved when present in v1; explicit `null` on `isFavorite` or v1 `genres` rejected. Series positive `runtimeMinutes` read & retained for D-02. |
| `genre` | `name` (R nonblank ≤8,192), `source` (N `"TMDB"`), `genreId` (N Int64 >0) | Both omitted or both `null` accepted as legacy label (recording notice in v2/v3); one present & one absent/null fails `VALIDATION`. Order preserved verbatim. |
| `season` | `mediaRef` (R K → SERIES), `externalRef` (R K), `seasonNumber` (R Int32 ≥0), `name` (N ≤8,192), `overview` (N ≤8,192), `posterUrl` (N U ≤2,048), `airDate` (N C), `episodeCount` (R Int32 ≥0), `isKnownEmpty` (D `false`) | `isKnownEmpty == true` requires `episodeCount == 0` and zero referencing episode rows; explicit `null` fails `INVALID_STRUCTURE`. Never inferred from absent episodes. |
| `episode` | `seasonRef` (R K), `externalRef` (R K), `episodeNumber` (R Int32 >0), `title` (R ≤8,192, **empty `""` allowed**), `overview` (N ≤8,192), `airDate` (N C), `runtimeMinutes` (N Int32 >0), `stillUrl` (N U ≤2,048) | Empty episode titles preserved verbatim. |
| `library` | `mediaRef` (R K), `addedAt` (R T), `mediaType` (N `MOVIE`/`SERIES`) | Optional `mediaType` accepted in v1/v2/v3; untyped refs require exactly one media candidate. |
| `movieProgress` | `mediaRef` (R K → MOVIE), `watchedAt` (R T), `watchedDate` (N C) | `watchedDate` checked against restore UTC+14 cutoff on import, skipped on export. |
| `seriesProgress` | `mediaRef` (R K → SERIES), `completedAt` (R T), `watchedDate` (N C) | Independent of current season coverage; `watchedDate` checked against UTC+14 cutoff on import. |
| `abandonedSeries` | `mediaRef` (R K → SERIES) | Validated against **resolved** series library membership (`D-03`). |
| `episodeProgress` | `episodeRef` (R K), `watchedAt` (R T) | Independent 500k legacy / 100k v3 cap. |
| `ratings` | `mediaRef` (R K), `rating` (R Int32 `1...10`), `ratedAt` (R T), `updatedAt` (R T ≥ `ratedAt`), `mediaType` (N `MOVIE`/`SERIES`) | Optional `mediaType` accepted in v1/v2/v3; untyped refs require exactly one candidate. |
| `preferences` | All versions: `notificationLeadDays` (R Int32 ∈ `{0,1,3,7}`), `notifyMovieReleases` (R B), `notifySeasonPremieres` (R B), `notifyEpisodeAirings` (R B). v3 only: `theme`, `language`, `hideEpisodeSpoilers`, `profileDisplayModes` (all 6 R `LIST`/`GRID`). | **v1/v2 strictly ignore** v3 preference fields (syntax & duplicate keys still validated via `skipValue`) and materialize `SYSTEM_DEFAULT`, `ENGLISH`, `false`, and all `LIST`. |

---

## 6. Identity Graph Validation, Temporal/Unicode Semantics & Artwork Policy

- **Indexed O(N) graph resolution (`BackupGraphValidator`):** Maps canonical `(provider, kind, canonicalID)` to dense media indices (`mediaByQualifiedRef`), `(provider, canonicalID)` to candidate lists (`mediaByIdentifier`, bucket size ≤ 2), canonical season/episode refs to dense indices, and stores resolved personal facts in flat index-addressed arrays (`[PortableStore.MediaFacts]`, `[EpisodeViewing?]`) for O(1) collision checks with zero quadratic scans.
- **Namespace independence & collision policy:** Movie, Series, Season, and Episode namespaces remain independent (`42` can coexist simultaneously across all four). Duplicate canonical aliases within one media entry fail `DUPLICATE_IDENTITY`; overlapping declarations across two media entries of the same type fail `CONFLICTING_REFERENCE`; untyped ambiguous refs fail `CONFLICTING_REFERENCE`; kind mismatches fail `CONFLICTING_REFERENCE`; missing targets fail `MISSING_REFERENCE`. All singleton personal facts (`library`, `ratings`, `movieProgress`, `seriesProgress`, `abandonedSeries`, `episodeProgress`) are keyed by **resolved target index**, catching distinct-alias collisions early (`DUPLICATE_IDENTITY / DUPLICATE_PERSONAL_FACT`) and accepting cross-alias abandonment of a library-member series (`D-02`/`D-03`).
- **Temporal & Unicode behavior (`R-01`, `R-12`):** Reuses M1.1 `PortableInstant` (signed `(Int64, Int32)` across ±1,000,000,000), `CivilDate` (proleptic Gregorian `Int64` epoch day across ±999,999,999), `PortableWatchDatePolicy` (inclusive UTC+14 midnight cutoff `<= min(exportedAt, restoreInstant)` on import, skipped on export, preserving original civil dates verbatim without timezone rewriting or release-date edit restrictions), and `ExactText` (UTF-8 byte-exact equality/hashing/ordering keeping NFC/NFD distinct, preserving supplementary scalars and `\u0000`, and counting UTF-16 code units).
- **TMDB artwork allowlist (`TMDBArtworkPolicy`):** Exact byte-level match for `https://image.tmdb.org/t/p/{w300,w342,w500,w780}/[A-Za-z0-9._-]+\.(jpg|jpeg|png|webp)` (case-insensitive extension, exact lowercase scheme/host/size, no query/fragment/port/subpaths). Lengths `> 8,192` UTF-16 units fail `INVALID_STRUCTURE / STRING_TOO_LONG`; `2,049...8,192` fail `VALIDATION / URL_TOO_LONG`; unsupported in-limit URLs normalize to `nil` with `.unsupportedArtworkStripped` notice without losing personal facts.

---

## 7. D-02 Option A Import-Only Diagnostics, Sealed Snapshot & Canonical V3 Writer

- **Sealed immutable snapshot (`ValidatedBackupSnapshot`):** Construction requires `BackupValidationSeal` (`fileprivate init()` inside `BackupGraphValidator.swift`), making it statically impossible to pass invalid or partially validated inputs to restore execution or canonical export. Exposes headless `BackupImportPreview` (`sourceVersion`, `exportedAt`, `counts`, `favoriteCount`, `preferences`, `normalizations`, `exportEligibility`, `requiresImportOnlyConfirmation`) with typed diagnostic codes decoupled from UI strings.
- **D-02 Option A retention & eligibility (`BackupExportEligibilityEvaluator`):**
  - Separates valid import acceptance from lossless v3 exportability.
  - Detects legacy `episodes > 100,000`, legacy `episodeProgress > 100,000`, other v3 record caps, metadata-only imported titles (zero personal facts across membership, favorite, rating, movie viewing, series completion, abandonment, and episode viewing), positive series runtime, non-TMDB providers, and canonical v3 encoded output exceeding `52,428,800` bytes (measured via zero-allocation `CountingByteSink`).
  - Tags each non-reexportable imported media item with `PortableStore.ImportRetention` (`.metadataOnly` and/or `.positiveSeriesRuntime`) and reconciles directly with M1.2's `PortableStore.ExportEligibilityInputs` (`evaluate(inputs:)`).
  - During `validateForExport`, ordinary disposable cache media (`!hasPersonalFacts && retention == nil`) are excluded without blocking, while protected imported metadata-only entries (`retention` contains `.metadataOnly`) and positive series runtimes block lossy export cleanly.
- **Canonical compact UTF-8 v3 writer (`CanonicalBackupV3Encoder`):**
  - Always emits `formatId: "bingee-backup"`, `schemaVersion: 3`, compact UTF-8 JSON (raw UTF-8 non-ASCII scalars, RFC 8259 control escapes including `\u0000`), explicit `null`s, materialized defaults, typed `mediaType` on `library`/`ratings`, canonical decimal TMDB IDs, Java-compatible canonical UTC instants (0/3/6/9 digits) and civil dates, and exact integer decimal serialization without `Double`.
  - Canonical ordering: `media` and media-scoped personal arrays sorted lexicographically by `(source, canonicalExternalId, mediaType)`; primary alias is the lexicographically first alias (`"1" < "10" < "2"`); `seasons` sorted by `(mediaRef, seasonNumber, externalRef)`; `episodes` sorted by `(seasonRef, episodeNumber, externalRef)`; `episodeProgress` sorted lexicographically by `episodeRef`; `genres` preserve exact provider order.
  - Enforces pre-encode graph validation, lossless eligibility gating, and the hard `52,428,800`-byte ceiling via bounded `DataByteSink` (never emitting partial or silently truncated output).

---

## 8. Complete 46-Case Corpus Results & Approved Android Divergences

Pinned restore context from [fixture-outcomes.json](../../ios-bootstrap-v2/backup/expected/fixture-outcomes.json): `restoreTime = 2026-06-02T12:00:00Z`, `restoreLocalDate = 2026-06-02`. Every fixture's byte size and SHA-256 checksum were asserted against `fixture-outcomes.json` in both the Python-generated (`generate.py --boundary`) run and the self-contained CI run.

| # | Fixture | Bytes | Android (`f204d8ec`) | Swift M1.3 Outcome | Diagnostic / Export Status |
|---|---|---:|---|---|---|
| 1 | `backup/fixtures/android-test-resources/valid-full.json` | 1,757 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`2,232 B`) · `compare.py` exit `0` |
| 2 | `backup/fixtures/invalid-duplicate-media.json` | 702 | `CONFLICTING_REFERENCE` | `CONFLICTING_REFERENCE` | `DUPLICATE_MEDIA_DECLARATION` |
| 3 | `backup/fixtures/invalid-malformed.json` | 54 | `MALFORMED_JSON` | `MALFORMED_JSON` | `TRUNCATED_INPUT` |
| 4 | `backup/fixtures/invalid-missing-reference.json` | 414 | `MISSING_REFERENCE` | `MISSING_REFERENCE` | `MISSING_MEDIA_REFERENCE` |
| 5 | `backup/fixtures/invalid-missing-season.json` | 731 | `VALIDATION` | `VALIDATION` | `INVALID_TMDB_IDENTIFIER` (`"series-1"`) |
| 6 | `backup/fixtures/invalid-rating.json` | 675 | `VALIDATION` | `VALIDATION` | `INVALID_RATING_RANGE` (`11`) |
| 7 | `backup/fixtures/invalid-timestamp.json` | 615 | `INVALID_STRUCTURE` | `INVALID_STRUCTURE` | `INVALID_TIMESTAMP` |
| 8 | `backup/fixtures/invalid-unsupported-version.json` | 364 | `ACCEPTED` | `ACCEPTED` | Supported v2 · Exportable v3 (`613 B`) · `compare.py` exit `0` |
| 9 | `backup/fixtures/invalid-v3-ambiguous-rating.json` | 9,516 | `CONFLICTING_REFERENCE` | `CONFLICTING_REFERENCE` | `AMBIGUOUS_UNTYPED_REFERENCE` |
| 10 | `backup/fixtures/invalid-v4-unsupported-version.json` | 820 | `UNSUPPORTED_VERSION` | `UNSUPPORTED_VERSION` | `UNSUPPORTED_SCHEMA_VERSION` (`4`) |
| 11 | `backup/fixtures/invalid-wrong-format.json` | 89 | `WRONG_FORMAT` | `WRONG_FORMAT` | `WRONG_FORMAT_ID` |
| 12 | `backup/fixtures/valid-full.json` | 1,757 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`2,232 B`) · `compare.py` exit `0` |
| 13 | `backup/fixtures/valid-minimal.json` | 372 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`613 B`) · `compare.py` exit `0` |
| 14 | `backup/fixtures/valid-v2-parity.json` | 9,179 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,517 B`) · `compare.py` exit `0` |
| 15 | `backup/fixtures/valid-v3-empty.json` | 820 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`603 B`) · `compare.py` exit `0` |
| 16 | `backup/fixtures/valid-v3-parity.json` | 9,519 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,506 B`) · `compare.py` exit `0` |
| 17 | `generated/alias-resolved-rating-collision.json` | 5,710 | `ACCEPTED` *(late Room abort)* | **`DUPLICATE_IDENTITY`** | **Approved D-02/D-03 divergence:** `DUPLICATE_PERSONAL_FACT` rejected early before preview |
| 18 | `generated/bytes-at-limit.json` | 52,428,800 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`603 B`) · `compare.py` exit `0` |
| 19 | `generated/bytes-over-limit.json` | 52,428,801 | `TOO_LARGE` | `TOO_LARGE` | `BYTE_LIMIT_EXCEEDED` |
| 20 | `generated/duplicate-member.json` | 621 | `ACCEPTED` *(Gson last-wins)* | **`MALFORMED_JSON`** | **Approved D-02 divergence:** `DUPLICATE_OBJECT_MEMBER` rejected during strict parse |
| 21 | `generated/episodes-at-limit.json` | 14,481,677 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`21,381,677 B`, 100k ep) · `compare.py` exit `0` |
| 22 | `generated/episodes-over-limit.json` | 14,481,824 | `TOO_LARGE` | `TOO_LARGE` | `RECORD_LIMIT_EXCEEDED` (100,001 ep in v3) |
| 23 | `generated/future-date-at-cutoff.json` | 5,506 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,506 B`) · `compare.py` exit `0` |
| 24 | `generated/future-date-before-cutoff.json` | 5,516 | `VALIDATION` | `VALIDATION` | `FUTURE_WATCHED_DATE` (1 ns early) |
| 25 | `generated/genre-id-max.json` | 5,523 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,523 B`, `Int64.max`) · `compare.py` exit `0` |
| 26 | `generated/genre-id-schema-overflow.json` | 5,523 | `INVALID_STRUCTURE` | `INVALID_STRUCTURE` | `INTEGER_OVERFLOW` (`9223372036854776000`, `R-15`) |
| 27 | `generated/genre-omitted-null-pair.json` | 5,477 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,506 B`, legacy omitted notice) · `compare.py` exit `0` |
| 28 | `generated/int32-max.json` | 5,514 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,514 B`) · `compare.py` exit `0` |
| 29 | `generated/int32-overflow.json` | 5,514 | `INVALID_STRUCTURE` | `INVALID_STRUCTURE` | `INTEGER_OVERFLOW` (`2147483648`) |
| 30 | `generated/invalid-utf8.json` | 604 | `INVALID_UTF8` | `INVALID_UTF8` | `INVALID_UTF8_SEQUENCE` (`0xFF`) |
| 31 | `generated/leading-zero-collision.json` | 5,546 | `DUPLICATE_IDENTITY` | `DUPLICATE_IDENTITY` | `DUPLICATE_ALIAS_WITHIN_MEDIA` |
| 32 | `generated/leading-zero.json` | 5,508 | `ACCEPTED` | `ACCEPTED` | Authorized norm (`001399` → `1399`) · v3 (`5,506 B`) matches canonical `valid-v3-parity.json` via `compare.py` exit `0` |
| 33 | `generated/legacy-over-v3.json` | 14,481,824 | `ACCEPTED` | `ACCEPTED` | **D-02 Option A import-only** (100,001 ep in v2; v3 prefs ignored/defaulted; v3 export blocked with `episodesExceedV3Limit`) |
| 34 | `generated/numeric-exact.json` | 5,508 | `ACCEPTED` | `ACCEPTED` | Authorized norm (`9e0` → `9`) · Exportable v3 (`5,506 B`) · `compare.py` exit `0` |
| 35 | `generated/numeric-fraction.json` | 5,508 | `INVALID_STRUCTURE` | `INVALID_STRUCTURE` | `NON_INTEGRAL_NUMBER` (`9.5`) |
| 36 | `generated/numeric-id-max.json` | 5,671 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,671 B`, `Int64.max`) · `compare.py` exit `0` |
| 37 | `generated/numeric-id-overflow.json` | 5,671 | `VALIDATION` | `VALIDATION` | `INVALID_TMDB_IDENTIFIER` (`9223372036854775808`) |
| 38 | `generated/progress-at-limit.json` | 23,370,571 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`30,270,571 B`, 100k ep + 100k prog) · `compare.py` exit `0` |
| 39 | `generated/progress-over-limit.json` | 23,370,661 | `TOO_LARGE` | `TOO_LARGE` | `RECORD_LIMIT_EXCEEDED` (100,001 prog in v3) |
| 40 | `generated/series-runtime.json` | 5,504 | `ACCEPTED` | `ACCEPTED` | **D-02 Option A import-only** (series `1399` runtime `43` retained; v3 export blocked with `positiveSeriesRuntime`) |
| 41 | `generated/unicode-precision.json` | 5,508 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,508 B`, NFC/NFD & `-1ns`) · `compare.py` exit `0` |
| 42 | `generated/unsupported-artwork.json` | 5,538 | `ACCEPTED` | `ACCEPTED` | Authorized norm (`https://artwork.invalid/poster.jpg` → `null`) · v3 (`5,506 B`) matches canonical `valid-v3-parity.json` via `compare.py` exit `0` |
| 43 | `backup/reference/android-reference-full-v3.json` | 5,506 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,506 B`) · `compare.py` exit `0` · **Byte-identical to Android export** |
| 44 | `backup/reference/android-reference-minimal-v3.json` | 603 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`603 B`) · `compare.py` exit `0` · **Byte-identical to Android export** |
| 45 | `backup/reference/harness/full.json` | 9,519 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`5,506 B`) · `compare.py` exit `0` |
| 46 | `backup/reference/harness/minimal.json` | 820 | `ACCEPTED` | `ACCEPTED` | Exportable v3 (`603 B`) · `compare.py` exit `0` |

### Approved Android Divergences Recorded
1. **`generated/duplicate-member.json` (D-02):** Android's Gson lets the last duplicate key win (`ACCEPTED`); Swift rejects duplicate object members at every nesting level during strict parsing (`MALFORMED_JSON / DUPLICATE_OBJECT_MEMBER`).
2. **`generated/alias-resolved-rating-collision.json` (D-02 / D-03 / `R-03`):** Android validator accepts distinct aliases of one work targeting the same rating and aborts late in Room; Swift resolves all personal facts by canonical entity identity during validation and rejects early (`DUPLICATE_IDENTITY / DUPLICATE_PERSONAL_FACT`).
3. **Cross-alias abandonment (D-03 / `R-03`):** Swift validates `abandonedSeries` against resolved series membership rather than requiring identical literal alias spelling as `library`.
4. **Defensive parser limits:** Explicit nesting-depth (`64`), numeric-token (`1,024 B`), key-length (`8,192` UTF-16), unknown-key-per-object (`4,096`), and value-count caps protect against hostile inputs without narrowing the valid Bingee compatibility profile.

---

## 9. Independent `compare.py` Verification

Executed unaltered `python3 ios-bootstrap-v2/backup/expected/compare.py` against all `23` canonical v3 exports emitted directly by the native iOS Simulator Swift test run:
- **Lossless fixtures (`21/21`):** `compare.py <input> <swift_export>` exited `0` (`Portable facts match.`) on all 21 lossless fixtures (v1, v2, v3, boundary 50 MiB, 100k episodes, 100k progress, extended Unicode/nanos, `Int64.max` IDs & genre IDs, and both genuine Android references).
- **Noncanonical fixtures (`2/2`):**
  - `generated/leading-zero.json`: raw `compare.py` exited `1` (detecting `"001399"` vs `"1399"`); `compare.py` against documented canonical `valid-v3-parity.json` exited `0`.
  - `generated/unsupported-artwork.json`: raw `compare.py` exited `1` (detecting stripped `"https://artwork.invalid/poster.jpg"` → `null`); `compare.py` against documented canonical `valid-v3-parity.json` exited `0`.
- **Genuine Android production reference exports:** Re-encoding `android-reference-minimal-v3.json` (`603 B`) and `android-reference-full-v3.json` (`5,506 B`) at their original `exportedAt` (`2026-06-02T00:00:00Z`) produced **byte-for-byte identical** UTF-8 output (`identical == True` on both).
- **Scope caveat:** These results prove **codec + validator + canonical v3 writer** equivalence only; end-to-end database restore/export conformance (`CONF-A`–`CONF-F`) remains **PENDING** until M1.4 exercises real GRDB replacement and Android Room cross-machine handoff.

---

## 10. Large-Input Timing & Memory Measurements (Native iOS Simulator)

Measured directly inside `BingeeTests` (`BackupCorpusAndBoundaryTests.largeValidLegacyV2InputAndLargeV3PerformanceMeasurements`) on `iPhone 17` (`iOS 26.5`, `x86_64` simulator, Debug `-Onone` build — Release `-O` test target execution failed with exit 65 because Release disables `ENABLE_TESTABILITY` for `@testable import Bingee`, which is intentionally preserved):

| Run | Workload | Input Bytes | Acquire | Decode | Validate | Encode | Encoded Bytes | Total Import | Resident / Peak RSS |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| Run 1 (Python corpus) | `progress-at-limit` (100k ep + 100k prog, v3) | 23,370,571 B | 53.9 ms | 6,375.8 ms | 3,952.7 ms | 2,781.4 ms | 30,270,571 B | — | `rssBefore=194 MiB`, `rssAfter=306 MiB`, `peakRSS=460 MiB` |
| Run 1 (Python corpus) | `legacy-v2-150k` (150k ep + 150k prog, v2) | 34,017,294 B | — | — | — | *(blocked)* | — | 15,938.6 ms | *(same process peak `460 MiB`)* |
| Run 2 (Self-contained CI) | `progress-at-limit` (100k ep + 100k prog, v3) | 23,370,571 B | 52.4 ms | 6,250.7 ms | 3,612.7 ms | 2,505.1 ms | 30,270,571 B | — | `rssBefore=199 MiB`, `rssAfter=311 MiB`, `peakRSS=464 MiB` |
| Run 2 (Self-contained CI) | `legacy-v2-150k` (150k ep + 150k prog, v2) | 34,017,294 B | — | — | — | *(blocked)* | — | 13,912.9 ms | *(same process peak `464 MiB`)* |

- Note: `validate` time above includes exact canonical v3 encoded byte-size verification via zero-allocation `CountingByteSink`. `bytes-at-limit.json` (52,428,800 B) and the real 50 MiB writer ceiling block test (7,500 movies × 7,500-char overview ≈ 56 MiB) also passed within the same test process.

---

## 11. Native Build & Test Evidence

### 11.1 Clean Native Builds (`generic/platform=iOS Simulator`, `CODE_SIGNING_ALLOWED=NO`)

| Scheme | Config | Exit | Swift Warnings | Other Warnings | Result |
|---|---|---:|---:|---|---|
| `Bingee` | Debug | `0` | `0` | 1× expected `appintentsmetadataprocessor` (no `AppIntents.framework`) | **BUILD SUCCEEDED** |
| `BingeeWidgets` | Debug | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| `Bingee` | Release | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |
| `BingeeWidgets` | Release | `0` | `0` | 1× expected `appintentsmetadataprocessor` | **BUILD SUCCEEDED** |

### 11.2 Unit Test Runs (`BingeeTests`, `-parallel-testing-enabled NO`, `iPhone 17` `iOS 26.5`)

| Run | Command / Mode | Exit | Declarations | Individual Executions | Suite Breakdown |
|---|---|---:|---|---|---|
| Full `BingeeTests` (Python-generated corpus) | `xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug -destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624' -parallel-testing-enabled NO -only-testing:BingeeTests` (with `generate.py --boundary` dir) | `0` | `58/58` passed (`0` failed, `0` skipped, `0` expected failures) | `219` passed (`7` parameterized tests = `168` runs) | `BingeeBootstrapTests` `5/5` (`0.294s`), `PortableDomainTests` `9/9` (`0.043s`), `PortableTimeTests` `9/9` (`0.182s`), `PersistenceTests` `3/3` (`1.314s`), `PersistenceTransactionTests` `5/5` (`0.430s`), `PortableRecordTests` `5/5` (`0.725s`), `StrictJSONAndNumericTests` `7/7` (`0.076s`), `BackupWireAndGraphValidationTests` `6/6` (`0.038s`), `BackupExportAndEligibilityTests` `6/6` (`26.102s`), `BackupCorpusAndBoundaryTests` `3/3` (`112.407s`) |
| Self-contained CI corpus run (no env vars) | `xcodebuild test-without-building ... -only-testing:BingeeTests/BackupCorpusAndBoundaryTests` | `0` | `3/3` passed (`0` failed, `0` skipped) | `3` passed | Verifies CI self-contained deterministic vector generation matches all `46/46` `fixture-outcomes.json` byte counts, SHA-256 hashes, and outcomes (`109.290s`) |

- **UI tests:** Not re-run because M1.3 makes zero changes to UI views, widgets, or shared application composition (`AppContainer`, `BingeeApp`, `RootTabView`).
- **Pre-final-pass compile/test issues fixed during development (disclosed accurately):**
  1. `CanonicalBackupV3Encoder.swift`: `StaticString.withUTF8Buffer` is non-throwing; fixed by capturing thrown error outside closure.
  2. `StrictJSONReader.swift`: Swift 6 exclusivity error passing `&scratchKeyBytes`/`&scratchStringBytes` to mutating `self`; fixed via zero-copy `swap` with local scratch buffer.
  3. Test files: un-nested Swift Testing `#require` macro expansions (`recursive expansion of macro 'require'`) and fixed multiline whitespace mismatch in `BackupWireAndGraphValidationTests.identityGraphAliasResolutionCollisionsAndAbandonment` (which failed 1/22 in the initial run before the fix).
  4. An initial self-contained filter omitted `()` on a Swift Testing function name (`totalTestCount: 0` caught via `xcresulttool`) and was re-run at suite level (`3/3` verified); an exploratory Release `-configuration Release` test run exited `65` as expected due to `ENABLE_TESTABILITY = NO`.

### 11.3 Additional Hygiene Checks
- `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` → Exit `0` (`Verified 77 packaged files.`).
- `git -c core.autocrlf=false diff --check` → Exit `0`.
- Static SwiftData / unsafe concurrency audit (`import SwiftData|ModelContainer|PersistedMediaItem|@unchecked|nonisolated(unsafe)|@preconcurrency`) → `0` matches.

---

## 12. Remaining Limitations & Readiness for M1.4

- **Closed in M1.3:** `M1.05` (bounded acquisition + strict JSON parser + exact non-`Double` integer decoding), `M1.06` (versioned v1/v2/v3 wire decoding + semantic graph validation + UTC+14 cutoff + TMDB artwork allowlist + D-02 retention/eligibility diagnostics), and `M1.07` (canonical compact UTF-8 v3 writer + byte ceiling + lossless gating).
- **Partially covered (full closure remains PENDING in M1.4):**
  - `M1.08`: Headless `BackupImportPreview`, sealed `ValidatedBackupSnapshot`, and D-02 import-only diagnostics are complete; user confirmation flow, cancellation/stale-plan fencing, and transactional GRDB restore orchestration remain for M1.4.
  - `M1.11`: Complete 46-case codec/validator corpus + `generate.py --boundary` + independent `compare.py` verification are complete; persistence-backed restore/rollback/sentinel verification and cross-platform `CONF-A`–`CONF-F` remain for M1.4.
- **Explicitly deferred / PENDING:**
  - M1.4 atomic GRDB restore orchestrator, live GRDB snapshot export & file publication, and `CONF-A`–`CONF-F` cross-platform conformance (including macOS Xcode ↔ Windows WHPX Android handoff per D-04).
  - Final ARM64 / Xcode `27.2` verification (D-01) and older-OS **iOS 17 / iOS 18** runtime execution.
  - SwiftUI backup import/export screens, localized EN/IT confirmation & preview plurals, and Files/share sheet transport (M3).
- **Readiness Verdict:** **M1.3 (`M1.05`, `M1.06`, `M1.07`) COMPLETE.** The headless backup codec, strict validator, sealed snapshot/preview, D-02 eligibility evaluator, and canonical v3 writer are verified and ready for **M1.4 Atomic Restore, Live Export & Cross-Platform Conformance (`CONF-A`–`CONF-F`)**.
