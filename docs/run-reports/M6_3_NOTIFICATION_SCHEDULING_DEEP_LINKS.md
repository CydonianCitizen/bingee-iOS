# M6.3 · Native notification authorization, scheduling and deep links

Scope is M6.05, M6.06 and M6.07. Work started at `8ecd9204e04816bfc617df06816c7bfa818ee6a8` with pre-existing local changes through M6.2. Formal platform verification, physical-device notification delivery, native Android conformance, CONF-G/H cross-platform comparison and the independent M8 release audit remain pending.

## Implementation

- [SettingsView.swift](../../Bingee/Features/Settings/SettingsView.swift) uses SwiftUI Form, Section, Toggle, Picker, Button and Label. System styling adapts on iOS/iPadOS 26+ and uses the native presentation on the iOS/iPadOS 17 deployment baseline. Strings are in the [English and Italian catalog](../../Bingee/Resources/Localizable.xcstrings). The Bingee switch belongs to AppSettingsStore. Portable GRDB preferences include the three categories and 0, 1, 3 or 7 lead days. Toggling Bingee off removes pending Bingee release requests. A separate button explicitly requests system alerts and sound. The quiet trial button explicitly requests provisional authorization. Denial offers the native iOS Notification Settings link. Foreground activation re-reads OS settings. Authorized and ephemeral statuses permit scheduling, provisional permits quiet scheduling, and undetermined, denied or unknown statuses disable scheduling. The in-app Notification Center remains available.
- [ReleaseNotificationStore.swift](../../Bingee/Data/Notifications/ReleaseNotificationStore.swift) reads the canonical `release_events` table with library membership, active followed series and entity-parent predicates. Enabled movies, seasons and episodes can dispatch independently of credentials. Favorites outside the library, ordinary cache titles, abandoned series and invalid dates are excluded. Dispatch uses the full eligible canonical cohort, independent of Home Summary selection and the series-only Center. A bounded SQL query orders by event civil day, episode before season before movie for ties, then title, qualified identity and position. The planner orders the resulting candidates by actual trigger instant and preserves that order for ties.
- [ReleaseNotification.swift](../../Bingee/Data/Notifications/ReleaseNotification.swift) holds the provisional policy and native center interface. The inclusive release-day horizon is today through today + 7, with at most 200 candidates and 60 Bingee pending requests. The latter is an app policy. The preferred trigger is 09:00 Gregorian local time on D minus L. A skipped lead day can move the trigger to the next valid day inside the interval. Within the inclusive D minus L through D window, a missed preferred trigger can get a catch-up request roughly 30 seconds ahead on the current civil day. The planner round-trips civil fields, validates the next date from the non-repeating calendar trigger and supplies a named timezone. Changes are reconciled on launch, foreground activation and the existing day, time and zone signals.
- [ReleaseNotificationCoordinator.swift](../../Bingee/Data/Notifications/ReleaseNotificationCoordinator.swift) serializes and coalesces work from the existing app lifecycle, changes to the GRDB generation, revision and calendar success marker, the local switch, and restore's post-commit handler. Membership, abandonment, resume, language, spoilers, categories, lead times and calendar writes flow through those observations. No additional network refresh or background mode is required. The existing background-task lifecycle also enqueues reconciliation after a committed refresh, including when there is no active SwiftUI scene. The coordinator compares current pending requests, delivered evidence and a durable ledger. It removes obsolete requests by namespace, preserves matching requests and fills available slots in priority order. A failure on one add leaves the other requests eligible to finish.
- [AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift) adds `v7_release_notifications`. Its ledger and alias table are device-local and carry no local media row references. The stable identifier includes the TMDB namespace, qualified movie, season or episode subject kind and external ID, event kind, release civil date and lead. A season or episode uses its globally qualified child identity and routes to its current series. A movie with overlapping aliases reuses the established logical request ID through the alias ledger. Disjoint identifiers without shared alias evidence cannot be assumed to refer to the same title. A changed date or lead creates a new logical delivery identity.
- [ReleaseNotificationLifecycle.swift](../../Bingee/App/ReleaseNotificationLifecycle.swift) installs the native delegate during UIApplication launch. A bounded inbox handles early callbacks and deduplicates taps. The versioned payload contains only the qualified movie or series route identity. [RootTabView.swift](../../Bingee/App/RootTabView.swift) validates current membership and restore generation before showing the typed Home Details route. Malformed or unavailable targets show a localized system alert. Opening a route leaves viewing and membership facts untouched. Foreground presentation uses standard UserNotifications options and the OS presentation settings.
- [BackupRestoreView.swift](../../Bingee/Features/Settings/BackupRestoreView.swift) presents a separate localized notification warning if reconciliation fails after the portable transaction commits. The success outcome and restored portable facts are preserved. Reconciliation will retry through the app lifecycle. OS authorization and the local switch remain on the device. Restore does not request permission.

