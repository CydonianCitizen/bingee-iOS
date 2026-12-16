# M6.4 · Calendar and notification system integration

M6.08 verifies the local Swift integration delivered in M6.01–M6.07. Verification started from HEAD `8ecd9204e04816bfc617df06816c7bfa818ee6a8` with the prior milestones in the working tree. The [milestone report](M6-report.md) consolidates the acceptance status and device procedure.

## Calendar cohorts and sealed CONF-H

Each path uses the canonical movie release, parent-qualified season premiere and parent-qualified episode airing. SQLite uniquely indexes each release subject. Home and Center share the event decoder. Dispatch queries the same rows and derives stable external delivery identities. Refresh selects work by qualified title identity and updates the events in the metadata transaction.

| Path | Eligibility and verification |
| --- | --- |
| Home release calendar | Dated library members, including abandoned members, from civil day −7 onward. Today, Upcoming and Recent share the same identities. Summary picks one release per owner with the three-row preview per group. All includes every eligible event. |
| In-app Notification Center | Non-abandoned member series, including Watch Later, Watching and Watched. Upcoming +1…+30, Today, This Week −1…−7 and Earlier −8…−30. Available offline independently of categories and system permission. |
| Manual metadata refresh | Library union favorites, including abandoned members. Cached and untracked titles outside that union are excluded. Stale and missing, near-window, future or undated season data can be refreshed, including specials. Limits and partial success use the M4.10 coordinator. |
| Automatic metadata refresh | Due library members, including abandoned members, ordered by least recent attempt. Freshness, provider cooldown, bounded retries and title and season rotation constrain the work. Favorite-only titles stay outside this cohort. |
| Notification dispatch | Library movies and non-abandoned member series, filtered by enabled categories, app enablement and system authorization. Uses the full eligible release set and the day 0…+7 candidate window. Pending selection uses planned trigger time and a stable tie order. |

`ReleaseCalendarM61Tests` checks the same literal ID in qualified movie and series identities, alias-safe event reconstruction, release-date edits without duplicates, explicit date withdrawal, omitted fields, preserved episodes, projection order, membership, abandonment and resume, day and timezone changes. Missing or null episode arrays preserve prior progress and cannot establish empty evidence (R-07). The manual cohort and partial commits are covered by `CalendarM44Tests` and `MetadataRefreshM43Tests`. The automatic and dispatch cohort tests cover favorite-only exclusion and the different abandonment policies. [Calendar evidence](M6_1_RELEASE_CALENDAR_NOTIFICATION_CENTER.md) · [Manual refresh evidence](M4_4_MANUAL_CALENDAR_REFRESH.md) · [Domain contracts](../../ios-bootstrap-v2/specs/DOMAIN.md)

`sealedCalendar` prepares and applies the unmodified `valid-v3-parity.json` using the production `BackupRestoreService`. It compares the full calendar object in `parity-projection.json` after the observer publishes the fully committed generation. At **2026-06-02T12:00:00Z**, **Europe/Rome**, with restored **Italian** preferences, Home includes TMDB episode **311** on **2026-06-03**, the Center contains **0** events, and its route excludes abandoned TMDB series **1401**. The Home route remains eligible in the committed generation. Input SHA-256 `dcf3c94fd9442f1be6b1bd2724190bc54d9e3a96626be4b167c87a133a4720a5` and the expected SHA-256 is `5b5b6c2516ac3b7b86f70dab37503ac132e4e6648c8d8e815e31189cf67b7b59`. This is the Swift side of the sealed CONF-H calendar comparison, including the approved R-11 alias disposition. The sealed projection supplies no dispatch count. Dispatch uses separate synthetic vectors. [Fixture](../../ios-bootstrap-v2/backup/fixtures/valid-v3-parity.json) · [Expected projection](../../ios-bootstrap-v2/backup/expected/parity-projection.json) · [Swift test](../../BingeeTests/Persistence/ReleaseCalendarM61Tests.swift)

## Background refresh and restore

M6.04 evidence covers up to 20 titles, two seasons per series and three concurrent remote operations, fair title and season rotation, durable attempts and restart recovery, 30- and 60-minute bounded retry, credential and provider cooldown, native task expiration injection, cancellation before and after a partial commit, foreground fallback, and coordination shared with manual refresh and Details consumers. The 24-hour regular target is a due-time policy. BackgroundTasks decides delivery opportunities. [M6.2 run report](M6_2_BACKGROUND_REFRESH.md)

