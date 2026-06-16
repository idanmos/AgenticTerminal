import SwiftUI

struct WatchSessionList: View {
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

#if DEBUG
#Preview {
    NavigationStack {
        WatchSessionList(workspace: .preview)
            .environmentObject(WatchConnectivityClient())
    }
}
#endif
