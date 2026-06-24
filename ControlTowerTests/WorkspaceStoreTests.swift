import XCTest
@testable import ControlTower

@MainActor
final class WorkspaceStoreTests: XCTestCase {
    func testClosingSelectedActiveSessionLeavesActiveLayoutResponsive() async {
        let sessions = [
            makeSession(title: "Shell", profile: .terminal, status: .running),
            makeSession(title: "Claude Code", profile: .claudeCode, status: .running),
            makeSession(title: "Codex", profile: .codex, status: .ready)
        ]
        let store = makeStore(sessions: sessions)
        store.layout = .grid
        store.selectedSessionID = sessions[1].id

        store.closeSession(sessions[1])
        await drainMainQueue()

        XCTAssertEqual(store.layout, .grid)
        XCTAssertEqual(store.selectedSessionID, sessions[0].id)
        XCTAssertEqual(store.workspace.sessions.map(\.id), [sessions[0].id, sessions[2].id])
        XCTAssertEqual(store.activeSessions.map(\.id), [sessions[0].id])
    }

    func testClosingLastSessionFallsBackToFocusLayoutAndNoSelection() async {
        let session = makeSession(title: "Shell", profile: .terminal, status: .running)
        let store = makeStore(sessions: [session])
        store.layout = .grid
        store.selectedSessionID = session.id

        store.closeSession(session)
        await drainMainQueue()

        XCTAssertEqual(store.layout, .focus)
        XCTAssertNil(store.selectedSessionID)
        XCTAssertTrue(store.workspace.sessions.isEmpty)
        XCTAssertTrue(store.activeSessions.isEmpty)
    }

    func testClosingSameSessionTwiceIsIdempotent() async {
        let first = makeSession(title: "Shell", profile: .terminal, status: .running)
        let second = makeSession(title: "Claude Code", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [first, second])
        store.layout = .grid
        store.selectedSessionID = first.id

        store.closeSession(first)
        store.closeSession(first)
        await drainMainQueue()
        await drainMainQueue()

        XCTAssertEqual(store.workspace.sessions.map(\.id), [second.id])
        XCTAssertEqual(store.selectedSessionID, second.id)
        XCTAssertEqual(store.layout, .grid)
    }

    func testApplicationTerminationClosesEverySessionAndResetsWorkspaceState() {
        let sessions = [
            makeSession(title: "Shell", profile: .terminal, status: .running),
            makeSession(title: "Codex", profile: .codex, status: .ready)
        ]
        let store = makeStore(sessions: sessions)
        store.layout = .grid
        store.selectedSessionID = sessions[1].id
        store.minimizedSessionIDs.insert(sessions[0].id)

        store.closeAllSessionsForApplicationTermination()

        XCTAssertTrue(store.workspace.sessions.isEmpty)
        XCTAssertTrue(store.activeSessions.isEmpty)
        XCTAssertNil(store.selectedSessionID)
        XCTAssertNil(store.pendingCloseConfirmation)
        XCTAssertEqual(store.layout, .focus)
        XCTAssertTrue(store.minimizedSessionIDs.isEmpty)
    }

    func testRequestCloseBusySessionPromptsForConfirmation() {
        let busy = makeSession(title: "Claude Code", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [busy])
        store.confirmsBusyClose = true

        let didClose = store.requestCloseSession(busy)

        XCTAssertFalse(didClose)
        XCTAssertEqual(store.pendingCloseConfirmation?.id, busy.id)
        XCTAssertEqual(store.workspace.sessions.map(\.id), [busy.id], "Session must not close until confirmed")
    }

    func testRequestCloseBusySessionCanBypassConfirmationForRemoteApprovedClose() {
        let busy = makeSession(title: "Claude Code", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [busy])
        store.confirmsBusyClose = true

        let didClose = store.requestCloseSession(busy, bypassConfirmation: true)

        XCTAssertTrue(didClose)
        XCTAssertNil(store.pendingCloseConfirmation)
        XCTAssertTrue(store.workspace.sessions.isEmpty)
        XCTAssertEqual(store.recentlyClosed.last?.id, busy.id)
    }

    func testRequestCloseIdleSessionClosesImmediately() {
        let idle = makeSession(title: "Shell", profile: .terminal, status: .ready)
        let store = makeStore(sessions: [idle])
        store.confirmsBusyClose = true

        let didClose = store.requestCloseSession(idle)

        XCTAssertTrue(didClose)
        XCTAssertNil(store.pendingCloseConfirmation)
        XCTAssertTrue(store.workspace.sessions.isEmpty)
    }

