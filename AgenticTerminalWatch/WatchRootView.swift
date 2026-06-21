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
        .overlay(alignment: .bottom) {
            if let status = client.lastStatus {
                Text(status)
                    .font(.caption2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: status) {
                        try? await Task.sleep(for: .seconds(2.5))
                        client.clearStatus()
                    }
            }
        }
        .animation(.snappy, value: client.lastStatus)
    }
}

#Preview {
    WatchRootView()
        .environmentObject(WatchConnectivityClient())
}
