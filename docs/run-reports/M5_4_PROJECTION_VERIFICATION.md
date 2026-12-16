# M5.4 · Projection verification

15 December 2026 · M5.09 · Swift, offline

Base revision `8ecd9204e04816bfc617df06816c7bfa818ee6a8` plus the existing uncommitted M3–M5 working tree, including untracked M5 sources and tests. The base alone cannot reproduce this run. Changes for this increment are tests, a shared synthetic seed, reports and plan. No production, schema, wire, bootstrap or Android changes.

## Evidence boundary

The [History](M5_1_VIEWING_HISTORY.md), [Viewing](M5_2_VIEWING_STATISTICS_WATCH_TIME.md) and [Insights](M5_3_RATING_TASTE_NATIVE_CHARTS.md) reports retain their original commands and diagnostics. Their final focused runs passed 74/74, 81/81 and 63/63 respectively. These selections overlap. The new serial run supplies the milestone count.

Applied [owner decisions](../adr/OWNER_DECISIONS.md), [DOMAIN-HISTORY-001/002 and DOMAIN-STATS-001…003](../../ios-bootstrap-v2/specs/DOMAIN.md), [CONF-H](../../ios-bootstrap-v2/audit/CONFORMANCE.md) and [risks](../../ios-bootstrap-v2/audit/RISKS.md). The checkout lacks separate definitions for V-04, V-10 and UX-04. Those labels below refer to the supplied M5.09 scenarios. The broader CONF-H contract also covers other milestones and native comparison.

## Sealed Swift projections

[HistoryM51Tests](../../BingeeTests/Persistence/HistoryM51Tests.swift), [ViewingM52Tests](../../BingeeTests/Persistence/ViewingM52Tests.swift) and [ProjectionM54Tests](../../BingeeTests/Persistence/ProjectionM54Tests.swift) use isolated in-memory production databases. BackupRestoreService prepares and confirms the [fixture](../../ios-bootstrap-v2/backup/fixtures/valid-v3-parity.json). The clock is fixed at 2026-06-02T12:00:00Z in Europe/Rome. Italian comes from restored settings, with it_IT for display formatting. No provider or refresh is started. Tests compare repository results with the [independent JSON](../../ios-bootstrap-v2/backup/expected/parity-projection.json). The immutable file retains its historical status text.

| Slice | Swift observation checked |
| --- | --- |
| History | Three groups and five facts. TMDB movie 1399 on May 31 by manual date. June 1 has TMDB series 1399 with special 100 and regular 111, 112, plus TMDB series 1400 with 211. No extra completion group or cross-kind collision. Parent membership also checked against fixture ownership. |
| Viewing | One movie, one currently completed series, three regular episodes. Movie 97, series 69, total 166 known minutes. One missing episode runtime makes series time incomplete. |
| 2026 | May 97 movie minutes, June 69 series minutes. All ten other buckets equal empty activity including zero missing counts. |
| Personal ratings | One each at 7 and 9, zero in eight other buckets. Mean 8.0, Italian `8,0`. |
| Taste | All contains only TMDB genre 18, two titles. Empty radar axes below three genres preserve the ranking without inventing dimensions. |
| R-01 | TMDB series 1399 latest 112, next 113. Historical Android lexical latest 111 is the documented D-03 exception. No Android execution inferred. |

## Consistency and V-04 / V-10

Each History window reads totals, parents and children together. Viewing reads lifetime, completion, periods, ratings and Taste together, optionally including collection previews. Separate observers can deliver at different times. The integration checkpoints compare generation and revision after writes settle and verify dashboard coordinates within its own read. No global atomic UI repaint is assumed.