    func testConfirmPendingCloseClosesAndRecordsForUndo() {
        let busy = makeSession(title: "Codex", profile: .codex, status: .running)
        let store = makeStore(sessions: [busy])
        store.confirmsBusyClose = true

        store.requestCloseSession(busy)
        store.confirmPendingClose()

        XCTAssertNil(store.pendingCloseConfirmation)
        XCTAssertTrue(store.workspace.sessions.isEmpty)
        XCTAssertEqual(store.recentlyClosed.last?.id, busy.id)
        XCTAssertTrue(store.canReopenClosedSession)
    }

    func testSuppressFuturePromptsStopsConfirming() {
        let busy = makeSession(title: "Codex", profile: .codex, status: .running)
        let store = makeStore(sessions: [busy])
        store.confirmsBusyClose = true

        store.requestCloseSession(busy)
        store.confirmPendingClose(suppressFuturePrompts: true)

        XCTAssertFalse(store.confirmsBusyClose)
    }

    func testReopenRestoresMostRecentlyClosedSession() {
        let first = makeSession(title: "Shell", profile: .terminal, status: .ready)
        let second = makeSession(title: "Codex", profile: .codex, status: .ready)
        let store = makeStore(sessions: [first, second])

        store.closeSession(first)
        store.closeSession(second)
        let reopened = store.reopenLastClosedSession()

        XCTAssertEqual(reopened?.id, second.id, "Undo restores the most recently closed session")
        XCTAssertTrue(store.workspace.sessions.contains { $0.id == second.id })
        XCTAssertEqual(store.selectedSessionID, second.id)
    }

    func testReopenRestartsPreviouslyActiveSession() {
        let busy = makeSession(title: "Claude Code", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [busy])

        store.closeSession(busy)
        let reopened = store.reopenLastClosedSession()

        XCTAssertNotNil(reopened)
        XCTAssertEqual(store.workspace.sessions.first?.status, .running, "An active session relaunches on reopen")
    }

    func testRecentlyClosedIsCappedAtMaximum() {
        let sessions = (0..<(WorkspaceStore.maxRecentlyClosed + 3)).map {
            makeSession(title: "S\($0)", profile: .terminal, status: .ready)
        }
        let store = makeStore(sessions: sessions)

        for session in sessions {
            store.closeSession(session)
        }

        XCTAssertEqual(store.recentlyClosed.count, WorkspaceStore.maxRecentlyClosed)
        XCTAssertEqual(store.recentlyClosed.last?.id, sessions.last?.id, "Newest closure is retained")
    }

    func testDuplicateSessionCreatesIndependentCopy() {
        let original = makeSession(title: "Shell", profile: .terminal, status: .running)
        let store = makeStore(sessions: [original])

        store.duplicateSession(original)

        XCTAssertEqual(store.workspace.sessions.count, 2)
        let copy = store.workspace.sessions.last
        XCTAssertNotEqual(copy?.id, original.id)
        XCTAssertEqual(copy?.profile, original.profile)
        XCTAssertEqual(copy?.cwd, original.cwd)
        XCTAssertEqual(store.selectedSessionID, copy?.id)
    }

    func testMinimizeHidesFromGridAndRestoreBringsItBack() {
        let shell = makeSession(title: "Shell", profile: .terminal, status: .running)
        let codex = makeSession(title: "Codex", profile: .codex, status: .running)
        let store = makeStore(sessions: [shell, codex])
        store.layout = .grid
        store.selectedSessionID = shell.id

        store.minimizeSession(shell)

        XCTAssertTrue(store.minimizedSessionIDs.contains(shell.id))
        XCTAssertEqual(store.visibleActiveSessions.map(\.id), [codex.id])
        XCTAssertEqual(store.minimizedSessions.map(\.id), [shell.id])

        store.restoreSession(shell)

        XCTAssertFalse(store.minimizedSessionIDs.contains(shell.id))
        XCTAssertEqual(store.selectedSessionID, shell.id)
        XCTAssertEqual(store.visibleActiveSessions.count, 2)
    }

