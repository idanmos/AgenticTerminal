#if os(iOS)
import ActivityKit
import Foundation

/// Live Activity content for a supervised agent, shown on the iOS lock screen + Dynamic Island and
/// mirrored to the Apple Watch Smart Stack. The iOS app starts/updates/ends the activity from the
/// snapshots it already receives over the LAN relay; the widget extension renders this state.
///
/// Lives in RemoteShared so the iOS app and the (forthcoming) widget extension share one type. Guarded
/// by `canImport(ActivityKit)` so it simply doesn't exist on macOS/watchOS targets that also compile
/// RemoteShared.
struct AgentActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        /// "Running", "Needs permission", "Blocked", "Paused", "Finished".
        public var statusLabel: String
        /// The latest prompt / tool / notification line.
        public var detail: String
        /// Local spend so far for this agent, in USD.
        public var costUSD: Double
        /// True when the agent is blocked/needs the user - drives the alerting treatment.
        public var needsAttention: Bool

        public init(statusLabel: String, detail: String, costUSD: Double, needsAttention: Bool) {
            self.statusLabel = statusLabel
            self.detail = detail
            self.costUSD = costUSD
            self.needsAttention = needsAttention
        }
    }

    /// The session being supervised (fixed for the life of the activity).
    public var sessionTitle: String
    public var agentKind: String

    public init(sessionTitle: String, agentKind: String) {
        self.sessionTitle = sessionTitle
        self.agentKind = agentKind
    }
}
#endif
