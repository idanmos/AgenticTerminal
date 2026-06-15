import XCTest
@testable import AgenticTerminal

final class TerminalProcessingTests: XCTestCase {
    func testSanitizerKeepsPrintableAndTerminalEditingControls() {
        let sanitizer = TerminalOutputSanitizer()

        let result = sanitizer.sanitize("a\u{8}\t\r\n\u{7f}b")

        XCTAssertEqual(result.text, "a\u{8}\t\r\n\u{7f}b")
        XCTAssertTrue(result.notifications.isEmpty)
    }

    func testSanitizerStripsCSISequencesAcrossChunks() {
        let sanitizer = TerminalOutputSanitizer()

        let first = sanitizer.sanitize("hello\u{1B}[31")
        let second = sanitizer.sanitize("mred\u{1B}[0m")

        XCTAssertEqual(first.text, "hello")
        XCTAssertEqual(second.text, "red")
    }

    func testSanitizerStripsSingleByteEscapeSequences() {
        let sanitizer = TerminalOutputSanitizer()

        let result = sanitizer.sanitize("a\u{1B}(0b")

        XCTAssertEqual(result.text, "ab")
    }

    func testSanitizerParsesOSCNotificationsWithBellTerminator() {
        let sanitizer = TerminalOutputSanitizer()

        let result = sanitizer.sanitize("before\u{1B}]9;waiting|for|approval\u{7}after")

        XCTAssertEqual(result.text, "beforeafter")
        XCTAssertEqual(result.notifications, ["waiting for approval"])
    }

    func testSanitizerParsesOSCNotificationsWithStringTerminatorAcrossChunks() {
        let sanitizer = TerminalOutputSanitizer()

        let first = sanitizer.sanitize("\u{1B}]777;blocked")
        let second = sanitizer.sanitize("|on|tool\u{1B}\\done")

        XCTAssertEqual(first.text, "")
        XCTAssertEqual(first.notifications, [])
        XCTAssertEqual(second.text, "done")
        XCTAssertEqual(second.notifications, ["blocked on tool"])
    }

    func testSanitizerIgnoresUnsupportedAndEmptyNotifications() {
        let sanitizer = TerminalOutputSanitizer()

        let unsupported = sanitizer.sanitize("\u{1B}]0;title\u{7}text")
        let empty = sanitizer.sanitize("\u{1B}]9;   \u{7}")

        XCTAssertEqual(unsupported.text, "text")
        XCTAssertEqual(unsupported.notifications, [])
        XCTAssertEqual(empty.notifications, [])
    }

    func testActivityClassifierDetectsBlockedFailureOnce() {
        let classifier = TerminalActivityClassifier()

        XCTAssertEqual(classifier.classify("MCP startup incomplete"), .blocked("Blocked: MCP startup incomplete"))
        XCTAssertEqual(classifier.classify("MCP startup incomplete"), .output)
    }

    func testActivityClassifierDetectsInputNeededOnce() {
        let classifier = TerminalActivityClassifier()

        XCTAssertEqual(
            classifier.classify("Do you want to proceed? y/n"),
            .attention("Needs input: Do you want to proceed? y/n")
        )
        XCTAssertEqual(classifier.classify("Do you want to proceed? y/n"), .output)
    }

    func testActivityClassifierUsesMostRelevantPromptLine() {
        let classifier = TerminalActivityClassifier()

        let event = classifier.classify("""
        Building context...
        Tool request pending
        Do you want to allow Edit on AgenticTerminal/Core/TerminalRuntime.swift?
        """)

        XCTAssertEqual(
            event,
            .attention("Needs input: Do you want to allow Edit on AgenticTerminal/Core/TerminalRuntime.swift?")
        )
    }

    func testActivityClassifierTruncatesLongNotificationContext() {
        let classifier = TerminalActivityClassifier()
        let longPath = String(repeating: "NestedDirectory/", count: 14)

        let event = classifier.classify("Error: failed to write /tmp/\(longPath)output.log")

        guard case .blocked(let message) = event else {
            return XCTFail("Expected blocked event")
        }
        XCTAssertTrue(message.hasPrefix("Blocked: Error: failed to write /tmp/NestedDirectory/"))
        XCTAssertLessThanOrEqual(message.count, 153)
        XCTAssertTrue(message.hasSuffix("..."))
    }

    func testActivityClassifierTreatsNormalOutputAsOutput() {
        let classifier = TerminalActivityClassifier()

        XCTAssertEqual(classifier.classify("build succeeded"), .output)
    }
}
