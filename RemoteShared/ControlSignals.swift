import Foundation

/// Cross-process signals between the widget extension (Control Center controls) and the app, via the
/// shared App Group. A control can't reach the live LAN connection itself, so it records a request
/// that the app fulfills the moment it next becomes active.
enum ControlSignals {
    static let appGroup = "group.com.idanmoshe.AgenticTerminalRemote"
    private static let stopAllRequestedAtKey = "controlStopAllRequestedAt"
    private static let stopAllRequestMaxAge: TimeInterval = 10 * 60

    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static var latestStopAllRequestTimestamp: Double {
        defaults?.double(forKey: stopAllRequestedAtKey) ?? 0
    }

    static func initialStopAllWatermark(now: Date = Date()) -> Double {
        let latest = latestStopAllRequestTimestamp
        guard latest > 0 else { return 0 }
        let age = now.timeIntervalSince1970 - latest
        return age > stopAllRequestMaxAge ? latest : 0
    }

    /// Records a "stop all agents" request from a Control Center control (a monotonic timestamp).
    static func requestStopAll() {
        defaults?.set(Date().timeIntervalSince1970, forKey: stopAllRequestedAtKey)
    }

    /// Returns true once for a request newer than `lastSeen`, advancing the watermark so the same
    /// request isn't fulfilled twice.
    static func consumeStopAllRequest(lastSeen: inout Double) -> Bool {
        let requestedAt = defaults?.double(forKey: stopAllRequestedAtKey) ?? 0
        let now = Date().timeIntervalSince1970
        guard requestedAt <= now,
              now - requestedAt <= stopAllRequestMaxAge else {
            lastSeen = max(lastSeen, requestedAt)
            return false
        }
        guard requestedAt > lastSeen else { return false }
        lastSeen = requestedAt
        return true
    }
}
