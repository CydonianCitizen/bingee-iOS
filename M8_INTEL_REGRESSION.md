# M8 Intel regression · 2026-12-20

**NO-GO.** Synthetic data. HEAD `2735004961d3922a936eebacd8643d7b4cba727f` plus local Batches 01–06. Intel x86_64 macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2, GRDB 7.12.0 (92a554cd0d5e8d67cb18993c6054e73fe42c066c), deployment 17.0. Signed simulator 26.5. iPhone 17 EFA51C14-905F-4339-8D43-D3E4C129B624 and iPad A16 94A513A1-186A-461E-8421-D3126E503F89.

## Entry run

`git -c core.filemode=false diff -- Bingee BingeeTests BingeeUITests | shasum` gave 50cf7157abe6e084d7d1027143deceda49bfc48c. SHA-256 of per-file shasum -a 256 lines for existing regular files in git ls-files -co --exclude-standard order was f0ab7229156b3ffecd6d2f4d4977c737835236ecaaee7cb65fb249ad91f949cc. Commands below used /tmp/m8intel for both logs and derived data. Clean builds passed with zero warnings. Full serial Debug reached 300/300 Swift tests in 50 suites (886.445 s) and 12 UI passes through English restore. Session interrupted during UI execution. Temporary artifacts unavailable after resumption. No aggregate verdict.

Both scratch catalog syncs introduced the empty Localizable key. Both SettingsView.stringsdata files located it at line 744 column 82. The token prompt is deliberately blank. Changed only its Text initializer to verbatim, retaining the native SecureField, localized accessibility label and persistent heading.

## Corrected candidate

Tracked source diff 8d90f6337abe129e6484fd9521810dd4afc69602. SHA-256 of the 246-line build input manifest including untracked files is 1e152b6c47bcd68edf53f424eec8fc29181a28e592a489018f86bff3340a564b. Local evidence directory `docs/run-reports/m8-intel`. Generate the manifest from the repository root with

```sh
git ls-files -co --exclude-standard -z -- Bingee BingeeWidgets BingeeTests BingeeUITests Bingee.xcodeproj Config SharedUI SharedWidgets | python3 -c 'import sys,hashlib,pathlib
for f in sorted(set(sys.stdin.buffer.read().split(b"\0"))):
 p=pathlib.Path(f.decode())
 if p.is_file(): print(hashlib.sha256(p.read_bytes()).hexdigest(),p)'
```

Bootstrap 77/77 exact paths, sizes and SHA-256 against MANIFEST.json (SHA-256 eefeb4fba2a66c4474c9197f070d6745911598cbcad1c816980b689c60086c67). No bootstrap edits.

```zsh
d=$PWD/docs/run-reports/m8-intel
phone=EFA51C14-905F-4339-8D43-D3E4C129B624
pad=94A513A1-186A-461E-8421-D3126E503F89
common=(-project Bingee.xcodeproj -scheme Bingee -parallel-testing-enabled NO -jobs 3)
for c in Debug Release; do
  xcodebuild "${common[@]}" -destination "platform=iOS Simulator,id=$phone" -derivedDataPath "/tmp/m8final/$c" -configuration "$c" clean build
done
xcrun simctl bootstatus "$phone" -b
xcodebuild "${common[@]}" -destination "platform=iOS Simulator,id=$phone" -derivedDataPath /tmp/m8final/Debug -configuration Debug -resultBundlePath "$d/full.xcresult" test
xcrun simctl bootstatus "$pad" -b
filters=()
for t in PolishAppearance WatchedMovieActions M43RemoteDetails M52Statistics M41NativeSearchFlow MidnightTabs MaximumTextHomeAndDiscover DiscoverItalianDarkLargeType ItalianSearchScope ItalianPreviewExactTimeAndCancel M34SettingsBackupPreviewConfirmationAndRestore AppLaunchesAndEntersOfflineShell StoredLanguageOverridesSystemAtLaunch; do
  filters+=("-only-testing:BingeeUITests/BingeeUITests/test$t")
done
xcodebuild "${common[@]}" -destination "platform=iOS Simulator,id=$pad" -derivedDataPath /tmp/m8final/Debug -configuration Debug -resultBundlePath "$d/pad.xcresult" "${filters[@]}" test-without-building
```

