import SwiftUI

struct TerminalWorkspaceView: View {
    @Environment(WorkspaceStore.self) private var store
    let session: TerminalSession

    var body: some View {
        VStack(spacing: 0) {
            TerminalPaneHeader(session: session)
            if session.isActive {
                RuntimeBackedTerminalView(session: session, autoStart: true)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(session.needsAttention ? Color.orange.opacity(0.6) : Color.blue.opacity(0.28), lineWidth: 1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            } else {
                if session.profile == .custom {
                    CustomCommandPanel(session: session)
                        .id(session.id) // fresh @State per session, so switching custom sessions
                                        // doesn't show the previous session's command
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                } else {
                    StoppedSessionPanel(session: session)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                }
            }
        }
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

private struct TerminalPaneHeader: View {
    @Environment(WorkspaceStore.self) private var store
    let session: TerminalSession

    var body: some View {
        HStack(spacing: 12) {
            TrafficLightControls(session: session, zoomedOut: true)

            HStack(spacing: 7) {
                Image(systemName: session.profile.systemImage)
                    .foregroundStyle(.blue)
                Text(session.title)
                    .font(.headline)
            }

            Text(session.cwd.path)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(session.status.rawValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

        }
        .padding(12)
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
