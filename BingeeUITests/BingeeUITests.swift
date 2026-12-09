import XCTest

final class BingeeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAppLaunchesAndEntersOfflineShell() throws {
        let app = XCUIApplication()
        app.launch()

        let continueOfflineButton = app.buttons["onboarding.continue_offline"]
        if continueOfflineButton.waitForExistence(timeout: 3) {
            continueOfflineButton.tap()
        }

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5))
    }
}
