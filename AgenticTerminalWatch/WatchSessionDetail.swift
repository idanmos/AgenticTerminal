import SwiftUI
import WatchKit

struct WatchSessionDetail: View {
    @EnvironmentObject private var client: WatchConnectivityClient
    let session: RemoteSessionSnapshot

    /// Canned one-tap answers for agents waiting on input. Each is sent with a trailing newline so
    /// it submits immediately. Tune this set to match the prompts your agents actually ask.
    private let quickReplies: [QuickReply] = [
        QuickReply(label: "Approve", text: "y", systemImage: "checkmark.circle.fill", tint: .green),
        QuickReply(label: "Deny", text: "n", systemImage: "xmark.circle.fill", tint: .red),
        QuickReply(label: "Continue", text: "continue", systemImage: "arrow.right.circle.fill", tint: .blue),
        QuickReply(label: "Return", text: "", systemImage: "return", tint: .secondary),
    ]

    var body: some View {
        List {
            if let notification = session.lastNotification {
                Section("Needs attention") {
                    Text(notification)
                        .font(.footnote)
                }
            }

            Section("Quick reply") {
                ForEach(quickReplies) { reply in
                    Button {
                        WKInterfaceDevice.current().play(.click)
                        client.send(.sendInput(sessionID: session.id, text: reply.text + "\n"))
                    } label: {
                        Label(reply.label, systemImage: reply.systemImage)
                            .foregroundStyle(reply.tint)
                    }
                }
                NavigationLink {
                    WatchInputComposer(session: session)
                } label: {
                    Label("Dictate input…", systemImage: "mic.fill")
                }
            }

            Section("Control") {
                Button {
                    client.send(.focus(sessionID: session.id))
                } label: {
                    Label("Focus on Mac", systemImage: "scope")
                }

                Button {
                    client.send(.duplicate(sessionID: session.id))
                } label: {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                }

                Button(role: .destructive) {
                    client.send(.interrupt(sessionID: session.id))
                } label: {
                    Label("Interrupt", systemImage: "stop.circle")
                }
                .disabled(!session.isActive)

                Button(role: .destructive) {
                    client.send(.close(sessionID: session.id))
                } label: {
                    Label("Close session", systemImage: "xmark.circle")
                }
            }

            Section("Details") {
                LabeledContent("Status") {
                    Label(session.status.rawValue, systemImage: session.status.systemImage)
                }
                LabeledContent("Agent", value: session.profile.rawValue)
                LabeledContent("Folder", value: (session.cwdPath as NSString).lastPathComponent)
            }
            .font(.caption2)
        }
        .navigationTitle(session.title)
    }
}

#Preview {
    NavigationStack {
        WatchSessionDetail(session: .preview)
            .environmentObject(WatchConnectivityClient())
    }
}
