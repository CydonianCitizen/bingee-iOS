# M4.3 · Remote Details and metadata refresh

Local increment on 2026-12-15. Starting HEAD `8ecd9204e04816bfc617df06816c7bfa818ee6a8` with existing uncommitted M3.5, M4.1 and M4.2 work. Intel x86_64, macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2, iOS 26.5 simulators. Deployment target remains 17.0.

## Changes and behavior

- **M4.06**. `AppContainer.swift` creates one `MetadataRefreshCoordinator` from its existing store, TMDBClient and credential repository. `BingeeApp.swift` injects it across navigation stacks. `MediaDetailView.swift` keeps the GRDB observation and basic Search/Discover fallback active during requests. `PersonalTrackingStore+Details.swift` reads optional status, backdrop and series totals in the same snapshot as personal facts. The existing poster, backdrop and spoiler-aware episode artwork paths use M4.09. Episode Details stays local.
- `MetadataRefreshView.swift` binds screen and expanded-season task lifetimes to SwiftUI. The native toolbar button and pull to refresh force a title request. A DisclosureGroup starts only its own season, including specials, on expansion. Retry and Refresh season force just that season. The season list uses stable local IDs and expansion by number. Cached rows stay visible. Failures use localized labels, Retry and a link to Privacy & Credentials as appropriate. System controls inherit platform appearance. The English and Italian catalog includes production statuses. Unknown status and unavailable dates are omitted.
- **M4.07**. `AppDatabase.swift` adds migration `v4_media_details` with a cascading local title cache and a trigger to invalidate season freshness on moves or rekeys. `MetadataCache.swift` reads and writes this table and existing `season_cache_state`. A stamp is fresh only for matching portable preference language with age in [0, 86400 seconds), comparing nanoseconds. Title summaries do not stamp episodes. Changed coverage invalidates season freshness. `PortableStore.swift` clears both on replace and `PortableStoreSnapshotIO.swift` verifies cleanup. Restored portable data has no fetch timestamp.
- `PersonalTrackingStore+Metadata.swift` extends M2.09 with an optional cache write. Only a title response can create a previously unknown cache-only parent. The existing ensureMedia, child matching, coverage and release-event rebuild run in the same conditional transaction. No personal action is inferred. Missing and null episode lists remain distinct at decoding and both fail the episode refresh without changing evidence. An explicit array goes through toSeasonResponse. Empty evidence still requires a zero declaration and no stored rows. Unmatched rows and historical facts survive. No backup wire or export selection changes.
- **M4.08**. `MetadataRefreshCoordinator.refresh(_:season:force:)` uses the existing movie, series and season adapters. A nil season means title. Keys include typed reference, optional season number, effective language, credential revision, restore generation and mutation revision. Force skips only the freshness gate and joins equivalent active work. A separate waiter per caller allows independent cancellation. Last departure invalidates the flight and cancels its task. A unique flight ID prevents late cleanup from removing a successor. Limits are 32 registered operations and 128 consumers. Completed results live in SQLite.
- The coordinator captures the fence before fetch. AppDatabase checks generation, language and revision inside the write. Credential revision and cancellation are checked before reconciliation and again after cache persistence before returning to the transaction boundary. Cancellation after commit cannot reverse a completed write. The global mutation revision is conservative. Even a personal edit or a concurrent refresh for another season can invalidate an outstanding response. Retry starts a new fetch with a new fence. A stale response is never rebased.

## Manual live check

1. Use a disposable library on an owner-controlled device with the owner's existing validated Keychain credential. Keep credential screens out of recordings and logs.
2. Open one movie and one series from Discover or Search. Check localized titles, original titles, dates, status, runtime or counts, artwork and optional genres. Verify browsing alone leaves membership unchanged. Reopen while fresh and use the toolbar refresh.
3. Expand one season, then another. Verify each retains its own rows, check specials independently and open an episode with spoiler protection enabled. Confirm the title and still remain hidden when applicable.
4. Switch English and Italian, refresh, then enable airplane mode and force refresh. Verify cached content and tracking remain usable. Reconnect and retry. Exercise credential removal only in an isolated test configuration with a recoverable credential.
5. On a disposable test install restore a synthetic portable backup offline. Verify essential Details and personal actions before reconnecting. Reopen online and verify enrichment preserves prior tracking.

## Boundaries

Live provider and physical-device behavior need owner verification. Formal platform coverage including older supported OS versions and outstanding Android conformance remain open under the existing plan. R-02, R-07 and R-08 remain iOS dispositions pending coordinated Android evidence. No new parity claim, calendar refresh, background scheduling, notifications, widget refresh, distribution or release audit.

## Synthetic simulator evidence

`SearchUITestFixture.swift` serves synthetic responses and the existing synthetic artwork. `BingeeUITests.testM43RemoteDetails` opens qualified movie and TV results sharing ID 1399. A second movie request fails offline. The first season request waits eight seconds and returns HTTP 429. Retry returns two dated episodes.

