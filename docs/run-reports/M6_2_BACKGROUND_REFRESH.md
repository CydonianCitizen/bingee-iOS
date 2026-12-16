# M6.2 · Native background refresh and fair rotation

M6.04 · 2026-12-15 · Local working tree based on `8ecd9204e04816bfc617df06816c7bfa818ee6a8`. Implementation builds on the existing uncommitted M4–M6.1 changes.

## Shared coordinator

- [CalendarRefresh.swift](../../Bingee/Data/TMDB/CalendarRefresh.swift) runs the existing three-worker structured calendar flow for either cohort. The manual action still includes library members and favorites and checks every relevant season. Automatic work uses the bounded library cohort. The two calendar modes share admission, so a second batch cannot claim during an active one.
- [MetadataRefreshCoordinator.swift](../../Bingee/Data/TMDB/MetadataRefreshCoordinator.swift) uses the existing credential snapshots and TMDB adapters. The canonical owner and season identify equivalent in-flight work. An automatic operation skips an existing Details claim. A compatible Details consumer can join an automatic flight and keep its network request when the automatic consumer expires. When Details alone owns the response, publication uses its original strict fence.
- Generation, language, credentials and revision are checked through reconciliation. The M4.4 contiguous revision proof admits sibling commits from the same calendar run. Outside writes still break that proof. A member must still be a member at automatic request admission and write. The existing [metadata transaction](../../Bingee/Data/Persistence/PersonalTrackingStore+Metadata.swift) preserves personal facts, handles explicit episode coverage and updates freshness and canonical release events. It records the existing Home calendar success marker for each committed automatic operation, including a commit followed by expiration. The existing GRDB observations refresh Home and Release Center. The provider receives only TMDB metadata requests for the selected references and language.

## Claims, rotation and retries

[BackgroundRefreshPlan.swift](../../Bingee/Data/Persistence/BackgroundRefreshPlan.swift) selects at most 20 distinct local library owners including abandoned series. Favorite-only titles and ordinary cached results are outside this cohort. Ordering uses missing attempts first, then oldest attempt with exact nanoseconds. Detail freshness breaks ties with absent, future or wrong-language stamps placed before usable stamps, then oldest usable stamp first. Source is fixed to TMDB, and literal external ID then media type break remaining ties. The entire claim commits before network dispatch, so a failing, cancelled or interrupted batch advances rotation.

A series uses the reconciled summary for each season number and retains unmatched rows. The same civil-date and cache rules used by manual refresh cover specials, missing or stale episode cache, language mismatch, premieres from today minus seven onward, and episodes with today, future or unknown dates. The highest recent or upcoming season takes the priority slot, with the highest unfetched season as fallback. The other eligible positions rotate in numeric order starting after the cursor and wrapping once. With no priority, both slots rotate. The selected positions are recorded before season requests, and the last position becomes the cursor. A priority of 4 and cursor of 2 yields [4, 3], followed by [4, 1].

[AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift) adds `v6_background_refresh` with two local tables:

- `background_refresh_titles` records the title attempt and the first and last positions of the last claimed season batch. It is keyed by local media ID with cascading deletion.
- `background_refresh_schedule` records regular and retry due dates, the attempt number and a provider cooldown. Claiming a batch arms recovery before remote execution. Finishing a terminal outcome disarms it. A terminated process leaves the claim and recovery eligibility durable, and the next run plans again in fair order.

The existing [restore cleanup](../../Bingee/Data/Persistence/PortableStore.swift) clears the schedule and calendar marker and deletes the title claims with their owner rows. [Restore validation](../../Bingee/Data/Persistence/PortableStoreSnapshotIO.swift) checks technical emptiness before commit. Export still extracts the existing portable graph and contains no scheduler state or credential material.

The regular scheduling target is about 24 hours. Total transient failures can replan after 30 minutes and then 60 minutes, for at most three attempts in the cycle. This follows the pinned Android worker policy for partial success and bounded transient retry. HTTP 429 and applicable 503 Retry-After headers from the existing [TMDBClient](../../Bingee/Data/TMDB/TMDBClient.swift) set a durable lower bound. On a credential rejection or provider cooldown, the coordinator stops replacing finished workers and skips remaining season work as workers observe the condition. Already active work can finish. Missing tokens, authorization rejection, malformed payloads and permanent failures have no accelerated retry. A total failure containing a permanent failure waits for the regular schedule so retries cannot repeat that failure in a small cohort. A Keychain read failure can use the bounded temporary path. [Pinned title and season planner](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/calendar/RoomBackgroundRefreshPlanner.kt) · [Pinned retry worker](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/background/CalendarRefreshWorker.kt).

