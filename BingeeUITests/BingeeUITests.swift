import XCTest

final class BingeeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAppLaunchesAndEntersOfflineShell() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bingee-reset-state"]
        app.launch()

        let continueOfflineButton = app.buttons["onboarding.continue_offline"]
        if continueOfflineButton.waitForExistence(timeout: 3) {
            continueOfflineButton.tap()
        }

        XCTAssertTrue(
            app.tabBars.firstMatch.waitForExistence(timeout: 5)
                || app.buttons["Search"].firstMatch.waitForExistence(timeout: 2)
        )
    }

    @MainActor
    func testBasicNavigationAcrossTabsAndSettings() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-bingee-reset-state"]
        app.launch()

        let continueOfflineButton = app.buttons["onboarding.continue_offline"]
        if continueOfflineButton.waitForExistence(timeout: 3) {
            continueOfflineButton.tap()
        }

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

        let homeTab = tabButton(in: app, named: "Home")
        XCTAssertTrue(homeTab.waitForExistence(timeout: 5))
        homeTab.tap()
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 5))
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
