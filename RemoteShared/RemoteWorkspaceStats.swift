import Foundation

/// Aggregate metrics derived from a `RemoteWorkspaceSnapshot`.
///
/// Computed from the snapshot both platforms already exchange, so the macOS host
/// and the iOS/watchOS companions render the same numbers without adding anything
/// to the wire protocol. The macOS side builds it from its live snapshot; the
/// companions build it from the last snapshot they received.
struct RemoteWorkspaceStats: Hashable {
    let totalSessions: Int
    let activeSessions: Int
    let attentionSessions: Int
    let totalUnread: Int
    let statusCounts: [RemoteSessionStatus: Int]
    let profileCounts: [RemoteProfile: Int]

    init(snapshot: RemoteWorkspaceSnapshot) {
        let sessions = snapshot.sessions
        totalSessions = sessions.count
        activeSessions = sessions.filter(\.isActive).count
        attentionSessions = sessions.filter { session in
            session.unreadCount > 0 || session.status == .needsInput || session.status == .blocked
        }.count
        totalUnread = sessions.reduce(0) { $0 + $1.unreadCount }

        var statuses: [RemoteSessionStatus: Int] = [:]
        var profiles: [RemoteProfile: Int] = [:]
        for session in sessions {
            statuses[session.status, default: 0] += 1
            profiles[session.profile, default: 0] += 1
        }
        statusCounts = statuses
        profileCounts = profiles
    }

    /// Status buckets in canonical order, omitting empty ones - for a stable, gap-free chart.
    var orderedStatusCounts: [(status: RemoteSessionStatus, count: Int)] {
        RemoteSessionStatus.allCases.compactMap { status in
            let count = statusCounts[status] ?? 0
            return count > 0 ? (status, count) : nil
        }
    }

    /// Profile buckets in canonical order, omitting empty ones.
    var orderedProfileCounts: [(profile: RemoteProfile, count: Int)] {
        RemoteProfile.allCases.compactMap { profile in
            let count = profileCounts[profile] ?? 0
            return count > 0 ? (profile, count) : nil
        }
    }

    var isEmpty: Bool { totalSessions == 0 }
}
