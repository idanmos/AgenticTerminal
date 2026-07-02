import SwiftUI

struct ContentView: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(\.openSettings) private var openSettings
    @AppStorage(RemoteControlSettings.enabledKey) private var isRemoteControlEnabled = true
    @State private var destination: AppDestination = .control
    @State private var isCommandPalettePresented = false
    @State private var isStatsPresented = false
    @State private var isPairingDetailsPresented = false
    @State private var remoteControlServer = RemoteControlServer()

    var body: some View {
        NavigationSplitView {
            SidebarView(
                destination: $destination,
                openCommandPalette: { isCommandPalettePresented = true }
            )
            .navigationSplitViewColumnWidth(min: 235, ideal: 260, max: 310)
        } detail: {
            detail
        }
        .tint(ControlTowerTheme.accent)
        .sheet(isPresented: $isCommandPalettePresented) {
            CommandPaletteView()
                .environment(store)
        }
        .sheet(isPresented: $isStatsPresented) {
            RemoteStatsView(
                stats: RemoteWorkspaceStats(snapshot: RemoteWorkspaceSnapshot(store: store)),
                onClose: { isStatsPresented = false }
            )
        }
        .sheet(isPresented: $isPairingDetailsPresented) {
            PairingDetailsView(
                server: remoteControlServer,
                onClose: { isPairingDetailsPresented = false }
            )
        }
        .sheet(item: Binding(
            get: { store.sessionToReview },
            set: { store.sessionToReview = $0 }
        )) { session in
            DiffReviewView(session: session, onClose: { store.sessionToReview = nil })
        }
        .sheet(isPresented: Binding(
            get: { remoteControlServer.pendingPairing != nil },
            set: { presented in if !presented { remoteControlServer.cancelPendingPairing() } }
        )) {
            if let pairing = remoteControlServer.pendingPairing {
                PairingCodePromptView(pairing: pairing) {
                    remoteControlServer.cancelPendingPairing()
                }
            }
        }
        .onAppear {
            RemoteControlSettings.registerDefaults()
            remoteControlServer.configure(store: store)
            updateRemoteControlServer()
            HookSupervisor.shared.start(store: store)
        }
        .onChange(of: isRemoteControlEnabled) { _, _ in
            updateRemoteControlServer()
        }
        .onChange(of: store.workspace.sessions) { _, _ in
            remoteControlServer.broadcastSnapshot()
        }
        .onChange(of: store.selectedSessionID) { _, _ in
            remoteControlServer.broadcastSnapshot()
        }
        .onChange(of: store.selectedSessionID) { _, sessionID in
            if let sessionID {
                store.clearAttentionAfterViewUpdate(for: sessionID)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: RemoteControlServer.forgetTrustedDeviceNotification)) { notification in
            guard let id = notification.object as? String else { return }
            remoteControlServer.forgetTrustedDevice(id: id)
        }
        .confirmationDialog(
            "Close this session?",
            isPresented: Binding(
                get: { store.pendingCloseConfirmation != nil },
                set: { presented in if !presented { store.cancelPendingClose() } }
            ),
            presenting: store.pendingCloseConfirmation
        ) { session in
            Button("Close \(session.title)", role: .destructive) {
                store.confirmPendingClose()
            }
            Button("Close and Don't Ask Again", role: .destructive) {
                store.confirmPendingClose(suppressFuturePrompts: true)
            }
            Button("Cancel", role: .cancel) {
                store.cancelPendingClose()
            }
        } message: { session in
            Text("\(session.title) is \(session.status.rawValue.lowercased()). Closing stops its process.")
        }
        .toolbar {
            Button {
                isCommandPalettePresented = true
            } label: {
                Label("Command Palette", systemImage: "command")
            }

            Button {
                destination = .inbox
            } label: {
                Label("Attention Inbox", systemImage: store.unresolvedInboxItems.isEmpty ? "tray" : "tray.full.fill")
            }
            .help(store.unresolvedInboxItems.isEmpty ? "Attention Inbox" : "\(store.unresolvedInboxItems.count) waiting on you")

            Button {
                isStatsPresented = true
            } label: {
                Label("Statistics", systemImage: "chart.bar.xaxis")
            }

            Button {
                isPairingDetailsPresented = true
            } label: {
                Label("Pairing Details", systemImage: "antenna.radiowaves.left.and.right")
            }
            .help("Show Mac IP and LAN port for Android and Wear pairing")

            Button {
                openSettings()
            } label: {
                Label("Settings", systemImage: "gearshape")
            }

            Button {
                store.addSession(profile: .terminal)
            } label: {
                Label("New Terminal", systemImage: "plus")
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch destination {
        case .control:
            ControlDashboardView(
                openTerminal: { session in
                    store.focusSession(session)
                    destination = .terminal
                },
                openInbox: { destination = .inbox },
                openCommandPalette: { isCommandPalettePresented = true }
            )
        case .terminal:
            MainWorkspaceView()
        case .inbox:
            InboxView(onClose: nil) { session in
                store.focusSession(session)
                destination = .terminal
            }
        }
    }

    private func updateRemoteControlServer() {
        if isRemoteControlEnabled {
            remoteControlServer.start()
        } else {
            remoteControlServer.stop()
        }
    }
}

#Preview {
    ContentView()
        .environment(WorkspaceStore.preview)
}
