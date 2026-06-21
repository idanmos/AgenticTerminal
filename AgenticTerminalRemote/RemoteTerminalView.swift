import SwiftUI
import UIKit

/// Bridges Ghostty's UIKit surface into SwiftUI. Raw bytes streamed from the Mac are fed
/// in; keystrokes are forwarded back as `sendInput` so the mirror is read *and* write.
struct RemoteTerminalView: UIViewRepresentable {
    let sessionID: UUID
    let client: RemoteControlClient

    func makeCoordinator() -> Coordinator {
        Coordinator(sessionID: sessionID, client: client)
    }

    func makeUIView(context: Context) -> GhosttyRemoteTerminalUIView {
        let terminal = GhosttyRemoteTerminalUIView()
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

    func updateUIView(_ uiView: GhosttyRemoteTerminalUIView, context: Context) {}

    final class Coordinator: NSObject, GhosttyRemoteTerminalUIViewDelegate {
        let sessionID: UUID
        let client: RemoteControlClient
        weak var terminal: GhosttyRemoteTerminalUIView?
        private var lastRequestedSize: (cols: Int, rows: Int)?
        private var resizeTask: Task<Void, Never>?

        init(sessionID: UUID, client: RemoteControlClient) {
            self.sessionID = sessionID
            self.client = client
        }

        deinit {
            resizeTask?.cancel()
        }

        func terminalView(_ terminalView: GhosttyRemoteTerminalUIView, didProduceInput text: String) {
            client.send(.sendInput(sessionID: sessionID, text: text))
        }

        func terminalView(_ terminalView: GhosttyRemoteTerminalUIView, didResizeToCols cols: Int, rows: Int) {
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
protocol GhosttyRemoteTerminalUIViewDelegate: AnyObject {
    func terminalView(_ terminalView: GhosttyRemoteTerminalUIView, didProduceInput text: String)
    func terminalView(_ terminalView: GhosttyRemoteTerminalUIView, didResizeToCols cols: Int, rows: Int)
}

@MainActor
final class GhosttyRemoteTerminalUIView: UIView, UIKeyInput {
    weak var delegate: GhosttyRemoteTerminalUIViewDelegate?
    private var renderer: GhosttySurfaceRenderer?
    private var lastGridSize: (cols: Int, rows: Int)?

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
        ensureRenderer()
        renderer?.sendCommittedText(text)
    }

    func deleteBackward() {
        delegate?.terminalView(self, didProduceInput: "\u{7F}")
    }

    func processOutput(_ data: Data) {
        ensureRenderer()
        renderer?.processOutput(data)
        updateRendererSize()
    }

    func reset() {
        renderer?.reset()
        lastGridSize = nil
        updateRendererSize()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateRendererSize()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        ensureRenderer()
        updateRendererSize()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        becomeFirstResponder()
        super.touchesBegan(touches, with: event)
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        ensureRenderer()
        var handledAll = true
        for press in presses {
            guard let key = press.key else {
                handledAll = false
                continue
            }
            if handleLocalShortcut(key) {
                continue
            }
            let handled = renderer?.sendKey(
                keyCode: UInt32(key.keyCode.rawValue),
                text: key.characters.isEmpty ? nil : key.characters,
                unshiftedCodepoint: key.charactersIgnoringModifiers.unicodeScalars.first?.value ?? 0,
                mods: ghosttyModifiers(from: key.modifierFlags),
                isRepeat: false
            ) ?? false
            handledAll = handledAll && handled
        }
        if !handledAll {
            super.pressesBegan(presses, with: event)
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        ensureRenderer()
        for press in presses {
            guard let key = press.key else { continue }
            renderer?.sendKeyUp(keyCode: UInt32(key.keyCode.rawValue), mods: ghosttyModifiers(from: key.modifierFlags))
        }
    }

    private func configure() {
        backgroundColor = .black
        isOpaque = true
        isMultipleTouchEnabled = true
    }

    private func ensureRenderer() {
        guard renderer == nil else { return }
        renderer = GhosttySurfaceRenderer(hostObject: self, fontSize: 10, forwardsOutputGeneratedInput: false) { [weak self] data in
            guard let self, let text = String(data: data, encoding: .utf8), !text.isEmpty else { return }
            delegate?.terminalView(self, didProduceInput: text)
        }
    }

    private func updateRendererSize() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        ensureRenderer()
        let scale = window?.screen.scale ?? traitCollection.displayScale
        let pixelWidth = UInt32(max(1, (bounds.width * scale).rounded(.toNearestOrAwayFromZero)))
        let pixelHeight = UInt32(max(1, (bounds.height * scale).rounded(.toNearestOrAwayFromZero)))
        guard let gridSize = renderer?.setPixelSize(width: pixelWidth, height: pixelHeight, scale: scale) else { return }
        if lastGridSize?.cols != gridSize.cols || lastGridSize?.rows != gridSize.rows {
            lastGridSize = gridSize
            delegate?.terminalView(self, didResizeToCols: gridSize.cols, rows: gridSize.rows)
        }
    }

    private func handleLocalShortcut(_ key: UIKey) -> Bool {
        guard key.modifierFlags.contains(.command) else { return false }
        switch key.charactersIgnoringModifiers.lowercased() {
        case "v":
            if let text = UIPasteboard.general.string, !text.isEmpty {
                renderer?.sendText(text)
            }
            return true
        default:
            return false
        }
    }

    private func ghosttyModifiers(from flags: UIKeyModifierFlags) -> GhosttyInputModifiers {
        var result: GhosttyInputModifiers = []
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.alternate) { result.insert(.alt) }
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.alphaShift) { result.insert(.caps) }
        if flags.contains(.numericPad) { result.insert(.numeric) }
        return result
    }
}
