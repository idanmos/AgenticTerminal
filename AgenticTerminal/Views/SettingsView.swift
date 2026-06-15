import SwiftUI

struct SettingsView: View {
    @AppStorage(AppAppearance.storageKey) private var appearanceRawValue = AppAppearance.system.rawValue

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
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 460)
    }
}

#Preview {
    SettingsView()
}
