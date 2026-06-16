import SwiftUI

struct WatchSessionDetail: View {
    @EnvironmentObject private var client: WatchConnectivityClient
    let session: RemoteSessionSnapshot

    var body: some View {
        List {
            if let notification = session.lastNotification {
                Section("Needs attention") {
                    Text(notification)
                        .font(.footnote)
                }
            }

            Section {
                Button {
                    client.send(.focus(sessionID: session.id))
                } label: {
                    Label("Focus on Mac", systemImage: "scope")
                }

                Button(role: .destructive) {
                    client.send(.interrupt(sessionID: session.id))
                } label: {
                    Label("Interrupt", systemImage: "stop.circle")
                }
                .disabled(!session.isActive)
            }
        }
        .navigationTitle(session.title)
    }
}

#if DEBUG
#Preview {
    NavigationStack {
        WatchSessionDetail(session: .preview)
            .environmentObject(WatchConnectivityClient())
    }
}
#endif
