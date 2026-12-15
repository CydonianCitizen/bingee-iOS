# M5.1 · Native Viewing History

2026-12-15 · Local working tree based on `8ecd9204e04816bfc617df06816c7bfa818ee6a8`, including existing uncommitted M4 work. Intel x86_64 macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2 in Swift 6 mode, GRDB 7.12.0, iOS 26.5 Simulator. Minimum deployment remains 17.0.

## M5.01 · Repository and facts

[PersonalTrackingStore+History.swift](../../Bingee/Data/Persistence/PersonalTrackingStore+History.swift) provides `history(_:)` and `observeHistory(_:)`. Each window reports filtered parent and viewing-fact counts, generation, revision, timezone, evaluation date and both paging directions. The read uses current movie and episode viewing rows regardless of collection membership or abandonment. Removing the fact removes it from History. A series completion supplies its instant and optional manual day on its episode groups, never an additional event. No season events or rewatch inference.

[AppDatabase.swift](../../Bingee/Data/Persistence/AppDatabase.swift) installs the read-only SQLite scalar function `history_day` on each GRDB connection. The projection freezes the injected timezone identifier per read. A manual movie epoch day takes precedence. Otherwise the shared PortableInstant civil projection applies the offset at the signed whole second and floor-divides local seconds. A coarse three-day child search range only prunes candidates before the exact zone test. A later time today is allowed, a later civil day is excluded. Signed seconds and nanoseconds stay separate through decoding, including the instant immediately before midnight. The formatted date never enters SQL or a write. This follows R-12 within the local tzdata baseline. R-01 remains an Android exception under D-03. No timestamp text ordering is used.

## M5.02 · Keyset window

Ordering is ascending by signed effective epoch day, portable kind (MOVIE before SERIES), then canonical TMDB decimal identifier using SQLite BINARY text order, consistent with the existing minimum literal alias policy. Source is fixed to TMDB by the schema. Grouping by the resolved media owner before selecting the primary alias avoids multiplying rows. For example, 10 precedes 2 at equal kind and day. Child order is season, episode, then TMDB episode ID. The schema enforces unique positions. Neither cursor needs a database row ID.

A first read takes the newest 30 groups in reverse then presents them ascending. The boundary divides two limited keyset queries into strictly earlier and inclusive later rows. Moving earlier keeps up to 60 on the right. Moving later keeps up to 59 on the left plus the pivot and up to 30 new rows. The window never exceeds 90. Ordinals give edge availability without OFFSET. The child query batches selected owners and days in a VALUES relation and ranks matching watched episodes per group. Only 20 children and a lookahead per group cross the SQL boundary. More replaces that group's slice using the last child's key. First episodes returns to its start. All data is reread in one transaction on every move.

The GRDB refreshable observation tracks database writes, app activation, significant-time, timezone and calendar-day notifications. Delivery rejects odd restore generations, older coordinates and obsolete zone/day values. An incompatible revision drops child cursors and revalidates the portable viewport key. A missing key falls back to the newest page. Restore discards the entire position and expansion state. [RootTabView](../../Bingee/App/RootTabView.swift) keeps the filter outside the existing generation-reset navigation paths. View-scoped tasks cancel on disappearance or request replacement and check the request token and filter before publishing. The UI never appends data from separate snapshots.

## M5.03 · Native interface

[YourBingeeView](../../Bingee/Features/YourBingee/YourBingeeView.swift) opens [HistoryView](../../Bingee/Features/YourBingee/HistoryView.swift) in the existing personal stack. List, localized Section headers, toolbar Picker, DisclosureGroup, NavigationLink, Button, ProgressView and ContentUnavailableView use system behavior and materials. No custom gestures, glass drawing or explicit motion. ScrollViewReader positions the latest group and anchors page changes at the previous edge. Stable keys and retained expansion state support returning from Details. Editing stays in Details. MediaPosterView uses the shared artwork service. The offline fixture shows the standard fallback. Episode labels use the watched-only spoiler policy and omit episode artwork entirely. [EN/IT catalog](../../Bingee/Resources/Localizable.xcstrings).

