import AppKit
import XCTest
@testable import AgenticTerminal

@MainActor
final class EmbeddedTerminalViewTests: XCTestCase {
    func testEmbeddedTerminalRepresentableBindsAndDismantlesContainer() {
        let session = TerminalSession(
            title: "Shell",
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: .terminal,
            status: .ready
        )
        let runtime = TerminalRuntime(session: session)
        let view = TerminalContainerView()

        view.bind(runtime: runtime, autoStart: false)
        view.cleanup()

        XCTAssertFalse(runtime.isRunning)
    }

    func testBindingAfterOutputReplaysScrollbackWithoutStarting() {
        let session = TerminalSession(
            title: "Shell",
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: .terminal,
            status: .ready
        )
        let runtime = TerminalRuntime(session: session)
        runtime.ingest(Array("echo hi\r\n".utf8))

        let view = TerminalContainerView()
        view.bind(runtime: runtime, autoStart: false)

        XCTAssertFalse(runtime.scrollback.isEmpty)
        XCTAssertFalse(runtime.rawScrollback.isEmpty)
        XCTAssertFalse(runtime.isRunning)
        view.cleanup()
    }

    func testPTYTerminateReturnsWithoutBlockingCaller() {
        var session = TerminalSession(
            title: "Sleep",
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: .custom,
            status: .running
        )
        session.customCommand = "sleep 10"
        let process = PTYProcess(session: session, onOutput: { _ in })

        process.start()
        let start = Date()
        process.terminate()

        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    }
}
