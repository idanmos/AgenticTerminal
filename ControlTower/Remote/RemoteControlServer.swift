import Foundation
import CryptoKit
@preconcurrency import MultipeerConnectivity
import Observation
import os

@MainActor
@Observable
final class RemoteControlServer: NSObject {
    static let forgetTrustedDeviceNotification = Notification.Name("AgenticTerminalForgetTrustedDevice")
    nonisolated private static let log = Logger(subsystem: "com.idanmoshe.ControlTower", category: "RemoteControl")

    private(set) var isRunning = false
    private(set) var connectedPeerNames: [String] = []
    private(set) var lastErrorMessage: String?
    private(set) var lanPort: UInt16?
    var lanAddress: String? { Self.localIPv4() }
    var lanEndpoint: String? {
        guard let lanAddress, let lanPort else { return nil }
        return "\(lanAddress):\(lanPort)"
    }
    var displayName: String { hostDisplayName }

    /// The fresh code currently being shown to pair a new device. Drives the Mac's pairing popup;
    /// nil when no device is mid-pairing. Apple-style: one code per pairing, shown then discarded.
    private(set) var pendingPairing: PendingPairing?

    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private var peerID: MCPeerID?
    @ObservationIgnored nonisolated(unsafe) private var session: MCSession?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private let lan = LANServerTransport()
    @ObservationIgnored private let encoder = JSONEncoder()
    @ObservationIgnored private let decoder = JSONDecoder()

    /// All connected peers (MultipeerConnectivity + LAN), keyed by their stable `linkID`.
    @ObservationIgnored private var links: [String: RemoteLink] = [:]
    /// MultipeerConnectivity links, also tracked by `MCPeerID` so session callbacks can find them.
    @ObservationIgnored private var mcLinks: [MCPeerID: MCLink] = [:]

    /// Verified per-peer keys. Each trusted phone has its own remembered secret, so there is no
    /// single global key anymore. Keyed by `linkID`.
    @ObservationIgnored private var peerKeys: [String: SymmetricKey] = [:]
    /// Peers that have completed pairing (or resumed) and may therefore issue commands. Authorization
    /// is explicit and independent of any settings toggle: encryption + pairing are now mandatory,
    /// so there is no path by which an unpaired peer can drive the terminal.
    @ObservationIgnored private var authorizedPeers: Set<String> = []
    /// In-flight code pairings: the fresh code, salt, and the Mac's one-time ECDH private key,
    /// awaiting the phone's proof.
    @ObservationIgnored private var pendingPeers: [String: PendingPeer] = [:]
    /// Device id reported by each connected phone (used to remember it once paired).
    @ObservationIgnored private var peerDeviceIDs: [String: String] = [:]
    @ObservationIgnored private var peerNames: [String: String] = [:]
    /// Per-peer live-output subscription: which session it is watching and the runtime observer token.
    @ObservationIgnored private var outputSubscriptions: [String: (sessionID: UUID, token: UUID)] = [:]

    @ObservationIgnored private lazy var macID = PairingIdentity.selfID(role: "mac")
    @ObservationIgnored private let trustStore = PairingTrustStore(role: "mac")

    /// A pending pairing is dropped after this many wrong codes, and expires after this long, so the
    /// low-entropy code can't be guessed by brute force over a held-open connection.
    private static let maxPairingAttempts = 3
    private static let pendingPairingTimeout: TimeInterval = 180
    private static let outputReplayChunkSize = 16_384

    private var hostDisplayName: String {
        Host.current().localizedName ?? "Control Tower"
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
        let salt: Data
        let ephemeralPrivateKey: RemoteCrypto.EphemeralPrivateKey
        let createdAt: Date
        var failedAttempts: Int = 0
    }

    func configure(store: WorkspaceStore) {
        self.store = store
    }

    func start() {
        guard !isRunning else { return }
        // The LAN listener binds first; once it has a port we start MultipeerConnectivity and embed
        // that port in the MC TXT record (see `startMultipeer`). The MC service is the ONE Bonjour
        // record that publishes on macOS 15+/26 for a dev-signed app, so it carries the LAN port for
        // cross-platform (Android) clients while still serving the native iOS MC path.
        startLAN()
        isRunning = true
        lastErrorMessage = nil
    }

