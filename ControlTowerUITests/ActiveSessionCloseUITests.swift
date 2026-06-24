import XCTest

@MainActor
final class ActiveSessionCloseUITests: XCTestCase {
    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["AGENTIC_TERMINAL_UI_TESTING"] = "1"
        app.launchArguments += ["-warnsBeforeQuittingWithActiveSessions", "YES"]
        app.launch()
        return app
    }

    func testClosingFocusedSessionKeepsAppResponsive() {
        let app = launchApp()

        let terminalDestination = app.buttons["Terminal"].firstMatch
        XCTAssertTrue(terminalDestination.waitForExistence(timeout: 5))
        terminalDestination.click()

        let closeShellButton = app.buttons["close-session-UI Shell"].firstMatch
        XCTAssertTrue(closeShellButton.waitForExistence(timeout: 5))
        closeShellButton.click()

        XCTAssertFalse(closeShellButton.waitForExistence(timeout: 1))
        XCTAssertTrue(app.buttons["close-session-UI Claude Code"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(terminalDestination.exists)
    }

    func testQuittingWithActiveSessionsShowsWarningAndCanBeCancelled() {
        let app = launchApp()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 5))

        app.typeKey("q", modifierFlags: .command)

        let dialog = app.dialogs.firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        XCTAssertTrue(dialog.staticTexts["Quit with 2 active sessions?"].exists)
        XCTAssertTrue(dialog.checkBoxes["Do not warn me again"].exists)
        XCTAssertTrue(dialog.buttons["Quit Control Tower"].exists)

        dialog.buttons["Cancel"].click()

        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 3))
        XCTAssertEqual(app.state, .runningForeground)
    }
}
