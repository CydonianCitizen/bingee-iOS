# M5.3 · Rating insights, Taste and native Statistics

Run on 2026-12-15 from the existing dirty worktree at `8ecd9204e04816bfc617df06816c7bfa818ee6a8`. The uncommitted M5.1 and M5.2 implementations are part of the baseline. macOS 26.7.3 (25G342), Intel x86_64, Xcode 26.5 (17F42), Swift 6 mode, GRDB 7.12.0, iOS 26.5 Simulator. Minimum deployment remains 17.

## Scope and evidence

[DOMAIN-STATS-001…003](../../ios-bootstrap-v2/specs/DOMAIN.md), [F-24…27](../../ios-bootstrap-v2/specs/FEATURE_MATRIX.md), [CONF-H](../../ios-bootstrap-v2/audit/CONFORMANCE.md) and the supplied M5.3 scenarios govern this increment. Separate V-04, V-10 and UX-04 documents were unavailable in this checkout. Checked the pinned [WatchedStatistics.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/domain/model/WatchedStatistics.kt), [StatisticsScreen.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/feature/profile/StatisticsScreen.kt) and [YourBingeeScreen.kt](https://github.com/CydonianCitizen/bingee/blob/f204d8ec23f43b10d6500093676f83369b8bcaf2/app/src/main/java/com/cydoniancitizen/bingee/feature/profile/YourBingeeScreen.kt). Android source review supplies reference semantics only.

## M5.06 and M5.07

[PersonalTrackingStore+Insights](../../Bingee/Data/Persistence/PersonalTrackingStore+Insights.swift) projects watched owner IDs by union of movie facts and series owning at least one watched regular episode. Library membership, abandonment and completion do not gate these facts. Specials alone never qualify. The separate allRatedStatistics read omits that gate. Both paths use only the M2 ratings table. Writes and timestamp semantics are unchanged.

Each rated owner contributes one lightweight shelf record. SQLite sorts updated seconds and nanos descending with nulls last (the current schema requires both), then source, minimum literal alias in binary text order and portable kind. This keeps movie and series IDs distinct and avoids duplicate rows through aliases. Ten zero-filled integer counts, count of titles, arithmetic mean when present, one localized decimal and maximum-relative fractions derive from the same rows.

Taste streams canonical rows in local media ID and stored genre position order. The first valid stored label wins independently in each scope. Display language follows the available offline metadata. There is no translation inference from label text. Each owner contributes once per provider and numeric ID. Legacy labels remain untouched. Count descending, source ascending and numeric ID ascending break ties. Persistence remains TMDB-only. The pure ranking test exercises separate namespaces. The reference genre metric is title count. Known minutes and incomplete flags stay in Viewing.

[PersonalTrackingStore+Viewing](../../Bingee/Data/Persistence/PersonalTrackingStore+Viewing.swift) reads the two additional projections in the same GRDB read or tracked observation as lifetime, completion and months. Dashboard mode also projects the existing bounded collection preview from that transaction. The M5.2 even-generation, revision, civil day, time zone and refresh gates remain active. RootTabView resets navigation on replacement. Shelf references come directly from the current snapshot. Only the numeric selection is held in the UI. Errors propagate to retry states. The additional queries never fetch episode graphs, rich caches or per-title details. Memory for shelf records grows with qualifying ratings.

## M5.08

[ViewingStatisticsView](../../Bingee/Features/YourBingee/ViewingStatisticsView.swift) keeps reporting selections independent of [StatisticsInsights](../../Bingee/Features/YourBingee/StatisticsInsights.swift). Swift Charts uses exact counts over zero through the peak, with a minimum domain height of one. Native chart selection and a ten-option menu Picker both select a shelf. The default is the most recently updated qualifying vote. MediaPosterView and typed title links reuse artwork and Details. [YourBingeeView](../../Bingee/Features/YourBingee/YourBingeeView.swift) uses lifetime counts, the shared duration formatter, incomplete warning and the first three entries of each media ranking alongside the existing collection previews, History and Statistics routes.

The radar uses SwiftUI Canvas because Charts lacks a conventional polygonal radar mark. It takes the first six counts divided by their maximum, guards zero, and requires at least three axes. Numbered spokes link to a wrapping legend. The accessibility value includes every axis name and exact count. Native rows show four ranks initially and a Button expands the full list. No custom gestures, motion, glass simulation or chart dependency. Native controls use system styling per [Apple adoption guidance](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass), [custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) and [materials](https://developer.apple.com/design/human-interface-guidelines/materials). [EN/IT catalog](../../Bingee/Resources/Localizable.xcstrings) uses plural variation for title counts.

## Verification method

[InsightsM53Tests](../../BingeeTests/Persistence/InsightsM53Tests.swift) covers watched versus all-rated titles, special-only exclusion, out-of-library facts, update and removal, alias and kind ties, scope-specific ranking, multilingual duplicates, equal labels, legacy exclusion, metadata observation, dashboard coordinates, expansion, normalization and provider separation. [ViewingM52Tests](../../BingeeTests/Persistence/ViewingM52Tests.swift) checks the sealed oracle and the enlarged synthetic dataset. [BingeeUITests](../../BingeeUITests/BingeeUITests.swift) launches isolated profiles with [HomeFixture](../../Bingee/Data/Persistence/HomeFixture.swift), no credentials and no live provider dependency.

Reproduction from the repository root in zsh, with the simulator scheme embedding BingeeWidgets.

```zsh
dd=/private/tmp/BingeeM41DD
phone='platform=iOS Simulator,name=iPhone 17'
pad='platform=iOS Simulator,name=iPad (A16)'
xcodebuild -scheme Bingee -derivedDataPath "$dd" -disableAutomaticPackageResolution -parallel-testing-enabled NO -destination "$phone" -skipPackageUpdates build-for-testing
xcodebuild -scheme Bingee -derivedDataPath /private/tmp/BingeeM41ReleaseDD -disableAutomaticPackageResolution -destination "$phone" -configuration Release -jobs 2 build
p="$dd/Build/Products"
python3 - "$p" <<'PY'
import plistlib,glob,sys
p=sys.argv[1]
x=plistlib.load(open(glob.glob(p+'/Bingee_*.xctestrun')[0],'rb'))
for c in x['TestConfigurations']:
    for t in c['TestTargets']:
        t['PreferredScreenCaptureFormat']='screenshots'
plistlib.dump(x,open(p+'/Insights.xctestrun','wb'))
PY
base=(test-without-building -xctestrun "$p/Insights.xctestrun" -parallel-testing-enabled NO -collect-test-diagnostics never)
tests=()
for t in ViewingM52Tests InsightsM53Tests HistoryM51Tests PersonalTrackingM21Tests PersonalTrackingM22Tests CollectionsAndContinueWatchingM23Tests MetadataM24Tests DetailsAndCollectionsM33Tests LocalizationAndAccessibilityM35Tests MetadataRefreshM43Tests; do
    tests+=("-only-testing:BingeeTests/$t")
done
xcodebuild "${base[@]}" -destination "$phone" "${tests[@]}" -resultBundlePath /tmp/m53tests.xcresult
ui=(-only-testing:BingeeUITests/BingeeUITests/testM53Insights -only-testing:BingeeUITests/BingeeUITests/testM53Sparse)
xcodebuild "${base[@]}" -destination "$phone" "${ui[@]}" -resultBundlePath /tmp/m53phone.xcresult
xcodebuild "${base[@]}" -destination "$pad" "${ui[@]}" -resultBundlePath /tmp/m53pad.xcresult
```

## Swift CONF-H subset

The production BackupRestoreService prepared and applied [valid-v3-parity.json](../../ios-bootstrap-v2/backup/fixtures/valid-v3-parity.json) with explicit replace confirmation. Fixed instant 2026-06-02T12:00:00Z, Europe/Rome, restored Italian, provider refresh disabled. The observed result matched the direct read and [parity-projection.json](../../ios-bootstrap-v2/backup/expected/parity-projection.json).

| Projection | Swift observed |
| --- | --- |
| Personal counts in order 1 through 10 | 0, 0, 0, 0, 0, 0, 1, 0, 1, 0 |
| Rated / mean / it_IT | 2 / 8.0 / 8,0 |
| Taste All | TMDB 18, two titles, one ranked genre, insufficient radar data |
| Movies / completed series / regular episodes | 1 / 1 / 3 |
| Movie / series / combined known minutes | 97 / 69 / 166 |
| Incomplete series runtime | true, one missing episode runtime |

## Simulator evidence

The linked captures use English synthetic data. The expanded example deliberately contains more canonical genres than the sealed case. The sparse dark profile has regular viewing but no canonical genres or ratings. The empty profile has no viewing facts.

| Surface | iPhone 17 | iPad (A16) |
| --- | --- | --- |
| Your Bingee | [Preview](M5_3-evidence/phone-Dashboard.png) | [Preview](M5_3-evidence/pad-Dashboard.png) |
| Lifetime and monthly chart | [Statistics](M5_3-evidence/phone-Lifetime.png) | [Statistics](M5_3-evidence/pad-Lifetime.png) |
| Taste | [All](M5_3-evidence/phone-All.png) · [radar](M5_3-evidence/phone-Radar.png) | [All and radar](M5_3-evidence/pad-All.png) |
| Movie scope | [Movies](M5_3-evidence/phone-Movies.png) | [Movies](M5_3-evidence/pad-Movies.png) |
| Series scope | [Series](M5_3-evidence/phone-Series.png) | [Series](M5_3-evidence/pad-Series.png) |
| Expanded genres | [Ranking](M5_3-evidence/phone-Expanded.png) | [Ranking](M5_3-evidence/pad-Expanded.png) |
| Personal histogram and shelf | [Rating 9](M5_3-evidence/phone-Ratings.png) | [Rating 9](M5_3-evidence/pad-Ratings.png) |
| Sparse, dark | [Sparse](M5_3-evidence/phone-dark.png) | [Sparse](M5_3-evidence/pad-dark.png) |
| Empty | [Empty](M5_3-evidence/phone-empty.png) | [Empty](M5_3-evidence/pad-empty.png) |
| Accessibility XL | [Taste](M5_3-evidence/phone-large.png) | [Taste](M5_3-evidence/pad-large.png) |

## Local outcomes

Both UI tests passed on each device. The initial Insights and sparse runs took 242.120 and 211.636 seconds on iPhone, 247.580 and 208.428 seconds on iPad. Reviewing the first captures exposed a short first poster constraining a longer adjacent title. The shelf now reserves three lines and widens at accessibility sizes. The final Insights reruns included opening Northbound in Details from the 9/10 shelf and passed in 162.114 seconds on iPhone and 162.689 seconds on iPad. These used the same command with only testM53Insights and result bundles m53finalphone and m53finalpad. The sparse, large, empty and phone expanded captures come from the initial runs. The other captures come from the reruns. Exported using `xcrun xcresulttool export attachments --path <bundle> --output-path <directory>` and checked visually.

Debug build-for-testing succeeded. Earlier local attempts included a wrong working directory and contention on Xcode’s build database. Repeated from the project root after the overlapping build ended. Removed an unused ambiguous plural key and restarted Release with the corrected sources. A separate iPhone 17e test attempt stalled during startup and was interrupted. The reported test runs used the already booted iPhone 17. The first 63-test run passed. After adding populated-to-restored shelf replacement, the repeated 63 tests across 10 suites passed in 10.874 seconds (m53finaltests). This includes M2 tracking, M5.1 History and M5.2 Viewing. The simulator logs include skipped App Intents metadata extraction and an earlier existing redundant #require warning in LocalizationAndAccessibilityM35Tests.

Release build succeeded. Verified the x86_64 app binary and embedded BingeeWidgets.appex/BingeeWidgets binary in both Debug and Release products. Final Debug build-for-testing and the instrumented run after Release completed passed **63/63 tests in 10 suites, 10.452 seconds** (same selections, /tmp/m53measured.xcresult). No Swift compiler warnings in the final incremental builds. Bootstrap paths have no Git changes.

## Initial timings for M5.09

The deterministic in-memory dataset has 3,000 movies and 3,000 regular episodes of one aliased series in January 1970, with 3,001 personal ratings cycling over ten values and one genre per owner cycling over twenty IDs. ContinuousClock measured the complete async viewingStatistics(year: 1970) read. A second read timed the two component functions separately and checked their outputs against that snapshot. Component times exclude queue entry and are independent samples. Seeding, collection previews and UI rendering are excluded.

| Debug simulator milliseconds | 1 | 2 | 3 | 4 | 5 | Median |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Complete statistics | 132.43 | 158.36 | 112.46 | 119.53 | 124.06 | 124.06 |
| Watched ratings | 41.68 | 59.06 | 37.27 | 43.03 | 46.59 | 43.03 |
| Taste, all scopes | 38.87 | 48.41 | 46.60 | 39.97 | 47.69 | 46.60 |

## Remaining limits

These samples describe one simulator and synthetic distribution. They do not measure disk or device performance. M5.09 remains unstarted. No Android execution or full CONF-H comparison, formal platform acceptance, deferred verification or M8 release audit was performed. No iOS 17/18 runtime was installed. Native Picker interaction was exercised. Direct chart gestures, spoken VoiceOver, Reduce Motion settings, manual Italian layout, live artwork and injected read-error UI retry remain unverified. No commit, push, format change or Android production edit.
