import Foundation
import Network
import os

/// One connected remote peer, independent of HOW it is connected. `RemoteControlServer` keeps all
/// pairing/authorization state keyed by `linkID` and sends through `send`, so the exact same
/// handshake and command core serves both Apple MultipeerConnectivity (native iOS) and this
/// cross-platform LAN transport (Android, or anything that speaks TCP).
@MainActor
protocol RemoteLink: AnyObject {
    /// Stable unique id for the lifetime of the connection.
    var linkID: String { get }
    /// Human-facing name (peer display name, or remote endpoint until `hello` names it).
    var displayName: String { get }
    func send(_ data: Data)
    func close()
}

/// Cross-platform LAN transport for the Mac server. Listens on TCP, advertises a Bonjour service
/// (`_agentic-lan._tcp`), and carries the SAME `RemoteFrame` JSON as MultipeerConnectivity,
/// framed with a 4-byte big-endian length prefix (TCP is a stream, so frames need delimiting).
///
/// Service name `agentic-lan` is 11 chars, within RFC 6335's 15-char limit (the old
/// `agentic-remote-tcp` was 18 and non-conformant). Distinct from the Multipeer
/// `_agentic-remote._tcp` so the two transports never collide on the wire.
@MainActor
final class LANServerTransport {
    // nonisolated so the @Sendable listener handlers (which run off the main actor) can log.
    nonisolated static let log = Logger(subsystem: "com.idanmoshe.ControlTower", category: "LANServer")
    private static let preferredPort = NWEndpoint.Port(rawValue: 59680)!

    var onConnect: ((RemoteLink) -> Void)?
    var onDisconnect: ((RemoteLink) -> Void)?
    var onFrame: ((Data, RemoteLink) -> Void)?
    var onError: ((String) -> Void)?
    /// Called once the TCP socket is bound, with the OS-assigned port. `RemoteControlServer`
    /// advertises this port in the MultipeerConnectivity TXT record so Android can find and reach
    /// the LAN listener WITHOUT a direct Bonjour registration (which macOS 15+/26 denies for a
    /// dev-signed app - see the discovery note below).
    var onReady: ((UInt16) -> Void)?

    private var listener: NWListener?
    private var links: [ObjectIdentifier: TCPLink] = [:]

    func start(serviceName: String) {
        stop()
        if startListener(serviceName: serviceName, port: Self.preferredPort) { return }
        _ = startListener(serviceName: serviceName, port: nil)
    }

    private func startListener(serviceName: String, port: NWEndpoint.Port?) -> Bool {
        do {
            let params = NWParameters.tcp
            // Plain Wi-Fi/Ethernet LAN only; no AWDL peer-to-peer (it would need matching config on
            // both ends and doesn't help an Android TCP client).
            params.includePeerToPeer = false
            let listener = try port.map { try NWListener(using: params, on: $0) } ?? NWListener(using: params)
            // We deliberately do NOT set `listener.service`. On macOS 15+/26 a direct Bonjour
            // registration (NWListener.service or NetService) by this dev-signed app is denied
            // (-65555 NoAuth / -72008), while MultipeerConnectivity advertises fine. So this socket
            // only ACCEPTS TCP; the Mac publishes its port via the MC TXT record (`onReady`).
            Self.log.notice("Starting LAN listener for \(serviceName, privacy: .public) on \(port?.debugDescription ?? "dynamic", privacy: .public)")
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    Self.log.notice("LAN listener state: \(String(describing: state), privacy: .public)")
                    switch state {
                    case .ready:
                        if let port = self?.listener?.port?.rawValue {
                            Self.log.notice("LAN listener ready on port \(port)")
                            self?.onReady?(port)
                        }
                    case .failed(let error):
                        self?.onError?("LAN listener failed: \(error.localizedDescription)")
                    default:
                        break
                    }
                }
            }
            self.listener = listener
            listener.start(queue: .main)
            return true
        } catch {
            Self.log.error("Could not start LAN listener: \(error.localizedDescription, privacy: .public)")
            if port == nil {
                onError?("Could not start LAN listener: \(error.localizedDescription)")
            }
            return false
        }
    }

    func stop() {
        for link in links.values { link.close() }
        links.removeAll()
        listener?.cancel()
        listener = nil
    }

    private func accept(_ connection: NWConnection) {
        let link = TCPLink(connection: connection)
        links[ObjectIdentifier(connection)] = link

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let connection else { return }
            MainActor.assumeIsolated {
                switch state {
                case .ready:
                    self?.onConnect?(link)
                    self?.receive(on: connection, link: link)
                case .failed, .cancelled:
                    if self?.links.removeValue(forKey: ObjectIdentifier(connection)) != nil {
                        self?.onDisconnect?(link)
                    }
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func receive(on connection: NWConnection, link: TCPLink) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
            [weak self, weak connection] data, _, isComplete, error in
            guard let connection else { return }
            MainActor.assumeIsolated {
                if let data, !data.isEmpty {
                    for frame in link.append(data) {
                        self?.onFrame?(frame, link)
                    }
                }
                if isComplete || error != nil {
                    if self?.links.removeValue(forKey: ObjectIdentifier(connection)) != nil {
                        self?.onDisconnect?(link)
                    }
                    connection.cancel()
                } else {
                    self?.receive(on: connection, link: link)
                }
            }
        }
    }
}

/// A single TCP-connected peer. Owns its reassembly buffer for the length-prefixed frame stream.
@MainActor
final class TCPLink: RemoteLink {
    let linkID = UUID().uuidString
    let displayName: String
    private let connection: NWConnection
    private var buffer = Data()

    init(connection: NWConnection) {
        self.connection = connection
        if case let .hostPort(host, _) = connection.endpoint {
            self.displayName = "\(host)"
        } else {
            self.displayName = "LAN device"
        }
    }

    /// Append received bytes; return any complete frame bodies (4-byte big-endian length prefix).
    func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var frames: [Data] = []
        while buffer.count >= 4 {
            let len = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard buffer.count >= 4 + len else { break }
            let start = buffer.index(buffer.startIndex, offsetBy: 4)
            let end = buffer.index(start, offsetBy: len)
            frames.append(buffer[start..<end])
            buffer.removeSubrange(buffer.startIndex..<end)
        }
        return frames
    }

    func send(_ data: Data) {
        var framed = Data(capacity: 4 + data.count)
        var len = UInt32(data.count).bigEndian
        withUnsafeBytes(of: &len) { framed.append(contentsOf: $0) }
        framed.append(data)
        connection.send(content: framed, completion: .contentProcessed { _ in })
    }

    func close() {
        connection.cancel()
    }
}
