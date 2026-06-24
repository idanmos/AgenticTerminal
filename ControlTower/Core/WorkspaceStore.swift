import Foundation
import Observation
import UserNotifications

@MainActor
@Observable
final class WorkspaceStore {
    var workspace = Workspace.sample
    var selectedSessionID: TerminalSession.ID?
    var layout: WorkspaceLayout = .focus
    var lastErrorMessage: String?
    var sessionMetadata: [TerminalSession.ID: WorkspaceMetadata] = [:]
    var projectActions: [ProjectAction] = []
    /// Per-session local cost/token totals, computed from each agent's transcript JSONL.
    var sessionCosts: [TerminalSession.ID: CostSummary] = [:]
    /// Cross-session attention Inbox: every moment needing a human, newest last. Capped.
    var inboxItems: [InboxItem] = []
    static let maxInboxItems = 100

    /// Closed sessions kept for undo (oldest first, most-recent last), capped at `maxRecentlyClosed`.
    private(set) var recentlyClosed: [TerminalSession] = []
    /// Non-nil while a "close a busy session?" confirmation dialog should be shown for this session.
    var pendingCloseConfirmation: TerminalSession?
    /// Non-nil while the diff/merge-readiness review panel should be shown for this session.
    var sessionToReview: TerminalSession?
    /// Whether closing a busy (running / waiting / blocked) session prompts for confirmation.
    var confirmsBusyClose: Bool

    static let maxRecentlyClosed = 10
    @ObservationIgnored private static let suppressBusyCloseKey = "suppressBusyCloseConfirmation"

    @ObservationIgnored private var runtimes: [TerminalSession.ID: TerminalRuntime] = [:]
    @ObservationIgnored private let persistenceURL: URL

    init(
        workspace initialWorkspace: Workspace = .sample,
        persistenceURL: URL = WorkspaceStore.makePersistenceURL(),
        requestNotifications: Bool = true,
        confirmsBusyClose: Bool? = nil
    ) {
        self.persistenceURL = persistenceURL
        self.confirmsBusyClose = confirmsBusyClose
            ?? !UserDefaults.standard.bool(forKey: Self.suppressBusyCloseKey)

        // Distinguish "no file yet" (fresh install -> seed with the initial workspace) from
        // "file present but unreadable" (corruption / schema drift). In the latter case we must
        // NOT silently fall back to the sample and let the next save overwrite the user's real
        // data: the bad file is quarantined to a timestamped backup first.
        var recoveredBackupURL: URL?
        switch Self.loadWorkspace(from: persistenceURL) {
        case .loaded(let restored):
            workspace = restored
        case .absent:
            workspace = initialWorkspace
        case .recovered(let backupURL):
            workspace = initialWorkspace
            recoveredBackupURL = backupURL
        }

        selectedSessionID = workspace.sessions.first?.id
        if requestNotifications {
            requestNotificationPermission()
        }
        if let recoveredBackupURL {
            lastErrorMessage = "Your saved workspace couldn't be read and was backed up to "
                + "\(recoveredBackupURL.lastPathComponent). Starting from a fresh workspace."
        }
        workspace.sessions.forEach { refreshMetadata(for: $0) }
        refreshProjectActions()
    }

    var canReopenClosedSession: Bool { !recentlyClosed.isEmpty }

    /// An in-memory store seeded with sample sessions, for SwiftUI previews. Never touches the
    /// real workspace file and never requests notification permission. Not `#if DEBUG`-gated so
    /// unguarded `#Preview` blocks compile in release builds too.
    static var preview: WorkspaceStore {
        WorkspaceStore(
            workspace: .sample,
            persistenceURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("AgenticTerminalPreviews", isDirectory: true)
                .appendingPathComponent("workspace.json"),
            requestNotifications: false,
            confirmsBusyClose: false
        )
    }

    var selectedSession: TerminalSession? {
        guard let selectedSessionID else { return workspace.sessions.first }
        return workspace.sessions.first { $0.id == selectedSessionID } ?? workspace.sessions.first
    }

    var activeSessions: [TerminalSession] {
        workspace.sessions.filter(\.isActive)
    }

    var waitingSessions: [TerminalSession] {
        workspace.sessions.filter(\.needsAttention)
    }

