import XCTest
@testable import AgenticTerminal

@MainActor
final class TerminalRuntimeTests: XCTestCase {
    func testConsumeOutputStoresScrollbackNotifiesObserversAndClassifiesOutput() {
        let runtime = TerminalRuntime(session: makeSession())
        var observed: [String] = []
        var events: [TerminalRuntimeEvent] = []
        runtime.onActivity = { events.append($0) }
        _ = runtime.addOutputObserver { observed.append($0) }

        runtime.consumeOutput("hello")

        XCTAssertEqual(runtime.scrollback, "hello")
        XCTAssertEqual(observed, ["hello"])
        XCTAssertEqual(events, [.output])
    }

    func testNewObserverReceivesExistingScrollbackAndCanBeRemoved() {
        let runtime = TerminalRuntime(session: makeSession())
        runtime.consumeOutput("before")
        var observed: [String] = []

        let token = runtime.addOutputObserver { observed.append($0) }
        runtime.removeOutputObserver(token)
        runtime.consumeOutput("after")

        XCTAssertEqual(observed, ["before"])
    }

    func testConsumeOutputEmitsOSCNotificationAttention() {
        let runtime = TerminalRuntime(session: makeSession())
        var events: [TerminalRuntimeEvent] = []
        runtime.onActivity = { events.append($0) }

        runtime.consumeOutput("\u{1B}]9;approve|tool\u{7}")

        XCTAssertEqual(events, [.attention("approve tool")])
    }

    func testConsumeOutputEmitsBlockedClassifierEvent() {
        let runtime = TerminalRuntime(session: makeSession())
        var events: [TerminalRuntimeEvent] = []
        runtime.onActivity = { events.append($0) }

        runtime.consumeOutput("permission denied")

        XCTAssertEqual(events, [.blocked("Session appears blocked or failed.")])
    }

    func testScrollbackTrimsLargeOutput() {
        let runtime = TerminalRuntime(session: makeSession())
        let text = String(repeating: "x", count: TerminalRuntime.maxScrollbackCharacters + 20_000)

        runtime.consumeOutput(text)

        XCTAssertEqual(runtime.scrollback.count, TerminalRuntime.maxScrollbackCharacters)
        XCTAssertTrue(runtime.scrollback.allSatisfy { $0 == "x" })
    }

    func testUpdateAndTerminateWithoutStartedProcess() {
        let runtime = TerminalRuntime(session: makeSession(title: "Before"))
        let updated = makeSession(title: "After")

        runtime.update(session: updated)
        runtime.terminate()

        XCTAssertEqual(runtime.session.title, "After")
        XCTAssertFalse(runtime.isRunning)
    }

    private func makeSession(title: String = "Shell") -> TerminalSession {
        TerminalSession(
            title: title,
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: .terminal,
            status: .ready
        )
    }
}
