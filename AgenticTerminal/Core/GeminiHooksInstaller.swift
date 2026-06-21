import Foundation

/// Installs (and removes) Agentic Terminal's bridge entries in Gemini CLI's `~/.gemini/settings.json`.
/// Gemini's hooks (enabled by default since v0.26.0) use the same `{ "hooks": { Event: [...] } }`
/// shape as Codex, so this shares `CommandHookMerge` + `HookConfigFile`. Two differences from Codex:
/// the entry carries a `name`, and the `timeout` is in milliseconds (Codex's is seconds).
struct GeminiHooksInstaller {
    /// `AfterAgent` = turn finished, `Notification` = needs-permission/idle, `Before/AfterTool` = spans,
    /// `BeforeAgent` carries the prompt for a derived title.
    static let managedEvents = ["SessionStart", "SessionEnd", "BeforeAgent", "AfterAgent", "Notification", "BeforeTool", "AfterTool"]
    static let commandMarker = CommandHookMerge.marker
    /// Gemini's hook `timeout` is in milliseconds, and hooks run synchronously in the agent loop, so
    /// keep it short - our bridge is a fire-and-forget forwarder that returns in milliseconds.
    static let timeoutMilliseconds = 10_000
    static let entryName = "agentic-terminal"

    let settingsURL: URL
    let command: String

    init(command: String, settingsURL: URL = GeminiHooksInstaller.defaultSettingsURL) {
        self.command = command
        self.settingsURL = settingsURL
    }

    static var defaultSettingsURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    func install() throws {
        let existing = try HookConfigFile.load(settingsURL)
        try HookConfigFile.backup(settingsURL)
        try HookConfigFile.write(Self.merging(into: existing, command: command), to: settingsURL)
    }

    func uninstall() throws {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return }
        let existing = try HookConfigFile.load(settingsURL)
        try HookConfigFile.backup(settingsURL)
        try HookConfigFile.write(Self.removingManagedHooks(from: existing), to: settingsURL)
    }

    // MARK: - Pure transforms (testable, no I/O)

    static func merging(into settings: [String: Any], command: String) -> [String: Any] {
        CommandHookMerge.merging(
            into: settings, events: managedEvents,
            entry: CommandHookMerge.entry(command: command, timeout: timeoutMilliseconds, name: entryName)
        )
    }

    static func removingManagedHooks(from settings: [String: Any]) -> [String: Any] {
        CommandHookMerge.removing(from: settings, events: managedEvents)
    }
}
