import SwiftUI
import SwiftTerm

/// Bridges SwiftTerm's UIKit `TerminalView` into SwiftUI. Raw bytes streamed from the Mac are fed
/// in; keystrokes are forwarded back as `sendInput` so the mirror is read *and* write.
struct RemoteTerminalView: UIViewRepresentable {
    let sessionID: UUID
    let client: RemoteControlClient

    func makeCoordinator() -> Coordinator {
        Coordinator(sessionID: sessionID, client: client)
    }

    func makeUIView(context: Context) -> TerminalView {
        let terminal = TerminalView(frame: .zero, font: nil)
        terminal.terminalDelegate = context.coordinator
        context.coordinator.terminal = terminal

        // Route this session's streamed output into the terminal. The handler is invoked on the main
        // actor by the client, so feeding the view here is safe. Keyed per session, so other live
        // terminals (iPad split view) keep their own handlers.
        client.setOutputHandler({ [weak terminal] data in
            terminal?.feed(byteArray: ArraySlice(data))
        }, for: sessionID)
        return terminal
    }

    func updateUIView(_ uiView: TerminalView, context: Context) {}

    final class Coordinator: NSObject, TerminalViewDelegate {
        let sessionID: UUID
        let client: RemoteControlClient
        weak var terminal: TerminalView?

        init(sessionID: UUID, client: RemoteControlClient) {
            self.sessionID = sessionID
            self.client = client
        }

        // Keystrokes typed on the phone are relayed to the Mac session. SwiftTerm calls this on
        // the main thread, but the requirement is nonisolated, so hop explicitly.
        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            let text = String(decoding: data, as: UTF8.self)
            let sessionID = sessionID
            let client = client
            Task { @MainActor in
                client.send(.sendInput(sessionID: sessionID, text: text))
            }
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
        func bell(source: TerminalView) {}
        func clipboardCopy(source: TerminalView, content: Data) {}
        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}