    /// Cross-platform LAN listener, carrying the same `RemoteFrame` protocol for non-Apple clients
    /// (Android). Advertising happens via the MC TXT record once the socket is bound.
    private func startLAN() {
        lan.onConnect = { [weak self] link in self?.linkConnected(link) }
        lan.onDisconnect = { [weak self] link in self?.linkDisconnected(link) }
        lan.onFrame = { [weak self] data, link in self?.receive(data, from: link) }
        lan.onError = { [weak self] message in self?.lastErrorMessage = message }
        lan.onReady = { [weak self] port in
            self?.lanPort = port
            self?.startMultipeer(lanPort: port)
        }
        lan.start(serviceName: hostDisplayName)
    }

    /// Start the MultipeerConnectivity advertiser, embedding the LAN TCP `port` (and the Mac's name)
    /// in the Bonjour TXT record. iOS clients use MC directly; Android reads the TXT `lan` port and
    /// opens a plain TCP connection to the LAN listener.
    private func startMultipeer(lanPort: UInt16) {
        guard advertiser == nil else { return }
        let displayName = "\(RemoteControlProtocol.macPeerPrefix) \(hostDisplayName)"
        let peerID = MCPeerID(displayName: displayName)
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        // The MC service's own SRV hostname only resolves to IPv6/link-local addresses, so we also
        // publish the Mac's LAN IPv4 directly in `ip` - Android dials `ip:lan` straight away.
        var info: [String: String] = [
            "app": "ControlTower",
            "lan": String(lanPort),
            "name": hostDisplayName,
        ]
        if let ip = Self.localIPv4() { info["ip"] = ip }
        let advertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: info,
            serviceType: RemoteControlProtocol.serviceType
        )

        session.delegate = self
        advertiser.delegate = self