The M6.08 background test runs the registered task entry point with no active scene and checks that a successful provider date update appears once in Home and has a matching adapter request. The held-response vectors begin with an already accepted request. They change restore generation, credentials, language or membership before releasing the TMDB response. Stale metadata and success marks are rejected. Current schedules are retained, localized, cancelled or replaced according to the new state. [Background integration tests](../../BingeeTests/Persistence/BackgroundRefreshM62Tests.swift)

The first executable integration run reproduced early task completion. The native wrapper reported success before the notification adapter accepted the updated movie request. It now awaits the existing coalesced reconciliation after resubmitting future background work and while the task still has an execution opportunity. A scheduling error remains separately recoverable through reconciliation, and the committed metadata remains available. When expiration cancels metadata work, the existing expiration path preserves partial commits for later lifecycle reconciliation. [Lifecycle change](../../Bingee/App/BackgroundRefreshLifecycle.swift) · [Apple task completion](https://developer.apple.com/documentation/backgroundtasks/bgtask/settaskcompleted(success:))

The combined restore vector replaces a library with a pending request and an active background claim. The replacement restores all three portable category values and the three-day lead, preserves the device switch and adapter authorization, supersedes the obsolete request, and invalidates its old qualified route. The re-exported portable graph preserves the restored personal facts and omits the technical state. A separate simulator operational restore verifies the real Keychain boundary with an isolated synthetic credential. Fault injection before commit preserves pending requests and ledger rows. Fault injection in post-commit scheduling returns committed success with a separate warning, preserves the canonical export, and recovers on a subsequent reconciliation. The native result sheet has a separate warning label with English and Italian catalog entries. [Background integration](../../BingeeTests/Persistence/BackgroundRefreshM62Tests.swift) · [Restore faults](../../BingeeTests/Persistence/ReleaseNotificationsM63Tests.swift) · [Keychain integration](../../BingeeTests/Backup/BackupOperationalRestoreTests.swift) · [Native restore result](../../Bingee/Features/Settings/BackupRestoreView.swift)

## Dispatch and R-09

- The adapter covers app enablement and contextual authorization, denial and provisional permission, independent categories, 0/1/3/7-day lead settings, inclusive release-day and lead boundaries, seven civil days, 200 candidates and 60 Bingee pending requests. The provisional 09:00 local trigger and short same-day catch-up policy are unchanged. Calendar invalidation changes the request across a timezone/civil-day boundary. The DST and skipped-day planner vectors are retained.
- Stable request identifiers deduplicate aliases and change with a release-day or lead-time edit. Reconciliation removes obsolete accepted requests and updates localized copy, spoiler visibility and zone. Candidate reads and scheduling use local data, including after credentials are removed.
- The ledger transaction enforces one claim, five-minute expiry and owner-token acknowledgement. The disk-backed test aborts the first acknowledgement after the adapter accepts the request, closes the SQLite database, and opens it with a new coordinator while keeping external pending evidence. Duplicate triggers preserve the accepted identifier. The test checks the 30-day boundary. Earlier fault tests cover add failure before acceptance, a partially failed pass, and stale in-flight submission compensation.
- A disappeared accepted request with neither pending nor delivered evidence becomes ambiguous. An observed delivery remains terminal even after the OS no longer lists it. Known pre-trigger cancellation can be reconciled separately. Adapter acceptance is evidence of scheduling. Actual delivery depends on the system, and universal exactly-once delivery remains outside the verified contract. [Scheduler tests](../../BingeeTests/Persistence/ReleaseNotificationsM63Tests.swift) · [M6.3 scheduling design](M6_3_NOTIFICATION_SCHEDULING_DEEP_LINKS.md) · [Apple local notification scheduling](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app)

## Typed navigation and native UX

The early inbox queues synthetic launch responses, suppresses duplicate callbacks and accepts later callbacks. Qualified movie and series aliases resolve through current membership and generation. Malformed payloads and removed or unavailable targets fall back safely. A pre-restore request fails to resolve after replacement removes its target, and opening valid routes preserves the portable graph. Cold application navigation is exercised by XCUITest using the real app and a synthetic inbox response. Actual warm and cold system taps are in the hardware procedure.

Home, Center, Notification Settings, contextual authorization, denied Settings guidance, category and lead controls, restore result and typed Details use the existing native SwiftUI layout and platform dialogs. Simulator fixtures drive notification permission states. Existing screenshots are indexed in the [M6.1 calendar report](M6_1_RELEASE_CALENDAR_NOTIFICATION_CENTER.md), [M6.3 notification report](M6_3_NOTIFICATION_SCHEDULING_DEEP_LINKS.md) and [M3.4 restore report](M3_4_SETTINGS_BACKUP_RESTORE.md). [SwiftUI Liquid Glass adoption](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)

## Historical references and verification limits

The workspace, local archive and Git history were searched. The pinned 710-entry Android tree was read at `f204d8ec23f43b10d6500093676f83369b8bcaf2`. The source and ADR cited by R-09 were recovered after following the repository rename to `CydonianCitizen/bingee-Android`. The ADR describes the Android at-least-once window after publication. This was static reference recovery. [Pinned coordinator](https://github.com/CydonianCitizen/bingee-Android/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/data/notification/DefaultNotificationDispatchCoordinator.kt) · [Pinned Room 9 ADR](https://github.com/CydonianCitizen/bingee-Android/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/docs/adr/0032-recoverable-notification-claims-room-v9.md)

Separate historical `03-domain-contract.md`, `09-platform-differences.md`, and the separately labeled `SYS-02`, `UX-02` and `UX-05` checklists remain unavailable. M6.3 also cites `SYS-04`, which is outside M6.08. Their independent checklist sign-off is pending. Local coverage follows the requested scenarios, immutable DOMAIN/PREF, RISKS, CONFORMANCE, the owner decisions and prior run reports. Android execution, formal cross-platform CONF-G/H, iOS 17/18 runtime, formal platform accessibility and D-01.5 Apple Silicon/Xcode 27.2 reruns remain pending. [Immutable conformance](../../ios-bootstrap-v2/audit/CONFORMANCE.md) · [Owner decisions](../adr/OWNER_DECISIONS.md)

## Local execution

Intel `x86_64`, macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2 and GRDB 7.12.0. iOS/iPadOS 26.5 (23F77) simulators. iPhone 17 `EFA51C14-905F-4339-8D43-D3E4C129B624`, iPad (A16) `94A513A1-186A-461E-8421-D3126E503F89`. No physical device was available via `xcrun devicectl list devices` and `security find-identity -v -p codesigning` returned zero valid identities.

| Verification | Result | Evidence |
| --- | --- | --- |
| Debug and Release simulator builds | Both passed. The app and embedded widget are native x86_64 Mach-O executables with minimum OS 17.0. Both app plists contain the permitted task ID and `fetch`. Zero Swift compiler warnings. Both builds reported the AppIntents metadata extraction notice. | `/private/tmp/m64-debug-final-build.log`, `/private/tmp/m64-release-final-build.log` |
| Focused M6.08 and calendar, background, notification, metadata and restore regressions | 57/57 Swift Testing declarations across 10 suites, 78 individual executions including parameterized instances, 0 failed, 0 skipped. Swift Testing runtime 7.496 s. | `/private/tmp/m64-focused-final.xcresult` |
| Complete serial Debug `BingeeTests` | 256/256 declarations in 46 suites, 458 individual executions, 0 failed, 0 skipped. The result bundle spans 1044.818 s including preparation. | `/private/tmp/m64-serial-debug.xcresult` |
| iPad (A16) representative M6 UI | Four distinct cases passed across runs. Initial 3 passed, 1 failed, 0 skipped. The corrected Settings retry passed 1/1, 0 skipped. | `/private/tmp/m64-ipad-parallel.xcresult`, `/private/tmp/m64-ipad-ui.xcresult` |
| iPhone 17 representative M6 UI | Seven distinct cases passed across runs. Initial 5 passed, 2 failed, 0 skipped. The focused restore and manual refresh retry passed 2/2, 0 skipped. | `/private/tmp/m64-iphone-ui.xcresult`, `/private/tmp/m64-iphone-restore-retry.xcresult` |
| Immutable bootstrap | 77/77 packaged hashes matched. The tracked package diff is empty. | `python3 ios-bootstrap-v2/docs/run-reports/verify-package.py` and `git diff --name-only -- ios-bootstrap-v2` |

The initial focused compilation attempts ran zero tests. The first surfaced test closure isolation errors and the second triggered a Swift 6.3.2 type-checker assertion on an inline `#require` call. Both were corrected in the test source. The first executable baseline passed 25 of 28 declarations (33 of 36 executions) and failed three declarations with six issues. It reproduced the background completion race. The restore assertion compared optional JSON fields before canonical encoding, and the synthetic acknowledgement fault remained installed during reopen recovery. The final regression uses canonical expected bytes and removes the injected fault after reopening.

The initial iPad run passed three cases and failed the new lead-selection assertion. The test attachment shows that the native picker did select seven days and exposed the selection in the button label. The corrected assertion accepts the native label or value. The iPad retry passed that one case.

The initial iPhone UI run passed five cases and missed two assertions. The restore result sheet appeared with its Italian title in the last accessibility snapshot, after the Italian-title poll had ended. The retry checks the stable Done identifier while preserving the assertions for the Italian offline Home after dismissal. The no-credential refresh retry waits for the offline Home snapshot before tapping refresh. The initial manual-refresh test passed its progress, success and partial refresh checks. Both cases passed on the retry.

An edit to the temporary test launcher overwrote the serial run’s redirected stdout after Xcode completed. The serial result bundle is intact. Its result tree and summary supply the suite, declaration and parameter execution counts.

Run from the project root. `packages` points to the local GRDB cache used for this run. The two generic simulator builds explicitly target the host's native architecture. The initial iPad invocation used the cached simulator run descriptor and the current Debug binaries. The Debug test invocations use the simulator destinations' native architecture and disable parallel testing.

```zsh
packages=(-clonedSourcePackagesDirPath /Users/wsm/Library/Developer/Xcode/DerivedData/Bingee-djqinbsegbmmrebgmszcbmfuihuf/SourcePackages -disableAutomaticPackageResolution)
debug=(-scheme Bingee -configuration Debug -derivedDataPath /private/tmp/BingeeM63Debug "${packages[@]}")
release=(-scheme Bingee -configuration Release -derivedDataPath /private/tmp/BingeeM63Release "${packages[@]}")
phone=(-destination 'id=EFA51C14-905F-4339-8D43-D3E4C129B624')
pad=(-destination 'id=94A513A1-186A-461E-8421-D3126E503F89')
serial=(-parallel-testing-enabled NO -collect-test-diagnostics never)

xcodebuild "${debug[@]}" -destination 'generic/platform=iOS Simulator' ARCHS=x86_64 build
xcodebuild "${release[@]}" -destination 'generic/platform=iOS Simulator' ARCHS=x86_64 build

focused=()
for suite in BackgroundRefreshM62Tests ReleaseNotificationsM63Tests ReleaseCalendarM61Tests CalendarM44Tests \
    MetadataRefreshM43Tests HomeM32Tests ReleaseEventIndexR3Tests BackupOperationalRestoreTests \
    BackupConcurrencyAndLiveExportTests SettingsAndBackupM34Tests; do
  focused+=("-only-testing:BingeeTests/$suite")
done
xcodebuild "${debug[@]}" "${phone[@]}" "${serial[@]}" \
  -resultBundlePath /private/tmp/m64-focused-final.xcresult test "${focused[@]}"
xcodebuild "${debug[@]}" "${phone[@]}" "${serial[@]}" \
  -resultBundlePath /private/tmp/m64-serial-debug.xcresult test -only-testing:BingeeTests

ui=()
for test in testM61Calendar testM63NotificationSettings testM63DeniedAndAuthorizedSettings testM63ColdNotificationTap; do
  ui+=("-only-testing:BingeeUITests/BingeeUITests/$test")
done
phoneUI=()
for test in testM34SettingsBackupPreviewConfirmationAndRestore testM44Calendar testM62ForegroundCalendarRefresh; do
  phoneUI+=("-only-testing:BingeeUITests/BingeeUITests/$test")
done
xcodebuild "${debug[@]}" "${phone[@]}" "${serial[@]}" \
  -resultBundlePath /private/tmp/m64-iphone-ui.xcresult test "${ui[@]}" "${phoneUI[@]}"
xcrun simctl bootstatus 94A513A1-186A-461E-8421-D3126E503F89 -b
xcodebuild -xctestrun /private/tmp/BingeeM63Debug/Build/Products/Bingee_Bingee_iphonesimulator26.5-x86_64.xctestrun \
  "${pad[@]}" "${serial[@]}" -resultBundlePath /private/tmp/m64-ipad-parallel.xcresult \
  test-without-building "${ui[@]}"
xcodebuild "${debug[@]}" "${pad[@]}" "${serial[@]}" \
  -resultBundlePath /private/tmp/m64-ipad-ui.xcresult test \
  -only-testing:BingeeUITests/BingeeUITests/testM63NotificationSettings
xcrun simctl bootstatus EFA51C14-905F-4339-8D43-D3E4C129B624 -b
xcodebuild "${debug[@]}" "${phone[@]}" "${serial[@]}" \
  -resultBundlePath /private/tmp/m64-iphone-restore-retry.xcresult test \
  -only-testing:BingeeUITests/BingeeUITests/testM34SettingsBackupPreviewConfirmationAndRestore \
  -only-testing:BingeeUITests/BingeeUITests/testM44Calendar
python3 ios-bootstrap-v2/docs/run-reports/verify-package.py
git diff --check
```

Where available, local console logs use the same `/private/tmp/m64-*` prefixes as the result bundles. `xcrun xcresulttool get test-results summary --path <bundle>` provides the reported top-level counts and the per-device execution counts including parameterized instances.
