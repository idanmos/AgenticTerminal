import Foundation

enum RemoteControlProtocol {
    static let serviceType = "agentic-remote"
    static let macPeerPrefix = "Mac"
    static let phonePeerPrefix = "iPhone"

    /// A fixed token the phone seals with the candidate key during pairing. The Mac opens it with
    /// the key derived from the code it is showing; a successful open proves both sides hold the
    /// same key. This is how a wrong code surfaces as an explicit rejection rather than silence.
    static let pairingProof = Data("AgenticTerminal.pair.proof.v1".utf8)
}

/// Plaintext control messages that drive the Apple-style pairing handshake. They travel OUTSIDE
/// the encrypted data channel (`RemoteFrame.data`) because, until a code is verified, the two
/// sides share no key and cannot read each other's sealed payloads.
enum PairingMessage: Codable, Hashable {
    /// Phone -> Mac, immediately after connecting. Identifies the device so the Mac can decide
    /// whether it is already trusted.
    case hello(deviceID: String, deviceName: String)
    /// Mac -> Phone: this is a new device; show the code-entry screen. Carries the Mac's one-time
    /// ECDH public key and the per-pairing salt; `macID` lets the phone remember this Mac once paired.
    case codeRequired(macID: String, macName: String, ephemeralPublicKey: Data, salt: Data)
    /// Mac -> Phone: device recognized; reuse the remembered key, no code needed.
    case resumed(macID: String)
    /// Phone -> Mac: I have no remembered key for you (e.g. the app was reinstalled); treat me as
    /// a new device and show a code.
    case needsCode
    /// Phone -> Mac: the phone's one-time ECDH public key plus a proof sealed with the session key
    /// it derived from (its private key, the Mac's public key, the code, the salt).
    case confirm(deviceID: String, ephemeralPublicKey: Data, proof: Data)
    /// Mac -> Phone: proof accepted, we are paired.
    case paired
    /// Mac -> Phone: proof rejected (wrong code) or the pairing lapsed.
    case failed(reason: String)
}

/// The transport envelope. Every byte over the Multipeer link is one of these so the receiver can
/// tell a clear-text handshake message apart from a sealed application payload.
enum RemoteFrame: Codable, Hashable {
    case pairing(PairingMessage)
    /// A sealed (`AES-256-GCM`) `RemoteCommand`/`RemoteEvent`, or - when encryption is off - the
    /// raw JSON for one.
    case data(Data)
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
    case paused = "Paused"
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
        case .paused:
            return "hand.raised.fill"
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
    /// Fleet panic stop - interrupt every active agent at once.
    case interruptAll
    case duplicate(sessionID: UUID)
    case close(sessionID: UUID)
    case reopenLastClosed
    case sendInput(sessionID: UUID, text: String)
    case rename(sessionID: UUID, title: String)
    /// Resize the Mac PTY to match the remote terminal grid.
    case resizeTerminal(sessionID: UUID, cols: Int, rows: Int)
    /// Start streaming a session's raw terminal output to this client (for the live mirror).
    case subscribeOutput(sessionID: UUID)
    /// Stop streaming a session's output.
    case unsubscribeOutput(sessionID: UUID)
}

enum RemoteEvent: Codable, Hashable {
    case snapshot(RemoteWorkspaceSnapshot)
    case error(String)
    case accepted(String)
    /// Reset the remote terminal emulator before replaying retained bytes for a subscribed session.
    case resetOutput(sessionID: UUID)
    /// Raw terminal bytes for a subscribed session. Replay is preceded by `.resetOutput`; later
    /// chunks are live increments. `Data` is base64 in JSON.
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
