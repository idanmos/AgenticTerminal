import SwiftUI
import UIKit

/// Bridges the iOS live-terminal surface into SwiftUI. Raw bytes streamed from the Mac are rendered
/// in a native text view; keystrokes are forwarded back as `sendInput`.
struct RemoteTerminalView: UIViewRepresentable {
    let sessionID: UUID
    let client: RemoteControlClient

    func makeCoordinator() -> Coordinator {
        Coordinator(sessionID: sessionID, client: client)
    }

    func makeUIView(context: Context) -> RemoteTerminalTextView {
        let terminal = RemoteTerminalTextView()
        terminal.delegate = context.coordinator
        context.coordinator.terminal = terminal

        // Route this session's streamed output into the terminal. The handler is invoked on the main
        // actor by the client, so feeding the view here is safe. Keyed per session, so other live
        // terminals (iPad split view) keep their own handlers.
        client.setOutputHandler({ [weak terminal] feed in
            switch feed {
            case .reset:
                terminal?.reset()
            case .bytes(let data):
                terminal?.processOutput(data)
            }
        }, for: sessionID)
        return terminal
    }

    func updateUIView(_ uiView: RemoteTerminalTextView, context: Context) {}

    static func dismantleUIView(_ uiView: RemoteTerminalTextView, coordinator: Coordinator) {
        coordinator.client.removeOutputHandler(for: coordinator.sessionID)
        coordinator.resizeTask?.cancel()
        coordinator.terminal = nil
        uiView.delegate = nil
        uiView.cleanup()
    }

    final class Coordinator: NSObject, RemoteTerminalTextViewDelegate {
        let sessionID: UUID
        let client: RemoteControlClient
        weak var terminal: RemoteTerminalTextView?
        fileprivate var lastRequestedSize: (cols: Int, rows: Int)?
        fileprivate var resizeTask: Task<Void, Never>?

        init(sessionID: UUID, client: RemoteControlClient) {
            self.sessionID = sessionID
            self.client = client
        }

        deinit {
            resizeTask?.cancel()
        }

        func terminalView(_ terminalView: RemoteTerminalTextView, didProduceInput text: String) {
            client.send(.sendInput(sessionID: sessionID, text: text))
        }

        func terminalView(_ terminalView: RemoteTerminalTextView, didResizeToCols cols: Int, rows: Int) {
            guard cols > 0, rows > 0 else { return }
            guard lastRequestedSize?.cols != cols || lastRequestedSize?.rows != rows else { return }
            lastRequestedSize = (cols, rows)
            resizeTask?.cancel()

            let client = client
            let sessionID = sessionID
            resizeTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
                client.resizeTerminal(sessionID: sessionID, cols: cols, rows: rows)
            }
        }
    }
}

@MainActor
protocol RemoteTerminalTextViewDelegate: AnyObject {
    func terminalView(_ terminalView: RemoteTerminalTextView, didProduceInput text: String)
    func terminalView(_ terminalView: RemoteTerminalTextView, didResizeToCols cols: Int, rows: Int)
}

@MainActor
final class RemoteTerminalTextView: UIView, UIKeyInput {
    weak var delegate: RemoteTerminalTextViewDelegate?
    private var lastGridSize: (cols: Int, rows: Int)?
    private var pendingOutputChunks: [Data] = []
    private var pendingOutputReadIndex = 0
    private var pendingOutputByteCount = 0
    private var outputPumpTask: Task<Void, Never>?
    private let textView = UITextView()
    private let placeholderLabel = UILabel()
    private let terminalFont = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private lazy var terminalTextAttributes: [NSAttributedString.Key: Any] = [
        .font: terminalFont,
        .foregroundColor: UIColor(white: 0.86, alpha: 1),
    ]

    private static let outputChunkSize = 16_384
    private static let maxOutputChunksPerTurn = 4
    private static let maxPendingOutputBytes = 2 * 1_048_576
    private static let maxRenderedCharacters = 200_000

