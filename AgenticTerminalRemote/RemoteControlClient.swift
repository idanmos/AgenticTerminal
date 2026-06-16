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

    /// The pairing code typed by the user. Empty means no end-to-end encryption (plaintext over
    /// the already-DTLS-encrypted MPC link). Persisted so it survives relaunches.
    @Published var pairingCode: String {
        didSet { UserDefaults.standard.set(pairingCode, forKey: Self.pairingCodeKey) }
    }

    private static let pairingCodeKey = "remotePairingCode"

    private let peerID = MCPeerID(displayName: "\(RemoteControlProtocol.phonePeerPrefix) \(UIDevice.current.name)")
    private lazy var session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
    private lazy var browser = MCNearbyServiceBrowser(peer: peerID, serviceType: RemoteControlProtocol.serviceType)
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// Derived from the pairing code; nil when no code is set.
    private var cryptoKey: SymmetricKey? {
        let trimmed = pairingCode.filter { !$0.isWhitespace }
        return trimmed.isEmpty ? nil : RemoteCrypto.deriveKey(pairingCode: trimmed)
    }

    var isEncryptionConfigured: Bool { cryptoKey != nil }

    override init() {
        pairingCode = UserDefaults.standard.string(forKey: Self.pairingCodeKey) ?? ""
        super.init()
        session.delegate = self
        browser.delegate = self
    }

    var isConnected: Bool {
        connectedPeerName != nil
    }

    func startBrowsing() {
        browser.startBrowsingForPeers()
    }

    func stopBrowsing() {
        browser.stopBrowsingForPeers()
    }

    func connect(to peer: MCPeerID) {
        browser.invitePeer(peer, to: session, withContext: nil, timeout: 20)
        lastMessage = "Connecting to \(peer.displayName)..."
    }

    func disconnect() {
        session.disconnect()
        connectedPeerName = nil
        workspace = nil
    }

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

    func send(_ command: RemoteCommand) {
        guard !session.connectedPeers.isEmpty else {
            lastMessage = "Connect to your Mac first."
            return
        }

        do {
            let encoded = try encoder.encode(command)
            let payload: Data
            if let cryptoKey {
                guard let sealed = RemoteCrypto.seal(encoded, with: cryptoKey) else {
                    lastMessage = "Could not encrypt command."
                    return
                }
                payload = sealed
            } else {
                payload = encoded
            }
            try session.send(payload, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            lastMessage = "Could not send command: \(error.localizedDescription)"
        }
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
            switch state {
            case .connected:
                self?.connectedPeerName = peerID.displayName
                self?.lastMessage = "Connected to \(peerID.displayName)."
                self?.send(.requestSnapshot)
            case .connecting:
                self?.lastMessage = "Connecting to \(peerID.displayName)..."
            case .notConnected:
                self?.connectedPeerName = nil
                self?.lastMessage = "Disconnected from \(peerID.displayName)."
            @unknown default:
                self?.lastMessage = "Connection state changed."
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        hopToMain { [weak self] in
            guard let self else { return }
            let plaintext: Data
            if let cryptoKey {
                guard let opened = RemoteCrypto.open(data, with: cryptoKey) else {
                    lastMessage = "Pairing code mismatch. Check the code shown on your Mac."
                    return
                }
                plaintext = opened
            } else {
                plaintext = data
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

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
