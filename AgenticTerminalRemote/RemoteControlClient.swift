import Foundation
import CryptoKit
@preconcurrency import MultipeerConnectivity
import UIKit

@MainActor
final class RemoteControlClient: NSObject, ObservableObject {
    @Published private(set) var discoveredPeers: [MCPeerID] = []
    @Published private(set) var connectedPeerName: String?
    @Published private(set) var workspace: RemoteWorkspaceSnapshot?
    @Published var lastMessage: String?

    /// Where we are in the Apple-style pairing flow with the Mac we are connecting to.
    @Published private(set) var pairingState: PairingState = .idle

    enum PairingState: Equatable {
        case idle
        case connecting
        case needsCode          // Mac is showing a code; present the entry screen.
        case verifying          // proof sent, awaiting the Mac's verdict.
        case paired
        case failed(String)     // wrong code or pairing error; let the user retry.
    }

    /// True while the code-entry sheet should be on screen.
    var isPairing: Bool {
        switch pairingState {
        case .needsCode, .verifying, .failed: return true
        case .idle, .connecting, .paired: return false
        }
    }

    var isConnected: Bool { pairingState == .paired }

    /// Stable identity for this iPhone so a Mac can recognize it on later reconnects.
    private lazy var deviceID = PairingIdentity.selfID(role: "phone")
    private let trustStore = PairingTrustStore(role: "phone")
    /// The Mac currently being paired/resumed - the key we derive is remembered under this id.
    private var pendingMacID: String?
    /// The Mac's one-time ECDH public key and the per-pairing salt, captured from `.codeRequired`
    /// and consumed when the user submits the code.
    private var pendingMacEphemeralPublicKey: Data?
    private var pendingSalt: Data?
    /// The active session key for the connected Mac; nil until the ECDH handshake completes.
    private var cryptoKey: SymmetricKey?

    /// Auto-reconnect bookkeeping: a transient drop shouldn't force a manual re-pair. A trusted
    /// device silently re-resumes (no code) on reconnect via the trust store.
    private var lastConnectedPeer: MCPeerID?
    private var reconnectAttempts = 0
    private var reconnectTask: Task<Void, Never>?
    private let maxReconnectAttempts = 4

    private let peerID = MCPeerID(displayName: "\(RemoteControlProtocol.phonePeerPrefix) \(UIDevice.current.name)")
    private lazy var session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
    private lazy var browser = MCNearbyServiceBrowser(peer: peerID, serviceType: RemoteControlProtocol.serviceType)
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// The live client instance, so App Intents (Siri/Shortcuts/Control Center) can reach the active
    /// LAN connection. Weak: the app's @StateObject owns the lifecycle.
    static private(set) weak var current: RemoteControlClient?

    override init() {
        super.init()
        session.delegate = self
        browser.delegate = self
        Self.current = self
    }

    func startBrowsing() {
        browser.startBrowsingForPeers()
    }

    func stopBrowsing() {
        browser.stopBrowsingForPeers()
    }

    func connect(to peer: MCPeerID) {
        reconnectTask?.cancel()
        reconnectAttempts = 0
        pairingState = .connecting
        cryptoKey = nil
        pendingMacID = nil
        pendingMacEphemeralPublicKey = nil
        pendingSalt = nil
        browser.invitePeer(peer, to: session, withContext: nil, timeout: 20)
        lastMessage = "Connecting to \(peer.displayName)..."
    }

    func disconnect() {
        // Manual disconnect: stop any auto-reconnect and forget the peer so we don't re-invite it.
        reconnectTask?.cancel()
        lastConnectedPeer = nil
        reconnectAttempts = 0
        session.disconnect()
        connectedPeerName = nil
        workspace = nil
        cryptoKey = nil
        pendingMacID = nil
        pendingMacEphemeralPublicKey = nil
        pendingSalt = nil
        pairingState = .idle
    }

