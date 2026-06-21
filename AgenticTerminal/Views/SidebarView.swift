import SwiftUI

struct SidebarView: View {
    @Environment(WorkspaceStore.self) private var store
    @State private var sessionToRename: TerminalSession?
    @State private var draftName = ""
    @State private var searchText = ""

    /// Sessions filtered by the sidebar search field (title, agent type, working-directory name, or
    /// the latest prompt) - the at-a-glance triage that matters once you're running many agents.
    private var filteredSessions: [TerminalSession] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return store.workspace.sessions }
        return store.workspace.sessions.filter { session in
            session.title.lowercased().contains(query)
                || session.profile.rawValue.lowercased().contains(query)
                || session.cwd.lastPathComponent.lowercased().contains(query)
                || (session.lastNotification?.lowercased().contains(query) ?? false)
        }
    }

    var body: some View {
        @Bindable var store = store
        return List(selection: $store.selectedSessionID) {
            Section("Workspace") {
                Label(store.workspace.name, systemImage: "folder")
                    .font(.headline)
                Text(store.workspace.rootPath.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Section("Sessions") {
                if filteredSessions.isEmpty {
                    Text(searchText.isEmpty ? "No sessions yet." : "No sessions match \u{201C}\(searchText)\u{201D}.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(filteredSessions) { session in
                    SessionRow(session: session)
                        .tag(session.id)
                        .contextMenu {
                            Button("Focus") {
                                store.selectSession(session)
                                store.layout = .focus
                            }

                            Button("Rename…") {
                                draftName = session.title
                                sessionToRename = session
                            }

                            Button("Start") {
                                store.markRunning(session)
                            }

                            Button("Review Changes…") {
                                store.sessionToReview = session
                            }

                            Button("Mark Unread") {
                                store.markSessionUnread(session)
                            }

                            Button("Mark Handled") {
                                store.markSessionHandled(session)
                            }
                            .disabled(!session.needsAttention)

                            Button("Duplicate") {
                                store.duplicateSession(session)
                            }

                            Button("Send Interrupt") {
                                store.sendInterrupt(to: session)
                            }
                            .disabled(!session.isActive)

                            Divider()

                            PathActionButtons(session: session)

                            Divider()

                            Button("Close", role: .destructive) {
                                store.requestCloseSession(session)
                            }
                        }
                }
            }

            if !store.waitingSessions.isEmpty {
                Section("Needs Attention") {
                    ForEach(store.waitingSessions) { session in
                        Button {
                            store.selectSession(session)
                            store.layout = .focus
                        } label: {
                            Label(session.title, systemImage: "bell.badge")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section("Launchers") {
                ForEach([SessionProfile.terminal, .custom]) { profile in
                    launcherButton(profile)
                }
            }

            if !store.projectActions.isEmpty {
                Section("Project Actions") {
                    ForEach(store.projectActions) { action in
                        Button {
                            store.runProjectAction(action)
                        } label: {
                            Label(action.name, systemImage: "play.square")
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help(action.command)
                    }
                }
            }

            Section("Agents") {
                ForEach(SessionProfile.allCases.filter(\.isAgent)) { profile in
                    AgentLauncherRow(profile: profile)
                }
            }
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Filter sessions")
        .toolbar {
            Button {
                store.jumpToNextWaitingSession()
            } label: {
                Label("Jump to Waiting Session", systemImage: "bell.and.waves.left.and.right")
            }
            .disabled(store.waitingSessions.isEmpty)
        }
        .alert(
            "Rename Session",
            isPresented: Binding(
                get: { sessionToRename != nil },
                set: { presented in if !presented { sessionToRename = nil } }
            ),
            presenting: sessionToRename
        ) { session in
            TextField("Name", text: $draftName)
            Button("Save") {
                let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    var updated = session
                    updated.title = trimmed
                    store.update(updated)
                }
                sessionToRename = nil
            }
            Button("Cancel", role: .cancel) { sessionToRename = nil }
        }
    }

    private func launcherButton(_ profile: SessionProfile) -> some View {
        Button {
            store.addSession(profile: profile)
        } label: {
            SidebarLauncherLabel(profile: profile)
        }
        .buttonStyle(.plain)
    }
}

private struct AgentLauncherRow: View {
    @Environment(WorkspaceStore.self) private var store
    let profile: SessionProfile

    var body: some View {
        HStack(spacing: 8) {
            Button {
                store.addSession(profile: profile)
            } label: {
                SidebarLauncherLabel(profile: profile)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help("Launch \(profile.rawValue) in the current workspace")

            Button {
                store.addSession(profile: profile)
            } label: {
                Image(systemName: "plus.rectangle.on.folder")
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .foregroundStyle(.secondary)
            .help("Launch \(profile.rawValue) in the current workspace")

            Button {
                store.addIsolatedAgentSession(profile: profile)
            } label: {
                Image(systemName: "square.stack.3d.up")
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .foregroundStyle(.secondary)
            .help("Create a new branch and Git worktree, then start \(profile.rawValue) there")
        }
    }
}

private struct SidebarLauncherLabel: View {
    let profile: SessionProfile

    var body: some View {
        Label {
            Text(profile.rawValue)
                .foregroundStyle(.primary)
        } icon: {
            Image(systemName: profile.systemImage)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SessionRow: View {
    @Environment(WorkspaceStore.self) private var store
    let session: TerminalSession

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: session.profile.systemImage)
                .frame(width: 18)
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .lineLimit(1)
                Text(session.lastNotification ?? session.profile.rawValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if let summary = store.sessionMetadata[session.id]?.summary {
                    Label(summary, systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                if let cost = store.sessionCosts[session.id], cost.costUSD > 0 {
                    Label(cost.costUSD.formatted(.currency(code: "USD").precision(.fractionLength(2))),
                          systemImage: "dollarsign.circle")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            if session.unreadCount > 0 {
                Text("\(session.unreadCount)")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.orange, in: Capsule())
            } else {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                    .help(session.status.rawValue)
            }
        }
    }

    private var statusColor: Color {
        switch session.status {
        case .ready:
            return .secondary
        case .running:
            return .green
        case .needsInput:
            return .orange
        case .blocked:
            return .yellow
        case .paused:
            return .purple
        case .failed:
            return .red
        case .exited:
            return .secondary
        }
    }
}

private struct PathActionButtons: View {
    let session: TerminalSession

    private var mentionedPath: URL? {
        LocalPathResolver.firstExistingPath(in: session.lastNotification, relativeTo: session.cwd)
    }

    var body: some View {
        Button("Reveal Working Directory in Finder") {
            LocalPathResolver.revealInFinder(session.cwd)
        }

        Button("Copy Working Directory Path") {
            LocalPathResolver.copyPath(session.cwd)
        }

        if let mentionedPath {
            Button("Reveal Mentioned Path in Finder") {
                LocalPathResolver.revealInFinder(mentionedPath)
            }

            Button("Copy Mentioned Path") {
                LocalPathResolver.copyPath(mentionedPath)
            }
        }
    }
}

#Preview {
    SidebarView()
        .environment(WorkspaceStore.preview)
        .frame(width: 320, height: 640)
}