| Scenario | Evidence and invariant |
| --- | --- |
| Date and watch changes | M5.4 moves a movie and an episode to June 2, checks retained nanos, removes and re-marks each, and compares History membership to Viewing. M5.1 checks manual precedence and removal. M5.2 checks episode month movement, unchanged lifetime on edit and restoration after re-marking. |
| Ratings and Taste | M5.4 removes, creates and modifies a rating, then replaces the database. [InsightsM53Tests](../../BingeeTests/Persistence/InsightsM53Tests.swift) separates all-rated from watched owners, exercises last qualifying episode removal, alias deduplication, canonical labels, legacy-only exclusion, provider namespaces and scope rankings. |
| Completion and metadata | M5.2 observes incomplete coverage, two unknown durations, 64-bit totals, abandonment and resume, membership removal, rollover, fake provider enrichment and changed season coverage. Current completion can fall while earlier watch facts and historical completion remain. M5.3 enriches genres without moving activity or selected year. |
| R-12 | Rome and Los Angeles reproject instant-based days while manual dates remain civil. M5.1 and M5.2 cover pre-epoch values, spring gap, autumn overlap, midnight, future visibility and date changes without writes. M2.2 exercises New York, Lord Howe, Godthab and Apia including rejection of 2011-12-30 without persistence. |
| R-01 | M2.3 checks positional ties and exact last-watch order. Sealed timestamps include whole seconds and 3, 6 and 9 fractional digits. History orders children by episode position. Signed seconds and nanos remain authoritative. |

### Invalidation

M5.1 observes the series filter across restore, replays a stale child request, changes filters and deletes a retained pivot. M5.2 observes replacement of Northbound and M5.4 replays a pre-replace request after edits. M3 Home tests cover shell navigation reset and cancellation. The root owns the History filter separately from routes. A valid year survives ordinary changes. An out-of-range year falls back to the current year. Destination-local choices can disappear with a popped route.

Source review of [History](../../Bingee/Features/YourBingee/HistoryView.swift) and [Statistics](../../Bingee/Features/YourBingee/ViewingStatisticsView.swift) complements those tests. History checks cancellation, request token and filter, intersects expanded keys and revalidates anchors. Statistics checks cancellation, requested year and retry identity. Month, bucket and Taste scope select from the loaded snapshot. AppDatabase dispatches both GRDB updates and explicit refresh deliveries on the same per-observer serial queue and compares each candidate with the last accepted snapshot. Both streams suppress odd generations, decreasing coordinates and obsolete day or zone. Scope changes drop child boundaries. Parent reuse requires the same generation and filter and a surviving pivot. The restore shell drops obsolete routes. No claim of exhaustive UI scheduling or pixel-level anchor verification.

## UX-04

Reuse the [14 History captures](M5_1-evidence/), [14 Viewing captures](M5_2-evidence/) and [21 Insights captures](M5_3-evidence/). Evidence includes iPhone and iPad light, dark, empty and Accessibility XL states. Earlier UI runs exercised movie and series filters, disclosure, three Details routes and expansion on return, year and month pickers, histogram selection, shelf navigation, scope switching, ranking expansion and Your Bingee previews. The phone radar capture supplements the ranked text. Native SwiftUI navigation, controls and Charts remain system styled. No custom glass or new primitives.

English is captured. Italian coverage includes catalog regressions, restored preference and numeric formatting. Code exposes combined rows, chart labels and values, native pickers and a radar value listing axis names and counts. Formal spoken VoiceOver, Reduce Motion enabled, manual Italian layout, direct chart gestures and precise scroll retention across eviction remain unverified. Standard system adaptation alone does not establish those results.

## Environment and reproduction

Native Intel Skylake x86_64, four logical processors, 12 GiB RAM. macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2 and GRDB 7.12.0. iOS 26.5 (23F77) simulators, iPhone 17 for builds and Swift tests, also iPad (A16) for UI. No other iOS runtime installed. Minimum target remains 17.0.

Commands from the repository root, with the same screenshot-only xctestrun adjustment as [M5.3](M5_3_RATING_TASTE_NATIVE_CHARTS.md). The UI pass used the initial Debug build. Rebuilt for testing after adding the Swift tests. The reused Insights.xctestrun references the products in the same directory.

