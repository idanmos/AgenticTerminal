import Foundation

/// Installs (and removes) Agentic Terminal as a goose hooks plugin. goose (Open-Plugins hooks, ~v1.35)
/// auto-discovers any `~/.agents/plugins/<name>/hooks/hooks.json` at startup. Two things differ from
/// the Codex/Gemini path: (1) we OWN the plugin directory, so we write our config wholesale instead of
/// merging into a user file (and there's nothing to back up); (2) goose's config is a top-level
/// event->groups map (no `hooks` wrapper key), and its event payload uses goose-native field names
/// (`working_dir`, `event`) which `GooseHookAdapter` decodes.
///
/// The bridge script is written INTO the plugin dir (a no-space path) and referenced unquoted, which
/// sidesteps any uncertainty about whether goose runs the hook command through a shell.
///
/// Caveat: goose's exact hooks.json schema is the least-settled of the supported CLIs; verify against
/// a live install. A mismatch only degrades goose integration (goose logs and continues) - it can't
/// affect the rest of the app, since this writes only into our own plugin directory.
struct GooseHooksInstaller {
    /// `Stop` = turn finished. goose has no dedicated permission event, so `Pre/PostToolUse` give tool
    /// spans but there's no "needs approval" signal (degraded vs Claude/Codex/Gemini).
    static let managedEvents = ["SessionStart", "SessionEnd", "Stop", "UserPromptSubmit", "PreToolUse", "PostToolUse"]
    /// Identifies our plugin for the installed-state check.
    static let commandMarker = "agentic-terminal/scripts/agentic-bridge.sh"

    static var pluginDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".agents/plugins/agentic-terminal", isDirectory: true)
    }
    static var hooksFileURL: URL {
        pluginDirectory.appendingPathComponent("hooks/hooks.json")
    }
    static var scriptURL: URL {
        pluginDirectory.appendingPathComponent("scripts/agentic-bridge.sh")
    }

    func install() throws {
        // Write the bridge script into the plugin dir (no spaces -> no shell-quoting needed).
        try FileManager.default.createDirectory(
            at: Self.scriptURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(AgenticHookBridge.scriptBody.utf8).write(to: Self.scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Self.scriptURL.path)

        // Write our plugin's hooks.json (we own the file).
        try FileManager.default.createDirectory(
            at: Self.hooksFileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let data = try JSONSerialization.data(
            withJSONObject: Self.config(command: "\(Self.scriptURL.path) goose"),
            options: [.prettyPrinted, .sortedKeys]
        )
        try data.write(to: Self.hooksFileURL, options: .atomic)
    }

    func uninstall() throws {
        // We own the plugin dir, so removing our two files is enough to deregister.
        try? FileManager.default.removeItem(at: Self.hooksFileURL)
        try? FileManager.default.removeItem(at: Self.scriptURL)
    }

    /// goose's top-level event -> [ { hooks: [ {type, command} ] } ] map (no `hooks` wrapper key).
    static func config(command: String) -> [String: Any] {
        let entry: [String: Any] = ["hooks": [["type": "command", "command": command]]]
        var result: [String: Any] = [:]
        for event in managedEvents {
            result[event] = [entry]
        }
        return result
    }
}