    var mostRecentUnreadSession: TerminalSession? {
        waitingSessions.max {
            ($0.lastActivityAt ?? .distantPast) < ($1.lastActivityAt ?? .distantPast)
        }
    }

    func clearAttentionAfterViewUpdate(for sessionID: TerminalSession.ID) {
        DispatchQueue.main.async { [weak self] in
            self?.clearAttention(for: sessionID)
        }
    }

    func addSession(profile: SessionProfile) {
        let session = TerminalSession(
            title: profile.rawValue,
            cwd: workspace.rootPath,
            profile: profile,
            status: profile == .custom ? .ready : .running
        )
        workspace.sessions.append(session)
        let runtime = makeRuntime(for: session)
        runtimes[session.id] = runtime
        if profile != .custom {
            runtime.startIfNeeded()
        }
        selectedSessionID = session.id
        layout = .focus
        persist()
        refreshMetadata(for: session)
    }

    func addIsolatedAgentSession(profile: SessionProfile) {
        guard profile.isAgent else {
            lastErrorMessage = "Isolated workspaces are available for agent profiles."
            return
        }

        Task {
            do {
                let worktree = try await GitWorkspaceInspector.createWorktree(
                    from: workspace.rootPath,
                    profile: profile
                )
                let session = TerminalSession(
                    title: "\(profile.rawValue) Isolated",
                    cwd: worktree,
                    profile: profile,
                    status: .running
                )
                workspace.sessions.append(session)
                let runtime = makeRuntime(for: session)
                runtimes[session.id] = runtime
                runtime.startIfNeeded()
                selectedSessionID = session.id
                layout = .focus
                lastErrorMessage = nil
                persist()
                refreshMetadata(for: session)
            } catch {
                lastErrorMessage = "Could not create isolated workspace: \(error.localizedDescription)"
            }
        }
    }

    func update(_ session: TerminalSession) {
        guard let index = workspace.sessions.firstIndex(where: { $0.id == session.id }) else { return }
        workspace.sessions[index] = session
        runtimes[session.id]?.update(session: session)
        persist()
    }

    func runtime(for session: TerminalSession) -> TerminalRuntime {
        if let runtime = runtimes[session.id] {
            runtime.update(session: session)
            return runtime
        }

        let runtime = makeRuntime(for: session)
        runtimes[session.id] = runtime
        return runtime
    }

    /// Entry point for every close affordance. Routes a busy session through a confirmation
    /// prompt (unless suppressed); idle sessions close immediately.
    @discardableResult
    func requestCloseSession(_ session: TerminalSession, bypassConfirmation: Bool = false) -> Bool {
        guard workspace.sessions.contains(where: { $0.id == session.id }) else { return false }
        if bypassConfirmation {
            closeSession(session)
            return true
        }
        if confirmsBusyClose && session.isActive {
            pendingCloseConfirmation = session
            return false
        } else {
            closeSession(session)
            return true
        }
    }

    func confirmPendingClose(suppressFuturePrompts: Bool = false) {
        if suppressFuturePrompts {
            confirmsBusyClose = false
            UserDefaults.standard.set(true, forKey: Self.suppressBusyCloseKey)
        }
        guard let session = pendingCloseConfirmation else { return }
        pendingCloseConfirmation = nil
        closeSession(session)
    }

    func cancelPendingClose() {
        pendingCloseConfirmation = nil
    }

    /// Re-adds the most recently closed session (cmux-style undo). If it was active when closed,
    /// the underlying process is relaunched in its original working directory.
    @discardableResult
    func reopenLastClosedSession() -> TerminalSession? {
        guard let session = recentlyClosed.popLast() else { return nil }

        guard !workspace.sessions.contains(where: { $0.id == session.id }) else {
            selectSession(session)
            layout = .focus
            return session
        }

        let shouldRestart = session.isActive
        var restored = session
        restored.status = .ready
        restored.unreadCount = 0
        restored.lastNotification = nil

        workspace.sessions.append(restored)
        runtimes[restored.id] = makeRuntime(for: restored)
        selectedSessionID = restored.id
        layout = .focus

        if shouldRestart {
            markRunning(restored)
        } else {
            persist()
        }
        return restored
    }

