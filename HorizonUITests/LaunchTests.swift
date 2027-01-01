import XCTest

/// Does what a new user does, on the optimised build that ships.
final class LaunchTests: XCTestCase {
    @MainActor
    func testStarterFeedsThenRelaunch() {
        let app = XCUIApplication()
        app.launch()
        let start = app.buttons["Start reading"]
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        start.tap()
        stay(app, seconds: 45, "after choosing the starter feeds")

        for round in 1...2 {
            app.terminate()
            app.launch()
            stay(app, seconds: 20, "on relaunch \(round)")
        }

        // Today narrowed to one folder, then back.
        for folder in ["Science", "All"] {
            let button = app.buttons[folder].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), "No \(folder) button on Today")
            button.tap()
            stay(app, seconds: 4, "showing \(folder)")
        }

        // The compact layout, and back to pictures.
        for layout in ["Compact", "Pictures"] {
            app.buttons["View options"].firstMatch.tap()
            let choice = app.buttons[layout].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 10), "No \(layout) choice")
            choice.tap()
            stay(app, seconds: 5, "in the \(layout) layout")
            XCTAssertTrue(app.tabBars.buttons["Today"].firstMatch.isHittable, "Nothing to tap in the \(layout) layout")
        }

        // Opening a story loads the publisher's page behind the reader.
        app.collectionViews.cells.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Open page or sign in"].waitForExistence(timeout: 10), "The story didn't open")
        stay(app, seconds: 25, "while getting the full story")
        // On to the next one with a swipe, and back with the button.
        app.swipeLeft()
        let previous = app.buttons["Previous story"]
        XCTAssertTrue(previous.waitForExistence(timeout: 5), "No way back")
        XCTAssertTrue(previous.isEnabled, "Swiping didn't move to the next story")
        stay(app, seconds: 5, "on the next story")
        previous.tap()
        stay(app, seconds: 3, "back on the first story")
        XCTAssertFalse(previous.isEnabled, "The button didn't go back")
        // Reading down hides the buttons, and scrolling up brings them back.
        app.swipeUp()
        app.swipeUp()
        app.swipeDown()
        XCTAssertTrue(app.buttons["Text options"].waitForExistence(timeout: 5), "The buttons didn't come back")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        stay(app, seconds: 3, "after leaving the story")

        app.swipeUp()
        app.swipeUp()
        stay(app, seconds: 3, "after scrolling Today")
        // The tab bar shrinks while scrolling down and returns on the way back up.
        app.swipeDown()
        app.swipeDown()
        app.swipeDown()
        // It doesn't always return by itself. Tapping what is left of it opens it, as anyone would.
        if !app.tabBars.buttons["Feeds"].firstMatch.waitForExistence(timeout: 5) {
            app.tabBars.buttons.firstMatch.tap()
        }
        for tab in ["Feeds", "Saved", "Today"] {
            let button = app.tabBars.buttons[tab].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), "No \(tab) tab")
            button.tap()
            stay(app, seconds: 4, "on the \(tab) tab")
            if tab == "Feeds" { removeFeed(app, "Quanta Magazine") }
        }
    }

    @MainActor
    private func removeFeed(_ app: XCUIApplication, _ name: String) {
        let row = app.cells.containing(.staticText, identifier: name).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No \(name) row")
        row.swipeLeft()
        // A long swipe asks straight away; a short one shows the button first.
        let confirm = app.alerts.buttons["Remove feed"]
        if !confirm.waitForExistence(timeout: 3) { app.buttons["Remove"].firstMatch.tap() }
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "No question before removing")
        confirm.tap()
        stay(app, seconds: 4, "after removing a feed")
        XCTAssertFalse(row.exists, "\(name) is still listed")
    }

    @MainActor
    private func stay(_ app: XCUIApplication, seconds: TimeInterval, _ when: String) {
        let stopped = app.wait(for: .notRunning, timeout: seconds)
        XCTAssertFalse(stopped, "The app quit \(when)")
        XCTAssertEqual(app.state, .runningForeground, "The app is not running \(when)")
    }
}
