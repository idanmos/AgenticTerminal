import SwiftUI

struct SettingsView: View {
    @AppStorage(AppAppearance.storageKey) private var appearanceRawValue = AppAppearance.system.rawValue
    @AppStorage(RemoteControlSettings.enabledKey) private var isRemoteControlEnabled = false
    @AppStorage(RemoteControlSettings.allowTextInputKey) private var allowsRemoteTextInput = false
    @AppStorage(RemoteControlSettings.confirmsDestructiveActionsKey) private var confirmsDestructiveRemoteActions = true
    @AppStorage(RemoteControlSettings.encryptionEnabledKey) private var isEncryptionEnabled = false
    @AppStorage(RemoteControlSettings.pairingCodeKey) private var pairingCode = ""

    /// Groups the 6-digit code as "482 917" for easier reading aloud / typing.
    private var formattedCode: String {
        guard pairingCode.count == 6 else { return pairingCode }
        let mid = pairingCode.index(pairingCode.startIndex, offsetBy: 3)
        return "\(pairingCode[..<mid]) \(pairingCode[mid...])"
    }

    private var appearanceBinding: Binding<String> {
        Binding(
            get: { appearanceRawValue },
            set: { rawValue in
                appearanceRawValue = AppAppearance(rawValue: rawValue)?.rawValue ?? AppAppearance.system.rawValue
            }
        )
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: appearanceBinding) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Label(appearance.title, systemImage: appearance.systemImage)
                            .tag(appearance.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                Text("System follows the current macOS appearance. Light and Dark override it for Agentic Terminal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("iPhone Remote") {
                Toggle("Enable iPhone remote control", isOn: $isRemoteControlEnabled)

                Toggle("Allow remote text input", isOn: $allowsRemoteTextInput)
                    .disabled(!isRemoteControlEnabled)

                Toggle("Require Mac confirmation for destructive actions", isOn: $confirmsDestructiveRemoteActions)
                    .disabled(!isRemoteControlEnabled)

                Text("Remote control advertises Agentic Terminal to nearby iPhone devices using Apple's local peer-to-peer networking. Keep text input disabled unless you trust the paired device.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("End-to-End Encryption") {
                Toggle("Require pairing code", isOn: $isEncryptionEnabled)
                    .disabled(!isRemoteControlEnabled)
                    .onChange(of: isEncryptionEnabled) { _, enabled in
                        if enabled && pairingCode.isEmpty {
                            pairingCode = RemoteCrypto.randomPairingCode()
                        }
                    }

                if isEncryptionEnabled {
                    LabeledContent("Pairing code") {
                        Text(formattedCode)
                            .font(.system(.title3, design: .monospaced).bold())
                            .textSelection(.enabled)
                    }

                    Button("Generate New Code") {
                        pairingCode = RemoteCrypto.randomPairingCode()
                    }
                }

                Text("When enabled, every command and update is sealed with AES-256-GCM. Enter this code on your iPhone to pair. Anyone without the code cannot read or control your sessions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 460)
    }
}

#Preview {
    SettingsView()
}