## Apple lifecycle

[BingeeApp.swift](../../Bingee/App/BingeeApp.swift) registers `com.cydoniancitizen.bingee.calendar-refresh` once during launch. [Bingee-Info.plist](../../Config/Bingee-Info.plist) declares the permitted identifier and `fetch` mode. [BackgroundRefreshLifecycle.swift](../../Bingee/App/BackgroundRefreshLifecycle.swift) runs from the application coordinator without depending on a view. It checks pending requests and replaces a request with the same identifier when durable eligibility changes. Submission errors are logged without credential or provider data and leave the app usable. `earliestBeginDate` sets a lower bound. iOS determines if and when the task runs. [Choosing background strategies](https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app) · [Apple sample](https://developer.apple.com/documentation/BackgroundTasks/refreshing-and-maintaining-your-app-using-background-tasks).

The native handler installs expiration before starting work. Expiration cancels the worker and its group, invalidates the cancelled consumer synchronously, and drains network and queued writes when the task was the last owner. A still-valid Details consumer can complete its own request. Already committed metadata and claims remain durable. A lock arbitrates expiration and completion. The native task is completed once, with failure on expiration or total failure, and with success for a valid committed subset or a handled no-work invocation. Partial progress remains visible in Home through the existing last-success presentation. Repeated active-scene events coalesce and evaluate the same persisted due date off the UI path. The existing manual action, English and Italian UI and notification preferences are reused without new controls.

## Local verification

Local Intel host, macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2 in Swift 6 mode, GRDB 7.12.0. iPhone 17 Simulator with iOS 26.5 (23F77). Fixture provider responses, test clocks, fake scheduler and expiration are synthetic.

```zsh
phone=(-destination 'platform=iOS Simulator,name=iPhone 17')
debug=(-scheme Bingee -derivedDataPath /private/tmp/BingeeM41DD -disableAutomaticPackageResolution)
release=(-scheme Bingee -derivedDataPath /private/tmp/BingeeM41ReleaseDD -disableAutomaticPackageResolution)
xcodebuild "${debug[@]}" "${phone[@]}" -configuration Debug build
xcodebuild "${release[@]}" "${phone[@]}" -configuration Release build

tests=()
for suite in BackgroundRefreshM62Tests MetadataRefreshM43Tests CalendarM44Tests ReleaseCalendarM61Tests HomeM32Tests MetadataM24Tests ReleaseEventIndexR3Tests BackupOperationalRestoreTests BackupConcurrencyAndLiveExportTests PersistenceTests MediaIntegrityR2Tests TMDBClientTests TMDBProviderM41Tests; do
  tests+=("-only-testing:BingeeTests/$suite")
done
xcodebuild "${debug[@]}" "${phone[@]}" -parallel-testing-enabled NO test \
  -collect-test-diagnostics never "${tests[@]}"
xcodebuild "${debug[@]}" "${phone[@]}" -parallel-testing-enabled NO test-without-building \
  -collect-test-diagnostics never \
  '-only-testing:BingeeTests/BackupImportAcknowledgementTests/originalIA01VectorRequiresAcknowledgementAndPreservesAllFacts()'
xcodebuild "${debug[@]}" "${phone[@]}" -parallel-testing-enabled NO test-without-building \
  -collect-test-diagnostics never -only-testing:BingeeUITests/BingeeUITests/testM62ForegroundCalendarRefresh
git diff --check
```

Debug and optimized Release app/widget simulator builds passed. Inspection of both built app bundles confirmed `com.cydoniancitizen.bingee.calendar-refresh`, `UIBackgroundModes = [fetch]`, app ID `com.cydoniancitizen.bingee` and minimum OS 17.0. Both embedded `com.cydoniancitizen.bingee.widgets` extensions contained their executables and reported minimum OS 17.0. Xcode logged skipped AppIntents metadata extraction.

The final focused regression run passed 65/65 Swift Testing declarations including all 11 [M6.2 test declarations](../../BingeeTests/Persistence/BackgroundRefreshM62Tests.swift) with 19 cases. Test execution was 8.804 seconds. The selection covers M4 Details and manual refresh, M6.1 release projections, TMDB errors, transactional metadata, migrations and backup/restore. The first broader run found two pre-v6 table counts in the original large restore sentinel. The schema inventory now includes both new empty technical tables. The corrected restore sentinel passed separately in 53.487 seconds. The immutable bootstrap manifest matched 77/77 and `git diff --check` passed.

[The foreground smoke test](../../BingeeUITests/BingeeUITests.swift) passed on iPhone 17 in 33.820 seconds. It launches the real app and native registration path with a synthetic library and provider, observes the Home timestamp without pressing Refresh, backgrounds and reactivates the app, then exercises the existing manual action. This verifies app lifecycle wiring and foreground fallback on the simulator. The expiration tests inject the task boundary. Actual iOS scheduler delivery is pending on hardware.

Local result bundles are `/tmp/m62-regression-final.xcresult`, `/tmp/m62-smoke-final.xcresult` and `/tmp/m62-restore-sentinel.xcresult`. Build logs are `/tmp/m62-debug-current.log` and `/tmp/m62-release-current.log`.

## Physical-device procedure · pending

Use a disposable device install and a synthetic library with over 20 members, a series with four relevant seasons and a few favorite-only titles. Add a validated test credential through the existing settings. Record the OS build, system settings, actual delivery times, outcome and resulting local markers. Keep credential material out of captures and logs.

| Scenario | Check |
| --- | --- |
| Normal opportunistic execution | With Background App Refresh enabled, move the app to the background and observe actual deliveries across regular opportunities without a debugger. The persisted cohort rotates, Home only advances its timestamp for committed metadata, and the task request remains eligible at a future opportunity. Record deliveries if observed. |
| Background App Refresh disabled | Disable it, background the app and check for no observed automatic delivery. Confirm due work can run after opening the app and local pages remain available. Record submission errors if observed. |
| Low Power Mode | Enable it and repeat the observation. Record actual behavior and confirm no reliance on delivery for local functionality. |
| Force quit | Swipe the app away, check whether delivery is suppressed, then relaunch and check the due foreground path. |
| Locked device and Keychain | Check a locked device after first unlock, then a rebooted device before first unlock where delivery is observable. The existing token is device-only and accessible after first unlock. If Keychain data is unavailable, confirm no metadata request occurs, then unlock and check a subsequent eligible run. |
| Expiration | On a Debug install use an Xcode BackgroundTasks delivery and expiration simulation with a controlled slow provider. Exercise expiration before any commit and after one commit. Confirm exactly one completion, preserved claims and commits, and no late automatic write. Record this as debugger-injected lifecycle evidence. |
| Process termination and restart | Terminate the process after observing a durable claim and before finishing the batch. Restart, inspect due eligibility, and confirm the next batch resumes rotation with the persisted season cursor. Record the termination mechanism used. |
| Foreground fallback | Let work become due, open the app and switch repeatedly between active and inactive states. Verify one bounded batch, responsive local UI, manual refresh and retained rows when credentials or network are unavailable. |

Filter Console by subsystem `com.cydoniancitizen.bingee` and category `CalendarRefresh` to identify delivery, completion and submission events. For injected expiration, follow Apple's device-only debugger procedure using `com.cydoniancitizen.bingee.calendar-refresh` after a successful submission. Use a breakpoint before reconciliation for the first case and at the next request after a known commit for the second. [Apple debugger procedure](https://developer.apple.com/documentation/backgroundtasks/starting-and-terminating-tasks-during-development).

Physical-device execution, delivery timing and acceptance are pending. The workspace and pinned Android tree did not contain the separate files named `03-domain-contract.md` and `09-platform-differences.md` or a separately labeled SYS-02 checklist. The implementation uses the immutable DOMAIN, risk and conformance references plus the pinned planner, coordinator and worker. Cross-platform CONF-G remains open. M6.05 and the M8 independent release audit are subsequent work.
