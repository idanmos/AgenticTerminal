import SwiftUI

/// Free-form input for a session. On watchOS the `TextField` presents dictation / scribble / the
/// canned-phrase keyboard automatically. Submitting writes the text plus a newline, then pops back.
struct WatchInputComposer: View {
    @EnvironmentObject private var client: WatchConnectivityClient
    @Environment(\.dismiss) private var dismiss
    let session: RemoteSessionSnapshot

    @State private var text = ""

    var body: some View {
        Form {
            Section {
                TextField("Type or dictate", text: $text, axis: .vertical)
            } footer: {
                Text("Sent to \(session.title), followed by Return.")
            }

            Button {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                client.send(.sendInput(sessionID: session.id, text: trimmed + "\n"))
                dismiss()
            } label: {
                Label("Send", systemImage: "paperplane.fill")
            }
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .navigationTitle("Send input")
    }
}

#Preview {
    NavigationStack {
        WatchInputComposer(session: .preview)
            .environmentObject(WatchConnectivityClient())
    }
}
