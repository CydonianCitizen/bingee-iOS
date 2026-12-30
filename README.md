# bingee (iOS)

bingee is an early-stage, open-source native iOS app for tracking films and TV series, built in Swift as the iOS counterpart to [bingee-android](https://github.com/CydonianCitizen/bingee-android).

Its core promise is local-first ownership: a user's history must remain usable without an account, a proprietary backend, or continued service availability.

## Project status

Bingee for iOS is in development. It uses native iOS controls and stores your library on your device.

Planned core scope:
- Local-first SwiftUI app with **Home**, **Search**, and the **Your bingee** personal dashboard
- **Continue Watching** with one-tap episode tracking and undo
- **Details** for Movies, TV Series, and Episodes with offline watched-date editing and 1–10 personal ratings
- **History** alternating horizontal timeline and **Statistics** (taste radar, genre ranking, monthly viewing and ratings histograms)
- **Home Screen Widgets** (`systemSmall` and `systemMedium`) with Continue Watching, upcoming releases and links into Bingee Details
- **Local Release Calendar** and optional approximate local notifications
- **My Lists** shows the seven most recently edited lists in **Your bingee**. Open a list and tap **Reorder** to drag titles into place. A list with one to three titles uses the first poster. From four titles onward, it shows the first four posters in a grid. Empty lists have a blank cover.
- **[Bingee Backup v1](BACKUP_CONTRACT.md)** uses the existing JSON schema version 4. It includes your collection, viewing progress, ratings, favorites and ordered personal lists, including empty lists. Bingee rebuilds list covers from the titles after restore. Preferences and credentials stay on your device.
- **English and Italian** localization

Direct TV Time import is available on Android. To migrate to iOS, use an Android version that exports Bingee JSON v4 with personal lists. Check the preview before confirming. Restoring replaces the collection and all local lists. A file without lists clears existing lists.

Remote metadata uses a user-supplied TMDB API Read Access Token. It is optional for opening the local shell. Preview/debug fixtures are architectural test doubles and are not wired into production navigation.

Published releases will be listed in [GitHub releases](https://github.com/CydonianCitizen/bingee-ios/releases). **Settings → Check for updates** compares the installed version with the latest one, only when you ask. Release tags must be plain versions such as `v1.0.0`.

## Planned stack

- **Swift** and **SwiftUI**
- **Swift Concurrency** (`async`/`await`, `AsyncStream`)
- **SwiftData** (or SQLite/GRDB) for local-first persistence
- **URLSession** for isolated TMDB networking
- **Keychain Services** for secure TMDB credential storage
- **WidgetKit** for local Home Screen timelines and typed Details links
- **UserNotifications** and **BackgroundTasks** (`BGAppRefreshTask`) for deferrable refresh and local alerts
- **Swift Package Manager (SPM)** for dependency management (`Package.resolved` tracked in Git)
- **Swift Testing / XCTest** for unit and UI tests

## Prerequisites

- macOS with **Xcode 26** or later, last verified with Xcode 26.5. The app adopts iOS 26 APIs where available, so older SDKs cannot build it
- **iOS 17.0+** deployment target (simulator or physical device)
- **Git**

Local signing overrides and machine-specific `.xcconfig` files are ignored by Git and must never be committed.

## Build and verify

Clone the repository and open the Xcode project (or workspace):

```bash
git clone https://github.com/CydonianCitizen/bingee-ios.git
cd bingee-ios
open Bingee.xcodeproj
```

From the command line, build and run unit tests against an iOS Simulator:

```bash
xcodebuild \
  -project Bingee.xcodeproj \
  -scheme Bingee \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  build

xcodebuild \
  -project Bingee.xcodeproj \
  -scheme Bingee \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  test
```

To verify Italian localization from the command line or Xcode scheme launch arguments, pass:

```text
-AppleLanguages (it) -AppleLocale it_IT
```

> **Release signing note:** The repository does not store distribution certificates, provisioning profiles, or personal Team IDs. Configure signing locally in Xcode or via an ignored `*.local.xcconfig` file.

## Run

1. Open `Bingee.xcodeproj` in Xcode.
2. Select the `Bingee` scheme and an iOS Simulator or connected device.
3. Press **Run** (`Cmd + R`).

On first launch without a configured credential, bingee offers TMDB setup or offline continuation. Cached textual details, loaded seasons, episodes, watch progress, and personal ratings are served from local storage and remain usable offline or after credential removal.

Notifications are disabled by default; iOS notification authorization is requested only when the user explicitly enables them in Settings. Background refreshes are scheduled via `BGAppRefreshTask` on a best-effort basis controlled by iOS power management; bingee promises no exact notification delivery time.

## TMDB configuration and privacy

bingee supports one TMDB credential format: the **API Read Access Token** available from the API section of a TMDB account. The app trims surrounding whitespace, checks Bearer-token structure locally, and validates the candidate against TMDB's `GET /3/authentication` endpoint. Only a remotely accepted token is saved.

The accepted token is stored in the **iOS Keychain** with device-only accessibility (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`), keeping it separate from `UserDefaults` and excluded from iCloud backups and device-to-device transfers. The token is never included in JSON backup exports. Startup trusts a previously validated stored token and does not perform automatic remote validation.

bingee has no account or proprietary backend. Without a usable TMDB credential, the application shell and saved local data remain available while remote metadata features stay disabled. Search reads the credential only inside the protected data/network boundary; query text is not logged or stored.

This product uses the TMDB API but is not endorsed or certified by TMDB. The official TMDB attribution logo is shown in **Your bingee → Settings → About**. Credentials are never part of JSON backup files.

## Architecture

bingee uses a single Xcode application target (plus a WidgetKit extension target) organized as a lightweight modular monolith by responsibility:

```text
Bingee/
  App/          application entry point, root navigation, and dependency container
  Core/         domain models, errors/results, localization, and shared SwiftUI components
  Data/         local persistence, calendar projection, Keychain storage, settings, and isolated TMDB client
  Domain/       repository protocols, refresh coordination, backup/import logic, and notification policy
  Features/     Onboarding, Home, Search, Details, YourBingee (Profile/Collection/History/Statistics), and Settings
  Resources/    assets, String Catalogs (.xcstrings), and bundled fonts

BingeeWidgets/  WidgetKit extension reading a bounded App Group projection
BingeeTests/    unit tests and deterministic repository fixtures
BingeeUITests/  localized UI and accessibility (VoiceOver) tests
```

Feature UI depends on immutable domain models and repository protocols, never on TMDB DTOs or persistence entities. TMDB networking, DTOs, mappers, errors, and provider-qualified identities remain isolated inside `Data/`. Japanese animation returned by TMDB behaves identically to standard Movies and TV Series. Account sync, recommendations, and automatic merging are absent.

## Versioning

The project follows Semantic Versioning. The [backup schema version](BACKUP_CONTRACT.md) is independent of the app release number.

## Contributing

Keep pull requests small, scoped, tested, and free of credentials, signing artifacts, or machine-local files. [DECISIONS.md](DECISIONS.md) explains the product decisions that comments cite by number.

Never post tokens, backups, or the details of a security problem in a public issue.

## License

bingee is licensed under the [Apache License 2.0](LICENSE).

If bundled for visual parity with Android, the app includes two fonts under the SIL Open Font License 1.1 from [google/fonts](https://github.com/google/fonts): **Inter** and **Oswald**, with their copyright notices and full license texts included in the app bundle.