[DOMAIN-HISTORY-001/002](../../ios-bootstrap-v2/specs/DOMAIN.md), [F-23](../../ios-bootstrap-v2/specs/FEATURE_MATRIX.md), [R-01 and R-12](../../ios-bootstrap-v2/audit/RISKS.md) and [CONF-H](../../ios-bootstrap-v2/audit/CONFORMANCE.md) are present. No separately labeled UX-04 or V-04 entry was located in the checkout. The increment's explicit native UI and verification requirements supplied that scope.

## Swift CONF-H · History slice

[HistoryM51Tests](../../BingeeTests/Persistence/HistoryM51Tests.swift) prepares and confirms the sealed [v3 parity fixture](../../ios-bootstrap-v2/backup/fixtures/valid-v3-parity.json) through BackupRestoreService. The test verifies Italian preferences, clock 2026-06-02T12:00:00Z, Europe/Rome, no provider refresh. The actual history dictionary equals the [sealed expected history](../../ios-bootstrap-v2/backup/expected/parity-projection.json). Movie 1399 has 2026-05-31. Both series groups have 2026-06-01, with episode IDs 100, 111, 112 and 211 in order and special 100. Three parents, five facts. Series 1399 remains distinct from movie 1399. Exact .125001009 fractions survive. The test also restores with an active observation and replays an obsolete child request across another restore.

This is Swift evidence for History only. Android execution, remaining CONF-H projections, formal platform checks, physical-device VoiceOver and release verification remain outstanding. M5.04 and later functionality, including statistics, and the M8 independent audit are outside this run.

## Reproduction

Run from the repository root in zsh. Simulator targets use the installed iOS 26.5 runtime. The app scheme embeds BingeeWidgets. Result paths were temporary local bundles.

```zsh
base=(-scheme Bingee -derivedDataPath /private/tmp/BingeeM41DD -disableAutomaticPackageResolution -parallel-testing-enabled NO)
phone=(-destination 'platform=iOS Simulator,name=iPhone 17')
pad=(-destination 'platform=iOS Simulator,name=iPad (A16)')
ui=(-only-testing:BingeeUITests/BingeeUITests/testM51History)
tests=(-only-testing:BingeeTests/HistoryM51Tests -only-testing:BingeeTests/PersonalTrackingM21Tests -only-testing:BingeeTests/PersonalTrackingM22Tests -only-testing:BingeeTests/CollectionsAndContinueWatchingM23Tests -only-testing:BingeeTests/MetadataM24Tests -only-testing:BingeeTests/DetailsAndCollectionsM33Tests -only-testing:BingeeTests/HomeM32Tests -only-testing:BingeeTests/FoundationM31Tests -only-testing:BingeeTests/LocalizationAndAccessibilityM35Tests -only-testing:BingeeTests/BackupOperationalRestoreTests -only-testing:BingeeTests/RestoreRecoveryR2Tests -only-testing:BingeeTests/MetadataRefreshM43Tests)
xcodebuild "${base[@]}" "${phone[@]}" build-for-testing
xcodebuild "${base[@]}" "${phone[@]}" -configuration Release build
xcodebuild "${base[@]}" "${phone[@]}" build
xcodebuild "${base[@]}" "${phone[@]}" test "${tests[@]}" -resultBundlePath /tmp/ht2.xcresult
xcodebuild "${base[@]}" "${pad[@]}" test-without-building "${ui[@]}" -resultBundlePath /tmp/hpad.xcresult
xcodebuild "${base[@]}" "${phone[@]}" test-without-building "${ui[@]}" -collect-test-diagnostics never -resultBundlePath /tmp/hui2.xcresult
```

