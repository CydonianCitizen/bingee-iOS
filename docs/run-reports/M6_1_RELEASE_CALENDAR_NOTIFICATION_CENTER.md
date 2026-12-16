# M6.1 · Release calendar and Notification Center

Local Swift implementation, 2026-12-15. Starting HEAD `8ecd9204e04816bfc617df06816c7bfa818ee6a8` with pre-existing tracked and untracked work through M5. This report describes the working tree. No commit, Android edits, backup format changes or bootstrap edits.

## M6.01 · One local event per subject

- [PortableStore.swift](../../Bingee/Data/Persistence/PortableStore.swift) shares the existing release target decoder with [PersonalTrackingStore+Home.swift](../../Bingee/Data/Persistence/PersonalTrackingStore+Home.swift). A target is a movie release, season premiere with its owner, or episode airing with both parents. The database enforces TMDB source, qualified kinds and unique subjects. The target uses stable resolved local IDs within a restore generation. Neither date nor the chosen display alias participates. A scalar alias lookup avoids multiplying rows. The projection deduplicates by target as a second R-11 check. All portable aliases remain intact.
- [PersonalTrackingStore.swift](../../Bingee/Data/Persistence/PersonalTrackingStore.swift) synchronizes movie events when base metadata is inserted or its date changes, including direct library additions. [PersonalTrackingStore+Metadata.swift](../../Bingee/Data/Persistence/PersonalTrackingStore+Metadata.swift) retains M2.09 transactional series reconstruction. Rebuilding can change SQLite event row numbers. Views identify the logical target. Restore continues through BackupRestoreService and PortableStoreSnapshotIO in the existing replacement transaction.
- [TMDBDTOsAndMappers.swift](../../Bingee/Data/TMDB/TMDBDTOsAndMappers.swift), [TMDBModels.swift](../../Bingee/Data/TMDB/TMDBModels.swift) and [MetadataRefreshCoordinator.swift](../../Bingee/Data/TMDB/MetadataRefreshCoordinator.swift) distinguish absent dates from explicit withdrawals on detail reads. A missing or malformed date preserves a known value. A JSON null or empty date clears it. Missing child records retain metadata. R-07 remains separate. Only a supplied episode array can establish empty evidence. No changes to viewing, favorites, ratings, completion or abandonment rules.

## M6.02 · Home

[HomeView.swift](../../Bingee/Features/Home/HomeView.swift) uses the existing segmented control. HomeSnapshot.events retains all dated member releases from civil day −7 onward, including abandoned members. Favorites alone and ordinary cache entries are excluded. Today precedes ascending Upcoming and descending Recent (−1 through −7). Ties use episode, season, movie, then the existing folded title and qualified identity comparator, season and episode positions and stable subject. Summary takes the first per owner in that order, preserving the three-row preview per group. All includes every eligible event. The provisional M3.05 +30 cutoff is removed.

## M6.03 · In-app Notification Center

[RootTabView.swift](../../Bingee/App/RootTabView.swift) and [ReleaseCenterView.swift](../../Bingee/Features/Home/ReleaseCenterView.swift) add the bell, typed Home routes and native list sections. The shared store reads non-abandoned member series (Watch Later, Watching and Watched). Upcoming spans +1…+30 ascending, then Today, This Week −1…−7 and Earlier −8…−30 descending. Same-day rows use folded series title and deterministic identity and position ties. Empty sections are omitted. No Summary truncation applies.

The screen distinguishes loading, no followed series, no events in range, rows, local read failure with retry, and refresh status alongside retained data. It requires no permission, app notification preference, credential or network. It uses series posters via MediaPosterView, spoiler policy for episode text, combined accessible labels, localized Gregorian civil dates and a vertical layout at accessibility sizes. Premiere links open the existing series Details with seasons. Episode links open EpisodeDetailsView. The destination checks generation, membership, event, date, owner and child identity before showing Details. Restores reset the Home stack.

