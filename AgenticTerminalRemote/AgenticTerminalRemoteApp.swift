import SwiftUI

@main
struct AgenticTerminalRemoteApp: App {
    @StateObject private var client = RemoteControlClient()
    @State private var watchBridge: WatchBridge?

    var body: some Scene {
        WindowGroup {
            RemoteRootView()
                .environmentObject(client)
                .onAppear {
                    if watchBridge == nil { watchBridge = WatchBridge(client: client) }
                }
                .onChange(of: client.workspace) { _, snapshot in
                    watchBridge?.sync(snapshot)
                }
                .onChange(of: client.lastMessage) { _, message in
                    if let message { watchBridge?.sendStatus(message) }
                }
        }
    }
}