        self.peerID = peerID
        self.session = session
        self.advertiser = advertiser
        advertiser.startAdvertisingPeer()
    }

    /// The Mac's primary LAN IPv4 (e.g. 192.168.x.x), preferring `en0`. Used so the phone can dial
    /// the LAN listener directly instead of resolving the MC SRV hostname (which only exposes IPv6).
    nonisolated static func localIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var fallback: String?
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard let addr = ptr.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET),
                  (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING),
                  (flags & IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                              &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            let name = String(cString: ptr.pointee.ifa_name)
            if name == "en0" { return ip }   // primary Wi-Fi/Ethernet wins outright
            fallback = fallback ?? ip
        }
        return fallback
    }

    func stop() {
        for linkID in outputSubscriptions.keys { unsubscribeOutput(forLinkID: linkID) }
        advertiser?.stopAdvertisingPeer()
        session?.disconnect()
        lan.stop()
        advertiser = nil
        session = nil
        peerID = nil
        lanPort = nil
        links.removeAll()
        mcLinks.removeAll()
        peerKeys.removeAll()
        authorizedPeers.removeAll()
        pendingPeers.removeAll()
        peerDeviceIDs.removeAll()
        peerNames.removeAll()
        pendingPairing = nil
        connectedPeerNames = []
        isRunning = false
    }

    func broadcastSnapshot() {
        send(.snapshot(snapshot()), to: Array(links.values))
    }

    /// Dismisses the pairing popup and tells the phone the Mac cancelled. Bound to the popup's
    /// Cancel button.
    func cancelPendingPairing() {
        guard let pending = pendingPairing else { return }
        if let link = links.values.first(where: { $0.displayName == pending.peerDisplayName }) {
            pendingPeers[link.linkID] = nil
            sendPairing(.failed(reason: "The Mac cancelled pairing."), to: link)
        }
        pendingPairing = nil
    }

    /// Trusted devices that may reconnect without a code. Surfaced in Settings for management.
    var trustedDevices: [(id: String, name: String)] { trustStore.trustedDevices }

    func forgetTrustedDevice(id: String) {
        trustStore.forget(id)
        for (linkID, deviceID) in peerDeviceIDs where deviceID == id {
            unsubscribeOutput(forLinkID: linkID)
            peerKeys[linkID] = nil
            authorizedPeers.remove(linkID)
            pendingPeers[linkID] = nil
        }
    }

    func forgetAllTrustedDevices() {
        trustStore.forgetAll()
        for linkID in Array(peerKeys.keys) {
            unsubscribeOutput(forLinkID: linkID)
            peerKeys[linkID] = nil
            authorizedPeers.remove(linkID)
            pendingPeers[linkID] = nil
        }
    }

    // MARK: - Link lifecycle (transport-agnostic)

    private func linkConnected(_ link: RemoteLink) {
        links[link.linkID] = link
        refreshConnectedPeerNames()
        // The phone drives pairing by sending `.hello` once connected, so there is nothing to push
        // here - we wait for the handshake.
    }

    private func linkDisconnected(_ link: RemoteLink) {
        cleanUp(linkID: link.linkID)
        refreshConnectedPeerNames()
    }

    private func refreshConnectedPeerNames() {
        connectedPeerNames = links.values
            .map { peerNames[$0.linkID] ?? $0.displayName }
            .sorted()
    }

    /// Decode one inbound frame and dispatch it. Shared by both transports.
    private func receive(_ data: Data, from link: RemoteLink) {
        guard let frame = try? decoder.decode(RemoteFrame.self, from: data) else {
            lastErrorMessage = "Could not read remote frame."
            return
        }
        switch frame {
        case .pairing(let message):
            handlePairing(message, from: link)
        case .data(let body):
            // Only sealed payloads are accepted; a peer with no verified key has not paired.
            guard let key = peerKeys[link.linkID], let plaintext = RemoteCrypto.open(body, with: key) else {
                return
            }
            guard let command = try? decoder.decode(RemoteCommand.self, from: plaintext) else {
                send(.error("Could not read remote command."), to: [link])
                return
            }
            Self.log.notice("Received remote command from \(link.displayName, privacy: .public): \(String(describing: command), privacy: .public)")
            handle(command, from: link)
        }
    }

    // MARK: - Pairing handshake

    private func handlePairing(_ message: PairingMessage, from link: RemoteLink) {
        switch message {
        case .hello(let deviceID, let deviceName):
            peerDeviceIDs[link.linkID] = deviceID
            peerNames[link.linkID] = deviceName
            refreshConnectedPeerNames()

            if let key = trustStore.key(for: deviceID) {
                // Known device - reuse the remembered key; no code needed.
                peerKeys[link.linkID] = key
                authorizedPeers.insert(link.linkID)
                sendPairing(.resumed(macID: macID), to: link)
            } else {
                beginCodePairing(for: link, deviceID: deviceID, deviceName: deviceName)
            }

        case .needsCode:
            // Phone could not resume (e.g. reinstalled). Treat it as new.
            let deviceID = peerDeviceIDs[link.linkID] ?? UUID().uuidString
            let deviceName = peerNames[link.linkID] ?? "iPhone"
            beginCodePairing(for: link, deviceID: deviceID, deviceName: deviceName)

        case .confirm(let deviceID, let ephemeralPublicKey, let proof):
            guard var pending = pendingPeers[link.linkID] else {
                sendPairing(.failed(reason: "Pairing expired. Reconnect to try again."), to: link)
                return
            }
            // Expire a stale pending pairing so the low-entropy code can't be brute-forced over a
            // held-open connection.
            if Date().timeIntervalSince(pending.createdAt) > Self.pendingPairingTimeout {
                pendingPeers[link.linkID] = nil
                clearPendingPairing(for: link)
                sendPairing(.failed(reason: "Pairing timed out. Reconnect to try again."), to: link)
                return
            }

            // Complete the authenticated ECDH: derive the session key from our private key, the
            // phone's public key, the code we are showing, and the salt - then verify the proof.
            let sessionKey = RemoteCrypto.deriveSessionKey(
                localPrivateKey: pending.ephemeralPrivateKey,
                peerPublicKey: ephemeralPublicKey,
                pairingCode: pending.code,
                salt: pending.salt
            )

            if let sessionKey,
               let opened = RemoteCrypto.open(proof, with: sessionKey),
               opened == RemoteControlProtocol.pairingProof {
                peerKeys[link.linkID] = sessionKey
                authorizedPeers.insert(link.linkID)
                peerDeviceIDs[link.linkID] = deviceID
                trustStore.remember(sessionKey, for: deviceID, name: pending.deviceName)
                pendingPeers[link.linkID] = nil
                clearPendingPairing(for: link)
                sendPairing(.paired, to: link)
                send(.snapshot(snapshot()), to: [link])
            } else {
                pending.failedAttempts += 1
                if pending.failedAttempts >= Self.maxPairingAttempts {
                    pendingPeers[link.linkID] = nil
                    clearPendingPairing(for: link)
                    sendPairing(.failed(reason: "Too many incorrect attempts. Reconnect to try again."), to: link)
                } else {
                    pendingPeers[link.linkID] = pending
                    markPendingPairingFailed(for: link)
                    sendPairing(.failed(reason: "Incorrect code. Try again."), to: link)
                }
            }

        case .codeRequired, .resumed, .paired, .failed:
            break // Mac -> Phone only.
        }
    }

    private func beginCodePairing(for link: RemoteLink, deviceID: String, deviceName: String) {
        let code = RemoteCrypto.randomPairingCode()
        let salt = RemoteCrypto.makePairingSalt()
        let keyPair = RemoteCrypto.makeEphemeralKeyPair()
        pendingPeers[link.linkID] = PendingPeer(
            deviceID: deviceID,
            deviceName: deviceName,
            code: code,
            salt: salt,
            ephemeralPrivateKey: keyPair.privateKey,
            createdAt: Date()
        )
        pendingPairing = PendingPairing(deviceName: deviceName, code: code, peerDisplayName: link.displayName)
        sendPairing(
            .codeRequired(macID: macID, macName: hostDisplayName, ephemeralPublicKey: keyPair.publicKey, salt: salt),
            to: link
        )
    }

    private func clearPendingPairing(for link: RemoteLink) {
        if pendingPairing?.peerDisplayName == link.displayName { pendingPairing = nil }
    }

    private func markPendingPairingFailed(for link: RemoteLink) {
        guard var pending = pendingPairing, pending.peerDisplayName == link.displayName else { return }
        pending.didFail = true
        pendingPairing = pending
    }

    private func cleanUp(linkID: String) {
        unsubscribeOutput(forLinkID: linkID)
        links[linkID] = nil
        peerKeys[linkID] = nil
        authorizedPeers.remove(linkID)
        pendingPeers[linkID] = nil
        if let pendingName = pendingPairing?.peerDisplayName,
           pendingName == peerNames[linkID] { pendingPairing = nil }
        peerDeviceIDs[linkID] = nil
        peerNames[linkID] = nil
    }

    private func handle(_ command: RemoteCommand, from link: RemoteLink) {
        // Hard gate: only peers that completed the pairing handshake may drive the terminal. This is
        // independent of any settings toggle - there is no unauthenticated command path.
        guard authorizedPeers.contains(link.linkID) else { return }

        guard let store else {
            send(.error("Mac app is not ready."), to: [link])
            return
        }

        switch command {
        case .requestSnapshot:
            send(.snapshot(snapshot()), to: [link])

        case .launch(let profile):
            guard let sessionProfile = profile.sessionProfile else {
                send(.error("Unsupported profile."), to: [link])
                return
            }
            store.addSession(profile: sessionProfile)
            send(.accepted("Started \(profile.rawValue)."), to: [link])
            broadcastSnapshot()

        case .focus(let sessionID):
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [link])
                return
            }
            store.focusSession(session)
            send(.accepted("Focused \(session.title)."), to: [link])
            broadcastSnapshot()

        case .interrupt(let sessionID):
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [link])
                return
            }
            store.sendInterrupt(to: session)
            send(.accepted("Sent interrupt to \(session.title)."), to: [link])
            broadcastSnapshot()

        case .interruptAll:
            store.interruptAllActiveSessions()
            send(.accepted("Stopped all agents."), to: [link])
            broadcastSnapshot()

        case .duplicate(let sessionID):
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [link])
                return
            }
            store.duplicateSession(session)
            send(.accepted("Duplicated \(session.title)."), to: [link])
            broadcastSnapshot()

        case .close(let sessionID):
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [link])
                return
            }
            if UserDefaults.standard.bool(forKey: RemoteControlSettings.confirmsDestructiveActionsKey), session.isActive {
                send(.error("Close \(session.title) from the Mac to confirm."), to: [link])
                return
            }
            let didClose = store.requestCloseSession(session, bypassConfirmation: true)
            if didClose {
                send(.accepted("Closed \(session.title)."), to: [link])
                broadcastSnapshot()
            } else {
                send(.error("Could not close \(session.title)."), to: [link])
            }

        case .reopenLastClosed:
            _ = store.reopenLastClosedSession()
            send(.accepted("Reopened the last closed session."), to: [link])
            broadcastSnapshot()

        case .sendInput(let sessionID, let text):
            guard UserDefaults.standard.bool(forKey: RemoteControlSettings.allowTextInputKey) else {
                send(.error("Remote text input is disabled in Mac settings."), to: [link])
                return
            }
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [link])
                return
            }
            store.runtime(for: session).write(text)
            send(.accepted("Sent input to \(session.title)."), to: [link])
            broadcastSnapshot()

        case .rename(let sessionID, let title):
            guard var session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [link])
                return
            }
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                send(.error("Name cannot be empty."), to: [link])
                return
            }
            session.title = trimmed
            store.update(session)
            send(.accepted("Renamed to \(trimmed)."), to: [link])
            broadcastSnapshot()

        case .resizeTerminal(let sessionID, let cols, let rows):
            guard let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
                send(.error("Session not found."), to: [link])
                return
            }
            let normalizedCols = min(max(cols, 20), 500)
            let normalizedRows = min(max(rows, 5), 200)
            store.runtime(for: session).resize(cols: normalizedCols, rows: normalizedRows)

        case .subscribeOutput(let sessionID):
            subscribeOutput(sessionID: sessionID, for: link)

        case .unsubscribeOutput:
            unsubscribeOutput(forLinkID: link.linkID)
        }
    }

    /// Attaches a raw-output observer for the requested session and streams bytes to this peer.
    /// The phone gets an explicit reset marker before retained raw bytes, then live increments.
    private func subscribeOutput(sessionID: UUID, for link: RemoteLink) {
        guard let store, let session = store.workspace.sessions.first(where: { $0.id == sessionID }) else {
            send(.error("Session not found."), to: [link])
            return
        }
        unsubscribeOutput(forLinkID: link.linkID)

        let runtime = store.runtime(for: session)
        let linkID = link.linkID
        let token = runtime.addRawObserver(replayExisting: false) { [weak self] bytes in
            let data = Data(bytes)
            Task { @MainActor in
                guard let self, let target = self.links[linkID] else { return }
                self.send(.output(sessionID: sessionID, data: data), to: [target])
            }
        }
        outputSubscriptions[link.linkID] = (sessionID, token)
        send(.resetOutput(sessionID: sessionID), to: [link])
        if !runtime.rawScrollback.isEmpty {
            sendOutputReplay(sessionID: sessionID, bytes: runtime.rawScrollback, to: link)
        }
    }

    private func sendOutputReplay(sessionID: UUID, bytes: [UInt8], to link: RemoteLink) {
        var offset = 0
        while offset < bytes.count {
            let end = min(offset + Self.outputReplayChunkSize, bytes.count)
            send(.output(sessionID: sessionID, data: Data(bytes[offset..<end])), to: [link])
            offset = end
        }
    }

    private func unsubscribeOutput(forLinkID linkID: String) {
        guard let subscription = outputSubscriptions.removeValue(forKey: linkID) else { return }
        if let store, let session = store.workspace.sessions.first(where: { $0.id == subscription.sessionID }) {
            store.runtime(for: session).removeRawObserver(subscription.token)
        }
    }

    private func snapshot() -> RemoteWorkspaceSnapshot {
        guard let store else {
            return RemoteWorkspaceSnapshot(
                name: "Control Tower",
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
    private func send(_ event: RemoteEvent, to targets: [RemoteLink]) {
        guard !targets.isEmpty, let payload = try? encoder.encode(event) else { return }
        for link in targets { transmit(payload: payload, to: link) }
    }

    private func transmit(payload: Data, to link: RemoteLink) {
        // Every application payload is sealed with the peer's verified session key. A peer with no
        // key has not finished pairing, so we simply drop the send for it.
        guard let key = peerKeys[link.linkID], let sealed = RemoteCrypto.seal(payload, with: key) else { return }
        guard let frame = try? encoder.encode(RemoteFrame.data(sealed)) else { return }
        link.send(frame)
    }

    private func sendPairing(_ message: PairingMessage, to link: RemoteLink) {
        guard let frame = try? encoder.encode(RemoteFrame.pairing(message)) else { return }
        link.send(frame)
    }

    nonisolated private func hopToMain(_ operation: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            operation()
        }
    }
}

/// MultipeerConnectivity adapter: presents one `MCPeerID` on an `MCSession` as a `RemoteLink`.
@MainActor
final class MCLink: RemoteLink {
    let peerID: MCPeerID
    private weak var session: MCSession?

    init(peerID: MCPeerID, session: MCSession) {
        self.peerID = peerID
        self.session = session
    }

    var linkID: String { peerID.displayName }
    var displayName: String { peerID.displayName }

    func send(_ data: Data) {
        try? session?.send(data, toPeers: [peerID], with: .reliable)
    }

    func close() {} // MCSession disconnect is global; handled by the server's stop().
}

extension RemoteControlServer: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        let session = self.session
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
            switch state {
            case .connected:
                let link = mcLinks[peerID] ?? MCLink(peerID: peerID, session: session)
                mcLinks[peerID] = link
                linkConnected(link)
            case .notConnected:
                if let link = mcLinks.removeValue(forKey: peerID) {
                    linkDisconnected(link)
                }
            case .connecting:
                break
            @unknown default:
                break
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
            let link = mcLinks[peerID] ?? {
                let fresh = MCLink(peerID: peerID, session: session)
                mcLinks[peerID] = fresh
                links[fresh.linkID] = fresh
                return fresh
            }()
            receive(data, from: link)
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
