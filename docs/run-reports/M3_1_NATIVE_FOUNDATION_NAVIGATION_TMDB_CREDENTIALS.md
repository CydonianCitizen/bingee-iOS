# M3.1 · Native foundation, navigation and TMDB credentials

Work began on 2026-12-14 from `328a865c66fc60e612f17e5eaee7b1633c997606` plus the existing uncommitted M1/M2 work. This is a provisional overlap. M2.10 and M2.A3 remain open for corrected native Room 9 replay, new CONF-A–D legs and cross-platform comparison. The 29 checkpoints and nine semantic comparisons remain Swift-side evidence. All existing M1 verification gates and D-04.4 release requirements still apply. No Android changes, backup profile changes, ARM64 verification, D-05 approvals or M3.05 work are included.

## Implementation

- **M3.01** uses `Core/Components/FoundationStyle.swift` and the existing `EmptyStateCardView`. Dynamic foreground accents use #7A5B00 and #FFCC33 on #F7F7FA and #141824. Controls use system fonts and symbols, scalable poster placeholders and shared progress/error presentation. Onboarding uses a byte copy of the bootstrap mark as an in-app reference. No bundled custom fonts or distribution icon decisions.
- **M3.02** uses standard SwiftUI tabs, stacks, forms, toolbars, secure text entry and confirmation dialogs. The SDK and OS render native glass on supported systems. The same APIs target iOS 17 and 18. No custom animation, glass imitation or fixed body text sizes. The onboarding column scrolls and caps its width on iPad. Navigation adapts through TabView. There is no master/detail selection in this increment. The app observes the existing portable theme through AppDatabase.themes() and follows system appearance by default.
- **M3.03** adds PersonalTrackingStore to AppContainer alongside the existing repositories. HomeView observes its real Continue Watching snapshot. Its essentialDetails and reconcileMetadata interfaces remain available without new fetches. SearchView and YourBingeeView label unfinished features. RootTabView owns ShellNavigation with three independent typed paths. AppDatabase.restoreGenerations() observes committed coordination state. A changed even generation clears paths and selection, including conservative invalidation following restore cleanup. BingeeApp and ProjectionLifecycle notify refreshProjections() on activation, significant time changes, timezone changes and calendar-day rollover. This uses system civil-day notifications without a fixed 24-hour timer.
- **M3.04** shares CredentialEditor between OnboardingView and SettingsView. Skip and successful setup finish onboarding through the existing device-local AppSettingsStore. The settings route is Your bingee → Settings. Input is a privacy-sensitive SecureField with native paste. Stored values never populate the field. Configured indicates presence only. Successful remote checks show a separate verification message. Errors use English and Italian catalog copy without provider text. Removal requires confirmation.
- **M4.01** extends Data/TMDB/TMDBClient.swift. Production uses an ephemeral URLSession without URL cache, cookies or credential storage, a 15-second request timeout and 30-second resource timeout. The injected base must stay on the approved HTTPS host. Redirects are declined. No application retries. BingeeError maps 400/422 and invalid bodies to invalid response, 401/403 to rejection, 404 to missing data, 429 to throttling, 5xx to service failure, other statuses to unknown and transport failure to connectivity. Cancellation propagates separately.
- **M4.02** sends GET https://api.themoviedb.org/3/authentication with a Bearer header after trimming and checking the three token segments. Only a 2xx response with boolean success true authorizes a save. DefaultCredentialRepository shares a locked generation across session copies. Candidate admission and revalidation replace the ticket. Removal invalidates it before deletion. Network I/O runs outside the lock. The commit checks cancellation and ticket ownership inside the lock. Revalidation never writes. KeychainTokenStore uses a non-synchronizing device-only item and updates in place. Failed replacements retain the previous item. No personal token or live account was used in automation.

## Owner simulator check

1. Run the Bingee scheme normally on a personal simulator without UI-test launch arguments. Avoid screen recording, screenshots, HTTP tracing and sharing the pasteboard during this check.
2. In your TMDB account API settings, privately copy the **API Read Access Token**. The legacy API key is a different value. Paste only the token into the secure field and choose **Validate and save**. The app should enter Home after success.
3. Open **Your bingee → Settings**. Check configured status and choose **Revalidate saved token**. Quit and relaunch normally. Onboarding should stay completed and the saved value should remain hidden.
4. With connectivity disabled, try revalidation and confirm the local tabs remain available. Restore connectivity. Try a malformed replacement, then revalidate the original. Confirm removal only if you intend to delete the simulator credential. Check offline status after relaunch.
5. On a fresh installation, choose **Continue Offline** and relaunch. Add the token later from Settings. For Italian, set the app language to Italian in the scheme. Clear any clipboard copy afterward.

## Verification on 2026-12-14

The working tree already included provisional M3.1 sources, tests and this report at inspection. This pass also bound each editor task to its original operation, kept offline continuation available after cancellation, enlarged secondary control frames and added request, origin and offline replacement regressions. The onboarding mark matched the immutable raster byte for byte. No changes were made to the bootstrap tree.

