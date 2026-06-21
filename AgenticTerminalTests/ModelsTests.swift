import XCTest
@testable import AgenticTerminal

final class ModelsTests: XCTestCase {
    func testProfileCommandsIconsAndAgentClassification() {
        let expectations: [(SessionProfile, String, String, Bool)] = [
            (.terminal, "$SHELL -l", "terminal", false),
            (.claudeCode, "claude", "sparkles", true),
            (.codex, "codex", "curlybraces", true),
            (.antigravity, "antigravity", "atom", true),
            (.gemini, "gemini", "diamond", true),
            (.openCode, "opencode", "chevron.left.forwardslash.chevron.right", true),
            (.aider, "aider", "wand.and.stars", true),
            (.goose, "goose", "antenna.radiowaves.left.and.right", true),
            (.amp, "amp", "bolt", true),
            (.custom, "Configure command", "slider.horizontal.3", false)
        ]

        for (profile, launchCommand, icon, isAgent) in expectations {
            let session = TerminalSession(
                title: profile.rawValue,
                cwd: URL(fileURLWithPath: "/tmp"),
                profile: profile,
                status: .ready
            )
            XCTAssertEqual(session.launchCommand, launchCommand, profile.rawValue)
            XCTAssertEqual(profile.systemImage, icon, profile.rawValue)
            XCTAssertEqual(profile.isAgent, isAgent, profile.rawValue)
        }
    }

    func testEmbeddedCommandsForProfiles() {
        let expectations: [(SessionProfile, String)] = [
            (.terminal, ""),
            (.claudeCode, "claude"),
            (.codex, "codex"),
            (.antigravity, "antigravity"),
            (.gemini, "gemini"),
            (.openCode, "opencode"),
            (.aider, "aider"),
            (.goose, "goose"),
            (.amp, "amp")
        ]

        for (profile, command) in expectations {
            let session = TerminalSession(
                title: profile.rawValue,
                cwd: URL(fileURLWithPath: "/tmp"),
                profile: profile,
                status: .ready
            )
            XCTAssertEqual(session.embeddedCommand, command, profile.rawValue)
        }
    }

    func testCustomCommandTrimming() {
        let session = TerminalSession(
            title: "Custom",
            cwd: URL(fileURLWithPath: "/tmp"),
            profile: .custom,
            status: .ready,
            customCommand: "  npm test  "
        )

        XCTAssertEqual(session.launchCommand, "npm test")
        XCTAssertEqual(session.embeddedCommand, "npm test")
    }

    func testSessionActivityAndAttentionFlags() {
        let activeStatuses: Set<SessionStatus> = [.running, .needsInput, .blocked, .paused]
        let attentionStatuses: Set<SessionStatus> = [.needsInput, .blocked, .paused]

        for status in SessionStatus.allCases {
            let session = TerminalSession(
                title: status.rawValue,
                cwd: URL(fileURLWithPath: "/tmp"),
                profile: .terminal,
                status: status
            )
            XCTAssertEqual(session.isActive, activeStatuses.contains(status), status.rawValue)
            XCTAssertEqual(session.needsAttention, attentionStatuses.contains(status), status.rawValue)
        }

        let unread = TerminalSession(
            title: "Unread",
            cwd: URL(fileURLWithPath: "/tmp"),
            profile: .terminal,
            status: .ready,
            unreadCount: 2
        )
        XCTAssertTrue(unread.needsAttention)
    }

    func testProfileEnvironment() {
        // Every profile now runs in a real VT/ANSI terminal, so all get a color-capable TTY
        // and none suppress color via TERM=dumb / NO_COLOR.
        for profile in SessionProfile.allCases {
            XCTAssertEqual(profile.environment["TERM"], "xterm-256color", profile.rawValue)
            XCTAssertEqual(profile.environment["COLORTERM"], "truecolor", profile.rawValue)
            XCTAssertNil(profile.environment["NO_COLOR"], profile.rawValue)
            XCTAssertEqual(profile.environment["TERM_PROGRAM"], "AgenticTerminal", profile.rawValue)
        }
    }

    func testStatusIconsAndIDs() {
        let expectations: [(SessionStatus, String)] = [
            (.ready, "circle"),
            (.running, "play.circle.fill"),
            (.needsInput, "keyboard"),
            (.blocked, "pause.circle.fill"),
            (.failed, "exclamationmark.triangle.fill"),
            (.exited, "stop.circle")
        ]

        for (status, icon) in expectations {
            XCTAssertEqual(status.systemImage, icon)
            XCTAssertEqual(status.id, status.rawValue)
        }
    }