## Dispatch and R-09 recovery

An atomic claim records a planned request, UUID ownership token and five-minute expiry. The token is solely for ownership. The pre-add transaction records submitting, then a token-matched completion records accepted or failed. The scheduler records pending and observed delivered based on OS evidence, and distinguishes cancelled and ambiguous outcomes. Claims and technical observations use the existing write transaction mechanism without advancing the personal revision. Terminal history is pruned after 30 days. The acknowledgement remains token-checked across portable generations so the scheduler can account for an external side effect even after data changed.

SQLite and UserNotifications cannot commit atomically. Pending requests recover a lost acknowledgement and can be preserved by stable identifier. A disappeared accepted or submitting request with no delivered evidence becomes ambiguous once any claim expires. It may have been delivered and cleared, so its identity is suppressed through the retention window. A known cancellation before the scheduled time can be reconsidered. A failed normal add can retry on a subsequent reconciliation. A failed catch-up add consumes that catch-up attempt. Following pre-trigger cancellation, an already attempted catch-up is not scheduled again. Generation, revision, authorization, enablement and calendar checks fence OS calls. A successful but obsolete add is compensated with namespaced removal and its outcome recorded conservatively. A successful add means iOS accepted the schedule. Observed delivery only means iOS exposed the notification in delivered evidence. Universal exactly-once delivery is outside this guarantee.

Notification copy uses the title and episode or season position, plus remaining civil days relative to the planned trigger day. With spoilers hidden the scheduler query excludes the episode title before content is constructed. Payloads contain no episode titles, overview, artwork or credentials. iOS determines actual presentation, including Focus, Scheduled Summary, and sound settings. A trigger submitted for 09:00 may appear later. A date or timezone change while the process is suspended can leave an earlier request in iOS until Bingee next reconciles.

## Reference coverage

The immutable [DOMAIN contract](../../ios-bootstrap-v2/specs/DOMAIN.md), [R-09 and R-11](../../ios-bootstrap-v2/audit/RISKS.md), [CONF-G/H](../../ios-bootstrap-v2/audit/CONFORMANCE.md), [owner decisions](../adr/OWNER_DECISIONS.md), and the M3.4, M6.1 and M6.2 reports were used. Separately labeled SYS-02, SYS-04, UX-02 and UX-05 checklists and the detailed domain/platform documents cited in prior reports were unavailable in the workspace. The behaviors specified in the milestone request and the corresponding bootstrap contracts govern this implementation. The source and ADR links for the pinned Android notification coordinator were inaccessible in this session. The compact R-09 evidence supplies the claim and ambiguity contract, and independent checklist sign-off and Android comparison remain pending.

