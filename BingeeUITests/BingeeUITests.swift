import XCTest

final class BingeeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAppLaunchesAndEntersOfflineShell() throws {
        let app = launchCleanOfflineApp(appearance: "light")

        let continueOfflineButton = app.buttons["onboarding.continue_offline"]
        XCTAssertTrue(
            continueOfflineButton.waitForExistence(timeout: 5),
            "Expected deterministic onboarding screen on clean UI test launch"
        )
        XCTAssertTrue(app.secureTextFields["token.field"].exists)
        capture("Onboarding-light", app)
        app.buttons["Validate and save"].tap()
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Check the token format"))
            .firstMatch.waitForExistence(timeout: 8))
        continueOfflineButton.tap()

        XCTAssertTrue(
            app.tabBars.firstMatch.waitForExistence(timeout: 5)
                || app.buttons["Search"].firstMatch.waitForExistence(timeout: 5)
        )
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testBasicNavigationAcrossTabsAndSettings() throws {
        let app = launchCleanOfflineApp(appearance: "dark")

        let continueOfflineButton = app.buttons["onboarding.continue_offline"]
        XCTAssertTrue(
            continueOfflineButton.waitForExistence(timeout: 5),
            "Expected deterministic onboarding screen on clean UI test launch"
        )
        continueOfflineButton.tap()

        let searchTab = tabButton(in: app, named: "Search")
        XCTAssertTrue(searchTab.waitForExistence(timeout: 5))
        searchTab.tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))

        let yourBingeeTab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(yourBingeeTab.waitForExistence(timeout: 5))
        yourBingeeTab.tap()

        let settingsButton = app.buttons["your_bingee.settings_button"].firstMatch
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts["Offline mode (no TMDB token)"].firstMatch.waitForExistence(timeout: 5),
            "Expected isolated offline TMDB status in Settings"
        )

        capture("Settings-dark", app)
        let homeTab = tabButton(in: app, named: "Home")
        XCTAssertTrue(homeTab.waitForExistence(timeout: 5))
        homeTab.tap()
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 5))
        capture("Shell-dark", app)
        yourBingeeTab.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
    }

    @MainActor
    func testItalianOfflineLaunch() {
        let app = launchCleanOfflineApp(language: "it", locale: "it_IT")
        XCTAssertTrue(app.buttons["Continua offline"].waitForExistence(timeout: 8))
        app.buttons["Continua offline"].tap()
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.otherElements["home.offline_badge"].waitForExistence(timeout: 5)
            || app.staticTexts["Modalità offline · Solo libreria locale"].waitForExistence(timeout: 5))
        capture("Shell-light-it", app)
    }

    @MainActor
    func testHomeOffline() {
        for appearance in ["light", "dark"] {
            let app = launchCleanOfflineApp(appearance: appearance, skipOnboarding: true, fixture: true)
            let mark = app.buttons["home.mark"].firstMatch
            let next = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The Crossing")).firstMatch
            let seriesHeader = app.buttons["home.continue_watching.series"].firstMatch

            XCTAssertTrue(mark.waitForExistence(timeout: 15))
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            XCTAssertTrue(
                app.otherElements["home.offline_badge"].exists
                    || app.staticTexts["Offline mode · Local library only"].exists
            )
            capture("Home-" + appearance, app)

            if appearance == "light" {
                // 1. Navigate to real Series Details from Home and back.
                XCTAssertTrue(seriesHeader.waitForExistence(timeout: 5))
                seriesHeader.tap()
                XCTAssertTrue(app.buttons["details.favorite"].firstMatch.waitForExistence(timeout: 6))
                app.navigationBars.buttons.firstMatch.tap()
                XCTAssertTrue(mark.waitForExistence(timeout: 6))

                // 2. Navigate to real Episode Details from Home and back.
                next.tap()
                XCTAssertTrue(app.buttons["episode_details.toggle_watched"].firstMatch.waitForExistence(timeout: 6))
                app.navigationBars.buttons.firstMatch.tap()
                XCTAssertTrue(mark.waitForExistence(timeout: 6))

                // 3. Mark Next and verify conditional Undo toast + live shelf update.
                mark.tap()
                let undo = app.buttons["home.undo"].firstMatch
                XCTAssertTrue(undo.waitForExistence(timeout: 8))
                XCTAssertTrue(
                    app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "First Snow"))
                        .firstMatch.waitForExistence(timeout: 5)
                )
                capture("Home-Undo", app)

                // 4. Undo reverts to S1 E3 and dismiss clears feedback toast.
                undo.tap()
                XCTAssertTrue(next.waitForExistence(timeout: 8))
                XCTAssertTrue(app.staticTexts["Mark undone"].firstMatch.waitForExistence(timeout: 5))
                let dismissBtn = app.buttons["home.dismiss_feedback"].firstMatch
                if dismissBtn.waitForExistence(timeout: 3) {
                    dismissBtn.tap()
                }

                // 5. Summary/All toggle expands 4th release ("Winter Letters").
                let allSegment = app.segmentedControls.buttons["All"].firstMatch
                XCTAssertTrue(allSegment.waitForExistence(timeout: 5))
                allSegment.tap()
                let fourthRelease = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Winter Letters")).firstMatch
                if !fourthRelease.exists {
                    app.scrollViews.firstMatch.swipeUp()
                }
                XCTAssertTrue(fourthRelease.waitForExistence(timeout: 5))
            }
            app.terminate()
        }
    }

    @MainActor
    func testM33DetailsSeasonsEpisodesAndYourBingee() {
        for appearance in ["light", "dark"] {
            let app = launchCleanOfflineApp(appearance: appearance, skipOnboarding: true, m33Fixture: true)

            let yourBingeeTab = tabButton(in: app, named: "Your bingee")
            XCTAssertTrue(yourBingeeTab.waitForExistence(timeout: 15))
            yourBingeeTab.tap()

            let watchedShortcut = app.buttons["your_bingee.shortcut.watched"].firstMatch
            XCTAssertTrue(watchedShortcut.waitForExistence(timeout: 8))
            capture("YourBingee-" + appearance, app)

            // 1. Open Watched collection in List mode, switch to Grid mode, capture both, then open Movie Details.
            watchedShortcut.tap()
            let movieItem = app.buttons["collection.item.movie.5"].firstMatch
            XCTAssertTrue(movieItem.waitForExistence(timeout: 8))
            if appearance == "light" {
                capture("Collection-List-" + appearance, app)
            }

            let displayToggle = app.buttons["collection.display_mode_toggle"].firstMatch
            XCTAssertTrue(displayToggle.waitForExistence(timeout: 5))
            displayToggle.tap()
            XCTAssertTrue(app.buttons["collection.item.movie.5"].firstMatch.waitForExistence(timeout: 6))
            capture("Collection-Grid-" + appearance, app)

            // Open Movie Details ("The Glass Observatory")
            app.buttons["collection.item.movie.5"].firstMatch.tap()
            XCTAssertTrue(app.buttons["details.movie.toggle_watched"].firstMatch.waitForExistence(timeout: 8))
            capture("MovieDetails-" + appearance, app)

            if appearance == "light" {
                // Verify rating sheet opens and cancels cleanly.
                let ratingButton = app.buttons["details.rating"].firstMatch
                XCTAssertTrue(ratingButton.waitForExistence(timeout: 5))
                ratingButton.tap()
                XCTAssertTrue(app.buttons["rating.save"].firstMatch.waitForExistence(timeout: 5))
                app.buttons["rating.cancel"].firstMatch.tap()
            }

            // Return to Your Bingee -> open Northbound Series Details via Watching preview
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["collection.display_mode_toggle"].firstMatch.waitForExistence(timeout: 6))
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(watchedShortcut.waitForExistence(timeout: 6))

            let northboundPreview = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
            XCTAssertTrue(northboundPreview.waitForExistence(timeout: 6))
            northboundPreview.tap()

            let season1Header = app.buttons["details.season.header.1"].firstMatch
            scrollUntilVisible(season1Header, in: app)
            XCTAssertTrue(season1Header.waitForExistence(timeout: 6))
            season1Header.tap()

            let ep3Row = app.buttons["details.episode.row.1.3"].firstMatch
            scrollUntilVisible(ep3Row, in: app)
            XCTAssertTrue(ep3Row.waitForExistence(timeout: 6))
            capture("SeriesDetails-Expanded-" + appearance, app)

            // Open Episode Details for S1 E3 ("The Crossing") and return, verifying Season 1 remains expanded.
            ep3Row.tap()
            let toggleWatched = app.buttons["episode_details.toggle_watched"].firstMatch
            XCTAssertTrue(toggleWatched.waitForExistence(timeout: 8))
            capture("EpisodeDetails-" + appearance, app)

            if appearance == "light" {
                // Mark watched -> verify Edit viewing date appears -> undo via toast
                toggleWatched.tap()
                let editDateButton = app.buttons["episode_details.edit_date"].firstMatch
                scrollUntilVisible(editDateButton, in: app)
                XCTAssertTrue(editDateButton.waitForExistence(timeout: 6))
                let undoBtn = app.buttons["episode_details.undo"].firstMatch
                if undoBtn.waitForExistence(timeout: 5) {
                    undoBtn.tap()
                }
            }

            // Pop back to Series Details and verify Season 1 stayed expanded.
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(ep3Row.waitForExistence(timeout: 6))

            if appearance == "light" {
                // Verify Favorites includes out-of-library Midnight Harbor and History/Statistics show honest M5 destinations.
                app.navigationBars.buttons.firstMatch.tap()
                let favShortcut = app.buttons["your_bingee.shortcut.favorites"].firstMatch
                scrollUntilVisible(favShortcut, in: app)
                XCTAssertTrue(favShortcut.waitForExistence(timeout: 6))
                favShortcut.tap()
                XCTAssertTrue(app.buttons["collection.item.movie.7"].firstMatch.waitForExistence(timeout: 6))
                app.navigationBars.buttons.firstMatch.tap()

                let historyTile = app.buttons["your_bingee.history_tile"].firstMatch
                scrollUntilVisible(historyTile, in: app)
                XCTAssertTrue(historyTile.waitForExistence(timeout: 6))
                historyTile.tap()
                XCTAssertTrue(app.navigationBars["Viewing History"].waitForExistence(timeout: 6))
                app.navigationBars.buttons.firstMatch.tap()

                let statsTile = app.buttons["your_bingee.statistics_tile"].firstMatch
                scrollUntilVisible(statsTile, in: app)
                XCTAssertTrue(statsTile.waitForExistence(timeout: 6))
                statsTile.tap()
                XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 6))
            }

            app.terminate()
        }
    }

    @MainActor
    func testM33SpoilersAndLargeDynamicType() {
        let app = launchCleanOfflineApp(
            appearance: "light",
            skipOnboarding: true,
            m33Fixture: true,
            hideSpoilers: true,
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL"
        )

        let yourBingeeTab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(yourBingeeTab.waitForExistence(timeout: 15))
        yourBingeeTab.tap()
        XCTAssertTrue(app.buttons["your_bingee.shortcut.watched"].firstMatch.waitForExistence(timeout: 8))
        capture("LargeType-YourBingee", app)

        // Open Northbound and expand Season 1: watched E1 title visible, unwatched E3 title hidden!
        let northboundPreview = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
        XCTAssertTrue(northboundPreview.waitForExistence(timeout: 6))
        northboundPreview.tap()

        let season1Header = app.buttons["details.season.header.1"].firstMatch
        scrollUntilVisible(season1Header, in: app)
        XCTAssertTrue(season1Header.waitForExistence(timeout: 6))
        season1Header.tap()

        let ep3Row = app.buttons["details.episode.row.1.3"].firstMatch
        scrollUntilVisible(ep3Row, in: app)
        XCTAssertTrue(ep3Row.waitForExistence(timeout: 6))
        XCTAssertFalse(ep3Row.label.contains("The Crossing"))
        XCTAssertTrue(ep3Row.label.contains("Spoiler hidden"))
        capture("LargeType-SeriesDetails-Spoilers", app)

        // Open Episode Details for unwatched S1 E3: verify title and overview do not leak!
        ep3Row.tap()
        XCTAssertTrue(app.staticTexts["episode_details.spoiler_hidden_title"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "The Crossing")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Dense fog")).firstMatch.exists)
        capture("LargeType-EpisodeDetails-Spoilers", app)

        app.terminate()
    }

    @MainActor
    func testM34SettingsBackupPreviewConfirmationAndRestore() throws {
        // Stage a copy of the genuine sealed Android full v3 reference backup for the native restore flow.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let androidFullURL = repoRoot
            .appendingPathComponent("ios-bootstrap-v2")
            .appendingPathComponent("backup")
            .appendingPathComponent("reference")
            .appendingPathComponent("android-reference-full-v3.json")
        let stagedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("m34-uitest-android-full-\(UUID().uuidString).json")
        try FileManager.default.copyItem(at: androidFullURL, to: stagedURL)
        defer { try? FileManager.default.removeItem(at: stagedURL) }

        let app = launchCleanOfflineApp(
            appearance: "light",
            skipOnboarding: true,
            m33Fixture: true,
            m34BackupFile: stagedURL.path
        )

        let yourBingeeTab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(yourBingeeTab.waitForExistence(timeout: 15))
        yourBingeeTab.tap()

        let settingsButton = app.buttons["your_bingee.settings_button"].firstMatch
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 8))
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 6))
        capture("Settings-M34-light", app)

        // Open Appearance & Language and verify controls exist.
        let appearanceRow = app.buttons["settings.row.appearance"].firstMatch
        XCTAssertTrue(appearanceRow.waitForExistence(timeout: 5))
        appearanceRow.tap()
        XCTAssertTrue(app.navigationBars["Appearance & Language"].waitForExistence(timeout: 5))
        capture("Settings-Appearance-light", app)
        app.navigationBars.buttons.firstMatch.tap()

        // Open About and verify TMDB attribution & branding.
        let aboutRow = app.buttons["settings.row.about"].firstMatch
        XCTAssertTrue(aboutRow.waitForExistence(timeout: 5))
        aboutRow.tap()
        XCTAssertTrue(app.navigationBars["About Bingee"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "TMDB API")).firstMatch.waitForExistence(timeout: 5)
        )
        app.navigationBars.buttons.firstMatch.tap()

        // Open Backup & Restore -> verify export eligibility -> prepare genuine Android backup -> Preview -> Confirmation -> Restore Result!
        let backupRow = app.buttons["settings.row.backup"].firstMatch
        XCTAssertTrue(backupRow.waitForExistence(timeout: 5))
        backupRow.tap()
        XCTAssertTrue(app.navigationBars["Backup & Restore"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["backup.export.files"].firstMatch.waitForExistence(timeout: 6))
        capture("BackupRestore-Eligible-light", app)

        let loadTestBackup = app.buttons["backup.uitest.load_file"].firstMatch
        XCTAssertTrue(loadTestBackup.waitForExistence(timeout: 5))
        loadTestBackup.tap()

        // Import Preview sheet
        let restoreButton = app.buttons["backup.preview.restore_button"].firstMatch
        XCTAssertTrue(app.navigationBars["Import preview"].waitForExistence(timeout: 8))
        capture("Backup-Preview-light", app)

        // Scroll to Restore button and trigger explicit destructive confirmation dialog
        scrollUntilVisible(restoreButton, in: app, maxSwipes: 6)
        XCTAssertTrue(restoreButton.waitForExistence(timeout: 5))
        restoreButton.tap()

        let confirmReplace = app.buttons["Replace all portable data"].firstMatch
        XCTAssertTrue(confirmReplace.waitForExistence(timeout: 6))
        capture("Backup-Confirmation-light", app)

        // Confirm atomic restore -> navigation resets to Home, restored Italian & spoiler preferences
        // apply immediately, and the Restore Complete sheet is presented cleanly.
        confirmReplace.tap()
        let doneButton = app.buttons["backup.result.done"].firstMatch
        XCTAssertTrue(
            app.navigationBars["Ripristino completato"].waitForExistence(timeout: 10)
                || app.navigationBars["Restore complete"].waitForExistence(timeout: 2)
        )
        capture("Backup-RestoreResult-light", app)

        scrollUntilVisible(doneButton, in: app, maxSwipes: 3)
        XCTAssertTrue(doneButton.waitForExistence(timeout: 5))
        doneButton.tap()

        // Verify navigation reset to Home tab and immediate offline rendering of restored Android data
        // (including restored Italian language + hideEpisodeSpoilers!).
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Continua a guardare"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Orbite"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Titolo episodio nascosto"].waitForExistence(timeout: 6))
        capture("Backup-RestoredHome-it-light", app)
        app.terminate()
    }

    @MainActor
    private func scrollUntilVisible(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 5) {
        let scrollView = app.scrollViews.firstMatch
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable { return }
            if scrollView.exists {
                scrollView.swipeUp()
            } else {
                app.swipeUp()
            }
        }
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func launchCleanOfflineApp(
        language: String = "en",
        locale: String = "en_US",
        appearance: String = "light",
        skipOnboarding: Bool = false,
        fixture: Bool = false,
        m33Fixture: Bool = false,
        hideSpoilers: Bool = false,
        contentSizeCategory: String? = nil,
        m34BackupFile: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args = [
            "-bingee-ui-testing",
            "-bingee-reset-state",
            "-bingee-appearance", appearance,
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale
        ]
        if skipOnboarding {
            args.append("-bingee-skip-onboarding")
        }
        if fixture { args.append("-bingee-home-fixture") }
        if m33Fixture { args.append("-bingee-m33-fixture") }
        if hideSpoilers { args.append("-bingee-hide-spoilers") }
        if let contentSizeCategory {
            args.append(contentsOf: ["-UIPreferredContentSizeCategoryName", contentSizeCategory])
        }
        if let m34BackupFile {
            args.append(contentsOf: ["-bingee-m34-backup-file", m34BackupFile])
        }
        app.launchArguments = args
        app.launch()
        return app
    }

    @MainActor
    private func tabButton(in app: XCUIApplication, named label: String) -> XCUIElement {
        let tabBarButton = app.tabBars.buttons[label].firstMatch
        if tabBarButton.exists {
            return tabBarButton
        }
        return app.buttons[label].firstMatch
    }
}
