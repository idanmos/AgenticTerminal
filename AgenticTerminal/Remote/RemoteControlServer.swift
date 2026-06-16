import Foundation
import CryptoKit
@preconcurrency import MultipeerConnectivity
import Observation

@MainActor
@Observable
final class RemoteControlServer: NSObject {
    private(set) var isRunning = false
    private(set) var connectedPeerNames: [String] = []
    private(set) var lastErrorMessage: String?

    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private var peerID: MCPeerID?
    @ObservationIgnored nonisolated(unsafe) private var session: MCSession?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private let encoder = JSONEncoder()
    @ObservationIgnored private let decoder = JSONDecoder()
    @ObservationIgnored private var cryptoKey: SymmetricKey?
    /// Per-peer live-output subscription: which session it is watching and the runtime observer token.
    @ObservationIgnored private var outputSubscriptions: [MCPeerID: (sessionID: UUID, token: UUID)] = [:]

    /// Whether end-to-end encryption is active for this session.
    var isEncrypted: Bool { cryptoKey != nil }

    func configure(store: WorkspaceStore) {
        self.store = store
    }

    func start() {
        guard !isRunning else { return }
        configureEncryption()

        let displayName = "\(RemoteControlProtocol.macPeerPrefix) \(Host.current().localizedName ?? "Agentic Terminal")"
        let peerID = MCPeerID(displayName: displayName)
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        let advertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: ["app": "AgenticTerminal"],
            serviceType: RemoteControlProtocol.serviceType
        )

        session.delegate = self
        advertiser.delegate = self

        self.peerID = peerID
        self.session = session
        self.advertiser = advertiser
        advertiser.startAdvertisingPeer()

        isRunning = true
        lastErrorMessage = nil
    }

    func stop() {
        for peerID in outputSubscriptions.keys { unsubscribeOutput(for: peerID) }
        advertiser?.stopAdvertisingPeer()
        session?.disconnect()
        advertiser = nil
        session = nil
        peerID = nil
        connectedPeerNames = []
        isRunning = false
    }

    func broadcastSnapshot() {
        send(.snapshot(snapshot()), to: session?.connectedPeers ?? [])
    }

    /// Re-reads the encryption settings. Call when the encryption toggle changes so a running
    /// session picks up the new key (or drops it) without a restart.
    func configureEncryption() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: RemoteControlSettings.encryptionEnabledKey) else {
            cryptoKey = nil
            return
        }
        cryptoKey = RemoteCrypto.deriveKey(pairingCode: Self.currentPairingCode())
    }

    /// The persisted pairing code, generating and storing one on first use.
    static func currentPairingCode() -> String {
        let defaults = UserDefaults.standard
        if let code = defaults.string(forKey: RemoteControlSettings.pairingCodeKey), !code.isEmpty {
            return code
        }
        let code = RemoteCrypto.randomPairingCode()
        defaults.set(code, forKey: RemoteControlSettings.pairingCodeKey)
        return code
    }

    private func handle(_ command: RemoteCommand, from peerID: MCPeerID) {
        guard let store else {
            send(.error("Mac app is not ready."), to: [peerID])
            return
        }

        switch command {
        case .requestSnapshot:
            send(.snapshot(snapshot()), to: [peerID])

        case .launch(let profile):
            guard let sessionProfile = profile.sessionProfile else {
                send(.error("Unsupported profile."), to: [peerID])
                return
            }
            store.addSession(profile: sessionProfile)
            send(.accepted("Started \(profile.rawValue)."), to: [peerID])
            broadcastSnapshot()

        case .focus(let sessionID):
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [peerID])
                return
            }
            store.focusSession(session)
            send(.accepted("Focused \(session.title)."), to: [peerID])
            broadcastSnapshot()

        case .interrupt(let sessionID):
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [peerID])
                return
            }
            store.sendInterrupt(to: session)
            send(.accepted("Sent interrupt to \(session.title)."), to: [peerID])
            broadcastSnapshot()

        case .duplicate(let sessionID):
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [peerID])
                return
            }
            store.duplicateSession(session)
            send(.accepted("Duplicated \(session.title)."), to: [peerID])
            broadcastSnapshot()

        case .close(let sessionID):
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [peerID])
                return
            }
            if UserDefaults.standard.bool(forKey: RemoteControlSettings.confirmsDestructiveActionsKey), session.isActive {
                send(.error("Close \(session.title) from the Mac to confirm."), to: [peerID])
                return
            }
            store.requestCloseSession(session)
            send(.accepted("Closed \(session.title)."), to: [peerID])
            broadcastSnapshot()

        case .reopenLastClosed:
            _ = store.reopenLastClosedSession()
            send(.accepted("Reopened the last closed session."), to: [peerID])
            broadcastSnapshot()

        case .sendInput(let sessionID, let text):
            guard UserDefaults.standard.bool(forKey: RemoteControlSettings.allowTextInputKey) else {
                send(.error("Remote text input is disabled in Mac settings."), to: [peerID])
                return
            }
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [peerID])
                return
            }
            store.runtime(for: session).write(text)
            send(.accepted("Sent input to \(session.title)."), to: [peerID])
            broadcastSnapshot()

        case .rename(let sessionID, let title):
            guard var session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [peerID])
                return
            }
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                send(.error("Name cannot be empty."), to: [peerID])
                return
            }
            session.title = trimmed
            store.update(session)
            send(.accepted("Renamed to \(trimmed)."), to: [peerID])
            broadcastSnapshot()

        case .subscribeOutput(let sessionID):
            subscribeOutput(sessionID: sessionID, for: peerID)

        case .unsubscribeOutput:
            unsubscribeOutput(for: peerID)
        }
    }

    /// Attaches a raw-output observer for the requested session and streams bytes to this peer.
    /// `addRawObserver` replays the current scrollback immediately, so the phone reconstructs the
    /// full screen before live increments arrive.
    private func subscribeOutput(sessionID: UUID, for peerID: MCPeerID) {
        guard let store, let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
            send(.error("Session not found."), to: [peerID])
            return
        }
        unsubscribeOutput(for: peerID)

        let runtime = store.runtime(for: session)
        let token = runtime.addRawObserver { [weak self] bytes in
            let data = Data(bytes)
            Task { @MainActor in
                self?.send(.output(sessionID: sessionID, data: data), to: [peerID])
            }
        }
        outputSubscriptions[peerID] = (sessionID, token)
    }

    private func unsubscribeOutput(for peerID: MCPeerID) {
        guard let subscription = outputSubscriptions.removeValue(forKey: peerID) else { return }
        if let store, let session = store.workspace.sessions.first(where: { $0.id == subscription.sessionID }) {
            store.runtime(for: session).removeRawObserver(subscription.token)
        }
    }

    private func snapshot() -> RemoteWorkspaceSnapshot {
        guard let store else {
            return RemoteWorkspaceSnapshot(
                name: "Agentic Terminal",
                rootPath: "",
                sessions: [],
                selectedSessionID: nil,
                canReopenClosedSession: false
            )
        }
        return RemoteWorkspaceSnapshot(store: store)
    }

    private func send(_ event: RemoteEvent, to peers: [MCPeerID]) {
        guard let session, !peers.isEmpty else { return }

        do {
            let encoded = try encoder.encode(event)
            let payload: Data
            if let cryptoKey {
                guard let sealed = RemoteCrypto.seal(encoded, with: cryptoKey) else {
                    lastErrorMessage = "Could not encrypt remote update."
                    return
                }
                payload = sealed
            } else {
                payload = encoded
            }
            try session.send(payload, toPeers: peers, with: .reliable)
        } catch {
            lastErrorMessage = "Could not send remote update: \(error.localizedDescription)"
        }
    }

    nonisolated private func hopToMain(_ operation: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            operation()
        }
    }
}