    deinit {
        outputPumpTask?.cancel()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { false }
    var keyboardType: UIKeyboardType {
        get { .asciiCapable }
        set {}
    }
    var autocorrectionType: UITextAutocorrectionType {
        get { .no }
        set {}
    }
    var autocapitalizationType: UITextAutocapitalizationType {
        get { .none }
        set {}
    }

    func insertText(_ text: String) {
        guard !text.isEmpty else { return }
        delegate?.terminalView(self, didProduceInput: text)
    }

    func deleteBackward() {
        delegate?.terminalView(self, didProduceInput: "\u{7F}")
    }

    func processOutput(_ data: Data) {
        guard !data.isEmpty else { return }
        appendOutputChunks(data)
        startOutputPumpIfNeeded()
    }

    func reset() {
        outputPumpTask?.cancel()
        outputPumpTask = nil
        clearPendingOutput(keepingCapacity: true)
        textView.textStorage.setAttributedString(NSAttributedString())
        placeholderLabel.isHidden = false
        lastGridSize = nil
        updateRendererSize()
    }

    func cleanup() {
        outputPumpTask?.cancel()
        outputPumpTask = nil
        clearPendingOutput(keepingCapacity: false)
        textView.textStorage.setAttributedString(NSAttributedString())
        placeholderLabel.isHidden = false
        lastGridSize = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateRendererSize()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            outputPumpTask?.cancel()
            outputPumpTask = nil
        } else {
            updateRendererSize()
            startOutputPumpIfNeeded()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        becomeFirstResponder()
        super.touchesBegan(touches, with: event)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handledAll = true
        for press in presses {
            guard let key = press.key else {
                handledAll = false
                continue
            }
            if handleLocalShortcut(key) {
                continue
            }
            guard let text = remoteText(for: key), !text.isEmpty else {
                handledAll = false
                continue
            }
            delegate?.terminalView(self, didProduceInput: text)
        }
        if !handledAll {
            super.pressesBegan(presses, with: event)
        }
    }

    private func configure() {
        backgroundColor = .black
        isOpaque = true
        isMultipleTouchEnabled = true
        configureTextView()
    }

    private func configureTextView() {
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.backgroundColor = .black
        textView.textColor = UIColor(white: 0.86, alpha: 1)
        textView.tintColor = .white
        textView.font = terminalFont
        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.contentInset = UIEdgeInsets(top: 8, left: 8, bottom: 12, right: 8)
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        addSubview(textView)
        let tap = UITapGestureRecognizer(target: self, action: #selector(focusTerminal))
        textView.addGestureRecognizer(tap)

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.text = "Waiting for terminal output..."
        placeholderLabel.textColor = UIColor(white: 0.38, alpha: 1)
        placeholderLabel.font = terminalFont
        addSubview(placeholderLabel)

        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: trailingAnchor),
            textView.topAnchor.constraint(equalTo: topAnchor),
            textView.bottomAnchor.constraint(equalTo: bottomAnchor),
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 12),
        ])
    }

    @objc private func focusTerminal() {
        becomeFirstResponder()
    }

    private func appendOutputChunks(_ data: Data) {
        pendingOutputChunks.reserveCapacity(pendingOutputChunks.count + max(1, data.count / Self.outputChunkSize))
        var offset = data.startIndex
        while offset < data.endIndex {
            let end = data.index(offset, offsetBy: Self.outputChunkSize, limitedBy: data.endIndex) ?? data.endIndex
            let chunk = data.subdata(in: offset..<end)
            pendingOutputChunks.append(chunk)
            pendingOutputByteCount += chunk.count
            offset = end
        }
        trimPendingOutputIfNeeded()
    }

    private func startOutputPumpIfNeeded() {
        guard outputPumpTask == nil, hasPendingOutput, window != nil else { return }
        outputPumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.outputPumpTask = nil }

            while !Task.isCancelled, self.hasPendingOutput {
                let batchCount = min(Self.maxOutputChunksPerTurn, self.pendingOutputChunks.count - self.pendingOutputReadIndex)
                var batch = Data()
                for _ in 0..<batchCount {
                    guard !Task.isCancelled, self.hasPendingOutput else { break }
                    let chunk = self.pendingOutputChunks[self.pendingOutputReadIndex]
                    self.pendingOutputReadIndex += 1
                    self.pendingOutputByteCount -= chunk.count
                    batch.append(chunk)
                }
                self.appendRenderedOutput(batch)
                self.compactPendingOutputIfNeeded()
                self.updateRendererSize()
                await Task.yield()
            }
            self.compactPendingOutput()
        }
    }

    private var hasPendingOutput: Bool {
        pendingOutputReadIndex < pendingOutputChunks.count
    }

    private func trimPendingOutputIfNeeded() {
        guard pendingOutputByteCount > Self.maxPendingOutputBytes else { return }
        while pendingOutputByteCount > Self.maxPendingOutputBytes, hasPendingOutput {
            pendingOutputByteCount -= pendingOutputChunks[pendingOutputReadIndex].count
            pendingOutputReadIndex += 1
        }
        compactPendingOutput()
    }

    private func compactPendingOutputIfNeeded() {
        guard pendingOutputReadIndex >= 64 else { return }
        compactPendingOutput()
    }

    private func compactPendingOutput() {
        guard pendingOutputReadIndex > 0 else { return }
        pendingOutputChunks.removeFirst(pendingOutputReadIndex)
        pendingOutputReadIndex = 0
    }

    private func clearPendingOutput(keepingCapacity: Bool) {
        pendingOutputChunks.removeAll(keepingCapacity: keepingCapacity)
        pendingOutputReadIndex = 0
        pendingOutputByteCount = 0
    }

    private func appendRenderedOutput(_ data: Data) {
        guard !data.isEmpty else { return }
        let decoded = String(decoding: data, as: UTF8.self)
        let plain = Self.plainTerminalText(from: decoded)
        guard !plain.isEmpty else { return }
        textView.textStorage.append(NSAttributedString(string: plain, attributes: terminalTextAttributes))
        trimRenderedTextIfNeeded()
        placeholderLabel.isHidden = textView.textStorage.length > 0
        scrollToBottom()
    }

    private func updateRendererSize() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let characterWidth = max(1, "W".size(withAttributes: [.font: terminalFont]).width)
        let lineHeight = max(1, terminalFont.lineHeight)
        let horizontalInset = textView.contentInset.left + textView.contentInset.right
        let verticalInset = textView.contentInset.top + textView.contentInset.bottom
        let cols = max(20, Int(((bounds.width - horizontalInset) / characterWidth).rounded(.down)))
        let rows = max(5, Int(((bounds.height - verticalInset) / lineHeight).rounded(.down)))
        if lastGridSize?.cols != cols || lastGridSize?.rows != rows {
            lastGridSize = (cols, rows)
            delegate?.terminalView(self, didResizeToCols: cols, rows: rows)
        }
    }

    private func handleLocalShortcut(_ key: UIKey) -> Bool {
        guard key.modifierFlags.contains(.command) else { return false }
        switch key.charactersIgnoringModifiers.lowercased() {
        case "v":
            if let text = UIPasteboard.general.string, !text.isEmpty {
                delegate?.terminalView(self, didProduceInput: text)
            }
            return true
        default:
            return false
        }
    }

    private func remoteText(for key: UIKey) -> String? {
        switch key.keyCode {
        case .keyboardReturnOrEnter, .keypadEnter:
            return "\n"
        case .keyboardTab:
            return "\t"
        case .keyboardEscape:
            return "\u{1B}"
        case .keyboardUpArrow:
            return "\u{1B}[A"
        case .keyboardDownArrow:
            return "\u{1B}[B"
        case .keyboardRightArrow:
            return "\u{1B}[C"
        case .keyboardLeftArrow:
            return "\u{1B}[D"
        default:
            return key.characters.isEmpty ? nil : key.characters
        }
    }

    private func trimRenderedTextIfNeeded() {
        let overflow = textView.textStorage.length - Self.maxRenderedCharacters
        guard overflow > 0 else { return }
        let trimLength = max(overflow, 16_384)
        textView.textStorage.deleteCharacters(in: NSRange(location: 0, length: min(trimLength, textView.textStorage.length)))
    }

    private func scrollToBottom() {
        let length = textView.textStorage.length
        guard length > 0 else { return }
        let range = NSRange(location: length - 1, length: 1)
        textView.scrollRangeToVisible(range)
    }

    private static func plainTerminalText(from text: String) -> String {
        var output = ""
        var iterator = text.makeIterator()
        while let character = iterator.next() {
            if character == "\u{1B}" {
                skipEscapeSequence(&iterator)
            } else if character == "\r" {
                output.append("\n")
            } else if character == "\u{08}" {
                if !output.isEmpty { output.removeLast() }
            } else if character == "\u{07}" {
                continue
            } else if character == "\n" || character == "\t" || !character.unicodeScalars.allSatisfy({ $0.value < 32 }) {
                output.append(character)
            }
        }
        return output
    }

    private static func skipEscapeSequence(_ iterator: inout String.Iterator) {
        guard let first = iterator.next() else { return }
        if first == "]" {
            while let character = iterator.next(), character != "\u{07}" {}
            return
        }
        if first == "[" {
            while let character = iterator.next() {
                guard let scalar = character.unicodeScalars.first else { continue }
                if scalar.value >= 0x40, scalar.value <= 0x7E { break }
            }
        }
    }
}
