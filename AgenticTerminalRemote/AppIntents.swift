import AppIntents

/// Siri / Spotlight / Shortcuts entry points. These run in the app process and act through the live
/// LAN connection (`RemoteControlClient.current`), so "stop all agents" reaches the Mac.

struct StopAllAgentsIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop All Agents"
    static let description = IntentDescription("Interrupt every running agent on your Mac.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await MainActor.run { () -> String in
            guard let client = RemoteControlClient.current, client.isConnected else {
                return "Open Agentic Remote and pair with your Mac first."
            }
            client.send(.interruptAll)
            return "Stopping all agents."
        }
        return .result(dialog: "\(message)")
    }
}

struct ShowWaitingAgentsIntent: AppIntent {
    static let title: LocalizedStringResource = "Agents Needing Attention"
    static let description = IntentDescription("Ask how many agents are waiting on you.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await MainActor.run { () -> String in
            let sessions = RemoteControlClient.current?.workspace?.sessions ?? []
            let waiting = sessions.filter { $0.status == .blocked || $0.status == .needsInput }
            guard !waiting.isEmpty else { return "No agents need you right now." }
            let names = waiting.map(\.title).joined(separator: ", ")
            return "\(waiting.count) agent\(waiting.count == 1 ? "" : "s") waiting: \(names)."
        }
        return .result(dialog: "\(message)")
    }
}

struct AgenticTerminalShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StopAllAgentsIntent(),
            phrases: [
                "Stop all agents in \(.applicationName)",
                "\(.applicationName) stop all agents",
            ],
            shortTitle: "Stop All Agents",
            systemImageName: "stop.circle"
        )
        AppShortcut(
            intent: ShowWaitingAgentsIntent(),
            phrases: [
                "Which agents need me in \(.applicationName)",
                "\(.applicationName) agents waiting",
            ],
            shortTitle: "Agents Waiting",
            systemImageName: "tray.full"
        )
    }
}
