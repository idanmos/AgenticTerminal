import AppKit
import SwiftUI
import XCTest
@testable import AgenticTerminal

@MainActor
final class ContentViewRenderTests: XCTestCase {
    func testContentViewRendersEmptyWorkspace() async {
        let store = makeStore(sessions: [])

        render(store: store)
        await drainMainQueue()

        XCTAssertNil(store.selectedSession)
    }

    func testContentViewRendersStoppedTerminalFocus() async {
        let session = makeSession(title: "Stopped", profile: .terminal, status: .ready)
        let store = makeStore(sessions: [session])

        render(store: store)
        await drainMainQueue()

        XCTAssertEqual(store.selectedSession?.id, session.id)
        XCTAssertFalse(store.runtime(for: session).isRunning)
    }

    func testContentViewRendersCustomCommandFocus() async {
        var session = makeSession(title: "Custom", profile: .custom, status: .ready)
        session.customCommand = "echo test"
        let store = makeStore(sessions: [session])

        render(store: store)
        await drainMainQueue()

        XCTAssertEqual(store.selectedSession?.customCommand, "echo test")
    }

    func testContentViewRendersActiveGridAndAttentionSectionWithoutAutoStarting() async {
        let running = makeSession(title: "Shell", profile: .terminal, status: .running)
        let waiting = TerminalSession(
            title: "Claude",
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: .claudeCode,
            status: .needsInput,
            unreadCount: 2,
            lastNotification: "Approve tool"
        )
        let store = makeStore(sessions: [running, waiting])
        store.layout = .grid

        render(store: store)
        await drainMainQueue()

        XCTAssertEqual(store.activeSessions.map(\.id), [running.id, waiting.id])
        XCTAssertEqual(store.waitingSessions.map(\.id), [waiting.id])
        XCTAssertFalse(store.runtime(for: running).isRunning)
    }

    private func render(store: WorkspaceStore) {
        let view = NSHostingView(rootView: ContentView().environment(store))
        view.frame = NSRect(x: 0, y: 0, width: 1180, height: 760)
        view.layoutSubtreeIfNeeded()
    }

    private func makeStore(sessions: [TerminalSession]) -> WorkspaceStore {
        WorkspaceStore(
            workspace: Workspace(
                id: UUID(),
                name: "Render Tests",
                rootPath: URL(fileURLWithPath: NSTemporaryDirectory()),
                sessions: sessions
            ),
            persistenceURL: temporaryPersistenceURL(),
            requestNotifications: false
        )
    }

    private func makeSession(
        title: String,
        profile: SessionProfile,
        status: SessionStatus
    ) -> TerminalSession {
        TerminalSession(
            title: title,
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: profile,
            status: status
        )
    }

    private func temporaryPersistenceURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("AgenticTerminalRenderTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("workspace.json")
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }
}
