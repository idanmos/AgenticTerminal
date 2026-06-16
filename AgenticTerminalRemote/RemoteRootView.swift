import SwiftUI

struct RemoteRootView: View {
    @EnvironmentObject private var client: RemoteControlClient

    var body: some View {
        NavigationStack {
            Group {
                if client.isConnected {
                    SessionDashboardView()
                } else {
                    ConnectionView()
                }
            }
            .navigationTitle("Agentic Remote")
            .toolbar {
                if client.isConnected {
                    Button("Disconnect") {
                        client.disconnect()
                    }
                }
            }
        }
        .onAppear {
            client.startBrowsing()
        }
        .onDisappear {
            client.stopBrowsing()
        }
    }
}

private struct ConnectionView: View {
    @EnvironmentObject private var client: RemoteControlClient

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "macbook.and.iphone")
                        .font(.system(size: 42, weight: .semibold))
                        .foregroundStyle(.blue)

                    Text("Connect to your Mac")
                        .font(.title2.bold())

                    Text("Enable iPhone remote control in Agentic Terminal settings on your Mac, then choose it here.")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
            }

            Section("Nearby Macs") {
                if client.discoveredPeers.isEmpty {
                    ContentUnavailableView(
                        "No Mac found",
                        systemImage: "wifi.exclamationmark",
                        description: Text("Keep both devices nearby and on the same network, then wait a moment.")
                    )
                } else {
                    ForEach(client.discoveredPeers, id: \.displayName) { peer in
                        Button {
                            client.connect(to: peer)
                        } label: {
                            Label(peer.displayName, systemImage: "desktopcomputer")
                        }
                    }
                }
            }

            if let message = client.lastMessage {
                Section("Status") {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct SessionDashboardView: View {
    @EnvironmentObject private var client: RemoteControlClient
    @State private var selectedProfile: RemoteProfile = .codex

    var body: some View {
        List {
            if let workspace = client.workspace {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(workspace.name)
                            .font(.headline)
                        Text(workspace.rootPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                } header: {
                    Text(client.connectedPeerName ?? "Connected")
                }

                Section("Launch") {
                    Picker("Profile", selection: $selectedProfile) {
                        ForEach(RemoteProfile.allCases.filter { $0 != .custom }) { profile in
                            Label(profile.rawValue, systemImage: profile.systemImage)
                                .tag(profile)
                        }
                    }

                    Button {
                        client.send(.launch(profile: selectedProfile))
                    } label: {
                        Label("Start \(selectedProfile.rawValue)", systemImage: "plus.circle.fill")
                    }
                }

                Section("Sessions") {
                    if workspace.sessions.isEmpty {
                        ContentUnavailableView("No sessions", systemImage: "terminal")
                    } else {
                        ForEach(workspace.sessions) { session in
                            NavigationLink {
                                SessionRemoteDetailView(session: session)
                            } label: {
                                SessionRow(snapshot: session, isSelected: workspace.selectedSessionID == session.id)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        client.send(.reopenLastClosed)
                    } label: {
                        Label("Reopen last closed", systemImage: "arrow.uturn.backward.circle")
                    }
                    .disabled(!workspace.canReopenClosedSession)
                }
            } else {
                ContentUnavailableView("Waiting for Mac", systemImage: "hourglass")
            }

            if let message = client.lastMessage {
                Section("Last update") {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .refreshable {
            client.send(.requestSnapshot)
        }
    }
}

private struct SessionRow: View {
    let snapshot: RemoteSessionSnapshot
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: snapshot.profile.systemImage)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.accentColor.opacity(0.14)))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(snapshot.title)
                        .font(.headline)
                    if isSelected {
                        Image(systemName: "scope")
                            .font(.caption)
                            .foregroundStyle(.blue)
                    }
                }

                Label(snapshot.status.rawValue, systemImage: snapshot.status.systemImage)
                    .font(.caption)
                    .foregroundStyle(snapshot.status == .needsInput || snapshot.status == .blocked ? .orange : .secondary)
            }

            Spacer()

            if snapshot.unreadCount > 0 {
                Text("\(snapshot.unreadCount)")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(.orange))
            }
        }
        .padding(.vertical, 4)
    }
}

private struct SessionRemoteDetailView: View {
    @EnvironmentObject private var client: RemoteControlClient
    let session: RemoteSessionSnapshot
    @State private var input = ""

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(session.profile.rawValue, systemImage: session.profile.systemImage)
                        .font(.headline)

                    Text(session.cwdPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }

            if let notification = session.lastNotification {
                Section("Needs attention") {
                    Text(notification)
                }
            }

            Section("Control") {
                Button {
                    client.send(.focus(sessionID: session.id))
                } label: {
                    Label("Focus on Mac", systemImage: "scope")
                }

                Button {
                    client.send(.duplicate(sessionID: session.id))
                } label: {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                }

                Button(role: .destructive) {
                    client.send(.interrupt(sessionID: session.id))
                } label: {
                    Label("Send interrupt", systemImage: "stop.circle")
                }
                .disabled(!session.isActive)

                Button(role: .destructive) {
                    client.send(.close(sessionID: session.id))
                } label: {
                    Label("Close session", systemImage: "xmark.circle")
                }
            }

            Section {
                TextField("Text to send", text: $input, axis: .vertical)
                    .lineLimit(2...5)

                HStack {
                    Button("Send") {
                        client.send(.sendInput(sessionID: session.id, text: input))
                        input = ""
                    }
                    .disabled(input.isEmpty)

                    Button("Send return") {
                        client.send(.sendInput(sessionID: session.id, text: "\n"))
                    }
                }
            } header: {
                Text("Send input")
            } footer: {
                Text("Text input must be enabled in Mac settings.")
            }
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    RemoteRootView()
        .environmentObject(RemoteControlClient())
}
