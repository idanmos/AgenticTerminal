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

    func testActivityClassifierDoesNotOvermatchSubstrings() {
        let classifier = TerminalActivityClassifier()

        // Whole-word matching: these must NOT fire, unlike the old bare-substring classifier that
        // matched "allow" inside "allowed", "approve" inside "approved", "blocked" in "unblocked".
        XCTAssertEqual(classifier.classify("The operation was allowed and approved."), .output)
        XCTAssertEqual(classifier.classify("The hook was unblocked successfully."), .output)
    }

    func testActivityClassifierStillMatchesWholeWordTokens() {
        let classifier = TerminalActivityClassifier()

        XCTAssertEqual(classifier.classify("Allow this tool?"), .attention("Needs input: Allow this tool?"))
    }

    // MARK: - Claude Code hook event interpretation

    private func event(_ name: String, notificationType: String? = nil, message: String? = nil, tool: String? = nil) -> HookEvent {
        HookEvent(sessionID: "s1", hookEventName: name, cwd: "/tmp", message: message,
                  notificationType: notificationType, toolName: tool, transcriptPath: nil)
    }

    func testHookInterpreterMapsPermissionPromptToBlocked() {
        let result = HookEventInterpreter.interpret(event("Notification", notificationType: "permission_prompt", message: "Allow Bash?"))
        XCTAssertEqual(result, .needsPermission("Allow Bash?"))
    }

    func testHookInterpreterMapsIdlePromptToWaiting() {
        let result = HookEventInterpreter.interpret(event("Notification", notificationType: "idle_prompt", message: "Waiting for your input"))
        XCTAssertEqual(result, .waitingForInput("Waiting for your input"))
    }

    func testHookInterpreterMapsStopToTurnFinished() {
        XCTAssertEqual(HookEventInterpreter.interpret(event("Stop")), .turnFinished)
    }

    func testHookInterpreterIgnoresGranularEvents() {
        // PreToolUse/PostToolUse are now promoted to timeline spans (see the promotion test); only
        // these remain non-surfaced.
        XCTAssertEqual(HookEventInterpreter.interpret(event("SubagentStop")), .ignored)
        XCTAssertEqual(HookEventInterpreter.interpret(event("PreCompact")), .ignored)
        XCTAssertEqual(HookEventInterpreter.interpret(event("SomeFutureEvent")), .ignored)
    }

    func testHookInterpreterTreatsUntypedPermissionNotificationAsBlocked() {
        // No notification_type, but the message mentions permission -> treat as a block.
        let result = HookEventInterpreter.interpret(event("Notification", message: "Claude needs permission to run rm"))
        XCTAssertEqual(result, .needsPermission("Claude needs permission to run rm"))
    }

    func testHookInterpreterFallsBackToToolNameWhenNoMessage() {
        let result = HookEventInterpreter.interpret(event("Notification", notificationType: "permission_prompt", tool: "Edit"))
        XCTAssertEqual(result, .needsPermission("Permission requested for Edit"))
    }

    // MARK: - Claude settings.json hook installer (pure merge)

    func testInstallerMergesHookIntoEmptySettings() {
        let url = "http://127.0.0.1:9999/agentic-hook/abc"
        let merged = ClaudeHooksInstaller.merging(into: [:], url: url)
        let hooks = merged["hooks"] as? [String: Any]
        XCTAssertNotNil(hooks)
        for event in ClaudeHooksInstaller.managedEvents {
            let groups = hooks?[event] as? [[String: Any]]
            XCTAssertEqual(groups?.count, 1)
            let inner = groups?.first?["hooks"] as? [[String: Any]]
            XCTAssertEqual(inner?.first?["url"] as? String, url)
        }
    }

    func testInstallerReplacesOwnEntryInsteadOfDuplicating() {
        let url = "http://127.0.0.1:9999/agentic-hook/abc"
        let once = ClaudeHooksInstaller.merging(into: [:], url: url)
        let twice = ClaudeHooksInstaller.merging(into: once, url: url)
        let groups = (twice["hooks"] as? [String: Any])?["Notification"] as? [[String: Any]]
        XCTAssertEqual(groups?.count, 1, "re-installing must not duplicate our entry")
    }

    func testInstallerPreservesOtherKeysAndHooks() {
        let url = "http://127.0.0.1:9999/agentic-hook/abc"
        let settings: [String: Any] = [
            "model": "opus",
            "hooks": ["Notification": [["hooks": [["type": "command", "command": "echo hi"]]]]]
        ]
        let merged = ClaudeHooksInstaller.merging(into: settings, url: url)
        XCTAssertEqual(merged["model"] as? String, "opus")
        let notif = (merged["hooks"] as? [String: Any])?["Notification"] as? [[String: Any]]
        XCTAssertEqual(notif?.count, 2, "the user's existing command hook must be kept alongside ours")

        let removed = ClaudeHooksInstaller.removingManagedHooks(from: merged)
        let afterRemoval = (removed["hooks"] as? [String: Any])?["Notification"] as? [[String: Any]]
        XCTAssertEqual(afterRemoval?.count, 1, "removal strips only our entry")
        XCTAssertEqual(removed["model"] as? String, "opus")
    }

    // MARK: - Codex hook adapter interpretation

    func testCodexAdapterMapsPermissionRequestToBlocked() {
        let adapter = CodexHookAdapter()
        XCTAssertEqual(adapter.interpret(event("PermissionRequest", message: "Run shell command?")),
                       .needsPermission("Run shell command?"))
    }

    func testCodexAdapterFallsBackToToolNameForPermission() {
        let adapter = CodexHookAdapter()
        XCTAssertEqual(adapter.interpret(event("PermissionRequest", tool: "shell")),
                       .needsPermission("Permission requested for shell"))
    }

    func testCodexAdapterMapsLifecycleAndSpans() {
        let adapter = CodexHookAdapter()
        XCTAssertEqual(adapter.interpret(event("Stop")), .turnFinished)
        XCTAssertEqual(adapter.interpret(event("SessionStart")), .started)
        XCTAssertEqual(adapter.interpret(event("SessionEnd")), .ended)
        XCTAssertEqual(adapter.interpret(event("PreToolUse", tool: "apply_patch")), .toolStarted("apply_patch"))
        XCTAssertEqual(adapter.interpret(event("PostToolUse", tool: "apply_patch")), .toolFinished("apply_patch"))
    }

    func testCodexAdapterCapturesPromptAndIgnoresNoise() {
        let adapter = CodexHookAdapter()
        let prompt = HookEvent(hookEventName: "UserPromptSubmit", prompt: "Add a retry to the network layer")
        XCTAssertEqual(adapter.interpret(prompt), .promptSubmitted("Add a retry to the network layer"))
        XCTAssertEqual(adapter.interpret(event("SubagentStop")), .ignored)
        XCTAssertEqual(adapter.interpret(event("PreCompact")), .ignored)
        XCTAssertEqual(adapter.interpret(event("PostCompact")), .ignored)
    }

    // MARK: - CLI hook adapter registry routing

    func testRegistryRoutesByWireID() {
        XCTAssertEqual(CLIHookAdapterRegistry.adapter(for: "codex").profile, .codex)
        XCTAssertEqual(CLIHookAdapterRegistry.adapter(for: "claude").profile, .claudeCode)
    }

    func testRegistryDefaultsToClaudeForMissingOrUnknownCLI() {
        // Claude's HTTP hook sends no header; unknown ids must not drop events.
        XCTAssertEqual(CLIHookAdapterRegistry.adapter(for: nil).profile, .claudeCode)
        XCTAssertEqual(CLIHookAdapterRegistry.adapter(for: "totally-new-cli").profile, .claudeCode)
    }

    // MARK: - Codex hooks.json installer (pure merge)

    private let codexCommand = "'/Users/x/Library/Application Support/AgenticTerminal/agentic-bridge.sh' codex"

    func testCodexInstallerMergesCommandHookIntoEmptySettings() {
        let merged = CodexHooksInstaller.merging(into: [:], command: codexCommand)
        let hooks = merged["hooks"] as? [String: Any]
        XCTAssertNotNil(hooks)
        for event in CodexHooksInstaller.managedEvents {
            let groups = hooks?[event] as? [[String: Any]]
            XCTAssertEqual(groups?.count, 1)
            XCTAssertEqual(groups?.first?["matcher"] as? String, "*")
            let inner = groups?.first?["hooks"] as? [[String: Any]]
            XCTAssertEqual(inner?.first?["type"] as? String, "command")
            XCTAssertEqual(inner?.first?["command"] as? String, codexCommand)
        }
    }

    func testCodexInstallerReplacesOwnEntryInsteadOfDuplicating() {
        let once = CodexHooksInstaller.merging(into: [:], command: codexCommand)
        let twice = CodexHooksInstaller.merging(into: once, command: codexCommand)
        let groups = (twice["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]]
        XCTAssertEqual(groups?.count, 1, "re-installing must not duplicate our entry")
    }

    func testCodexInstallerPreservesOtherHooksAndRemovesOnlyOurs() {
        let settings: [String: Any] = [
            "hooks": ["Stop": [["hooks": [["type": "command", "command": "echo done"]]]]]
        ]
        let merged = CodexHooksInstaller.merging(into: settings, command: codexCommand)
        let stop = (merged["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]]
        XCTAssertEqual(stop?.count, 2, "the user's existing Stop hook must be kept alongside ours")

        let removed = CodexHooksInstaller.removingManagedHooks(from: merged)
        let afterRemoval = (removed["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]]
        XCTAssertEqual(afterRemoval?.count, 1, "removal strips only our bridge entry")
        let keptCommand = ((afterRemoval?.first?["hooks"] as? [[String: Any]])?.first?["command"]) as? String
        XCTAssertEqual(keptCommand, "echo done")
    }

    // MARK: - Hook settings parsing safety

    func testParseSettingsThrowsOnNonObjectJSONInsteadOfDiscardingFile() throws {
        let url = CodexHooksInstaller.defaultSettingsURL
        // Empty -> empty dict (a fresh install is fine).
        XCTAssertEqual(try HookConfigFile.parse(Data(), source: url).count, 0)
        // A valid object round-trips.
        let dict = try HookConfigFile.parse(Data("{\"hooks\":{}}".utf8), source: url)
        XCTAssertNotNil(dict["hooks"])
        // A top-level array parses as JSON but is NOT a config object: must throw, so install()
        // refuses to overwrite (and destroy) the user's file rather than collapsing it to [:].
        XCTAssertThrowsError(try HookConfigFile.parse(Data("[1,2,3]".utf8), source: url))
    }

    // MARK: - Gemini hook adapter interpretation

    func testGeminiAdapterMapsAgentLifecycleAndPermission() {
        let adapter = GeminiHookAdapter()
        XCTAssertEqual(adapter.interpret(event("AfterAgent")), .turnFinished)
        XCTAssertEqual(adapter.interpret(event("SessionStart")), .started)
        let perm = event("Notification", notificationType: "ToolPermission", message: "Allow write_file?")
        XCTAssertEqual(adapter.interpret(perm), .needsPermission("Allow write_file?"))
        XCTAssertEqual(adapter.interpret(event("BeforeTool", tool: "run_shell_command")), .toolStarted("run_shell_command"))
        XCTAssertEqual(adapter.interpret(event("AfterTool", tool: "run_shell_command")), .toolFinished("run_shell_command"))
    }

    func testGeminiAdapterCapturesPromptFromBeforeAgent() {
        let adapter = GeminiHookAdapter()
        let e = HookEvent(hookEventName: "BeforeAgent", prompt: "Refactor the parser")
        XCTAssertEqual(adapter.interpret(e), .promptSubmitted("Refactor the parser"))
    }

    // MARK: - goose hook adapter (field aliasing + interpretation)

    func testGooseAdapterDecodesNativeFieldNames() {
        let adapter = GooseHookAdapter()
        let body = Data(#"{"event":"PreToolUse","session_id":"abc-123","working_dir":"/Users/you/project","tool_name":"developer__shell"}"#.utf8)
        let decoded = adapter.decode(body)
        XCTAssertEqual(decoded?.hookEventName, "PreToolUse")   // from "event"
        XCTAssertEqual(decoded?.cwd, "/Users/you/project")     // from "working_dir"
        XCTAssertEqual(decoded?.sessionID, "abc-123")
        XCTAssertEqual(decoded?.toolName, "developer__shell")
    }

    func testGooseAdapterInterpretsTurnAndSpans() {
        let adapter = GooseHookAdapter()
        XCTAssertEqual(adapter.interpret(event("Stop")), .turnFinished)
        XCTAssertEqual(adapter.interpret(event("PreToolUse", tool: "developer__shell")), .toolStarted("developer__shell"))
        XCTAssertEqual(adapter.interpret(event("PostToolUse", tool: "developer__shell")), .toolFinished("developer__shell"))
        XCTAssertEqual(adapter.interpret(event("PostToolUseFailure", tool: "developer__shell")), .toolFinished("developer__shell"))
        // goose has no permission event; sub-tool granular events are ignored.
        XCTAssertEqual(adapter.interpret(event("BeforeShellExecution")), .ignored)
    }

    // MARK: - Gemini settings.json installer (name + ms timeout) and goose plugin config

    func testGeminiInstallerMergeCarriesNameAndMillisecondTimeout() {
        let command = "'/Users/x/Library/Application Support/AgenticTerminal/agentic-bridge.sh' gemini"
        let merged = GeminiHooksInstaller.merging(into: [:], command: command)
        let groups = (merged["hooks"] as? [String: Any])?["AfterAgent"] as? [[String: Any]]
        let hook = (groups?.first?["hooks"] as? [[String: Any]])?.first
        XCTAssertEqual(hook?["name"] as? String, GeminiHooksInstaller.entryName)
        XCTAssertEqual(hook?["timeout"] as? Int, GeminiHooksInstaller.timeoutMilliseconds)
        XCTAssertEqual(hook?["command"] as? String, command)
    }

    func testGooseConfigUsesTopLevelEventMap() {
        let config = GooseHooksInstaller.config(command: "/x/agentic-terminal/scripts/agentic-bridge.sh goose")
        // goose's shape is event -> [groups] at the TOP level (no "hooks" wrapper key).
        XCTAssertNil(config["hooks"])
        let stop = config["Stop"] as? [[String: Any]]
        let inner = (stop?.first?["hooks"] as? [[String: Any]])?.first
        XCTAssertEqual(inner?["type"] as? String, "command")
        XCTAssertEqual((inner?["command"] as? String)?.contains("goose"), true)
    }

    func testRegistryRoutesGeminiAndGoose() {
        XCTAssertEqual(CLIHookAdapterRegistry.adapter(for: "gemini").profile, .gemini)
        XCTAssertEqual(CLIHookAdapterRegistry.adapter(for: "goose").profile, .goose)
    }

    // MARK: - HTTP request parsing

    func testHTTPParserParsesCompletePost() {
        let raw = "POST /agentic-hook/tok HTTP/1.1\r\nContent-Length: 7\r\n\r\n{\"a\":1}"
        let parsed = HTTPRequestParser.parse(Data(raw.utf8))
        XCTAssertEqual(parsed?.method, "POST")
        XCTAssertEqual(parsed?.path, "/agentic-hook/tok")
        XCTAssertEqual(parsed?.body, Data("{\"a\":1}".utf8))
    }

    func testHTTPParserWaitsForIncompleteBody() {
        let raw = "POST / HTTP/1.1\r\nContent-Length: 10\r\n\r\n{\"a\":1}"
        XCTAssertNil(HTTPRequestParser.parse(Data(raw.utf8)), "must wait until the full body arrives")
    }

    func testHTTPParserReturnsNilWithoutHeaderTerminator() {
        XCTAssertNil(HTTPRequestParser.parse(Data("POST / HTTP/1.1\r\n".utf8)))
    }

    func testHTTPParserRejectsInvalidContentLength() {
        let negative = Data("POST /hook HTTP/1.1\r\nContent-Length: -1\r\n\r\nx".utf8)
        let oversized = Data("POST /hook HTTP/1.1\r\nContent-Length: 999999\r\n\r\nx".utf8)

        XCTAssertNil(HTTPRequestParser.parse(negative))
        XCTAssertNil(HTTPRequestParser.parse(oversized))
    }

    // MARK: - Promoted hook events (tool spans + prompt)

    func testHookInterpreterPromotesToolEvents() {
        XCTAssertEqual(HookEventInterpreter.interpret(event("PreToolUse", tool: "Bash")), .toolStarted("Bash"))
        XCTAssertEqual(HookEventInterpreter.interpret(event("PostToolUse", tool: "Edit")), .toolFinished("Edit"))
    }

    func testHookInterpreterCapturesPromptForTitle() {
        let e = HookEvent(hookEventName: "UserPromptSubmit", prompt: "Fix the auth refresh bug")
        XCTAssertEqual(HookEventInterpreter.interpret(e), .promptSubmitted("Fix the auth refresh bug"))
    }

    // MARK: - Local cost calculation

    func testCostPricingMatchesModelFamilies() {
        XCTAssertEqual(CostCalculator.pricing(for: "claude-opus-4-8").outputPerMTok, 25)
        XCTAssertEqual(CostCalculator.pricing(for: "claude-sonnet-4-6").outputPerMTok, 15)
        XCTAssertEqual(CostCalculator.pricing(for: "claude-haiku-4-5").outputPerMTok, 4)
        // Unknown model -> default (Sonnet-tier), so the meter still moves.
        XCTAssertEqual(CostCalculator.pricing(for: "some-future-model").outputPerMTok,
                       CostCalculator.defaultPricing.outputPerMTok)
    }

    func testCostMathForOpusUsage() {
        let usage = TokenUsage(input: 1000, output: 2000, cacheCreation: 0, cacheRead: 500_000)
        // 1000/1e6*5 + 2000/1e6*25 + 0 + 500000/1e6*0.5 = 0.005 + 0.05 + 0.25
        XCTAssertEqual(CostCalculator.cost(usage, model: "claude-opus-4-8"), 0.305, accuracy: 1e-9)
    }

    // MARK: - Unified diff parsing + merge readiness

    func testUnifiedDiffParserHandlesModifiedAndAddedFiles() {
        let diff = [
            "diff --git a/Foo.swift b/Foo.swift",
            "index 111..222 100644",
            "--- a/Foo.swift",
            "+++ b/Foo.swift",
            "@@ -1,3 +1,3 @@",
            " let a = 1",
            "-let b = 2",
            "+let b = 3",
            "diff --git a/New.swift b/New.swift",
            "new file mode 100644",
            "--- /dev/null",
            "+++ b/New.swift",
            "@@ -0,0 +1 @@",
            "+print(\"hi\")",
        ].joined(separator: "\n")

        let files = UnifiedDiffParser.parse(diff)
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(files[0].path, "Foo.swift")
        XCTAssertEqual(files[0].status, .modified)
        XCTAssertEqual(files[0].insertions, 1)
        XCTAssertEqual(files[0].deletions, 1)
        XCTAssertEqual(files[1].path, "New.swift")
        XCTAssertEqual(files[1].status, .added)
        XCTAssertEqual(files[1].insertions, 1)
    }

    func testMergeReadinessFlagsSecretsAndConflicts() {
        let diff = [
            "diff --git a/config.env b/config.env",
            "--- a/config.env",
            "+++ b/config.env",
            "@@ -0,0 +1,2 @@",
            "+api_key = \"ABCDEFGHIJKLMNOPQRST123456\"",
            "+<<<<<<< HEAD",
        ].joined(separator: "\n")

        let readiness = MergeReadiness.evaluate(WorkspaceDiff(files: UnifiedDiffParser.parse(diff), isDirty: false))
        XCTAssertTrue(readiness.hasConflictMarkers)
        XCTAssertFalse(readiness.possibleSecrets.isEmpty)
        XCTAssertFalse(readiness.isReady)
    }

    func testMergeReadinessCleanCommittedDiffIsReady() {
        let diff = [
            "diff --git a/Foo.swift b/Foo.swift",
            "--- a/Foo.swift",
            "+++ b/Foo.swift",
            "@@ -1 +1 @@",
            "-let a = 1",
            "+let a = 2",
        ].joined(separator: "\n")

        let readiness = MergeReadiness.evaluate(WorkspaceDiff(files: UnifiedDiffParser.parse(diff), isDirty: false))
        XCTAssertTrue(readiness.isReady)
    }

    func testCostSummarizeDedupesByMessageIdAndSkipsNonUsageLines() {
        let jsonl = """
        {"type":"assistant","message":{"id":"m1","model":"claude-opus-4-8","usage":{"input_tokens":1000,"output_tokens":2000,"cache_read_input_tokens":500000}}}
        {"type":"assistant","message":{"id":"m1","model":"claude-opus-4-8","usage":{"input_tokens":1000,"output_tokens":2000}}}
        {"type":"user","message":{"role":"user"}}
        not even json
        """
        let summary = CostCalculator.summarize(transcript: Data(jsonl.utf8))
        XCTAssertEqual(summary.messageCount, 1, "the duplicate message id must be counted once")
        XCTAssertEqual(summary.usage.input, 1000)
        XCTAssertEqual(summary.usage.output, 2000)
        XCTAssertEqual(summary.usage.cacheRead, 500_000)
        XCTAssertEqual(summary.costUSD, 0.305, accuracy: 1e-9)
    }
}