    /// Opens a new session that mirrors an existing one's profile, working directory, and command.
    func duplicateSession(_ session: TerminalSession) {
        let copy = TerminalSession(
            title: session.title,
            cwd: session.cwd,
            profile: session.profile,
            status: session.profile == .custom ? .ready : .running,
            customCommand: session.customCommand
        )
        workspace.sessions.append(copy)
        let runtime = makeRuntime(for: copy)
        runtimes[copy.id] = runtime
        if copy.profile != .custom {
            runtime.startIfNeeded()
        }
        selectedSessionID = copy.id
        layout = .focus
        persist()
    }

    func refreshProjectActions() {
        projectActions = Self.loadProjectActions(from: workspace.rootPath)
    }

    func runProjectAction(_ action: ProjectAction) {
        let name = action.trimmedName
        let command = action.trimmedCommand
        guard !name.isEmpty, !command.isEmpty else {
            lastErrorMessage = "Project action must have a name and command."
            return
        }

        let cwd = Self.resolveActionWorkingDirectory(action.workingDirectory, root: workspace.rootPath)
        let session = TerminalSession(
            title: name,
            cwd: cwd,
            profile: .custom,
            status: .running,
            customCommand: command
        )
        workspace.sessions.append(session)
        let runtime = makeRuntime(for: session)
        runtimes[session.id] = runtime
        runtime.startIfNeeded()
        selectedSessionID = session.id
        layout = .focus
        lastErrorMessage = nil
        persist()
        refreshMetadata(for: session)
    }

    func closeSession(_ session: TerminalSession) {
        let sessionID = session.id

        if pendingCloseConfirmation?.id == sessionID {
            pendingCloseConfirmation = nil
        }
        recordRecentlyClosed(session)

        // Detach the runtime and drop the session from the view model synchronously,
        // on the same run-loop turn as the tap, so the card disappears immediately.
        let runtime = runtimes.removeValue(forKey: sessionID)
        minimizedSessionIDs.remove(sessionID)
        workspace.sessions.removeAll { $0.id == sessionID }

        if selectedSessionID == sessionID {
            selectedSessionID = workspace.sessions.first?.id
        }

        if workspace.sessions.isEmpty {
            layout = .focus
        }
        sessionMetadata.removeValue(forKey: sessionID)
        sessionCosts.removeValue(forKey: sessionID)
        costTasks.removeValue(forKey: sessionID)?.cancel()
        inboxItems.removeAll { $0.sessionID == sessionID }

        // Persist synchronously like the other user actions so the closed-session state is durable
        // immediately, then kill the child process off the critical path.
        persist()
        Task.detached(priority: .utility) {
            await runtime?.terminate()
        }
    }

    /// Stops every child process and persists an empty workspace before macOS terminates the app.
    /// This path is intentionally synchronous because detached cleanup work may not run once the
    /// application process begins exiting.
    func closeAllSessionsForApplicationTermination() {
        runtimes.values.forEach { $0.terminate() }
        runtimes.removeAll()
        costTasks.values.forEach { $0.cancel() }
        costTasks.removeAll()

        workspace.sessions.removeAll()
        selectedSessionID = nil
        pendingCloseConfirmation = nil
        sessionToReview = nil
        minimizedSessionIDs.removeAll()
        sessionMetadata.removeAll()
        sessionCosts.removeAll()
        inboxItems.removeAll()
        layout = .focus
        persist()
    }

    private func recordRecentlyClosed(_ session: TerminalSession) {
        var snapshot = session
        snapshot.unreadCount = 0
        snapshot.lastNotification = nil
        recentlyClosed.removeAll { $0.id == session.id }
        recentlyClosed.append(snapshot)
        if recentlyClosed.count > Self.maxRecentlyClosed {
            recentlyClosed.removeFirst(recentlyClosed.count - Self.maxRecentlyClosed)
        }
    }

    func markSelectedSessionRunning() {
        guard let session = selectedSession else { return }
        markRunning(session)
    }

