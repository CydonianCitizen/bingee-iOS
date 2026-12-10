# Reproduce the synthetic reference exports

Requirements are JDK 21, SDK with compile platform 36.1, Gradle wrapper dependencies and a fresh isolated Android emulator with API 33 or later. This run used Android 17 API 37. The test target has the ordinary application ID. Use a fresh AVD or explicitly isolated test device with no personal app. The harness is test-only and does not change production code.

From a checkout containing commit f204d8ec23f43b10d6500093676f83369b8bcaf2, archive that revision to a fresh directory, extract, and set Android SDK discovery normally through ANDROID_HOME or a private local.properties. Use the source in this directory.

```sh
git archive --format=zip -o reference-source.zip f204d8ec23f43b10d6500093676f83369b8bcaf2
unzip reference-source.zip -d reference-source
harness=/path/to/ios-bootstrap-v2/backup/reference/harness
cd reference-source
mkdir -p app/src/androidTest/assets/bootstrap
cp "$harness"/minimal.json "$harness"/full.json app/src/androidTest/assets/bootstrap/
cp "$harness"/BootstrapReferenceTest.kt app/src/androidTest/java/com/cydoniancitizen/bingee/data/importexport/
./gradlew --offline --console=plain spotlessCheck test lint assembleDebug assembleDebugAndroidTest

serial=emulator-5554
adb -s "$serial" shell getprop ro.build.version.sdk
adb -s "$serial" shell getprop ro.build.version.release
adb -s "$serial" shell getprop persist.sys.timezone
adb -s "$serial" shell date -u
adb -s "$serial" install app/build/outputs/apk/debug/app-debug.apk
adb -s "$serial" install app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb -s "$serial" shell svc wifi disable
adb -s "$serial" shell svc data disable
adb -s "$serial" shell am instrument -w -r -e class \
  com.cydoniancitizen.bingee.data.importexport.BootstrapReferenceTest \
  com.cydoniancitizen.bingee.test/androidx.test.runner.AndroidJUnitRunner
for profile in minimal full; do
  name=android-reference-$profile-v3.json
  adb -s "$serial" exec-out run-as com.cydoniancitizen.bingee cat "files/$name" > "$name"
done
```

Assert `OK (2 tests)` before extracting. Use binary-safe output capture. On Windows use `gradlew.bat` and Python `subprocess.check_output` with `Path.write_bytes` for ADB bytes. PowerShell text output operators can alter bytes depending on version. Compare SHA-256 with the package checksum file. For full suite, restore network to its starting state and omit the `-e class` filter. [Provenance](../PROVENANCE.md) · [Checksums](../SHA256SUMS)

## JVM corpus probe

`CorpusProbe.java` invokes the compiled pinned production reader and validator at 2026-06-02T12:00:00Z with local day 2026-06-02. Build the debug classes, supply the classes directory (AGP path `app/build/intermediates/built_in_kotlinc/debug/compileDebugKotlin/classes`) and resolved Gson 2.13.1 and Kotlin stdlib 2.3.21 jars on the classpath. Launch with Java 21 and `-Xmx1g` against `backup/fixtures`, the boundary generator output folder, and the two reference files or directory. It reports name, result and byte size. This probe exercises codec and graph validation only. [Fixture instructions](../../fixtures/README.md)
