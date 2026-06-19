import Foundation

/// Cross-process signals between the widget extension (Control Center controls) and the app, via the
/// shared App Group. A control can't reach the live LAN connection itself, so it records a request
/// that the app fulfills the moment it next becomes active.
enum ControlSignals {
    static let appGroup = "group.com.idanmoshe.AgenticTerminalRemote"
    private static let stopAllRequestedAtKey = "controlStopAllRequestedAt"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    /// Records a "stop all agents" request from a Control Center control (a monotonic timestamp).
    static func requestStopAll() {
        defaults?.set(Date().timeIntervalSince1970, forKey: stopAllRequestedAtKey)
    }

    /// Returns true once for a request newer than `lastSeen`, advancing the watermark so the same
    /// request isn't fulfilled twice.
    static func consumeStopAllRequest(lastSeen: inout Double) -> Bool {
        let requestedAt = defaults?.double(forKey: stopAllRequestedAtKey) ?? 0
        guard requestedAt > lastSeen else { return false }
        lastSeen = requestedAt
        return true
    }
}