    func markRunning(_ session: TerminalSession) {
        if session.profile == .custom && session.embeddedCommand.isEmpty {
            lastErrorMessage = "Configure a custom command before starting this session."
            return
        }

        cappedSessionIDs.remove(session.id) // restarting re-arms this session's cost cap
        var launchedSession = session
        launchedSession.status = .running
        launchedSession.lastLaunchedAt = Date()
        update(launchedSession)
        runtime(for: session).startIfNeeded()
        selectedSessionID = session.id
        lastErrorMessage = nil
        clearAttention(for: session.id)
        persist()
        refreshMetadata(for: session)
    }

    func selectSession(_ session: TerminalSession) {
        selectedSessionID = session.id
        clearAttention(for: session.id)
        refreshMetadata(for: session)
    }

    /// Selects a session and enlarges it into the single-pane focus layout - the action behind
    /// the green "zoom" traffic-light and a double-click on a session card's title bar.
    func focusSession(_ session: TerminalSession) {
        selectSession(session)
        layout = .focus
    }

    /// Sessions currently collapsed to the bottom dock (not terminated - just hidden).
    var minimizedSessionIDs: Set<TerminalSession.ID> = []

    /// Active sessions shown in the grid, excluding the ones collapsed into the dock.
    var visibleActiveSessions: [TerminalSession] {
        activeSessions.filter { !minimizedSessionIDs.contains($0.id) }
    }

    /// Sessions currently sitting in the bottom dock, newest first.
    var minimizedSessions: [TerminalSession] {
        workspace.sessions.filter { minimizedSessionIDs.contains($0.id) }
    }

    /// Collapses a session to the dock (the yellow traffic-light). The process keeps running.
    func minimizeSession(_ session: TerminalSession) {
        minimizedSessionIDs.insert(session.id)
        if selectedSessionID == session.id {
            selectedSessionID = activeSessions.first { !minimizedSessionIDs.contains($0.id) }?.id
        }
        if layout == .focus {
            layout = .grid
        }
    }

    /// Restores a docked session back into the grid and selects it.
    func restoreSession(_ session: TerminalSession) {
        minimizedSessionIDs.remove(session.id)
        selectSession(session)
    }

    func jumpToNextWaitingSession() {
        guard let session = waitingSessions.first else { return }
        selectedSessionID = session.id
        layout = .focus
        clearAttention(for: session.id)
    }

    func jumpToMostRecentUnreadSession() {
        guard let session = mostRecentUnreadSession else { return }
        selectedSessionID = session.id
        layout = .focus
        clearAttention(for: session.id)
    }

    func markSessionUnread(_ session: TerminalSession, message: String? = nil) {
        guard let index = workspace.sessions.firstIndex(where: { $0.id == session.id }) else { return }
        let notification = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        workspace.sessions[index].unreadCount = max(workspace.sessions[index].unreadCount, 1)
        workspace.sessions[index].lastNotification = notification?.isEmpty == false
            ? notification
            : (workspace.sessions[index].lastNotification ?? "Marked for review.")
        workspace.sessions[index].lastActivityAt = Date()
        recordInboxItem(.needsInput, message: workspace.sessions[index].lastNotification ?? "Marked for review.", for: session.id)
        schedulePersist()
    }

    func markSessionHandled(_ session: TerminalSession) {
        clearAttention(for: session.id)
    }

    func sendInterrupt(to session: TerminalSession) {
        runtime(for: session).writeIfRunning("\u{3}")
    }

    /// Fleet "panic stop": sends Ctrl-C to every active session at once. Non-destructive (it's the
    /// same interrupt a user types), so it needs no confirmation - the kill-switch the roadmap calls
    /// for when several agents are running away at once.
    func interruptAllActiveSessions() {
        for session in activeSessions {
            sendInterrupt(to: session)
        }
    }

    var hasActiveSessions: Bool { !activeSessions.isEmpty }

    func clearAttention(for sessionID: TerminalSession.ID) {
        guard let index = workspace.sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        workspace.sessions[index].unreadCount = 0
        workspace.sessions[index].lastNotification = nil
        resolveInboxItems(for: sessionID)
        if [.needsInput, .blocked, .paused].contains(workspace.sessions[index].status) {
            workspace.sessions[index].status = runtimes[sessionID]?.isRunning == true ? .running : .ready
        }
        persist()
    }

