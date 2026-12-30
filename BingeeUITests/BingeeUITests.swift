import XCTest

final class BingeeUITests: XCTestCase {
    @MainActor
    private func createList(_ name: String, in app: XCUIApplication) {
        let newList = app.buttons["lists.new"].firstMatch
        XCTAssertTrue(newList.waitForExistence(timeout: 8))
        newList.tap()
        let field = app.textFields["lists.name"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        XCTAssertFalse(app.buttons["lists.save"].isEnabled)
        field.typeText(name)
        app.buttons["lists.save"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
    }

    @MainActor
    func testDashboardOpensCustomListAfterScrolling() {
        let app = launchCleanOfflineApp(skipOnboarding: true, listFixture: true)
        let tab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        XCTAssertTrue(app.buttons["your_bingee.shortcut.watching"].firstMatch.waitForExistence(timeout: 8))
        capture("Collections-Shortcuts", app)
        let shelf = app.scrollViews["your_bingee.list_shelf"].firstMatch
        scrollUntilVisible(shelf, in: app)
        let first = shelf.buttons.matching(identifier: "your_bingee.list").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertTrue(first.label.contains("Classics"))
        capture("Collections-Recent-Lists", app)
        let last = shelf.buttons.matching(NSPredicate(format: "label CONTAINS 'Cinema'")).firstMatch
        for _ in 0..<3 {
            // On a 414 pt screen only the edge of this list shows, and `isHittable` then fails the test.
            if last.exists && app.frame.contains(last.frame) { break }
            shelf.swipeLeft()
        }
        last.tap()
        XCTAssertTrue(app.navigationBars["Cinema"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["lists.reorder"].exists)
        goBack(in: app)
        let manage = app.buttons["your_bingee.lists"].firstMatch
        scrollUntilVisible(manage, in: app)
        manage.tap()
        let lists = app.buttons.matching(identifier: "lists.open")
        XCTAssertTrue(lists.firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(lists.firstMatch.label.contains("Cinema"))
        XCTAssertEqual(lists.count, 4)
        XCTAssertTrue(lists.element(boundBy: 3).label.contains("18% completed"))
        XCTAssertFalse(lists.element(boundBy: 1).label.contains("%"))
        capture("Lists-All-Covers", app)
        lists.element(boundBy: 3).tap()
        XCTAssertEqual(app.staticTexts["lists.progress"].firstMatch.label, "18% completed")
        XCTAssertGreaterThan(app.buttons["lists.title"].firstMatch.frame.height, 75)
        capture("List-Titles", app)
        let reorder = app.buttons["lists.reorder"].firstMatch
        XCTAssertTrue(reorder.waitForExistence(timeout: 6))
        reorder.tap()
        let editing = expectation(for: NSPredicate(format: "label == 'Done'"), evaluatedWith: reorder)
        wait(for: [editing], timeout: 5)
        capture("Lists-Reorder", app)
        let rows = app.cells.containing(.any, identifier: "lists.title")
        XCTAssertEqual(rows.count, 4)
        let source = rows.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
        let destination = rows.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.8))
        source.press(forDuration: 0.5, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 1)
        reorder.tap()
        XCTAssertTrue(app.buttons["lists.search"].firstMatch.waitForExistence(timeout: 5))
        let moved = expectation(for: NSPredicate(format: "label CONTAINS 'Paper Satellites'"),
                                evaluatedWith: app.buttons.matching(identifier: "lists.title").firstMatch)
        wait(for: [moved], timeout: 6)
        goBack(in: app)
        lists.element(boundBy: 3).tap()
        let titles = app.buttons.matching(identifier: "lists.title")
        XCTAssertTrue(titles.firstMatch.label.contains("Paper Satellites"))

        // The grid keeps the order and the actions, and stays selected for other lists.
        let displayMode = app.buttons["lists.display_mode"].firstMatch
        displayMode.tap()
        XCTAssertTrue(app.scrollViews["lists.grid"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["lists.reorder"].exists)
        XCTAssertTrue(titles.element(boundBy: 0).label.contains("Paper Satellites"))
        XCTAssertEqual(titles.element(boundBy: 0).frame.minY, titles.element(boundBy: 1).frame.minY, accuracy: 2)
        capture("List-Grid", app)
        app.buttons.matching(identifier: "lists.title_actions").firstMatch.tap()
        app.buttons["lists.move_down"].firstMatch.tap()
        let gridMoved = expectation(for: NSPredicate(format: "label CONTAINS 'Northbound'"),
                                    evaluatedWith: titles.firstMatch)
        wait(for: [gridMoved], timeout: 6)
        goBack(in: app)
        lists.element(boundBy: 2).tap()
        XCTAssertTrue(app.scrollViews["lists.grid"].firstMatch.waitForExistence(timeout: 5))
        displayMode.tap()
        XCTAssertTrue(app.buttons["lists.reorder"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testLongEpisodeTitleStaysBesideItsImage() {
        let app = launchCleanOfflineApp(appearance: "dark", skipOnboarding: true, m33Fixture: true)
        let tab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        let series = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 8))
        series.tap()
        let specials = app.buttons["details.season.header.0"].firstMatch
        scrollUntilVisible(specials, in: app)
        let row = app.buttons["details.episode.row.0.1"].firstMatch
        if !row.exists { specials.tap() }
        scrollUntilVisible(row, in: app)
        XCTAssertTrue(row.label.contains("Behind the Compass"))
        // Image (63) plus text below it would exceed 150 points.
        XCTAssertLessThan(row.frame.height, 130)
        capture("Episode-Long-Title", app)
    }

    @MainActor
    func testBackupDisplayName() {
        let app = launchCleanOfflineApp(skipOnboarding: true)
        let tab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        app.buttons["your_bingee.settings_button"].firstMatch.tap()
        let backup = app.buttons["settings.row.backup"].firstMatch
        XCTAssertTrue(backup.waitForExistence(timeout: 6))
        let titles = ["appearance": "Appearance & Language", "notifications": "Notifications",
                      "backup": "Backup & Restore", "privacy_credentials": "Privacy & Credentials"]
        for (row, title) in titles {
            XCTAssertEqual(app.buttons["settings.row." + row].firstMatch.label, title)
        }
        capture("Settings-Rows", app)
        backup.tap()
        let version = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Bingee Backup v1'"))
        XCTAssertTrue(version.firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'v4'")).firstMatch.exists)
        capture("Backup-v1", app)
    }

    @MainActor
    func testSettingsCheckForUpdates() {
        for (language, locale, tab, tag, expected) in [
            ("en", "en_US", "Your bingee", "v9.0.0", "Version 9.0.0 is available."),
            ("it", "it_IT", "Il tuo bingee", nil, "Non c’è ancora nessuna versione pubblicata su GitHub.")
        ] as [(String, String, String, String?, String)] {
            let app = launchCleanOfflineApp(language: language, locale: locale, skipOnboarding: true, updateTag: tag)
            let yourBingee = tabButton(in: app, named: tab)
            XCTAssertTrue(yourBingee.waitForExistence(timeout: 20))
            yourBingee.tap()
            app.buttons["your_bingee.settings_button"].firstMatch.tap()
            let check = app.buttons["settings.row.updates"].firstMatch
            XCTAssertTrue(check.waitForExistence(timeout: 8))
            scrollUntilVisible(check, in: app)
            let result = app.descendants(matching: .any)["settings.updates.result"].firstMatch
            XCTAssertFalse(result.exists)
            check.tap()
            XCTAssertTrue(result.waitForExistence(timeout: 8))
            XCTAssertEqual(result.label, expected)
            XCTAssertEqual(app.descendants(matching: .any)["settings.updates.open"].firstMatch.exists, tag != nil)
            XCTAssertTrue(check.isEnabled)
            capture("Settings-Updates-" + language, app)
            app.terminate()
        }
    }

    @MainActor
    func testCustomListsItalianLargeText() {
        let app = launchCleanOfflineApp(language: "it", locale: "it_IT", skipOnboarding: true,
                                       contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL")
        let tab = tabButton(in: app, named: "Il tuo bingee")
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        let manageLists = app.buttons["your_bingee.lists"].firstMatch
        scrollUntilVisible(manageLists, in: app)
        manageLists.tap()
        XCTAssertTrue(app.navigationBars["Le mie liste"].waitForExistence(timeout: 6))
        createList("Cinema", in: app)
        createList("Viaggi", in: app)
        let actions = app.buttons.matching(identifier: "lists.actions")
        let lists = app.buttons.matching(identifier: "lists.open")
        XCTAssertTrue(actions.firstMatch.waitForExistence(timeout: 6))
        actions.firstMatch.tap()
        app.buttons["lists.move_down"].firstMatch.tap()
        let first = lists.element(boundBy: 0)
        let moved = expectation(for: NSPredicate(format: "label CONTAINS 'Viaggi'"), evaluatedWith: first)
        wait(for: [moved], timeout: 6)
        capture("Lists-Italian-Large", app)
        let edit = app.buttons["lists.edit"].firstMatch
        edit.tap()
        let editing = expectation(for: NSPredicate(format: "label == 'Fine'"), evaluatedWith: edit)
        wait(for: [editing], timeout: 5)
        edit.tap()
        actions.firstMatch.tap()
        app.buttons["lists.rename"].firstMatch.tap()
        let field = app.textFields["lists.name"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText(" 2026")
        app.buttons["lists.save"].tap()
        let renamed = expectation(for: NSPredicate(format: "label CONTAINS '2026'"), evaluatedWith: first)
        wait(for: [renamed], timeout: 6)
        actions.firstMatch.tap()
        app.buttons["lists.delete"].firstMatch.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["lists.confirm_delete"].firstMatch.tap()
        let deleted = expectation(for: NSPredicate(format: "label CONTAINS 'Cinema'"), evaluatedWith: first)
        wait(for: [deleted], timeout: 6)
        XCTAssertEqual(lists.count, 1)
    }

    @MainActor
    func testCustomListUnfollowedMoviesAndOrder() {
        let app = launchCleanOfflineApp(skipOnboarding: true, m41SearchFixture: true)
        let search = tabButton(in: app, named: "Search")
        XCTAssertTrue(search.waitForExistence(timeout: 12))
        search.tap()
        enterSearchQuery("pagerr", in: app)
        for id in ["1399", "438631"] {
            let result = app.buttons["search.result.movie." + id].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 10))
            result.tap()
            let picker = app.buttons["details.lists"].firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout: 10))
            picker.tap()
            if id == "1399" { createList("Weekend", in: app) }
            let choice = app.buttons["lists.choose"].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 6))
            XCTAssertFalse(choice.isSelected)
            choice.tap()
            let added = expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: choice)
            wait(for: [added], timeout: 8)
            app.buttons["lists.done"].tap()
            goBack(in: app)
            let membership = app.buttons["search.membership.movie." + id].firstMatch
            XCTAssertTrue(membership.waitForExistence(timeout: 6))
            XCTAssertEqual(membership.value as? String, "Not in collection")
        }
        let personal = app.buttons["Your bingee"].firstMatch
        if !personal.exists {
            let close = app.buttons["Close"].firstMatch
            if close.exists { close.tap() }
            // iOS 27 can consume the first tap while collapsing search. Only retry
            // while its search field is still visible and the tab bar is hidden.
            for _ in 0..<3 {
                if personal.exists { break }
                let home = app.tabBars.buttons["Home"].firstMatch
                if home.exists {
                    home.tap()
                } else {
                    let field = app.searchFields.firstMatch
                    guard field.exists, field.isHittable else { break }
                    let leading = field.frame.minX - app.frame.minX
                    guard leading > field.frame.height else { break }
                    // The collapsed selector has no accessibility element on iOS 27.
                    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                        dx: leading / 2, dy: field.frame.midY - app.frame.minY
                    )).tap()
                }
                if personal.waitForExistence(timeout: 2) { break }
            }
        }
        XCTAssertTrue(personal.waitForExistence(timeout: 6))
        personal.tap()
        let manageLists = app.buttons["your_bingee.lists"].firstMatch
        scrollUntilVisible(manageLists, in: app)
        manageLists.tap()
        app.buttons["lists.open"].firstMatch.tap()
        let actions = app.buttons.matching(identifier: "lists.title_actions")
        XCTAssertTrue(actions.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(actions.count, 2)
        actions.firstMatch.tap()
        app.buttons["lists.move_down"].firstMatch.tap()
        let first = app.buttons.matching(identifier: "lists.title").element(boundBy: 0)
        let moved = expectation(for: NSPredicate(format: "label CONTAINS 'Dune'"), evaluatedWith: first)
        wait(for: [moved], timeout: 6)
        capture("Lists-English-Titles", app)
        actions.firstMatch.tap()
        app.buttons["lists.remove"].firstMatch.tap()
        let removed = expectation(for: NSPredicate(format: "NOT (label CONTAINS 'Dune')"), evaluatedWith: first)
        wait(for: [removed], timeout: 6)
        XCTAssertEqual(actions.count, 1)
        first.tap()
        let picker = app.buttons["details.lists"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 6))
        picker.tap()
        let choice = app.buttons["lists.choose"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        XCTAssertTrue(choice.isSelected)
        choice.tap()
        let deselected = expectation(for: NSPredicate(format: "selected == false"), evaluatedWith: choice)
        wait(for: [deselected], timeout: 6)
        XCTAssertTrue(choice.exists)
        choice.tap()
        let restored = expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: choice)
        wait(for: [restored], timeout: 6)
    }

    // The audits stay apart from the list commands: a slow audit must not hide a functional step.
    @MainActor
    func testCustomListTitlesAccessibility() throws {
        for singleList in [false, true] {
            let app = launchCleanOfflineApp(skipOnboarding: true, listFixture: true, singleList: singleList)
            openFixtureLists(in: app, tab: "Your bingee").element(boundBy: singleList ? 0 : 3).tap()
            XCTAssertTrue(app.buttons["lists.title"].firstMatch.waitForExistence(timeout: 6))
            try audit(app, singleList: singleList)
        }
    }

    @MainActor
    func testCustomListsItalianLargeTextAccessibility() throws {
        for singleList in [false, true] {
            let app = launchCleanOfflineApp(language: "it", locale: "it_IT", skipOnboarding: true, listFixture: true,
                                           singleList: singleList,
                                           contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL")
            _ = openFixtureLists(in: app, tab: "Il tuo bingee")
            try audit(app, singleList: singleList)
        }
    }

    @MainActor
    private func openFixtureLists(in app: XCUIApplication, tab: String) -> XCUIElementQuery {
        let yourBingee = tabButton(in: app, named: tab)
        XCTAssertTrue(yourBingee.waitForExistence(timeout: 20))
        yourBingee.tap()
        let manageLists = app.buttons["your_bingee.lists"].firstMatch
        scrollUntilVisible(manageLists, in: app)
        manageLists.tap()
        let lists = app.buttons.matching(identifier: "lists.open")
        XCTAssertTrue(lists.firstMatch.waitForExistence(timeout: 8))
        return lists
    }

    /// With several rows the system checks text wrongly, even in a plain SwiftUI list: iOS 18 reports text that grows,
    /// iOS 26 misses fixed text. One row is checked correctly on both.
    @MainActor
    private func audit(_ app: XCUIApplication, singleList: Bool) throws {
        try app.performAccessibilityAudit(for: singleList ? [.dynamicType, .textClipped] : .sufficientElementDescription)
    }

    @MainActor
    func testListTextGrowsWithoutBrokenWords() {
        // The audit covers one row and misses a fixed percentage.
        let listTexts = ["Cinema", "1 title"]
        let titleTexts = ["Northbound", "Movie", "TV Series", "2026", "18% completed"]
        var heights: [[CGFloat]] = []
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityXL"] {
            let app = launchCleanOfflineApp(skipOnboarding: true, listFixture: true, contentSizeCategory: size)
            let lists = openFixtureLists(in: app, tab: "Your bingee")
            let listHeights = listTexts.map { app.staticTexts[$0].firstMatch.frame.height }
            lists.element(boundBy: 3).tap()
            XCTAssertTrue(app.buttons["lists.title"].firstMatch.waitForExistence(timeout: 6))
            heights.append(listHeights + titleTexts.map { app.staticTexts[$0].firstMatch.frame.height })
            capture("List-\(size)", app)
        }
        for (text, (regular, large)) in zip(listTexts + titleTexts, zip(heights[0], heights[1])) {
            XCTAssertGreaterThan(large, regular * 1.5, text)
            // One line grows about 2.4 times; a word broken over two lines would double that. Titles may wrap.
            if text != "Northbound" { XCTAssertLessThan(large, regular * 3.5, text) }
        }
    }

    @MainActor
    func testCustomListFollowedSeriesSurvivesDeletion() {
        let app = launchCleanOfflineApp(appearance: "dark", skipOnboarding: true, m33Fixture: true)
        let tab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        let series = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 8))
        series.tap()
        let picker = app.buttons["details.lists"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        picker.tap()
        createList("Series night", in: app)
        let choice = app.buttons["lists.choose"].firstMatch
        choice.tap()
        let added = expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: choice)
        wait(for: [added], timeout: 8)
        app.buttons["lists.done"].tap()
        goBack(in: app)
        let manageLists = app.buttons["your_bingee.lists"].firstMatch
        scrollUntilVisible(manageLists, in: app)
        manageLists.tap()
        app.buttons["lists.open"].firstMatch.tap()
        let title = app.buttons["lists.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        XCTAssertTrue(title.label.contains("Northbound"))
        XCTAssertTrue(title.label.contains("TV Series"))
        goBack(in: app)
        app.buttons["lists.actions"].firstMatch.tap()
        app.buttons["lists.delete"].firstMatch.tap()
        app.alerts.firstMatch.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["lists.open"].firstMatch.exists)
        app.buttons["lists.actions"].firstMatch.tap()
        app.buttons["lists.delete"].firstMatch.tap()
        app.alerts.firstMatch.buttons["lists.confirm_delete"].firstMatch.tap()
        XCTAssertTrue(app.buttons["lists.new"].firstMatch.waitForExistence(timeout: 6))
        goBack(in: app)
        XCTAssertTrue(series.waitForExistence(timeout: 6))
    }

    @MainActor
    func testM63NotificationSettings() {
        let app = launchCleanOfflineApp(skipOnboarding: true)
        openNotificationSettings(app)
        let enable = app.switches["settings.notifications.local_enable"].firstMatch
        XCTAssertTrue(enable.waitForExistence(timeout: 10))
        let allow = app.buttons["settings.notifications.allow"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        XCTAssertFalse(allow.isEnabled)
        capture("M63-Undetermined", app)

        tapSwitch(enable)
        let quiet = app.buttons["settings.notifications.provisional"].firstMatch
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: quiet)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed)
        quiet.tap()
        XCTAssertTrue(app.staticTexts["iOS allows quiet delivery to Notification Center."].waitForExistence(timeout: 15))
        capture("M63-Provisional", app)

        let lead = app.buttons["settings.notifications.lead_days"].firstMatch
        scrollUntilVisible(lead, in: app, maxSwipes: 3)
        let movies = app.switches["settings.notifications.movies"].firstMatch
        let original = movies.value as? String
        XCTAssertTrue(original == "0" || original == "1")
        tapSwitch(movies)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", original == "0" ? "1" : "0"), object: movies)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 10), .completed)
        lead.tap()
        let seven = app.buttons["7 days before"].firstMatch
        XCTAssertTrue(seven.waitForExistence(timeout: 10))
        seven.tap()
        let selected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@ OR label CONTAINS %@", "7 days before", "7 days before"),
            object: lead
        )
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
        capture("M63-Preferences", app)
    }

    @MainActor
    func testM63DeniedAndAuthorizedSettings() {
        let denied = launchCleanOfflineApp(skipOnboarding: true, notificationArgument: "-bingee-notifications-denied")
        openNotificationSettings(denied)
        XCTAssertTrue(denied.buttons["settings.notifications.open_settings"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(denied.buttons["settings.notifications.allow"].firstMatch.exists)
        capture("M63-Denied", denied)
        denied.terminate()

        let authorized = launchCleanOfflineApp(skipOnboarding: true, notificationArgument: "-bingee-notifications-authorized")
        openNotificationSettings(authorized)
        XCTAssertTrue(authorized.staticTexts["iOS allows release notifications."].waitForExistence(timeout: 10))
        capture("M63-Authorized", authorized)
    }

    @MainActor
    func testM63ColdNotificationTap() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true,
                                       notificationArgument: "-bingee-notification-cold-tap")
        XCTAssertTrue(app.buttons["details.movie.toggle_watched"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["details.remove_from_library"].firstMatch.exists)
        capture("M63-Cold-Details", app)
        goBack(in: app)
        XCTAssertTrue(app.buttons["home.bell"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor
    private func openNotificationSettings(_ app: XCUIApplication) {
        let personal = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(personal.waitForExistence(timeout: 20))
        personal.tap()
        let settings = app.buttons["your_bingee.settings_button"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let notifications = app.buttons["settings.row.notifications"].firstMatch
        XCTAssertTrue(notifications.waitForExistence(timeout: 10))
        notifications.tap()
        XCTAssertTrue(app.navigationBars["Notifications"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testM61Calendar() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true)
        let bell = app.buttons["home.bell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 35))
        let all = app.segmentedControls.buttons["All"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        capture("M61-Offline", app)
        scrollUntilVisible(all, in: app)
        capture("M61-Summary", app)
        all.tap()
        let fourth = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Winter Letters")).firstMatch
        XCTAssertTrue(fourth.waitForExistence(timeout: 10))
        capture("M61-All", app)
        scrollUntilVisible(fourth, in: app)
        capture("M61-Recent", app)
        bell.tap()
        let event = app.descendants(matching: .any)["center.event.EPISODE_AIRING.23"].firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: 15))
        capture("M61-Center", app)
        app.buttons["center.refresh"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["center.missingCredentials"].waitForExistence(timeout: 15))
        XCTAssertTrue(event.exists)
        capture("M61-Center-Offline", app)
        event.tap()
        XCTAssertTrue(app.buttons["episode_details.toggle_watched"].firstMatch.waitForExistence(timeout: 20))
        goBack(in: app)
        XCTAssertTrue(event.waitForExistence(timeout: 10))
        goBack(in: app)
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        XCTAssertTrue(all.isSelected)
    }

    @MainActor
    func testM61EmptyAndLarge() {
        let empty = launchCleanOfflineApp(skipOnboarding: true)
        let bell = empty.buttons["home.bell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 35))
        bell.tap()
        XCTAssertTrue(empty.staticTexts["No followed series"].firstMatch.waitForExistence(timeout: 15))
        capture("M61-Empty", empty)
        empty.terminate()
        let app = launchCleanOfflineApp(language: "it", locale: "it_IT", appearance: "dark",
            skipOnboarding: true, fixture: true, contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL")
        XCTAssertTrue(app.buttons["home.continue_watching.series"].firstMatch.waitForExistence(timeout: 35))
        let italianBell = app.buttons.matching(identifier: "home.bell")
            .matching(NSPredicate(format: "label == %@", "Centro notifiche")).firstMatch
        XCTAssertTrue(italianBell.waitForExistence(timeout: 35))
        italianBell.tap()
        XCTAssertTrue(app.navigationBars["Centro notifiche"].waitForExistence(timeout: 20))
        let event = app.descendants(matching: .any)["center.event.EPISODE_AIRING.23"].firstMatch
        scrollUntilVisible(event, in: app)
        XCTAssertTrue(event.isHittable)
        capture("M61-Center-it-Dark-Large", app)
    }

    @MainActor
    func testM53Insights() {
        let app = launchCleanOfflineApp(skipOnboarding: true, m33Fixture: true, viewingFixture: true)
        let tab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let tile = app.buttons["your_bingee.statistics_tile"].firstMatch
        scrollUntilVisible(tile, in: app)
        capture("Dashboard", app)
        tile.tap()
        XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 12))
        capture("Lifetime", app)
        let scope = app.buttons["taste.scope"].firstMatch
        scrollUntilVisible(scope, in: app)
        for name in ["Movies", "Series", "All"] {
            let option = app.buttons[name].firstMatch
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: option)
            wait(for: [closed], timeout: 5)
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: scope)
            wait(for: [ready], timeout: 5)
            scope.tap()
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
            capture(name, app)
        }
        let expand = app.buttons["taste.expand"].firstMatch
        scrollUntilVisible(expand, in: app)
        capture("Radar", app)
        expand.tap()
        capture("Expanded", app)
        let bucket = app.buttons["ratings.bucket"].firstMatch
        scrollUntilVisible(bucket, in: app)
        bucket.tap()
        let nine = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '9/10'")).firstMatch
        XCTAssertTrue(nine.waitForExistence(timeout: 5))
        nine.tap()
        let northbound = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Northbound")).firstMatch
        scrollUntilVisible(northbound, in: app)
        capture("Ratings", app)
        XCTAssertTrue(northbound.exists)
        northbound.tap()
        XCTAssertTrue(app.buttons["details.favorite"].firstMatch.waitForExistence(timeout: 12))
    }

    @MainActor
    func testM53Sparse() {
        for mode in ["dark", "large", "empty"] {
            let app = launchCleanOfflineApp(appearance: mode == "dark" ? "dark" : "light",
                skipOnboarding: true, fixture: mode == "dark", m33Fixture: mode == "large",
                viewingFixture: mode == "large",
                contentSizeCategory: mode == "large" ? "UICTContentSizeCategoryAccessibilityXL" : nil)
            let tab = tabButton(in: app, named: "Your bingee")
            XCTAssertTrue(tab.waitForExistence(timeout: 20))
            tab.tap()
            let tile = app.buttons["your_bingee.statistics_tile"].firstMatch
            scrollUntilVisible(tile, in: app, maxSwipes: 10)
            tile.tap()
            XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 12))
            let marker = app.staticTexts["No viewing activity"].firstMatch
            if mode == "empty" {
                XCTAssertTrue(marker.waitForExistence(timeout: 6))
            } else {
                let target = app.buttons[mode == "dark" ? "ratings.bucket" : "taste.scope"].firstMatch
                scrollUntilVisible(target, in: app, maxSwipes: 10)
                XCTAssertTrue(target.exists)
            }
            capture(mode, app)
            app.terminate()
        }
    }

    @MainActor
    func testM52Statistics() {
        for mode in ["light", "dark", "large", "empty"] {
            let app = launchCleanOfflineApp(appearance: mode == "dark" ? "dark" : "light",
                skipOnboarding: true, m33Fixture: mode != "empty", viewingFixture: mode != "empty",
                contentSizeCategory: mode == "large" ? "UICTContentSizeCategoryAccessibilityXL" : nil)
            let tab = tabButton(in: app, named: "Your bingee")
            XCTAssertTrue(tab.waitForExistence(timeout: 20))
            tab.tap()
            let tile = app.buttons["your_bingee.statistics_tile"].firstMatch
            scrollUntilVisible(tile, in: app)
            tile.tap()
            XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 10))
            let title = mode == "empty" ? "No viewing activity" : "Watched movies"
            XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 6))
            capture("Viewing-" + mode, app)
            if mode == "light" {
                let year = app.buttons["statistics.year"].firstMatch
                scrollUntilVisible(year, in: app)
                year.tap()
                capture("Viewing-years", app)
                app.buttons["2025"].firstMatch.tap()
                let month = app.buttons["statistics.month"].firstMatch
                scrollUntilVisible(month, in: app)
                month.tap()
                capture("Viewing-months", app)
                app.buttons["June"].firstMatch.tap()
                let total = app.staticTexts["statistics.month.total"].firstMatch
                revealRow(total, in: app.collectionViews.firstMatch)
                XCTAssertTrue(total.isHittable)
                XCTAssertEqual(total.label, "Known watch time, 51 min")
                capture("Viewing-chart", app)
            }
            app.terminate()
        }
    }

    @MainActor
    func testM51History() {
        for mode in ["light", "dark", "large", "empty"] {
            let app = launchCleanOfflineApp(appearance: mode == "dark" ? "dark" : "light",
                skipOnboarding: true, m33Fixture: mode != "empty", hideSpoilers: true,
                contentSizeCategory: mode == "large" ? "UICTContentSizeCategoryAccessibilityXL" : nil)
            let tab = tabButton(in: app, named: "Your bingee")
            XCTAssertTrue(tab.waitForExistence(timeout: 15))
            tab.tap()
            let tile = app.buttons["your_bingee.history_tile"].firstMatch
            scrollUntilVisible(tile, in: app)
            tile.tap()
            XCTAssertTrue(app.navigationBars["Viewing History"].waitForExistence(timeout: 8))
            if mode == "empty" {
                XCTAssertTrue(app.staticTexts["No viewing history"].waitForExistence(timeout: 5))
            } else {
                XCTAssertTrue(app.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@", "Northbound")).firstMatch.waitForExistence(timeout: 5))
            }
            capture("History-" + mode, app)
            if mode == "light" {
                let filter = app.buttons["history.filter"].firstMatch
                filter.tap()
                app.buttons["Movies"].firstMatch.tap()
                XCTAssertTrue(app.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@", "The Glass Observatory")).firstMatch.waitForExistence(timeout: 5))
                capture("History-films", app)
                app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "The Glass Observatory")).firstMatch.tap()
                XCTAssertTrue(app.buttons["details.movie.toggle_watched"].firstMatch.waitForExistence(timeout: 8))
                goBack(in: app)
                filter.tap()
                app.buttons["TV Series"].firstMatch.tap()
                let group = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Northbound")).firstMatch
                XCTAssertTrue(group.waitForExistence(timeout: 5))
                capture("History-series", app)
                group.tap()
                XCTAssertTrue(app.buttons["Series details"].firstMatch.waitForExistence(timeout: 5))
                capture("History-expanded", app)
                let child = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.episode.'")).firstMatch
                child.tap()
                XCTAssertTrue(app.buttons["episode_details.toggle_watched"].firstMatch.waitForExistence(timeout: 8))
                goBack(in: app)
                XCTAssertTrue(child.waitForExistence(timeout: 6))
                app.buttons["Series details"].firstMatch.tap()
                XCTAssertTrue(app.buttons["details.favorite"].firstMatch.waitForExistence(timeout: 8))
            }
            app.terminate()
        }
    }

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
        XCTAssertTrue(app.links["Get a TMDB token"].exists || app.buttons["Get a TMDB token"].exists)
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
        let restore = app.buttons["home.restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 8))
        capture("Offline-Home", app)
        app.buttons["Manage TMDB credentials"].firstMatch.tap()
        XCTAssertTrue(app.secureTextFields["token.field"].waitForExistence(timeout: 8))
        goBack(in: app)
        restore.tap()
        XCTAssertTrue(app.navigationBars["Backup & Restore"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testTMDBCredentialSettingsValidateReplaceAndRemove() {
        let app = launchCleanOfflineApp(skipOnboarding: true, m41SearchFixture: true)
        openCredentialSettings(in: app)

        let status = app.descendants(matching: .any).matching(identifier: "token.status").firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        XCTAssertTrue(status.label.contains("TMDB token configured"))
        XCTAssertFalse(app.buttons["Validate and replace"].exists)
        capture("Credentials-Connected", app)

        app.buttons["Revalidate saved token"].tap()
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "Token verified"), evaluatedWith: status)],
             timeout: 10)

        // A malformed replacement reports next to the field and keeps the saved token.
        let field = app.secureTextFields["token.field"]
        field.tap()
        field.typeText("not-a-token")
        capture("Credentials-Typing", app)
        app.buttons["Validate and replace"].tap()
        let formatError = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Check the token format")).firstMatch
        XCTAssertTrue(formatError.waitForExistence(timeout: 8))
        capture("Credentials-Error", app)
        XCTAssertTrue(status.label.contains("TMDB token configured"))
        app.buttons["token.clear"].tap()
        XCTAssertTrue(app.buttons["Validate and replace"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(formatError.exists)

        app.buttons["Remove token"].firstMatch.tap()
        let confirm = app.sheets.buttons["Remove token"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture("Credentials-Remove", app)
        confirm.tap()
        wait(for: [expectation(for: NSPredicate(format: "label CONTAINS %@", "Offline mode"), evaluatedWith: status)],
             timeout: 10)
        XCTAssertTrue(app.buttons["Validate and save"].exists)
        capture("Credentials-Offline", app)
    }

    @MainActor
    private func openCredentialSettings(in app: XCUIApplication, tab: String = "Your bingee") {
        let personal = tabButton(in: app, named: tab)
        XCTAssertTrue(personal.waitForExistence(timeout: 15))
        personal.tap()
        let settings = app.buttons["your_bingee.settings_button"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        let row = app.buttons["settings.row.privacy_credentials"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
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

        // On iOS 26, Tab(role: .search) collapses other tabs into the leading Home pill while Search is active.
        let collapsedHome = app.tabBars.buttons["Home"].firstMatch
        if !app.tabBars.buttons["Your bingee"].firstMatch.exists,
           !app.buttons["Your bingee"].firstMatch.exists,
           collapsedHome.exists
        {
            collapsedHome.tap()
        }

        let yourBingeeTab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(yourBingeeTab.waitForExistence(timeout: 5))
        yourBingeeTab.tap()

        let settingsButton = app.buttons["your_bingee.settings_button"].firstMatch
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        capture("Settings-dark", app)
        app.buttons["settings.row.privacy_credentials"].firstMatch.tap()
        let status = app.descendants(matching: .any).matching(identifier: "token.status").firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("Offline mode (no TMDB token)"), "Expected isolated offline TMDB status")
        goBack(in: app)
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let homeTab = tabButton(in: app, named: "Home")
        XCTAssertTrue(homeTab.waitForExistence(timeout: 5))
        homeTab.tap()
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 5))
        capture("Shell-dark", app)
        yourBingeeTab.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        goBack(in: app)
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
    }

    @MainActor
    func testStoredLanguageOverridesSystemAtLaunch() {
        for (system, stored, title) in [("it", "en", "Continue Offline"), ("en", "it", "Continua offline")] {
            let app = launchCleanOfflineApp(language: system, storedLanguage: stored,
                locale: system == "it" ? "it_IT" : "en_US")
            let button = app.buttons.matching(identifier: "onboarding.continue_offline")
                .matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 15))
            button.tap()
            XCTAssertTrue(tabButton(in: app, named: stored == "it" ? "Cerca" : "Search").waitForExistence(timeout: 15))
            app.terminate()
        }
    }

    @MainActor
    func testItalianOfflineLaunch() {
        let app = launchCleanOfflineApp(language: "it", locale: "it_IT")
        XCTAssertTrue(app.buttons["Continua offline"].waitForExistence(timeout: 8))
        app.buttons["Continua offline"].tap()
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.otherElements["home.offline_badge"].waitForExistence(timeout: 5)
            || app.staticTexts["Modalità offline · Solo raccolta locale"].waitForExistence(timeout: 5))
        capture("Shell-light-it", app)
    }

    @MainActor
    func testM73WarmWidgetEpisodeLinkAndStaleHomeFallback() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true)
        XCTAssertTrue(app.buttons["home.bell"].waitForExistence(timeout: 20))

        let exact = URL(string: "bingee-widget://open/v1/0/tmdb/series/1/episode/12")!
        XCUIDevice.shared.system.open(exact)
        let mark = app.buttons["episode_details.toggle_watched"].firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 15))
        XCTAssertTrue(mark.label.localizedCaseInsensitiveContains("Mark"))
        XCUIDevice.shared.system.open(exact)
        XCTAssertTrue(mark.waitForExistence(timeout: 15))

        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/2/tmdb/series/1/episode/12")!)
        XCTAssertTrue(app.buttons["home.bell"].waitForExistence(timeout: 15))
        XCTAssertFalse(mark.exists)
    }

    @MainActor
    func testM74WarmSystemDestinationsEnglish() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true)
        XCTAssertTrue(app.buttons["home.bell"].waitForExistence(timeout: 20))
        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/watching")!)
        XCTAssertTrue(app.navigationBars["Watching"].waitForExistence(timeout: 15))
        capture("M74-Watching-en", app)
        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/watching")!)
        XCTAssertTrue(app.navigationBars["Watching"].waitForExistence(timeout: 5))
        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/watch-later")!)
        XCTAssertTrue(app.navigationBars["Watch Later"].waitForExistence(timeout: 15))
        capture("M74-WatchLater-en", app)
        goBack(in: app)
        XCTAssertTrue(app.buttons["your_bingee.settings_button"].firstMatch.waitForExistence(timeout: 8))
        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/search")!)
        XCTAssertTrue(app.buttons["search.manage_credentials"].waitForExistence(timeout: 15))
        capture("M74-Search-en", app)
        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/bogus")!)
        XCTAssertTrue(app.buttons["home.bell"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testM74WarmSystemDestinationsItalian() {
        let app = launchCleanOfflineApp(language: "it", locale: "it_IT", appearance: "dark", skipOnboarding: true, fixture: true)
        XCTAssertTrue(app.buttons["home.bell"].waitForExistence(timeout: 20))
        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/watching")!)
        XCTAssertTrue(app.navigationBars["In visione"].waitForExistence(timeout: 15))
        capture("M74-Watching-it", app)
        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/watch-later")!)
        XCTAssertTrue(app.navigationBars["Da vedere"].waitForExistence(timeout: 15))
        capture("M74-WatchLater-it", app)
    }

    @MainActor
    func testM74ColdSystemDestinationFromBackgroundLaunch() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true)
        XCTAssertTrue(app.buttons["home.bell"].waitForExistence(timeout: 20))
        app.terminate()
        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/watching")!)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        // The system URL launches a new process without the test host's temporary defaults.
        let onboarding = app.buttons["onboarding.continue_offline"]
        if onboarding.waitForExistence(timeout: 5) { onboarding.tap() }
        XCTAssertTrue(app.navigationBars["Watching"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testM74DestinationWaitsForOnboarding() {
        let app = launchCleanOfflineApp()
        let continueOffline = app.buttons["onboarding.continue_offline"]
        XCTAssertTrue(continueOffline.waitForExistence(timeout: 10))
        XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/search")!)
        XCTAssertTrue(continueOffline.waitForExistence(timeout: 5))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        continueOffline.tap()
        XCTAssertTrue(app.buttons["search.manage_credentials"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testM74AboutEnglishAndItalian() {
        for (language, locale, title, links) in [("en", "en_US", "About bingee", "Links"), ("it", "it_IT", "Informazioni su bingee", "Link")] {
            let app = launchCleanOfflineApp(language: language, locale: locale, skipOnboarding: true, fixture: true)
            XCTAssertTrue(app.buttons["home.bell"].waitForExistence(timeout: 20))
            XCUIDevice.shared.system.open(URL(string: "bingee-widget://open/v1/destination/watching")!)
            goBack(in: app)
            let settings = app.buttons["your_bingee.settings_button"].firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 8))
            settings.tap()
            let aboutRow = app.buttons["settings.row.about"].firstMatch
            XCTAssertTrue(aboutRow.waitForExistence(timeout: 8))
            aboutRow.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8))
            capture("M74-About-top-" + language, app)
            let link = app.buttons["TMDB website"].firstMatch.exists ? app.buttons["TMDB website"].firstMatch : app.buttons["Sito di TMDB"].firstMatch
            scrollUntilVisible(link, in: app, maxSwipes: 8)
            XCTAssertTrue(link.exists)
            XCTAssertTrue(app.staticTexts[links].firstMatch.exists || app.staticTexts[links.uppercased()].firstMatch.exists)
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'update'")).firstMatch.exists)
            capture("M74-About-links-" + language, app)
            app.terminate()
        }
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
                    || app.staticTexts["Offline mode · Local collection only"].exists
            )
            capture("Home-" + appearance, app)

            if appearance == "light" {
                // 1. Navigate to real Series Details from Home and back.
                XCTAssertTrue(seriesHeader.waitForExistence(timeout: 5))
                seriesHeader.tap()
                XCTAssertTrue(app.buttons["details.favorite"].firstMatch.waitForExistence(timeout: 6))
                goBack(in: app)
                XCTAssertTrue(mark.waitForExistence(timeout: 6))

                // 2. Navigate to real Episode Details from Home and back.
                next.tap()
                XCTAssertTrue(app.buttons["episode_details.toggle_watched"].firstMatch.waitForExistence(timeout: 6))
                goBack(in: app)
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
                scrollUntilVisible(fourthRelease, in: app)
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
            goBack(in: app)
            XCTAssertTrue(app.buttons["collection.display_mode_toggle"].firstMatch.waitForExistence(timeout: 6))
            goBack(in: app)
            XCTAssertTrue(watchedShortcut.waitForExistence(timeout: 6))

            let northboundPreview = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
            XCTAssertTrue(northboundPreview.waitForExistence(timeout: 6))
            northboundPreview.tap()

            let season1Header = app.descendants(matching: .any)["details.season.header.1"].firstMatch
            capture("M42-Series-" + appearance, app)
            scrollUntilVisible(season1Header, in: app)
            XCTAssertTrue(season1Header.waitForExistence(timeout: 6))

            let ep3Row = app.buttons["details.episode.row.1.3"].firstMatch
            if season1Header.value as? String == "Collapsed" {
                season1Header.tap()
            }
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
                XCTAssertEqual(editDateButton.frame.maxX, toggleWatched.frame.maxX, accuracy: 2)
                capture("EpisodeDetails-Date", app)
                let undoBtn = app.buttons["episode_details.undo"].firstMatch
                if undoBtn.waitForExistence(timeout: 5) {
                    undoBtn.tap()
                }
            }

            // Pop back to Series Details and verify Season 1 stayed expanded.
            goBack(in: app)
            XCTAssertTrue(ep3Row.waitForExistence(timeout: 6))

            if appearance == "light" {
                // Verify Favorites includes out-of-library Midnight Harbor and both insights destinations open.
                goBack(in: app)
                let favShortcut = app.buttons["your_bingee.shortcut.favorites"].firstMatch
                scrollUntilVisible(favShortcut, in: app)
                XCTAssertTrue(favShortcut.waitForExistence(timeout: 6))
                favShortcut.tap()
                XCTAssertTrue(app.buttons["collection.item.movie.7"].firstMatch.waitForExistence(timeout: 6))
                goBack(in: app)

                let historyTile = app.buttons["your_bingee.history_tile"].firstMatch
                scrollUntilVisible(historyTile, in: app)
                XCTAssertTrue(historyTile.waitForExistence(timeout: 6))
                historyTile.tap()
                XCTAssertTrue(app.navigationBars["Viewing History"].waitForExistence(timeout: 6))
                goBack(in: app)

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
    func testDashboardAndEpisodeLayout() {
        for large in [false, true] {
            let size = large ? "AccessibilityXL" : "L"
            let app = launchCleanOfflineApp(
                skipOnboarding: true, m33Fixture: true, hideSpoilers: true,
                contentSizeCategory: "UICTContentSizeCategory" + size
            )
            let tab = tabButton(in: app, named: "Your bingee")
            XCTAssertTrue(tab.waitForExistence(timeout: 20))
            tab.tap()
            let series = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
            XCTAssertTrue(series.waitForExistence(timeout: 10))

            let scroll = app.scrollViews.firstMatch
            let breakdown = app.descendants(matching: .any)["Watch time breakdown"].firstMatch
            scrollUntilVisible(breakdown, in: app, maxSwipes: 10)
            XCTAssertEqual(breakdown.value as? String, "Movies 38%, TV Series 62%")
            let movies = app.staticTexts["38%"].firstMatch
            let episodes = app.staticTexts["62%"].firstMatch
            XCTAssertTrue(movies.exists && episodes.exists)
            if large {
                XCTAssertGreaterThan(episodes.frame.minY, movies.frame.maxY)
            } else {
                XCTAssertEqual(episodes.frame.midY, movies.frame.midY, accuracy: 1)
            }
            capture("Dashboard-" + size, app)

            for _ in 0..<10 {
                if series.isHittable { break }
                scroll.swipeDown()
            }
            series.tap()
            let row = app.buttons["details.episode.row.1.4"].firstMatch
            revealRow(row, in: app)
            XCTAssertTrue(row.isHittable)
            XCTAssertTrue(row.label.contains("Spoiler hidden"))
            XCTAssertFalse(row.label.contains("First Snow"))
            let more = app.buttons["details.episode.more.1.4"].firstMatch
            let toggle = app.buttons["details.episode.toggle.1.4"].firstMatch
            for control in [row, more, toggle] {
                XCTAssertGreaterThanOrEqual(control.frame.width, 44)
                XCTAssertGreaterThanOrEqual(control.frame.height, 44)
                XCTAssertFalse(control.label.isEmpty)
            }
            XCTAssertFalse(toggle.isEnabled)
            if large {
                XCTAssertGreaterThanOrEqual(more.frame.minY, row.frame.maxY)
                revealRow(more, in: app)
            }
            XCTAssertTrue(more.isHittable)
            capture("Episodes-" + size, app)
            app.terminate()
        }
    }

    @MainActor
    func testFastScrollingExpandedSeason() {
        let app = launchCleanOfflineApp(skipOnboarding: true, m33Fixture: true)
        let yourBingeeTab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(yourBingeeTab.waitForExistence(timeout: 15))
        yourBingeeTab.tap()

        let series = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 8))
        series.tap()

        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        let header = app.buttons["details.season.header.1"].firstMatch
        for _ in 0..<3 {
            scroll.swipeUp()
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            XCTAssertEqual(header.value as? String, "Expanded")
            scroll.swipeDown()
        }
        scrollUntilVisible(header, in: app)
        header.tap()
        XCTAssertEqual(header.value as? String, "Collapsed")
    }

    @MainActor
    func testM74SeasonCardsAndProgressActions() {
        let app = launchCleanOfflineApp(skipOnboarding: true, m33Fixture: true)
        let yourBingeeTab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(yourBingeeTab.waitForExistence(timeout: 15))
        yourBingeeTab.tap()

        let series = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 8))
        series.tap()

        let season1 = app.descendants(matching: .any)["details.season.header.1"].firstMatch
        let season2 = app.descendants(matching: .any)["details.season.header.2"].firstMatch
        let specials = app.descendants(matching: .any)["details.season.header.0"].firstMatch
        revealRow(season1, in: app)
        XCTAssertTrue(season1.waitForExistence(timeout: 8))
        XCTAssertEqual(season1.value as? String, "Expanded")
        revealRow(season2, in: app)
        XCTAssertEqual(season2.value as? String, "Collapsed")
        revealRow(specials, in: app)
        XCTAssertEqual(specials.value as? String, "Collapsed")
        revealRow(season1, in: app, towardTop: true)
        XCTAssertTrue(app.staticTexts["2 / 3 watched"].firstMatch.waitForExistence(timeout: 5))
        capture("M74-Season-Default-Expanded", app)

        season1.tap()
        XCTAssertEqual(season1.value as? String, "Collapsed")
        capture("M74-Season-Collapsed", app)

        revealRow(specials, in: app)
        specials.tap()
        let specialEpisode = app.buttons["details.episode.row.0.1"].firstMatch
        revealRow(specialEpisode, in: app)
        XCTAssertTrue(specialEpisode.waitForExistence(timeout: 6))
        capture("M74-Specials-Expanded", app)

        revealRow(season1, in: app, towardTop: true)
        season1.tap()
        let episodeToggle = app.buttons["details.episode.toggle.1.3"].firstMatch
        revealRow(episodeToggle, in: app)
        XCTAssertTrue(episodeToggle.waitForExistence(timeout: 6))
        episodeToggle.tap()
        XCTAssertTrue(app.staticTexts["3 / 3 watched"].firstMatch.waitForExistence(timeout: 6))
        capture("M74-Episode-Marked-Watched", app)
        episodeToggle.tap()
        XCTAssertTrue(app.staticTexts["2 / 3 watched"].firstMatch.waitForExistence(timeout: 6))
        capture("M74-Episode-Marked-Unwatched", app)

        let seasonMenu = app.buttons["details.season.menu.1"].firstMatch
        revealRow(seasonMenu, in: app, towardTop: true)
        seasonMenu.tap()
        let markSeasonWatched = app.buttons["Mark season watched"].firstMatch
        XCTAssertTrue(markSeasonWatched.waitForExistence(timeout: 5))
        markSeasonWatched.tap()
        let confirmWatched = app.buttons.matching(
            NSPredicate(format: "label == %@", "Mark season watched")
        ).firstMatch
        XCTAssertTrue(confirmWatched.waitForExistence(timeout: 5))
        confirmWatched.tap()
        XCTAssertTrue(app.staticTexts["3 / 3 watched"].firstMatch.waitForExistence(timeout: 6))
        capture("M74-Season-Marked-Watched", app)

        revealRow(seasonMenu, in: app, towardTop: true)
        seasonMenu.tap()
        let markSeasonUnwatched = app.buttons["Mark season unwatched"].firstMatch
        XCTAssertTrue(markSeasonUnwatched.waitForExistence(timeout: 5))
        markSeasonUnwatched.tap()
        let confirmUnwatched = app.buttons.matching(
            NSPredicate(format: "label == %@", "Mark season unwatched")
        ).firstMatch
        XCTAssertTrue(confirmUnwatched.waitForExistence(timeout: 5))
        confirmUnwatched.tap()
        XCTAssertTrue(app.staticTexts["0 / 3 watched"].firstMatch.waitForExistence(timeout: 6))
        capture("M74-Season-Marked-Unwatched", app)

        let futureToggle = app.buttons["details.episode.toggle.1.4"].firstMatch
        revealRow(futureToggle, in: app)
        XCTAssertTrue(futureToggle.waitForExistence(timeout: 6))
        XCTAssertFalse(futureToggle.isEnabled)
        let lastEpisodeRow = app.buttons["details.episode.row.1.4"].firstMatch
        revealRow(lastEpisodeRow, in: app)
        XCTAssertTrue(lastEpisodeRow.waitForExistence(timeout: 6))
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 5))
        XCTAssertTrue(lastEpisodeRow.isHittable)
        XCTAssertLessThanOrEqual(lastEpisodeRow.frame.maxY, tabBar.frame.minY)
        capture("M74-Last-Episode-Above-Tab-Bar", app)
        app.terminate()
    }

    /// The fixture stores a completion without the viewings that produced it, as a restored backup does (D-10).
    @MainActor
    func testCompletionOfUnknownOriginNeedsAnExplicitRemoval() {
        let app = launchCleanOfflineApp(skipOnboarding: true, m33Fixture: true)
        let tab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let watched = app.buttons["your_bingee.shortcut.watched"].firstMatch
        XCTAssertTrue(watched.waitForExistence(timeout: 8))
        watched.tap()
        let series = app.buttons["collection.item.tvSeries.2"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 8))
        series.tap()
        let date = app.staticTexts["details.series.completion_date"].firstMatch
        let remove = app.buttons["details.series.remove_completion"].firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 8))
        let original = date.label
        XCTAssertFalse(remove.exists)

        let season = app.descendants(matching: .any)["details.season.header.1"].firstMatch
        revealRow(season, in: app)
        if season.value as? String == "Collapsed" { season.tap() }
        let toggle = app.buttons["details.episode.toggle.1.2"].firstMatch
        revealRow(toggle, in: app)
        toggle.tap()
        XCTAssertTrue(app.staticTexts["1 / 2 watched"].firstMatch.waitForExistence(timeout: 6))
        revealRow(remove, in: app, towardTop: true)
        XCTAssertTrue(remove.waitForExistence(timeout: 6))
        XCTAssertEqual(date.label, original)
        capture("Series-Historical-Completion", app)

        remove.tap()
        let confirm = app.buttons.matching(NSPredicate(
            format: "label == 'Remove completion' AND identifier != 'details.series.remove_completion'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        capture("Series-Remove-Completion", app)
        confirm.tap()
        XCTAssertTrue(date.waitForNonExistence(timeout: 6))
        XCTAssertFalse(remove.exists)
        revealRow(toggle, in: app)
        XCTAssertTrue(app.staticTexts["1 / 2 watched"].firstMatch.exists)
    }

    @MainActor
    func testAuditSecondaryTargetAndRotation() throws {
        let app = launchCleanOfflineApp(skipOnboarding: true, m33Fixture: true)
        let tab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let link = app.descendants(matching: .any)["your_bingee.watching.see_all"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(link.frame.width, 44)
        XCTAssertGreaterThanOrEqual(link.frame.height, 44)
        // Only the iPad target supports landscape.
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertLessThan(app.frame.width, app.frame.height)
            XCTAssertTrue(link.isHittable)
            return
        }
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original }
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight] {
            device.orientation = orientation
            let landscape = XCTNSPredicateExpectation(
                predicate: NSPredicate { _, _ in
                    MainActor.assumeIsolated { app.frame.width > app.frame.height }
                }, object: app
            )
            wait(for: [landscape], timeout: 8)
            scrollUntilVisible(link, in: app)
            XCTAssertTrue(link.isHittable)
        }
    }

    @MainActor
    func testDetailHeaderScreenshotsAndRatingsWithoutBackdrop() {
        let app = launchCleanOfflineApp(skipOnboarding: true, m33Fixture: true)
        let yourBingeeTab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(yourBingeeTab.waitForExistence(timeout: 20))
        yourBingeeTab.tap()

        let watchedShortcut = app.buttons["your_bingee.shortcut.watched"].firstMatch
        XCTAssertTrue(watchedShortcut.waitForExistence(timeout: 12))
        watchedShortcut.tap()
        let movie = app.buttons["collection.item.movie.5"].firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 12))
        movie.tap()
        XCTAssertTrue(app.buttons["details.movie.toggle_watched"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "details.status_badge").count, 1)
        let movieNavBar = app.navigationBars.firstMatch
        let movieTitle = app.staticTexts["The Glass Observatory"].firstMatch
        XCTAssertTrue(movieTitle.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(movieTitle.frame.minY, movieNavBar.frame.maxY)
        capture("DetailHeader-Movie-NoBackdrop", app)

        let savedRatingButton = app.buttons["details.rating"].firstMatch
        savedRatingButton.tap()
        let savedRatingSlider = app.sliders["rating.slider"].firstMatch
        XCTAssertTrue(savedRatingSlider.waitForExistence(timeout: 8))
        XCTAssertEqual(savedRatingSlider.value as? String, "9 out of 10")
        app.buttons["rating.cancel"].firstMatch.tap()

        goBack(in: app)
        XCTAssertTrue(app.buttons["collection.item.movie.5"].firstMatch.waitForExistence(timeout: 12))
        goBack(in: app)
        XCTAssertTrue(watchedShortcut.waitForExistence(timeout: 12))

        let watchLaterShortcut = app.buttons["your_bingee.shortcut.watchLater"].firstMatch
        scrollUntilVisible(watchLaterShortcut, in: app, maxSwipes: 3)
        XCTAssertTrue(watchLaterShortcut.waitForExistence(timeout: 12))
        watchLaterShortcut.tap()
        let unratedMovie = app.buttons["collection.item.movie.6"].firstMatch
        XCTAssertTrue(unratedMovie.waitForExistence(timeout: 12))
        unratedMovie.tap()
        let rateButton = app.buttons["details.rating"].firstMatch
        XCTAssertTrue(rateButton.waitForExistence(timeout: 12))
        rateButton.tap()
        let newRatingSlider = app.sliders["rating.slider"].firstMatch
        XCTAssertTrue(newRatingSlider.waitForExistence(timeout: 8))
        XCTAssertEqual(newRatingSlider.value as? String, "5 out of 10")
        app.buttons["rating.cancel"].firstMatch.tap()
        XCTAssertEqual(rateButton.label, "Rate this title")

        goBack(in: app)
        XCTAssertTrue(unratedMovie.waitForExistence(timeout: 12))
        goBack(in: app)
        XCTAssertTrue(watchedShortcut.waitForExistence(timeout: 12))

        let series = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 12))
        series.tap()
        XCTAssertTrue(app.buttons["details.favorite"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "details.status_badge").count, 1)
        let seriesNavBar = app.navigationBars.firstMatch
        let seriesBadge = app.descendants(matching: .any).matching(identifier: "details.status_badge").firstMatch
        XCTAssertGreaterThanOrEqual(seriesBadge.frame.minY, seriesNavBar.frame.maxY)
        capture("DetailHeader-Series-NoBackdrop", app)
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
        let watched = app.buttons["your_bingee.shortcut.watched"].firstMatch
        scrollUntilVisible(watched, in: app)
        XCTAssertTrue(watched.waitForExistence(timeout: 8))
        capture("LargeType-YourBingee", app)

        // Open Northbound and expand Season 1: watched E1 title visible, unwatched E3 title hidden!
        let northboundPreview = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
        if !northboundPreview.isHittable { app.swipeDown() }
        XCTAssertTrue(northboundPreview.waitForExistence(timeout: 6))
        northboundPreview.tap()

        let season1Header = app.descendants(matching: .any)["details.season.header.1"].firstMatch
        scrollUntilVisible(season1Header, in: app)
        XCTAssertTrue(season1Header.waitForExistence(timeout: 6))
        if season1Header.value as? String == "Collapsed" { season1Header.tap() }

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
        // Stage the synthetic v4 parity fixture for the native restore flow.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let androidFullURL = repoRoot
            .appendingPathComponent("BingeeTests/Fixtures/parity-v4.json")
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
        goBack(in: app)

        // Open About and verify TMDB attribution & branding.
        let aboutRow = app.buttons["settings.row.about"].firstMatch
        XCTAssertTrue(aboutRow.waitForExistence(timeout: 5))
        aboutRow.tap()
        XCTAssertTrue(app.navigationBars["About bingee"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "TMDB API")).firstMatch.waitForExistence(timeout: 5)
        )
        goBack(in: app)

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
        let restoreButton = app.buttons[BingeeAccessibilityID.restoreButton].firstMatch
        XCTAssertTrue(app.navigationBars["Import preview"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Version 1"].exists)
        capture("Backup-Preview-light", app)

        // Scroll to Restore button and trigger explicit destructive confirmation dialog
        scrollUntilVisible(restoreButton, in: app, maxSwipes: 6)
        XCTAssertTrue(restoreButton.waitForExistence(timeout: 5))
        restoreButton.tap()

        let confirmReplace = app.buttons["backup.preview.confirm_replace"].firstMatch
        XCTAssertTrue(confirmReplace.waitForExistence(timeout: 6))
        capture("Backup-Confirmation-light", app)

        // Confirm atomic restore -> navigation resets to Home, local language & spoiler preferences
        // apply immediately, and the Restore Complete sheet is presented cleanly.
        confirmReplace.tap()
        let doneButton = app.buttons["backup.result.done"].firstMatch
        XCTAssertTrue(doneButton.waitForExistence(timeout: 60))
        capture("Backup-RestoreResult-light", app)

        scrollUntilVisible(doneButton, in: app, maxSwipes: 3)
        doneButton.tap()

        // Verify navigation reset to Home tab and immediate offline rendering of restored Android data
        // (the local language stays English).
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["home.mark"].exists)
        XCTAssertFalse(app.staticTexts["Titolo episodio nascosto"].exists)
        capture("Backup-RestoredHome-en-light", app)
        app.terminate()
    }

    @MainActor
    func testItalianPreviewExactTimeAndCancel() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("BingeeTests/Fixtures/parity-v4.json")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        try FileManager.default.copyItem(at: fixture, to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let app = launchCleanOfflineApp(language: "it", locale: "it_IT", skipOnboarding: true,
                                       m34BackupFile: file.path)
        let restore = app.buttons["home.restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 15))
        restore.tap()
        let load = app.buttons["backup.uitest.load_file"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        load.tap()
        XCTAssertTrue(app.staticTexts["Versione 1"].waitForExistence(timeout: 15))
        app.descendants(matching: .any)["backup.preview.exported"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2026-06-02T00:00:00Z"].waitForExistence(timeout: 5))
        capture("Preview-Italian", app)
        app.buttons["backup.preview.cancel"].firstMatch.tap()
        XCTAssertTrue(load.waitForExistence(timeout: 10))
    }

    @MainActor
    private func restoreFromHome(_ app: XCUIApplication) {
        let restore = app.buttons["home.restore"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 20))
        restore.tap()
        let load = app.buttons["backup.uitest.load_file"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        load.tap()
        XCTAssertTrue(app.staticTexts["Version 1"].waitForExistence(timeout: 10))
        let confirm = app.buttons[BingeeAccessibilityID.restoreButton].firstMatch
        scrollUntilVisible(confirm, in: app, maxSwipes: 6)
        confirm.tap()
        app.buttons["backup.preview.confirm_replace"].firstMatch.tap()
        let done = app.buttons["backup.result.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 60))
    }

    @MainActor
    func testSaveBackupToFiles() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let json = #"""
        {"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-03-01T00:00:00Z",
         "movies":[{"tmdbId":1,"title":"Synthetic","addedAt":"2026-02-01T00:00:00Z"}],"series":[],"lists":[]}
        """#
        try Data(json.utf8).write(to: file)
        let app = launchCleanOfflineApp(skipOnboarding: true, m34BackupFile: file.path)
        restoreFromHome(app)
        app.buttons["backup.result.done"].firstMatch.tap()
        tabButton(in: app, named: "Your bingee").tap()
        app.buttons["your_bingee.settings_button"].firstMatch.tap()
        app.buttons["settings.row.backup"].firstMatch.tap()
        let export = app.buttons["backup.export.files"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        export.tap()
        // Without a suggested file name, SwiftUI ended the app here instead of opening the picker.
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30))
        save.tap()
        let replace = app.buttons["Replace"].firstMatch
        if replace.waitForExistence(timeout: 3) { replace.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["backup.success_banner"].firstMatch.waitForExistence(timeout: 20))

        export.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 30))
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'bingee-backup-'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        capture("Backup-Files-Picker", app)
    }

    @MainActor
    func testListOnlyRestoreDoesNotOfferTMDB() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let json = #"""
        {"formatId":"bingee-backup","schemaVersion":4,"exportedAt":"2026-03-01T00:00:00Z",
         "movies":[{"tmdbId":1,"title":"Synthetic"}],"series":[],
         "lists":[{"id":"00000000-0000-4000-8000-000000000001","name":"Synthetic","items":[{"type":"MOVIE","tmdbId":1}]}]}
        """#
        try Data(json.utf8).write(to: file)
        let app = launchCleanOfflineApp(skipOnboarding: true, m34BackupFile: file.path)
        restoreFromHome(app)
        let lists = app.descendants(matching: .any)["backup.result.lists"].firstMatch
        scrollUntilVisible(lists, in: app)
        XCTAssertTrue(lists.exists)
        XCTAssertFalse(app.descendants(matching: .any)["backup.result.connect"].firstMatch.exists)
        XCTAssertFalse(app.buttons["backup.result.update"].firstMatch.exists)
    }

    @MainActor
    func testOfflineV4PreviewRestoreAndExport() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("BingeeTests/Fixtures/BackupV4/valid-full.json")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("input.json")
        let output = folder.appendingPathComponent("output.json")
        try FileManager.default.copyItem(at: fixture, to: input)
        let app = launchCleanOfflineApp(skipOnboarding: true, m34BackupFile: input.path, m35ExportFile: output.path)
        restoreFromHome(app)
        let done = app.buttons["backup.result.done"].firstMatch
        // Without a token the result explains the missing posters and leads to the TMDB settings.
        XCTAssertTrue(app.descendants(matching: .any)["backup.result.connect"].firstMatch.waitForExistence(timeout: 5))
        capture("Restore-Result", app)
        let lists = app.descendants(matching: .any)["backup.result.lists"].firstMatch
        scrollUntilVisible(lists, in: app)
        XCTAssertTrue(lists.exists)
        done.tap()
        tabButton(in: app, named: "Your bingee").tap()
        app.buttons["your_bingee.settings_button"].firstMatch.tap()
        app.buttons["settings.row.backup"].firstMatch.tap()
        let export = app.buttons["backup.uitest.export_file"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        export.tap()
        XCTAssertTrue(app.descendants(matching: .any)["backup.success_banner"].firstMatch.waitForExistence(timeout: 15))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, 4)
        let movies = try XCTUnwrap(json["movies"] as? [[String: Any]])
        XCTAssertEqual(movies.count, 2)
        XCTAssertEqual(movies.first { $0["tmdbId"] as? Int == 1399 }?["watchedAt"] as? String,
                       "2026-02-02T03:04:05.123456Z")
        let automatic = app.switches["backup.automatic.toggle"].firstMatch
        scrollUntilVisible(automatic, in: app)
        XCTAssertTrue(automatic.exists)
        XCTAssertFalse(app.buttons["backup.import.automatic"].exists)
        automatic.switches.firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["backup.automatic.frequency"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["backup.import.automatic"].waitForExistence(timeout: 10))
        let latest = app.descendants(matching: .any)["backup.automatic.latest"].firstMatch
        scrollUntilVisible(latest, in: app)
        XCTAssertTrue(latest.exists)
        capture("Automatic-Backup", app)
    }

    @MainActor
    func testAuditOnboardingRestore() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("BingeeTests/Fixtures/parity-v4.json")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        try FileManager.default.copyItem(at: fixture, to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let app = launchCleanOfflineApp(m34BackupFile: file.path)
        let restore = app.buttons["onboarding.restore_backup"].firstMatch
        for attempt in 1...2 {
            XCTAssertTrue(restore.waitForExistence(timeout: 20))
            scrollUntilVisible(restore, in: app)
            restore.tap()
            if attempt == 1 {
                let close = app.buttons["onboarding.restore.done"].firstMatch
                XCTAssertTrue(close.waitForExistence(timeout: 8))
                close.tap()
            }
        }
        let load = app.buttons["backup.uitest.load_file"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        load.tap()
        let confirm = app.buttons[BingeeAccessibilityID.restoreButton].firstMatch
        XCTAssertTrue(app.navigationBars["Import preview"].waitForExistence(timeout: 15))
        scrollUntilVisible(confirm, in: app, maxSwipes: 6)
        XCTAssertTrue(confirm.isHittable)
        confirm.tap()
        app.buttons["backup.preview.confirm_replace"].firstMatch.tap()
        let done = app.buttons["backup.result.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 60))
        done.tap()
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 15))
        XCTAssertFalse(restore.exists)
    }

    @MainActor
    func testM35EndToEndOfflineBackupJourney() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let androidFullURL = repoRoot
            .appendingPathComponent("BingeeTests/Fixtures/parity-v4.json")
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bingee-m35-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let stagedBackupURL = tempDir.appendingPathComponent("valid-full.json")
        let exportOutputURL = tempDir.appendingPathComponent("m35-export.json")
        try FileManager.default.copyItem(at: androidFullURL, to: stagedBackupURL)

        let app = launchCleanOfflineApp(
            appearance: nil,
            skipOnboarding: false,
            m34BackupFile: stagedBackupURL.path,
            m35ExportFile: exportOutputURL.path
        )

        // 1-2. Fresh install -> skip credentials -> offline shell
        let continueOffline = app.buttons["onboarding.continue_offline"].firstMatch
        XCTAssertTrue(continueOffline.waitForExistence(timeout: 8))
        continueOffline.tap()
        XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 8))

        // 3-5. Settings -> Backup & Restore -> preview -> confirm replace
        tabButton(in: app, named: "Your bingee").tap()
        app.buttons["your_bingee.settings_button"].firstMatch.tap()
        app.buttons["settings.row.backup"].firstMatch.tap()
        let loadBtn = app.buttons["backup.uitest.load_file"].firstMatch
        XCTAssertTrue(loadBtn.waitForExistence(timeout: 8))
        loadBtn.tap()
        let replaceBtn = app.buttons[BingeeAccessibilityID.restoreButton].firstMatch
        scrollUntilVisible(replaceBtn, in: app, maxSwipes: 4)
        XCTAssertTrue(replaceBtn.waitForExistence(timeout: 8))
        replaceBtn.tap()
        let confirmReplace = app.buttons["backup.preview.confirm_replace"].firstMatch
        XCTAssertTrue(confirmReplace.waitForExistence(timeout: 6))
        confirmReplace.tap()
        let doneBtn = app.buttons["backup.result.done"].firstMatch
        XCTAssertTrue(doneBtn.waitForExistence(timeout: 60))
        scrollUntilVisible(doneBtn, in: app, maxSwipes: 3)
        doneBtn.tap()

        // A v4 backup has no unwatched episode cache. Edit the restored favorite offline.
        XCTAssertFalse(app.buttons["home.mark"].exists)
        tabButton(in: app, named: "Your bingee").tap()
        let favShortcut = app.buttons["your_bingee.shortcut.favorites"].firstMatch
        scrollUntilVisible(favShortcut, in: app, maxSwipes: 4)
        XCTAssertTrue(favShortcut.waitForExistence(timeout: 8))
        favShortcut.tap()
        let luceItem = app.buttons["collection.item.movie.1399"].firstMatch
        XCTAssertTrue(luceItem.waitForExistence(timeout: 8))
        luceItem.tap()
        let addBtn = app.buttons["details.add_to_library"].firstMatch
        XCTAssertTrue(addBtn.waitForExistence(timeout: 8))
        addBtn.tap()
        XCTAssertTrue(app.buttons["details.remove_from_library"].firstMatch.waitForExistence(timeout: 8))
        app.buttons["details.rating"].firstMatch.tap()
        let ratingSlider = app.sliders["rating.slider"].firstMatch
        XCTAssertTrue(ratingSlider.waitForExistence(timeout: 5))
        // Start away from the endpoint so the gesture from 9 to 10 isn't a tiny drag.
        XCTAssertEqual(ratingSlider.value as? String, "9 out of 10")
        ratingSlider.adjust(toNormalizedSliderPosition: 0.0)
        ratingSlider.adjust(toNormalizedSliderPosition: 1.0)
        XCTAssertEqual(ratingSlider.value as? String, "10 out of 10")
        app.buttons["rating.save"].firstMatch.tap()
        XCTAssertTrue(app.buttons["details.rating"].firstMatch.waitForExistence(timeout: 6))

        // 8-9. Switch Theme/Language/Spoilers live
        goBack(in: app)
        XCTAssertTrue(luceItem.waitForExistence(timeout: 8))
        goBack(in: app)
        app.buttons["your_bingee.settings_button"].firstMatch.tap()
        app.buttons["settings.row.appearance"].firstMatch.tap()
        app.buttons["settings.appearance.theme"].firstMatch.tap()
        app.buttons["Light"].firstMatch.tap()
        app.buttons["settings.appearance.language"].firstMatch.tap()
        app.buttons["Italiano"].firstMatch.tap()
        let spoilersToggle = app.switches["settings.appearance.spoilers"].firstMatch
        XCTAssertTrue(spoilersToggle.waitForExistence(timeout: 6))
        spoilersToggle.tap()
        goBack(in: app)

        // 10-11. Export JSON v4 backup & verify facts
        let backupRowEN = app.buttons["settings.row.backup"].firstMatch
        XCTAssertTrue(backupRowEN.waitForExistence(timeout: 6))
        backupRowEN.tap()
        let exportTestBtn = app.buttons["backup.uitest.export_file"].firstMatch
        XCTAssertTrue(exportTestBtn.waitForExistence(timeout: 6))
        exportTestBtn.tap()
        XCTAssertTrue(app.descendants(matching: .any)["backup.success_banner"].firstMatch.waitForExistence(timeout: 8))

        let exportedData = try Data(contentsOf: exportOutputURL)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: exportedData) as? [String: Any])
        XCTAssertEqual(root["schemaVersion"] as? Int, 4)
        XCTAssertNil(root["preferences"])
        for (kind, expected) in [("movies", 10), ("series", 7)] {
            let titles = try XCTUnwrap(root[kind] as? [[String: Any]])
            let matching = titles.filter { $0["tmdbId"] as? Int == 1399 }
            XCTAssertEqual(matching.count, 1)
            let rating = try XCTUnwrap(matching.first?["rating"] as? [String: Any])
            XCTAssertEqual(rating["value"] as? Int, expected)
        }
        let exportedText = try XCTUnwrap(String(data: exportedData, encoding: .utf8))
        XCTAssertTrue(exportedText.contains("Luce 東京 🎬"))
        XCTAssertTrue(exportedText.contains("2026-05-31"))
        XCTAssertTrue(exportedText.contains("2026-06-01T12:00:00.125001009Z"))
        app.terminate()
    }

    @MainActor
    private func pullToRefresh(_ app: XCUIApplication) {
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 20))
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.26))
            .press(forDuration: 0.1, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.91)),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    @MainActor
    func testSeriesMembershipWithProgress() {
        let app = launchCleanOfflineApp(skipOnboarding: true, m33Fixture: true)
        let tab = tabButton(in: app, named: "Your bingee")
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let series = app.buttons["your_bingee.preview.tvSeries.1"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 10))
        series.tap()
        let abandon = app.buttons["details.series.abandon"].firstMatch
        XCTAssertTrue(abandon.waitForExistence(timeout: 10))
        capture("Series-member", app)
        abandon.tap()
        app.sheets.buttons["Abandon series"].firstMatch.tap()
        let resume = app.buttons["details.series.resume"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        resume.tap()
        XCTAssertTrue(abandon.waitForExistence(timeout: 8))
        let remove = app.buttons["details.remove_from_library"].firstMatch
        XCTAssertEqual(remove.label, "Remove from My Collection")
        remove.tap()
        app.sheets.buttons["Remove from My Collection"].firstMatch.tap()
        let add = app.buttons["details.add_to_library"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        XCTAssertEqual(add.label, "Add to My Collection")
        capture("Series-readd", app)
        add.tap()
        XCTAssertTrue(abandon.waitForExistence(timeout: 8))
        goBack(in: app)
        XCTAssertTrue(series.waitForExistence(timeout: 8))
    }

    @MainActor
    func testPolishAppearance() {
        continueAfterFailure = false
        let app = launchCleanOfflineApp(appearance: nil, skipOnboarding: true, fixture: true,
                                        contentSizeCategory: "UICTContentSizeCategoryL", m41SearchFixture: true)
        XCTAssertTrue(app.buttons["discover.movie.1399"].firstMatch.waitForExistence(timeout: 45))
        tabButton(in: app, named: "Your bingee").tap()
        app.buttons["your_bingee.settings_button"].firstMatch.tap()
        app.buttons["settings.row.appearance"].firstMatch.tap()
        let picker = app.buttons["settings.appearance.theme"].firstMatch
        for name in ["Light", "System", "Midnight", "Dark"] {
            picker.tap()
            let option = app.buttons[name].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            if name == "Dark" { capture("Themes", app) }
            option.tap()
            if name == "Midnight" || name == "Dark" {
                tabButton(in: app, named: "Home").tap()
                capture("Home-" + name, app)
                tabButton(in: app, named: "Your bingee").tap()
            }
        }
        let slider = app.sliders["settings.appearance.text_size"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        let sizes = ["Compact", "System Dynamic Type", "Default", "Large", "Extra Large", "Accessibility Large"]
        // A normalized adjustment can overshoot into Accessibility Large and move the
        // slider offscreen. Drag once between detents, excluding the two A labels.
        func selectSize(_ index: Int) {
            scrollUntilVisible(slider, in: app)
            XCTAssertTrue(slider.isHittable)
            guard let value = slider.value as? String, let current = sizes.firstIndex(of: value) else {
                return XCTFail("Unknown text size")
            }
            let origin = slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            let step = (slider.frame.width - 35 - 46) / 5
            let start = origin.withOffset(CGVector(dx: 35 + CGFloat(current) * step, dy: 0))
            let end = origin.withOffset(CGVector(dx: 35 + CGFloat(index) * step, dy: 0))
            start.press(forDuration: 0.3, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
            XCTAssertEqual(slider.value as? String, sizes[index])
            XCTAssertTrue(app.staticTexts[sizes[index]].firstMatch.waitForExistence(timeout: 5))
        }
        XCTAssertEqual(slider.value as? String, sizes[1])
        for index in sizes.indices {
            selectSize(index)
            capture("Size-\(index)", app)
        }
        selectSize(1)
        tabButton(in: app, named: "Home").tap()
        for kind in ["movie", "tvSeries"] {
            let item = app.buttons["discover.\(kind).1399"].firstMatch
            scrollUntilVisible(item, in: app)
            item.tap()
            XCTAssertTrue(app.staticTexts["metadata.status"].firstMatch.waitForExistence(timeout: 15))
            capture("Details-" + kind, app)
            goBack(in: app)
            XCTAssertTrue(item.waitForExistence(timeout: 10))
        }
    }

    @MainActor
    func testPolishTitles() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true, m41SearchFixture: true)
        XCTAssertTrue(app.buttons["discover.movie.1399"].firstMatch.waitForExistence(timeout: 45))
        for (name, title) in [("Home", "bingee"), ("Your", "Your bingee"), ("About", "About bingee")] {
            if name == "Your" { tabButton(in: app, named: title).tap() }
            if name == "About" {
                app.buttons["your_bingee.settings_button"].firstMatch.tap()
                let about = app.buttons["settings.row.about"].firstMatch
                XCTAssertTrue(about.waitForExistence(timeout: 10))
                about.tap()
            }
            let bar = app.navigationBars[title].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 10))
            capture(name + "-top", app)
            app.swipeUp()
            XCTAssertTrue(bar.exists)
            capture(name + "-scrolled", app)
        }
    }

    @MainActor
    func testM62ForegroundCalendarRefresh() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true, m41SearchFixture: true,
                                       m62BackgroundFixture: true)
        let bell = app.buttons["home.bell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 40))
        let timestamp = app.staticTexts["calendar.timestamp"].firstMatch
        XCTAssertTrue(timestamp.waitForExistence(timeout: 45))
        let previous = timestamp.label
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(timestamp.waitForExistence(timeout: 20))
        XCTAssertEqual(timestamp.label, previous)
        pullToRefresh(app)
        let completed = app.staticTexts.matching(NSPredicate(
            format: "identifier IN %@", ["calendar.success", "calendar.partial"]
        )).firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 45))
    }

    @MainActor
    func testM44Calendar() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true, m41SearchFixture: true)
        let button = app.buttons["home.bell"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 40))
        XCTAssertFalse(app.buttons["home.refresh"].exists)
        pullToRefresh(app)
        let status = app.staticTexts.matching(NSPredicate(
            format: "identifier IN %@", ["calendar.progress", "calendar.success"]
        )).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 12))
        if status.identifier == "calendar.progress" { capture("M44-Progress", app) }
        XCTAssertTrue(app.staticTexts["calendar.success"].firstMatch.waitForExistence(timeout: 45))
        XCTAssertTrue(app.staticTexts["calendar.timestamp"].firstMatch.waitForExistence(timeout: 8))
        capture("M44-Success", app)
        pullToRefresh(app)
        XCTAssertTrue(app.staticTexts["calendar.partial"].firstMatch.waitForExistence(timeout: 40))
        capture("M44-Partial", app)
        app.terminate()
        let offline = launchCleanOfflineApp(language: "it", locale: "it_IT", appearance: "dark",
            skipOnboarding: true, fixture: true, m41SearchFixture: true, m41NoToken: true)
        XCTAssertTrue(offline.staticTexts["home.offline_badge"].firstMatch.waitForExistence(timeout: 40))
        let bell = offline.buttons["home.bell"].firstMatch
        XCTAssertTrue(bell.waitForExistence(timeout: 40))
        pullToRefresh(offline)
        XCTAssertTrue(offline.staticTexts["calendar.missingCredentials"].firstMatch.waitForExistence(timeout: 15))
        capture("M44-Credentials", offline)
        offline.terminate()
    }

    @MainActor
    func testProviderWaitAllowsOneConfirmedAttempt() {
        for (language, locale, cancel, once, text) in [
            ("en", "en_US", "Cancel", "Try once", "limiting requests"),
            ("it", "it_IT", "Annulla", "Prova una volta", "limitando le richieste")
        ] {
            let app = launchCleanOfflineApp(language: language, locale: locale, skipOnboarding: true, fixture: true,
                                            m41SearchFixture: true, providerWaitFixture: true)
            XCTAssertTrue(app.buttons["home.bell"].firstMatch.waitForExistence(timeout: 40))
            pullToRefresh(app)
            let notice = app.staticTexts["provider.wait"].firstMatch
            XCTAssertTrue(notice.waitForExistence(timeout: 20))
            XCTAssertTrue(notice.label.contains(text), notice.label)
            XCTAssertFalse(app.buttons["calendar.retry"].exists)
            capture("ProviderWait-\(language)", app)

            let attempt = app.buttons["provider.wait.attempt"].firstMatch
            attempt.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 8))
            capture("ProviderWait-Confirm-\(language)", app)
            alert.buttons[cancel].tap()
            XCTAssertTrue(notice.exists)

            attempt.tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 8))
            alert.buttons[once].tap()
            XCTAssertTrue(notice.waitForNonExistence(timeout: 30))
            let completed = app.staticTexts.matching(NSPredicate(
                format: "identifier IN %@", ["calendar.success", "calendar.partial"]
            )).firstMatch
            XCTAssertTrue(completed.waitForExistence(timeout: 45))
            app.terminate()
        }
    }

    @MainActor
    func testM43RemoteDetails() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true, m41SearchFixture: true)
        let movie = app.buttons["discover.movie.1399"].firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 45))
        scrollUntilVisible(movie, in: app)
        movie.tap()
        let status = app.staticTexts["metadata.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        capture("M43-Movie", app)
        let favorite = app.buttons["details.favorite"].firstMatch
        XCTAssertTrue(favorite.waitForExistence(timeout: 5))
        favorite.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'On'"), object: favorite)
        wait(for: [selected], timeout: 5)
        XCTAssertFalse(app.buttons["details.more_menu"].exists)
        XCTAssertTrue(app.buttons["details.rating"].firstMatch.exists)
        XCTAssertTrue(app.buttons["details.favorite"].firstMatch.exists)
        XCTAssertEqual(app.buttons["details.add_to_library"].firstMatch.label, "Add to Watch Later")
        XCTAssertFalse(app.buttons["metadata.refresh"].exists)
        XCTAssertFalse(app.buttons["details.header.favorite"].exists)
        pullToRefresh(app)
        XCTAssertTrue(app.buttons["metadata.retry"].firstMatch.waitForExistence(timeout: 16))
        XCTAssertEqual(favorite.value as? String, "On")
        XCTAssertTrue(status.exists)
        capture("M43-Offline", app)
        goBack(in: app)
        let series = app.buttons["discover.tvSeries.1399"].firstMatch
        scrollUntilVisible(series, in: app)
        series.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["metadata.seasons"].firstMatch.label, "1 season")
        XCTAssertEqual(app.staticTexts["metadata.episodes"].firstMatch.label, "2 episodes")
        capture("M43-Series", app)
        XCTAssertFalse(app.buttons["details.more_menu"].exists)
        XCTAssertTrue(app.buttons["details.rating"].firstMatch.exists)
        XCTAssertTrue(app.buttons["details.favorite"].firstMatch.exists)
        XCTAssertEqual(app.buttons["details.add_to_library"].firstMatch.label, "Add to Watch Later")
        XCTAssertFalse(app.buttons["metadata.refresh"].exists)
        XCTAssertFalse(app.buttons["details.header.favorite"].exists)
        let header = app.descendants(matching: .any)["details.season.header.1"].firstMatch
        scrollUntilVisible(header, in: app)
        header.tap()
        capture("M43-Loading", app)
        let retry = app.buttons["metadata.retry"].firstMatch
        scrollUntilVisible(retry, in: app)
        XCTAssertTrue(retry.waitForExistence(timeout: 20))
        capture("M43-Retry", app)
        retry.tap()
        let episode = app.descendants(matching: .any)["details.episode.row.1.1"].firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 10))
        scrollUntilVisible(episode, in: app)
        capture("M43-Episodes", app)
    }

    @MainActor
    func testMissingViewingDateStaysBesideItsButton() {
        for (language, locale, text) in [("en", "en_US", "No date"), ("it", "it_IT", "Senza data")] {
            let app = launchCleanOfflineApp(language: language, locale: locale, skipOnboarding: true,
                                            fixture: true, m41SearchFixture: true)
            let movie = app.buttons["discover.movie.1399"].firstMatch
            XCTAssertTrue(movie.waitForExistence(timeout: 45))
            scrollUntilVisible(movie, in: app)
            movie.tap()
            let setDate = app.buttons["details.movie.edit_date"].firstMatch
            XCTAssertTrue(setDate.waitForExistence(timeout: 15))
            scrollUntilVisible(setDate, in: app)
            let missing = app.staticTexts[text].firstMatch
            XCTAssertTrue(missing.exists)
            XCTAssertEqual(missing.frame.midY, setDate.frame.midY, accuracy: 2)
            XCTAssertLessThan(missing.frame.maxX, setDate.frame.minX)
            capture("MissingDate-" + language, app)
            app.terminate()
        }
    }

    @MainActor
    func testM42Discover() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true, m41SearchFixture: true)
        let movie = app.buttons["discover.movie.1399"].firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 45))
        capture("M42-Home", app)
        let series = app.buttons["discover.tvSeries.1399"].firstMatch
        XCTAssertTrue(series.waitForExistence(timeout: 30))
        scrollUntilVisible(series, in: app)
        XCTAssertTrue(series.isHittable)
        XCTAssertTrue(movie.isHittable)
        XCTAssertTrue(app.staticTexts["Discover TV Series"].exists)
        capture("M42-Discover", app)
        let addButtons = ["The Northern Passage", "Dune", "Dune: Part Two"].map {
            app.buttons["Add \($0) to My Collection"].firstMatch
        }
        for button in addButtons {
            XCTAssertTrue(button.exists)
            XCTAssertEqual(button.frame.minY, addButtons[0].frame.minY, accuracy: 1)
        }
        movie.tap()
        XCTAssertTrue(app.staticTexts["The Northern Passage"].firstMatch.waitForExistence(timeout: 8))
        capture("M42-Preview", app)
    }

    @MainActor
    func testMidnightTabs() {
        let app = launchCleanOfflineApp(appearance: "dark", skipOnboarding: true, fixture: true)
        XCTAssertTrue(app.buttons["home.mark"].firstMatch.waitForExistence(timeout: 20))
        capture("Cold-Midnight", app)
        app.terminate()
        let system = launchCleanOfflineApp(appearance: nil, skipOnboarding: true, fixture: true)
        tabButton(in: system, named: "Your bingee").tap()
        system.buttons["your_bingee.settings_button"].firstMatch.tap()
        system.buttons["settings.row.appearance"].firstMatch.tap()
        for theme in ["Dark", "Midnight"] {
            system.buttons["settings.appearance.theme"].firstMatch.tap()
            system.buttons[theme].firstMatch.tap()
        }
        tabButton(in: system, named: "Home").tap()
        XCTAssertTrue(system.buttons["home.mark"].firstMatch.waitForExistence(timeout: 10))
        capture("Transition-Midnight", system)
    }

    @MainActor
    func testMaximumTextHomeAndDiscover() {
        let app = launchCleanOfflineApp(skipOnboarding: true, fixture: true,
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityXXXL", m41SearchFixture: true)
        let mark = app.buttons["home.mark"].firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 15))
        XCTAssertTrue(mark.label.contains("The Crossing"))
        scrollUntilVisible(mark, in: app)
        XCTAssertTrue(mark.isHittable)
        capture("Maximum-Home", app)
        let add = app.buttons["Add The Northern Passage to My Collection"].firstMatch
        scrollUntilVisible(add, in: app, maxSwipes: 16)
        XCTAssertTrue(add.isHittable)
        capture("Maximum-Discover", app)
    }

    @MainActor
    func testWatchedMovieActions() {
        let app = launchCleanOfflineApp(skipOnboarding: true, m33Fixture: true)
        tabButton(in: app, named: "Your bingee").tap()
        app.buttons["your_bingee.shortcut.watched"].firstMatch.tap()
        let movie = app.buttons["collection.item.movie.5"].firstMatch
        XCTAssertTrue(movie.waitForExistence(timeout: 10))
        let menu = app.buttons["collection.item.menu.movie.5"].firstMatch
        XCTAssertTrue(menu.isHittable)
        XCTAssertLessThanOrEqual(menu.frame.maxX - movie.frame.minX, 512)
        capture("Watched", app)
        movie.tap()
        XCTAssertTrue(app.buttons["details.movie.toggle_watched"].firstMatch.waitForExistence(timeout: 10))
        for id in ["details.rating", "details.favorite", "details.movie.toggle_watched"] {
            XCTAssertEqual(app.buttons.matching(identifier: id).count, 1)
        }
        capture("Watched-Movie", app)
    }

    @MainActor
    func testDiscoverItalianDarkLargeType() {
        let app = launchCleanOfflineApp(
            language: "it", locale: "it_IT", appearance: "dark", skipOnboarding: true,
            fixture: true, contentSizeCategory: "UICTContentSizeCategoryAccessibilityXL",
            m41SearchFixture: true
        )
        for kind in ["movie", "tvSeries"] {
            let item = app.buttons["discover.\(kind).1399"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 45))
            scrollUntilVisible(item, in: app, maxSwipes: 12)
            XCTAssertTrue(item.isHittable)
            if kind == "movie" {
                let add = app.buttons["Aggiungi Il Passaggio del Nord alla raccolta"].firstMatch
                scrollUntilVisible(add, in: app)
                XCTAssertTrue(add.isHittable)
            }
            capture("UI01-Italian-\(kind)", app)
        }
    }

    @MainActor
    func testItalianSearchScope() {
        let app = launchCleanOfflineApp(language: "it", locale: "it_IT", skipOnboarding: true,
                                       m41SearchFixture: true)
        let search = tabButton(in: app, named: "Cerca")
        XCTAssertTrue(search.waitForExistence(timeout: 12))
        search.tap()
        XCTAssertTrue(app.staticTexts["Inserisci il titolo di un film per cercarlo su TMDB."].waitForExistence(timeout: 8))
        app.segmentedControls.buttons["Serie TV"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Inserisci il titolo di una serie TV per cercarla su TMDB."].waitForExistence(timeout: 8))
        capture("Search-Italian-TV", app)
    }

    @MainActor
    func testM41NativeSearchFlow() {
        // 1. No-token state: verify credential-required UI and accessible route to Privacy & Credentials.
        do {
            let app = launchCleanOfflineApp(
                appearance: "light",
                skipOnboarding: true,
                m41SearchFixture: true,
                m41NoToken: true
            )
            let searchTab = tabButton(in: app, named: "Search")
            XCTAssertTrue(searchTab.waitForExistence(timeout: 8))
            searchTab.tap()

            let manageBtn = app.buttons["search.manage_credentials"].firstMatch
            XCTAssertTrue(manageBtn.waitForExistence(timeout: 8))
            capture("M41-01-Search-NoToken-Light", app)

            manageBtn.tap()
            XCTAssertTrue(app.navigationBars["Privacy & Credentials"].waitForExistence(timeout: 8))
            XCTAssertTrue(app.secureTextFields["token.field"].waitForExistence(timeout: 5))
            app.terminate()
        }

        // 2. Authenticated fixture Search flow in Light and Dark appearance.
        for appearance in ["light", "dark"] {
            let app = launchCleanOfflineApp(
                appearance: appearance,
                skipOnboarding: true,
                m41SearchFixture: true
            )
            let searchTab = tabButton(in: app, named: "Search")
            XCTAssertTrue(searchTab.waitForExistence(timeout: 8))
            searchTab.tap()

            XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 8))
            if appearance == "light" {
                XCTAssertTrue(app.staticTexts["Enter a movie title to search TMDB."].exists)
                capture("M41-02-Search-Idle-Light", app)
                app.segmentedControls.buttons["TV Series"].firstMatch.tap()
                XCTAssertTrue(app.staticTexts["Enter a TV series title to search TMDB."].waitForExistence(timeout: 5))
                capture("Search-TV-Idle", app)
                app.segmentedControls.buttons["Movies"].firstMatch.tap()
            }

            // Search movies ("pagerr" exercises page 1 results, original-title fallback, and page 2 failure -> retry).
            enterSearchQuery("pagerr", in: app)

            let movie1399Row = app.buttons["search.result.movie.1399"].firstMatch
            XCTAssertTrue(movie1399Row.waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["search.result.movie.693134"].firstMatch.waitForExistence(timeout: 5))
            capture("M41-03-Search-MovieResults-\(appearance)", app)

            // Add Movie 1399 to library directly from Search without leaving Search.
            let movie1399Membership = app.buttons["search.membership.movie.1399"].firstMatch
            XCTAssertTrue(movie1399Membership.waitForExistence(timeout: 5))
            movie1399Membership.tap()
            let addedPredicate = NSPredicate(format: "value == %@", "In collection")
            let addedExpectation = expectation(for: addedPredicate, evaluatedWith: movie1399Membership)
            wait(for: [addedExpectation], timeout: 8)

            if appearance == "light" {
                capture("M41-04-Search-MembershipAdded-Light", app)

                // Trigger page 2 failure while preserving page 1 results, then retry page 2.
                let loadMoreBtn = app.buttons["search.pagination.load_more"].firstMatch
                let retryPageBtn = app.buttons["search.pagination.retry"].firstMatch
                scrollUntilVisible(loadMoreBtn, in: app, maxSwipes: 4)
                if loadMoreBtn.exists && loadMoreBtn.isHittable {
                    loadMoreBtn.tap()
                }
                scrollUntilVisible(retryPageBtn, in: app, maxSwipes: 4)
                XCTAssertTrue(retryPageBtn.waitForExistence(timeout: 8))
                XCTAssertTrue(movie1399Row.exists)
                capture("M41-05-Search-PaginationError-Light", app)

                retryPageBtn.tap()
                let page2Item = app.buttons["search.result.movie.700001"].firstMatch
                scrollUntilVisible(page2Item, in: app, maxSwipes: 4)
                XCTAssertTrue(page2Item.waitForExistence(timeout: 8))

                // Switch native segmented Picker to TV Series -> verify TV Series 1399 is NOT in library (namespace isolation).
                let tvSegment = app.segmentedControls.buttons["TV Series"].firstMatch
                XCTAssertTrue(tvSegment.waitForExistence(timeout: 5))
                tvSegment.tap()

                let series1399Row = app.buttons["search.result.tvSeries.1399"].firstMatch
                XCTAssertTrue(series1399Row.waitForExistence(timeout: 8))
                let series1399Membership = app.buttons["search.membership.tvSeries.1399"].firstMatch
                XCTAssertTrue(series1399Membership.waitForExistence(timeout: 5))
                XCTAssertEqual(series1399Membership.value as? String, "Not in collection")
                capture("M41-06-Search-TVResults-Light", app)

                // Open truthful basic Details preview for TV Series 1399 and add to library from Details.
                series1399Row.tap()
                let detailsAddBtn = app.buttons["details.add_to_library"].firstMatch
                XCTAssertTrue(detailsAddBtn.waitForExistence(timeout: 8))
                capture("M41-07-Search-BasicDetails-Light", app)
                detailsAddBtn.tap()
                XCTAssertTrue(app.buttons["details.remove_from_library"].firstMatch.waitForExistence(timeout: 8))

                // Return to Search -> verify observed membership updated on TV Series 1399.
                goBack(in: app)
                XCTAssertTrue(series1399Membership.waitForExistence(timeout: 8))
                let syncedExpectation = expectation(for: addedPredicate, evaluatedWith: series1399Membership)
                wait(for: [syncedExpectation], timeout: 8)

                // Error states: 401 unauthorized (with credentials route) and offline.
                enterSearchQuery("err401", in: app)
                XCTAssertTrue(app.buttons["search.error.manage_credentials"].firstMatch.waitForExistence(timeout: 8))
                capture("M41-08-Search-ErrorUnauthorized-Light", app)

                enterSearchQuery("offline", in: app)
                XCTAssertTrue(app.buttons["search.error.retry"].firstMatch.waitForExistence(timeout: 8))
                capture("M41-09-Search-ErrorOffline-Light", app)

                // Verify local Home remains usable during provider failures.
                // On iPadOS 26, an active top-bar search field temporarily hides the floating tab bar until cleared/dismissed.
                var homeTab = tabButton(in: app, named: "Home")
                if !homeTab.waitForExistence(timeout: 2) {
                    let cancelSearch = app.buttons["Cancel"].firstMatch
                    let clearSearch = app.searchFields.firstMatch.buttons["Clear text"].firstMatch
                    if cancelSearch.exists && cancelSearch.isHittable {
                        cancelSearch.tap()
                    } else if clearSearch.exists && clearSearch.isHittable {
                        clearSearch.tap()
                    }
                    homeTab = tabButton(in: app, named: "Home")
                }
                XCTAssertTrue(homeTab.waitForExistence(timeout: 6))
                homeTab.tap()
                XCTAssertTrue(app.navigationBars["bingee"].waitForExistence(timeout: 6))
            }

            app.terminate()
        }
    }

    @MainActor
    private func enterSearchQuery(_ query: String, in app: XCUIApplication) {
        let searchField = app.searchFields.firstMatch
        if !searchField.waitForExistence(timeout: 2) {
            let navSearchButton = app.navigationBars.buttons["Search"].firstMatch
            if navSearchButton.waitForExistence(timeout: 4) {
                navSearchButton.tap()
            }
        }
        XCTAssertTrue(searchField.waitForExistence(timeout: 8), "Expected native search field")
        searchField.tap()

        let clearButton = searchField.buttons["Clear text"].firstMatch
        if clearButton.exists && clearButton.isHittable {
            clearButton.tap()
            if !searchField.waitForExistence(timeout: 2) {
                let navSearchButton = app.navigationBars.buttons["Search"].firstMatch
                if navSearchButton.waitForExistence(timeout: 4) {
                    navSearchButton.tap()
                }
                XCTAssertTrue(searchField.waitForExistence(timeout: 6))
                searchField.tap()
            }
        } else if let current = searchField.value as? String,
                  !current.isEmpty,
                  current != searchField.placeholderValue
        {
            let deletes = String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count)
            searchField.typeText(deletes)
        }

        searchField.typeText(query + "\n")
    }

    @MainActor
    private func tapSwitch(_ row: XCUIElement) {
        let control = row.switches.firstMatch
        (control.exists ? control : row).tap()
    }

    // Short drags avoid skipping entire lazy rows. A menu above the viewport
    // needs a downward drag even when its row is no longer materialized.
    @MainActor
    private func revealRow(_ row: XCUIElement, in container: XCUIElement, towardTop: Bool = false) {
        let height = container.frame.height
        let step = min(height * 0.24, 200)
        let start = container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<18 {
            var offset = towardTop ? step : -step
            if row.exists {
                let y = row.frame.midY - container.frame.minY
                if y > height * 0.13, y < height * 0.87, row.isHittable { return }
                offset = y < height * 0.5 ? step : -step
            }
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: offset)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
    }

    @MainActor
    private func goBack(in app: XCUIApplication) {
        let buttons = app.navigationBars.buttons
        let identified = buttons["BackButton"].firstMatch
        // On iOS 18 the leading button can expose only the previous screen's title.
        let back = identified.exists ? identified : buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 15))
        if back.identifier.isEmpty {
            let frame = app.frame
            let leading = UIApplication.shared.userInterfaceLayoutDirection == .rightToLeft
                ? frame.maxX - back.frame.maxX : back.frame.minX - frame.minX
            XCTAssertLessThan(leading, frame.width / 4)
        }
        back.tap()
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
        storedLanguage: String? = nil,
        locale: String = "en_US",
        appearance: String? = "light",
        skipOnboarding: Bool = false,
        fixture: Bool = false,
        listFixture: Bool = false,
        singleList: Bool = false,
        m33Fixture: Bool = false,
        viewingFixture: Bool = false,
        hideSpoilers: Bool = false,
        contentSizeCategory: String? = nil,
        updateTag: String? = nil,
        m34BackupFile: String? = nil,
        m35ExportFile: String? = nil,
        m41SearchFixture: Bool = false,
        m41NoToken: Bool = false,
        m62BackgroundFixture: Bool = false,
        providerWaitFixture: Bool = false,
        notificationArgument: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args = [
            "-bingee-ui-testing",
            "-bingee-reset-state",
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale
        ]
        if (storedLanguage ?? language) == "it" { args.append("-bingee-italian-preference") }
        if let appearance {
            args.append(contentsOf: ["-bingee-appearance", appearance])
        }
        if skipOnboarding {
            args.append("-bingee-skip-onboarding")
        }
        if fixture || listFixture { args.append("-bingee-home-fixture") }
        if listFixture { args.append("-bingee-list-fixture") }
        if singleList { args.append("-bingee-single-list") }
        if let notificationArgument { args.append(notificationArgument) }
        if viewingFixture { args.append("-bingee-m52-fixture") }
        if m33Fixture { args.append("-bingee-m33-fixture") }
        if hideSpoilers { args.append("-bingee-hide-spoilers") }
        if let contentSizeCategory {
            args.append(contentsOf: ["-UIPreferredContentSizeCategoryName", contentSizeCategory])
        }
        if let updateTag { args.append(contentsOf: ["-bingee-update-fixture", updateTag]) }
        if let m34BackupFile {
            args.append(contentsOf: ["-bingee-m34-backup-file", m34BackupFile])
        }
        if let m35ExportFile {
            args.append(contentsOf: ["-bingee-m35-export-file", m35ExportFile])
        }
        if m41SearchFixture { args.append("-bingee-m41-search-fixture") }
        if m41NoToken { args.append("-bingee-m41-no-token") }
        if m62BackgroundFixture { args.append("-bingee-m62-background-fixture") }
        if providerWaitFixture { args.append("-bingee-provider-wait-fixture") }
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
