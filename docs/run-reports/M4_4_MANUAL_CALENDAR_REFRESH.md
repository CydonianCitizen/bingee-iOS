# M4.4 · Manual calendar refresh and provider integration

15 December 2026 · M4.10 and M4.11 · Local worktree based on `8ecd9204e04816bfc617df06816c7bfa818ee6a8`. The uncommitted M3.5 and M4.1–3 changes were present at entry. No Android changes, portable format changes, live credentials, background jobs or notification work.

## M4.10 implementation

- [CalendarRefresh.swift](../../Bingee/Data/TMDB/CalendarRefresh.swift) extends the shared [MetadataRefreshCoordinator](../../Bingee/Data/TMDB/MetadataRefreshCoordinator.swift) with `refreshCalendar()`. A single DB snapshot combines library and favorite owners. Abandoned series retain membership. Cached discoveries, ratings alone and retained metadata alone confer no eligibility. Grouping by local owner collapses aliases. The lexical minimum TMDB identifier matches the canonical alias used by Home, with independent movie and series namespaces. The provider receives only normal localized Details and season requests.
- The coordinator admits one full run. A task group seeds up to three children and replaces one per completion. Each child forces title Details, then processes that series sequentially after commit. A failed title does not start season fetches. Other titles continue. The SQL selection reads reconciled summaries and retained rows by local parent and season position, including zero. A missing stamp, different language, future stamp or age ≥24 hours qualifies. So does a premiere from local today minus seven days inclusive onward, or any undated, today or future episode. No 20-title limit, two-season limit or cursor applies.
- [PersonalTrackingStore+Metadata](../../Bingee/Data/Persistence/PersonalTrackingStore+Metadata.swift) and [MetadataCache](../../Bingee/Data/Persistence/MetadataCache.swift) reuse transactional parent/child reconciliation, independent cache state and event rebuilding. Missing/null episode lists fail. Omitted rows survive. Membership still gates [Home projections](../../Bingee/Data/Persistence/PersonalTrackingStore+Home.swift), including favorite-only titles.
- [AppDatabase](../../Bingee/Data/Persistence/AppDatabase.swift) migrates an empty local singleton table with `v5_calendar_refresh`. [PortableStore](../../Bingee/Data/Persistence/PortableStore.swift) clears it on replace in the same transaction. The schema inventory, migration and upgrade expectations in BingeeTests, BackupOperationalRestoreTests, PersistenceTests and ReleaseEventIndexR3Tests cover the addition. No backup field was added.

## Revision and result semantics

The run pins generation, language and credential revision. Each operation captures a fresh global revision before requesting data. The usual transaction checks still enforce generation and language. Calendar metadata commits additionally require the active job ID and either the exact revision or a continuous interval of this job’s own writes covering the captured revision through the current one. The interval advances inside the same transaction as the cache, events and global revision. A rollback cannot extend it. This relies on one worker per distinct parent and sequential work within a parent. Shared Details flights retain the initiating request’s fence.

Any outside write breaks continuity. A new fetch starting after that write can establish a new interval. Older responses crossing it are rejected, even for an unrelated personal edit. There is no automatic replay of stale responses. The user can retry. Finer conflict detection is optional M8 work. The existing coordinator still cancels transport when its last consumer leaves and validates credentials during reconciliation.

`CalendarResult` counts title and season commits, skipped jobs, stale rejections and failures separately. A title can commit while a season fails. A committed subset with failures or stale responses gives a partial result. Authentication errors expose credential settings. Empty, missing-token, duplicate, cancelled and obsolete runs are distinct. The local attempt instant is recorded on admission before provider work, including empty and missing-token attempts. A duplicate does not claim an attempt. A separate fenced finalization records success only after at least one commit. No status-only update advances the personal revision. Cancellation can leave earlier valid metadata commits visible without publishing a new success time.

## Home and evidence

