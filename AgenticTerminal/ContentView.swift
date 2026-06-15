import SwiftUI

struct ContentView: View {
    @Environment(WorkspaceStore.self) private var store
    @State private var isCommandPalettePresented = false

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
        } detail: {
            MainWorkspaceView()
        }
        .sheet(isPresented: $isCommandPalettePresented) {
            CommandPaletteView()
                .environment(store)
        }
        .onChange(of: store.selectedSessionID) { _, sessionID in
            if let sessionID {
                store.clearAttentionAfterViewUpdate(for: sessionID)
            }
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
                store.addSession(profile: .terminal)
            } label: {
                Label("New Terminal", systemImage: "plus")
            }
        }
    }
}

#Preview {
    ContentView()
        .environment(WorkspaceStore.preview)
}
