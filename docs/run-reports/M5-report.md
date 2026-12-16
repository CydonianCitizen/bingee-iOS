# M5 · Viewing History and Statistics

15 December 2026 · Local Swift milestone report

M5.01–M5.08 are implemented. M5.09 consolidates local projection verification. [Run details, commands, limitations and measurements](M5_4_PROJECTION_VERIFICATION.md) describe the uncommitted working tree on `8ecd9204e04816bfc617df06816c7bfa818ee6a8`. No new production code was needed for M5.09.

## Delivery

| Task | Implemented and exercised locally |
| --- | --- |
| M5.01 | Effective civil dates, qualified parents, specials and independent viewing facts |
| M5.02 | Bidirectional parent paging, bounded children, snapshot totals and restore invalidation |
| M5.03 | [Native History](M5_1_VIEWING_HISTORY.md), filters, disclosure, Details navigation and localized states |
| M5.04 | Lifetime viewing, current completion, integer minutes and missing-runtime counts |
| M5.05 | [Viewing and Watch Time](M5_2_VIEWING_STATISTICS_WATCH_TIME.md), year range, zero-filled months and period selection |
| M5.06 | Personal watched ratings, distribution, average and ordered shelves |
| M5.07 | Canonical scoped Taste, ranking, sparse state and radar |
| M5.08 | [Native insights and previews](M5_3_RATING_TASTE_NATIVE_CHARTS.md), Charts, textual alternatives and Your Bingee |
| M5.09 | Production restore, independent comparisons, mutation checkpoints, bounded reads, UI evidence and development budgets |

## Acceptance

**M5.A1 · Swift M5 slices verified.** Production restore of [valid-v3-parity.json](../../ios-bootstrap-v2/backup/fixtures/valid-v3-parity.json) at 2026-06-02T12:00:00Z in Europe/Rome with Italian settings and no provider refresh matched the [sealed oracle](../../ios-bootstrap-v2/backup/expected/parity-projection.json). May 31 TMDB movie 1399 and June 1 series 1399 (100 special, 111, 112) and 1400 (211) yielded three groups. One movie, one completed series and three regular episodes yielded 97 May plus 69 June minutes, 166 known with incomplete series time. Other months were empty. Ratings 7 and 9 occurred once each, all others zero, mean 8.0 displayed as 8,0. All Taste counted two titles for TMDB 18 with no synthetic radar. Latest 112 and next 113 follow D-03 exact chronology. Android's historical 111 is the approved R-01 difference. No unexpected M5 projection mismatch observed. Native Android comparison and wider CONF-H remain pending.

**M5.A2 · Local snapshot and invalidation checks passed.** History and dashboard coordinates agreed after committed changes. Date edits, unwatch and re-mark, rating removal and re-entry, restore, fresh filters and stale requests were exercised. Tests cover timezone changes and rollover, abandonment and resume, metadata enrichment and newly aired episodes reducing current completion. V-04/V-10 coverage includes exact fractional ordering, manual dates, Rome and Los Angeles, DST gaps and overlaps, skipped Apia day, historical Monrovia offset, specials, unknown runtimes, unwatched ratings and legacy labels. R-12 remains runtime-dependent (tzdata 2026f). Observation ordering, cancellation and selection guards were reviewed alongside restore and deleted-anchor tests. Separate screens observe their own committed snapshots. Exhaustive UI race injection and pixel-level scroll position during eviction remain unverified.

**M5.A3 · Local paging and measured budgets met. Formal UX and device acceptance open.** The 6,000-fact Debug sample retained 30 initial and up to 90 parents with 20 children per group. Focused p95 in ms was 101.36 initial, 85.43 earlier, 137.68 later, 162.32 children, 162.52 complete statistics including months, 47.49 ratings, 82.63 Taste and 171.32 preview. See the [baseline and provisional thresholds](M5_4_PROJECTION_VERIFICATION.md#development-performance-baseline) for maxima, query counts and limitations. These budgets describe development on this simulator only.

UX-04 evidence spans [History](M5_1-evidence/), [Viewing](M5_2-evidence/) and [Insights](M5_3-evidence/). Native English phone and tablet flows exercised navigation and return, filters, groups, period and rating pickers, Taste ranking and dashboard previews across standard, dark, empty and large-text states. Italian catalog and formatting checks and accessible textual labels complement screenshots. Spoken VoiceOver, Reduce Motion settings, manual Italian layout and direct chart interaction remain open. No manual Liquid Glass emulation or styling change.

## Verification and handoff

On the local x86_64 Mac with macOS 26.7.3, Xcode 26.5 and iOS 26.5 simulators, Debug and Release app builds included BingeeWidgets. Final focused Swift tests passed **17/17** and the complete serial Debug suite passed **228/228 in 43 suites** (617.777 s). Representative Statistics UI passed **1/1 on iPhone 17 and 1/1 on iPad (A16)**. No failures or skips in final runs. The preliminary 1/2 result came from a pre-release test edit corrected without changing tracking semantics. Bootstrap sizes and SHA-256 matched 77/77. The serial benchmark also met the proposed p95 thresholds, with a 439.36 ms preview maximum.

Ready for M6 planning within the local scope. Native Android comparison, formal ARM64/Xcode 27.2 platform verification, older supported OS coverage, accessibility review and physical-device certification remain pending. Only iOS 26.5 was installed here. Center and notification projections remain outside the verified M5 slices. The comprehensive release audit stays with M8. M6.01 has not started.
