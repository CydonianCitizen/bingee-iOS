import XCTest

final class StartupRecoveryF2UITests: XCTestCase {
    @MainActor
    func testTransientStartupFailureCanRetryIntoOnboarding() {
        let app = launchApp(with: "-bingee-startup-fail-once")
        let retry = app.buttons["startup.retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Retrying does not erase your data."].exists)

        retry.tap()

        XCTAssertTrue(app.buttons["onboarding.restore_backup"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.secureTextFields["token.field"].exists)
        XCTAssertFalse(retry.exists)
    }

    @MainActor
    func testPersistentStartupFailureKeepsRetryAvailableWithoutShowingRawError() {
        let app = launchApp(with: "-bingee-startup-fail-persistently")
        let retry = app.buttons["startup.retry"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 10))

        retry.tap()

        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "synthetic")).firstMatch.exists)
    }

    @MainActor
    private func launchApp(with startupArgument: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-bingee-ui-testing",
            "-bingee-reset-state",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            startupArgument
        ]
        app.launch()
        return app
    }
}
