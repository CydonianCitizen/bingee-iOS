# M1.5b Android receiver

Use Android 1.3.1 build 12, commit `f204d8ec23f43b10d6500093676f83369b8bcaf2`, Room 9, writer v3, readers v1/v2/v3. Verify the ZIP and use immutable bootstrap V2 alongside it. Use synthetic data on an isolated, offline WHPX AVD. Pin validation to `2026-06-02T12:00:00Z` and civil day `2026-06-02` in UTC. Pass `2026-06-02T00:00:00Z` explicitly to the writer. Use en-US as the process locale and record the actual locale, timezone and tzdata. Imported language and layout settings are independent portable facts.

## Build and instrument

1. From the Android repository, run `git rev-parse f204d8ec23f43b10d6500093676f83369b8bcaf2^{commit}` and `git archive --format=zip -o reference-source.zip f204d8ec23f43b10d6500093676f83369b8bcaf2`. Hash the archive. Extract into a fresh directory, verify version/build and Room schema against the pinned source and bootstrap, and retain an untouched copy for source comparison.
2. Copy the immutable `backup/reference/harness/BootstrapReferenceTest.kt` into `app/src/androidTest/java/com/cydoniancitizen/bingee/data/importexport/`. Extend its test-only methods or add a sibling test class. Put the required fixtures under `app/src/androidTest/assets/m1-conformance/`. Record the exact test-only diff, harness and asset hashes, and verify `app/src/main` is byte-identical to the pinned archive.
3. Reuse the reference class's `BackupDataStore` constructor and production preference stores. Parse each input with `BackupJsonCodec.parse`, validate with `BackupValidator.validate(document, day, restoreNow)`, require a successful result for a positive case, then call `BackupDataStore.restore(plan)`. Exercise the production preview/confirmation and coordination seam where available for CONF-E/F. Use a unique file-backed Room database per route/profile, close/reopen it to demonstrate durability, and use real Room transactions. Seed identifiable old portable and technical rows and distinct preferences before the first restore. Verify the sentinel baseline independently.
4. Build and run with the pinned wrapper and SDK. For example, on Windows use `gradlew.bat --offline --console=plain spotlessCheck test lint assembleDebug assembleDebugAndroidTest`. Follow the bootstrap harness instructions for isolated APK installs and disabling network on the test AVD. Run `adb -s emulator-5554 shell am instrument -w -r -e class <fully-qualified-test-class> com.cydoniancitizen.bingee.test/androidx.test.runner.AndroidJUnitRunner`. Inspect the result and count before collecting files. Save outputs with `File(context.filesDir, name).writeBytes(...)` and retrieve via binary-safe `adb exec-out run-as com.cydoniancitizen.bingee cat files/<name>`, for example with Python `subprocess.check_output` and `Path.write_bytes`. Keep the original bytes.

## Routes and returned files

| Leg | Input profile files | Required Room actions | Return for each profile |
|---|---|---|---|
| CONF-B | `CONF-B/ios-origin-{minimal,full}-v3.json` | Restore over sentinels. Directly assert committed facts and offline queries, then close/reopen and assert again. | `conf-b-<profile>-room-assertions.json` and instrumentation log |
| CONF-C | `CONF-C/conf-c-android-origin-{minimal,full}-after-ios.json` | Restore into independent sentinel DB. Inspect, close/reopen, then repeat replacement and inspect again. Export after each commit. | `conf-c-<profile>-after-android-v3.json`, `conf-c-<profile>-repeat-v3.json`, assertion log |
| CONF-D | Original `CONF-B/ios-origin-{minimal,full}-v3.json` | In a separate DB, restore, inspect, reopen, repeat restore, inspect and export via `createPortableBackup(exportNow)`. | `conf-d-<profile>-after-android-v3.json`, `conf-d-<profile>-repeat-v3.json`, assertion log. iOS consumes the primary returned artifact in a fresh GRDB DB to finish CONF-D. |

Run immutable `backup/expected/compare.py` on each Android writer output against its input, repeat and, for CONF-C, the corresponding genuine Android original. Capture exact commands, exit codes and diffs. If a repeat differs, investigate and preserve both bytes. The two iOS-origin expected documents are independent facts. Their `portableFacts` object can be presented to the comparator in a canonical v3 envelope by `harness/verify-artifacts.py`. Use the DAO or direct SQL facts alongside that comparison.

## Independent assertions