    func testDecodingMigratesOldSessionsWithMissingNewFields() throws {
        let json = """
        {
          "id": "00000000-0000-0000-0000-000000000201",
          "title": "Old",
          "cwd": "file:///tmp/",
          "profile": "Terminal",
          "status": "Ready"
        }
        """

        let session = try JSONDecoder().decode(TerminalSession.self, from: Data(json.utf8))

        XCTAssertEqual(session.customCommand, "")
        XCTAssertNil(session.lastLaunchedAt)
        XCTAssertNil(session.lastActivityAt)
        XCTAssertEqual(session.unreadCount, 0)
        XCTAssertNil(session.lastNotification)
    }

    func testWorkspaceSamplesAreWellFormed() {
        XCTAssertFalse(Workspace.sample.sessions.isEmpty)
        XCTAssertEqual(Workspace.uiTesting.sessions.count, 2)
        XCTAssertTrue(Workspace.uiTesting.sessions.allSatisfy(\.isActive))
        XCTAssertEqual(WorkspaceLayout.focus.id, "Focus")
        XCTAssertEqual(WorkspaceLayout.grid.id, "Active")
    }

    func testWorkspaceMetadataSummaryCombinesBranchDirtyStateAndPorts() {
        let clean = WorkspaceMetadata(gitRoot: nil, branch: "main", isDirty: false, listeningPorts: [])
        let dirtyWithPorts = WorkspaceMetadata(gitRoot: nil, branch: "feature/login", isDirty: true, listeningPorts: [3000, 8080])
        let portsOnly = WorkspaceMetadata(gitRoot: nil, branch: nil, isDirty: false, listeningPorts: [5173])
        let prWithChecks = WorkspaceMetadata(
            gitRoot: nil,
            branch: "feature/login",
            isDirty: false,
            listeningPorts: [3000],
            pullRequestNumber: 42,
            checkSummary: "checks passing"
        )

        XCTAssertEqual(clean.summary, "main")
        XCTAssertEqual(dirtyWithPorts.summary, "feature/login * · :3000 :8080")
        XCTAssertEqual(portsOnly.summary, ":5173")
        XCTAssertEqual(prWithChecks.summary, "feature/login · #42 · checks passing · :3000")
    }

    func testPullRequestMetadataParsingSummarizesChecks() {
        let passing = GitWorkspaceInspector.parsePullRequestMetadata("""
        {"number":42,"statusCheckRollup":[{"conclusion":"SUCCESS"},{"conclusion":"SUCCESS"}]}
        """)
        let failing = GitWorkspaceInspector.parsePullRequestMetadata("""
        {"number":43,"statusCheckRollup":[{"conclusion":"SUCCESS"},{"conclusion":"FAILURE"}]}
        """)
        let pending = GitWorkspaceInspector.parsePullRequestMetadata("""
        {"number":44,"statusCheckRollup":[{"status":"IN_PROGRESS"}]}
        """)

        XCTAssertEqual(passing, .init(number: 42, checkSummary: "checks passing"))
        XCTAssertEqual(failing, .init(number: 43, checkSummary: "checks failing"))
        XCTAssertEqual(pending, .init(number: 44, checkSummary: "checks pending"))
        XCTAssertNil(GitWorkspaceInspector.parsePullRequestMetadata("{}"))
    }

    func testProjectActionConfigFiltersInvalidAndDuplicateActions() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let config = """
        {
          "actions": [
            { "name": "Test", "command": "swift test" },
            { "name": "Test", "command": "npm test" },
            { "name": "  ", "command": "echo bad" },
            { "name": "Lint", "command": " swiftlint ", "workingDirectory": "App" }
          ]
        }
        """
        try Data(config.utf8).write(to: root.appendingPathComponent("agenticterminal.json"))

        let actions = WorkspaceStore.loadProjectActions(from: root)

        XCTAssertEqual(actions.map(\.name), ["Test", "Lint"])
        XCTAssertEqual(actions.map(\.command), ["swift test", "swiftlint"])
        XCTAssertEqual(actions.last?.workingDirectory, "App")
    }

    func testAppAppearanceColorSchemeMapping() {
        XCTAssertNil(AppAppearance.system.colorScheme)
        XCTAssertEqual(AppAppearance.light.colorScheme, .light)
        XCTAssertEqual(AppAppearance.dark.colorScheme, .dark)
        XCTAssertEqual(AppAppearance(rawValue: "system"), .system)
        XCTAssertEqual(AppAppearance.storageKey, "appAppearance")
    }

    func testLocalPathResolverFindsRelativeExistingPath() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = root
            .appendingPathComponent("Sources", isDirectory: true)
            .appendingPathComponent("Feature.swift")
        try FileManager.default.createDirectory(
            at: nested.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try "content".write(to: nested, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: root) }

        let resolved = LocalPathResolver.firstExistingPath(
            in: "Needs input: approve edit Sources/Feature.swift:12",
            relativeTo: root
        )

        XCTAssertEqual(resolved?.standardizedFileURL, nested.standardizedFileURL)
    }
}
