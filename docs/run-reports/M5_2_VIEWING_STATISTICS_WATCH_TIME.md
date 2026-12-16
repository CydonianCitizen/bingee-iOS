# M5.2 · Viewing statistics, Watch Time and reporting periods

2026-12-15 · Local working tree based on `8ecd9204e04816bfc617df06816c7bfa818ee6a8`, including uncommitted M5.1 and earlier changes. Intel x86_64 macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6 mode, GRDB 7.12.0, iOS 26.5 Simulator. Minimum deployment remains iOS/iPadOS 17.

## M5.04 · Cohorts and duration

[PersonalTrackingStore+Viewing.swift](../../Bingee/Data/Persistence/PersonalTrackingStore+Viewing.swift) exposes `viewingStatistics(year:)` and `observeViewing(year:)`. Each movie viewing and regular episode viewing contributes once by the local key behind its qualified aliases. Movie and series numbers can coincide. Neither library membership nor rich detail cache is required (R-02). Season zero contributes nothing. There is no completion event in the activity stream and no rewatch ledger.

[Shared season aggregation](../../Bingee/Data/Persistence/PersonalTrackingStore+CollectionsAndContinueWatching.swift) now exposes the existing SQL body and summary decoder to the viewing query. It streams one series of summaries at a time for non-abandoned candidates with regular progress. M2 SeriesProgressPolicy supplies current derived completion. Coverage uses declared counts and explicit known emptiness independently of fetch freshness. Current evaluation is available from the local model, so historical evidence cannot override it. A newly trackable unwatched episode can lower completion without changing historical facts. Abandonment excludes completion only.

Each ViewingActivity holds movie and episode counts, known Int64 minutes and missing counts. Missing runtime adds zero known minutes and flags the component and combined time. Zero known minutes with activity remains distinct from an empty period. SQLite integer sums and checked combined addition reject overflow. Neither average durations nor series-level estimates are used.

## M5.05 · Calendar and observation

The pinned [WatchedStatistics.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/domain/model/WatchedStatistics.kt) and [PersonalViewingEntry.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/core/model/PersonalViewingEntry.kt) distinguish all recorded activity from monthly facts through today. A manual movie day wins. Otherwise M5.1 history_day projects signed instant seconds in the frozen zone, without round-tripping timestamps through display strings or altering nanos (R-01, R-12). The first visible year through today is a lazy range. Empty or invalid selections use the current year. Unknown runtimes still establish a visible month.

One GRDB read or tracked observation reads coordination coordinates, grouped activity by day and type, and ordered season summaries. Swift retains only current and requested year arrays of twelve months. Month detail comes directly from that snapshot. There are no per-title queries or Taste inputs. The existing refresh hub handles clock and timezone changes. Observations reject odd generations, regressions in generation/revision and mismatched day/zone. Root navigation resets after replacement. The screen checks cancellation and request identity before publishing.

[ViewingStatisticsView](../../Bingee/Features/YourBingee/ViewingStatisticsView.swift) replaces the placeholder via RootTabView and YourBingeeView. A native List displays lifetime totals, missing counts, a Swift Charts bar per month in known minutes, a selection rule and textual month detail. Native year/month pickers supplement iOS 17 chartXSelection. For ranges beyond 200 years a numeric year field avoids materializing an extreme portable range. Localizable.xcstrings supplies English and Italian text. Gregorian month names and duration units follow the locale. Chart accessibility values distinguish empty and incomplete months. System presentation, Dynamic Type and appearance are retained without custom animation or glass.

## Verification scope

[ViewingM52Tests](../../BingeeTests/Persistence/ViewingM52Tests.swift) exercises production restore, observation, coverage, aliases, runtime enrichment with a fake provider, DST and edits. DetailsAndCollectionsM33Tests follows the renamed route. BingeeUITests uses DEBUG-only synthetic HomeFixture data through BingeeApp. No provider credentials or personal data are needed. The checkout has no separate V-04, V-10 or UX-04 entries under those labels. The requested scenarios, DOMAIN-STATS-001, DOMAIN-HISTORY-001 and F-24/F-25 govern this run.

### Commands and local environment

Executed from the repository root with zsh. The simulator app scheme embeds BingeeWidgets.appex in Debug and Release. Both builds succeeded. The initial test build reported a pre-existing redundant #require in LocalizationAndAccessibilityM35Tests.swift:103. Xcode also logged App Intents metadata extraction skips.