[HomeView](../../Bingee/Features/Home/HomeView.swift) uses the existing native toolbar and pull gesture, an inline ProgressView, localized status, Retry and a credentials link. Local sections and independent Discover shelves remain mounted. The localized absolute date and time come from the observed database. No custom controls, glass simulation or animation were introduced. See [Apple adoption guidance](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass), [custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) and [materials](https://developer.apple.com/design/human-interface-guidelines/materials).

[CalendarM44Tests](../../BingeeTests/Persistence/CalendarM44Tests.swift) shares the M4.3 URLProtocol harness and injects a UTC clock. [SearchUITestFixture](../../Bingee/Data/TMDB/SearchUITestFixture.swift) supplies deterministic DEBUG-only Home responses for [BingeeUITests](../../BingeeUITests/BingeeUITests.swift). The synthetic Home clock is fixed at 14 December 2026 12:00 UTC. Display time follows simulator settings.

### iPhone 17

[Progress](M4_4-evidence/phone-M44-Progress.png) · [Success and timestamp](M4_4-evidence/phone-M44-Success.png) · [Partial failure with retained content](M4_4-evidence/phone-M44-Partial.png) · [Italian dark mode without credentials](M4_4-evidence/phone-M44-Credentials.png)

### iPad (A16)

[Progress](M4_4-evidence/pad-M44-Progress.png) · [Success and timestamp](M4_4-evidence/pad-M44-Success.png) · [Partial failure with retained content](M4_4-evidence/pad-M44-Partial.png) · [Italian dark mode without credentials](M4_4-evidence/pad-M44-Credentials.png)

## Verification environment and reproduction

macOS 26.7.3 (25G342), Intel x86_64, Xcode 26.5 (17F42), Swift 6.3.2, GRDB 7.12.0, iOS 26.5 simulators. Debug and Release refer to the app with its embedded BingeeWidgets extension. The complete serial suite is the BingeeTests target. UI cases run separately.

```zsh
base=(-scheme Bingee -derivedDataPath /private/tmp/BingeeM41DD -disableAutomaticPackageResolution -parallel-testing-enabled NO)
phone=(-destination 'platform=iOS Simulator,name=iPhone 17')
pad=(-destination 'platform=iOS Simulator,name=iPad (A16)')
ui=(-only-testing:BingeeUITests/BingeeUITests/testM44Calendar)
xcodebuild "${base[@]}" "${phone[@]}" build
xcodebuild "${base[@]}" "${phone[@]}" test "${ui[@]}" -resultBundlePath /tmp/ui44.xcresult
xcodebuild "${base[@]}" "${phone[@]}" test -only-testing:BingeeTests/CalendarM44Tests
xcodebuild "${base[@]}" "${phone[@]}" -configuration Release build
xcodebuild "${base[@]}" "${phone[@]}" test-without-building -only-testing:BingeeTests -resultBundlePath /tmp/full44.xcresult
xcodebuild "${base[@]}" "${pad[@]}" test-without-building "${ui[@]}" -resultBundlePath /tmp/pad44.xcresult
xcrun xcresulttool export attachments --path /tmp/pad44.xcresult --output-path /tmp/pad44shots
xcodebuild "${base[@]}" "${phone[@]}" build-for-testing
xcodebuild "${base[@]}" "${phone[@]}" test -only-testing:BingeeTests -resultBundlePath /tmp/serial44.xcresult
xcrun xcresulttool export attachments --path /tmp/ui44.xcresult --output-path /tmp/ui44shots
git diff --check
python3 - <<'PY'
import hashlib, json, pathlib
root = pathlib.Path('ios-bootstrap-v2')
for entry in json.loads((root / 'MANIFEST.json').read_text())['files']:
    data = (root / entry['path']).read_bytes()
    assert len(data) == entry['sizeBytes']
    assert hashlib.sha256(data).hexdigest() == entry['sha256']
PY
```

- Debug simulator build passed. An overlapping build attempt encountered a locked Xcode build database before testing. The focused rerun passed all four tests in 0.909 seconds, including seven parameterized interruptions. Temporary result bundle `Test-Bingee-2026.12.15_04-12-09--0800.xcresult` in the derived data test log.
- The held cohort reached three concurrent consumers. A duplicate request skipped. All 23 distinct parent requests and both season requests committed without stale retries. The fixture checks personal and retention rows across refresh, preserved episode events and exclusion of a favorite-only release from Home. The other series exercise committed eight seasons and returned a partial result on a failed special. A fresh old season stayed excluded while a newly reconciled premiere entered at day −7.
- iPhone 17 toolbar UI passed in 82.391 seconds. The captures show the local shelf, committed timestamp, retry and credentials link. The phone run preceded a cohort query optimization and group result aggregation adjustment. The focused suite used the updated code.
- Bootstrap SHA-256 and length checks passed for all 77 entries. Existing AppIntents extraction and redundant Swift Testing macro warnings appeared in the Debug test build.
- Release simulator build passed with the embedded extension. iPad (A16) UI passed in 111.807 seconds using the updated Debug binary. All eight captures were visually checked. The UI automation used the toolbar. The pull gesture shares the same async function and was not separately automated.
- The initial serial run identified two obsolete schema counts in BackupImportAcknowledgementTests. The dump now requires all 18 original sentinel tables populated and only media_details and calendar_refresh empty. The total including restore_state and grdb_migrations is 22. The post-restore test still checks every table’s row count. The import acknowledgment, bytes, writer limits, fixtures and backup implementation are unchanged.
- The initial 210-test run finished with three assertion failures in two tests. The third assertion was the v1 upgrade dump in MediaIntegrityR2Tests. It now verifies that both new tables are empty before comparing all original rows, just like the v2 upgrade check. An intermediate test-without-building launch was interrupted to include this correction. A new calendar rollback test also forces cache insertion to abort after a valid response and verifies the unchanged Home projection and revision evidence.

## Final results and handoff

**211/211 tests in 39 suites passed** in 565.938 seconds on iPhone 17, serial Debug, `/tmp/serial44.xcresult`. All five CalendarM44Tests passed in 0.681 seconds, including the forced rollback. Both corrected schema tests passed. The full run includes TMDBClientTests, TMDBProviderM41Tests, SearchM41Tests, ArtworkM42Tests, MetadataRefreshM43Tests, MetadataM24Tests, PersonalTrackingM21/M22, CollectionsAndContinueWatchingM23, HomeM32, DetailsAndCollectionsM33, LocalizationAndAccessibilityM35, ReleaseEventIndexR3, persistence, restore and recovery suites. The existing operational trace supplies Swift-side CONF-G coverage. The bootstrap check and git diff --check passed.

M4.A1 and M4.A2 pass for the controlled Swift scope. M4.A3 passes for the executed system, UX and Swift operational checks. See [the milestone assessment and consolidated live procedure](M4-report.md) for evidence boundaries. No local implementation blocker remains for M5 planning. M5 was not started.
