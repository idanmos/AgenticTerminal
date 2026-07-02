import AppKit
import SwiftUI

struct PairingDetailsView: View {
    let server: RemoteControlServer
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.blue)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Pairing Details")
                        .font(.title2.bold())
                    Text(server.isRunning ? "Remote control is listening" : "Remote control is off")
                        .font(.subheadline)
                        .foregroundStyle(server.isRunning ? .green : .secondary)
                }

                Spacer()
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 10) {
                detailRow("Mac name", server.displayName)
                detailRow("Mac IP", server.lanAddress ?? "Unavailable")
                detailRow("LAN port", server.lanPort.map(String.init) ?? "Unavailable")
                detailRow("Manual endpoint", server.lanEndpoint ?? "Unavailable")
            }

            if let endpoint = server.lanEndpoint {
                HStack {
                    Text(endpoint)
                        .font(.title3.monospaced().weight(.semibold))
                        .textSelection(.enabled)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.windowBackgroundColor)))

                    Button("Copy") {
                        copy(endpoint)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Connected Devices")
                    .font(.headline)

                if server.connectedPeerNames.isEmpty {
                    Text("No remote devices connected.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(server.connectedPeerNames, id: \.self) { name in
                        Label(name, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Trusted Pairings")
                    .font(.headline)

                HStack {
                    Text("\(server.trustedDevices.count) remembered")
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button("Forget All", role: .destructive) {
                        server.forgetAllTrustedDevices()
                    }
                    .disabled(server.trustedDevices.isEmpty)
                }
            }

            if let error = server.lastErrorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Use the manual endpoint in the Android or Wear pairing screen when discovery keeps searching.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Close", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 430)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.body.monospaced())
                .textSelection(.enabled)
        }
    }

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

#Preview {
    PairingDetailsView(server: RemoteControlServer(), onClose: {})
}
