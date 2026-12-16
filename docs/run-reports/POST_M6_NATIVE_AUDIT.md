# Post-M6 native audit remediation · 2026-12-16

Working tree based on `8ecd920` with pre-existing changes. Local Intel x86_64, macOS 26.7.3, Xcode 26.5, GRDB 7.12.0, iOS/iPadOS 26.5 simulators. No release authorization or independent M8 assessment.

| Finding | Implementation and evidence |
| --- | --- |
| F1 | Removed extension embedding in both configurations. The widget remains a separate build target. Release simulator app inspection found no embedded appex. Keep shared storage and actionable timelines deferred to D-05/M7. |
| F2 | Coalesced startup, visible progress and safe retry. Registered background handling synchronously and attached the coordinator after startup. Three factory tests passed on iPhone, 13 background tests on iPad. |
| F3 | Native labels use a shared 44 pt minimum on both axes. iPhone rotation test measured the Watching link and checked reachability in both landscapes. Remaining controls still need individual edge-tap checks. |
| F4 | App and UI tests compile the same restore and rating identifiers. M35 checks the synthetic Android export for TMDB 1399 movie rating 10 and series rating 7. M34 and M35 passed on both devices. |
| F5 | Generated Release plist includes portrait and both landscapes on iPhone and all four iPad orientations. |
| F6 | Home uses pages of 20 per period. Expanded seasons reveal 30 more episodes at a time, retaining earlier rows. M33 AccessibilityXL spoiler regression passed on both devices. Large-library memory and hitch measurements remain open. |
| F7 | Pull-to-refresh awaits the coordinator used by toolbar requests. M43 remote Details passed on iPhone. Gesture duration under delayed responses remains unmeasured. |
| F8 | Onboarding reuses BackupRestoreView. Cancel, reopen and restore passed on both devices with the synthetic Android v3 reference. Invalid rating import stayed on onboarding on iPhone. |
| F9 | Reworded Details and Settings in English and Italian. JSON inspection found both languages on all 598 catalog keys. |

## Reproduction

Run from the project root. Use one simulator at a time.

```sh
xcodebuild -project Bingee.xcodeproj -scheme Bingee -destination 'platform=iOS Simulator,name=iPhone 17' -configuration Release build
xcodebuild -project Bingee.xcodeproj -scheme Bingee -destination 'platform=iOS Simulator,name=iPhone 17' build-for-testing
```

For each device use the same project and scheme with `-destination 'platform=iOS Simulator,name=<device>' test-without-building -parallel-testing-enabled NO` and one `-only-testing:<selector>` per test below. Common selectors use the prefix `BingeeUITests/BingeeUITests/`.

- Both devices ran `testAuditOnboardingRestore`, `testM34SettingsBackupPreviewConfirmationAndRestore` and `testM35EndToEndOfflineBackupJourney`.
- iPhone 17 also ran `BingeeUITests/StartupRecoveryF2UITests` (two tests). **5/5 passed** in Test-Bingee-2026.12.16_07-07-03--0800.xcresult.
- iPad (A16) also ran `testM33SpoilersAndLargeDynamicType`. **4/4 passed** in Test-Bingee-2026.12.16_06-46-38--0800.xcresult.

Earlier focused runs used `test` with the same selection syntax for `BingeeTests/StartupRecoveryF2Tests`, `BingeeTests/BackgroundRefreshM62Tests`, `BingeeUITests/OnboardingRestoreF8UITests`, and the rotation, M33 and M43 UI cases. The final reruns cover the earlier failures. These included an early Settings lookup, a preview query before scrolling, UI snapshot timeouts and a lost result sheet when restore reset Settings navigation. Settings now delivers the result immediately, while onboarding waits for the preview dismissal. Debug compilation also caught a missing return and explicit capture requirements, both fixed. Project plist lint and git diff whitespace checks passed.

## Remaining acceptance

Keep the supplied 15/20 as the historical baseline. A comparable new score requires a full native audit. Pending checks include clean-install widget gallery, physical VoiceOver and Reduce Motion, external keyboard, iPad multitasking, older OS versions, full theme and sizing matrix, onboarding v1/v2 and failure injection through rollback, and performance profiling. No physical device, distribution archive or full test suite was exercised.
