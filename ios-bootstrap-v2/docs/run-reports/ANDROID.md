# Pinned Android execution

Revision `f204d8ec23f43b10d6500093676f83369b8bcaf2`. Source extracted from Git archive. Full source equality against archive after build. The only test additions in the build were the packaged Kotlin harness and two synthetic seed assets. Windows, Temurin JDK 21.0.12.1+1, Gradle 9.6.1, Android platform-tools 37.0.3. [Reproduction](../../backup/reference/harness/README.md)

## Host

`gradlew.bat --offline --console=plain spotlessApply spotlessCheck test lint assembleDebug assembleDebugAndroidTest` returned BUILD SUCCESSFUL. Spotless formatting applied to the additional test harness in the isolated copy. Lint reported 0 errors and 54 warnings. A fresh `gradlew.bat --offline --console=plain :app:testDebugUnitTest --rerun` returned BUILD SUCCESSFUL with 559 tests, 0 failures, 0 errors and 0 skips across 86 suites.

The standalone corpus probe ran the actual compiled Android codec and validator against 46 inputs, including two reference exports and generated 50 MiB, count, identity and temporal boundary cases. All outcomes matched expected categories. Both seed-to-writer semantic comparisons passed independently. The comparator detected mutations to one nanosecond, genre order, Unicode and rating. The three packaged TV Time inputs were checked for semantic equality with the synthetic JSON embedded in the passing pinned parser test. SQLite reproduced the text instant, rating constraint and calendar-join observations. [Corpus output](ANDROID_CORPUS.tsv) · [Outcomes](../../backup/expected/fixture-outcomes.json) · [Host SQL](HOST_SQL.md)

## Native

Targeted reference harness passed both cases on the fresh isolated API 37 AVD with network disabled. The tests each used distinct Room databases for production write and restore. The export path was used directly so the host could preserve its actual returned bytes. [Instrumentation output](ANDROID_REFERENCE.txt) · [Provenance](../../backup/reference/PROVENANCE.md)

The unfiltered run used ADB with the same fresh isolated API 37 target, after restoring Wi-Fi and cellular settings. Command `adb -s emulator-5584 shell am instrument -w -r com.cydoniancitizen.bingee.test/androidx.test.runner.AndroidJUnitRunner`. AndroidJUnitRunner recorded 457 tests, 456 passed, 1 failed, 0 skipped in 1,261.959 seconds. Both reference cases passed again. Room migrations, failure injection at every restore stage, timezone/ID/artwork round trips, TV Time store/ZIP tests and core UI regressions are in the per-test results. [Per-test results](ANDROID_INSTRUMENTATION.tsv)

`BackupViewModelTest#savingAndSharingExportRestorableUserData` timed out after 10,000 ms awaiting a coroutine operation in the full run. The exception did not identify which of its two waits expired. A targeted repeat with `-e class com.cydoniancitizen.bingee.feature.settings.BackupViewModelTest#savingAndSharingExportRestorableUserData` passed in 1.111 seconds on the same APKs and emulator. The full-run failure remains recorded. [Targeted retry](ANDROID_SAVE_SHARE_RETRY.txt)
