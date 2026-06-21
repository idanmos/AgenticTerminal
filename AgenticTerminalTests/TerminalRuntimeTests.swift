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

        XCTAssertEqual(events, [.blocked("Blocked: permission denied")])
    }

    func testScrollbackTrimsLargeOutput() {
        let runtime = TerminalRuntime(session: makeSession())
        let text = String(repeating: "x", count: TerminalRuntime.maxScrollbackCharacters + 20_000)

        runtime.consumeOutput(text)

        XCTAssertEqual(runtime.scrollback.count, TerminalRuntime.maxScrollbackCharacters)
        XCTAssertTrue(runtime.scrollback.allSatisfy { $0 == "x" })
    }

    func testCompleteUTF8PrefixLengthHoldsBackSplitMultibyte() {
        // "é" is 0xC3 0xA9. A buffer ending on the lead byte alone is incomplete; the full pair is not.
        let full = Array("café".utf8)
        let endsMidSequence = Array(full.dropLast())

        XCTAssertEqual(TerminalRuntime.completeUTF8PrefixLength(endsMidSequence), endsMidSequence.count - 1)
        XCTAssertEqual(TerminalRuntime.completeUTF8PrefixLength(full), full.count)
    }

    func testIngestReassemblesMultibyteSplitAcrossChunks() {
        let runtime = TerminalRuntime(session: makeSession())
        let bytes = Array("✅done".utf8) // ✅ is 3 bytes: 0xE2 0x9C 0x85

        runtime.ingest(Array(bytes.prefix(2)))      // splits the emoji mid-sequence
        runtime.ingest(Array(bytes.dropFirst(2)))

        // Old per-chunk decoding produced U+FFFD here; the boundary buffer reassembles it intact.
        XCTAssertEqual(runtime.scrollback, "✅done")
    }

    func testRawObserverCanSkipExistingReplay() {
        let runtime = TerminalRuntime(session: makeSession())
        runtime.ingest(Array("before".utf8))
        var observed: [[UInt8]] = []

        _ = runtime.addRawObserver(replayExisting: false) { observed.append($0) }
        runtime.ingest(Array("after".utf8))

        XCTAssertEqual(observed, [Array("after".utf8)])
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
