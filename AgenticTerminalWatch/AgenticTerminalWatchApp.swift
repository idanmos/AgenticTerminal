import SwiftUI

@main
struct AgenticTerminalWatchApp: App {
    @StateObject private var client = WatchConnectivityClient()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(client)
        }
    }
}
