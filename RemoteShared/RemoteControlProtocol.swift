import Foundation

enum RemoteControlProtocol {
    static let serviceType = "agentic-remote"
    static let macPeerPrefix = "Mac"
    static let phonePeerPrefix = "iPhone"
}

enum RemoteProfile: String, CaseIterable, Identifiable, Codable, Hashable {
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
}

enum RemoteSessionStatus: String, Codable, Hashable, CaseIterable {
    case ready = "Ready"
    case running = "Running"
    case needsInput = "Needs Input"
    case blocked = "Blocked"
    case failed = "Failed"
    case exited = "Exited"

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
        case .failed:
            return "exclamationmark.triangle.fill"
        case .exited:
            return "stop.circle"
        }
    }
}

struct RemoteSessionSnapshot: Identifiable, Codable, Hashable {
    let id: UUID
    let title: String
    let cwdPath: String
    let profile: RemoteProfile
    let status: RemoteSessionStatus
    let unreadCount: Int
    let lastNotification: String?
    let isActive: Bool
}

struct RemoteWorkspaceSnapshot: Codable, Hashable {
    let name: String
    let rootPath: String
    let sessions: [RemoteSessionSnapshot]
    let selectedSessionID: UUID?
    let canReopenClosedSession: Bool
}

enum RemoteCommand: Codable, Hashable {
    case requestSnapshot
    case launch(profile: RemoteProfile)
    case focus(sessionID: UUID)
    case interrupt(sessionID: UUID)
    case duplicate(sessionID: UUID)
    case close(sessionID: UUID)
    case reopenLastClosed
    case sendInput(sessionID: UUID, text: String)
    case rename(sessionID: UUID, title: String)
    /// Start streaming a session's raw terminal output to this client (for the live mirror).
    case subscribeOutput(sessionID: UUID)
    /// Stop streaming a session's output.
    case unsubscribeOutput(sessionID: UUID)
}

enum RemoteEvent: Codable, Hashable {
    case snapshot(RemoteWorkspaceSnapshot)
    case error(String)
    case accepted(String)
    /// Raw terminal bytes for a subscribed session. The first chunk after subscribing is the
    /// full scrollback replay; subsequent chunks are live increments. `Data` is base64 in JSON.
    case output(sessionID: UUID, data: Data)
}

extension RemoteSessionSnapshot {
    static var preview: RemoteSessionSnapshot {
        RemoteSessionSnapshot(
            id: UUID(),
            title: "Codex",
            cwdPath: "~/Developer/personal/AgenticTerminal",
            profile: .codex,
            status: .needsInput,
            unreadCount: 2,
            lastNotification: "Apply this change? (y/n)",
            isActive: true
        )
    }
}

extension RemoteWorkspaceSnapshot {
    static var preview: RemoteWorkspaceSnapshot {
        RemoteWorkspaceSnapshot(
            name: "AgenticTerminal",
            rootPath: "~/Developer/personal/AgenticTerminal",
            sessions: [
                .preview,
                RemoteSessionSnapshot(id: UUID(), title: "Shell", cwdPath: "~", profile: .terminal,
                                      status: .ready, unreadCount: 0, lastNotification: nil, isActive: false)
            ],
            selectedSessionID: nil,
            canReopenClosedSession: true
        )
    }
}
