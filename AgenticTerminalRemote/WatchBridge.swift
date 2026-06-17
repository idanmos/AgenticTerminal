import Foundation
import WatchConnectivity

/// Relays between the Apple Watch and the Mac. The Watch cannot run MultipeerConnectivity,
/// so the iPhone forwards `RemoteCommand`s up to the Mac (via `RemoteControlClient`) and
/// mirrors each `RemoteWorkspaceSnapshot` down to the Watch through `WCSession`.
@MainActor
final class WatchBridge: NSObject, ObservableObject {
    private let client: RemoteControlClient
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    /// The most recent snapshot, retained so we can re-push it when the Watch activates or
    /// reconnects after the workspace value has already settled (i.e. no further `onChange` fires).
    private var latestSnapshot: RemoteWorkspaceSnapshot?

    init(client: RemoteControlClient) {
        self.client = client
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Pushes the latest workspace state to the Watch as application context (last-value-wins,
    /// delivered even when the Watch app is in the background).
    func sync(_ snapshot: RemoteWorkspaceSnapshot?) {
        latestSnapshot = snapshot
        guard let snapshot, WCSession.default.activationState == .activated else { return }
        guard let data = try? encoder.encode(snapshot) else { return }
        try? WCSession.default.updateApplicationContext(["snapshot": data])
    }

    private func forwardToMac(_ data: Data) {
        guard let command = try? decoder.decode(RemoteCommand.self, from: data) else { return }
        client.send(command)
    }
}

extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message["command"] as? Data else { return }
        Task { @MainActor in forwardToMac(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let data = userInfo["command"] as? Data else { return }
        Task { @MainActor in forwardToMac(data) }
    }

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        // The Watch typically activates after the workspace has already settled, so re-push the
        // last snapshot now rather than waiting for the next `onChange`.
        Task { @MainActor in sync(latestSnapshot) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in sync(latestSnapshot) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Reactivate so a newly-paired Watch can reconnect.
        WCSession.default.activate()
    }
}
