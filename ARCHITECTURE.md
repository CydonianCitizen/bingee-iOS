# Native iOS architecture

Adopted from the approved bootstrap V2 reference architecture ([bootstrap source](ios-bootstrap-v2/ARCHITECTURE.md)).

## Confirmed D-01 baseline and environment evidence

D-01 confirmed by the owner: use the existing native Swift/SwiftUI project, GRDB 7.12.0 (MIT), Swift 6 language mode, iOS/iPadOS 17.0 minimum, iPhone and iPad support.

- **Owner-verified environment evidence (preserved from D-01):** ARM64 macOS, Xcode 27.2 (`27B52`), Swift 6.4.2 with Swift 6 language mode, GRDB 7.12.0 (MIT), iOS/iPadOS 17.0 minimum, iPhone and iPad, bundle ID `com.cydoniancitizen.bingee`. Owner verified Debug and Release builds and launch on iOS 27.2 `iPhone 17` and `iPad (A16)` simulators. [GRDB license](https://github.com/groue/GRDB.swift/blob/v7.12.0/LICENSE)
- **Current checkout state (inspected at M0, unchanged pending M1 kickoff):** Repository commit `e72fb5d3b19e61dd859b0836030fe0ba8fd0a87e` currently configures `IPHONEOS_DEPLOYMENT_TARGET = 17.0`, `TARGETED_DEVICE_FAMILY = "1,2"`, `SWIFT_VERSION = 5.0`, `SWIFT_STRICT_CONCURRENCY = targeted`, `BINGEE_BUNDLE_ID_BASE = io.github.cydoniancitizen.bingee`, `BINGEE_APP_GROUP_ID = group.io.github.cydoniancitizen.bingee`, and SwiftData starter files under `Bingee/Data/Persistence/` without GRDB installed. Reconciling `SWIFT_VERSION`, bundle ID, App Group entitlement timing, and replacing SwiftData scaffolding with GRDB 7.12.0 happens after M1 authorization per [Owner decisions](docs/adr/OWNER_DECISIONS.md).

## Architectural boundaries

Use SwiftUI, Observation, Swift Concurrency and explicit dependency injection. Separate domain value types and mutations, GRDB repositories, wire DTOs and feature presentation. Inject the clock/calendar, networking, stores and notification adapters for repeatable tests. Local observation is the primary state source. Network tasks may enrich the cache and refresh projections without blocking local presentation. Use Swift Testing for pure rules and fixture contracts, XCTest for SQLite/platform integration, and XCUITest for key flows.

## Storage and concurrency

Keep one app-private SQLite database with explicit GRDB migrations. Enforce foreign keys on every connection, uniqueness by qualified identity, `CHECK` constraints for basic data invariants, and domain checks at the write boundary. Use transactions for compound writes, restore, atomic snapshot reads, and consistency of post-restore event projections. Use a separately typed schema with signed integer epoch seconds and nanoseconds for canonical instant comparison and explicit proleptic Gregorian values for civil dates. Hold portable preferences in the same DB transaction as user data. Keychain stores the TMDB token; `UserDefaults` stores device-local preferences. Avoid `Foundation.Date` round trips for portable equality.

Give each UI and network task an owner. Cancel stale work on input change. Recheck restore generation and language at the write boundary, with stable typed identity and compare-and-set for destructive delayed actions. Persisted rows remain observable as a coherent snapshot. Errors fall into validation, storage, credential, connectivity and provider classes. Failures with cached local facts remain recoverable in the view. [Known divergences and risks](ios-bootstrap-v2/audit/RISKS.md)

## Native presentation and adapters

Use system tab and stack navigation in compact width and adaptive split layouts where useful on iPad. Home, Search and Your Bingee cover the same local flows as Android. Use SF Symbols, semantic colors, native controls, materials, Dynamic Type and accessibility actions. Apple Liquid Glass applies to supported OS versions when built with the current SDK; for iOS 17/18 use native platform navigation and materials. Cover VoiceOver, Reduce Motion, accessibility text sizes, light/dark, EN/IT, iPad multi-window sizes and keyboard navigation. Establish identity with the original mark and relevant colors while letting the platform render standard controls. [Apple Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) · [Branding reference](ios-bootstrap-v2/branding/README.md)

Use `URLSession` with TMDB bearer auth scoped to `https://api.themoviedb.org/`, separate approved TMDB image host validation (`https://image.tmdb.org/t/p/<size>/<file>`, redirects disabled), and stable DTO-to-domain mappers. Use `WidgetKit`, `AppIntents`, `BackgroundTasks` and `UserNotifications` for respective integrations. System time, execution opportunities and quotas constrain cadence. For widgets prefer read-only minimal local projection and app intents where they add meaningful actions. An App Group, ZIP dependency and update-distribution adapter need owner approval when their milestones require them (D-05). Native implementation is independent and local-first, with no account, proprietary backend or cloud sync.