extension RemoteControlServer: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        invitationHandler(true, session)
    }

    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didNotStartAdvertisingPeer error: Error
    ) {
        hopToMain { [weak self] in
            self?.lastErrorMessage = "Remote control could not start: \(error.localizedDescription)"
            self?.stop()
        }
    }
}

extension RemoteControlServer: MCSessionDelegate {
    nonisolated func session(
        _ session: MCSession,
        peer peerID: MCPeerID,
        didChange state: MCSessionState
    ) {
        hopToMain { [weak self] in
            self?.connectedPeerNames = session.connectedPeers.map(\.displayName).sorted()
            if state == .connected {
                self?.send(.snapshot(self?.snapshot() ?? RemoteWorkspaceSnapshot(
                    name: "Agentic Terminal",
                    rootPath: "",
                    sessions: [],
                    selectedSessionID: nil,
                    canReopenClosedSession: false
                )), to: [peerID])
            } else if state == .notConnected {
                self?.unsubscribeOutput(for: peerID)
            }
        }
    }

    nonisolated func session(
        _ session: MCSession,
        didReceive data: Data,
        fromPeer peerID: MCPeerID
    ) {
        hopToMain { [weak self] in
            guard let self else { return }
            let plaintext: Data
            if let cryptoKey {
                guard let opened = RemoteCrypto.open(data, with: cryptoKey) else {
                    send(.error("Pairing code mismatch. Re-enter the code shown on your Mac."), to: [peerID])
                    return
                }
                plaintext = opened
            } else {
                plaintext = data
            }
            do {
                let command = try decoder.decode(RemoteCommand.self, from: plaintext)
                handle(command, from: peerID)
            } catch {
                send(.error("Could not read remote command."), to: [peerID])
            }
        }
    }

    nonisolated func session(
        _ session: MCSession,
        didReceive stream: InputStream,
        withName streamName: String,
        fromPeer peerID: MCPeerID
    ) {}

    nonisolated func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {}

    nonisolated func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: Error?
    ) {}
}
