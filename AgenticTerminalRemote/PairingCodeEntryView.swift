import SwiftUI

/// The "enter the code" screen, modeled on Apple's two-factor code entry: six boxes, a single
/// hidden field capturing keystrokes, auto-submit on the sixth digit, and an inline "incorrect
/// code" state that clears and lets the user retry.
struct PairingCodeEntryView: View {
    @EnvironmentObject private var client: RemoteControlClient

    @State private var code = ""
    @FocusState private var isFocused: Bool

    private let digitCount = 6

    private var macName: String { client.connectedPeerName ?? "your Mac" }

    private var errorText: String? {
        if case .failed(let reason) = client.pairingState { return reason }
        return nil
    }

    private var isVerifying: Bool { client.pairingState == .verifying }

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(.blue)

                Text("Enter Pairing Code")
                    .font(.title2.bold())

                Text("Type the 6-digit code shown on \(macName).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            digitBoxes
                .onTapGesture { isFocused = true }

            if isVerifying {
                ProgressView("Verifying...")
            } else if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Spacer()

            Button("Cancel", role: .cancel) { client.cancelPairing() }
                .buttonStyle(.bordered)
        }
        .padding(28)
        .background(
            // The real input field, hidden behind the boxes - the boxes are just a display of it.
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($isFocused)
                .opacity(0.001)
                .frame(width: 1, height: 1)
        )
        .onAppear { isFocused = true }
        .onChange(of: code) { _, newValue in handleInput(newValue) }
        .onChange(of: client.pairingState) { _, state in
            // A rejected code clears the boxes so the user can retype cleanly.
            if case .failed = state {
                code = ""
                isFocused = true
            }
        }
        .interactiveDismissDisabled()
    }

    private var digitBoxes: some View {
        HStack(spacing: 12) {
            ForEach(0..<digitCount, id: \.self) { index in
                let digits = Array(code)
                let isFilled = index < digits.count
                let isCurrent = index == digits.count && isFocused

                Text(isFilled ? String(digits[index]) : "")
                    .font(.system(size: 28, weight: .semibold, design: .monospaced))
                    .frame(width: 44, height: 56)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color(.secondarySystemBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(isCurrent ? Color.blue : Color(.separator),
                                          lineWidth: isCurrent ? 2 : 1)
                    )
            }
        }
    }

    /// Keeps only digits, caps the length, and auto-submits once six are entered.
    private func handleInput(_ raw: String) {
        let digitsOnly = String(raw.filter(\.isNumber).prefix(digitCount))
        if digitsOnly != raw { code = digitsOnly }
        if digitsOnly.count == digitCount {
            isFocused = false
            client.submitPairingCode(digitsOnly)
        }
    }
}

#Preview {
    PairingCodeEntryView()
        .environmentObject(RemoteControlClient())
}