    /// After a transient drop, re-invite the same peer with exponential backoff (1, 2, 4, 8 s) while
    /// it remains discoverable. A trusted device re-resumes without a new code.
    private func scheduleReconnectIfPossible(to peerID: MCPeerID) {
        guard lastConnectedPeer == peerID, reconnectAttempts < maxReconnectAttempts else { return }
        reconnectAttempts += 1
        let delaySeconds = UInt64(1 << (reconnectAttempts - 1))
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delaySeconds * 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            guard self.discoveredPeers.contains(peerID) else { return }
            self.pairingState = .connecting
            self.lastMessage = "Reconnecting to \(peerID.displayName)..."
            self.browser.invitePeer(peerID, to: self.session, withContext: nil, timeout: 20)
        }
    }

    // MARK: - Pairing

    /// Submits the 6-digit code the user read off the Mac. Derives the key, then proves possession
    /// to the Mac. A wrong code fails the Mac's `open` and comes back as `.failed`.
    func submitPairingCode(_ code: String) {
        let normalized = code.filter { !$0.isWhitespace }
        guard normalized.count == 6 else { return }
        guard let macPublicKey = pendingMacEphemeralPublicKey, let salt = pendingSalt else {
            pairingState = .failed("Pairing handshake is incomplete. Reconnect to try again.")
            return
        }

        // Generate our one-time key pair and derive the session key from the ECDH secret + the code.
        let keyPair = RemoteCrypto.makeEphemeralKeyPair()
        guard let key = RemoteCrypto.deriveSessionKey(
            localPrivateKey: keyPair.privateKey,
            peerPublicKey: macPublicKey,
            pairingCode: normalized,
            salt: salt
        ) else {
            pairingState = .failed("Could not complete the secure handshake.")
            return
        }

        cryptoKey = key
        pairingState = .verifying
        guard let proof = RemoteCrypto.seal(RemoteControlProtocol.pairingProof, with: key) else {
            pairingState = .failed("Could not prepare pairing proof.")
            return
        }
        sendPairing(.confirm(deviceID: deviceID, ephemeralPublicKey: keyPair.publicKey, proof: proof))
    }

    func cancelPairing() {
        disconnect()
    }

    private func handlePairing(_ message: PairingMessage) {
        switch message {
        case .codeRequired(let macID, let macName, let ephemeralPublicKey, let salt):
            pendingMacID = macID
            pendingMacEphemeralPublicKey = ephemeralPublicKey
            pendingSalt = salt
            connectedPeerName = macName
            pairingState = .needsCode

        case .resumed(let macID):
            if let key = trustStore.key(for: macID) {
                pendingMacID = macID
                cryptoKey = key
                pairingState = .paired
                send(.requestSnapshot)
            } else {
                // Mac trusts us but we lost the key (reinstall) - ask for a fresh code.
                sendPairing(.needsCode)
            }

        case .paired:
            if let pendingMacID, let cryptoKey {
                trustStore.remember(cryptoKey, for: pendingMacID, name: connectedPeerName ?? "Mac")
            }
            pairingState = .paired
            send(.requestSnapshot)

        case .failed(let reason):
            cryptoKey = nil
            pairingState = .failed(reason)

        case .hello, .needsCode, .confirm:
            break // Phone -> Mac only.
        }
    }

    // MARK: - Live output

    enum TerminalFeed {
        case reset
        case bytes(Data)
    }

    /// Per-session live-output handlers. Keyed by session id so several terminals (e.g. an iPad
    /// split view) each receive only their own session's bytes, instead of a single shared closure
    /// that the most-recent terminal would clobber and a disappearing one would nil out.
    private var outputHandlers: [UUID: (TerminalFeed) -> Void] = [:]

    /// Registers the live-output handler for a session's terminal view.
    func setOutputHandler(_ handler: @escaping (TerminalFeed) -> Void, for sessionID: UUID) {
        outputHandlers[sessionID] = handler
    }

    /// Removes only this session's handler (called from the view's onDisappear).
    func removeOutputHandler(for sessionID: UUID) {
        outputHandlers[sessionID] = nil
    }

    /// Start mirroring a session's terminal output (the Mac replays scrollback, then streams live).
    func subscribeOutput(sessionID: UUID) {
        send(.subscribeOutput(sessionID: sessionID))
    }

    /// Stop mirroring a session's output.
    func unsubscribeOutput(sessionID: UUID) {
        send(.unsubscribeOutput(sessionID: sessionID))
    }

    func resizeTerminal(sessionID: UUID, cols: Int, rows: Int) {
        send(.resizeTerminal(sessionID: sessionID, cols: cols, rows: rows))
    }

    // MARK: - Transport

    func send(_ command: RemoteCommand) {
        guard !session.connectedPeers.isEmpty else {
            lastMessage = "Connect to your Mac first."
            return
        }

        guard let cryptoKey else {
            lastMessage = "Pair with your Mac before sending commands."
            return
        }

        do {
            let encoded = try encoder.encode(command)
            guard let sealed = RemoteCrypto.seal(encoded, with: cryptoKey) else {
                lastMessage = "Could not encrypt command."
                return
            }
            let frame = try encoder.encode(RemoteFrame.data(sealed))
            try session.send(frame, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            lastMessage = "Could not send command: \(error.localizedDescription)"
        }
    }

    private func sendPairing(_ message: PairingMessage) {
        guard !session.connectedPeers.isEmpty,
              let frame = try? encoder.encode(RemoteFrame.pairing(message)) else { return }
        try? session.send(frame, toPeers: session.connectedPeers, with: .reliable)
    }

    nonisolated private func hopToMain(_ operation: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            operation()
        }
    }
}

