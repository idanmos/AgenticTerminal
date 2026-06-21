import Foundation
import OSLog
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

    /// Subsystem "WatchBridge" — stream with: `log stream --predicate 'subsystem == "AgenticRemote.WatchBridge"'`
    nonisolated private static let log = Logger(subsystem: "AgenticRemote.WatchBridge", category: "wc")

    init(client: RemoteControlClient) {
        self.client = client
        super.init()
        guard WCSession.isSupported() else {
            Self.log.error("WCSession not supported on this device")
            return
        }
        WCSession.default.delegate = self
        WCSession.default.activate()
        Self.log.info("activate() called")
    }

    /// Pushes the latest workspace state to the Watch as application context (last-value-wins,
    /// delivered even when the Watch app is in the background).
    func sync(_ snapshot: RemoteWorkspaceSnapshot?) {
        latestSnapshot = snapshot
        let session = WCSession.default
        Self.log.info("""
            sync: snapshot=\(snapshot == nil ? "nil" : "present", privacy: .public) \
            sessions=\(snapshot?.sessions.count ?? -1) \
            activation=\(session.activationState.rawValue) \
            paired=\(session.isPaired) watchAppInstalled=\(session.isWatchAppInstalled) \
            reachable=\(session.isReachable)
            """)
        guard let snapshot, session.activationState == .activated else {
            Self.log.notice("sync: skipped (no snapshot or session not activated)")
            return
        }
        guard let data = try? encoder.encode(snapshot) else {
            Self.log.error("sync: failed to encode snapshot")
            return
        }
        do {
            try session.updateApplicationContext(["snapshot": data])
            Self.log.info("sync: updateApplicationContext OK (\(data.count) bytes)")
        } catch {
            Self.log.error("sync: updateApplicationContext threw: \(error.localizedDescription, privacy: .public)")
        }
        // `updateApplicationContext` is the source of truth for background state, but it is
        // documented as unreliable iPhone->Watch in the Simulator. When the Watch is reachable,
        // also push live via `sendMessage` so updates land immediately (and at all, in the sim).
        if session.isReachable {
            session.sendMessage(["snapshot": data], replyHandler: nil) { error in
                Self.log.error("sync: sendMessage failed: \(error.localizedDescription, privacy: .public)")
            }
            Self.log.info("sync: sendMessage sent (\(data.count) bytes)")
        }
    }

    /// Forwards a transient status line (the Mac's accepted/error reply) to the Watch as a live
    /// message. Only sent when reachable - stale status has no value once the moment has passed.
    func sendStatus(_ message: String) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(["status": message], replyHandler: nil) { error in
            Self.log.error("sendStatus failed: \(error.localizedDescription, privacy: .public)")
        }
        Self.log.info("sendStatus sent")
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
        Self.log.info("activationDidComplete state=\(activationState.rawValue) error=\(error?.localizedDescription ?? "none", privacy: .public)")
        // The Watch typically activates after the workspace has already settled, so re-push the
        // last snapshot now rather than waiting for the next `onChange`.
        Task { @MainActor in sync(latestSnapshot) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Self.log.info("reachabilityDidChange reachable=\(session.isReachable)")
        Task { @MainActor in sync(latestSnapshot) }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Self.log.info("watchStateDidChange paired=\(session.isPaired) watchAppInstalled=\(session.isWatchAppInstalled)")
        Task { @MainActor in sync(latestSnapshot) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Reactivate so a newly-paired Watch can reconnect.
        WCSession.default.activate()
    }
}