Apple references cover explicit and provisional authorization, local scheduling, notification delegation, and native adaptive styling. [Authorization](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications) · [Scheduling](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app) · [Delegate](https://developer.apple.com/documentation/usernotifications/unusernotificationcenterdelegate) · [Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) · [Materials](https://developer.apple.com/design/human-interface-guidelines/materials)

## Local verification

Executed on Intel `x86_64`, macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2 and GRDB 7.12.0. Simulator targets were iPhone 17 (`EFA51C14-905F-4339-8D43-D3E4C129B624`) and iPad (A16) (`94A513A1-186A-461E-8421-D3126E503F89`), both iOS 26.5. Debug built the app and embedded widget for x86_64. The generic Release simulator build produced both x86_64 and arm64 for the app and widget. Both targets retain minimum iOS 17.0. The final Release log was `m63-release-clean.log`. Xcode reported skipped AppIntents metadata extraction.

- **Swift Testing** — 78 tests passed across 16 suites, including nine notification tests. Coverage includes civil windows and DST, authorization and device-local enablement, canonical offline eligibility, alias replacement, language and spoilers, stable delivery identities, observed and ambiguous deliveries, lease expiry and token ownership, lost acknowledgements, partial failures and request limits, stale work compensation, restore rollback and post-commit warnings, matching portable exports, and qualified tap resolution. The fake notification center and fixed test clock supply scheduler evidence. [Notification tests](../../BingeeTests/Persistence/ReleaseNotificationsM63Tests.swift)
- **iPhone regression UI** — M3.4 Settings/backup/confirm/restore, M4.4 manual refresh, M6.1 calendar/Center and M6.2 foreground fallback each passed in the same iPhone run as the 78 Swift tests. The initial focused runs identified outdated schema inventory assertions and missing Italian notification catalog entries. The passing suite included the corrected migration counts, legacy upgrades and the original IA-01 restore sentinel.
- **Notification UI** — All three new cases passed on each simulator. The original tap target missed the native switch on both devices. The corrected test taps the switch’s trailing control. All three cases passed on iPad (A16) in the combined rerun, which timed out preparing iPhone 17. The corrected Settings case then passed on iPhone 17 after pre-booting it separately. The two other M6.3 cases passed in the main iPhone regression run.
- **Package integrity** — The immutable bootstrap check verified all 77 files and `git diff --check` passed. No device delivery, real authorization prompts, or formal VoiceOver, Reduce Motion and older-OS walkthroughs were measured by these tests.

Build and test commands use the locally cached package checkout with `-disableAutomaticPackageResolution`. Relevant destinations and filters were:

```zsh
phone=(-destination 'platform=iOS Simulator,name=iPhone 17')
pad=(-destination 'platform=iOS Simulator,name=iPad (A16)')
debug=(-scheme Bingee -configuration Debug -derivedDataPath /private/tmp/BingeeM63Debug)
release=(-scheme Bingee -configuration Release -derivedDataPath /private/tmp/BingeeM63Release)
packages=(-clonedSourcePackagesDirPath /Users/wsm/Library/Developer/Xcode/DerivedData/Bingee-djqinbsegbmmrebgmszcbmfuihuf/SourcePackages -disableAutomaticPackageResolution)
xcodebuild "${release[@]}" "${packages[@]}" -destination 'generic/platform=iOS Simulator' build

checks=()
for suite in ReleaseNotificationsM63Tests SettingsAndBackupM34Tests BackupOperationalRestoreTests \
  BackupConcurrencyAndLiveExportTests BackgroundRefreshM62Tests MetadataRefreshM43Tests CalendarM44Tests \
  ReleaseCalendarM61Tests HomeM32Tests MetadataM24Tests ReleaseEventIndexR3Tests PersistenceTests \
  MediaIntegrityR2Tests TMDBClientTests TMDBProviderM41Tests; do
  checks+=("-only-testing:BingeeTests/$suite")
done
checks+=('-only-testing:BingeeTests/BackupImportAcknowledgementTests/originalIA01VectorRequiresAcknowledgementAndPreservesAllFacts()')
notificationUI=()
for test in testM63NotificationSettings testM63DeniedAndAuthorizedSettings testM63ColdNotificationTap; do
  notificationUI+=("-only-testing:BingeeUITests/BingeeUITests/$test")
done
regressionUI=()
for test in testM34SettingsBackupPreviewConfirmationAndRestore testM44Calendar testM61Calendar testM62ForegroundCalendarRefresh; do
  regressionUI+=("-only-testing:BingeeUITests/BingeeUITests/$test")
done
xcodebuild "${debug[@]}" "${packages[@]}" "${phone[@]}" -parallel-testing-enabled NO \
  -collect-test-diagnostics never test "${checks[@]}" "${regressionUI[@]}" "${notificationUI[@]}"
xcodebuild "${debug[@]}" "${packages[@]}" "${phone[@]}" "${pad[@]}" -parallel-testing-enabled NO \
  -collect-test-diagnostics never test "${notificationUI[@]}"
xcrun simctl bootstatus EFA51C14-905F-4339-8D43-D3E4C129B624 -b
xcodebuild "${debug[@]}" "${packages[@]}" "${phone[@]}" -parallel-testing-enabled NO \
  -collect-test-diagnostics never test -only-testing:BingeeUITests/BingeeUITests/testM63NotificationSettings
python3 ios-bootstrap-v2/docs/run-reports/verify-package.py
git diff --check
```

Local logs and result bundles are under `/private/tmp`. The main regression used `m63-iphone-final.log` and `m63-iphone-final.xcresult`. The iPad evidence came from `m63-ui-verified.xcresult`. The iPhone Settings retry used `m63-iphone-toggle.xcresult`. The iPad and iPhone native Settings runs used simulator fixtures for authorization. The cold-navigation screen starts with the production inbox and a synthetic tap. This evidence does not establish hardware delivery timing.

## Screenshots

| State | iPhone 17 | iPad (A16) |
| --- | --- | --- |
| Undetermined | [Settings](M6_3-evidence/iphone-M63-Undetermined.png) | [Settings](M6_3-evidence/ipad-M63-Undetermined.png) |
| Denied | [Settings](M6_3-evidence/iphone-M63-Denied.png) | [Settings](M6_3-evidence/ipad-M63-Denied.png) |
| Authorized | [Settings](M6_3-evidence/iphone-M63-Authorized.png) | [Settings](M6_3-evidence/ipad-M63-Authorized.png) |
| Provisional | [Settings](M6_3-evidence/iphone-M63-Provisional.png) | [Settings](M6_3-evidence/ipad-M63-Provisional.png) |
| Portable preferences | [Categories and lead](M6_3-evidence/iphone-M63-Preferences.png) | [Categories and lead](M6_3-evidence/ipad-M63-Preferences.png) |
| Cold tap | [Movie Details](M6_3-evidence/iphone-M63-Cold-Details.png) | [Movie Details](M6_3-evidence/ipad-M63-Cold-Details.png) |

## Physical-device procedure · pending

Use a disposable Debug install with synthetic release data, including a member movie, a followed series with a season and episode, and a title outside membership. Generate a known eligible civil date and record device model, OS build, zone, local clock, current settings, actual delivery and whether the app was foregrounded. Keep personal data and tokens out of captures.

| Scenario | Procedure and evidence |
| --- | --- |
| Grant, denial and provisional | Use a clean permission state for each run. Confirm normal launch, onboarding, toggling Bingee on and restore leave the prompt untouched. Tap Allow, grant or deny, and verify state after returning. In a separate clean run tap Try quiet notifications and check Notification Center and iOS settings. |
| External disable and re-enable | Change the app's notification authorization in iOS Settings, return, inspect native status and pending requests, then re-enable. Exercise the Bingee switch separately and confirm the in-app Center remains usable. |
| Delivery with app absent | Schedule a synthetic event in a near due window, record pending trigger and leave the app closed and the device locked. Record actual presentation independently of scheduling acknowledgement. Repeat offline. |
| Focus and Scheduled Summary | Repeat with active Focus and then Scheduled Summary. Record presentation time and location, including quiet provisional delivery and any system delay. |
| Background App Refresh and Low Power Mode | Repeat pre-scheduled local delivery with Background App Refresh disabled and with Low Power Mode. Record local delivery and metadata freshness independently. |
| Restart and force quit | Record pending identifiers, reboot and test after unlock. Repeat with force quit and then relaunch. Check for duplicate schedules and actual presentation. |
| Timezone and date | Move the device across a date boundary and DST transition, then activate Bingee. Check civil times, the end of the inclusive release day and skipped-day handling. Repeat while closed to record system behavior before reconciliation. |
| Restore with pending notifications | Restore a backup with a changed schedule, language and spoilers. Verify local enablement and authorization survive, obsolete pending identifiers disappear and the retained logical identity does not replay. Test an injected post-commit failure and a rolled-back restore. |
| Cold and warm taps | Tap a delivered movie and series notification from terminated and foregrounded app states. Verify the typed title route, native foreground behavior, a safe fallback after target removal and unchanged personal facts. |

D-05 owner decisions for the preferred hour, horizon, pending budget, catch-up timing and quiet trial UX remain provisional. Older OS runtime checks, D-01.5 ARM64/Xcode 27.2, physical-device delivery acceptance, native Android execution, formal CONF-G/H and M8 release verification remain open.