    private func makeRuntime(for session: TerminalSession) -> TerminalRuntime {
        let runtime = TerminalRuntime(session: session)
        runtime.onRunningStateChange = { [weak self, sessionID = session.id] isRunning in
            Task { @MainActor in
                guard let self else { return }
                guard let index = self.workspace.sessions.firstIndex(where: { $0.id == sessionID }) else { return }
                self.workspace.sessions[index].status = isRunning ? .running : .exited
                if isRunning {
                    self.workspace.sessions[index].lastLaunchedAt = Date()
                }
                self.schedulePersist()
            }
        }
        runtime.onActivity = { [weak self, sessionID = session.id] event in
            Task { @MainActor in
                self?.handleRuntimeEvent(event, for: sessionID)
            }
        }
        return runtime
    }

    /// Feeds a structured hook supervision event (from `HookSupervisor`) into the same status
    /// pipeline the TTY classifier uses - so Claude Code sessions get ground-truth blocked/waiting
    /// signals instead of scraped guesses. The classifier remains the fallback for CLIs without hooks.
    func ingestSupervisionEvent(_ event: HookSupervisionEvent, for sessionID: TerminalSession.ID) {
        switch event {
        case .needsPermission(let message):
            handleRuntimeEvent(.blocked(message), for: sessionID)
        case .waitingForInput(let message):
            handleRuntimeEvent(.attention(message), for: sessionID)
        case .turnFinished:
            // Only surface a "finished" Inbox item if you weren't watching that pane.
            if selectedSessionID != sessionID {
                handleRuntimeEvent(.output, for: sessionID) // refresh activity/metadata timestamp
                recordInboxItem(.finished, message: "Finished its turn.", for: sessionID)
            }
        case .started, .ended, .toolStarted, .toolFinished, .promptSubmitted, .ignored:
            // These don't change pane status; HookSupervisor consumes them for titles/cost/timeline.
            break
        }
    }

    private func handleRuntimeEvent(_ event: TerminalRuntimeEvent, for sessionID: TerminalSession.ID) {
        guard let index = workspace.sessions.firstIndex(where: { $0.id == sessionID }) else { return }

        let now = Date()
        let previousActivity = workspace.sessions[index].lastActivityAt
        if previousActivity == nil || now.timeIntervalSince(previousActivity ?? now) > 1 {
            workspace.sessions[index].lastActivityAt = now
            refreshMetadata(for: workspace.sessions[index])
        }

        switch event {
        case .output:
            return
        case .attention(let message):
            workspace.sessions[index].status = .needsInput
            workspace.sessions[index].unreadCount += 1
            workspace.sessions[index].lastNotification = message
            recordInboxItem(.needsInput, message: message, for: sessionID)
            if selectedSessionID != sessionID {
                deliverNotification(title: workspace.sessions[index].title, body: message)
            }
        case .blocked(let message):
            workspace.sessions[index].status = .blocked
            workspace.sessions[index].unreadCount += 1
            workspace.sessions[index].lastNotification = message
            recordInboxItem(.blocked, message: message, for: sessionID)
            deliverNotification(title: workspace.sessions[index].title, body: message)
        }

        schedulePersist()
    }

    /// Per-session in-flight git/lsof inspection, so a burst of activity or selection changes
    /// cancels-and-replaces rather than spawning overlapping subprocess storms whose results race
    /// to write `sessionMetadata` out of order.
    @ObservationIgnored private var metadataTasks: [TerminalSession.ID: Task<Void, Never>] = [:]

    func refreshMetadata(for session: TerminalSession) {
        let id = session.id
        let cwd = session.cwd
        let processGroupID = runtimes[id]?.processGroupID

        metadataTasks[id]?.cancel()
        metadataTasks[id] = Task { [weak self] in
            let metadata = await GitWorkspaceInspector.inspect(cwd: cwd, processGroupID: processGroupID)
            guard !Task.isCancelled, let self else { return }
            self.sessionMetadata[id] = metadata
            self.metadataTasks[id] = nil
        }
    }

    // MARK: - Attention Inbox

    var unresolvedInboxItems: [InboxItem] { inboxItems.filter { !$0.isResolved } }

