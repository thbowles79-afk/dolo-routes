import XCTest

/// Smoke test + screenshots. CI exports the screenshots as a build artifact, which is how you
/// (and Claude) can see the UI without owning a Mac.
final class DoloRoutesUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testMainScreensAndScreenshots() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing"]
        app.launch()

        let planTab = app.tabBars.buttons["Plan"]
        XCTAssertTrue(planTab.waitForExistence(timeout: 60), "App did not finish loading the ski data")
        sleep(3)  // let map tiles render for the screenshot
        snapshot(app, "1-plan")

        app.buttons["searchButton"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()  // give the field keyboard focus before typing
        field.typeText("Sella")
        sleep(1)
        snapshot(app, "2-search")
        // While typing, iOS 26 hides the sheet's toolbar and shows its own "x" (labelled Close) to end
        // search mode. End search first, then close the sheet with our button.
        let closeSheet = app.buttons["searchClose"]
        if !closeSheet.waitForExistence(timeout: 2) {
            app.buttons["Close"].firstMatch.tap()
        }
        XCTAssertTrue(closeSheet.waitForExistence(timeout: 10), "Search sheet has no Close button")
        closeSheet.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 10))

        // Sheets animate: wait for each one instead of tapping straight away.
        XCTAssertTrue(app.buttons["preferencesButton"].waitForExistence(timeout: 10))
        app.buttons["preferencesButton"].tap()
        let done = app.buttons["preferencesDone"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "Route settings sheet did not open")
        snapshot(app, "3-preferences")
        done.tap()

        app.tabBars.buttons["Routes"].tap()
        snapshot(app, "4-routes")

        app.tabBars.buttons["Settings"].tap()
        snapshot(app, "5-settings")
    }

    @MainActor
    private func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
