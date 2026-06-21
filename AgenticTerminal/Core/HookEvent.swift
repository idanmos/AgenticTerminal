import Foundation

/// A structured lifecycle event delivered by a coding-agent CLI's hook system (Claude Code first;
/// the field names follow Claude Code's hook JSON). This is the durable, ground-truth replacement
/// for scraping the TTY: `Notification` distinguishes a genuine permission prompt from an idle
/// prompt, and `Stop` signals the turn actually finished - neither of which TTY text can tell us
/// reliably.
///
/// Decoding is deliberately lenient: every field is optional and unknown keys are ignored, so an
/// evolving hook API (new event names, extra fields) never breaks ingestion.
struct HookEvent: Codable, Equatable, Sendable {
    var sessionID: String?
    var hookEventName: String?
    var cwd: String?
    var message: String?
    var notificationType: String?
    var toolName: String?
    var transcriptPath: String?
    var prompt: String?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case hookEventName = "hook_event_name"
        case cwd
        case message
        case notificationType = "notification_type"
        case toolName = "tool_name"
        case transcriptPath = "transcript_path"
        case prompt
    }

    static func decode(from data: Data) -> HookEvent? {
        try? JSONDecoder().decode(HookEvent.self, from: data)
    }
}

/// What a hook event means for supervision, normalized across event names so the rest of the app
/// doesn't care about the CLI-specific wire vocabulary.
enum HookSupervisionEvent: Equatable, Sendable {
    /// The agent is blocked waiting for the user to approve/deny a tool or permission.
    case needsPermission(String)
    /// The agent is idle, waiting for the user's input/decision (not a hard block).
    case waitingForInput(String)
    /// The agent finished its turn.
    case turnFinished
    /// A session started (carries the agent's session id + cwd, used for pane correlation).
    case started
    /// A session ended.
    case ended
    /// The agent began a tool call (PreToolUse) - a timeline span start, not a status change.
    case toolStarted(String)
    /// The agent finished a tool call (PostToolUse) - a timeline span end.
    case toolFinished(String)
    /// The user submitted a prompt (UserPromptSubmit) - used to derive a human session title.
    case promptSubmitted(String)
    /// An event we deliberately don't surface.
    case ignored
}

/// Pure mapping from a raw hook event to a normalized supervision signal. No I/O - fully testable.
enum HookEventInterpreter {
    private static let maxMessageLength = 140

    static func interpret(_ event: HookEvent) -> HookSupervisionEvent {
        switch event.hookEventName {
        case "Notification":
            return interpretNotification(event)
        case "Stop":
            return .turnFinished
        case "SessionStart":
            return .started
        case "SessionEnd":
            return .ended
        case "PreToolUse":
            // A timeline span start (NOT a status flip). The approve/deny flow handles PreToolUse
            // separately as a blocking decision.
            return .toolStarted(event.toolName ?? "tool")
        case "PostToolUse":
            return .toolFinished(event.toolName ?? "tool")
        case "UserPromptSubmit":
            let prompt = (event.prompt ?? event.message)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .promptSubmitted(prompt)
        case "SubagentStop", "PreCompact":
            return .ignored
        default:
            return .ignored
        }
    }

    private static func interpretNotification(_ event: HookEvent) -> HookSupervisionEvent {
        let body = bestMessage(for: event)
        switch event.notificationType {
        case "permission_prompt":
            return .needsPermission(body)
        case "idle_prompt":
            return .waitingForInput(body)
        default:
            // An untyped notification still means the agent wants attention. If the message itself
            // mentions permission, treat it as a block; otherwise it's an idle waiting prompt.
            let lowered = body.lowercased()
            if lowered.contains("permission") || lowered.contains("approve") || lowered.contains("allow") {
                return .needsPermission(body)
            }
            return .waitingForInput(body)
        }
    }

    private static func bestMessage(for event: HookEvent) -> String {
        let raw = event.message?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty {
            return truncated(raw)
        }
        if let tool = event.toolName, !tool.isEmpty {
            return "Permission requested for \(tool)"
        }
        return "Agent needs your attention"
    }

    private static func truncated(_ text: String) -> String {
        guard text.count > maxMessageLength else { return text }
        let endIndex = text.index(text.startIndex, offsetBy: maxMessageLength)
        return String(text[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }
}
