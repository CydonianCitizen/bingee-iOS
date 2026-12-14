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
        capture("Shell-light-it", app)
    }

    @MainActor
    func testHomeOffline() {
        for appearance in ["light", "dark"] {
            let app = launchCleanOfflineApp(appearance: appearance, skipOnboarding: true, fixture: true)
            let next = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "The Crossing")).firstMatch
            let mark = app.buttons["home.mark"].firstMatch
            XCTAssertTrue(mark.waitForExistence(timeout: 15))
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            capture("Home-" + appearance, app)
            if appearance == "light" {
                next.tap()
                XCTAssertTrue(app.staticTexts["Details coming soon"].firstMatch.waitForExistence(timeout: 6))
                app.navigationBars.buttons.firstMatch.tap()
                XCTAssertTrue(mark.waitForExistence(timeout: 6))
                mark.tap()
                let undo = app.buttons["Undo"]
                XCTAssertTrue(undo.waitForExistence(timeout: 8))
                XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "First Snow"))
                    .firstMatch.waitForExistence(timeout: 5))
                capture("Home-Undo", app)
                undo.tap()
                XCTAssertTrue(next.waitForExistence(timeout: 8))
                app.buttons["Dismiss"].firstMatch.tap()
                app.segmentedControls.buttons["All"].tap()
                XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Winter Letters"))
                    .firstMatch.waitForExistence(timeout: 5))
            }
            app.terminate()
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
        skipOnboarding: Bool = false, fixture: Bool = false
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
