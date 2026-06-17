import Foundation
import WatchConnectivity

/// Watch-side counterpart to the iPhone's `WatchBridge`. Receives workspace snapshots from
/// the paired iPhone and sends `RemoteCommand`s back up for the iPhone to relay to the Mac.
@MainActor
final class WatchConnectivityClient: NSObject, ObservableObject {
    @Published private(set) var workspace: RemoteWorkspaceSnapshot?
    @Published private(set) var isReachable = false

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Sends a command to the iPhone. Uses live messaging when the phone is reachable, and falls
    /// back to a queued `transferUserInfo` (delivered when the phone wakes) otherwise.
    func send(_ command: RemoteCommand) {
        guard let data = try? encoder.encode(command) else { return }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(["command": data], replyHandler: nil, errorHandler: nil)
        } else {
            WCSession.default.transferUserInfo(["command": data])
        }
    }

    private func apply(_ data: Data) {
        guard let snapshot = try? decoder.decode(RemoteWorkspaceSnapshot.self, from: data) else { return }
        workspace = snapshot
    }
}

extension WatchConnectivityClient: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        // Read the non-Sendable WCSession's state here, then hop to the main actor with plain values.
        let reachable = session.isReachable
        // `didReceiveApplicationContext` only fires for context that arrives *after* activation, so
        // pick up whatever the iPhone last pushed (it persists across launches) right now.
        let pendingSnapshot = session.receivedApplicationContext["snapshot"] as? Data
        Task { @MainActor in
            isReachable = reachable
            if let pendingSnapshot { apply(pendingSnapshot) }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in isReachable = reachable }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["snapshot"] as? Data else { return }
        Task { @MainActor in apply(data) }
    }
}
