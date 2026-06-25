import Foundation
import Network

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
    static let serviceType = "_agentic-lan._tcp"

    var onConnect: ((RemoteLink) -> Void)?
    var onDisconnect: ((RemoteLink) -> Void)?
    var onFrame: ((Data, RemoteLink) -> Void)?
    var onError: ((String) -> Void)?

    private var listener: NWListener?
    private var links: [ObjectIdentifier: TCPLink] = [:]

    func start(serviceName: String) {
        stop()
        do {
            let params = NWParameters.tcp
            // Plain Wi-Fi/Ethernet LAN discovery only. `includePeerToPeer = true` would bring up
            // AWDL peer-to-peer links (must be set on BOTH ends, and manual-IP connections won't
            // cross the boundary) - useless for an Android TCP client and a source of extra Local
            // Network prompts and power cost. Apple recommends the default (false) for LAN. (TN3179)
            params.includePeerToPeer = false
            let listener = try NWListener(using: params)
            listener.service = NWListener.Service(
                name: serviceName,
                type: Self.serviceType
            )
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    if case .failed(let error) = state {
                        self?.onError?("LAN listener failed: \(error.localizedDescription)")
                    }
                }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            onError?("Could not start LAN listener: \(error.localizedDescription)")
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
