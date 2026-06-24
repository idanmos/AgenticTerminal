import SwiftUI

struct SidebarView: View {
    @Environment(WorkspaceStore.self) private var store
    @Binding var destination: AppDestination
    let openCommandPalette: () -> Void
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
        VStack(spacing: 0) {
            brand

            List {
                Section {
                    destinationButton(.control, title: "Control", systemImage: "square.grid.2x2")
                    destinationButton(.terminal, title: "Terminal", systemImage: "terminal")
                    destinationButton(
                        .inbox,
                        title: "Inbox",
                        systemImage: store.unresolvedInboxItems.isEmpty ? "tray" : "tray.full.fill",
                        badge: store.unresolvedInboxItems.count
                    )
                }

                Section("Sessions") {
                    if filteredSessions.isEmpty {
                        Text(searchText.isEmpty ? "No sessions yet." : "No matching sessions.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filteredSessions) { session in
                        Button {
                            store.selectSession(session)
                            destination = .terminal
                        } label: {
                            SessionRow(session: session)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            sessionMenu(session)
                        }
                    }
                }

                if !store.projectActions.isEmpty {
                    Section("Project actions") {
                        ForEach(store.projectActions) { action in
                            Button {
                                store.runProjectAction(action)
                                destination = .terminal
                            } label: {
                                Label(action.name, systemImage: "play.square")
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .help(action.command)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ControlTowerTheme.sidebar)

            Button(action: openCommandPalette) {
                Label("New session", systemImage: "plus")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(ControlTowerTheme.accent)
            .controlSize(.large)
            .padding(14)
        }
        .background(ControlTowerTheme.sidebar)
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

    private var brand: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                Image(systemName: "command.square.fill")
                    .font(.title2)
                    .foregroundStyle(ControlTowerTheme.accent)
                Text("Control Tower")
                    .font(.title3.bold())
            }
            HStack(spacing: 6) {
                Circle()
                    .fill(.green)
                    .frame(width: 7, height: 7)
                Text(store.workspace.name)
                    .font(.caption)
                    .foregroundStyle(ControlTowerTheme.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 15)
        .padding(.bottom, 8)
    }

    private func destinationButton(
        _ item: AppDestination,
        title: String,
        systemImage: String,
        badge: Int = 0
    ) -> some View {
        Button {
            destination = item
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .frame(width: 18)
                Text(title)
                    .fontWeight(destination == item ? .semibold : .regular)
                Spacer()
                if badge > 0 {
                    Text("\(badge)")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.orange, in: Capsule())
                }
            }
            .foregroundStyle(destination == item ? .primary : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                destination == item ? ControlTowerTheme.accent.opacity(0.16) : .clear,
                in: RoundedRectangle(cornerRadius: 9)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func sessionMenu(_ session: TerminalSession) -> some View {
        Button("Focus") {
            store.focusSession(session)
            destination = .terminal
        }
        Button("Rename…") {
            draftName = session.title
            sessionToRename = session
        }
        Button("Start") { store.markRunning(session) }
        Button("Review Changes…") { store.sessionToReview = session }
        Button("Mark Unread") { store.markSessionUnread(session) }
        Button("Mark Handled") { store.markSessionHandled(session) }
            .disabled(!session.needsAttention)
        Button("Duplicate") { store.duplicateSession(session) }
        Button("Send Interrupt") { store.sendInterrupt(to: session) }
            .disabled(!session.isActive)
        Divider()
        PathActionButtons(session: session)
        Divider()
        Button("Close", role: .destructive) { store.requestCloseSession(session) }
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
    SidebarView(destination: .constant(.control), openCommandPalette: {})
        .environment(WorkspaceStore.preview)
        .frame(width: 320, height: 640)
}
