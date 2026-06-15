import XCTest

@MainActor
final class ActiveSessionCloseUITests: XCTestCase {
    func testClosingSessionFromActiveLayoutKeepsAppResponsive() {
        let app = XCUIApplication()
        app.launchEnvironment["AGENTIC_TERMINAL_UI_TESTING"] = "1"
        app.launch()

        let activeLayoutButton = app.buttons["layout-active"]
        XCTAssertTrue(activeLayoutButton.waitForExistence(timeout: 5))
        activeLayoutButton.click()

        let shellCard = app.otherElements["session-card-UI Shell"]
        let claudeCard = app.otherElements["session-card-UI Claude Code"]
        XCTAssertTrue(shellCard.waitForExistence(timeout: 5))
        XCTAssertTrue(claudeCard.waitForExistence(timeout: 5))

        app.buttons["close-session-UI Shell"].firstMatch.click()

        XCTAssertFalse(shellCard.waitForExistence(timeout: 1))
        XCTAssertTrue(claudeCard.waitForExistence(timeout: 3))
        XCTAssertTrue(activeLayoutButton.exists)
    }
}
