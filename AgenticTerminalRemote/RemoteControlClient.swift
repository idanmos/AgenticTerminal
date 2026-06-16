import Foundation
@preconcurrency import MultipeerConnectivity
import UIKit

@MainActor
final class RemoteControlClient: NSObject, ObservableObject {
    @Published private(set) var discoveredPeers: [MCPeerID] = []
    @Published private(set) var connectedPeerName: String?
    @Published private(set) var workspace: RemoteWorkspaceSnapshot?
    @Published var lastMessage: String?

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

    func send(_ command: RemoteCommand) {
        guard !session.connectedPeers.isEmpty else {
            lastMessage = "Connect to your Mac first."
            return
        }

        do {
            let data = try encoder.encode(command)
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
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
            do {
                let event = try decoder.decode(RemoteEvent.self, from: data)
                switch event {
                case .snapshot(let snapshot):
                    workspace = snapshot
                case .error(let message):
                    lastMessage = message
                case .accepted(let message):
                    lastMessage = message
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
