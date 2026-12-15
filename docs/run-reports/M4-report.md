# M4 · TMDB and offline integration

Local milestone summary · 15 December 2026 · Intel Mac · Base `8ecd9204e04816bfc617df06816c7bfa818ee6a8` plus the uncommitted workspace.

## Scope and evidence

| Increment | Interfaces and local evidence |
| --- | --- |
| [M4.1](M4_1_TMDB_PROVIDER_NATIVE_SEARCH.md) · M4.01–04 | TMDBClient, credential snapshots, DTOs and TMDBSearchService. SearchController and native Search handle debounce, pages, stale results and membership. 63 focused tests and three simulator UI runs passed in that increment. |
| [M4.2](M4_2_DISCOVER_IMAGE_SERVICE.md) · M4.05 and M4.09 | Independent Discover shelves and retry. ArtworkService bounds memory, encoded storage, decode and concurrency. 52 focused tests plus five phone and one tablet UI cases passed. |
| [M4.3](M4_3_REMOTE_DETAILS_METADATA_REFRESH.md) · M4.06–08 | Cache-first Details, lazy episodes, MetadataRefreshCoordinator and GRDB reconciliation. 51 focused tests plus phone and tablet Details passed. |
| [M4.4](M4_4_MANUAL_CALENDAR_REFRESH.md) · M4.10–11 | Home pull and toolbar share one job. All membership and favorite owners participate, including abandoned series. Up to three titles run concurrently. Forced title commits determine season selection alongside retained rows. A local revision interval permits disjoint commits within this job. Successful subsets can advance the observed timestamp. See the linked report for the selection boundaries, transaction rules, commands, results and screenshots. |

Counts from different increments overlap. They should not be added.

## Consolidated live TMDB procedure · pending

Use a disposable local profile and harmless titles. Record device, OS, app revision, language and outcome. Keep secrets, authorization headers, private history and credential screens out of logs, screenshots and artifacts.

1. Launch without credentials. Verify local Home, Details and tracking. From Privacy & Credentials validate an invalid synthetic value, then enter an authorized read token privately on device. Confirm validation and persistence across relaunch.
2. Search by movie and series. Type rapidly, change scope, load another page, exercise empty results, disconnect for a failed page and retry. Confirm retained rows, deduplication and membership after reopening.
3. Open Home and check both Discover shelves, navigation and membership actions. Check image loading, offline placeholders and cached artwork. Verify spoiler protection before opening an unwatched episode.
4. Open movie and series Details. Verify localized metadata, force refresh and reopen from cache. Expand regular and special seasons individually. Check that opening one does not eagerly request all others. Change language and verify the next fetch uses it.
5. Seed library titles, an abandoned series and an independent favorite. Record personal facts and the visible calendar. Pull to refresh, try the disabled toolbar while busy, then refresh with the toolbar. Verify the last-success time, releases, Continue Watching, unchanged personal facts and absence of favorite-only events.
6. Interrupt connectivity during a run and retry. Verify a successful subset can update the time and total failure preserves it. Remove or revoke access during a fetch. Confirm local navigation and authentication recovery. Reconnect and verify retry. On a disposable profile only, restore a synthetic backup offline and check essential Details and calendar before reauthentication.
7. Repeat key actions in English and Italian with VoiceOver, larger text, Reduce Motion and both appearances on compact and regular layouts. Record only sanitized observations. Remove the test credential locally afterward.

## Acceptance assessment

- **M4.A1** · Controlled provider scope covered by the Search, Discover, Details and season tests above. These exercise pagination, authentication, rate limiting, independent retries, stale responses, artwork and missing versus explicit empty season payloads. Real TMDB behavior remains pending.
- **M4.A2** · Swift evidence covers local access after credential removal, simulated rejection, transport failure, cancellation and offline restore. Held requests exercise credential replacement, generation and language changes, personal mutations and superseding metadata. R-02 uses essential stored Details, R-07 preserves episode evidence, R-08 rejects obsolete commits and R-11 groups aliases by local owner.
- **M4.A3** · The checked-in bootstrap does not provide separately labeled SYS-01 or UX-02/03 checklists. The assessment uses the requested system and UX behaviors, including offline access, privacy, bounded work, native navigation, localization and accessible actions. Swift CONF-G evidence comes from operational tracking and metadata tests. Native Android execution and cross-platform comparison are still required for formal conformance.

### Remaining verification

The live procedure above, iOS/iPadOS 17 and 18 runtime coverage, physical-device VoiceOver, Reduce Motion, accessibility text sizes and network transitions, Apple Silicon verification under D-01.5 and outstanding Android gates remain pending. Simulator evidence covers selected layouts and states. No independent audit was performed. The comprehensive review remains scheduled for M8. Background rotation, notifications, widget feature work and TV Time import remain outside this increment.

## Final local verification and readiness

On macOS 26.7.3 x86_64, Xcode 26.5, Swift 6.3.2 and iOS 26.5, Debug and Release simulator builds passed with BingeeWidgets embedded. The final serial Debug run passed **211/211 tests across 39 suites in 565.938 seconds** after correcting two schema tests. All five calendar tests passed. The Home UI test passed on iPhone 17 and iPad (A16). All 77 bootstrap entries matched length and SHA-256. See the [run report](M4_4_MANUAL_CALENDAR_REFRESH.md) for the commands, earlier failures and detailed scope.

| Synthetic capture | iPhone 17 | iPad (A16) |
| --- | --- | --- |
| In progress | [Phone](M4_4-evidence/phone-M44-Progress.png) | [Tablet](M4_4-evidence/pad-M44-Progress.png) |
| Success and timestamp | [Phone](M4_4-evidence/phone-M44-Success.png) | [Tablet](M4_4-evidence/pad-M44-Success.png) |
| Partial failure and retry | [Phone](M4_4-evidence/phone-M44-Partial.png) | [Tablet](M4_4-evidence/pad-M44-Partial.png) |
| Credentials required | [Phone](M4_4-evidence/phone-M44-Credentials.png) | [Tablet](M4_4-evidence/pad-M44-Credentials.png) |

M4.A1–A3 pass within the executed Swift and simulator scope. M4.01–M4.11 implementation is complete locally and ready for M5 planning. Formal platform and cross-platform acceptance remain open. Work stopped at M4.11.