Use `portableSnapshotDao().readSnapshot()`, direct Room SQL queries or the relevant DAO and preference stores. Assert all expected fields before export. Cross-reference local IDs through qualified external refs and parent rows. Do not compare platform-local IDs. Verify old portable rows and technical fixtures clear, device-local settings and synthetic credential presence survive and are absent from exports, and no refresh metadata was fabricated. Record `PRAGMA foreign_key_check` and `PRAGMA integrity_check` where available.

- For Android-origin, use the reference assertions and the immutable seed, then extend them to all wire fields including all 13 portable preference fields. Movie and series 1399 use distinct owners. Movie 1399 and series 1400 have facts outside membership. Confirm episode 100 belongs to season zero, season 12 is explicitly empty, season 31 is partial, and episode 311 has the expected release event. Check continuation set {1399} at the fixed civil date, per the original instrumentation.
- For iOS-origin, use both `expected/ios-origin-*-facts.json` files. Full profile includes movie aliases 1005501/5501/905501 and series aliases 5501/95501. Season and episode 5501 are separate referents. Resolve every membership, rating, progress and abandonment row to the correct owner. Assert exact instants including pre-epoch -1 ns and separate watched dates, edited rating endpoints, NFC/NFD code points, ordered genres including a legacy null pair and signed `Long.MAX_VALUE`, and `Int.MAX_VALUE` movie/episode runtime. Season 5512 is explicitly empty and season 5513 has unknown coverage. Check season zero and partial seasons 5521/5531. Verify all metadata, prefs and optional nulls against the independent facts.
- Query `releaseEventDao().observeActiveEvents(day)` and `libraryDao().observeContinueWatchingRows(MediaSource.TMDB, day)` as in the bootstrap. Record the observed qualified subjects, dates, eligibility and duplicates with the queried scope. For iOS-origin, verify movie 5501's dated release (its selected primary alias is 1005501) and test dated season/episode candidates against actual pinned query filters. Verify abandoned 5503 behavior. Keep the approved R-01 chronological, R-02 offline Details, R-07 coverage, R-08 generation fencing and R-11 event dedup dispositions separate from portable fact loss. Full CONF-G/H coverage belongs to later work.

## CONF-E and CONF-F

Follow the case lists and expected outcomes in `CONF-E/README.md` and `CONF-F/README.md`. Run the pinned production codec corpus and actual Room restore/rollback checks. Record which boundaries were only exercised by the JVM. Return case-by-case input hashes, validation classifications, committed rows and output hashes for positives, or direct pre/post equality evidence for rejections. Compare all tables and preferences after injected failures. Where the pinned production store exposes a different behavior from iOS D-02 or D-03, capture exactly what was retained, emitted or rejected and at which boundary. Report the observed behavior for disposition without modifying production.

## Parser differential

Run immutable `CorpusProbe.java` with Java 21, Gson 2.13.1 and Kotlin stdlib 2.3.21 against each file in `parser-differential/vectors.json`. Pass explicit paths to keep the metadata JSON out of the probe. For example, in PowerShell after building the debug classes:

```powershell
$fixtureDir = Resolve-Path '<handoff>/parser-differential'
$vectors = Get-Content -Raw (Join-Path $fixtureDir 'vectors.json') | ConvertFrom-Json
$inputs = @($vectors | ForEach-Object { Join-Path $fixtureDir $_.file })
$classes = 'app/build/intermediates/built_in_kotlinc/debug/compileDebugKotlin/classes'
$cp = "$classes;$gsonJar;$kotlinStdlibJar"
java -Xmx1g -Duser.timezone=UTC -Duser.language=en -Duser.country=US -cp $cp `
  '<bootstrap>/backup/reference/harness/CorpusProbe.java' @inputs
```

Return TSV, exits, JAR and input hashes, and comparison to `vectors.json`. Record Android results for all five original vectors and every control. Accepted original vectors indicate potential Swift compatibility narrowing pending owner disposition. Preserve D-02 and the current Swift bounds during this run.

Include a return manifest with all file sizes and SHA-256 values, exact commands and exits, test counts including failures/retries/skips, archive verification, runner OS/arch, emulator/API/WHPX/JDK/Gradle/SQLite/Room versions and controlled test context. Exclude credentials, device IDs unrelated to the test, personal databases and personal paths. Keep CONF-B/C/D and cross-platform E/F open until their required receiving paths and comparisons have run.
