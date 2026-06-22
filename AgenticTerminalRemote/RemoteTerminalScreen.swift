import SwiftUI

/// Full-screen live mirror of a Mac terminal session. Subscribes to the session's output on
/// appear (the Mac replays scrollback, then streams increments) and unsubscribes on disappear.
struct RemoteTerminalScreen: View {
    @EnvironmentObject private var client: RemoteControlClient
    let session: RemoteSessionSnapshot

    var body: some View {
        RemoteTerminalView(sessionID: session.id, client: client)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .onAppear {
                client.subscribeOutput(sessionID: session.id)
            }
            .onDisappear {
                client.unsubscribeOutput(sessionID: session.id)
                client.removeOutputHandler(for: session.id)
            }
    }
}
