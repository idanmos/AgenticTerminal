import Foundation

extension RemoteProfile {
    init(_ profile: SessionProfile) {
        self = RemoteProfile(rawValue: profile.rawValue) ?? .terminal
    }

    var sessionProfile: SessionProfile? {
        SessionProfile(rawValue: rawValue)
    }
}

extension RemoteSessionStatus {
    init(_ status: SessionStatus) {
        self = RemoteSessionStatus(rawValue: status.rawValue) ?? .ready
    }
}

extension RemoteSessionSnapshot {
    init(_ session: TerminalSession) {
        self.init(
            id: session.id,
            title: session.title,
            cwdPath: session.cwd.path,
            profile: RemoteProfile(session.profile),
            status: RemoteSessionStatus(session.status),
            unreadCount: session.unreadCount,
            lastNotification: session.lastNotification,
            isActive: session.isActive
        )
    }
}

extension RemoteWorkspaceSnapshot {
    @MainActor
    init(store: WorkspaceStore) {
        self.init(
            name: store.workspace.name.controlTowerDisplayName,
            rootPath: store.workspace.rootPath.path,
            sessions: store.workspace.sessions.map(RemoteSessionSnapshot.init),
            selectedSessionID: store.selectedSessionID,
            canReopenClosedSession: store.canReopenClosedSession
        )
    }
}

private extension String {
    var controlTowerDisplayName: String {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Control Tower" }
        if trimmed.localizedCaseInsensitiveContains("Agentic Terminal") ||
            trimmed.localizedCaseInsensitiveContains("AgenticTerminal") {
            return "Control Tower"
        }
        return trimmed
    }
}
