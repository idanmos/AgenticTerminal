import SwiftUI
import WidgetKit

/// The iOS widget extension's entry point. Hosts the agent Live Activity (lock screen + Dynamic
/// Island). Home-screen/Control widgets can be added to this bundle later.
@main
struct AgenticTerminalWidgetBundle: WidgetBundle {
    var body: some Widget {
        AgentLiveActivityWidget()
        StopAllAgentsControl()
    }
}