The available machine runs macOS 27.2.1 (26B131), Apple silicon, Xcode 27.2 (27B52), iOS Simulator SDK 27.2. The build used the pinned GRDB 7.12.0 revision 92a554cd0d5e8d67cb18993c6054e73fe42c066c. These are cross-builds for Intel, not physical Intel Mac runs.

```sh
arch -x86_64 xcrun simctl list runtimes -j
arch -x86_64 xcodebuild -scheme Bingee -derivedDataPath /private/tmp/M31DD -showdestinations
# Common arguments used for the builds below
build_m31() {
  arch -x86_64 xcodebuild -scheme Bingee -derivedDataPath /private/tmp/M31DD \
    -disableAutomaticPackageResolution -destination 'generic/platform=iOS Simulator' \
    ARCHS=x86_64 ONLY_ACTIVE_ARCH=NO EXCLUDED_ARCHS=arm64 "$@"
}
build_m31 -configuration Debug clean build-for-testing
build_m31 -configuration Release clean build
build_m31 -configuration Release ENABLE_TESTABILITY=YES build-for-testing
```

Clean Debug build-for-testing and clean production Release build passed, including Bingee and BingeeWidgets. An initial Release build-for-testing failed because the app was compiled without testability. The retry passed with ENABLE_TESTABILITY=YES and confirmed -O for the app and unit tests. Both test configurations compiled the UI and unit bundles. The override applies only to the test build. AppIntents metadata extraction was skipped for targets without that framework.

### Simulator coverage and screenshots

Both installed iOS 27.2 runtimes advertise only arm64. Xcode rejected the x86_64 iPhone 17 destination. The iPad destinations also list only arm64. No iOS 17, 18 or 26 runtime was available. No ARM64 tests were run. Focused iOS Debug and Release, real simulator Keychain, persistence regressions, complete serial Debug and iPhone/iPad UI execution remain pending. The previous M2 results are historical evidence only. No live TMDB credential was used.

No simulator screenshots were captured. BingeeUITests/BingeeUITests.swift requests retained attachments Onboarding-light, Settings-dark, Shell-dark and Shell-light-it with isolated defaults and empty credential fields. On compatible hardware run BingeeUITests on both device families and inspect these attachments alongside Dynamic Type, VoiceOver, Reduce Motion, keyboard dismissal, tab restoration and native system appearance. Never capture the owner credential check.

### Translated macOS checks

Six of six passed at each of `-Onone` and `-O` using Swift Testing 2403 with x86_64 macOS executables. Coverage included isolated first launch and defaults reload, token syntax, the GET request and response mapping, connectivity and cancellation, untrusted origin rejection and R5 overlapping callback isolation. This checks defaults by reconstructing AppSettingsStore. It does not simulate a full app relaunch.

SwiftPM's host test helpers could not load Intel bundles. A temporary runner in /private/tmp/M31Host used Testing.__swiftPMEntryPoint directly. It compiled the unmodified TMDBClient, KeychainTokenStore, CredentialRepository, BingeeError and AppSettingsStore sources together, removing the same-module test import and collecting the two local test methods from BingeeTests and FoundationM31Tests. Only injected URLProtocol and isolated defaults tests were selected. No host Keychain tests were selected.

```sh
cd /private/tmp/M31Host
f=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Frameworks
for c in Onone O; do
  swiftc -swift-version 6 -plugin-path /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing \
    -target x86_64-apple-macosx14.0 -module-cache-path /private/tmp/M31Modules -parse-as-library Runner.swift \
    -F "$f" -Xlinker -rpath -Xlinker "$f" -"$c" AppSettingsStore.swift Sources/Bingee/*.swift Cases.swift -o "run$c"
  ./run"$c" --filter 'LocalTests/|TMDBClientTests/(validateReadAccessToken|rejectsUntrustedOrigins|overlappingSessions)'
done
```

## Branding and development app icon correction

The owner-approved `bingee-icon.svg` (repository root `bingee-icon.svg`, byte-identical to `ios-bootstrap-v2/branding/bingee-icon.svg`, SHA-256 `8c621579bb609a742738a22b67f63248551650cba763c1b067e2e54009d6e934`) is the latest and authoritative Bingee logo for development builds. It supersedes all previous branding assets, including `bingee_logo_mark.png` and `bingee_logo_approved_source.png`. This is an approved development branding correction recorded in [OWNER_DECISIONS.md](../adr/OWNER_DECISIONS.md), not a final distribution or licensing decision under D-05.