    func testMinimizingFocusedSessionFallsBackToGrid() {
        let session = makeSession(title: "Claude Code", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        store.focusSession(session)

        store.minimizeSession(session)

        XCTAssertEqual(store.layout, .grid)
        XCTAssertTrue(store.visibleActiveSessions.isEmpty)
        XCTAssertEqual(store.minimizedSessions.map(\.id), [session.id])
    }

    func testClosingMinimizedSessionClearsItFromTheDock() {
        let session = makeSession(title: "Shell", profile: .terminal, status: .running)
        let store = makeStore(sessions: [session])

        store.minimizeSession(session)
        store.closeSession(session)

        XCTAssertFalse(store.minimizedSessionIDs.contains(session.id))
        XCTAssertTrue(store.minimizedSessions.isEmpty)
    }

    func testFocusSessionSelectsAndEnlargesToFocusLayout() {
        let shell = makeSession(title: "Shell", profile: .terminal, status: .running)
        let codex = makeSession(title: "Codex", profile: .codex, status: .running)
        let store = makeStore(sessions: [shell, codex])
        store.layout = .grid

        store.focusSession(codex)

        XCTAssertEqual(store.selectedSessionID, codex.id)
        XCTAssertEqual(store.layout, .focus)
    }

    func testCustomSessionDoesNotAutoStartUntilCommandConfigured() {
        let store = makeStore(sessions: [])

        store.addSession(profile: .custom)

        XCTAssertEqual(store.workspace.sessions.count, 1)
        XCTAssertEqual(store.workspace.sessions.first?.status, .ready)
        XCTAssertEqual(store.workspace.sessions.first?.launchCommand, "Configure command")
    }

    func testSelectedSessionFallsBackToFirstWhenSelectionIsMissing() {
        let first = makeSession(title: "First", profile: .terminal, status: .ready)
        let store = makeStore(sessions: [first])

        store.selectedSessionID = UUID()

        XCTAssertEqual(store.selectedSession?.id, first.id)
    }

    func testSelectSessionClearsAttention() {
        let session = TerminalSession(
            title: "Waiting",
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: .terminal,
            status: .needsInput,
            unreadCount: 3,
            lastNotification: "Approve tool"
        )
        let store = makeStore(sessions: [session])

        store.selectSession(session)

        XCTAssertEqual(store.selectedSessionID, session.id)
        XCTAssertEqual(store.workspace.sessions[0].unreadCount, 0)
        XCTAssertNil(store.workspace.sessions[0].lastNotification)
        XCTAssertEqual(store.workspace.sessions[0].status, .ready)
    }

    func testClearAttentionKeepsRunningStatusWhenRuntimeIsRunning() {
        let session = makeSession(title: "Running", profile: .terminal, status: .running)
        let store = makeStore(sessions: [session])
        _ = store.runtime(for: session)
        var updated = session
        updated.status = .needsInput
        updated.unreadCount = 1
        updated.lastNotification = "Continue?"
        store.update(updated)

        store.clearAttention(for: session.id)

        XCTAssertEqual(store.workspace.sessions[0].status, .ready)
        XCTAssertEqual(store.workspace.sessions[0].unreadCount, 0)
    }

    func testJumpToNextWaitingSessionFocusesAndClearsAttention() {
        let first = makeSession(title: "First", profile: .terminal, status: .ready)
        let waiting = TerminalSession(
            title: "Waiting",
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: .terminal,
            status: .blocked,
            unreadCount: 1,
            lastNotification: "Blocked"
        )
        let store = makeStore(sessions: [first, waiting])
        store.layout = .grid

        store.jumpToNextWaitingSession()

        XCTAssertEqual(store.selectedSessionID, waiting.id)
        XCTAssertEqual(store.layout, .focus)
        XCTAssertEqual(store.workspace.sessions[1].unreadCount, 0)
        XCTAssertNil(store.workspace.sessions[1].lastNotification)
    }

    func testJumpToMostRecentUnreadSessionUsesLatestActivity() {
        let old = TerminalSession(
            title: "Old",
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: .terminal,
            status: .blocked,
            lastActivityAt: Date(timeIntervalSince1970: 10),
            unreadCount: 1,
            lastNotification: "Old"
        )
        let recent = TerminalSession(
            title: "Recent",
            cwd: URL(fileURLWithPath: NSTemporaryDirectory()),
            profile: .terminal,
            status: .needsInput,
            lastActivityAt: Date(timeIntervalSince1970: 20),
            unreadCount: 1,
            lastNotification: "Recent"
        )
        let store = makeStore(sessions: [old, recent])
        store.layout = .grid

        store.jumpToMostRecentUnreadSession()

        XCTAssertEqual(store.selectedSessionID, recent.id)
        XCTAssertEqual(store.layout, .focus)
        XCTAssertEqual(store.workspace.sessions[1].unreadCount, 0)
    }

    func testMarkSessionUnreadCreatesInboxItemAndMarkHandledClearsIt() {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])