| Scenario | iPhone 17 | iPad A16 |
| --- | --- | --- |
| Localized and original titles, release date, runtime and status | [Movie](M4_3-evidence/iPhone-Movie.png) | [Movie](M4_3-evidence/iPad-Movie.png) |
| Cached movie with network failure | [Offline](M4_3-evidence/iPhone-Offline.png) | [Offline](M4_3-evidence/iPad-Offline.png) |
| Series and aggregate counts | [Series](M4_3-evidence/iPhone-Series.png) | [Series](M4_3-evidence/iPad-Series.png) |
| Expanded season request | [Loading](M4_3-evidence/iPhone-Loading.png) | [Loading](M4_3-evidence/iPad-Loading.png) |
| Rate limit | [Retry](M4_3-evidence/iPhone-Retry.png) | [Retry](M4_3-evidence/iPad-Retry.png) |
| Committed episodes and next eligible projection | [Episodes](M4_3-evidence/iPhone-Episodes.png) | [Episodes](M4_3-evidence/iPad-Episodes.png) |

## Reproduction

Run from the repository root in zsh with the populated GRDB checkout. The iPad test can also use the generated xctestrun directly.

```zsh
base=(-scheme Bingee -derivedDataPath /private/tmp/BingeeM41DD -disableAutomaticPackageResolution -parallel-testing-enabled NO)
phone=(-destination 'platform=iOS Simulator,name=iPhone 17')
pad=(-destination 'platform=iOS Simulator,name=iPad (A16)')
ui=(-only-testing:BingeeUITests/BingeeUITests/testM43RemoteDetails)
xcodebuild "${base[@]}" "${phone[@]}" -configuration Debug build
xcodebuild "${base[@]}" "${phone[@]}" test "${ui[@]}" -resultBundlePath /tmp/phone43c.xcresult
xcodebuild "${base[@]}" "${phone[@]}" -configuration Release build
xcodebuild test-without-building -xctestrun /tmp/BingeeM41DD/Build/Products/Bingee_Bingee_iphonesimulator26.5-x86_64.xctestrun "${pad[@]}" -parallel-testing-enabled NO "${ui[@]}" -resultBundlePath /tmp/pad43.xcresult
xcodebuild "${base[@]}" "${pad[@]}" test -only-testing:BingeeTests/{MetadataRefreshM43Tests,MetadataM24Tests,DetailsAndCollectionsM33Tests,TMDBProviderM41Tests,TMDBClientTests,ArtworkM42Tests,LocalizationAndAccessibilityM35Tests,ReleaseEventIndexR3Tests,PersistenceTests,BackupOperationalRestoreTests}
xcodebuild "${base[@]}" "${pad[@]}" test-without-building "${ui[@]}" -resultBundlePath /tmp/pad43final.xcresult
xcrun xcresulttool export attachments --path /tmp/pad43final.xcresult --output-path /tmp/m43padfinal
xcrun xcresulttool export attachments --path /tmp/phone43c.xcresult --output-path /tmp/m43out
git diff --check
```


## Local results

- Debug simulator build passed. The Debug test build compiled the native screens and embedded BingeeWidgets. Release simulator build passed with BingeeWidgets embedded. Existing M3.5 redundant macro and AppIntents extraction warnings appeared during verification.
- iPhone 17 UI passed 1/1 in 96.210 s. iPad A16 passed 1/1 in 124.726 s before the wide-layout adjustment. Screenshot review caught a title overlapping the backdrop on iPad. Removed negative top padding for wide headers in preview and persisted Details. The compact iPhone layout is unchanged.
- Development runs caught fixture counter optionality, a Swift concurrency error in the delayed fixture and a missing test binding. These were fixed before testing. An extra iPad test-without-building launch stalled during simulator startup and was interrupted before any tests ran.
- **51/51 Swift Testing tests in 10 suites passed** on iPad A16 in 11.945 seconds. The first run reported three issues. The restore fixture lookup assumed a test one directory deeper, so the new suite moved into BingeeTests/Persistence. The table inventory and v2 upgrade dump now expect precisely the new empty media_details table alongside all unchanged previous rows. The rerun passed the full selection. Result bundle on this host was `/tmp/BingeeM41DD/Logs/Test/Test-Bingee-2026.12.15_03-48-55--0800.xcresult`.
- `MetadataRefreshM43Tests.swift` uses the M4.1 test URLProtocol and in-memory credential repository, fixed UTC clock and production GRDB. The eight held-response cases passed for sharing, last cancellation, credential removal and replacement, language switch, concurrent favorite, operational restore and superseding reconciliation. Other tests cover the nanosecond boundary, future timestamps, force and cache hit, 401, 429, malformed data, transport failure, missing credentials, failure at cache insertion, independent seasons, missing/null lists and explicit empty evidence. M2.09 operational trace covers identity, unmatched rows, preservation and conflicts. The remaining suites exercise restore, schema and upgrades, local Details, localization, provider, client and artwork.
- `git diff --check` passed. No live token or production service was used.
- Final iPad A16 UI rerun passed 1/1 in 75.190 s. The six linked iPad images are from this run. Both titles now sit below the backdrop. All 12 synthetic captures were visually checked and all 12 report links resolve.
