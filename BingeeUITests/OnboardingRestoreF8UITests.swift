import XCTest

final class OnboardingRestoreF8UITests: XCTestCase {
    @MainActor
    func testInvalidOnboardingBackupReturnsWithoutCompletingOnboarding() throws {
        let backupURL = try stageRepositoryFile("BingeeTests/Fixtures/BackupV4/invalid-rating-range.json")
        defer { try? FileManager.default.removeItem(at: backupURL) }

        let app = launchOnboarding(with: backupURL)
        app.buttons["onboarding.restore_backup"].tap()
        XCTAssertTrue(app.navigationBars["Backup & Restore"].waitForExistence(timeout: 10))
        app.buttons["backup.uitest.load_file"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["backup.error_banner"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["onboarding.restore.done"].tap()
        XCTAssertTrue(app.buttons["onboarding.continue_offline"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["bingee"].exists)
    }

    @MainActor
    func testOnboardingPreviewSwipeDismissAllowsReloadAndReturn() throws {
        let backupURL = try stageRepositoryFile("BingeeTests/Fixtures/BackupV4/valid-full.json")
        defer { try? FileManager.default.removeItem(at: backupURL) }

        let app = launchOnboarding(with: backupURL)
        app.buttons["onboarding.restore_backup"].tap()
        XCTAssertTrue(app.navigationBars["Backup & Restore"].waitForExistence(timeout: 10))
        let loadButton = app.buttons["backup.uitest.load_file"].firstMatch
        XCTAssertTrue(loadButton.waitForExistence(timeout: 10))
        loadButton.tap()

        let previewBar = app.navigationBars["Import preview"]
        XCTAssertTrue(previewBar.waitForExistence(timeout: 10))
        let start = previewBar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        start.press(forDuration: 0.05, thenDragTo: end)

        XCTAssertTrue(loadButton.waitForExistence(timeout: 10))
        loadButton.tap()
        XCTAssertTrue(previewBar.waitForExistence(timeout: 10))
        app.buttons["backup.preview.cancel"].firstMatch.tap()
        XCTAssertTrue(loadButton.waitForExistence(timeout: 10))
        app.buttons["onboarding.restore.done"].tap()
        XCTAssertTrue(app.buttons["onboarding.restore_backup"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func launchOnboarding(with backupURL: URL) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-bingee-ui-testing",
            "-bingee-reset-state",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
            "-bingee-m34-backup-file", backupURL.path
        ]
        app.launch()
        return app
    }

    private func stageRepositoryFile(_ path: String) throws -> URL {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = repository.appendingPathComponent(path)
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-onboarding-restore-\(UUID().uuidString).json")
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
}
