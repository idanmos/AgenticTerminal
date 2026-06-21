import Foundation

/// Lightweight workspace summary shared from the Watch app to its widget/complication through an
/// App Group. The widget runs in a separate process and cannot see `WCSession`, so the Watch app
/// writes this on every snapshot and the widget reads it back.
struct WatchWidgetSummary: Codable {
    var sessionCount: Int
    var attentionCount: Int
    var workspaceName: String

    static let empty = WatchWidgetSummary(sessionCount: 0, attentionCount: 0, workspaceName: "Agentic")

    /// App Group both targets share. Must match the App Groups capability on each target.
    static let appGroup = "group.com.idanmoshe.AgenticTerminalRemote"
    static let storageKey = "watchWidgetSummary"

    /// Persists the summary to the shared App Group container.
    func save() {
        guard let defaults = UserDefaults(suiteName: Self.appGroup),
              let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    /// Reads the latest summary the Watch app wrote, or `.empty` if none yet.
    static func load() -> WatchWidgetSummary {
        guard let defaults = UserDefaults(suiteName: appGroup),
              let data = defaults.data(forKey: storageKey),
              let summary = try? JSONDecoder().decode(WatchWidgetSummary.self, from: data) else {
            return .empty
        }
        return summary
    }
}