```zsh
base=(-scheme Bingee -derivedDataPath /private/tmp/BingeeM41DD -disableAutomaticPackageResolution -parallel-testing-enabled NO)
phone=(-destination 'platform=iOS Simulator,name=iPhone 17')
pad=(-destination 'platform=iOS Simulator,name=iPad (A16)')
ui=(-only-testing:BingeeUITests/BingeeUITests/testM52Statistics)
tests=(-only-testing:BingeeTests/ViewingM52Tests -only-testing:BingeeTests/HistoryM51Tests -only-testing:BingeeTests/PersonalTrackingM21Tests -only-testing:BingeeTests/PersonalTrackingM22Tests -only-testing:BingeeTests/CollectionsAndContinueWatchingM23Tests -only-testing:BingeeTests/MetadataM24Tests -only-testing:BingeeTests/DetailsAndCollectionsM33Tests -only-testing:BingeeTests/HomeM32Tests -only-testing:BingeeTests/FoundationM31Tests -only-testing:BingeeTests/LocalizationAndAccessibilityM35Tests -only-testing:BingeeTests/BackupOperationalRestoreTests -only-testing:BingeeTests/RestoreRecoveryR2Tests -only-testing:BingeeTests/MetadataRefreshM43Tests)
xcodebuild "${base[@]}" "${phone[@]}" build-for-testing
xcodebuild -scheme Bingee -derivedDataPath /private/tmp/BingeeM41ReleaseDD -disableAutomaticPackageResolution "${phone[@]}" -configuration Release -jobs 2 build
xcodebuild "${base[@]}" "${phone[@]}" test "${tests[@]}" -resultBundlePath /tmp/m52t.xcresult
xcodebuild "${base[@]}" "${pad[@]}" test-without-building "${ui[@]}" -collect-test-diagnostics never -resultBundlePath /tmp/m52pad.xcresult
export products=/tmp/BingeeM41DD/Build/Products
python3 - <<'PY'
import os,glob,plistlib
p=os.environ['products']
x=plistlib.load(open(glob.glob(p+'/Bingee_*.xctestrun')[0],'rb'))
for c in x['TestConfigurations']:
 for t in c['TestTargets']:
  t['PreferredScreenCaptureFormat']='screenshots'
plistlib.dump(x,open(p+'/Viewing.xctestrun','wb'))
PY
function runViewingTests() {
 local name=$1
 shift
 xcodebuild test-without-building -xctestrun "$products/Viewing.xctestrun" -parallel-testing-enabled NO -collect-test-diagnostics never "$@" -resultBundlePath "/tmp/m52$name.xcresult" >"/tmp/m52$name" 2>&1
}
runViewingTests units "${phone[@]}" "${tests[@]}"
runViewingTests phone "${phone[@]}" "${ui[@]}"
runViewingTests pad2 "${pad[@]}" "${ui[@]}"
runViewingTests final "${phone[@]}" "${tests[@]}"
```

The first Swift run had four failed assertions in two tests that selected the wrong history entry by position. The first iPad run stalled during dark presentation while diagnostic collection was active. Both processes were interrupted. Reruns used a temporary copy of the generated xctestrun with screenshot capture in place of video and disabled diagnostic collection. The second Swift run exposed a test race with the preceding membership update. Tests now select explicit civil dates and start a fresh observation after membership removal, verifying a day change at constant revision. Debug build-for-testing was repeated after test fixes.

### Swift CONF-H subset

The production BackupRestoreService prepared and committed [valid-v3-parity.json](../../ios-bootstrap-v2/backup/fixtures/valid-v3-parity.json) with 2026-06-02T12:00:00Z in Europe/Rome, restored Italian preferences and no provider refresh. Observation moved from empty to a new even generation and matched the direct read. The [sealed viewingStatistics oracle](../../ios-bootstrap-v2/backup/expected/parity-projection.json) matched 1 watched movie, 1 completed series, 3 regular episodes, 97 movie minutes, 69 series minutes and 166 combined. One regular episode lacked runtime. May held all 97 movie minutes and June all 69 known episode minutes. The other ten buckets had zero counts, zero minutes and no missing runtimes. The special did not contribute.

### Native Statistics screenshots

One focused XCUITest passed on each of iPhone 17 and iPad (A16). It opened Statistics from Your Bingee, selected 2025 and June with native pickers, then exercised dark mode, Accessibility XL and empty data. English UI screenshots were exported from the two successful result bundles using xcresulttool export attachments. The synthetic month shows 51 known minutes for one regular episode.

| State | iPhone 17 | iPad (A16) |
| --- | --- | --- |
| Lifetime and incomplete time | [iPhone](M5_2-evidence/phone-light.png) | [iPad](M5_2-evidence/pad-light.png) |
| Chart and June breakdown | [iPhone](M5_2-evidence/phone-chart.png) | [iPad](M5_2-evidence/pad-chart.png) |
| Year picker | [iPhone](M5_2-evidence/phone-years.png) | [iPad](M5_2-evidence/pad-years.png) |
| Month picker | [iPhone](M5_2-evidence/phone-months.png) | [iPad](M5_2-evidence/pad-months.png) |
| Dark | [iPhone](M5_2-evidence/phone-dark.png) | [iPad](M5_2-evidence/pad-dark.png) |
| Accessibility XL | [iPhone](M5_2-evidence/phone-large.png) | [iPad](M5_2-evidence/pad-large.png) |
| Empty | [iPhone](M5_2-evidence/phone-empty.png) | [iPad](M5_2-evidence/pad-empty.png) |

### Final Swift results and M5.09 baseline

The final iPhone 17 Debug run passed **81/81 tests in 13 suites** in 9.636 seconds of Swift Testing time, including all seven ViewingM52Tests, M2 tracking and metadata, operational restore, recovery, M4.3 refresh, localization and M5.1 History. Both UI tests passed separately. The final Debug test binary included the corrected rollover test.

The M5.1 synthetic distribution uses 3,000 movies plus 3,000 regular episodes on one aliased series in an in-memory GRDB queue. All 6,000 facts have unknown runtime and fall in January 1970 in Rome. Five consecutive ContinuousClock measurements around the complete async viewingStatistics(year: 1970) call, excluding seeding, took 32.66, 34.54, 32.43, 36.97 and 29.43 ms. Median **32.66 ms**. Earlier runs with concurrent simulator and build work varied substantially. These are local baseline samples for M5.09. They do not measure disk, device, widely distributed dates, or UI rendering.

### Remaining work

Native Android execution, remaining CONF-H slices, tzdata differences, formal platform acceptance, physical VoiceOver and the M8 independent release audit remain open. No iOS 17/18 simulator was installed. The UI runs used the native picker path and English screenshots. Direct chart gestures, manual Italian and assistive-technology review, and fault-injected UI retry were not exercised. Rating insights, Taste and dashboard integration remain outside M5.2. No bootstrap, portable semantics or Android production changes were made.
