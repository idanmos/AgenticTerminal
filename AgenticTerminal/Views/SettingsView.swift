import AppKit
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
    private static let notifyCommand = #"printf '\033]777;%s\a' "Agent needs attention""#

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

            Section("Agent Hooks") {
                Text("Get ground-truth blocked / waiting / done events from each agent's own lifecycle hooks instead of scraping terminal output. Each bridge forwards to a loopback-only (127.0.0.1), token-protected listener and fails open when the app isn't running, so it never blocks your agent; the config file is backed up before any change.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(HookSupervisor.installableProfiles) { profile in
                    let installed = hooks.isInstalled(profile)
                    HStack {
                        Label(profile.rawValue, systemImage: profile.systemImage)
                        Spacer()
                        Text(installed ? "Installed" : "Not installed")
                            .font(.caption)
                            .foregroundStyle(installed ? .green : .secondary)
                        if installed {
                            Button("Remove") { hooks.uninstallHooks(for: profile) }
                                .buttonStyle(.borderless)
                        } else {
                            Button("Install") { hooks.installHooks(for: profile) }
                                .buttonStyle(.borderless)
                                .disabled(hooks.listenerURL == nil)
                        }
                    }

                    if let error = hooks.installError(for: profile) {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Text(hookDescription(for: profile))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Open Notifications") {
                HStack {
                    Text("Shell command")
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.notifyCommand, forType: .string)
                    }
                    .buttonStyle(.borderless)
                }

                Text(Self.notifyCommand)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(2)

                Text("Any local script can print this OSC sequence to a managed terminal to create the same Inbox, sidebar, notification, Watch, and remote attention signal as a hook event.")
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
        NotificationCenter.default.post(name: RemoteControlServer.forgetTrustedDeviceNotification, object: id)
        trustStore.forget(id)
        trustedDevices = trustStore.trustedDevices
    }

    private func hookDescription(for profile: SessionProfile) -> String {
        switch profile {
        case .claudeCode:
            return "HTTP hook in ~/.claude/settings.json."
        case .codex:
            return "Bridge in ~/.codex/hooks.json. Includes Codex's explicit approval prompts."
        case .gemini:
            return "Bridge in ~/.gemini/settings.json. Hooks run inline, so the bridge returns instantly."
        case .goose:
            return "Bridge plugin in ~/.agents/plugins/. Turn + tool activity (goose has no approval event). Restart goose after installing."
        default:
            return ""
        }
    }
}

#Preview {
    SettingsView()
}
