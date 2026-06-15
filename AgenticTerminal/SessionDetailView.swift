import SwiftUI

struct SessionDetailView: View {
    @Environment(WorkspaceStore.self) private var store
    @State private var draft: TerminalSession

    init(session: TerminalSession) {
        _draft = State(initialValue: session)
    }

    var body: some View {
        Form {
            Section("Session") {
                TextField("Title", text: $draft.title)
                Picker("Profile", selection: $draft.profile) {
                    ForEach(SessionProfile.allCases) { profile in
                        Label(profile.rawValue, systemImage: profile.systemImage)
                            .tag(profile)
                    }
                }
                Picker("Status", selection: $draft.status) {
                    ForEach(SessionStatus.allCases) { status in
                        Label(status.rawValue, systemImage: status.systemImage)
                            .tag(status)
                    }
                }
            }

            Section("Working Directory") {
                TextField("Path", text: Binding(
                    get: { draft.cwd.path },
                    set: { draft.cwd = URL(fileURLWithPath: $0) }
                ))
                .font(.system(.body, design: .monospaced))
            }

            Section("Command") {
                if draft.profile == .custom {
                    TextField("Command", text: $draft.customCommand)
                        .font(.system(.body, design: .monospaced))
                }

                LabeledContent("Launches") {
                    Text(draft.launchCommand)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                }
            }

            Section {
                HStack {
                    Button("Save") {
                        store.update(draft)
                    }
                    .keyboardShortcut("s", modifiers: [.command])

                    Button("Save and Focus Terminal") {
                        store.update(draft)
                        store.markRunning(draft)
                    }
                    .buttonStyle(.borderedProminent)

                    if let lastLaunchedAt = draft.lastLaunchedAt {
                        Text("Last launched \(lastLaunchedAt.formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .id(draft.id)
        .onChange(of: store.selectedSessionID) { _, _ in
            if let selectedSession = store.selectedSession {
                draft = selectedSession
            }
        }
    }
}

#Preview {
    SessionDetailView(session: .preview)
        .environment(WorkspaceStore.preview)
        .frame(width: 520, height: 640)
}
