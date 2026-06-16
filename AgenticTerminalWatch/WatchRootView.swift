import SwiftUI

struct WatchRootView: View {
    @EnvironmentObject private var client: WatchConnectivityClient

    var body: some View {
        NavigationStack {
            Group {
                if let workspace = client.workspace {
                    WatchSessionList(workspace: workspace)
                } else {
                    ContentUnavailableView(
                        "Open on iPhone",
                        systemImage: "iphone.gen3",
                        description: Text("Launch Agentic Remote on your iPhone and connect to your Mac.")
                    )
                }
            }
            .navigationTitle("Agentic")
        }
    }
}

#if DEBUG
#Preview {
    WatchRootView()
        .environmentObject(WatchConnectivityClient())
}
#endif
