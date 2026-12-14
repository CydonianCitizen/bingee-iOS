# M3.2 · Native Home and Continue Watching

2026-12-14 · M3.05 only · base `328a865c66fc60e612f17e5eaee7b1633c997606` plus the uncommitted M2 and M3.1 working tree. macOS 27.2.1 (26B131), Apple Silicon arm64, Xcode 27.2 (27B52), Swift 6.4.2, GRDB 7.12.0. Deployment target 17.0. Simulator runtime 27.2.

## Before Home

On iPhone 18 Pro, 11/11 Swift tests (FoundationM31Tests and TMDBClientTests) and 3/3 BingeeUITests passed before the first Home edit. Onboarding showed a secure field and rejected empty input. Offline skip entered the shell. Search, Your bingee, Settings, retained tab stacks, back navigation and Italian launch passed. The simulator Keychain tests used isolated services with synthetic values and stubbed transport for save, rejection, replacement, revalidation and removal races. The Settings UI check covered offline status. Earlier iPhone 17 preparation and iPhone 18 Pro test-manager connections failed before assertions. The successful retry used the existing ARM64 build and the explicit iPhone 18 Pro destination.

[Onboarding in light mode](M3_2-evidence/Onboarding-light.png) · [Settings in dark mode](M3_2-evidence/Settings-dark.png) · [Original shell](M3_2-evidence/Shell-dark.png) · [Italian shell](M3_2-evidence/Shell-light-it.png)

### Private owner check remains pending

Run Bingee normally in Xcode without test arguments, tracing or recording. Copy the API Read Access Token from your TMDB API settings privately. Paste just its value into the secure field on onboarding or under Your bingee → Settings, then choose **Validate and save**. Confirm configured status after relaunch and use the revalidation control while online. Confirm local navigation still works offline. Remove the credential only if intended. Keep the token out of chat, screenshots and logs.

## Implementation and boundaries

- `Bingee/Data/Persistence/PersonalTrackingStore+Home.swift` observes a single GRDB read through M2's refreshable observation. `PersonalTrackingStore+CollectionsAndContinueWatching.swift` exposes its existing snapshot reader internally so Home can use the same civil day, transaction, generation and revision for both sections. Older coordinates and equal snapshots are suppressed. Rendering and changing Summary/All do not execute SQL.
- DOMAIN-CALENDAR-001/003 and F-03 govern the local subset. The query gates existing events by membership, partitions by the local media owner across aliases, and selects today, then nearest future, then most recent past. Episode airings beat same-day premieres. Available includes today. The bootstrap leaves numerical limits open and the pinned Android source was unavailable through GitHub. The provisional iOS window spans day −7 through +30 inclusive. Summary shows up to three per group. All expands the same ranked identities. No new parity claim.
- `Bingee/Features/Home/HomeView.swift` renders loading, retry, empty sections, an adaptive shelf and release groups. The displayed entry goes directly to M2 with exact revision required. Only a successful insertion can supply the conditional Undo token. A rejected operation never invokes a compensating write. Native controls use system navigation and toolbar styling, semantic colors, scalable fonts and accessibility focus for feedback. There is no custom animation. English and Italian text lives in `Bingee/Resources/Localizable.xcstrings`.
- `Bingee/App/RootTabView.swift` owns typed title and episode paths with qualified references and a labelled unfinished destination. A changed stable generation resets paths, replaces Home state and refreshes projections. SwiftUI tasks own observation and action lifetimes. The existing app lifecycle covers foreground, significant time, day and time zone changes.
- `Bingee/App/BingeeApp.swift`, `Bingee/App/AppContainer.swift` and `Bingee/Data/Persistence/HomeFixture.swift` provide an opt-in Debug UI fixture in an isolated in-memory database with a frozen 2026-12-14 noon UTC clock. Synthetic titles, aliases, viewings and dates are independent of credentials and the personal library. `BingeeTests/HomeM32Tests.swift` and `BingeeUITests/BingeeUITests.swift` exercise the projection and native controls.

## Scope still open

Personal-token verification, older OS runtime execution, physical devices, VoiceOver listening, accessibility-size and Reduce Motion device walkthroughs remain pending. Day change uses an injected clock and notification tests, without a wall-clock midnight wait. Replacement uses the database replace boundary and shell tests. Full Details, Search, Discover, remote refresh, image loading and the M6 calendar remain outside M3.05. Refresh rereads local data only. No success timestamp is shown. D-01.5 and outstanding M1 checks, M2.10, M2.A3, CONF-G/H and D-04.4(h) remain open.

## Reproduction and results

Use distinct result bundles for the runs. Initial Debug compilation used the iPhone 17 destination. After simulator preparation failed the smoke run used the built products on iPhone 18 Pro. The following commands show the successful destination and focused selection, omitting temporary log redirection and result bundle names.

```sh
phone=41A3A2D2-64A3-4B7C-BA6F-73DDC11E9D88
pad=1EE1619A-4790-4C1D-BF24-A1845A8E57CF
common=(-scheme Bingee -derivedDataPath /private/tmp/Bingee32 -parallel-testing-enabled NO -disableAutomaticPackageResolution)
iphone=(-destination "platform=iOS Simulator,id=$phone")
smoke=(-only-testing:BingeeTests/FoundationM31Tests -only-testing:BingeeTests/TMDBClientTests -only-testing:BingeeUITests/BingeeUITests)
# Before the Home edits
xcodebuild "${common[@]}" "${iphone[@]}" test-without-building "${smoke[@]}"
# M3.05
xcodebuild "${common[@]}" "${iphone[@]}" build -configuration Debug -jobs 4
xcodebuild "${common[@]}" "${iphone[@]}" test -jobs 4 "${smoke[@]}" \
  -only-testing:BingeeTests/HomeM32Tests -only-testing:BingeeTests/PersonalTrackingM22Tests \
  -only-testing:BingeeTests/CollectionsAndContinueWatchingM23Tests \
  '-skip-testing:BingeeTests/CollectionsAndContinueWatchingM23Tests/largeLibraryProjectionMeasurementsAndExplainQueryPlanEvidence()'
xcodebuild "${common[@]}" -destination "platform=iOS Simulator,id=$pad" test-without-building \
  -only-testing:BingeeUITests/BingeeUITests/testHomeOffline
xcodebuild "${common[@]}" "${iphone[@]}" build -configuration Release -jobs 2
# For each UI run with -resultBundlePath
xcrun xcresulttool export attachments --path "$bundle" --output-path "$attachments"
```

iPhone 18 Pro Debug build passed. Final `prohome.xcresult` passed 34 Swift tests across five suites and 4 UI tests. The UI test entered the typed episode boundary, returned, marked S1 E3, saw S1 E4, undid the mark, saw S1 E3 again and expanded All to find the fourth release. The other UI tests covered the empty database. The Swift tests covered alias and membership gating, day ordering, time changes, committed observation, rollback, stale mark, rejected Undo and replacement. The first UI run showed low dark-mode button contrast. The final capture confirms black text on yellow.

| iPhone 18 Pro | Light | Dark |
| --- | --- | --- |
| Populated | [Home](M3_2-evidence/Phone-Home-light.png) | [Home](M3_2-evidence/Phone-Home-dark.png) |
| Empty | [Italian](M3_2-evidence/Phone-Shell-light-it.png) | [English](M3_2-evidence/Phone-Shell-dark.png) |
| Smoke regression | [Onboarding](M3_2-evidence/Phone-Onboarding-light.png) | [Settings](M3_2-evidence/Phone-Settings-dark.png) |

[Undo after the committed mark](M3_2-evidence/Phone-Home-Undo.png)