[Native UI tests](../../BingeeUITests/BingeeUITests.swift) use isolated, synthetic M3.3 data or an empty profile without credentials. The [navigation regression](../../BingeeTests/DetailsAndCollectionsM33Tests.swift) now uses the real History route. The initial focused unit run had 72 passes and one failure. The synthetic episode's December air date correctly prevented a June viewing edit. The rerun uses an earlier synthetic air day, checks metadata observation and adds the autumn overlap test. Production validation was unchanged.

## Native simulator captures

| State | iPhone 17 | iPad (A16) |
| --- | --- | --- |
| Populated, light | [iPhone](M5_1-evidence/iphone-light.png) | [iPad](M5_1-evidence/ipad-light.png) |
| Movies | [iPhone](M5_1-evidence/iphone-films.png) | [iPad](M5_1-evidence/ipad-films.png) |
| TV Series | [iPhone](M5_1-evidence/iphone-series.png) | [iPad](M5_1-evidence/ipad-series.png) |
| Expanded group | [iPhone](M5_1-evidence/iphone-expanded.png) | [iPad](M5_1-evidence/ipad-expanded.png) |
| Dark | [iPhone](M5_1-evidence/iphone-dark.png) | [iPad](M5_1-evidence/ipad-dark.png) |
| Accessibility XL | [iPhone](M5_1-evidence/iphone-large.png) | [iPad](M5_1-evidence/ipad-large.png) |
| Empty | [iPhone](M5_1-evidence/iphone-empty.png) | [iPad](M5_1-evidence/ipad-empty.png) |

Both final XCUITest runs passed (one test per device, iPhone 244.152 s and iPad 312.731 s). Each checked both filter changes, all three Details destinations, retention of the expanded group on return, and the empty state. All 14 English captures above were visually inspected. Italian coverage is via the string catalog, localization regressions and restored preferences. The UI runs did not exercise a live artwork provider, VoiceOver speech, Reduce Motion settings or pixel-level anchor stability during long-window eviction.

## Build and regression results

- Debug and Release incremental iPhone simulator builds passed. Both products include the BingeeWidgets extension binary. Xcode reported skipped App Intents metadata extraction because the target lacks an AppIntents dependency. No Swift compiler warnings appeared in the final app builds.
- Final Debug test run passed **74/74 across 12 suites** in 8.833 s, including all four History tests in 1.010 s. Coverage includes movie and episode tracking, metadata, Details, lifecycle, collection and Continue Watching projections, localization, operational restore and recovery. No Android or device tests were run.
- Fixed data covers pre-epoch values, same-today Rome/Los Angeles reprojection, manual precedence, day rollover, spring gap, autumn repeated hour, midnight nanoseconds, future exclusion, alias ownership, abandoned and out-of-library facts, movie/episode edits and removal, equal-day ties, eviction in both directions, filter changes and deleted anchor fallback.

## M5.09 baseline

One Debug simulator run on an isolated in-memory GRDB queue. The deterministic dataset has 3,000 same-day movies plus 3,000 same-day episodes of one series with two aliases and inverse episode IDs. This gives 6,000 facts and 3,001 groups. Measurements use ContinuousClock around the repository action and GRDB statement profiling on the test connection only.

| Action | End-to-end | Parent SQL | Child SQL |
| --- | ---: | ---: | ---: |
| Latest 30 | 59.79 ms | 38 ms | 17 ms |
| Episodes 21–40, coherent reread | 56.70 ms | 36 ms | 16 ms |
| Four earlier moves combined | 199.64 ms | 36, 36, 37, 36 ms | 15, 15 ms, then series evicted |

Six parent statements and four child statements were asserted. A film-only window skips the child query. Existing media alias owner, season and episode position, viewing key and chronology indexes are available. No schema migration was added. The returned graph is bounded. Computing exact filtered totals and ranking dynamic civil groups still requires scanning eligible facts and SQLite sorting. A large single group can require ranking more children than are returned. These timings provide a starting point for M5.09, without device latency or production-size guarantees.
