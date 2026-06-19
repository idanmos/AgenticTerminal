@preconcurrency import ActivityKit
import Foundation

/// Drives the agent Live Activity from the workspace snapshots the iOS client already receives.
/// Surfaces the single most attention-worthy active session (blocked > needs-input > running) on the
/// lock screen + Dynamic Island, and ends the activity when nothing is active. No cloud, no push -
/// it runs while the app has execution time (the chosen local-while-alive posture).
@MainActor
final class LiveActivityController {
    static let shared = LiveActivityController()

    private var activity: Activity<AgentActivityAttributes>?
    private var activeSessionID: UUID?

    private init() {}

    func sync(with snapshot: RemoteWorkspaceSnapshot?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard let target = pickSession(from: snapshot) else { endActivity(); return }

        let state = AgentActivityAttributes.ContentState(
            statusLabel: target.status.rawValue,
            detail: target.lastNotification ?? target.cwdPath,
            costUSD: 0, // cost is computed on the Mac; a future relay field can carry it
            needsAttention: target.status == .blocked || target.status == .needsInput
        )

        if let activity, activeSessionID == target.id {
            Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
        } else {
            endActivity()
            let attributes = AgentActivityAttributes(sessionTitle: target.title, agentKind: target.profile.rawValue)
            activity = try? Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil))
            activeSessionID = target.id
        }
    }

    private func pickSession(from snapshot: RemoteWorkspaceSnapshot?) -> RemoteSessionSnapshot? {
        let active = (snapshot?.sessions ?? []).filter(\.isActive)
        return active.first { $0.status == .blocked }
            ?? active.first { $0.status == .needsInput }
            ?? active.first { $0.status == .running }
    }

    private func endActivity() {
        let current = activity
        activity = nil
        activeSessionID = nil
        Task { await current?.end(nil, dismissalPolicy: .immediate) }
    }
}
