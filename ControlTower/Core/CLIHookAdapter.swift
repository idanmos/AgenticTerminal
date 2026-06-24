import Foundation

/// A per-CLI translator between a coding-agent's hook wire format and our neutral supervision model.
///
/// Claude Code was the first integration, so `HookEvent`/`HookSupervisionEvent` already speak a
/// CLI-agnostic vocabulary. An adapter supplies the two things that genuinely vary between CLIs:
/// how to *decode* the raw POST body into a `HookEvent` (field names differ - e.g. goose uses
/// `working_dir` where Claude/Codex use `cwd`), and how to *interpret* that event's name into a
/// normalized `HookSupervisionEvent` (Codex fires `PermissionRequest` where Claude fires a typed
/// `Notification`). Everything downstream - pane status, the attention Inbox, cost, the watch - is
/// unchanged and never learns which CLI an event came from.
protocol CLIHookAdapter: Sendable {
    /// The session profile whose panes this CLI's events correlate to (used by `resolvePane`).
    var profile: SessionProfile { get }
    /// The identifier the bridge sends in the `X-Agentic-CLI` header, used to route to this adapter.
    var wireID: String { get }
    /// Decode a raw hook POST body into the neutral envelope. Defaults to the shared underscored map.
    func decode(_ body: Data) -> HookEvent?
    /// Map a decoded event to a normalized supervision signal.
    func interpret(_ event: HookEvent) -> HookSupervisionEvent
}

extension CLIHookAdapter {
    /// Most modern hook systems (Claude, Codex, Gemini) deliver underscored JSON whose keys already
    /// match `HookEvent.CodingKeys`, so the default decoder just uses the shared one. CLIs with a
    /// divergent vocabulary (goose's `working_dir`/`event`) override this.
    func decode(_ body: Data) -> HookEvent? { HookEvent.decode(from: body) }
}

/// Claude Code: the original integration. Delegates to the existing `HookEventInterpreter` so the
/// shipped, tested Claude behavior is untouched.
struct ClaudeHookAdapter: CLIHookAdapter {
    let profile: SessionProfile = .claudeCode
    let wireID = "claude"
    func interpret(_ event: HookEvent) -> HookSupervisionEvent {
        HookEventInterpreter.interpret(event)
    }
}

/// OpenAI Codex CLI. Its hooks (`~/.codex/hooks.json`, since ~early 2026) deliver the same
/// underscored JSON shape as Claude, so decoding is shared - only the event vocabulary differs:
/// Codex has an explicit `PermissionRequest` event (no `notification_type` indirection), and `Stop`
/// marks the end of an agent turn.
struct CodexHookAdapter: CLIHookAdapter {
    let profile: SessionProfile = .codex
    let wireID = "codex"
    private static let maxMessageLength = 140

    func interpret(_ event: HookEvent) -> HookSupervisionEvent {
        switch event.hookEventName {
        case "PermissionRequest":
            return .needsPermission(permissionMessage(for: event))
        case "Stop":
            return .turnFinished
        case "SessionStart":
            return .started
        case "SessionEnd":
            return .ended
        case "UserPromptSubmit":
            let prompt = (event.prompt ?? event.message)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .promptSubmitted(prompt)
        case "PreToolUse":
            return .toolStarted(event.toolName ?? "tool")
        case "PostToolUse":
            return .toolFinished(event.toolName ?? "tool")
        case "Notification":
            // Codex rarely emits these, but if it does an untyped notification still wants attention.
            let body = bestMessage(for: event)
            let lowered = body.lowercased()
            if lowered.contains("permission") || lowered.contains("approve") || lowered.contains("allow") {
                return .needsPermission(body)
            }
            return .waitingForInput(body)
        default:
            // SubagentStop, PreCompact, PostCompact, and any future event we don't act on.
            return .ignored
        }
    }

