import Foundation

/// Manages the on-disk bridge script and the launch-written listener-URL file that let stdin-based
/// CLIs (Codex, and later Gemini/goose) reach our loopback HTTP listener.
///
/// Why a script instead of a compiled helper: these CLIs run a *shell command* hook and hand it the
/// event JSON on stdin - they don't speak HTTP. A tiny `curl` script bridges that gap with no signed
/// helper binary (and so no extra notarized target). Crucially, the listener URL (random port + token)
/// rotates every launch, so the script reads it from a file the app rewrites on startup - the
/// installed config therefore stays valid across relaunches, and the script *fails open* (exits 0
/// without POSTing) whenever the app isn't running, so a hook never blocks the user's agent.
enum AgenticHookBridge {
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AgenticTerminal", isDirectory: true)
    }

    /// File the app writes its current loopback listener URL into, and the script reads at hook time.
    static var listenerURLFile: URL {
        supportDirectory.appendingPathComponent("agentic-listener.url")
    }

    /// The shared bridge script. The hook command invokes it as `<scriptPath> <cli-wire-id>`.
    static var scriptFile: URL {
        supportDirectory.appendingPathComponent("agentic-bridge.sh")
    }

    static let scriptBody = """
    #!/bin/sh
    # Agentic Terminal hook bridge. Forwards a coding-agent CLI hook event (JSON on stdin) to
    # Agentic Terminal's loopback listener. $1 = CLI wire id (codex, gemini, goose...).
    # Managed by Agentic Terminal - do not edit.
    CLI="${1:-claude}"
    URL_FILE="$HOME/Library/Application Support/AgenticTerminal/agentic-listener.url"
    URL="$(cat "$URL_FILE" 2>/dev/null)"
    # Fail open: if the app isn't running (no URL file) the agent is never blocked.
    [ -z "$URL" ] && exit 0
    # Only ever forward to our own loopback listener, even if the URL file was tampered with -
    # the event payload (prompts, tool args) must never leave the host.
    case "$URL" in
      http://127.0.0.1:*) ;;
      *) exit 0 ;;
    esac
    # Capture the response (for a future approve/deny protocol) but ALWAYS exit 0: a down, slow, or
    # stale listener must never block or fail the user's agent. The short timeouts bound any stall;
    # when a blocking-approval feature lands it will need a longer, decision-gated window.
    RESPONSE="$(curl -s --max-time 30 --connect-timeout 2 \\
      -X POST -H "Content-Type: application/json" -H "X-Agentic-CLI: $CLI" \\
      --data-binary @- "$URL" 2>/dev/null)"
    printf '%s' "$RESPONSE"
    exit 0
    """

    /// Writes the current listener URL (or removes the file when the listener stops, so hooks fail
    /// open). Called by `HookSupervisor` whenever the listener URL resolves or the app shuts down.
    static func writeListenerURL(_ url: String?) {
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        guard let url else {
            try? FileManager.default.removeItem(at: listenerURLFile)
            return
        }
        try? Data(url.utf8).write(to: listenerURLFile, options: .atomic)
        // The URL embeds the listener's only auth token, so keep it owner-readable only.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: listenerURLFile.path)
    }

    /// Writes the bridge script and marks it executable. Idempotent.
    static func installScript() throws {
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try Data(scriptBody.utf8).write(to: scriptFile, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptFile.path)
    }

    /// The hook command for a given CLI: the script path (shell-quoted - Application Support has a
    /// space, and a home dir could even contain a quote) followed by the wire id.
    static func hookCommand(for wireID: String) -> String {
        "\(shellSingleQuoted(scriptFile.path)) \(wireID)"
    }

    /// POSIX single-quote escaping: wrap in single quotes and replace each embedded `'` with `'\\''`,
    /// so a path containing a single quote can't break out of the quoting into command injection.
    static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Installs (and removes) Agentic Terminal's bridge entries in Codex's `~/.codex/hooks.json`, so
/// Codex routes lifecycle events through our bridge script to the loopback listener. The config shape
/// and safety contract are shared with Gemini via `CommandHookMerge` + `HookConfigFile`; only the
/// file path, event set, and timeout units differ.
struct CodexHooksInstaller {
    /// Events we subscribe to. `PermissionRequest` is Codex's explicit approval gate.
    static let managedEvents = ["SessionStart", "Stop", "PermissionRequest", "UserPromptSubmit", "PostToolUse"]
    static let commandMarker = CommandHookMerge.marker
    /// Codex's hook `timeout` is in seconds.
    static let timeoutSeconds = 600

    let settingsURL: URL
    let command: String

    init(command: String, settingsURL: URL = CodexHooksInstaller.defaultSettingsURL) {
        self.command = command
        self.settingsURL = settingsURL
    }

    static var defaultSettingsURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("hooks.json")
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
            entry: CommandHookMerge.entry(command: command, timeout: timeoutSeconds, name: nil)
        )
    }

    static func removingManagedHooks(from settings: [String: Any]) -> [String: Any] {
        CommandHookMerge.removing(from: settings, events: managedEvents)
    }
}
