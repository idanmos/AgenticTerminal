import Foundation

/// Shared, non-destructive read/backup/write for a CLI's JSON hook-config file. Every installer
/// (Claude, Codex, Gemini, goose) routes its I/O through here so the safety properties - refuse to
/// touch a file that isn't a JSON object, always back up before changing, write atomically - are
/// guaranteed in one place rather than re-implemented (and re-bugged) per CLI.
enum HookConfigFile {
    /// Loads and parses the file. Absent or empty -> empty dict (a fresh install is fine).
    static func load(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        return try parse(data, source: url)
    }

    /// Parses config bytes into a dictionary. Empty -> empty dict; but a file that parses to a
    /// non-object (e.g. a top-level array) throws rather than collapsing to `[:]`, which would make
    /// an install silently overwrite the user's whole file. (Pure - the testable seam.)
    static func parse(_ data: Data, source: URL) throws -> [String: Any] {
        guard !data.isEmpty else { return [:] }
        let object = try JSONSerialization.jsonObject(with: data)
        guard let dict = object as? [String: Any] else {
            throw HookInstallerError.unexpectedFormat(source)
        }
        return dict
    }

    /// Copies the file to a uniquely-named backup. The unique suffix (ms + random) means two
    /// operations in the same second can't overwrite each other's backup (which could otherwise
    /// clobber the pristine original with an already-modified copy).
    static func backup(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let unique = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8))"
        let backup = url.deletingPathExtension()
            .appendingPathExtension("agentic-backup-\(unique).json")
        try FileManager.default.copyItem(at: url, to: backup)
    }

    static func write(_ settings: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let data = try JSONSerialization.data(
            withJSONObject: settings, options: [.prettyPrinted, .sortedKeys]
        )
        try data.write(to: url, options: .atomic)
    }
}

/// Surfaced (via the per-profile install error) when a CLI's hook-config file exists but isn't a JSON
/// object, so the installer refuses to touch it rather than silently overwriting the user's file.
enum HookInstallerError: LocalizedError {
    case unexpectedFormat(URL)

    var errorDescription: String? {
        switch self {
        case .unexpectedFormat(let url):
            return "\(url.lastPathComponent) isn't a JSON object, so it can't be safely edited. Please check \(url.path)."
        }
    }
}

/// Pure merge/remove transforms for the `{ "hooks": { Event: [ { matcher, hooks: [command...] } ] } }`
/// config shape shared by Codex (`~/.codex/hooks.json`) and Gemini (`~/.gemini/settings.json`). Our
/// own entries are identified by the bridge-script marker in their `command`, so a re-install
/// replaces rather than duplicates them and an uninstall removes only ours.
enum CommandHookMerge {
    /// Substring present in our hook command. Includes the parent directory so it can't over-match an
    /// unrelated user hook that merely runs a similarly named script.
    static let marker = "AgenticTerminal/agentic-bridge.sh"

    /// One matcher group wrapping our command hook. `timeout` units are CLI-specific (Codex: seconds;
    /// Gemini: milliseconds). `name` is included only where the CLI's schema uses it (Gemini).
    static func entry(command: String, timeout: Int, name: String?) -> [String: Any] {
        var hook: [String: Any] = ["type": "command", "command": command, "timeout": timeout]
        if let name { hook["name"] = name }
        return ["matcher": "*", "hooks": [hook]]
    }

    static func merging(into settings: [String: Any], events: [String], entry: [String: Any]) -> [String: Any] {
        var result = settings
        var hooks = (result["hooks"] as? [String: Any]) ?? [:]
        for event in events {
            var groups = (hooks[event] as? [[String: Any]]) ?? []
            groups.removeAll { isOurs($0) }
            groups.append(entry)
            hooks[event] = groups
        }
        result["hooks"] = hooks
        return result
    }

    static func removing(from settings: [String: Any], events: [String]) -> [String: Any] {
        var result = settings
        guard var hooks = result["hooks"] as? [String: Any] else { return result }
        for event in events {
            guard var groups = hooks[event] as? [[String: Any]] else { continue }
            groups.removeAll { isOurs($0) }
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

    static func isOurs(_ group: [String: Any]) -> Bool {
        guard let inner = group["hooks"] as? [[String: Any]] else { return false }
        return inner.contains { ($0["command"] as? String)?.contains(marker) == true }
    }
}