```bash
d=/private/tmp/BingeeM41DD
p="$d/Build/Products"
phone='platform=iOS Simulator,name=iPhone 17'
pad='platform=iOS Simulator,name=iPad (A16)'
base=(-scheme Bingee -disableAutomaticPackageResolution -skipPackageUpdates -parallel-testing-enabled NO -destination "$phone")
xcodebuild "${base[@]}" -derivedDataPath "$d" build-for-testing
xcodebuild "${base[@]}" -derivedDataPath /private/tmp/BingeeM41ReleaseDD -configuration Release -jobs 2 build
run_projection_tests() {
  local name=$1 dest=$2
  shift 2
  xcodebuild test-without-building -xctestrun "$p/Insights.xctestrun" -parallel-testing-enabled NO \
    -collect-test-diagnostics never -destination "$dest" "$@" -resultBundlePath "/tmp/m54$name.xcresult"
}
run_projection_tests Phone "$phone" -only-testing:BingeeUITests/BingeeUITests/testM53Sparse
run_projection_tests Pad "$pad" -only-testing:BingeeUITests/BingeeUITests/testM53Sparse
run_projection_tests Focus "$phone" -only-testing:BingeeTests/ProjectionM54Tests \
  -only-testing:BingeeTests/HistoryM51Tests -only-testing:BingeeTests/ViewingM52Tests \
  -only-testing:BingeeTests/InsightsM53Tests
run_projection_tests Full "$phone" -only-testing:BingeeTests
git diff --check
git status --short ios-bootstrap-v2
python3 - <<'PY'
import hashlib, json, pathlib
root = pathlib.Path('ios-bootstrap-v2')
files = json.loads((root / 'MANIFEST.json').read_bytes())['files']
for entry in files:
    data = (root / entry['path']).read_bytes()
    assert len(data) == entry['sizeBytes']
    assert hashlib.sha256(data).hexdigest() == entry['sha256']
print(len(files))
PY
```

Debug build-for-testing and Release build succeeded. `file` confirmed x86_64 Mach-O executables for Bingee and embedded PlugIns/BingeeWidgets.appex/BingeeWidgets in both products. Xcode skipped App Intents metadata extraction without the framework dependency. Bootstrap matched 77/77 entries with clean Git status.

The first focused development check (`m54Check`, ProjectionM54Tests excluding repeatedReads) passed one of two tests. The movie edit attempted May 30 before the June 1 release. The service correctly preserved the imported May 31 viewing date and rejected a new pre-release edit. Changed the test input to June 2. No tracking rule was relaxed.

Representative testM53Sparse passed on iPhone (182.862 s) and iPad (181.921 s), one test per device with zero failures or skips. Runs opened Statistics from Your Bingee and checked dark rating picker, Accessibility XL Taste selector and empty state. Result bundles are local and temporary.

Final focused Debug run passed **17/17 in four suites, 21.434 s**, zero failed or skipped. Includes all three M5.4 tests. The sealed Home projection also contains episode 311 on June 3. Center event count, abandoned-series exclusion in Center and notification candidates remain outside this run. Foundation reported tzdata **2026f**. Africa/Monrovia at UTC−00:44:30 split epoch seconds 2669 plus 999999999 ns and 2670 exactly across December 1969 and January 1970 in both History and monthly statistics. Other platform rule sets may differ.

## Development performance baseline

Focused run, Debug iPhone 17, in-memory GRDB queue, no concurrent UI run or build. [repeatedReads](../../BingeeTests/Persistence/ProjectionM54Tests.swift) shares the M5.3 seed with sixThousandFacts. Same-day Rome January 1970, 3,000 movies and 3,000 regular episodes of one two-alias series with inverse episode IDs, all unknown durations. There are 3,001 groups, 3,001 ratings cycling across ten buckets and one genre per owner cycling across twenty IDs. No library rows. Preview cost includes the real observable dashboard read for this distribution.

