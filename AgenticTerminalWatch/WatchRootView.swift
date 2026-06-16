import SwiftUI

struct WatchRootView: View {
    @EnvironmentObject private var client: WatchConnectivityClient

    var body: some View {
        NavigationStack {
            Group {
                if let workspace = client.workspace {
                    WatchSessionList(workspace: workspace)
                } else {
                    ContentUnavailableView(
                        "Open on iPhone",
                        systemImage: "iphone.gen3",
                        description: Text("Launch Agentic Remote on your iPhone and connect to your Mac.")
                    )
                }
            }
            .navigationTitle("Agentic")
        }
    }
}

private struct WatchSessionList: View {
    @EnvironmentObject private var client: WatchConnectivityClient
    let workspace: RemoteWorkspaceSnapshot

    var body: some View {
        List {
            Section {
                ForEach(RemoteProfile.allCases.filter { $0 != .custom && $0 != .terminal }) { profile in
                    Button {
                        client.send(.launch(profile: profile))
                    } label: {
                        Label("Launch \(profile.rawValue)", systemImage: profile.systemImage)
                    }
                }
            } header: {
                Text("Launch")
            }

            Section("Sessions") {
                if workspace.sessions.isEmpty {
                    Text("No sessions")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(workspace.sessions) { session in
                        NavigationLink {
                            WatchSessionDetail(session: session)
                        } label: {
                            WatchSessionRow(session: session)
                        }
                    }
                }
            }
        }
    }
}

private struct WatchSessionRow: View {
    let session: RemoteSessionSnapshot

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: session.status.systemImage)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(session.status.rawValue)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if session.unreadCount > 0 {
                Text("\(session.unreadCount)")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.orange))
            }
        }
    }

    private var tint: Color {
        switch session.status {
        case .needsInput, .blocked: return .orange
        case .failed: return .red
        case .running: return .green
        default: return .secondary
        }
    }
}

private struct WatchSessionDetail: View {
    @EnvironmentObject private var client: WatchConnectivityClient
    let session: RemoteSessionSnapshot

    var body: some View {
        List {
            if let notification = session.lastNotification {
                Section("Needs attention") {
                    Text(notification)
                        .font(.footnote)
                }
            }

            Section {
                Button {
                    client.send(.focus(sessionID: session.id))
                } label: {
                    Label("Focus on Mac", systemImage: "scope")
                }

                Button(role: .destructive) {
                    client.send(.interrupt(sessionID: session.id))
                } label: {
                    Label("Interrupt", systemImage: "stop.circle")
                }
                .disabled(!session.isActive)
            }
        }
        .navigationTitle(session.title)
    }
}
