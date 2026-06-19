import AppKit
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
    private(set) var isCodexInstalled = false
    /// Claude install/uninstall errors (shown under the Claude section).
    private(set) var lastError: String?
    /// Codex install/uninstall errors, kept separate so a Codex failure doesn't surface under Claude.
    private(set) var codexLastError: String?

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

        // Remove the published listener-URL file on quit so stdin bridges fail open and no stale
        // URL+token lingers. willTerminate runs synchronously on the main thread, so do the cleanup
        // inline - a Task wouldn't run before the process exits.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }

        let listener = HookEventListener(onEvent: { [weak self] cli, body in
            Task { @MainActor in self?.handle(cli: cli, body: body) }
        })
        self.listener = listener
        listener.start { [weak self] url in
            Task { @MainActor in
                self?.listenerURL = url
                // Publish the (per-launch) URL for stdin-based bridges; rotates each launch, so the
                // installed config stays valid and the bridge fails open when we're not running.
                AgenticHookBridge.writeListenerURL(url)
            }
        }
    }

    func stop() {
        listener?.stop()
        listener = nil
        listenerURL = nil
        AgenticHookBridge.writeListenerURL(nil)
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

    /// Opt-in: writes the bridge script and registers it in Codex's `~/.codex/hooks.json` so Codex
    /// routes lifecycle events (incl. its explicit `PermissionRequest` approval gate) to us.
    func installCodexHooks() {
        guard listenerURL != nil else {
            codexLastError = "The hook listener isn't ready yet. Try again in a moment."
            return
        }
        do {
            try AgenticHookBridge.installScript()
            let command = AgenticHookBridge.hookCommand(for: CodexHookAdapter().wireID)
            try CodexHooksInstaller(command: command).install()
            isCodexInstalled = true
            codexLastError = nil
        } catch {
            codexLastError = error.localizedDescription
        }
    }

    func uninstallCodexHooks() {
        do {
            try CodexHooksInstaller(command: "").uninstall()
            isCodexInstalled = false
            codexLastError = nil
        } catch {
            codexLastError = error.localizedDescription
        }
    }

    // MARK: - Routing

    private func handle(cli: String?, body: Data) {
        let adapter = CLIHookAdapterRegistry.adapter(for: cli)
        guard let event = adapter.decode(body) else { return }
        guard let paneID = resolvePane(for: event, profile: adapter.profile) else { return }
        let signal = adapter.interpret(event)
        store?.ingestSupervisionEvent(signal, for: paneID)

        // Derive a human session title from the first prompt.
        if case .promptSubmitted(let prompt) = signal {
            store?.applyDerivedTitle(prompt, to: paneID)
        }

        // Recompute local cost from the agent's transcript on any event that carries its path.
        // Only Claude's transcript format is understood today; other CLIs' transcripts would
        // misparse, so we skip them until a per-CLI cost parser exists.
        if adapter.profile == .claudeCode, let transcriptPath = event.transcriptPath {
            store?.refreshCost(for: paneID, transcriptPath: transcriptPath)
        }
    }

    private func resolvePane(for event: HookEvent, profile: SessionProfile) -> TerminalSession.ID? {
        if let sessionID = event.sessionID, let known = sessionIDToPane[sessionID] {
            return known
        }
        guard let cwd = event.cwd, let store else { return nil }
        guard let match = store.workspace.sessions.first(where: {
            $0.profile == profile && $0.cwd.path == cwd
        }) else {
            return nil
        }
        if let sessionID = event.sessionID {
            sessionIDToPane[sessionID] = match.id
        }
        return match.id
    }

    private func refreshInstalledState() {
        isInstalled = fileContains(ClaudeHooksInstaller.defaultSettingsURL, marker: ClaudeHooksInstaller.urlMarker)
        isCodexInstalled = fileContains(CodexHooksInstaller.defaultSettingsURL, marker: CodexHooksInstaller.commandMarker)
    }

    private func fileContains(_ url: URL, marker: String) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let contents = String(data: data, encoding: .utf8) else { return false }
        return contents.contains(marker)
    }
}
