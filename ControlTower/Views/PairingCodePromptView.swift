import SwiftUI

/// The Mac-side "trusted device" popup, modeled on Apple's verification-code prompt: when a new
/// iPhone connects, the Mac shows a freshly generated code for the user to type on the phone.
struct PairingCodePromptView: View {
    let pairing: RemoteControlServer.PendingPairing
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.blue)

            VStack(spacing: 6) {
                Text("Pair “\(pairing.deviceName)”")
                    .font(.title2.bold())
                Text("Enter this code on your iPhone to allow remote control.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Text(pairing.formattedCode)
                .font(.system(size: 44, weight: .bold, design: .monospaced))
                .tracking(4)
                .textSelection(.enabled)
                .padding(.vertical, 12)
                .padding(.horizontal, 28)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color(.windowBackgroundColor)))

            if pairing.didFail {
                Label("That code didn't match. The same code is still valid - try again.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for \(pairing.deviceName)…")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
            }

            Button("Cancel", role: .cancel, action: onCancel)
                .keyboardShortcut(.cancelAction)
        }
        .padding(28)
        .frame(width: 360)
    }
}

#Preview {
    PairingCodePromptView(
        pairing: .init(deviceName: "Idan's iPhone", code: "482917", peerDisplayName: "iPhone Idan's iPhone"),
        onCancel: {}
    )
}
