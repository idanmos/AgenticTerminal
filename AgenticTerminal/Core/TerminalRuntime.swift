import Foundation

enum TerminalRuntimeEvent: Sendable, Equatable {
    case output
    case attention(String)
    case blocked(String)
}

@MainActor
final class TerminalRuntime: ObservableObject, Identifiable {
    static let maxScrollbackCharacters = 400_000
    static let maxScrollbackBytes = 1_048_576
    typealias OutputObserver = @MainActor (String) -> Void
    typealias RawObserver = @MainActor ([UInt8]) -> Void

    let id: TerminalSession.ID
    @Published private(set) var isRunning = false
    var onRunningStateChange: ((Bool) -> Void)?
    var onActivity: ((TerminalRuntimeEvent) -> Void)?

    private(set) var scrollback = ""
    /// Raw, un-sanitized PTY bytes retained so a (re)attaching SwiftTerm view can replay the
    /// full VT/ANSI stream and reconstruct the on-screen state.
    private(set) var rawScrollback: [UInt8] = []
    private(set) var session: TerminalSession
    private var process: PTYProcess?
    private var observers: [UUID: OutputObserver] = [:]
    private var rawObservers: [UUID: RawObserver] = [:]
    private var outputSanitizer = TerminalOutputSanitizer()
    private let activityClassifier = TerminalActivityClassifier()
    private var scrollbackUTF16Length = 0

    var processGroupID: pid_t? {
        process?.processGroupID
    }

    init(session: TerminalSession) {
        self.id = session.id
        self.session = session
    }

    deinit {
        process?.terminate()
    }

    func update(session: TerminalSession) {
        self.session = session
    }

    func startIfNeeded() {
        guard process == nil else { return }

        let process = PTYProcess(
            session: session,
            onOutput: { [weak self] bytes in
                Task { @MainActor in
                    self?.ingest(bytes)
                }
            },
            onExit: { [weak self] in
                Task { @MainActor in
                    self?.process = nil
                    self?.setRunning(false)
                }
            }
        )
        self.process = process
        setRunning(true)
        process.start()
    }

    func write(_ input: String) {
        startIfNeeded()
        process?.write(input)
    }

    func writeIfRunning(_ input: String) {
        guard isRunning else { return }
        process?.write(input)
    }

    func terminate() {
        process?.terminate()
        process = nil
        setRunning(false)
    }

    func addOutputObserver(_ observer: @escaping OutputObserver) -> UUID {
        let token = UUID()
        observers[token] = observer
        if !scrollback.isEmpty {
            observer(scrollback)
        }
        return token
    }

    func removeOutputObserver(_ token: UUID) {
        observers.removeValue(forKey: token)
    }

    /// Registers a renderer (SwiftTerm) for raw PTY bytes. The current scrollback is replayed
    /// immediately so a freshly attached view reconstructs the terminal state.
    func addRawObserver(_ observer: @escaping RawObserver) -> UUID {
        let token = UUID()
        rawObservers[token] = observer
        if !rawScrollback.isEmpty {
            observer(rawScrollback)
        }
        return token
    }

    func removeRawObserver(_ token: UUID) {
        rawObservers.removeValue(forKey: token)
    }

    /// Entry point for live PTY output: fans raw bytes out to renderers and retains them for
    /// replay, then runs the sanitized text through the notification/activity pipeline.
    func ingest(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }

        rawScrollback.append(contentsOf: bytes)
        trimRawScrollbackIfNeeded()
        rawObservers.values.forEach { $0(bytes) }

        consumeOutput(String(decoding: bytes, as: UTF8.self))
    }

    private func trimRawScrollbackIfNeeded() {
        let overflow = rawScrollback.count - Self.maxScrollbackBytes
        guard overflow > 0 else { return }
        rawScrollback.removeFirst(overflow)
    }

    func resize(cols: Int, rows: Int) {
        process?.resize(cols: cols, rows: rows)
    }

    func consumeOutput(_ text: String) {
        let result = outputSanitizer.sanitize(text)
        let sanitizedText = result.text

        result.notifications.forEach { message in
            onActivity?(.attention(message))
        }

        guard !sanitizedText.isEmpty else { return }

        scrollback.append(sanitizedText)
        scrollbackUTF16Length += sanitizedText.utf16.count
        trimScrollbackIfNeeded()
        observers.values.forEach { $0(sanitizedText) }
        onActivity?(activityClassifier.classify(sanitizedText))
    }

    private func trimScrollbackIfNeeded() {
        let overflow = scrollbackUTF16Length - Self.maxScrollbackCharacters
        guard overflow > 0 else { return }

        let trimLength = min(scrollbackUTF16Length, max(overflow, 16_384))
        let utf16Index = scrollback.utf16.index(scrollback.utf16.startIndex, offsetBy: trimLength)

        if let index = String.Index(utf16Index, within: scrollback) {
            scrollback.removeSubrange(..<index)
        } else {
            scrollback = String(scrollback.suffix(Self.maxScrollbackCharacters))
        }

        scrollbackUTF16Length = scrollback.utf16.count
    }

    private func setRunning(_ running: Bool) {
        guard isRunning != running else { return }
        isRunning = running
        onRunningStateChange?(running)
    }
}

struct SanitizedTerminalOutput {
    var text: String
    var notifications: [String]
}

final class TerminalOutputSanitizer {
    private enum State {
        case normal
        case escape
        case csi
        case osc
        case oscEscape
        case singleByteEscape
    }