- **In-app branding:** Imported the exact unmodified `bingee-icon.svg` into `Bingee/Resources/Assets.xcassets/BingeeLogo.imageset/bingee-icon.svg` with `preserves-vector-representation = true` and `template-rendering-intent = original`. Removed obsolete `BingeeLogo.imageset/BingeeLogo.png` and removed the entire obsolete `BingeeMark.imageset/` (`bingee_logo_mark.png`). Updated `OnboardingView.swift` to render `Image("BingeeLogo")` without an extraneous rounded-rectangle clip so the exact SVG squircle, diagonal `#FFCC33 → #DBC6AB → #C2C7D9` gradient, and both fast-forward luminance-mask cutouts remain intact. Settings (`SettingsView.swift`) and the shell (`HomeView`, `SearchView`, `YourBingeeView`) contain no obsolete logo references.
- **Native app icon:** Generated the required 1024 × 1024 opaque sRGB PNG (`Bingee/Resources/Assets.xcassets/AppIcon.appiconset/BingeeAppIcon.png`, `hasAlpha: no`, SHA-256 `2d56c9736f31b5835a631ef5c213d1d80f0d57e46bd89abc28cffe218b821f89`) directly from `bingee-icon.svg`, extending the `#141824` background to the square canvas edges so iOS applies its own icon mask while preserving exact foreground geometry, proportions, sRGB linear gradient, and luminance-mask cutouts. Configured `AppIcon.appiconset/Contents.json` and confirmed `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` in Debug and Release on the `Bingee` target. Both the immutable `ios-bootstrap-v2/` tree and root `bingee-icon.svg` remain untouched.

### Native ARM64 simulator verification (2026-12-14)

Verification used base `328a865c66fc60e612f17e5eaee7b1633c997606` plus the existing working tree on Apple Silicon (`arm64`), Xcode 27.2 (`27B52`), iPhone 18 Pro simulator (`41A3A2D2-64A3-4B7C-BA6F-73DDC11E9D88`, iOS 27.2).

- Debug `build-for-testing` and Release `build` succeeded for `arm64` simulator.
- The compiled `Bingee.app` reported `CFBundleIconName = AppIcon`, contained generated iPhone (`AppIcon60x60@2x.png`) and iPad (`AppIcon76x76@2x~ipad.png`) icon files, and compiled `Assets.car` with opaque 1024 × 1024 `AppIcon` (`BingeeAppIcon.png`) and vector `BingeeLogo` (`bingee-icon.svg`, preserved vector representation), with zero obsolete `BingeeMark` entries.
- `FoundationM31Tests` passed 4/4 on iPhone 18 Pro, including `authoritativeBrandingAssets()` verifying `BingeeLogo` loads, `BingeeMark` is absent, and `CFBundleIconName == "AppIcon"`.
- `BingeeUITests` (`testAppLaunchesAndEntersOfflineShell` and `testBasicNavigationAcrossTabsAndSettings`) passed 2/2 on iPhone 18 Pro.
- Verified screenshots:
  - [Home Screen icon on iPhone 18 Pro](M3_1-branding-evidence/Home-Screen-iPhone-18-Pro.png)
  - [Onboarding (Light) on iPhone 18 Pro](M3_1-branding-evidence/Onboarding-iPhone-18-Pro.png)
  - [Onboarding (Dark) on iPhone 18 Pro](M3_1-branding-evidence/Onboarding-Dark-iPhone-18-Pro.png)
  - [Settings / Credential Management (Dark) on iPhone 18 Pro](M3_1-branding-evidence/Settings-Dark-iPhone-18-Pro.png)

```sh
sim=41A3A2D2-64A3-4B7C-BA6F-73DDC11E9D88
xcodebuild -scheme Bingee -configuration Debug -derivedDataPath /private/tmp/Bingee32 \
  -destination "platform=iOS Simulator,id=$sim" -parallel-testing-enabled NO \
  -disableAutomaticPackageResolution build-for-testing -jobs 4
xcrun simctl install "$sim" /private/tmp/Bingee32/Build/Products/Debug-iphonesimulator/Bingee.app
xcodebuild -scheme Bingee -derivedDataPath /private/tmp/Bingee32 \
  -destination "platform=iOS Simulator,id=$sim" -parallel-testing-enabled NO \
  -disableAutomaticPackageResolution test-without-building \
  -only-testing:BingeeUITests/BingeeUITests/testAppLaunchesAndEntersOfflineShell \
  -only-testing:BingeeUITests/BingeeUITests/testBasicNavigationAcrossTabsAndSettings \
  -resultBundlePath /private/tmp/brand_svg_ui.xcresult
xcodebuild -scheme Bingee -configuration Debug -derivedDataPath /private/tmp/Bingee32 \
  -destination "platform=iOS Simulator,id=$sim" -parallel-testing-enabled NO \
  -disableAutomaticPackageResolution test -only-testing:BingeeTests/FoundationM31Tests -jobs 4
xcodebuild -scheme Bingee -configuration Release -derivedDataPath /private/tmp/Bingee32 \
  -destination "platform=iOS Simulator,id=$sim" -disableAutomaticPackageResolution build -jobs 4
```