    private func permissionMessage(for event: HookEvent) -> String {
        if let raw = event.message?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return truncated(raw)
        }
        if let tool = event.toolName, !tool.isEmpty {
            return "Permission requested for \(tool)"
        }
        return "Codex needs your approval"
    }

    private func bestMessage(for event: HookEvent) -> String {
        if let raw = event.message?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return truncated(raw)
        }
        return "Agent needs your attention"
    }

    private func truncated(_ text: String) -> String {
        guard text.count > Self.maxMessageLength else { return text }
        let endIndex = text.index(text.startIndex, offsetBy: Self.maxMessageLength)
        return String(text[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }
}

/// Google Gemini CLI. Its hooks (default since v0.26.0) deliver the same underscored JSON shape as
/// Claude/Codex, so decoding is shared. Vocabulary: `AfterAgent` = turn finished, `Notification`
/// (notification_type "ToolPermission") = needs approval, `BeforeAgent` carries the prompt,
/// `Before/AfterTool` = spans.
struct GeminiHookAdapter: CLIHookAdapter {
    let profile: SessionProfile = .gemini
    let wireID = "gemini"
    private static let maxMessageLength = 140

    func interpret(_ event: HookEvent) -> HookSupervisionEvent {
        switch event.hookEventName {
        case "Notification":
            let body = bestMessage(for: event)
            if event.notificationType == "ToolPermission" {
                return .needsPermission(body)
            }
            let lowered = body.lowercased()
            if lowered.contains("permission") || lowered.contains("approve") || lowered.contains("confirm") {
                return .needsPermission(body)
            }
            return .waitingForInput(body)
        case "AfterAgent":
            return .turnFinished
        case "SessionStart":
            return .started
        case "SessionEnd":
            return .ended
        case "BeforeAgent":
            let prompt = (event.prompt ?? event.message)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return prompt.isEmpty ? .ignored : .promptSubmitted(prompt)
        case "BeforeTool":
            return .toolStarted(event.toolName ?? "tool")
        case "AfterTool":
            return .toolFinished(event.toolName ?? "tool")
        default:
            // BeforeModel/AfterModel/BeforeToolSelection/PreCompress and any future event.
            return .ignored
        }
    }

    private func bestMessage(for event: HookEvent) -> String {
        if let raw = event.message?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            guard raw.count > Self.maxMessageLength else { return raw }
            let end = raw.index(raw.startIndex, offsetBy: Self.maxMessageLength)
            return String(raw[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
        }
        if let tool = event.toolName, !tool.isEmpty { return "Permission requested for \(tool)" }
        return "Gemini needs your attention"
    }
}

/// Block's goose CLI. Its plugin hooks use goose-native field names (`working_dir`, `event`,
/// `message`, `tool_output`), so this overrides `decode` to map them onto the neutral envelope,
/// defensively falling back to the Claude-Code-aligned names a pending goose rename may adopt. goose
/// has no permission event, so it yields turn/lifecycle/span signals but never `.needsPermission`.
struct GooseHookAdapter: CLIHookAdapter {
    let profile: SessionProfile = .goose
    let wireID = "goose"

    func decode(_ body: Data) -> HookEvent? {
        guard let raw = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return nil }
        return HookEvent(
            sessionID: raw["session_id"] as? String,
            hookEventName: (raw["event"] as? String) ?? (raw["hook_event_name"] as? String),
            cwd: (raw["working_dir"] as? String) ?? (raw["cwd"] as? String),
            message: raw["message"] as? String,
            notificationType: nil,
            toolName: raw["tool_name"] as? String,
            transcriptPath: raw["transcript_path"] as? String,
            prompt: (raw["prompt"] as? String) ?? (raw["message"] as? String)
        )
    }

    func interpret(_ event: HookEvent) -> HookSupervisionEvent {
        switch event.hookEventName {
        case "Stop":
            return .turnFinished
        case "SessionStart":
            return .started
        case "SessionEnd":
            return .ended
        case "UserPromptSubmit":
            let prompt = (event.prompt ?? event.message)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return prompt.isEmpty ? .ignored : .promptSubmitted(prompt)
        case "PreToolUse":
            return .toolStarted(event.toolName ?? "tool")
        case "PostToolUse", "PostToolUseFailure":
            return .toolFinished(event.toolName ?? "tool")
        default:
            // BeforeReadFile/AfterFileEdit/Before-AfterShellExecution: sub-tool granularity, ignored.
            return .ignored
        }
    }
}

/// Routes an incoming hook POST to the right adapter by its `X-Agentic-CLI` header. Unknown or
/// missing wire ids fall back to Claude, preserving the pre-multi-CLI behavior (Claude's HTTP hook
/// sends no header).
enum CLIHookAdapterRegistry {
    static let all: [any CLIHookAdapter] = [
        ClaudeHookAdapter(), CodexHookAdapter(), GeminiHookAdapter(), GooseHookAdapter()
    ]

    private static let byWireID: [String: any CLIHookAdapter] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.wireID, $0) })

    static func adapter(for wireID: String?) -> any CLIHookAdapter {
        guard let wireID, let adapter = byWireID[wireID] else { return ClaudeHookAdapter() }
        return adapter
    }
}
