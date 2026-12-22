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

        app.swipeUp()
        app.swipeUp()
        stay(app, seconds: 3, "after scrolling Today")
        for tab in ["Feeds", "Saved", "Today"] {
            app.tabBars.buttons[tab].firstMatch.tap()
            stay(app, seconds: 4, "on the \(tab) tab")
        }
    }

    @MainActor
    private func stay(_ app: XCUIApplication, seconds: TimeInterval, _ when: String) {
        let stopped = app.wait(for: .notRunning, timeout: seconds)
        XCTAssertFalse(stopped, "The app quit \(when)")
        XCTAssertEqual(app.state, .runningForeground, "The app is not running \(when)")
    }
}
