import SwiftUI

struct CommandPaletteView: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filteredProfiles: [SessionProfile] {
        guard !query.isEmpty else { return SessionProfile.allCases }
        return SessionProfile.allCases.filter { $0.rawValue.localizedCaseInsensitiveContains(query) }
    }

    private var filteredSessions: [TerminalSession] {
        guard !query.isEmpty else { return store.workspace.sessions }
        return store.workspace.sessions.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.cwd.path.localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredProjectActions: [ProjectAction] {
        guard !query.isEmpty else { return store.projectActions }
        return store.projectActions.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
            $0.command.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command")
                    .foregroundStyle(.secondary)
                TextField("Launch agent, focus session, or jump to attention", text: $query)
                    .textFieldStyle(.plain)
            }
            .font(.title3)
            .padding(14)

            Divider()

            List {
                if !store.waitingSessions.isEmpty {
                    Section("Needs Attention") {
                        ForEach(store.waitingSessions) { session in
                            paletteRow(
                                title: session.title,
                                subtitle: session.lastNotification ?? session.status.rawValue,
                                icon: "bell.badge"
                            ) {
                                store.selectSession(session)
                                store.layout = .focus
                                dismiss()
                            }
                        }
                    }
                }

                if !filteredProjectActions.isEmpty {
                    Section("Project Actions") {
                        ForEach(filteredProjectActions) { action in
                            paletteRow(
                                title: action.name,
                                subtitle: action.command,
                                icon: "play.square"
                            ) {
                                store.runProjectAction(action)
                                dismiss()
                            }
                        }
                    }
                }

                Section("Launch") {
                    ForEach(filteredProfiles) { profile in
                        paletteRow(
                            title: profile.rawValue,
                            subtitle: profile.isAgent ? "Agent profile" : "Terminal profile",
                            icon: profile.systemImage
                        ) {
                            store.addSession(profile: profile)
                            dismiss()
                        }
                    }

                    ForEach(filteredProfiles.filter(\.isAgent)) { profile in
                        paletteRow(
                            title: "\(profile.rawValue) in Isolated Workspace",
                            subtitle: "Create a branch + Git worktree, then launch",
                            icon: "square.stack.3d.up"
                        ) {
                            store.addIsolatedAgentSession(profile: profile)
                            dismiss()
                        }
                    }
                }

                Section("Focus") {
                    ForEach(filteredSessions) { session in
                        paletteRow(title: session.title, subtitle: session.cwd.path, icon: session.profile.systemImage) {
                            store.selectSession(session)
                            store.layout = .focus
                            dismiss()
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
        .frame(width: 620, height: 520)
    }

    private func paletteRow(
        title: String,
        subtitle: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .frame(width: 22)
                    .foregroundStyle(.blue)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    CommandPaletteView()
        .environment(WorkspaceStore.preview)
}
