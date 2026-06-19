import Foundation

/// Installs (and removes) Agentic Terminal's HTTP hook entries in the user's Claude Code
/// `settings.json`, so Claude Code POSTs lifecycle events to our loopback listener. Edits are
/// non-destructive: the user's other settings and other hooks are preserved, a timestamped backup is
/// written before any change, and our own entries are identified by the marker in their URL so a
/// re-install replaces rather than duplicates them.
struct ClaudeHooksInstaller {
    /// Events we subscribe to. Mirrors what `HookEventInterpreter` acts on.
    static let managedEvents = ["Notification", "Stop", "SessionStart", "SessionEnd"]
    /// Marker substring present in our listener URLs, used to find/replace only our own entries.
    static let urlMarker = "/agentic-hook/"
    /// Claude Code holds an HTTP hook open up to this long - the human-approval window.
    static let timeoutSeconds = 600

    let settingsURL: URL
    let listenerURL: String

    init(listenerURL: String, settingsURL: URL = ClaudeHooksInstaller.defaultSettingsURL) {
        self.listenerURL = listenerURL
        self.settingsURL = settingsURL
    }

    static var defaultSettingsURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    func install() throws {
        let existing = try HookConfigFile.load(settingsURL)
        try HookConfigFile.backup(settingsURL)
        try HookConfigFile.write(Self.merging(into: existing, url: listenerURL), to: settingsURL)
    }

    func uninstall() throws {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return }
        let existing = try HookConfigFile.load(settingsURL)
        try HookConfigFile.backup(settingsURL)
        try HookConfigFile.write(Self.removingManagedHooks(from: existing), to: settingsURL)
    }

    // MARK: - Pure transforms (testable, no I/O)

    /// Returns `settings` with our HTTP hook added to each managed event, replacing any prior entry
    /// of ours and leaving every other key and hook untouched.
    static func merging(into settings: [String: Any], url: String) -> [String: Any] {
        var result = settings
        var hooks = (result["hooks"] as? [String: Any]) ?? [:]

        let ourEntry: [String: Any] = [
            "hooks": [["type": "http", "url": url, "timeout": timeoutSeconds]]
        ]

        for event in managedEvents {
            var groups = (hooks[event] as? [[String: Any]]) ?? []
            groups.removeAll { group in
                guard let inner = group["hooks"] as? [[String: Any]] else { return false }
                return inner.contains { ($0["url"] as? String)?.contains(urlMarker) == true }
            }
            groups.append(ourEntry)
            hooks[event] = groups
        }

        result["hooks"] = hooks
        return result
    }

    /// Returns `settings` with only our injected hook entries removed (and now-empty event arrays
    /// pruned), preserving everything else.
    static func removingManagedHooks(from settings: [String: Any]) -> [String: Any] {
        var result = settings
        guard var hooks = result["hooks"] as? [String: Any] else { return result }

        for event in managedEvents {
            guard var groups = hooks[event] as? [[String: Any]] else { continue }
            groups.removeAll { group in
                guard let inner = group["hooks"] as? [[String: Any]] else { return false }
                return inner.contains { ($0["url"] as? String)?.contains(urlMarker) == true }
            }
            if groups.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = groups
            }
        }

        if hooks.isEmpty {
            result.removeValue(forKey: "hooks")
        } else {
            result["hooks"] = hooks
        }
        return result
    }

}
