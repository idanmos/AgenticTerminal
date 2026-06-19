import SwiftUI

struct SettingsView: View {
    @AppStorage(AppAppearance.storageKey) private var appearanceRawValue = AppAppearance.system.rawValue
    @AppStorage(RemoteControlSettings.enabledKey) private var isRemoteControlEnabled = true
    @AppStorage(RemoteControlSettings.allowTextInputKey) private var allowsRemoteTextInput = false
    @AppStorage(RemoteControlSettings.confirmsDestructiveActionsKey) private var confirmsDestructiveRemoteActions = true

    private let trustStore = PairingTrustStore(role: "mac")
    private let hooks = HookSupervisor.shared
    @State private var trustedDevices: [(id: String, name: String)] = []
    @AppStorage(CostCapSettings.perSessionCapKey) private var perSessionCapUSD = 0.0
    @AppStorage(CostCapSettings.fleetCapKey) private var fleetCapUSD = 0.0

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
                Label("Always on", systemImage: "lock.fill")
                    .foregroundStyle(.green)

                Text("Every new iPhone pairs with a fresh 6-digit code shown on this Mac. Pairing performs an authenticated Diffie-Hellman key exchange, and every command and update is sealed with AES-256-GCM - so captured traffic stays unreadable even if the code is later guessed. Trusted devices reconnect without a new code, and only paired devices can issue commands.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Cost Guardrails") {
                HStack {
                    Text("Per-session cap")
                    Spacer()
                    Text("$")
                        .foregroundStyle(.secondary)
                    TextField("0 = off", value: $perSessionCapUSD, format: .number)
                        .frame(width: 70)
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Text("Fleet cap (all sessions)")
                    Spacer()
                    Text("$")
                        .foregroundStyle(.secondary)
                    TextField("0 = off", value: $fleetCapUSD, format: .number)
                        .frame(width: 70)
                        .multilineTextAlignment(.trailing)
                }

                Text("When an agent's local spend crosses its cap, Agentic Terminal interrupts it (Ctrl-C) and marks it Paused, then alerts you. Cost is computed locally from each agent's transcript. Set 0 to disable. Recoverable - select or restart the agent to resume.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .onChange(of: perSessionCapUSD) { _, _ in HookSupervisor.shared.rearmCostCaps() }
            .onChange(of: fleetCapUSD) { _, _ in HookSupervisor.shared.rearmCostCaps() }

            Section("Claude Code Hooks") {
                HStack {
                    Label(hooks.isInstalled ? "Installed" : "Not installed",
                          systemImage: hooks.isInstalled ? "checkmark.seal.fill" : "seal")
                        .foregroundStyle(hooks.isInstalled ? .green : .secondary)
                    Spacer()
                    if hooks.isInstalled {
                        Button("Remove") { hooks.uninstallHooks() }
                            .buttonStyle(.borderless)
                    } else {
                        Button("Install") { hooks.installHooks() }
                            .buttonStyle(.borderless)
                            .disabled(hooks.listenerURL == nil)
                    }
                }

                if let error = hooks.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Text("Installs an HTTP hook in your Claude Code settings.json so blocked/waiting/done events come from Claude Code's own lifecycle hooks instead of scraping terminal output. The listener is loopback-only (127.0.0.1) and token-protected; your settings.json is backed up before any change.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Codex Hooks") {
                HStack {
                    Label(hooks.isCodexInstalled ? "Installed" : "Not installed",
                          systemImage: hooks.isCodexInstalled ? "checkmark.seal.fill" : "seal")
                        .foregroundStyle(hooks.isCodexInstalled ? .green : .secondary)
                    Spacer()
                    if hooks.isCodexInstalled {
                        Button("Remove") { hooks.uninstallCodexHooks() }
                            .buttonStyle(.borderless)
                    } else {
                        Button("Install") { hooks.installCodexHooks() }
                            .buttonStyle(.borderless)
                            .disabled(hooks.listenerURL == nil)
                    }
                }

                if let error = hooks.codexLastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Text("Registers a small bridge in Codex's ~/.codex/hooks.json so approval prompts, turn completions, and tool activity come from Codex's own lifecycle hooks. The bridge forwards events to the same loopback listener and fails open when the app isn't running, so it never blocks Codex; your hooks.json is backed up before any change.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Trusted Devices") {
                if trustedDevices.isEmpty {
                    Text("No paired devices yet. Open the iPhone app and enter the code shown when it connects.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(trustedDevices, id: \.id) { device in
                        HStack {
                            Label(device.name, systemImage: "iphone")
                            Spacer()
                            Button("Forget") { forget(device.id) }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(20)
        .frame(width: 460)
        .onAppear { trustedDevices = trustStore.trustedDevices }
    }

    /// Forgetting a device removes its remembered key, so it must pair with a fresh code next time.
    private func forget(_ id: String) {
        trustStore.forget(id)
        trustedDevices = trustStore.trustedDevices
    }
}

#Preview {
    SettingsView()
}