    func recordInboxItem(_ kind: InboxItem.Kind, message: String, for sessionID: TerminalSession.ID) {
        guard let session = workspace.sessions.first(where: { $0.id == sessionID }) else { return }
        inboxItems.append(InboxItem(sessionID: sessionID, sessionTitle: session.title, kind: kind, message: message))
        if inboxItems.count > Self.maxInboxItems {
            inboxItems.removeFirst(inboxItems.count - Self.maxInboxItems)
        }
    }

    /// Marks a session's pending Inbox items resolved (called when the user views that session).
    func resolveInboxItems(for sessionID: TerminalSession.ID) {
        for index in inboxItems.indices where inboxItems[index].sessionID == sessionID && !inboxItems[index].isResolved {
            inboxItems[index].isResolved = true
        }
    }

    func clearInbox() { inboxItems.removeAll() }

    // MARK: - Cost

    /// Total local spend across all sessions with a known cost.
    var fleetCostUSD: Double { sessionCosts.values.reduce(0) { $0 + $1.costUSD } }

    @ObservationIgnored private var costTasks: [TerminalSession.ID: Task<Void, Never>] = [:]

    /// Recomputes a session's cost from its transcript JSONL off the main actor (cancel-and-replace
    /// per session so frequent hook events don't pile up file reads). Called by HookSupervisor.
    func refreshCost(for sessionID: TerminalSession.ID, transcriptPath: String) {
        let url = URL(fileURLWithPath: transcriptPath)
        costTasks[sessionID]?.cancel()
        costTasks[sessionID] = Task { [weak self] in
            let summary: CostSummary? = await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return CostCalculator.summarize(transcript: data)
            }.value
            guard !Task.isCancelled, let self, let summary else { return }
            self.applyCostSummary(summary, for: sessionID)
            self.costTasks[sessionID] = nil
        }
    }

    /// Sessions paused by a cost cap (so the cap fires once, not on every subsequent cost update).
    @ObservationIgnored private var cappedSessionIDs: Set<TerminalSession.ID> = []
    @ObservationIgnored private var fleetCapTriggered = false

    /// Records a session's cost and enforces the spend caps. Separated from the file read so it can
    /// be unit-tested without a transcript on disk.
    func applyCostSummary(_ summary: CostSummary, for sessionID: TerminalSession.ID) {
        sessionCosts[sessionID] = summary
        evaluateCostCaps(triggeringSession: sessionID)
    }

    private func evaluateCostCaps(triggeringSession sessionID: TerminalSession.ID) {
        let perSessionCap = CostCapSettings.perSessionCapUSD
        let fleetCap = CostCapSettings.fleetCapUSD

        if perSessionCap > 0,
           !cappedSessionIDs.contains(sessionID),
           let cost = sessionCosts[sessionID]?.costUSD, cost >= perSessionCap,
           let session = workspace.sessions.first(where: { $0.id == sessionID }), session.isActive {
            pauseForCostCap(session, reason: "Paused at \(Self.formatUSD(cost)) - hit the \(Self.formatUSD(perSessionCap)) session cap.")
        }

        if fleetCap > 0, !fleetCapTriggered, fleetCostUSD >= fleetCap {
            fleetCapTriggered = true
            let total = fleetCostUSD
            for session in activeSessions where !cappedSessionIDs.contains(session.id) {
                pauseForCostCap(session, reason: "Fleet paused at \(Self.formatUSD(total)) - hit the \(Self.formatUSD(fleetCap)) cap.")
            }
        }
    }

    /// Interrupts the agent and marks the session paused. Ctrl-C is recoverable, so this halts the
    /// runaway turn without killing the process; the user resumes by selecting/restarting it.
    private func pauseForCostCap(_ session: TerminalSession, reason: String) {
        cappedSessionIDs.insert(session.id)
        sendInterrupt(to: session)
        guard let index = workspace.sessions.firstIndex(where: { $0.id == session.id }) else { return }
        workspace.sessions[index].status = .paused
        workspace.sessions[index].unreadCount += 1
        workspace.sessions[index].lastNotification = reason
        deliverNotification(title: workspace.sessions[index].title, body: reason)
        schedulePersist()
    }

    /// Re-arms all cost caps - call after the user raises a cap so paused agents can be watched again.
    func rearmCostCaps() {
        cappedSessionIDs.removeAll()
        fleetCapTriggered = false
    }

    private static func formatUSD(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    /// Sets a human title derived from the agent's first prompt, but only while the session still has
    /// its default profile name (never clobbers a name the user chose).
    func applyDerivedTitle(_ prompt: String, to sessionID: TerminalSession.ID) {
        guard let index = workspace.sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        let session = workspace.sessions[index]
        let isDefaultTitle = session.title == session.profile.rawValue
            || session.title == "\(session.profile.rawValue) Isolated"
        guard isDefaultTitle else { return }

        let firstLine = prompt.split(separator: "\n").first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !firstLine.isEmpty else { return }

        let title = firstLine.count > 40
            ? String(firstLine.prefix(40)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
            : firstLine
        workspace.sessions[index].title = title
        schedulePersist()
    }

    private func persist() {
        persistTask?.cancel()
        do {
            try Self.writeWorkspace(workspace, to: persistenceURL)
        } catch {
            lastErrorMessage = "Could not save workspace: \(error.localizedDescription)"
        }
    }

    @ObservationIgnored private var persistTask: Task<Void, Never>?

    /// Debounced, off-MainActor persistence for high-frequency callers (runtime activity/status
    /// events). Coalesces a burst into a single write of the latest snapshot, so a chatty agent
    /// never stalls the UI with synchronous JSON encoding + disk writes on the main actor. User
    /// actions that may be read back immediately still call `persist()` synchronously.
    private func schedulePersist() {
        let snapshot = workspace
        let url = persistenceURL
        persistTask?.cancel()
        persistTask = Task.detached(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            do {
                try WorkspaceStore.writeWorkspace(snapshot, to: url)
            } catch {
                await MainActor.run {
                    self?.lastErrorMessage = "Could not save workspace: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Nonisolated so it can run from a background task without hopping back to the main actor.
    /// `Workspace` is a Codable value type, so the caller passes an immutable snapshot.
    nonisolated static func writeWorkspace(_ workspace: Workspace, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(workspace)
        try data.write(to: url, options: .atomic)
    }

    nonisolated static func loadProjectActions(from root: URL) -> [ProjectAction] {
        let url = root.appendingPathComponent("agenticterminal.json")
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(ProjectActionConfig.self, from: data) else {
            return []
        }
        var seen: Set<String> = []
        return config.actions.compactMap { action in
            let name = action.trimmedName
            let command = action.trimmedCommand
            guard !name.isEmpty, !command.isEmpty, !seen.contains(name) else { return nil }
            seen.insert(name)
            return ProjectAction(name: name, command: command, workingDirectory: action.workingDirectory)
        }
    }

    nonisolated static func resolveActionWorkingDirectory(_ value: String?, root: URL) -> URL {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return root
        }
        let url = URL(fileURLWithPath: value, relativeTo: root).standardizedFileURL
        return url.path.hasPrefix("/") ? url : root.appendingPathComponent(value).standardizedFileURL
    }

    /// The result of attempting to restore the persisted workspace, separating "nothing saved yet"
    /// from "saved data is unreadable" so the caller never destroys recoverable user data.
    enum WorkspaceLoadOutcome {
        case loaded(Workspace)
        case absent
        case recovered(backupURL: URL)
    }

    private static func loadWorkspace(from url: URL) -> WorkspaceLoadOutcome {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return .absent
        }

        if let workspace = try? JSONDecoder().decode(Workspace.self, from: data) {
            return .loaded(workspace)
        }

        // The file exists but won't decode (corruption, partial write, or a schema-incompatible
        // change). Quarantine it to a timestamped sibling so the next save can't overwrite it, and
        // tell the caller a fresh start was forced.
        let backupURL = url.deletingPathExtension()
            .appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970)).json")
        do {
            try FileManager.default.moveItem(at: url, to: backupURL)
            return .recovered(backupURL: backupURL)
        } catch {
            // Could not move it aside; treat as absent rather than risk overwriting in place.
            return .absent
        }
    }

    private static func makePersistenceURL() -> URL {
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return baseURL
            .appendingPathComponent("AgenticTerminal", isDirectory: true)
            .appendingPathComponent("workspace.json")
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func deliverNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