All [release gates](M8_REMEDIATION.md#release-gates) remain open pending evidence and owner decisions. No ARM64 host or Android verification, commit, push or release.

## Results

Clean Debug and Release passed for app and widget with zero compiler warnings. For each configuration, copied both catalogs to scratch and ran `xcrun xcstringstool sync "$scratch"/*.xcstrings --stringsdata "/tmp/m8final/$c/Build/Intermediates.noindex/Bingee.build/$c-iphonesimulator/Bingee.build/Objects-normal/x86_64/"*.stringsdata`. Exact key sets and EN/IT payloads preserved, no empty key. Localizable 623 bilingual entries. AppShortcuts six keys including three pre-existing stale phrases with English source keys and Italian localizations only. No catalog edits.

Full serial Debug unit portion passed 300/300 in 50 suites (737.116 s).

UI 41/43 (4539.044 s, exit 65, full.xcresult). Statistics passed (270.619 s), as did localization, both restore flows, remote Details and Watched. Two first-run failures retained.

- testM63ColdNotificationTap, line 65. Wait started at 48.14 s. Recording 3043BFBA shows Home loading near 68 s, populated Home near 80 s and Paper Satellites by 93 s. Failure hierarchy 19B37AA4 has both details.movie.toggle_watched and details.remove_from_library. The synthetic tap eventually navigated after the deadline. No evidence of a lost route. Cause of delay unresolved. Kept the 30 s bound and all assertions.
- testPolishAppearance, line 1099. Recording 9F40815F shows the 0.80 normalized adjustment selecting Accessibility Large. The following layout moved the slider below the viewport during the corrective drag. Expected Extra Large. No assertion or timeout loosened.

First tablet invocation (pad.xcresult) timed out initializing Accessibility before test execution even after bootstatus. No test verdict. Returned the phone to shutdown, confirmed AccessibilityUIServer and testmanagerd on iPad.

## Slider test revision

Only BingeeUITests/BingeeUITests.swift changed since the clean app builds. Source diff cb4c768bc5953651f13232881ff63b03fa6d1f33, 246-file manifest SHA-256 f131c734ca057953dd1fb5c31c2e990915b05582667c4e58de79a3ae09d7634a. One direct drag between observed and requested detents using existing end margins, with scrolling before the gesture. Assert initial System Dynamic Type, hittability, slider value and displayed label for every size and reset. No corrective gesture.

Same tablet filters above with Debug test and tablet.xcresult passed 13/13 (1200.113 s). Includes Statistics, Watch Later and Watched actions, slider, Search, text sizes, Midnight, Italian preview, English restore and language override. Returned tablet to shutdown before phone verification.

**Final combined iPhone run.** Same unfiltered Debug command with final.xcresult. Exit 0. Swift 300/300 in 50 suites (743.440 s). UI 43/43 (3093.860 s). No retries, test skips or relaxed assertions. Statistics 179.116 s, PolishAppearance 310.117 s (tablet 230.969 s), unchanged M63 cold tap 27.331 s. The last result does not resolve the earlier timing failure. Keep that risk open. Slider and Statistics meet the combined-run and tablet checks for A2-F06 on 26.5. Existing measured thumb margins remain platform dependent. The tablet test build emitted an App Intents extraction warning for BingeeUITests, which has no AppIntents.framework dependency. Both clean product builds were warning-free. Recomputed the manifest after both runs, identical. Both catalog comparisons and 77 bootstrap checks passed again.

Reviewed tablet.xcresult captures exported with xcresulttool. Watched and Watched-Movie show bounded rows with adjacent dates and menus, a single action set and no empty backdrop gap. M41-03 shows two Search columns. UI01 shows Italian titles and Add at large type. Size-5 shows Accessibility Large. M43-Movie and M43-Offline show The Northern Passage, 2025, 112 min and loaded backdrop before and after the simulated refresh failure, with Favorite retained and Retry available. Missing backdrop and failed metadata refresh are separate from an actual failed image download. ArtworkM42Tests passed including corrupt cache eviction.

## Supplemental simulator checks

The normal UI harness creates a new UUID defaults suite and in-memory database each launch. To exercise persistence, created a disposable iPad A16 26.5 (A5E550AD-4662-43BC-B05F-9647C57E3E48). Simulator window access timed out. Ran two temporary XCTest methods in a separate project copy under /tmp/m8probe with identical app sources. Same Debug test command, derived data /tmp/m8probe-dd, probes.xcresult, only-testing BingeeUITests/BingeeUITests/testPersistentMidnightProbe and testWindowProbe. 2/2 (211.052 s), reported separately. Deleted only this disposable device after verification.

- Normal launch without test flags, Continue Offline, Your bingee → Settings → Appearance → Midnight, terminate and launch again. Home appeared and the picker reported “Theme, Midnight” (152.440 s).
- Synthetic M33 fixture, Your bingee → Watched, drag the native bottom-right window handle inward. Width changed from 820 to 375 pt. Movie 5 and its menu remained hittable (58.612 s). This covers a narrow window, not simultaneous app interaction.

## Unresolved

M63 cold tap latency remains unexplained. No exhaustive language × size × appearance or contrast matrix, independent failed-image transport screenshot, simultaneous split-screen workflow, user wrong-file study or hardware verification. A1-F13, physical VoiceOver, older runtimes, target host, M7 runtime and system integrations, Android parity, D-05 signing and privacy report, owner decisions and release authorization remain open. No changes to wire, dependencies, catalogs or deployment targets.
