import AppIntents
import SwiftUI
import WidgetKit

/// An iOS-18 Control Center / Lock Screen control that stops every running agent. Tapping it records
/// the request in the App Group and opens the app, which sends the fleet interrupt over the LAN
/// connection (the control extension can't reach that connection itself).
struct StopAllAgentsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.idanmoshe.AgenticTerminalRemote.stopAll") {
            ControlWidgetButton(action: StopAllControlIntent()) {
                Label("Stop All Agents", systemImage: "stop.circle")
            }
        }
        .displayName("Stop All Agents")
        .description("Interrupt every running agent on your Mac.")
    }
}

struct StopAllControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop All Agents"
    static let description = IntentDescription("Interrupt every running agent on your Mac.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        ControlSignals.requestStopAll()
        return .result()
    }
}
