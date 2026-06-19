import Foundation
import Observation

/// Owns the loopback hook listener and routes structured agent events to the right terminal pane.
///
/// Correlation: every hook event carries the agent's own `session_id` and `cwd`. We learn the
/// `session_id -> pane` mapping the first time we see an event whose `cwd` matches a Claude Code
/// session (worktree-per-agent makes this unambiguous), then reuse it for that session's later
/// events. The settings.json install is opt-in (surfaced in Settings), so launching the app never
/// mutates the user's Claude configuration on its own.
@MainActor
@Observable
final class HookSupervisor {
    static let shared = HookSupervisor()

    private(set) var listenerURL: String?
    private(set) var isInstalled = false
    private(set) var lastError: String?

    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private var listener: HookEventListener?
    @ObservationIgnored private var sessionIDToPane: [String: TerminalSession.ID] = [:]

    private init() {}

    /// Starts the loopback listener (idempotent) and refreshes whether our hooks are already
    /// installed in the user's settings.json.
    func start(store: WorkspaceStore) {
        self.store = store
        refreshInstalledState()

        guard listener == nil else { return }
        let listener = HookEventListener(onEvent: { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        })
        self.listener = listener
        listener.start { [weak self] url in
            Task { @MainActor in self?.listenerURL = url }
        }
    }

    func stop() {
        listener?.stop()
        listener = nil
        listenerURL = nil
    }

    /// Opt-in: merges our HTTP hook into the user's Claude Code settings.json (with a backup).
    func installHooks() {
        guard let listenerURL else {
            lastError = "The hook listener isn't ready yet. Try again in a moment."
            return
        }
        do {
            try ClaudeHooksInstaller(listenerURL: listenerURL).install()
            isInstalled = true
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Re-arms cost caps after the user changes a cap value, so paused agents are watched again.
    func rearmCostCaps() {
        store?.rearmCostCaps()
    }

    func uninstallHooks() {
        do {
            try ClaudeHooksInstaller(listenerURL: listenerURL ?? "").uninstall()
            isInstalled = false
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Routing

    private func handle(_ event: HookEvent) {
        guard let paneID = resolvePane(for: event) else { return }
        let signal = HookEventInterpreter.interpret(event)
        store?.ingestSupervisionEvent(signal, for: paneID)

        // Derive a human session title from the first prompt.
        if case .promptSubmitted(let prompt) = signal {
            store?.applyDerivedTitle(prompt, to: paneID)
        }

        // Recompute local cost from the agent's transcript on any event that carries its path.
        if let transcriptPath = event.transcriptPath {
            store?.refreshCost(for: paneID, transcriptPath: transcriptPath)
        }
    }

    private func resolvePane(for event: HookEvent) -> TerminalSession.ID? {
        if let sessionID = event.sessionID, let known = sessionIDToPane[sessionID] {
            return known
        }
        guard let cwd = event.cwd, let store else { return nil }
        guard let match = store.workspace.sessions.first(where: {
            $0.profile == .claudeCode && $0.cwd.path == cwd
        }) else {
            return nil
        }
        if let sessionID = event.sessionID {
            sessionIDToPane[sessionID] = match.id
        }
        return match.id
    }

    private func refreshInstalledState() {
        let url = ClaudeHooksInstaller.defaultSettingsURL
        if let data = try? Data(contentsOf: url), let contents = String(data: data, encoding: .utf8) {
            isInstalled = contents.contains(ClaudeHooksInstaller.urlMarker)
        } else {
            isInstalled = false
        }
    }
}
