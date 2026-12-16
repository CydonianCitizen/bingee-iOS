# M4.2 · Discover and bounded artwork

15 December 2026 · Local working tree based on `8ecd9204e04816bfc617df06816c7bfa818ee6a8`, including uncommitted M3.5 and M4.1 work. Scope is M4.05 and M4.09. No live credentials, Android changes, bootstrap edits, wire changes or new dependencies.

## Home and Discover

- `PersonalTrackingStore+Home.swift` projects the language already read with Home preferences and restore generation. `RootTabView.swift` supplies the existing TMDB client and credential repository. `HomeView.swift` keeps Continue Watching and releases first.
- `TMDBSearchService.discover` reads a revision-qualified credential snapshot, uses the M4.1 mapped movie or TV endpoint and returns the first 20 qualified, deduplicated results in provider order. Both GETs use page 1, popularity.desc, include_adult=false and en-US or it-IT. Vote floors are 10 for film and 5 for TV.
- `DiscoverView.swift` starts two structured child tasks. Each publishes independently. A successful empty shelf shows an empty state. A failed shelf shows the localized typed Search error and a retry button. Both errors remain available on total failure. Missing credentials hide remote sections. Changing language, credential revision or restore generation replaces the SwiftUI task identity. Cancelled or stale completions cannot update the replacement view.
- `SearchController.swift` supplies credential and membership observation plus the existing personal mutation path. Browsing issues no metadata writes. Typed Home and Search destinations carry basic metadata and an optional ephemeral backdrop for `MediaDetailView.swift`. The current local Details projection supplies no rich backdrop. Remote detail refresh is deferred.
- Native SwiftUI scrolling, navigation, buttons, progress and unavailable views retain system behavior. See Apple's [Liquid Glass adoption guidance](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass), [custom views guidance](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) and [materials guidance](https://developer.apple.com/design/human-interface-guidelines/materials). English and Italian labels are in `Localizable.xcstrings`.

## Artwork policy and lifetime

`Bingee/Data/TMDB/ArtworkService.swift` contains the following interfaces.

- `ArtworkRequest` validates the stored literal with BACKUP-002 before using the existing TMDB builder to derive a presentation URL. Only https://image.tmdb.org/t/p/ is accepted. List, detail, backdrop and still widths are w342, w500, w780 and w300 respectively. The portable value is never rewritten.
- `ArtworkTransport` uses its own ephemeral URLSession without URL cache, cookies or credential storage. No bearer header or personal fields are supplied. All redirects are refused before following, including same-origin redirects, per ARCHITECTURE.md. Only a 200 response at the requested URL is accepted. The resource timeout is 30 seconds. Both declared and streamed bytes are limited to 4 MiB.
- `ArtworkService.shared` is an actor outside the main actor. It admits four active jobs, queues in arrival order, and caps outstanding URLs and consumers per URL at 128 each. Overflow keeps the placeholder. Equal URLs share work sized for the largest concurrent request. Cancellation releases each waiter separately and cancels the worker on final departure. A cancelled worker retains its concurrency slot until it exits.
- ImageIO inspects a single JPEG, PNG or WebP frame with source caching disabled. Dimensions must be positive, at most 8192 per side and at most 8 million pixels. Transformed thumbnails use the rendered long edge times display scale rounded up in 64-pixel steps, capped at 1024 and source size. Decoding is eager on the service actor.
- Decoded memory uses LRU eviction at 24 MiB of row stride times height or 256 entries. The technical disk directory is Caches/TMDBArtwork. SHA-256 filenames identify encoded URL variants. Oldest publication dates are evicted before atomic writes to stay within 96 MiB of payload or 1024 entries. These budgets exclude filesystem overhead and images retained by visible views. Disk errors leave decoded images usable. Missing or undecodable files are fetched again when possible. There is no freshness guarantee for a CDN URL whose contents change in place.
- Public artwork survives credential removal and restore. Cache files are outside portable snapshots. OS purges are safe. `FoundationStyle.swift` binds image state to request identity and checks task cancellation. The shared poster covers Home, Continue Watching, Search, Discover, Details, Your Bingee and both collection modes. `DetailsSheets.swift` and season rows gate episode stills before acquisition. Decorative artwork is hidden from VoiceOver. Existing controls, text and 2:3 or 16:9 layout remain usable on failure.

## Manual live verification for the owner

1. Launch the normal app without fixture arguments using the locally configured token. Keep the token and request headers out of screenshots and logs.
2. Open Home. Confirm both shelves below local sections, up to 20 items each, no next page. Open a movie and a series. Return and add one item, check Your Bingee and Search, then remove it. Verify unrelated recommendations were never added.
3. Switch English and Italian during loading. Check that the selected language wins. Change credentials in Privacy & Credentials and check that stale results disappear. In airplane mode retry a failed shelf and continue using local actions.
4. Warm a list and Details poster, quit, disable networking and relaunch. Check the same variants, an uncached item, and spoiler protection on an unwatched episode. Remove the credential only if it can be reconfigured locally. Confirm that local entries and cached posters remain.
5. On an isolated test library, restore a synthetic backup after reviewing the replace warning. Verify navigation resets, new preferences apply and matching public artwork can be reused. No owner live-token run was performed here.

## Local verification

Intel x86_64, macOS 26.7.3 (25G342), Xcode 26.5 (17F42), Swift 6.3.2, iOS 26.5 simulators, Swift 6 strict concurrency, deployment target 17.0, GRDB 7.12.0. Debug and Release simulator builds succeeded with BingeeWidgets embedded. No device, older OS, postponed platform, widget artwork or end-to-end backup verification was attempted.