The system supplies toolbar, navigation, Back, refresh controls, List, Section, ProgressView and ContentUnavailableView on iOS 17+ with automatic modern appearance. No glass imitation. English and Italian are in [Localizable.xcstrings](../../Bingee/Resources/Localizable.xcstrings). The bootstrap contains no separate UX-02 checklist, as recorded in M4. The requested offline and native behaviors guided verification.

## Lifecycle and manual refresh

observeHome and observeReleaseCenter use one GRDB read per snapshot, including preferences and restore coordinates. Shared ProjectionRefreshHub invalidations cover foreground, day and timezone changes. Zone identifier participates in equality even on the same day. Generation and revision reject older snapshots. View tasks own observations. Refresh results check cancellation, credentials, language and generation. The M4.10 coordinator retains its attempt marker, committed-subset success rule, stale rejection and typed failure handling. Discover loading is independent.

## Swift CONF-H calendar evidence

[ReleaseCalendarM61Tests.sealedCalendar](../../BingeeTests/Persistence/ReleaseCalendarM61Tests.swift) starts a center observation, prepares [valid-v3-parity.json](../../ios-bootstrap-v2/backup/fixtures/valid-v3-parity.json) with production BackupRestoreService, confirms replacement and compares the resulting dictionary with the entire calendar object in [parity-projection.json](../../ios-bootstrap-v2/backup/expected/parity-projection.json). The clock is 2026-06-02T12:00:00Z in Europe/Rome. The restored language is Italian. No provider is instantiated.

| Assertion | Swift result |
| --- | --- |
| Home episode | TMDB 311, 2026-06-03 |
| Parent | TMDB series 1401, abandoned and still a member |
| Center events | 0 |
| Route eligibility | Current Home accepted, previous generation and center rejected |

The first run surfaced an intermediate odd restore generation before commit. Both observers now reject odd generations and results from superseded day or zone contexts. Direct Home reads reject active replacement. The sealed test then passed with the first post-restore emission. This is Swift calendar evidence only. Native Android execution and cross-platform CONF-G/H remain open.

## Local verification

Host x86_64 macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2 in Swift 6 mode, GRDB 7.12.0. Simulator runtime iOS/iPadOS 26.5 (23F77), iPhone 17 and iPad (A16). Application and embedded BingeeWidgets target iOS/iPadOS 17.0+. Synthetic data only.

The commands below show the local configuration. The UI runs used separate result bundles for attachment export.

```zsh
base=(-scheme Bingee -disableAutomaticPackageResolution -parallel-testing-enabled NO)
debug=(-derivedDataPath /private/tmp/BingeeM41DD -configuration Debug)
phone=(-destination 'platform=iOS Simulator,name=iPhone 17')
xcodebuild "${base[@]}" "${debug[@]}" "${phone[@]}" build
xcodebuild "${base[@]}" "${phone[@]}" -derivedDataPath /private/tmp/BingeeM41ReleaseDD -configuration Release build
tests=()
for suite in ReleaseCalendarM61Tests HomeM32Tests CalendarM44Tests MetadataM24Tests MetadataRefreshM43Tests BackupOperationalRestoreTests ReleaseEventIndexR3Tests; do
  tests+=("-only-testing:BingeeTests/$suite")
done
xcodebuild "${base[@]}" "${debug[@]}" "${phone[@]}" test -collect-test-diagnostics never "${tests[@]}"
for device in 'iPhone 17' 'iPad (A16)'; do
  xcodebuild "${base[@]}" "${debug[@]}" -destination "platform=iOS Simulator,name=$device" test-without-building \
    -only-testing:BingeeUITests/BingeeUITests/testM61Calendar \
    -only-testing:BingeeUITests/BingeeUITests/testM61EmptyAndLarge
done
```

