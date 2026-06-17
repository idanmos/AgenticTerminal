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
    /// The active key for the connected Mac; nil before pairing completes (or in plaintext mode).
    private var cryptoKey: SymmetricKey?

    private let peerID = MCPeerID(displayName: "\(RemoteControlProtocol.phonePeerPrefix) \(UIDevice.current.name)")
    private lazy var session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
    private lazy var browser = MCNearbyServiceBrowser(peer: peerID, serviceType: RemoteControlProtocol.serviceType)
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    override init() {
        super.init()
        session.delegate = self
        browser.delegate = self
    }

    func startBrowsing() {
        browser.startBrowsingForPeers()
    }

    func stopBrowsing() {
        browser.stopBrowsingForPeers()
    }

    func connect(to peer: MCPeerID) {
        pairingState = .connecting
        cryptoKey = nil
        pendingMacID = nil
        browser.invitePeer(peer, to: session, withContext: nil, timeout: 20)
        lastMessage = "Connecting to \(peer.displayName)..."
    }

    func disconnect() {
        session.disconnect()
        connectedPeerName = nil
        workspace = nil
        cryptoKey = nil
        pendingMacID = nil
        pairingState = .idle
    }

    // MARK: - Pairing

    /// Submits the 6-digit code the user read off the Mac. Derives the key, then proves possession
    /// to the Mac. A wrong code fails the Mac's `open` and comes back as `.failed`.
    func submitPairingCode(_ code: String) {
        let normalized = code.filter { !$0.isWhitespace }
        guard normalized.count == 6 else { return }
        let key = RemoteCrypto.deriveKey(pairingCode: normalized)
        cryptoKey = key
        pairingState = .verifying
        guard let proof = RemoteCrypto.seal(RemoteControlProtocol.pairingProof, with: key) else {
            pairingState = .failed("Could not prepare pairing proof.")
            return
        }
        sendPairing(.confirm(deviceID: deviceID, proof: proof))
    }

    func cancelPairing() {
        disconnect()
    }

    private func handlePairing(_ message: PairingMessage) {
        switch message {
        case .codeRequired(let macID, let macName):
            pendingMacID = macID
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

    /// Set by the live-terminal view to receive raw output bytes for the session it is showing.
    /// `(sessionID, bytes)` - the view filters to the session it cares about.
    var onOutput: ((UUID, Data) -> Void)?

    /// Start mirroring a session's terminal output (the Mac replays scrollback, then streams live).
    func subscribeOutput(sessionID: UUID) {
        send(.subscribeOutput(sessionID: sessionID))
    }

    /// Stop mirroring a session's output.
    func unsubscribeOutput(sessionID: UUID) {
        send(.unsubscribeOutput(sessionID: sessionID))
    }

    // MARK: - Transport

    func send(_ command: RemoteCommand) {
        guard !session.connectedPeers.isEmpty else {
            lastMessage = "Connect to your Mac first."
            return
        }

        do {
            let encoded = try encoder.encode(command)
            let body: Data
            if let cryptoKey {
                guard let sealed = RemoteCrypto.seal(encoded, with: cryptoKey) else {
                    lastMessage = "Could not encrypt command."
                    return
                }
                body = sealed
            } else {
                body = encoded
            }
            let frame = try encoder.encode(RemoteFrame.data(body))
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
                lastMessage = "Connected to \(peerID.displayName)."
                // Kick off the handshake: identify ourselves so the Mac can decide trusted vs new.
                sendPairing(.hello(deviceID: deviceID, deviceName: UIDevice.current.name))
            case .connecting:
                lastMessage = "Connecting to \(peerID.displayName)..."
            case .notConnected:
                connectedPeerName = nil
                cryptoKey = nil
                workspace = nil
                pairingState = .idle
                lastMessage = "Disconnected from \(peerID.displayName)."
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
                let plaintext: Data
                if let cryptoKey {
                    guard let opened = RemoteCrypto.open(body, with: cryptoKey) else {
                        lastMessage = "Pairing code mismatch. Reconnect to your Mac."
                        return
                    }
                    plaintext = opened
                } else {
                    plaintext = body
                }
                do {
                    let event = try decoder.decode(RemoteEvent.self, from: plaintext)
                    switch event {
                    case .snapshot(let snapshot):
                        workspace = snapshot
                    case .error(let message):
                        lastMessage = message
                    case .accepted(let message):
                        lastMessage = message
                    case .output(let sessionID, let data):
                        onOutput?(sessionID, data)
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
