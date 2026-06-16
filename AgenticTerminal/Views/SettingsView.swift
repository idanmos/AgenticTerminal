import SwiftUI

struct SettingsView: View {
    @AppStorage(AppAppearance.storageKey) private var appearanceRawValue = AppAppearance.system.rawValue
    @AppStorage(RemoteControlSettings.enabledKey) private var isRemoteControlEnabled = false
    @AppStorage(RemoteControlSettings.allowTextInputKey) private var allowsRemoteTextInput = false
    @AppStorage(RemoteControlSettings.confirmsDestructiveActionsKey) private var confirmsDestructiveRemoteActions = true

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
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 460)
    }
}

#Preview {
    SettingsView()
}
