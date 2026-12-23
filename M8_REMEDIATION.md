# M8 remediation register

**2026-12-20 · NO-GO · Batches 01–06 authorized by owner request.** All 37 findings mapped. Original severity counts before merging are 0 P0, 9 P1, 20 P2 and 8 P3. Each row is one work item. Multiple IDs share work and retain their individual priorities. Batch headings describe execution order within M8. They do not authorize execution.

## Evidence and baseline

- [A1 Global](codex://threads/01a28f14-7112-7022-a89a-7f3a0b349980) · 14/20. f449248 plus 39 modified and 23 untracked entries. Intel, Xcode 26.5 (17F42), iPhone 17 simulator 26.5, GRDB 7.12.0. Bootstrap 77/77. Signed serial Debug BingeeTests passed 280/281 in 49 suites (553.160 s). One catalog failure produced two assertions in BingeeAuditSigned.log lines 804–806. Interrupted unsigned Keychain, preparation and timing failures cleared on signed rerun and are excluded.
- [A2 Code Quality](codex://threads/01a28f34-0643-7922-9146-262e613f4fcb) · 15/20. f449248 plus M7 and polish edits. Static review of 55,915 Swift lines. No runtime tests. The seven-action [summary](.impeccable/audit/2026-12-19T16-49-35Z__project.md) omitted the view split and unused persistence APIs.
- [A3 UI/UX](codex://threads/01a28f37-f8c7-7160-90c6-8616d5c0217f) · 14/20. Working copy through Polish Batch 03, exact SHA unspecified. Use final findings table order for IDs. Local Bingee-UX-20261219-0937/index.html contains 33 captures including earlier evidence. Synthetic Debug 26.5 simulator journey completed on iPhone 17 Pro. iPad A16 reached Movie Details, Italian Discover passed on isolated retry after timeout, landscape and touch checks passed. Performance provisional.
- Register HEAD 2735004 has local changes. Git does not show f449248 as its ancestor. Neither commit alone identifies the audited working copies. Before implementation record candidate SHA and diff, match the cited symbols and rerun each scenario. Record changed or absent paths with evidence. A1 unit results cannot close the earlier [M7 integration](docs/run-reports/M7-report.md) Statistics failure or establish hardware behavior.

Static observations describe code paths. Downstream races, privacy exposure and performance impact remain risks unless explicitly reproduced. For each risk run the stated test first, then document reproduction and regression or justify disposition with evidence. Retain the current architecture, transactional fences, native SwiftUI controls and iOS 17 support. No new dependencies or wire changes.

## Work queue

### Batch 01 · Restore safety and acquisition

| Work and original severity | Evidence and limits | Action and acceptance |
|---|---|---|
| Membership · A1-F01 P1 | SearchController 268–294 and DiscoverView 151 omit optional fences accepted by AppDatabase 722–730. Stale writes possible. | Capture displayed generation and revision. Suspend Add and Remove across replace or metadata update. Reject stale actions transactionally, refresh both screens and verify restored membership and newer metadata survive. |
| Preferences · A1-F02 P1 | SettingsView 244–315, 426–456, 515–523 launches independent unfenced writes. Ordering and restore race untested. | Serialize or coalesce writes against observed coordinates. Delay theme, language, spoilers and notifications across restore. Restored preferences survive and rapid valid edits retain the last choice. |
| Restore during edits · A2-F01 P1 | Observed and direct paths diverge at MediaDetailView 165/1911, EpisodeDetailsView 113/584 and CollectionDetailView 191/744. Stale edit impact unverified. | Apply immediate and observed values through the same local logic in MediaDetailView, EpisodeDetailsView and CollectionDetailView. Force both arrival orders across replacement with the same IDs. Old dialogs, undo, drafts, expansion and feedback clear on generation change, stale writes fail and ordinary updates preserve edits. |
| Coordinated import · A1-F03 P1 | BackupFileCoordinator 49–94 returns the URL before reading. Provider replacement race unverified. | Acquire bounded owned bytes inside the accessor for existing prepareImport(data:). Move or replace the source on accessor exit. Preview and apply must use identical bytes. Cancellation, oversize and read failure leave the library intact. |
| Share cleanup · A1-F14 P2 | BackupFileCoordinator 97–157 tracks staging only in memory. Orphans possible after termination. | Kill during sharing and relaunch. Sweep only expired app-owned folders, preserve active and unrelated files and verify staged file protection. |

#### Batch 01 evidence · 2026-12-19

**Implemented all five findings. Local verification has an exception.** The stock restore UI deadline failed twice. Keep the timing investigation open under regression reliability and device verification. No later batch started.

- Candidate 2735004961d3922a936eebacd8643d7b4cba727f. All cited paths present. Entry diff had 247 mode-only changes (100644 → 100755, `git diff --binary | shasum` f1c8abe0b67da79f93b5ff5911c510464eb9fb3b) and this untracked register. Preserved those modes. No wire, schema, dependency or bootstrap changes.
- Signed Debug baseline with a temporary probe replaying the old unfenced calls after a synthetic Android v3 restore. 16/17 passed in SearchM41Tests, DetailsAndCollectionsM33Tests and SettingsAndBackupM34Tests. Both assertions in the restore probe failed. Restored membership disappeared and the spoiler flag changed. This forced the write order at the store boundary, without relying on UI timing.
- A1-F01. Search and Discover capture the rendered member set, generation and revision together. Both actions use the existing transactional fence and reread membership on conflict. SearchM41Tests holds Add across newer metadata and Remove across same-ID replace. Checks cover title, membership, personal facts and qualified identity.
- A1-F02. Each settings editor serializes taps from its observed preferences and coordinates, advancing only for changes committed by that queue. SettingsAndBackupM34Tests replays old theme, language, spoilers and notification edits after restore and checks rapid edits, duplicate choices and a competing revision.
- A2-F01. A host model of the previous assignments retained pending state only with immediate refresh first. Media, Episode and Collection now route both arrivals through local apply methods, discard older values, reset editors and feedback on generation change and suppress late feedback. Missing records carry coordinates for preview writes. DetailsAndCollectionsM33Tests exercises both orders with same-ID SQLite snapshots and the reset callback, plus ordinary updates and stale writes. This is state-level coverage of the race.
- A1-F03. A Foundation probe replaced a file immediately after the NSFileCoordinator accessor returned and the escaped URL read replacement bytes. The accessor now acquires bounded, cancellable Data before returning. SettingsAndBackupM34Tests replaces the file at accessor exit, removes it after preview and applies the original plan. It also checks read failure, cancellation, oversize and unchanged coordinates.
- A1-F14. Startup sweeps once before scenes can stage shares. Chosen grace period 24 hours by directory modification time. Only UUID folders under the owned temporary root containing exclusively recognized exports or interrupted staging files qualify. New staging folders and shared files request complete protection. Tests inspect the file attribute and preserve recent folders, unrelated files and lookalikes.

**Verification.** Intel x86_64 macOS 26.7.3, Xcode 26.5 (17F42), Swift 6.3.2, GRDB 7.12.0. Signed iPhone 17 simulator iOS 26.5, deployment target 17.0. Source and regression diff `git -c core.filemode=false diff -- Bingee BingeeTests | shasum` 9542ed41b63a4d542fede45c38de6244d0f5cfc3.

```sh
destination='platform=iOS Simulator,id=EFA51C14-905F-4339-8D43-D3E4C129B624'
for configuration in Debug Release; do
  xcodebuild -project Bingee.xcodeproj -scheme Bingee -destination "$destination" -configuration "$configuration" build
done
xcodebuild -project Bingee.xcodeproj -scheme Bingee -destination "$destination" -configuration Debug -parallel-testing-enabled NO \
  -only-testing:BingeeTests/SettingsAndBackupM34Tests -only-testing:BingeeTests/SearchM41Tests \
  -only-testing:BingeeTests/DetailsAndCollectionsM33Tests -only-testing:BingeeTests/StartupRecoveryF2Tests \
  -only-testing:BingeeUITests/BingeeUITests/testM33DetailsSeasonsEpisodesAndYourBingee \
  -only-testing:BingeeUITests/BingeeUITests/testM34SettingsBackupPreviewConfirmationAndRestore \
  -only-testing:BingeeUITests/BingeeUITests/testM41NativeSearchFlow \
  -only-testing:BingeeUITests/BingeeUITests/testM42Discover test
```

Both builds passed. First patched run 21/23. Three observation streams emitted odd admission before even commit. The test now checks rejection of late admission and compares both arrival orders at commit. FileProtectionType cast returned nil on simulator. The regression checks mode 0600, accepts missing simulator metadata, checks the protection value when available and requires complete protection on device. Final signed unit run 23/23 in 3.432 s. Physical lock-state behavior, real cloud providers and the full release matrix remain open.

The same run included a temporary XCTest probe, `testBatchOneShareTermination`, removed after use. Launch with the synthetic M3.3 fixture, open Your bingee → Settings → Backup & Restore → Share backup, wait for ActivityListView and terminate the app. In the simulator data container the 11,166-byte staged JSON survived the next launch with mode 0600. Set only that UUID folder’s modification time to 2026-12-16 01:00 Pacific. The following launch removed it.

**UI exception.** Combined run 4/5 including the probe. Details and Collections, Search, Discover and the share termination probe passed. Settings restore reached confirmation but exceeded 25 s waiting for `backup.result.done`. Console evidence only for the combined run (11-03-28). Xcode failed to save its result bundle with `mkstemp: No such file or directory`. The isolated rerun started while Xcode was still finalizing that bundle.

- Same destination, Debug, serial, `-only-testing:BingeeUITests/BingeeUITests/testM34SettingsBackupPreviewConfirmationAndRestore test-without-building` (11-22-22) failed at the same deadline. A screenshot showed the Italian progress indicator. The failure hierarchy exported with `xcrun xcresulttool export attachments` showed “Ripristino completato”, “Fine” with the expected identifier and “Orbite” on Home. No lost result demonstrated.
- Diagnostic only (11-27-23). Same selector with `test`, temporarily extending only that wait to 150 s. Passed in 185.871 s. Wait began at 125.49 s, result captured at 169.23 s, Done tapped and restored Italian Home verified. Original 25 s assertion restored. Cause of delay unconfirmed. This does not constitute a clean regression run.

### Batch 02 · Privacy and signing preparation

| Work and original severity | Evidence and limits | Action and acceptance |
|---|---|---|
| App declarations · A1-F04 P1 | Confirmed built app contained only GRDB’s empty accessed-API manifest. AppSettingsStore 50–88 uses defaults and ArtworkService 192 reads timestamps. Submission outcome unknown. | Inventory actual app and extension uses, validate applicable reasons and add app-owned declarations. Inspect packaged manifests and privacy report in signed archive, including GRDB. |
| Signing ownership · A1-F19 P3 | Base.xcconfig 16–20 local overrides compete with hardcoded teams in project.pbxproj 492/516/539/560. Provisioning risk. | Under D-05 choose one team source. Verify resolved Debug and Release settings for app and widget on a clean checkout and with local override, then inspect signed entitlements. |

#### Batch 02 evidence · 2026-12-19

- Entry 2735004961d3922a936eebacd8643d7b4cba727f plus Batch 01, `git diff --binary | shasum` d0af65b391727dbe343189cd2efab67e9e2bf4a1 and untracked register. Intel macOS 26.7.3, Xcode 26.5 (17F42), GRDB 7.12.0. Prior audit Debug app had only GRDB manifests. Reproduced a resolved Debug app team without local config and found the same override in all four target configurations.
- A1-F04. [Apple reason definitions](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons) applied in `Bingee/PrivacyInfo.xcprivacy`. CA92.1 covers AppSettingsStore private defaults. Test hosts isolate defaults by run. C617.1 covers artwork cache eviction and temporary share cleanup in owned containers. 3B52.1 covers BackupInputReader’s size hint for user-selected Files imports. Widget and shared projection use files in the App Group without shared defaults or timestamp reads. No direct boot-time, disk-space or active-keyboard APIs found in either target. No widget reason inferred from group membership.
- A1-F19. Removed target teams. Both configurations inherit Base.xcconfig’s empty default and optional ignored Signing.local.xcconfig. No distribution team selected. D-05 remains deferred.
- Signing matrix 8/8. In a temporary clean `git archive HEAD` with the candidate diff applied and manifest copied, ran `xcodebuild -project Bingee.xcodeproj -target Bingee -target BingeeWidgets -sdk iphoneos -configuration "$configuration" -showBuildSettings -json` for Debug and Release, first without local settings, then with `DEVELOPMENT_TEAM = TESTTEAM01` in the temporary Config/Signing.local.xcconfig. Both targets resolved empty then TESTTEAM01. Canonical app ID, .widgets suffix and group.com.cydoniancitizen.bingee unchanged.
- Batch 01 simulator build loop above with `-derivedDataPath /tmp/m8b02/dd` passed Debug and Release. For both configurations and targets, `codesign --verify --strict` passed. `codesign -d --entitlements :-` showed empty ad hoc signature entitlements. `otool -s __TEXT __entitlements` showed simulated identifiers with FAKETEAMID and the canonical group matching both Info.plists.
- Unsigned arm64 packaging passed with `xcodebuild -project Bingee.xcodeproj -scheme Bingee -destination 'generic/platform=iOS' -configuration Release -derivedDataPath /tmp/m8b02/dd -archivePath /tmp/m8b02/Bingee.xcarchive CODE_SIGNING_ALLOWED=NO archive`. Before test injection, `find` and `plutil -lint` / `-p` on both simulator builds and the archive found valid app-root and GRDB_GRDB.bundle manifests only. App reasons matched the inventory. GRDB’s accessed-API and collected-data arrays were empty, tracking false.
- **Open for both findings.** `security find-identity -v -p codesigning` returned zero valid identities. After D-05 provisioning, inspect both device signatures and provisioning profiles for the selected team, IDs and App Group. Recheck packaged manifests and [generate the Organizer privacy report](https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests) on that signed archive. App data collection disclosures and submission acceptance remain unverified.
- Signed Debug iPhone 17 simulator 26.5, 38/38 in seven suites (4.483 s). Used the Batch 01 test command with the same derived data path as Batch 02 builds, retaining the four unit suites, omitting UI tests and adding `-only-testing:BingeeTests/PackagingM8Tests -only-testing:BingeeTests/ArtworkM42Tests -only-testing:BingeeTests/WidgetM73Tests`. New checks verify app-root reasons and reject project team overrides.

### Batch 03 · Localization and regression reliability

| Work and original severity | Evidence and limits | Action and acceptance |
|---|---|---|
| Catalog · A1-F16 P2, A3-F09 P3 | Confirmed test failure. Both EN and IT assertions flag the same empty key at Localizable.xcstrings 4–6. No visible translation loss established. | Trace the extracted literal, remove the empty entry at source and rebuild. Require the regenerated catalog and unchanged LocalizationAndAccessibilityM35Tests to pass in both languages. |
| Stored language · A1-F07 P2 | BingeeApp 194–210, 342–349 leaves initial English override unset. Relaunch mismatch inferred. | Apply either saved locale on initial observation. Select English on Italian OS and reverse. Verify UI, Quick Actions and stored preference agree after cold launch and restore. |
| Reliable regression checks · A2-F06 P2, M7.10 Statistics | BingeeUITests 16–35, 68 has 33 coordinate or positional matches across the scan. June watch-time assertion failed twice. Product defect unverified. | Use identified controls and assert destinations in EN/IT on phone and tablet. Document unavoidable XCTest exceptions. Check visibility before scrolling. Verify the expected June value independently with a fixed clock, then run the full suite including Statistics, Backup and CONF-F without retries or skips. |

#### Batch 03 evidence · 2026-12-19

- Entry 2735004 with local Batches 01–02. Candidate `git -c core.filemode=false diff -- Bingee BingeeTests BingeeUITests | shasum` 4e6b601990be44542533135287249ada4a5ce97b. Existing untracked Batch 02 manifest and packaging tests retained. Intel macOS 26.7.3, Xcode 26.5 (17F42), GRDB 7.12.0, signed simulators 26.5.
- A1-F16, A3-F09. Prior compiler output traced the empty key to nil dialog titles in CollectionDetailView:595 and MediaDetailView:1472. Both now fall back to the existing app name. Removed the empty key. Debug sync also extracted “Export test backup”, now translated and retained manually across configurations. For each configuration copied both app catalogs to a scratch directory and ran `xcrun xcstringstool sync "$scratch"/*.xcstrings --stringsdata "$dd"/Build/Intermediates.noindex/Bingee.build/"$configuration"-iphonesimulator/Bingee.build/Objects-normal/x86_64/*.stringsdata`. Compared keys and EN/IT localization payloads against source. LocalizationAndAccessibilityM35Tests unchanged.
- A1-F07. Initial English previously inherited the OS locale. Every observed preference now drives both SwiftUI and Quick Actions. Fresh isolated launches use opposite AppleLanguages/AppleLocale and stored EN/IT, checking onboarding and Search. Italian fixtures explicitly seed the preference. SystemDestinationsM74Tests checks installed shortcut titles from first observations after parity restore and switching to English. M34 checks restored Italian Home, M35 switches back and exports. Test databases are in memory. Same-file process relaunch and SpringBoard menu presentation on hardware remain unverified.
- A2-F06, M7.10. Fixed 2026-12-14 noon UTC fixture, episode 12 watched at 1748779200, runtime 51. ViewingM52Tests independently reads one June 2025 episode, zero movies and 51 minutes. The original unconditional swipe could move the row away and the shared label could match lifetime. Select the monthly total and verify its combined native label. No calculation change. Native BackButton and backup confirmation IDs replace positional and translated taps. Check visibility before scrolling. Remaining coordinate calls are scoped to identified native switch rows (iPad exposes full width), refresh drags (controlled distance and hold) and a slider fallback only when XCTest misses the detent. Restore result waits allow 60 s based on Batch 01 timing. Underlying latency remains unexplained.
- First full iPhone 17 run (12-42-32) passed 288/288 unit tests, 36/38 UI. Monthly StaticText had an empty value. Italian XL hierarchy still showed Home after tapping the bell. Wait for seeded series and localized bell, verify Centro notifiche, then reveal event 23 if needed.
- iPad A16 94A513A1-186A-461E-8421-D3126E503F89. Initial AX startup timeout before execution. After `xcrun simctl bootstatus "$id" -b`, same serial Debug command below with iPad destination and `-only-testing:BingeeUITests/BingeeUITests/test…` for M34SettingsBackupPreviewConfirmationAndRestore, M52Statistics, M61EmptyAndLarge, M63NotificationSettings, M74AboutEnglishAndItalian and StoredLanguageOverridesSystemAtLaunch. 5/6 (14-12-37). XCTest exposed “Known watch time, 51 min” as the label. Corrected exact assertion and ran M52Statistics alone, 1/1 (14-27-33, 299.439 s).

```sh
dd=/tmp/m8b03/dd
id=EFA51C14-905F-4339-8D43-D3E4C129B624
for configuration in Debug Release; do
  xcodebuild -project Bingee.xcodeproj -scheme Bingee -destination "platform=iOS Simulator,id=$id" -derivedDataPath "$dd" -configuration "$configuration" -parallel-testing-enabled NO build
done
xcodebuild -project Bingee.xcodeproj -scheme Bingee -destination "platform=iOS Simulator,id=$id" -derivedDataPath "$dd" -configuration Debug -parallel-testing-enabled NO test
```

Debug and Release passed. Both catalog syncs preserved all 618 EN/IT entries. Second full serial run (14-41-24) passed 288/288 unit tests in 50 suites (676.763 s), including unchanged localization, Backup and CONF-F. UI 37/38 including Statistics, Italian XL, both language directions and backup journeys. No retries or skips in that run.

**Open regression gate.** PolishAppearance overshot Large to Extra Large. Reading the actual slider value alone still overshot Default. The final test-only change accounts for the two end labels and thumb margins measured on iPhone 17 (35/46 pt), drags slowly from the observed detent only on mismatch, and asserts both slider value and displayed text. Same Debug command with `-only-testing:BingeeUITests/BingeeUITests/testPolishAppearance` passed 1/1 in 316.380 s. Final diff bda11c88a345bce7cfec2bc8cddc5ffbb5b2e1de. Keep A2-F06 open pending one clean combined run and slider verification on iPad.


[Batch 03 report](M8_BATCH_03_REPORT.md). The owner stopped the final combined run during unit tests. No aggregate result is available for the final slider correction. A2-F06 remains open.

### Batch 04 · Bounded work and observation recovery

| Work and original severity | Evidence and limits | Action and acceptance |
|---|---|---|
| Calendar reads · A1-F05 P1 | PersonalTrackingStore+Home 100–155, 192–210 loads through CivilDate.max despite 20-row UI pages. WidgetPublication 38–51, 84–119 sorts again for two. Device cost unmeasured. | Query bounded pages, summaries and two widget candidates at consistent coordinates. Compare ties, counts and every page to reference data. Instrument large calendars to verify bounded materialization. |
| Startup · A1-F06 P2 | AppContainerFactory 5–32, AppContainer 26 and AppDatabase 70–109 open, migrate and recover synchronously on main actor after yield. Watchdog risk. | Move database setup off main actor. With delayed migration and interrupted restore, verify responsive progress, retry on failure and exactly one ready container after success. |
| State buffering · A1-F11 P2 | AppDatabase 825–845 defaults to unbounded snapshot buffering. Backlog risk. | Keep newest disposable state only. Stall consumers through rapid commits, verify bounded queue, final coordinates, cancellation and lossless event streams. |
| Live updates · A1-F12 P2, A2-F02 P2 | WidgetPublication 84–92 exits on error. BingeeApp 176, 229–247 refreshes once with unchanged task identity. Persistent stale app or widget state is a risk. | Inject one failure each in BingeeApp and WidgetPublication. Restart ended observations on activation. After repeated activations a later commit updates app and widget once, with no duplicate subscriptions. |
| Cached widget titles · A1-F13 P2 | BackupRestoreService 190–202 deletes projection before commit. ContinueWatchingWidget 26–44 may retain delivered entries if republication fails. | Request timeline reload on invalidation and retry publication after recovery. On hardware test commit, rollback, forced publication failure and kill. Check next timeline contains only committed titles and record any OS cache exposure window. |
| Export eligibility · A1-F09 P2, A1-F10 P2 | BackupRestoreView 382–406 evaluates twice on entry and observes preferences only. One near-50 MiB check took 12.668 s. Stale messaging possible. Export revalidates. | Evaluate once per relevant portable revision, cancel superseded work. Count one initial scan. Change episodes, media, personal facts and preferences independently. Controls follow current eligibility and export still validates. |
| TMDB transport · A1-F08 P2 | TMDBClient 116–135 checks 16 MiB after full allocation. Exhaustion untested. | Stream with a hard cap. Accept valid boundary payloads, cancel at the first excess byte even without Content-Length and verify cancellation and redirect policy. |
| Artwork I/O · A1-F15 P2, A2-F09 P3 | ArtworkService 164–204 duplicates bounded reads and scans and sorts up to 1,024 entries per publication. Scroll impact unmeasured. | Share equivalent reads and retain decoding, cancellation and corrupt eviction. Test valid, oversized and corrupt files. Profile a full cache before optimizing. Verify eviction limits and fewer scans under repeated writes without new storage. |

#### Batch 04 evidence · 2026-12-20

Entry HEAD 2735004 with local Batches 01–03. The tracked source diff at entry matched Batch 03, bda11c88a345bce7cfec2bc8cddc5ffbb5b2e1de. Synthetic data only. Intel macOS 26.7.3, Xcode 26.5 (17F42), GRDB 7.12.0, iPhone 17 simulator iOS 26.5, scheme Bingee including BingeeWidgets. No dependency, schema, deployment target or wire changes.

- **A1-F05**. Home observes SQL pages and per-period counts in the same read as preferences, day and tracking coordinates. Rank each owner's first event across all periods before taking three per period. Clamp page offsets after deletions. The widget query takes two candidates using its own title and subject order. The complete snapshot API remains available for comparison. On 1,015 events with aliases, repeated titles and Unicode ties, all 23 page requests agreed with the full result. Peak 69 returned entries including summaries, two widget candidates. This bounds Swift calendar materialization. SQLite still ranks eligible events. Device memory and latency remain unmeasured.
- **A1-F06**. The launch builder awaits concurrent SQLite setup, migration and abandoned restore recovery. Dependency wiring stays on the main actor. A gated open allows the main actor to signal progress and recovers generation 1 to 2. Factory tests cover concurrent callers, retry and persistent failure.
- **A1-F11**. Only refreshable snapshots coalesce to the newest buffered element. The stalled consumer test advances 32 revisions. Cancellation coverage retained. Event streams and restore fences unchanged.
- **A1-F12, A2-F02**. Activation changes task identity only for ended observations. Preference failure retains the last committed settings. Tests interrupt database reads for app preferences and widget publication, then restore access and exercise repeated activations and a later language commit.
- **A1-F13**. Invalidate the protected file before commit and request timeline reload immediately. Retry failed publication once from a fresh read, with generation, revision, day and zone checks. Activation also refreshes. Tests cover commit, rollback, stale writes, reopening and unavailable storage. **Open on hardware**. No physical iOS target available. Check signed App Group, process kill, actual next timeline and visibility duration of previously delivered titles. WidgetKit controls when a reload takes effect.
- **A1-F09, A1-F10**. A single observed preference and revision snapshot drives cancellable eligibility checks. Reject stale coordinates before graph extraction. Ordinary export still validates its own snapshot. The hosted screen test counts initial and subsequent checks after separate episode, media, favorite and language writes.
- **A1-F08**. Stream successful responses up to the configured cap (16 MiB by default), cancel on excess or early exit, preserve status mapping and redirect rejection. Exercise an exact valid payload, unadvertised overflow, an open response, cancellation and redirect refusal.
- **A1-F15, A2-F09**. Shared bounded disk decode for widget and app, with corrupt eviction. Cache the FIFO file list in the artwork actor. Invalidate on corruption and failed writes. Eight writes starting at 1,024 synthetic files took 0.900 s before and 0.288 s after on December 19, with one directory scan after the change. Single simulator samples, no hardware performance claim.

December 19 preflight used the Batch 03 simulator destination and derived data. Filtered to `ArtworkM42Tests/fullCacheWrites()` for the baseline. A concurrent build held the build database during one attempted run. After serialization 52 tests passed in the eight Batch 04 suites on an intermediate candidate. December 20 resumed at source diff 159354f024734d9144da8b7098f1a20a7f7bab98 with fresh derived data. First expanded run 59/60. The open nine-byte protocol stub timed out before CFNetwork delivered data. A host probe reproduced the timeout with both a data delegate and byte streaming. Declaring the JSON MIME type allowed immediate overflow detection without Content-Length or EOF. The original streaming code remains. The activation test now cancels and awaits both subscribers and closes both SQLite handles before fixture removal.

Final tracked source diff `git -c core.filemode=false diff -- Bingee BingeeTests BingeeUITests | shasum` 9013acc3679af115ea8af14f5cd5b0d8a4d1f158. Run serially from the project root.

```sh
id=EFA51C14-905F-4339-8D43-D3E4C129B624
xcrun simctl boot "$id"  # if shut down
common=(-project Bingee.xcodeproj -scheme Bingee -destination "platform=iOS Simulator,id=$id" -derivedDataPath /tmp/m8b04 -parallel-testing-enabled NO)
for configuration in Debug Release; do
  xcodebuild "${common[@]}" -configuration "$configuration" build
done
xcodebuild "${common[@]}" -configuration Debug test \
  '-only-testing:BingeeTests/HomeM32Tests' \
  '-only-testing:BingeeTests/ArtworkM42Tests' \
  '-only-testing:BingeeTests/ReleaseCalendarM61Tests' \
  '-only-testing:BingeeTests/WidgetM73Tests' \
  '-only-testing:BingeeTests/StartupRecoveryF2Tests' \
  '-only-testing:BingeeTests/TMDBClientTests' \
  '-only-testing:BingeeTests/TMDBProviderM41Tests' \
  '-only-testing:BingeeTests/SettingsAndBackupM34Tests' \
  '-only-testing:BingeeTests/BackupConcurrencyAndLiveExportTests' \
  '-only-testing:BingeeTests/BingeeBootstrapTests/grdbTemporaryDatabaseIsolationAndContainerWiring()' \
  -only-testing:BingeeUITests/StartupRecoveryF2UITests \
  -only-testing:BingeeUITests/BingeeUITests/testM61Calendar
```

**Final verification**. Debug and Release simulator builds passed. Serial Debug result `Test-Bingee-2026.12.20_10-32-45-+0100.xcresult` passed 60/60 focused Swift tests in 10 suites (8.606 s) and 3/3 UI tests (68.911 s). Calendar Summary, All, Center and navigation passed. Persistent and transient startup failures passed. Open-body overflow test passed in 0.017 s. No SQLite handle warnings in the final run. Full-cache writes took 0.251 s with one scan. The hosted export screen observed one initial check plus four checks for four mutations. Source diff unchanged across verification. Full regression deferred until after Batch 06. A2-F06, A1-F13 hardware checks and all release gates remain open.

### Batch 05 · Accessibility and native workflows

| Work and original severity | Evidence and limits | Action and acceptance |
|---|---|---|
| Light and Midnight contrast · A3-F01 P1, A3-F03 P1 | Light instructions measured around 3.44–3.53:1 in 02empty and 07results, placeholder 1.72:1 in 01welcome. Earlier Midnight icon estimate 1.33:1 needs reproduction. | Give essential Home and Search copy sufficient contrast and the token field a persistent label. Check normal and increased contrast, cold launch and Dark → Midnight under both system appearances. Require 4.5:1 for small text and 3:1 for icons on rendered surfaces. Retain native tabs. |
| Large text · A3-F02 P1 | Italian title truncation and split Add label observed in UI01-Italian-tvSeries on both devices. DiscoverView 139–159 fixes width at 200 points. | Allow Discover titles to wrap and adapt shelf width. Prioritize next episode and action on Home. Verify long EN/IT titles at Accessibility XL and maximum size, intact Add labels, reachable Mark as watched and title-specific VoiceOver labels. Preserve default spacing. |
| Offline entry · A3-F04 P2 | 01welcome → 02empty offers no direct setup action. | Explain optional credentials and link to TMDB token help. From clean offline Home reach restore or credential entry directly. Verify cancel leaves offline use available. |
| Details and tablet layout · A3-F05 P2, A3-F06 P2 | Repeated movie state and widely separated iPad controls in 10movie, 04discover and 09watched. | Remove duplicate badges and empty backdrop space. Keep centered collection status and one accessible set of actions. Check artwork present/absent, long titles, adjacent dates and menus in Discover and Watched, split widths and full-width iPad with two-column results retained. |
| Restore preview · A3-F07 P2 | Earlier iPad preview and BackupRestoreView 590 show raw ISO time. Wrong-file selection unverified. | Show local date, time and zone with exact instant available and plain Version 3 wording. Check EN/IT across midnight, exclusions, summary, cancel and destructive confirmation. Preserve wire values. |
| Search · A3-F08 P3 | Help contradicts selected scope in 06search, SearchView 161–165. | Match help and prompt to Movies or TV in EN/IT. Failed page two retains prior results and Retry. |

#### Batch 05 evidence · 2026-12-20

HEAD 2735004 with local Batches 01–04. Entry tracked source diff `git -c core.filemode=false diff -- Bingee BingeeTests BingeeUITests | shasum` 9013acc3679af115ea8af14f5cd5b0d8a4d1f158. Intel macOS 26.7.3, Xcode 26.5 (17F42), GRDB 7.12.0, scheme Bingee including BingeeWidgets. Synthetic fixtures and sealed Android reference only. No deployment, dependency, storage or wire change.

- A3-F01/F03. Essential Home and Search text uses primary foreground. The secure field retains its accessible name and has a persistent visible label. Native tab material can be light while Midnight content is dark. [Baseline Midnight](docs/run-reports/m8-batch-05/before/Home-Midnight.png) measured #EEBB22 on #DEDEDE (1.33:1). The modern TabView now requests the current color scheme for the native tab bar in each stack. Existing brand tint and iOS 17 fallback remain.
- A3-F02. [Original Italian shelf](docs/run-reports/m8-batch-05/before/UI01-Italian-tvSeries.png) reproduced truncation and a split Add label despite passing the original hit test. Accessibility cards now use available scroll width, wrap titles and size the row for its tallest card. Default poster widths and two reserved lines remain. Home moves last watched below the action at accessibility sizes. The mark label identifies the series and episode using the spoiler policy.
- A3-F04. [Welcome](docs/run-reports/m8-batch-05/phone/Onboarding-light.png) explains offline use and links to TMDB API settings. [Offline Home](docs/run-reports/m8-batch-05/phone/Offline-Home.png) links to credentials and the existing Backup & Restore route when Continue Watching is empty.
- A3-F05/F06. Keep centered collection status and the actionable rating, favorite and viewing controls. Missing or unavailable artwork collapses the backdrop. Release dates follow titles, collection lists have a readable maximum width and grids retain their existing adaptive layout.
- A3-F07. [English reference preview](docs/run-reports/m8-batch-05/phone/Backup-Preview-light.png) and [destructive confirmation](docs/run-reports/m8-batch-05/phone/Backup-Confirmation-light.png). Format floor seconds in the user's zone and app locale, keep exact ISO in the disclosure and fall back to ISO outside the supported presentation range. No changes to exclusions, confirmation or apply.
- A3-F08. Search prompts already tracked scope. Idle instructions now match. Keep the existing page retry path.

Preflight iPhone 17 `10-45-54` passed the original Italian and appearance tests. Intermediate `10-49-41` passed 7 unit and 6/8 UI tests including English restore. Search timed out querying accessibility during concurrent iPad compilation. Stopped the separate tablet build. The appearance test caught missing production status. Restored that metadata and season and episode counts. Maximum text exposed a split last-watched label, now stacked. Reruns below are separate.

**Focused results and owner stop.** Xcode 26.5, simulator runtime 26.5. Result names below use the time portion of `Test-Bingee-2026.12.20_HH-MM-SS-+0100.xcresult`. Runs cover successive candidates. Do not combine them into a final pass.

- iPhone 17 `11-14-44` passed 11/11 Swift tests and 8/8 UI tests. Filters covered SearchM41Tests, LocalizationAndAccessibilityM35Tests, SettingsAndBackupM34Tests/previewUsesLocalDayAndZoneWithoutRoundingTheInstant(), and BingeeUITests methods testAppLaunchesAndEntersOfflineShell, testDiscoverItalianDarkLargeType, testItalianPreviewExactTimeAndCancel, testM41NativeSearchFlow, testM42Discover, testMaximumTextHomeAndDiscover, testMidnightTabs and testWatchedMovieActions. Search retry passed after the earlier timeout. [Italian title and Add](docs/run-reports/m8-batch-05/phone/UI01-Italian-tvSeries.png), [maximum Home](docs/run-reports/m8-batch-05/phone/Maximum-Home.png), [maximum Discover](docs/run-reports/m8-batch-05/phone/Maximum-Discover.png), [page two error](docs/run-reports/m8-batch-05/phone/M41-05-Search-PaginationError-Light.png).
- iPhone `11-24-30` passed testItalianSearchScope. testPolishAppearance lost the native slider after adjusting to 0.80 before reaching Details. Preserve A2-F06. `11-28-43` passed the Italian cancel and Midnight tests, including [exact UTC disclosure](docs/run-reports/m8-batch-05/phone/Preview-Italian.png). The tab hit test alone missed low contrast. Default blue reached 2.93:1 after transition and primary reached 1.32:1. After applying toolbarColorScheme, `11-33-04` passed testMidnightTabs. [Cold forced dark](docs/run-reports/m8-batch-05/phone/Cold-Midnight.png) and [Dark to Midnight](docs/run-reports/m8-batch-05/phone/Transition-Midnight.png) both measured #F5F5F5 on #363636, 11.08:1.
- iPad A16 `11-38-25` passed 8/8 UI tests with dark system appearance and Increase Contrast enabled. Same eight UI methods as `11-14-44` with testItalianSearchScope replacing testM42Discover. [Midnight transition](docs/run-reports/m8-batch-05/tablet/Transition-Midnight.png) and [cold](docs/run-reports/m8-batch-05/tablet/Cold-Midnight.png) measured 10.65:1. [Two-column Search](docs/run-reports/m8-batch-05/tablet/M41-03-Search-MovieResults-light.png), [Italian scope](docs/run-reports/m8-batch-05/tablet/Search-Italian-TV.png), [Italian Discover](docs/run-reports/m8-batch-05/tablet/UI01-Italian-tvSeries.png), [movie](docs/run-reports/m8-batch-05/tablet/Watched-Movie.png), [Watched before final narrowing](docs/run-reports/m8-batch-05/tablet/Watched.png). Sampled solid text pixels against adjacent background in sRGB using relative luminance. Light Home and Search samples reached 21:1 on iPhone, 17.67:1 and 21:1 on iPad. These samples do not certify every surface.
- Commands used the Batch 04 common arguments with `-jobs 3`, destination EFA51C14-905F-4339-8D43-D3E4C129B624, `-configuration Debug build`, `-configuration Release build`, and `-configuration Debug test` with the named `-only-testing:BingeeTests/…` and `-only-testing:BingeeUITests/BingeeUITests/…` filters. Tablet used 94A513A1-186A-461E-8421-D3126E503F89 and `test-without-building`. Captures exported via `xcrun xcresulttool export attachments` into local ignored docs/run-reports/m8-batch-05.
- Both explicit builds passed (/tmp/b5finalD and /tmp/b5finalR). The final Watched edit narrowed the whole list and filter to 512 points and added a menu placement assertion after the Debug build and during Release. Neither build is claimed for that exact diff. Final tracked source diff 9c0e9949ea929e741dea017324f28c63c5a4ff6d. Debug test compilation completed and 11/11 focused Swift tests passed in 0.884 s. Owner stopped testing during testM34SettingsBackupPreviewConfirmationAndRestore (/tmp/b5last). No completed UI result for this run. testM43RemoteDetails, testMidnightTabs and testPolishAppearance did not complete in this run.

**Remaining verification.** Keep open the final Watched layout and menu assertion, split widths, artwork success and failure and metadata after refresh, the slider failure, exhaustive language/size/appearance combinations, persisted cold launch, physical VoiceOver and the complete contrast matrix. English destructive restore passed earlier, Italian cancel passed separately. Wrong-file identification by users is unverified. No full regression, Batch 06, commit, push or release approval. All prior unresolved findings and release gates remain.

### Batch 06 · Local simplification after behavior tests

| Work and original severity | Evidence and limits | Action and acceptance |
|---|---|---|
| Screen responsibilities · A1-F18 P3, A2-F03 P2, A2-F04 P2 | MediaDetailView spans 1,930 lines. Media 1807–1915 and Episode 476–594 share 44 ten-line windows. CollectionDetailView 695–756 and Settings also mix writes and presentation. Maintenance only. | Separate cohesive movie, series and episode content while retaining screen state. Factor repeated save and feedback locally. Verify pagination, flags, error, cancellation, fences, undo and restore behavior across affected screens. |
| Ordering · A2-F05 P2 | Six comparisons in PersonalTrackingStore+Details 151/188/218 and +CollectionsAndContinueWatching 27/81/267 risk drift. | Share only the coordinate comparison. Verify older, equal and newer revisions across generations, preserving local equality and both nil transitions. |
| Legacy writing · A1-F17 P3 | AppContainer 10/47 exposes GRDBLibraryRepository writing foundation_media_items cleared by PortableStore 387. Future bypass risk. | Check consumers and retire obsolete production injection. Confirm current tracking round-trips through portable backup and historical migrations and tests still pass. |
| Unused declarations · A2-F07 P3, A2-F08 P3 | Swift scan found only declarations for EmptyStateCardView and PosterPlaceholder and no callers for observeMemberships, observeFavorites, collectionItems, observeCollectionItems, collectionsDashboardPreview or themes. | Recheck all targets and contracts. Remove only confirmed unused internal surface, preserve underlying projections and document retained APIs. Build app, widget and tests and run persistence regressions. |

#### Batch 06 evidence · 2026-12-20

HEAD 2735004 with local Batches 01–05. Entry tracked source diff `git -c core.filemode=false diff -- Bingee BingeeTests BingeeUITests | shasum` 9c0e9949ea929e741dea017324f28c63c5a4ff6d. Intel x86_64 macOS 26.7.3, Xcode 26.5 (17F42), Swift 6.3.2, GRDB 7.12.0, iPhone 17 simulator iOS 26.5 (`EFA51C14-905F-4339-8D43-D3E4C129B624`), scheme `Bingee` including `BingeeWidgets`. No dependency, schema, deployment target, localization catalog or wire changes; `ios-bootstrap-v2` verified 77/77 intact.

- **A1-F18, A2-F03, A2-F04**. Split `MediaDetailsView` presentation extensions across sibling files `MediaDetailView.swift` (958 lines, retaining all `@State`, observation, sheets, dialogs, preview and mutation helpers; dropped unused `horizontalSizeClass` and `wideLayout`), `MediaDetailTrackingSections.swift` (443 lines: movie/series tracking, next episode, completion, genres, overview) and `MediaDetailSeasonsSections.swift` (441 lines: seasons, pagination, episode rows). Factored repeated mutation/undo and sheet-save/feedback paths locally via `runMutation` / `runSheetSave` in `MediaDetailView.swift`, `runMutation` in `EpisodeDetailsView.swift` (586 lines), `performMutation` / `runSheetSave` in `CollectionDetailView.swift` (749 lines) and `PreferenceWrites.binding` in `SettingsView.swift` (852 lines). No new abstractions or protocols introduced; all fences, cancellation, undo, pagination, flags, accessibility identifiers and restore resets preserved.
- **A2-F05**. Added shared `PersonalTrackingStore.isCoordinateAtLeast(_:_:)` and `PersonalTrackingStore.shouldEmit(_:after:coordinates:)` in `PersonalTrackingStore.swift`, reused by `FencedValue.precedes(_:)` and all observation filters in `PersonalTrackingStore+Details.swift`, `+CollectionsAndContinueWatching.swift`, `+Home.swift`, `+History.swift` and `+Viewing.swift`. Added `DetailsAndCollectionsM33Tests/sharedCoordinateOrderingHandlesRevisionsGenerationsEqualityAndNilTransitions()` covering older/equal/newer revisions across generations, local equality and both `nil -> some` and `some -> nil` transitions including live observation.
- **A1-F17**. Confirmed zero production callers of `AppContainer.libraryRepository` across all targets and removed it from `AppContainer.swift`. Preserved `v0_foundation_bootstrap`, `GRDBLibraryRepository.migrateFoundationRows`, `PortableStore` `foundation_media_items` cleanup and historical migration tests. Updated `BingeeBootstrapTests/grdbTemporaryDatabaseIsolationAndContainerWiring()` to verify `AppContainer.tracking` → `BackupExportService` → `BackupRestoreService` round-trip with zero rows written to `foundation_media_items`.
- **A2-F07, A2-F08**. Rechecked `Bingee`, `BingeeWidgets`, `BingeeTests`, `BingeeUITests`, `SharedUI` and `SharedWidgets` and removed only confirmed zero-caller internal declarations: `Bingee/Core/Components/EmptyStateCardView.swift`, `PosterPlaceholder` (`FoundationStyle.swift`), `observeMemberships` and `observeFavorites` (`PersonalTrackingStore.swift`), `collectionItems`, `observeCollectionItems` and `collectionsDashboardPreview` (`PersonalTrackingStore+CollectionsAndContinueWatching.swift`) and `AppDatabase.themes()` (`AppDatabase.swift`). Retained active underlying projections and APIs: `memberships(kind:)`, `favorites(kind:)`, `observeMembership(for:)`, `observeFavorite(for:)`, `observeMemberReferences()`, `collectionsSnapshot(asOf:)`, `observeCollections(asOf:)`, `observeCollectionsDashboardPreview(limit:asOf:)`, `observeCollectionScreen(asOf:)`, `CollectionsSnapshot.items(in:filter:)`, `CollectionsSnapshot.dashboardPreview(limit:)`, `observePortablePreferences()` and `observePreferenceEdits()`.

Final tracked source diff `git -c core.filemode=false diff -- Bingee BingeeTests BingeeUITests | shasum` 50cf7157abe6e084d7d1027143deceda49bfc48c; new sibling files `MediaDetailTrackingSections.swift` (`46cb6517812d2ef480a34e9824e61ed5e78bf026`) and `MediaDetailSeasonsSections.swift` (`6d82c91c1b1a5d7ee33cf3869d8cfeb5c4e2c51b`).

```sh
id=EFA51C14-905F-4339-8D43-D3E4C129B624
common=(-project Bingee.xcodeproj -scheme Bingee -destination "platform=iOS Simulator,id=$id" -derivedDataPath /tmp/m8b06 -parallel-testing-enabled NO -jobs 3)
for configuration in Debug Release; do
  xcodebuild "${common[@]}" -configuration "$configuration" build
done
xcodebuild "${common[@]}" -configuration Debug -resultBundlePath /tmp/m8b06/focused.xcresult \
  -only-testing:BingeeTests/BingeeBootstrapTests \
  -only-testing:BingeeTests/DetailsAndCollectionsM33Tests \
  -only-testing:BingeeTests/PersistenceTests \
  -only-testing:BingeeTests/PersistenceTransactionTests \
  -only-testing:BingeeTests/ReleaseEventIndexR3Tests \
  -only-testing:BingeeTests/PersonalTrackingM21Tests \
  -only-testing:BingeeTests/PersonalTrackingM22Tests \
  -only-testing:BingeeTests/CollectionsAndContinueWatchingM23Tests \
  -only-testing:BingeeTests/HomeM32Tests \
  -only-testing:BingeeTests/HistoryM51Tests \
  -only-testing:BingeeTests/ViewingM52Tests \
  -only-testing:BingeeTests/SettingsAndBackupM34Tests \
  -only-testing:BingeeTests/LocalizationAndAccessibilityM35Tests \
  -only-testing:BingeeTests/WidgetM73Tests \
  -only-testing:BingeeTests/PackagingM8Tests \
  -only-testing:BingeeUITests/BingeeUITests/testM33DetailsSeasonsEpisodesAndYourBingee \
  -only-testing:BingeeUITests/BingeeUITests/testM33SpoilersAndLargeDynamicType \
  -only-testing:BingeeUITests/BingeeUITests/testM63NotificationSettings \
  test
```

**Verification.** Clean Debug and Release simulator builds passed for `Bingee` and `BingeeWidgets` (0 warnings, 0 errors). Serial Debug focused run (`/tmp/m8b06/focused.xcresult`) passed 99/99 Swift tests across 15 suites (28.151 s) and 3/3 UI tests (644.457 s: `testM33DetailsSeasonsEpisodesAndYourBingee`, `testM33SpoilersAndLargeDynamicType`, `testM63NotificationSettings`), with 0 SQLite teardown diagnostics. Full regression suite, iPad rerun, Batch 05 remaining checks, A2-F06, A1-F13 hardware checks, D-05 signing/privacy report and all release gates remain open. M8 remains NO-GO.

A1 signed Debug reference for hardware profiling · 100k episodes / near-50 MiB fixtures took 5.59 / 2.40 s for restore transactions and 4.36 / 12.34 s for export. The 457 MiB peak RSS covers the entire suite. Measure individual operations in Release on hardware before judging headroom.

## Intel regression · 2026-12-20

[Candidate hashes, commands, failed runs, evidence and limits](M8_INTEL_REGRESSION.md). Clean Debug and Release passed. Fixed empty token prompt extraction and replaced the slider test’s corrective gesture with one direct drag per detent. Final signed serial iPhone 17 run passed 300/300 Swift and 43/43 UI tests. iPad A16 passed 13/13 focused UI tests and 2/2 separate cold-launch and window probes. Both catalog syncs and bootstrap 77/77 passed. Earlier M63 cold tap deadline failure remains unexplained. M8 remains NO-GO.

## Release gates

Each box remains open until linked evidence records revision, command or procedure, target, environment, result and unresolved exceptions. Use synthetic data. Report focused reruns separately.

- [ ] **Audit and regression** — signed Debug failed on the audited snapshot. Verify fixes independently and record owner dispositions for residual risks. Require a clean full regression run covering the catalog and Statistics rows.
- [ ] **D-01.5 and compatibility** — ARM64 macOS, Xcode 27.2, Swift 6.4.2 and iOS 27.2. Run actual 17, 18 and current iPhone/iPad runtimes. Measure hardware memory and hitches under large restore, scrolling and artwork loads.
- [ ] **SYS-03, SYS-04, UX-05** — recover authoritative checklists. Record hardware VoiceOver, Dynamic Type, Reduce Motion, contrast, EN/IT, appearances, touch, rotation and multitasking results.
- [ ] **M16-F07, R-14** — obtain owner busy-policy and Release fault/enqueue seam disposition. Execute the [M7 runtime matrix](docs/run-reports/M7-report.md) for contention, suspension, concurrent reads, process death, restore/rollback, ownership, file protection and extension lifecycle.
- [ ] **M7.06–M7.08, M6.A3** — verify signed App Group, clean widget gallery install, small/medium/tinted widgets, offline rollover and reloads. Exercise real shortcuts, widget and notification cold/warm routes, competing scenes, restore overlap, permissions, background execution and delivery.
- [ ] **D-04.4, CONF-A…H** — reconcile [foundation dispositions](docs/run-reports/M1_AUDIT_DISPOSITIONS.md) and [conformance paths](ios-bootstrap-v2/audit/CONFORMANCE.md). Record pinned Room 9 reference and remediated Room 10 paired iOS/Android JSON runs including G operations and H projections. D-06 keeps F-34 Android-only and excludes V-13. F-41 remains outside scope.
- [ ] **D-05 and approval** — resolve license, branding, attribution, release channel and provisioning with owner. Verify the app privacy manifest and Organizer report in the signed archive, privacy declarations, notices and resources. Record outstanding milestone approvals and separate M8.01 authorization before execution. No release authorization implied.
