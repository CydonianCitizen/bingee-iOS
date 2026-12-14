# Source provenance

The checkout opened clean on iOS HEAD `8e021533384a845cccb96520cf6392b0917574dd`. This checkout already includes the M1.0–M1.4 production changes and the draft M1.5a Swift suites. M1.4's historical report records its own then-uncommitted tree against the prior commit. The current run verifies the listed M1.4 implementation/test hashes against the current files. No Swift production or test source was edited for this handoff. The working-tree delta consists of handoff material and reporting.

`verification/SOURCE_SHA256SUMS` records actual file bytes for app, persistence, backup, tests, configuration, Xcode project/schemes, SwiftPM lockfile, prior M1 reports, harness sources, independent expectations and immutable reference inputs. See `verification/git-head.txt`, `git-status.txt`, `git-source-status.txt`, `source-working-tree.diff`, `untracked-source-inventory.txt`, and `host-matching-source-files.txt` in the same directory. The status was captured during packaging, before the final archive verification. Reproduce from a matching source tree using `shasum -a 256 -c conformance-runs/M1/ios-to-android/verification/SOURCE_SHA256SUMS`.

| Component | Observed |
|---|---|
| Execution host | macOS 26.7.3 (25G342), x86_64 |
| Toolchain | Xcode 26.5 (17F42), Swift driver 1.148.6, Apple Swift 6.3.2 (`swiftlang-6.3.2.1.108`, clang `2100.1.1.101`), Swift 6 language mode |
| SDKs | macOS 26.5 for host execution and iOS Simulator SDK 26.5 (23F73) installed |
| Simulator | iPhone 17 target `EFA51C14-905F-4339-8D43-D3E4C129B624`, iOS 26.5 23F77 from M1.4. Current CoreSimulator session was unavailable. |
| SQLite / GRDB | Runtime `sqlite_version()` 3.51.0, GRDB 7.12.0 pinned to `92a554cd0d5e8d67cb18993c6054e73fe42c066c` from the official lockfile and cached Git checkout |
| Clocks | `2026-06-02T00:00:00Z` export, `2026-06-02T12:00:00Z` restore, civil validation day `2026-06-02`, UTC injected |
| Locale / zone | Process env `TZ=UTC`, `LC_ALL=en_US.UTF-8`. Foundation reported `GMT`, `en_001`, tzdata `2026f`; host wall clock Pacific (PST, UTC−08:00). The portable codec is locale-independent. Xcode invocation requested en-US. |
| Android origin | Pinned Android 1.3.1 build 12, `f204d8ec23f43b10d6500093676f83369b8bcaf2`, Room 9, writer v3, readers v1/v2/v3. Evidence from genuine Android 17 API 37 exports already packaged in bootstrap V2. Android receiving runs are pending. |

`verification/commands.log` records the execution commands with workspace paths abbreviated. `verification/native-test-summary.json` distinguishes historical iOS simulator evidence from current native macOS execution. The `CONF-A/ios-runtime.json` name comes from the test harness and its contents record the actual macOS runtime. The two Xcode attempts failed to access CoreSimulator and Xcode package caches inside the sandbox. The host runner builds the same production Swift core and pinned GRDB, loads its Swift Testing bundle in a test-only executable, and uses isolated test databases. Apple Keychain writes were unavailable in this run. The report retains the earlier iOS evidence for device-local boundaries and records the current recheck limitation.
