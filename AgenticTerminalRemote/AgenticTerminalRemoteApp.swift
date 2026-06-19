import SwiftUI

@main
struct AgenticTerminalRemoteApp: App {
    @StateObject private var client = RemoteControlClient()
    @State private var watchBridge: WatchBridge?
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastStopAllSeen: Double = 0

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
                .onChange(of: scenePhase) { _, phase in
                    // Fulfill a "Stop All" requested from the Control Center control while we were
                    // backgrounded/closed, now that the app (and its LAN connection) is active.
                    guard phase == .active else { return }
                    var seen = lastStopAllSeen
                    if ControlSignals.consumeStopAllRequest(lastSeen: &seen) {
                        client.send(.interruptAll)
                    }
                    lastStopAllSeen = seen
                }
        }
    }
}
