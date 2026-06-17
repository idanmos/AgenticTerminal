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

    /// The fresh code currently being shown to pair a new device. Drives the Mac's pairing popup;
    /// nil when no device is mid-pairing. Apple-style: one code per pairing, shown then discarded.
    private(set) var pendingPairing: PendingPairing?

    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private var peerID: MCPeerID?
    @ObservationIgnored nonisolated(unsafe) private var session: MCSession?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private let encoder = JSONEncoder()
    @ObservationIgnored private let decoder = JSONDecoder()

    /// Verified per-peer keys. Each trusted phone has its own remembered secret, so there is no
    /// single global key anymore.
    @ObservationIgnored private var peerKeys: [MCPeerID: SymmetricKey] = [:]
    /// In-flight code pairings: the fresh code and candidate key awaiting the phone's proof.
    @ObservationIgnored private var pendingPeers: [MCPeerID: PendingPeer] = [:]
    /// Device id reported by each connected phone (used to remember it once paired).
    @ObservationIgnored private var peerDeviceIDs: [MCPeerID: String] = [:]
    @ObservationIgnored private var peerNames: [MCPeerID: String] = [:]
    /// Per-peer live-output subscription: which session it is watching and the runtime observer token.
    @ObservationIgnored private var outputSubscriptions: [MCPeerID: (sessionID: UUID, token: UUID)] = [:]

    @ObservationIgnored private lazy var macID = PairingIdentity.selfID(role: "mac")
    @ObservationIgnored private let trustStore = PairingTrustStore(role: "mac")

    /// Whether new connections must complete a pairing-code handshake before issuing commands.
    private var requiresPairing: Bool {
        UserDefaults.standard.bool(forKey: RemoteControlSettings.encryptionEnabledKey)
    }

    private var hostDisplayName: String {
        Host.current().localizedName ?? "Agentic Terminal"
    }

    /// A code being shown on the Mac to pair one device.
    struct PendingPairing: Equatable {
        let deviceName: String
        let code: String
        let peerDisplayName: String
        var didFail = false

        /// Groups the 6-digit code as "482 917" for easier reading aloud.
        var formattedCode: String {
            guard code.count == 6 else { return code }
            let mid = code.index(code.startIndex, offsetBy: 3)
            return "\(code[..<mid]) \(code[mid...])"
        }
    }

    private struct PendingPeer {
        let deviceID: String
        let deviceName: String
        let code: String
        let candidateKey: SymmetricKey
    }

    func configure(store: WorkspaceStore) {
        self.store = store
    }

    func start() {
        guard !isRunning else { return }

        let displayName = "\(RemoteControlProtocol.macPeerPrefix) \(hostDisplayName)"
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
        peerKeys.removeAll()
        pendingPeers.removeAll()
        peerDeviceIDs.removeAll()
        peerNames.removeAll()
        pendingPairing = nil
        connectedPeerNames = []
        isRunning = false
    }

    func broadcastSnapshot() {
        send(.snapshot(snapshot()), to: session?.connectedPeers ?? [])
    }

    /// Dismisses the pairing popup and tells the phone the Mac cancelled. Bound to the popup's
    /// Cancel button.
    func cancelPendingPairing() {
        guard let pending = pendingPairing else { return }
        if let peer = session?.connectedPeers.first(where: { $0.displayName == pending.peerDisplayName }) {
            pendingPeers[peer] = nil
            sendPairing(.failed(reason: "The Mac cancelled pairing."), to: peer)
        }
        pendingPairing = nil
    }

    /// Trusted devices that may reconnect without a code. Surfaced in Settings for management.
    var trustedDevices: [(id: String, name: String)] { trustStore.trustedDevices }

    func forgetTrustedDevice(id: String) { trustStore.forget(id) }

    // MARK: - Pairing handshake

    private func handlePairing(_ message: PairingMessage, from peer: MCPeerID) {
        switch message {
        case .hello(let deviceID, let deviceName):
            peerDeviceIDs[peer] = deviceID
            peerNames[peer] = deviceName

            guard requiresPairing else {
                // Encryption disabled: trust the link as-is (legacy plaintext mode).
                sendPairing(.paired, to: peer)
                return
            }

            if let key = trustStore.key(for: deviceID) {
                // Known device - reuse the remembered key; no code needed.
                peerKeys[peer] = key
                sendPairing(.resumed(macID: macID), to: peer)
            } else {
                beginCodePairing(for: peer, deviceID: deviceID, deviceName: deviceName)
            }

        case .needsCode:
            // Phone could not resume (e.g. reinstalled). Treat it as new.
            let deviceID = peerDeviceIDs[peer] ?? UUID().uuidString
            let deviceName = peerNames[peer] ?? "iPhone"
            beginCodePairing(for: peer, deviceID: deviceID, deviceName: deviceName)

        case .confirm(let deviceID, let proof):
            guard let pending = pendingPeers[peer] else {
                sendPairing(.failed(reason: "Pairing expired. Reconnect to try again."), to: peer)
                return
            }
            if let opened = RemoteCrypto.open(proof, with: pending.candidateKey),
               opened == RemoteControlProtocol.pairingProof {
                peerKeys[peer] = pending.candidateKey
                peerDeviceIDs[peer] = deviceID
                trustStore.remember(pending.candidateKey, for: deviceID, name: pending.deviceName)
                pendingPeers[peer] = nil
                clearPendingPairing(for: peer)
                sendPairing(.paired, to: peer)
                send(.snapshot(snapshot()), to: [peer])
            } else {
                markPendingPairingFailed(for: peer)
                sendPairing(.failed(reason: "Incorrect code. Try again."), to: peer)
            }

        case .codeRequired, .resumed, .paired, .failed:
            break // Mac -> Phone only.
        }
    }

    private func beginCodePairing(for peer: MCPeerID, deviceID: String, deviceName: String) {
        let code = RemoteCrypto.randomPairingCode()
        let key = RemoteCrypto.deriveKey(pairingCode: code)
        pendingPeers[peer] = PendingPeer(deviceID: deviceID, deviceName: deviceName, code: code, candidateKey: key)
        pendingPairing = PendingPairing(deviceName: deviceName, code: code, peerDisplayName: peer.displayName)
        sendPairing(.codeRequired(macID: macID, macName: hostDisplayName), to: peer)
    }

    private func clearPendingPairing(for peer: MCPeerID) {
        if pendingPairing?.peerDisplayName == peer.displayName { pendingPairing = nil }
    }

    private func markPendingPairingFailed(for peer: MCPeerID) {
        guard var pending = pendingPairing, pending.peerDisplayName == peer.displayName else { return }
        pending.didFail = true
        pendingPairing = pending
    }

    private func cleanUp(peer: MCPeerID) {
        unsubscribeOutput(for: peer)
        peerKeys[peer] = nil
        pendingPeers[peer] = nil
        peerDeviceIDs[peer] = nil
        peerNames[peer] = nil
        clearPendingPairing(for: peer)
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

    // MARK: - Transport

    /// Sends an event to peers, sealing it per-peer with that peer's verified key. Peers that have
    /// not finished pairing have no key, so `transmit` drops the send for them.
    private func send(_ event: RemoteEvent, to peers: [MCPeerID]) {
        guard let session, !peers.isEmpty, let payload = try? encoder.encode(event) else { return }
        for peer in peers { transmit(payload: payload, to: peer, on: session) }
    }

    private func transmit(payload: Data, to peer: MCPeerID, on session: MCSession) {
        let body: Data
        if requiresPairing {
            guard let key = peerKeys[peer], let sealed = RemoteCrypto.seal(payload, with: key) else { return }
            body = sealed
        } else {
            body = payload
        }
        guard let frame = try? encoder.encode(RemoteFrame.data(body)) else { return }
        do {
            try session.send(frame, toPeers: [peer], with: .reliable)
        } catch {
            lastErrorMessage = "Could not send remote update: \(error.localizedDescription)"
        }
    }

    private func sendPairing(_ message: PairingMessage, to peer: MCPeerID) {
        guard let session, let frame = try? encoder.encode(RemoteFrame.pairing(message)) else { return }
        try? session.send(frame, toPeers: [peer], with: .reliable)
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
            guard let self else { return }
            connectedPeerNames = session.connectedPeers.map(\.displayName).sorted()
            // The phone drives pairing by sending `.hello` once connected, so there is nothing to
            // push here on `.connected` - we wait for the handshake.
            if state == .notConnected {
                cleanUp(peer: peerID)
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
            guard let frame = try? decoder.decode(RemoteFrame.self, from: data) else {
                lastErrorMessage = "Could not read remote frame."
                return
            }

            switch frame {
            case .pairing(let message):
                handlePairing(message, from: peerID)

            case .data(let body):
                let plaintext: Data
                if requiresPairing {
                    guard let key = peerKeys[peerID], let opened = RemoteCrypto.open(body, with: key) else {
                        // Not paired (or stale key) - ignore. Pairing must complete first.
                        return
                    }
                    plaintext = opened
                } else {
                    plaintext = body
                }
                guard let command = try? decoder.decode(RemoteCommand.self, from: plaintext) else {
                    send(.error("Could not read remote command."), to: [peerID])
                    return
                }
                handle(command, from: peerID)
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
