import Foundation
import Network

/// A complete HTTP/1.1 request parsed from a byte buffer.
struct ParsedHTTPRequest: Equatable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data
}

/// Pure HTTP/1.1 request parsing - no sockets, fully testable. Returns nil until the headers and the
/// full body (per Content-Length) have arrived, so the caller can keep buffering.
enum HTTPRequestParser {
    static func parse(_ buffer: Data) -> ParsedHTTPRequest? {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = buffer[buffer.startIndex..<headerEnd.lowerBound]
        guard let headerString = String(data: headerData, encoding: .utf8) else { return nil }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        guard let contentLength = Int(headers["content-length"] ?? "0"),
              contentLength >= 0,
              contentLength <= 512 * 1024 else {
            return nil
        }
        let bodyStart = headerEnd.upperBound
        let available = buffer.distance(from: bodyStart, to: buffer.endIndex)
        guard available >= contentLength else { return nil } // body not fully received yet

        let bodyEnd = buffer.index(bodyStart, offsetBy: contentLength)
        return ParsedHTTPRequest(
            method: String(parts[0]),
            path: String(parts[1]),
            headers: headers,
            body: buffer.subdata(in: bodyStart..<bodyEnd)
        )
    }
}

/// A loopback-only HTTP server that receives Claude Code hook POSTs and forwards the decoded events.
///
/// Security posture: it only accepts connections whose remote endpoint is loopback (127.0.0.1/::1),
/// and the request path must carry a per-launch random token, so nothing off-host - and no other
/// local process lacking the token - can inject events. All Network state is confined to a serial
/// queue; events are delivered via a `@Sendable` callback the owner hops to the main actor.
final class HookEventListener: @unchecked Sendable {
    private let queue = DispatchQueue(label: "agentic-terminal.hooks.listener")
    private var listener: NWListener?
    private var boundPort: UInt16?
    private var buffers: [ObjectIdentifier: Data] = [:]

    let token: String
    /// Delivers the CLI wire id (from the `X-Agentic-CLI` header; nil for Claude's headerless HTTP
    /// hook) and the raw body. The owner picks the matching adapter and decodes - the listener stays
    /// CLI-agnostic transport.
    private let onEvent: @Sendable (String?, Data) -> Void

    init(token: String = HookEventListener.makeToken(), onEvent: @escaping @Sendable (String?, Data) -> Void) {
        self.token = token
        self.onEvent = onEvent
    }

    static func makeToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(UInt8.random(in: 0...15, using: &generator), radix: 16) }.joined()
    }

    /// Starts listening on an OS-assigned loopback port. `completion` receives the resolved URL that
    /// Claude Code should POST to (`http://127.0.0.1:<port>/agentic-hook/<token>`), or nil on failure.
    func start(completion: @escaping @Sendable (String?) -> Void) {
        queue.async { [weak self] in
            guard let self, self.listener == nil else { completion(nil); return }
            do {
                let parameters = NWParameters.tcp
                parameters.allowLocalEndpointReuse = true
                let listener = try NWListener(using: parameters)
                self.listener = listener

                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        let port = listener.port?.rawValue
                        self.boundPort = port
                        if let port {
                            completion("http://127.0.0.1:\(port)/agentic-hook/\(self.token)")
                        } else {
                            completion(nil)
                        }
                    case .failed:
                        completion(nil)
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    self?.handle(ConnectionBox(connection))
                }
                listener.start(queue: self.queue)
            } catch {
                completion(nil)
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.listener?.cancel()
            self.listener = nil
            self.boundPort = nil
            self.buffers.removeAll()
        }
    }

    // MARK: - Connection handling (all on `queue`)

    /// Network framework types aren't Sendable, but every access here is confined to the serial
    /// `queue`, so we pass connections through a box that is safe to capture in the `@Sendable`
    /// Network completion handlers.
    private final class ConnectionBox: @unchecked Sendable {
        let connection: NWConnection
        init(_ connection: NWConnection) { self.connection = connection }
    }

    private func handle(_ box: ConnectionBox) {
        // Reject anything that isn't a loopback peer.
        guard Self.isLoopback(box.connection.endpoint) else {
            box.connection.cancel()
            return
        }
        box.connection.start(queue: queue)
        receive(on: box)
    }

    private func receive(on box: ConnectionBox) {
        box.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let id = ObjectIdentifier(box.connection)

            if let data, !data.isEmpty {
                var buffer = self.buffers[id] ?? Data()
                buffer.append(data)
                // Cap the buffer so a malformed/huge request can't grow unbounded.
                if buffer.count > 512 * 1024 {
                    self.buffers[id] = nil
                    self.respondAndClose(box, status: "413 Payload Too Large")
                    return
                }
                if let request = HTTPRequestParser.parse(buffer) {
                    self.buffers[id] = nil
                    self.process(request, on: box)
                    return
                }
                self.buffers[id] = buffer
            }

            if isComplete || error != nil {
                self.buffers[id] = nil
                box.connection.cancel()
            } else {
                self.receive(on: box)
            }
        }
    }

    private func process(_ request: ParsedHTTPRequest, on box: ConnectionBox) {
        // Validate method + the token embedded in the path.
        guard request.method == "POST",
              request.path == "/agentic-hook/\(token)" else {
            respondAndClose(box, status: "404 Not Found")
            return
        }
        // Route by the bridge's CLI header; absent for Claude's direct HTTP hook (defaults to Claude).
        onEvent(request.headers["x-agentic-cli"], request.body)
        // For now we always acknowledge; the blocking approve/deny decision is a later increment.
        respondAndClose(box, status: "200 OK", body: "{}")
    }

    private func respondAndClose(_ box: ConnectionBox, status: String, body: String = "") {
        let bodyData = Data(body.utf8)
        let response = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var out = Data(response.utf8)
        out.append(bodyData)
        box.connection.send(content: out, completion: .contentProcessed { _ in
            box.connection.cancel()
        })
    }

    private static func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        if case let .hostPort(host, _) = endpoint {
            switch host {
            case .ipv4(let address):
                return address.isLoopback
            case .ipv6(let address):
                return address.isLoopback
            case .name(let name, _):
                return name == "localhost"
            @unknown default:
                return false
            }
        }
        return false
    }
}
