import SwiftUI

struct SidebarView: View {
    @Environment(WorkspaceStore.self) private var store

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
                ForEach(store.workspace.sessions) { session in
                    SessionRow(session: session)
                        .tag(session.id)
                        .contextMenu {
                            Button("Focus") {
                                store.selectSession(session)
                                store.layout = .focus
                            }

                            Button("Start") {
                                store.markRunning(session)
                            }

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

            Section("Agents") {
                ForEach(SessionProfile.allCases.filter(\.isAgent)) { profile in
                    Menu {
                        Button {
                            store.addSession(profile: profile)
                        } label: {
                            Label("Launch in Current Workspace", systemImage: profile.systemImage)
                        }

                        Button {
                            store.addIsolatedAgentSession(profile: profile)
                        } label: {
                            Label("Launch in Isolated Git Worktree", systemImage: "square.stack.3d.up")
                        }
                        .help("Creates a new branch and Git worktree, then starts \(profile.rawValue) there.")
                    } label: {
                        Label(profile.rawValue, systemImage: profile.systemImage)
                    }
                    .menuStyle(.borderlessButton)
                }
            }
        }
        .toolbar {
            Button {
                store.jumpToNextWaitingSession()
            } label: {
                Label("Jump to Waiting Session", systemImage: "bell.and.waves.left.and.right")
            }
            .disabled(store.waitingSessions.isEmpty)
        }
    }

    private func launcherButton(_ profile: SessionProfile) -> some View {
        Button {
            store.addSession(profile: profile)
        } label: {
            Label(profile.rawValue, systemImage: profile.systemImage)
        }
        .buttonStyle(.plain)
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
