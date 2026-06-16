import SwiftUI

@main
struct AgenticTerminalRemoteApp: App {
    @StateObject private var client = RemoteControlClient()

    var body: some Scene {
        WindowGroup {
            RemoteRootView()
                .environmentObject(client)
        }
    }
}
