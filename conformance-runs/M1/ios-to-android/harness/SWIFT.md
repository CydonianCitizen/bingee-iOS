# Reproduce Swift artifacts

Run from the iOS checkout at the source state recorded in `../SOURCE_PROVENANCE.md`. The current checkout already has the conformance suites under `BingeeTests/Conformance`. The included copies in `swift/` provide the exact sources used. They depend on the existing production core, test fixtures and M1 sentinel and boundary helpers. Verify the source SHA-256 manifest and the immutable bootstrap before running.

On a host with an available iOS simulator use the real test target. Choose an isolated iOS simulator and a fresh output directory accessible to its test runner.

```sh
export TZ=UTC LC_ALL=en_US.UTF-8
export TEST_RUNNER_BINGEE_CONFORMANCE_OUT_DIR=/absolute/path/to/empty/output
xcodebuild test -project Bingee.xcodeproj -scheme Bingee -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO \
  -testLanguage en -testRegion US -only-testing:BingeeTests
```

The app-hosted test runner emits route files through the `BINGEE_CONFORMANCE_OUT_DIR` environment variable. `TEST_RUNNER_` forwards it specifically to the Xcode runner. The tested portable language is set per profile and the restore clock and timezone are injected in Swift. The iOS-origin source creates fresh file-backed GRDB databases, commits preference-only or full row data, checks the source, then exports using the production service. For full, a second transaction edits two previously inserted ratings using existing transactional persistence and validated rating values. M2 rating and other tracking mutation use cases remain future work.

The macOS fallback compiles unchanged persistence, backup and domain sources from the checkout into a test-only SwiftPM target. It archives the pinned GRDB Git revision locally and does not resolve remote dependencies. For the host fallback, use the GRDB checkout from Xcode DerivedData or any local Git checkout with the pinned revision.

```sh
handoff=conformance-runs/M1/ios-to-android
bash "$handoff/harness/run-macos.sh" "$PWD" /path/to/GRDB.swift \
  /absolute/path/to/empty/build /absolute/path/to/empty/output \
  --skip grdbTemporaryDatabaseIsolationAndContainerWiring
python3 "$handoff/harness/verify-interruption.py" /absolute/path/to/build
python3 ios-bootstrap-v2/backup/fixtures/generate.py --boundary /absolute/path/to/generated
python3 "$handoff/harness/verify-artifacts.py" "$handoff" ios-bootstrap-v2 /absolute/path/to/generated
```

The excluded test opens the user's default app DB path. The file-backed isolated foundation, domain, persistence, codec, restore, export and conformance suites still run on the fallback. See the actual runtime and test evidence in `../verification/`. This host run supplements iOS simulator evidence from M1.4.

The fallback launcher compiles the original string catalog into its test-only host bundle. This is required for `Bundle.main` localization tests. The initial standalone regression run lacked those compiled resources. The packaged launcher includes them, and the focused retry passed.
