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
    /// Raw, un-sanitized PTY bytes retained so a (re)attaching terminal renderer can replay the
    /// full VT/ANSI stream and reconstruct the on-screen state.
    private(set) var rawScrollback: [UInt8] = []
    private(set) var session: TerminalSession
    private var process: PTYProcess?
    private var observers: [UUID: OutputObserver] = [:]
    private var rawObservers: [UUID: RawObserver] = [:]
    private var outputSanitizer = TerminalOutputSanitizer()
    private let activityClassifier = TerminalActivityClassifier()
    private var scrollbackUTF16Length = 0
    /// Trailing bytes of an incomplete UTF-8 sequence carried over from the previous `ingest` chunk,
    /// so a multibyte code point split across two PTY reads isn't decoded into U+FFFD.
    private var pendingUTF8: [UInt8] = []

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

    /// Registers a terminal renderer for raw PTY bytes. By default the current scrollback is
    /// replayed immediately so a freshly attached view reconstructs the terminal state.
    func addRawObserver(replayExisting: Bool = true, _ observer: @escaping RawObserver) -> UUID {
        let token = UUID()
        rawObservers[token] = observer
        if replayExisting, !rawScrollback.isEmpty {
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

        // The raw path is byte-accurate and is what the terminal renderer consumes, so it always gets the full
        // chunk verbatim.
        rawScrollback.append(contentsOf: bytes)
        trimRawScrollbackIfNeeded()
        rawObservers.values.forEach { $0(bytes) }

        // The text path (scrollback + notification classifier) decodes only on UTF-8 boundaries:
        // any incomplete multibyte sequence at the chunk's tail is held back for the next read.
        pendingUTF8.append(contentsOf: bytes)
        let decodableCount = Self.completeUTF8PrefixLength(pendingUTF8)
        guard decodableCount > 0 else { return }
        let decodable = pendingUTF8[..<decodableCount]
        let text = String(decoding: decodable, as: UTF8.self)
        pendingUTF8.removeFirst(decodableCount)
        consumeOutput(text)
    }

    /// Returns the number of leading bytes of `bytes` that form complete UTF-8 sequences, so a
    /// multibyte code point straddling a read() boundary stays buffered instead of being mangled.
    static func completeUTF8PrefixLength(_ bytes: [UInt8]) -> Int {
        guard !bytes.isEmpty else { return 0 }
        // The final sequence can be at most 4 bytes, so its lead byte is within the last 4.
        let lowerBound = max(0, bytes.count - 4)
        var index = bytes.count - 1
        while index >= lowerBound {
            let byte = bytes[index]
            let isContinuation = byte & 0b1100_0000 == 0b1000_0000
            if !isContinuation {
                let expected: Int
                if byte & 0b1000_0000 == 0 { expected = 1 }
                else if byte & 0b1110_0000 == 0b1100_0000 { expected = 2 }
                else if byte & 0b1111_0000 == 0b1110_0000 { expected = 3 }
                else if byte & 0b1111_1000 == 0b1111_0000 { expected = 4 }
                else { expected = 1 } // invalid lead byte: let the decoder substitute it now
                let available = bytes.count - index
                return available >= expected ? bytes.count : index
            }
            index -= 1
        }
        // No lead byte within the last 4 (malformed run): decode everything and let substitution happen.
        return bytes.count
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

    // "Blocked"/"Needs input" detection splits needles into PHRASES (matched as substrings - they
    // carry punctuation or multiple words, so they don't overmatch) and WORDS (matched as whole
    // tokens, so "allow" no longer fires on "allowed", "blocked" not on "unblocked", etc.).
    private static let blockedPhrases = ["permission denied", "command not found", "error:", "mcp startup incomplete"]
    private static let blockedWords = ["failed", "blocked"]
    private static let attentionPhrases = ["continue?", "press enter", "waiting for input", "do you want to", "proceed?", "y/n", "yes/no"]
    private static let attentionWords = ["approve", "allow"]

    func classify(_ text: String) -> TerminalRuntimeEvent {
        let lines = normalizedLines(from: text)

        if let line = lastLine(in: lines, words: Self.blockedWords, phrases: Self.blockedPhrases) {
            return deduplicated(.blocked(message(
                prefix: "Blocked",
                fallback: "Session appears blocked or failed.",
                line: line
            )))
        }

        if let line = lastLine(in: lines, words: Self.attentionWords, phrases: Self.attentionPhrases) {
            return deduplicated(.attention(message(
                prefix: "Needs input",
                fallback: "Session is waiting for input.",
                line: line
            )))
        }

        return .output
    }

    /// The most recent line matching any phrase (substring) or whole-word token.
    private func lastLine(in lines: [String], words: [String], phrases: [String]) -> String? {
        lines.last { lineMatches($0.lowercased(), words: words, phrases: phrases) }
    }

    private func lineMatches(_ lowerLine: String, words: [String], phrases: [String]) -> Bool {
        if phrases.contains(where: { lowerLine.contains($0) }) { return true }
        guard !words.isEmpty else { return false }
        let tokens = Set(lowerLine.split { !($0.isLetter || $0.isNumber) }.map(String.init))
        return words.contains(where: tokens.contains)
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

    private func message(prefix: String, fallback: String, line: String) -> String {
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
