import SwiftUI

struct RemoteRootView: View {
    @EnvironmentObject private var client: RemoteControlClient

    var body: some View {
        Group {
            if client.isConnected {
                ConnectedView()
            } else {
                NavigationStack {
                    ConnectionView()
                        .navigationTitle("Agentic Remote")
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

            Section {
                TextField("Pairing code", text: $client.pairingCode)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.system(.body, design: .monospaced))
            } header: {
                Label("Pairing code", systemImage: "lock.fill")
            } footer: {
                Text("If your Mac requires end-to-end encryption, enter the 6-digit code it shows. Leave empty if encryption is off.")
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

/// Connected layout. A `NavigationSplitView` so iPad shows the session list and detail
/// side by side, while iPhone collapses the same structure to a push stack automatically.
private struct ConnectedView: View {
    @EnvironmentObject private var client: RemoteControlClient
    @State private var selectedSessionID: RemoteSessionSnapshot.ID?
    @State private var selectedProfile: RemoteProfile = .codex
    @State private var isStatsPresented = false

    private var selectedSession: RemoteSessionSnapshot? {
        guard let selectedSessionID else { return nil }
        return client.workspace?.sessions.first { $0.id == selectedSessionID }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationTitle("Agentic Remote")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Disconnect") { client.disconnect() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            isStatsPresented = true
                        } label: {
                            Label("Statistics", systemImage: "chart.bar.xaxis")
                        }
                        .disabled(client.workspace == nil)
                    }
                }
        } detail: {
            NavigationStack {
                if let session = selectedSession {
                    SessionRemoteDetailView(session: session)
                } else {
                    ContentUnavailableView(
                        "Select a session",
                        systemImage: "sidebar.right",
                        description: Text("Pick a session on the left to control it.")
                    )
                }
            }
        }
        .sheet(isPresented: $isStatsPresented) {
            if let workspace = client.workspace {
                NavigationStack {
                    RemoteStatsView(stats: RemoteWorkspaceStats(snapshot: workspace))
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { isStatsPresented = false }
                            }
                        }
                }
            }
        }
        // Mirror the Mac's focused session on first load so iPad opens with a detail showing.
        .onChange(of: client.workspace?.selectedSessionID) { _, macSelection in
            if selectedSessionID == nil { selectedSessionID = macSelection }
        }
        .onAppear {
            if selectedSessionID == nil { selectedSessionID = client.workspace?.selectedSessionID }
        }
    }

    @ViewBuilder
    private var sidebar: some View {
        List(selection: $selectedSessionID) {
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
                            SessionRow(snapshot: session, isSelected: workspace.selectedSessionID == session.id)
                                .tag(session.id)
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
    @State private var isRenaming = false
    @State private var draftName = ""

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

            Section {
                NavigationLink {
                    RemoteTerminalScreen(session: session)
                } label: {
                    Label("Live terminal", systemImage: "terminal")
                }
            } footer: {
                Text("Mirror this session's screen live, and type into it.")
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
                TextField("Type a command", text: $input, axis: .vertical)
                    .lineLimit(1...5)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)

                HStack(spacing: 12) {
                    Button {
                        client.send(.sendInput(sessionID: session.id, text: input))
                        input = ""
                    } label: {
                        Label("Send", systemImage: "paperplane.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(input.isEmpty)

                    Button {
                        client.send(.sendInput(sessionID: session.id, text: "\n"))
                    } label: {
                        Label("Return", systemImage: "return")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .labelStyle(.iconOnly)
                .controlSize(.large)
            } header: {
                Label("Send input", systemImage: "keyboard")
            } footer: {
                Text("Enable text input in Mac settings to type into this session.")
            }
        }
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    draftName = session.title
                    isRenaming = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
            }
        }
        .alert("Rename session", isPresented: $isRenaming) {
            TextField("Name", text: $draftName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save") {
                let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    client.send(.rename(sessionID: session.id, title: trimmed))
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct RemoteStatsView: View {
    let stats: RemoteWorkspaceStats

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: columns, spacing: 12) {
                    StatTile(title: "Sessions", value: stats.totalSessions, systemImage: "square.grid.2x2", tint: .blue)
                    StatTile(title: "Active", value: stats.activeSessions, systemImage: "play.circle.fill", tint: .green)
                    StatTile(title: "Need attention", value: stats.attentionSessions, systemImage: "bell.badge.fill", tint: .orange)
                    StatTile(title: "Unread", value: stats.totalUnread, systemImage: "envelope.badge.fill", tint: .pink)
                }
                .padding(.vertical, 4)
            }

            if !stats.orderedStatusCounts.isEmpty {
                Section("By status") {
                    ForEach(stats.orderedStatusCounts, id: \.status) { entry in
                        StatBar(
                            label: entry.status.rawValue,
                            systemImage: entry.status.systemImage,
                            count: entry.count,
                            total: stats.totalSessions,
                            tint: .accentColor
                        )
                    }
                }
            }

            if !stats.orderedProfileCounts.isEmpty {
                Section("By profile") {
                    ForEach(stats.orderedProfileCounts, id: \.profile) { entry in
                        StatBar(
                            label: entry.profile.rawValue,
                            systemImage: entry.profile.systemImage,
                            count: entry.count,
                            total: stats.totalSessions,
                            tint: .teal
                        )
                    }
                }
            }
        }
        .navigationTitle("Statistics")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if stats.isEmpty {
                ContentUnavailableView("No sessions yet", systemImage: "chart.bar")
            }
        }
    }
}

private struct StatTile: View {
    let title: String
    let value: Int
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            Text("\(value)")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(tint.opacity(0.12)))
    }
}

private struct StatBar: View {
    let label: String
    let systemImage: String
    let count: Int
    let total: Int
    let tint: Color

    private var fraction: Double {
        total > 0 ? Double(count) / Double(total) : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(label, systemImage: systemImage)
                    .font(.subheadline)
                Spacer()
                Text("\(count)")
                    .font(.subheadline.monospacedDigit().bold())
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.15))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(proxy.size.width * fraction, count > 0 ? 6 : 0))
                }
            }
            .frame(height: 8)
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    RemoteRootView()
        .environmentObject(RemoteControlClient())
}