[HomeM32Tests](../../BingeeTests/HomeM32Tests.swift) now includes +31. The new synthetic cases extend HomeFixture and the M4 provider stub with ±30/31, −7/−8, alias, identity, date omission/change/withdrawal, partial refresh, read failure, spoiler and same-day timezone scenarios. [BingeeUITests](../../BingeeUITests/BingeeUITests.swift) exercises offline entry, Summary/All, retained content without credentials, episode navigation, Back, empty state and Italian dark accessibility text.


Debug and optimized Release simulator builds **passed** with BingeeWidgets. Both built application bundles and their embedded extensions contained executables. The built Info.plists report MinimumOSVersion 17.0 for both configurations, with app ID `com.cydoniancitizen.bingee` and widget ID `com.cydoniancitizen.bingee.widgets`. The builds logged skipped AppIntents metadata extraction. An earlier test build also emitted a pre-existing redundant #require warning in LocalizationAndAccessibilityM35Tests.swift. The Release build was restarted after the accessibility title adjustment.

The final serial Debug regression run passed **31/31 in seven suites** (3.783 seconds of test execution). This includes five M6.1 tests plus the M2.09 metadata, M3.05 Home, M4 metadata and manual refresh, operational restore and release index suites. The initial 29/30 run exposed the odd generation described above. The next 30/30 run confirmed the fix, then the direct library addition and primary-alias change regression brought the total to 31. The run did not repeat the M5 full suite.

## Simulator evidence

Both UI tests passed on iPhone 17 (2/2, 99.181 seconds) and iPad (A16) (2/2, 131.205 seconds). The first Italian accessibility XL capture showed a truncated native large title on iPhone. The center now uses the native inline navigation title at accessibility sizes. The rerun showed the full title on both devices.

The last test-only change waits for the fourth upcoming title before capturing All so the screenshot reflects the expanded list. The individual testM61Calendar rerun passed on each simulator. The phone used Debug test, the tablet used test-without-building with the same single test selector. Screenshots are from XCUITest attachments exported with xcrun xcresulttool export attachments. The credential-free state demonstrates local access and a rejected manual refresh. It does not simulate a radio outage. See also the existing [M4.10 partial response](M4_4-evidence/phone-M44-Partial.png).

| View | iPhone 17 | iPad (A16) |
| --- | --- | --- |
| Offline Home | [Phone](M6_1-evidence/phone-M61-Offline.png) | [Tablet](M6_1-evidence/pad-M61-Offline.png) |
| Summary, Today and Upcoming | [Phone](M6_1-evidence/phone-M61-Summary.png) | [Tablet](M6_1-evidence/pad-M61-Summary.png) |
| All selected | [Phone](M6_1-evidence/phone-M61-All.png) | [Tablet](M6_1-evidence/pad-M61-All.png) |
| All, Upcoming and Recent | [Phone](M6_1-evidence/phone-M61-Recent.png) | [Tablet](M6_1-evidence/pad-M61-Recent.png) |
| Populated center | [Phone](M6_1-evidence/phone-M61-Center.png) | [Tablet](M6_1-evidence/pad-M61-Center.png) |
| Missing credentials, releases retained | [Phone](M6_1-evidence/phone-M61-Center-Offline.png) | [Tablet](M6_1-evidence/pad-M61-Center-Offline.png) |
| No followed series | [Phone](M6_1-evidence/phone-M61-Empty.png) | [Tablet](M6_1-evidence/pad-M61-Empty.png) |
| Italian, dark, accessibility XL | [Phone](M6_1-evidence/phone-M61-Center-it-Dark-Large.png) | [Tablet](M6_1-evidence/pad-M61-Center-it-Dark-Large.png) |

## Remaining scope

No live provider, OS permissions, notification delivery, deep links, background scheduling or dispatch ledger were exercised or implemented. M6.04 remains unstarted. Formal D-01.5 ARM64 and Xcode 27.2 verification, older supported runtimes, VoiceOver and Reduce Motion device checks, physical-device performance, native Android evidence and the M8 independent release audit are pending. Existing M1 status and owner decisions are unchanged.