    private var state: State = .normal
    private var oscBuffer = ""

    func sanitize(_ text: String) -> SanitizedTerminalOutput {
        var output = String()
        var notifications: [String] = []
        output.reserveCapacity(text.count)

        for scalar in text.unicodeScalars {
            switch state {
            case .normal:
                consumeNormal(scalar, into: &output)
            case .escape:
                consumeEscape(scalar)
            case .csi:
                if isCSIFinalByte(scalar) {
                    state = .normal
                }
            case .osc:
                if scalar.value == 0x07 {
                    appendNotificationIfNeeded(from: oscBuffer, to: &notifications)
                    oscBuffer.removeAll(keepingCapacity: true)
                    state = .normal
                } else if scalar.value == 0x1B {
                    state = .oscEscape
                } else {
                    oscBuffer.unicodeScalars.append(scalar)
                }
            case .oscEscape:
                if scalar == "\\" {
                    appendNotificationIfNeeded(from: oscBuffer, to: &notifications)
                    oscBuffer.removeAll(keepingCapacity: true)
                    state = .normal
                } else {
                    oscBuffer.unicodeScalars.append(scalar)
                    state = .osc
                }
            case .singleByteEscape:
                state = .normal
            }
        }

        return SanitizedTerminalOutput(text: output, notifications: notifications)
    }

    private func consumeNormal(_ scalar: UnicodeScalar, into output: inout String) {
        switch scalar.value {
        case 0x1B:
            state = .escape
        case 0x9B:
            state = .csi
        case 0x9D:
            state = .osc
        case 0x07, 0x08, 0x09, 0x0A, 0x0D, 0x7F:
            output.unicodeScalars.append(scalar)
        case 0x00..<0x20:
            break
        default:
            output.unicodeScalars.append(scalar)
        }
    }

    private func consumeEscape(_ scalar: UnicodeScalar) {
        switch scalar {
        case "[":
            state = .csi
        case "]", "P", "^", "_":
            oscBuffer.removeAll(keepingCapacity: true)
            state = .osc
        case "(", ")", "*", "+", "-", ".", "/", "#", "%":
            state = .singleByteEscape
        default:
            state = .normal
        }
    }

    private func isCSIFinalByte(_ scalar: UnicodeScalar) -> Bool {
        scalar.value >= 0x40 && scalar.value <= 0x7E
    }

    private func appendNotificationIfNeeded(from payload: String, to notifications: inout [String]) {
        let parts = payload.split(separator: ";", maxSplits: 1).map(String.init)
        guard let command = parts.first, let body = parts.dropFirst().first else { return }

        switch command {
        case "9", "99", "777":
            let message = body
                .replacingOccurrences(of: "|", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !message.isEmpty {
                notifications.append(message)
            }
        default:
            break
        }
    }
}

final class TerminalActivityClassifier {
    private var lastAttentionSignature: String?
    private let maxMessageLength = 140

    func classify(_ text: String) -> TerminalRuntimeEvent {
        let normalizedLines = normalizedLines(from: text)
        let normalized = normalizedLines
            .joined(separator: " ")
            .lowercased()

        if containsAny(normalized, needles: [
            "permission denied",
            "command not found",
            "failed",
            "error:",
            "blocked",
            "mcp startup incomplete"
        ]) {
            return deduplicated(.blocked(message(
                prefix: "Blocked",
                fallback: "Session appears blocked or failed.",
                lines: normalizedLines,
                matching: [
                    "permission denied",
                    "command not found",
                    "failed",
                    "error:",
                    "blocked",
                    "mcp startup incomplete"
                ]
            )))
        }

        if containsAny(normalized, needles: [
            "continue?",
            "approve",
            "allow",
            "press enter",
            "waiting for input",
            "do you want to",
            "proceed?",
            "y/n",
            "yes/no"
        ]) {
            return deduplicated(.attention(message(
                prefix: "Needs input",
                fallback: "Session is waiting for input.",
                lines: normalizedLines,
                matching: [
                    "continue?",
                    "approve",
                    "allow",
                    "press enter",
                    "waiting for input",
                    "do you want to",
                    "proceed?",
                    "y/n",
                    "yes/no"
                ]
            )))
        }

        return .output
    }

    private func containsAny(_ text: String, needles: [String]) -> Bool {
        needles.contains { text.contains($0) }
    }

    private func normalizedLines(from text: String) -> [String] {
        text
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: .newlines)
            .map {
                $0
                    .replacingOccurrences(of: "\t", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
    }

    private func message(
        prefix: String,
        fallback: String,
        lines: [String],
        matching needles: [String]
    ) -> String {
        guard let line = lines.last(where: { line in
            let normalized = line.lowercased()
            return needles.contains { normalized.contains($0) }
        }) else {
            return fallback
        }

        let excerpt = truncated(line)
        return excerpt.isEmpty ? fallback : "\(prefix): \(excerpt)"
    }

    private func truncated(_ text: String) -> String {
        guard text.count > maxMessageLength else { return text }
        let endIndex = text.index(text.startIndex, offsetBy: maxMessageLength)
        return String(text[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }

    private func deduplicated(_ event: TerminalRuntimeEvent) -> TerminalRuntimeEvent {
        let signature = String(describing: event)
        guard signature != lastAttentionSignature else { return .output }
        lastAttentionSignature = signature
        return event
    }
}
