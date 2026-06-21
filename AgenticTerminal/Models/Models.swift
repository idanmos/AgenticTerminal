import Foundation

struct Workspace: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    var rootPath: URL
    var sessions: [TerminalSession]

    static let sample = Workspace(
        id: UUID(),
        name: "Agentic Terminal",
        rootPath: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Developer/personal"),
        sessions: [
            TerminalSession(
                title: "Shell",
                cwd: URL(fileURLWithPath: NSHomeDirectory()),
                profile: .terminal,
                status: .ready
            ),
            TerminalSession(
                title: "Claude Code",
                cwd: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Developer/personal"),
                profile: .claudeCode,
                status: .ready
            ),
            TerminalSession(
                title: "Codex",
                cwd: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Developer/personal"),
                profile: .codex,
                status: .ready
            ),
            TerminalSession(
                title: "Antigravity",
                cwd: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Developer/personal"),
                profile: .antigravity,
                status: .ready
            )
        ]
    )

    static let uiTesting = Workspace(
        id: UUID(),
        name: "Agentic Terminal UI Tests",
        rootPath: URL(fileURLWithPath: NSTemporaryDirectory()),
        sessions: [
            TerminalSession(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000101")!,
                title: "UI Shell",
                cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
                profile: .terminal,
                status: .running
            ),
            TerminalSession(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000102")!,
                title: "UI Claude Code",
                cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
                profile: .claudeCode,
                status: .running
            )
        ]
    )
}

struct ProjectAction: Identifiable, Hashable, Codable {
    var id: String { name }
    var name: String
    var command: String
    var workingDirectory: String?

    private enum CodingKeys: String, CodingKey {
        case name
        case command
        case workingDirectory
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedCommand: String {
        command.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ProjectActionConfig: Codable, Hashable {
    var actions: [ProjectAction]
}

struct TerminalSession: Identifiable, Hashable, Codable {
    let id: UUID
    var title: String
    var cwd: URL
    var profile: SessionProfile
    var status: SessionStatus
    var customCommand: String
    var lastLaunchedAt: Date?
    var lastActivityAt: Date?
    var unreadCount: Int
    var lastNotification: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case cwd
        case profile
        case status
        case customCommand
        case lastLaunchedAt
        case lastActivityAt
        case unreadCount
        case lastNotification
    }

    init(
        id: UUID = UUID(),
        title: String,
        cwd: URL,
        profile: SessionProfile,
        status: SessionStatus,
        customCommand: String = "",
        lastLaunchedAt: Date? = nil,
        lastActivityAt: Date? = nil,
        unreadCount: Int = 0,
        lastNotification: String? = nil
    ) {
        self.id = id
        self.title = title
        self.cwd = cwd
        self.profile = profile
        self.status = status
        self.customCommand = customCommand
        self.lastLaunchedAt = lastLaunchedAt
        self.lastActivityAt = lastActivityAt
        self.unreadCount = unreadCount
        self.lastNotification = lastNotification
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        cwd = try container.decode(URL.self, forKey: .cwd)
        profile = try container.decode(SessionProfile.self, forKey: .profile)
        status = try container.decode(SessionStatus.self, forKey: .status)
        customCommand = try container.decodeIfPresent(String.self, forKey: .customCommand) ?? ""
        lastLaunchedAt = try container.decodeIfPresent(Date.self, forKey: .lastLaunchedAt)
        lastActivityAt = try container.decodeIfPresent(Date.self, forKey: .lastActivityAt)
        unreadCount = try container.decodeIfPresent(Int.self, forKey: .unreadCount) ?? 0
        lastNotification = try container.decodeIfPresent(String.self, forKey: .lastNotification)
    }

    var isActive: Bool {
        status == .running || status == .needsInput || status == .blocked || status == .paused
    }

    var needsAttention: Bool {
        unreadCount > 0 || status == .needsInput || status == .blocked || status == .paused
    }

    var launchCommand: String {
        switch profile {
        case .terminal:
            return "$SHELL -l"
        case .claudeCode:
            return "claude"
        case .codex:
            return "codex"
        case .antigravity:
            return "antigravity"
        case .gemini:
            return "gemini"
        case .openCode:
            return "opencode"
        case .aider:
            return "aider"
        case .goose:
            return "goose"
        case .amp:
            return "amp"
        case .custom:
            let command = customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            return command.isEmpty ? "Configure command" : command
        }
    }

    var embeddedCommand: String {
        switch profile {
        case .terminal:
            return ""
        case .claudeCode:
            return "claude"
        case .codex:
            return "codex"
        case .antigravity:
            return "antigravity"
        case .gemini:
            return "gemini"
        case .openCode:
            return "opencode"
        case .aider:
            return "aider"
        case .goose:
            return "goose"
        case .amp:
            return "amp"
        case .custom:
            return customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

enum SessionProfile: String, CaseIterable, Identifiable, Hashable, Codable {
    case terminal = "Terminal"
    case claudeCode = "Claude Code"
    case codex = "Codex"
    case antigravity = "Antigravity"
    case gemini = "Gemini"
    case openCode = "OpenCode"
    case aider = "Aider"
    case goose = "Goose"
    case amp = "Amp"
    case custom = "Custom"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .terminal:
            return "terminal"
        case .claudeCode:
            return "sparkles"
        case .codex:
            return "curlybraces"
        case .antigravity:
            return "atom"
        case .gemini:
            return "diamond"
        case .openCode:
            return "chevron.left.forwardslash.chevron.right"
        case .aider:
            return "wand.and.stars"
        case .goose:
            return "antenna.radiowaves.left.and.right"
        case .amp:
            return "bolt"
        case .custom:
            return "slider.horizontal.3"
        }
    }

    var isAgent: Bool {
        self != .terminal && self != .custom
    }

    var environment: [String: String] {
        // Every profile runs in a full VT/ANSI terminal (SwiftTerm), so agents get a real,
        // color-capable TTY just like the shell - no more `TERM=dumb` escape suppression.
        [
            "TERM_PROGRAM": "AgenticTerminal",
            "AGENTIC_TERMINAL": "1",
            "TERM": "xterm-256color",
            "COLORTERM": "truecolor"
        ]
    }
}

enum SessionStatus: String, CaseIterable, Identifiable, Hashable, Codable {
    case ready = "Ready"
    case running = "Running"
    case needsInput = "Needs Input"
    case blocked = "Blocked"
    case paused = "Paused"
    case failed = "Failed"
    case exited = "Exited"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .ready:
            return "circle"
        case .running:
            return "play.circle.fill"
        case .needsInput:
            return "keyboard"
        case .blocked:
            return "pause.circle.fill"
        case .paused:
            return "hand.raised.fill"
        case .failed:
            return "exclamationmark.triangle.fill"
        case .exited:
            return "stop.circle"
        }
    }
}

enum WorkspaceLayout: String, CaseIterable, Identifiable, Codable {
    case focus = "Focus"
    case grid = "Active"

    var id: String { rawValue }
}

extension TerminalSession {
    /// Sample session for SwiftUI previews. Not `#if DEBUG`-gated so unguarded `#Preview`
    /// blocks compile in release builds too.
    static var preview: TerminalSession {
        TerminalSession(
            title: "Claude Code",
            cwd: URL(fileURLWithPath: NSHomeDirectory()),
            profile: .claudeCode,
            status: .running
        )
    }
}
