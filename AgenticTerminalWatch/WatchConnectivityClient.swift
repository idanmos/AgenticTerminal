import Foundation
import OSLog
import WatchConnectivity
import WidgetKit

/// Watch-side counterpart to the iPhone's `WatchBridge`. Receives workspace snapshots from
/// the paired iPhone and sends `RemoteCommand`s back up for the iPhone to relay to the Mac.
@MainActor
final class WatchConnectivityClient: NSObject, ObservableObject {
    @Published private(set) var workspace: RemoteWorkspaceSnapshot?
    @Published private(set) var isReachable = false
    /// The most recent transient status line from the Mac (accepted/error), for a brief banner.
    @Published var lastStatus: String?

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Subsystem "WatchClient" — stream with: `log stream --predicate 'subsystem == "AgenticWatch.Client"'`
    nonisolated private static let log = Logger(subsystem: "AgenticWatch.Client", category: "wc")

    override init() {
        super.init()
        guard WCSession.isSupported() else {
            Self.log.error("WCSession not supported")
            return
        }
        WCSession.default.delegate = self
        WCSession.default.activate()
        Self.log.info("activate() called")
    }

    /// Sends a command to the iPhone. Uses live messaging when the phone is reachable, and falls
    /// back to a queued `transferUserInfo` (delivered when the phone wakes) otherwise.
    func send(_ command: RemoteCommand) {
        guard let data = try? encoder.encode(command) else { return }
        if WCSession.default.isReachable {
            // Reachability can flip between the check and the call, so always provide an error
            // handler that falls back to a queued transferUserInfo - otherwise an Approve/Deny/
            // Interrupt could be silently dropped after the UI already played a success haptic.
            WCSession.default.sendMessage(
                ["command": data],
                replyHandler: nil,
                errorHandler: Self.queueCommandForLater(data)
            )
        } else {
            WCSession.default.transferUserInfo(["command": data])
        }
    }

    func clearStatus() {
        lastStatus = nil
    }

    private func apply(_ data: Data, source: String) {
        do {
            let snapshot = try decoder.decode(RemoteWorkspaceSnapshot.self, from: data)
            workspace = snapshot
            Self.log.info("apply(\(source, privacy: .public)): decoded snapshot, sessions=\(snapshot.sessions.count)")
            updateWidget(snapshot)
        } catch {
            Self.log.error("apply(\(source, privacy: .public)): decode failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Mirrors the snapshot into the shared App Group and refreshes the complication/Smart Stack.
    private func updateWidget(_ snapshot: RemoteWorkspaceSnapshot) {
        let attention = snapshot.sessions.filter { $0.status == .needsInput || $0.status == .blocked }.count
        WatchWidgetSummary(
            sessionCount: snapshot.sessions.count,
            attentionCount: attention,
            workspaceName: snapshot.name
        ).save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    nonisolated private static func queueCommandForLater(_ data: Data) -> (Error) -> Void {
        { _ in
            WCSession.default.transferUserInfo(["command": data])
        }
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
        Self.log.info("""
            activationDidComplete state=\(activationState.rawValue) \
            error=\(error?.localizedDescription ?? "none", privacy: .public) \
            reachable=\(reachable) pendingContext=\(pendingSnapshot == nil ? "nil" : "present", privacy: .public)
            """)
        Task { @MainActor in
            isReachable = reachable
            if let pendingSnapshot { apply(pendingSnapshot, source: "activation-receivedContext") }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Self.log.info("reachabilityDidChange reachable=\(reachable)")
        Task { @MainActor in isReachable = reachable }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["snapshot"] as? Data else {
            Self.log.notice("didReceiveApplicationContext: no snapshot key")
            return
        }
        Self.log.info("didReceiveApplicationContext: \(data.count) bytes")
        Task { @MainActor in apply(data, source: "didReceiveApplicationContext") }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let data = message["snapshot"] as? Data {
            Self.log.info("didReceiveMessage: snapshot \(data.count) bytes")
            Task { @MainActor in apply(data, source: "didReceiveMessage") }
        } else if let status = message["status"] as? String {
            Self.log.info("didReceiveMessage: status")
            Task { @MainActor in lastStatus = status }
        } else {
            Self.log.notice("didReceiveMessage: unknown payload")
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let data = userInfo["snapshot"] as? Data else {
            Self.log.notice("didReceiveUserInfo: no snapshot key")
            return
        }
        Self.log.info("didReceiveUserInfo: snapshot \(data.count) bytes")
        Task { @MainActor in apply(data, source: "didReceiveUserInfo") }
    }
}
