import SwiftUI

struct TerminalWorkspaceView: View {
    @Environment(WorkspaceStore.self) private var store
    let session: TerminalSession

    var body: some View {
        Group {
            if session.isActive {
                RuntimeBackedTerminalView(session: session, autoStart: true)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(
                                session.needsAttention ? Color.orange.opacity(0.62) : ControlTowerTheme.border,
                                lineWidth: 1
                            )
                    }
                    .padding(10)
            } else if session.profile == .custom {
                CustomCommandPanel(session: session)
                    .id(session.id)
                    .padding(10)
            } else {
                StoppedSessionPanel(session: session)
                    .padding(10)
            }
        }
        .background(ControlTowerTheme.background)
    }
}

struct RuntimeBackedTerminalView: View {
    @Environment(WorkspaceStore.self) private var store
    @State private var runtime: TerminalRuntime?
    let session: TerminalSession
    var autoStart: Bool

    var body: some View {
        Group {
            if let runtime {
                EmbeddedTerminalView(runtime: runtime, autoStart: autoStart)
            } else {
                Rectangle()
                    .fill(Color.black.opacity(0.78))
                    .overlay {
                        ProgressView()
                            .controlSize(.small)
                    }
                    .task(id: session.id) {
                        runtime = store.runtime(for: session)
                    }
            }
        }
        .onChange(of: session) { _, newSession in
            if runtime?.id == newSession.id {
                runtime?.update(session: newSession)
            } else {
                runtime = store.runtime(for: newSession)
            }
        }
    }
}

private struct StoppedSessionPanel: View {
    @Environment(WorkspaceStore.self) private var store
    let session: TerminalSession

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: session.profile.systemImage)
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(session.status == .exited ? "Session Exited" : "Not Running")
                .font(.title3.bold())
            Text(session.launchCommand)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            Button("Start Session") {
                store.markRunning(session)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct CustomCommandPanel: View {
    @Environment(WorkspaceStore.self) private var store
    @State private var command: String
    let session: TerminalSession

    init(session: TerminalSession) {
        self.session = session
        _command = State(initialValue: session.customCommand)
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: session.profile.systemImage)
                .font(.system(size: 30))
                .foregroundStyle(.secondary)

            Text("Configure Custom Command")
                .font(.title3.bold())

            TextField("Command to run", text: $command)
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 520)

            if let message = store.lastErrorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Save") {
                    store.update(updatedSession)
                }

                Button("Save and Start") {
                    let session = updatedSession
                    store.update(session)
                    store.markRunning(session)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    private var updatedSession: TerminalSession {
        var updated = session
        updated.customCommand = command
        return updated
    }
}

#Preview {
    TerminalWorkspaceView(session: .preview)
        .environment(WorkspaceStore.preview)
        .frame(width: 760, height: 480)
}
