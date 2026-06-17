import SwiftUI

struct WatchSessionList: View {
    @EnvironmentObject private var client: WatchConnectivityClient
    let workspace: RemoteWorkspaceSnapshot

    var body: some View {
        List {
            Section { header }
            launchSection
            sessionsSection
        }
        .refreshable {
            client.send(.requestSnapshot)
        }
    }

    private var attentionCount: Int {
        workspace.sessions.filter { $0.status == .needsInput || $0.status == .blocked }.count
    }

    private var statusLine: String {
        var parts = [client.isReachable ? "Connected" : "Phone asleep"]
        parts.append("\(workspace.sessions.count) session\(workspace.sessions.count == 1 ? "" : "s")")
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(workspace.name)
                .font(.headline)
                .lineLimit(1)
            Text(workspace.rootPath)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 5) {
                Circle()
                    .fill(client.isReachable ? Color.green : Color.secondary)
                    .frame(width: 6, height: 6)
                Text(statusLine)
                if attentionCount > 0 {
                    Text("· \(attentionCount) need input")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var launchSection: some View {
        Section("Launch") {
            ForEach(RemoteProfile.allCases.filter { $0 != .custom && $0 != .terminal }) { profile in
                Button {
                    client.send(.launch(profile: profile))
                } label: {
                    Label("Launch \(profile.rawValue)", systemImage: profile.systemImage)
                }
            }
        }
    }

    @ViewBuilder private var sessionsSection: some View {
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

            if workspace.canReopenClosedSession {
                Button {
                    client.send(.reopenLastClosed)
                } label: {
                    Label("Reopen last closed", systemImage: "arrow.uturn.backward")
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        WatchSessionList(workspace: .preview)
            .environmentObject(WatchConnectivityClient())
    }
}