        store.markSessionUnread(session, message: "Review this")

        XCTAssertEqual(store.workspace.sessions[0].unreadCount, 1)
        XCTAssertEqual(store.workspace.sessions[0].lastNotification, "Review this")
        XCTAssertEqual(store.unresolvedInboxItems.count, 1)

        store.markSessionHandled(store.workspace.sessions[0])

        XCTAssertEqual(store.workspace.sessions[0].unreadCount, 0)
        XCTAssertNil(store.workspace.sessions[0].lastNotification)
        XCTAssertTrue(store.unresolvedInboxItems.isEmpty)
    }

    func testUpdatePersistsAndReloadsWorkspace() {
        let session = makeSession(title: "Before", profile: .terminal, status: .ready)
        let url = temporaryPersistenceURL()
        let store = makeStore(sessions: [session], persistenceURL: url)
        var updated = session
        updated.title = "After"

        store.update(updated)
        let reloaded = WorkspaceStore(
            workspace: Workspace(id: UUID(), name: "Fallback", rootPath: URL(fileURLWithPath: "/tmp"), sessions: []),
            persistenceURL: url,
            requestNotifications: false
        )

        XCTAssertEqual(reloaded.workspace.sessions.first?.title, "After")
    }

    func testMarkRunningRejectsEmptyCustomCommand() {
        let session = makeSession(title: "Custom", profile: .custom, status: .ready)
        let store = makeStore(sessions: [session])

        store.markRunning(session)

        XCTAssertEqual(store.lastErrorMessage, "Configure a custom command before starting this session.")
        XCTAssertEqual(store.workspace.sessions[0].status, .ready)
    }

    func testSendInterruptDoesNotStartStoppedSession() {
        let session = makeSession(title: "Stopped", profile: .terminal, status: .ready)
        let store = makeStore(sessions: [session])

        store.sendInterrupt(to: session)

        XCTAssertEqual(store.workspace.sessions[0].status, .ready)
        XCTAssertFalse(store.runtime(for: session).isRunning)
    }

    func testRuntimeAttentionEventUpdatesWaitingSession() async {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        let runtime = store.runtime(for: session)

        runtime.consumeOutput("Do you want to proceed?")
        await drainMainQueue()

        XCTAssertEqual(store.workspace.sessions[0].status, .needsInput)
        XCTAssertEqual(store.workspace.sessions[0].unreadCount, 1)
        XCTAssertEqual(store.workspace.sessions[0].lastNotification, "Needs input: Do you want to proceed?")
        XCTAssertEqual(store.waitingSessions.map(\.id), [session.id])
    }

    func testRuntimeBlockedEventUpdatesBlockedSession() async {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        let runtime = store.runtime(for: session)

        runtime.consumeOutput("error: command failed")
        await drainMainQueue()

        XCTAssertEqual(store.workspace.sessions[0].status, .blocked)
        XCTAssertEqual(store.workspace.sessions[0].unreadCount, 1)
        XCTAssertEqual(store.workspace.sessions[0].lastNotification, "Blocked: error: command failed")
    }

    func testRuntimeOutputEventUpdatesActivityWithoutPersistingAttention() async {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        let runtime = store.runtime(for: session)

        runtime.consumeOutput("normal output")
        await drainMainQueue()

        XCTAssertEqual(store.workspace.sessions[0].status, .running)
        XCTAssertEqual(store.workspace.sessions[0].unreadCount, 0)
        XCTAssertNotNil(store.workspace.sessions[0].lastActivityAt)
    }

    func testCorruptWorkspaceFileIsQuarantinedNotOverwritten() throws {
        let url = temporaryPersistenceURL()
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("{ this is not valid workspace json".utf8).write(to: url)

        let fallback = Workspace(
            id: UUID(),
            name: "Fresh Start",
            rootPath: URL(fileURLWithPath: "/tmp"),
            sessions: []
        )
        let store = WorkspaceStore(workspace: fallback, persistenceURL: url, requestNotifications: false)

        // It fell back to the provided workspace rather than loading the unreadable data ...
        XCTAssertEqual(store.workspace.name, "Fresh Start")
        XCTAssertNotNil(store.lastErrorMessage, "the user should be told their data couldn't be read")

        // ... and the unreadable bytes were preserved in a timestamped backup, not destroyed.
        let directory = url.deletingLastPathComponent()
        let backups = try FileManager.default
            .contentsOfDirectory(atPath: directory.path)
            .filter { $0.contains("corrupt") }
        XCTAssertEqual(backups.count, 1, "the corrupt file must be quarantined exactly once")
    }

    func testAttentionEventAddsInboxItem() async {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        let runtime = store.runtime(for: session)

        runtime.consumeOutput("Do you want to proceed?")
        await drainMainQueue()

        XCTAssertEqual(store.unresolvedInboxItems.count, 1)
        XCTAssertEqual(store.unresolvedInboxItems.first?.kind, .needsInput)
        XCTAssertEqual(store.unresolvedInboxItems.first?.sessionID, session.id)
    }

    func testSelectingSessionResolvesItsInboxItems() {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        store.recordInboxItem(.blocked, message: "boom", for: session.id)
        XCTAssertEqual(store.unresolvedInboxItems.count, 1)

        store.selectSession(session)

        XCTAssertTrue(store.unresolvedInboxItems.isEmpty, "viewing a session clears its Inbox items")
    }

    func testClosingSessionRemovesItsInboxItems() {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        store.recordInboxItem(.blocked, message: "boom", for: session.id)

        store.closeSession(session)

        XCTAssertTrue(store.inboxItems.isEmpty)
    }

    func testImmediateCloseSaveIsNotOverwrittenByPendingActivityPersist() async throws {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let url = temporaryPersistenceURL()
        let store = makeStore(sessions: [session], persistenceURL: url)

        store.ingestSupervisionEvent(.needsPermission("Allow Bash?"), for: session.id)
        store.closeSession(session)

        try await Task.sleep(nanoseconds: 500_000_000)
        let data = try Data(contentsOf: url)
        let restored = try JSONDecoder().decode(Workspace.self, from: data)
        XCTAssertFalse(
            restored.sessions.contains { $0.id == session.id },
            "a delayed activity persist must not resurrect a session after close"
        )
    }

    func testPerSessionCostCapPausesAndInterruptsTheSession() {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        UserDefaults.standard.set(0.10, forKey: CostCapSettings.perSessionCapKey)
        defer { UserDefaults.standard.removeObject(forKey: CostCapSettings.perSessionCapKey) }

        store.applyCostSummary(CostSummary(costUSD: 0.25), for: session.id)

        XCTAssertEqual(store.workspace.sessions[0].status, .paused, "crossing the cap must pause the agent")
        XCTAssertGreaterThan(store.workspace.sessions[0].unreadCount, 0)
        XCTAssertEqual(store.sessionCosts[session.id]?.costUSD, 0.25)
    }

    func testCostUnderCapDoesNotPause() {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        UserDefaults.standard.set(1.00, forKey: CostCapSettings.perSessionCapKey)
        defer { UserDefaults.standard.removeObject(forKey: CostCapSettings.perSessionCapKey) }

        store.applyCostSummary(CostSummary(costUSD: 0.25), for: session.id)

        XCTAssertEqual(store.workspace.sessions[0].status, .running)
    }

    func testCostCapOfZeroIsDisabled() {
        let session = makeSession(title: "Agent", profile: .claudeCode, status: .running)
        let store = makeStore(sessions: [session])
        UserDefaults.standard.removeObject(forKey: CostCapSettings.perSessionCapKey)

        store.applyCostSummary(CostSummary(costUSD: 999), for: session.id)

        XCTAssertEqual(store.workspace.sessions[0].status, .running, "a 0/unset cap never pauses")
    }

    private func makeStore(
        sessions: [TerminalSession],
        persistenceURL: URL? = nil
    ) -> WorkspaceStore {
        let workspace = Workspace(
            id: UUID(),
            name: "Test Workspace",
            rootPath: URL(fileURLWithPath: NSTemporaryDirectory()),
            sessions: sessions
        )
        return WorkspaceStore(
            workspace: workspace,
            persistenceURL: persistenceURL ?? temporaryPersistenceURL(),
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
            .appendingPathComponent("ControlTowerTests", isDirectory: true)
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