[Raw ContinuousClock measurements](M5_4_timings.csv) are wall times in ms. Exclude seed and one full warm-up cycle (iteration 0). Use 20 subsequent cycles in fixed order, midpoint median, nearest-rank p95 (19th sorted value) and maximum. Initial means first window of a new request on a warm database. Two untimed older requests fill the window before timed eviction and return. Viewing includes lifetime, completion, all twelve monthly buckets, ratings and Taste. Month detail indexes the same array with no additional SQL. Preview measures subscription through first delivery. Rating and Taste component calls are timed again inside one separate read excluding queue entry and checked against production statistics. Times overlap in scope and cannot be summed.

| Operation | Median | p95 | Max | Provisional p95 ceiling |
| --- | ---: | ---: | ---: | ---: |
| Initial History | 77.04 | 101.36 | 346.68 | 150 |
| Expanded child page 21–40 | 74.78 | 162.32 | 195.56 | 200 |
| Earlier parents, series evicted | 57.99 | 85.43 | 95.29 | 125 |
| Later parents, series returns | 81.35 | 137.68 | 182.15 | 175 |
| Viewing including monthly report | 120.94 | 162.52 | 254.82 | 200 |
| Your Bingee preview | 124.21 | 171.32 | 172.64 | 225 |
| Watched ratings | 37.52 | 47.49 | 98.73 | 75 |
| Taste across all scopes | 49.90 | 82.63 | 95.91 | 110 |

These are proposed investigation thresholds for comparable local runs, derived after measurement with roughly 20–60% headroom. All focused p95 values fit. Outliers, especially 346.68 ms on first-window loading, warrant tracking. Twenty observations give a coarse tail estimate. Repeat in isolation before attributing a regression to code. No hard maximum or minimum-device guarantee.

M5.1 single samples were 59.79 ms initial, 56.70 child and 199.64 for four earlier moves combined. The same profiled test here took 79.81, 71.37 and 434.96 respectively, including one 199 ms parent SQL sample. History is slower in this sample. Earlier evidence lacks a distribution for significance. M5.2 median 32.66 ms for activity and months predates insights. For like scope M5.3 five-sample medians were 124.06 complete, 43.03 ratings and 46.60 Taste. Corresponding current medians differ by −3.12, −5.51 and +3.30 ms. There was no prior separate preview or backward baseline.

The profiled M5.1 sequence again asserted six parent and four child statements, excluding coordination reads. History returns 30 initially, at most 90 parents and 20 children per group plus a more flag. SQL limits the parent result and ranks children before materialization with a sentinel. Film-only windows omit the child query. SQLite may still scan and sort all eligible facts. No complete History object graph is returned. Rating shelves do retain the 3,001 qualifying title summaries here. Annual activity keeps current and selected month arrays. No peak RSS or allocation trace was taken. Disk, UI frame times, larger distributions and physical-device performance remain open for M8.

## Serial confirmation and disposition

The complete serial Debug BingeeTests run on iPhone 17 passed **228/228 across 43 suites in 617.777 s**, zero failures and zero skips. Swift Testing and top-level `xcrun xcresulttool get test-results summary --path /tmp/m54Full.xcresult` agree on 228 tests. Focused cases are included in this count. The two representative UI cases ran separately. Git whitespace check passed.

The [serial run samples](M5_4_serial_timings.csv) supply a second observation under the same protocol after earlier suites. All p95 values remained below the proposed ceilings. The preview maximum merits attention on device.

| Operation | Median ms | p95 ms | Max ms |
| --- | ---: | ---: | ---: |
| Initial | 65.25 | 86.05 | 158.22 |
| Children | 63.18 | 72.33 | 77.86 |
| Earlier | 51.20 | 61.29 | 61.44 |
| Later | 73.11 | 116.70 | 124.87 |
| Viewing and months | 112.47 | 134.52 | 171.73 |
| Preview | 110.54 | 188.45 | 439.36 |
| Ratings | 34.98 | 39.47 | 48.43 |
| Taste | 38.04 | 47.33 | 146.83 |

[M5 acceptance and handoff](M5-report.md#acceptance) records Swift-side M5.A1 and local M5.A2 evidence, with M5.A3 limited to measured paging and exercised UX scenarios. No unexpected semantic divergence was found. Android, formal platform checks, physical-device performance and the independent M8 audit remain open. No M6 work was started.