The commands below reproduce the final selections from the repository root with a populated local package checkout. The first unit run used the iPad destination. The five UI cases ran on iPhone. The Discover case ran separately on each device after the concurrent loader and Home preference projection changes.

```zsh
base=(-scheme Bingee -derivedDataPath /private/tmp/BingeeM41DD -disableAutomaticPackageResolution)
phone=(-destination 'platform=iOS Simulator,name=iPhone 17')
pad=(-destination 'platform=iOS Simulator,name=iPad (A16)')
xcodebuild "${base[@]}" "${phone[@]}" -configuration Debug build
xcodebuild "${base[@]}" "${phone[@]}" -configuration Release build
units=()
for suite in ArtworkM42Tests TMDBProviderM41Tests SearchM41Tests TMDBClientTests LocalizationAndAccessibilityM35Tests HomeM32Tests DetailsAndCollectionsM33Tests CollectionsAndContinueWatchingM23Tests
do
  units+=("-only-testing:BingeeTests/$suite")
done
xcodebuild "${base[@]}" "${pad[@]}" test -parallel-testing-enabled NO "${units[@]}"
ui=()
for caseName in testM42Discover testM33DetailsSeasonsEpisodesAndYourBingee testM41NativeSearchFlow testM33SpoilersAndLargeDynamicType testHomeOffline
do
  ui+=("-only-testing:BingeeUITests/BingeeUITests/$caseName")
done
xcodebuild "${base[@]}" "${phone[@]}" test -parallel-testing-enabled NO "${ui[@]}"
one=(-parallel-testing-enabled NO -only-testing:BingeeUITests/BingeeUITests/testM42Discover)
xcodebuild "${base[@]}" "${phone[@]}" test "${one[@]}" -resultBundlePath /private/tmp/full42.xcresult
xcodebuild "${base[@]}" "${pad[@]}" test-without-building "${one[@]}" -resultBundlePath /private/tmp/padfull42.xcresult
xcrun xcresulttool export attachments --path /private/tmp/full42.xcresult --output-path /private/tmp/full42out
git diff --check
```

- **52/52** Swift Testing cases in eight suites on iPad. Artwork 6, TMDB provider 7, Search 6, client 8, localization/accessibility 4, Home 5, Details and collections 7, collections and Continue Watching 9. The Discover tests use URLProtocol for exact parameters, ordering, limits, missing token and mid-request credential removal. An injected asynchronous loader covers overlap, independent failures, retry and late completion after cancellation. M4.1 exercises the shared observer on language and credential changes. Discover language changes rely on SwiftUI task identity and are also on the manual checklist.
- The image tests use an injected fetch closure, isolated temporary directories and deterministic PNG prints. They cover request headers and redirect delegate decisions, spoiler gating, downsampling, byte and dimension rejection, cache limits, disk purge and corruption, cancellation, coalescing, concurrency and offline reads. They do not simulate a live CDN redirect chain or measure device memory. The DEBUG UI test process uses synthetic image bytes and no disk cache. Offline persistence is exercised separately by the service tests.
- **5/5 iPhone** UI cases passed in the first run. The offline Home, Search, local Details and collection screenshots below came from that run. **1/1 iPad** Discover passed after retry. An earlier build collided on the DerivedData lock, an overlapping iPad runner exited during bootstrap and Xcode failed to save the first successful unit bundle. Separate runs resolved these issues, with the 52/52 repeat saved to `/private/tmp/unit42c.xcresult`. An iPhone rerun timed out waiting for the movie before scrolling. The focused UI test now waits for both qualified results and scrolls to the TV shelf. Xcode also emitted AppIntents extraction notices and a pre-existing redundant test macro warning in M3.5.
- Final Discover reruns passed on iPhone 17 (82.808 s) and iPad A16 (48.276 s). The two Home captures with credentials, both Discover captures and both previews were exported from these final bundles. Both screenshots show independent movie and TV entries for the same numeric TMDB ID. All 13 screenshot links resolve locally.
- No separate SYS-01 entry was located by identifier in the checked-in specifications. The implementation uses the repository architecture and the explicit resource, privacy and offline constraints in this task. No M4.06 work or general audit was performed.

## Synthetic screenshot evidence

The DEBUG-only `HomeFixture.swift` rows and `SearchUITestFixture.swift` provider responses use synthetic artwork rendered locally from filenames. Search intentionally exercises the failed second page while keeping the first page visible.

| Surface | Native captures |
| --- | --- |
| Home | [Offline](M4_2-evidence/iPhone-Home-light.png) · [iPhone](M4_2-evidence/iPhone-M42-Home.png) · [iPad](M4_2-evidence/iPad-M42-Home.png) |
| Discover | [iPhone](M4_2-evidence/iPhone-M42-Discover.png) · [iPad](M4_2-evidence/iPad-M42-Discover.png) |
| Search and basic Details | [Search](M4_2-evidence/iPhone-M41-03-Search-MovieResults-light.png) · [iPhone preview](M4_2-evidence/iPhone-M42-Preview.png) · [iPad preview](M4_2-evidence/iPad-M42-Preview.png) |
| Local Details | [Movie](M4_2-evidence/iPhone-MovieDetails-light.png) · [Series](M4_2-evidence/iPhone-M42-Series-light.png) · [Expanded season](M4_2-evidence/iPhone-SeriesDetails-Expanded-light.png) · [Episode](M4_2-evidence/iPhone-EpisodeDetails-light.png) |
| Collection | [Watched grid in Dark Mode](M4_2-evidence/iPhone-Collection-Grid-dark.png) |