extension RemoteControlClient: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        hopToMain { [weak self] in
            guard let self, !discoveredPeers.contains(peerID) else { return }
            discoveredPeers.append(peerID)
            discoveredPeers.sort { $0.displayName < $1.displayName }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        hopToMain { [weak self] in
            self?.discoveredPeers.removeAll { $0 == peerID }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        hopToMain { [weak self] in
            self?.lastMessage = "Could not browse for Macs: \(error.localizedDescription)"
        }
    }
}

extension RemoteControlClient: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        hopToMain { [weak self] in
            guard let self else { return }
            switch state {
            case .connected:
                lastConnectedPeer = peerID
                reconnectAttempts = 0
                reconnectTask?.cancel()
                lastMessage = "Connected to \(peerID.displayName)."
                // Kick off the handshake: identify ourselves so the Mac can decide trusted vs new.
                sendPairing(.hello(deviceID: deviceID, deviceName: UIDevice.current.name))
            case .connecting:
                lastMessage = "Connecting to \(peerID.displayName)..."
            case .notConnected:
                connectedPeerName = nil
                cryptoKey = nil
                pendingMacEphemeralPublicKey = nil
                pendingSalt = nil
                workspace = nil
                pairingState = .idle
                lastMessage = "Disconnected from \(peerID.displayName)."
                // Try to recover a transient drop automatically (no-op after a manual disconnect,
                // which clears lastConnectedPeer).
                scheduleReconnectIfPossible(to: peerID)
            @unknown default:
                lastMessage = "Connection state changed."
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        hopToMain { [weak self] in
            guard let self else { return }
            guard let frame = try? decoder.decode(RemoteFrame.self, from: data) else {
                lastMessage = "Could not read Mac frame."
                return
            }

            switch frame {
            case .pairing(let message):
                handlePairing(message)

            case .data(let body):
                guard let cryptoKey, let plaintext = RemoteCrypto.open(body, with: cryptoKey) else {
                    lastMessage = "Secure channel not established. Reconnect to your Mac."
                    return
                }
                do {
                    let event = try decoder.decode(RemoteEvent.self, from: plaintext)
                    switch event {
                    case .snapshot(let snapshot):
                        workspace = snapshot
                        LiveActivityController.shared.sync(with: snapshot)
                    case .error(let message):
                        lastMessage = message
                    case .accepted(let message):
                        lastMessage = message
                    case .resetOutput(let sessionID):
                        outputHandlers[sessionID]?(.reset)
                    case .output(let sessionID, let data):
                        outputHandlers[sessionID]?(.bytes(data))
                    }
                } catch {
                    lastMessage = "Could not read Mac update."
                }
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
