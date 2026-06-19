import ActivityKit
import SwiftUI
import WidgetKit

/// The Live Activity for a supervised agent: a lock-screen banner and the Dynamic Island, rendering
/// the shared `AgentActivityAttributes`. The iOS app starts/updates/ends it from the LAN snapshots.
struct AgentLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { context in
            LockScreenView(context: context)
                .padding(14)
                .activityBackgroundTint(Color.black.opacity(0.55))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.agentKind, systemImage: "terminal")
                        .font(.caption)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(costText(context))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.sessionTitle)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(context.state.statusLabel, systemImage: statusIcon(context))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(context.state.needsAttention ? .orange : .green)
                        Text(context.state.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            } compactLeading: {
                Image(systemName: statusIcon(context))
                    .foregroundStyle(context.state.needsAttention ? .orange : .green)
            } compactTrailing: {
                Text(costText(context))
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: statusIcon(context))
                    .foregroundStyle(context.state.needsAttention ? .orange : .green)
            }
        }
    }

    private func statusIcon(_ context: ActivityViewContext<AgentActivityAttributes>) -> String {
        context.state.needsAttention ? "exclamationmark.circle.fill" : "terminal"
    }

    private func costText(_ context: ActivityViewContext<AgentActivityAttributes>) -> String {
        context.state.costUSD > 0
            ? context.state.costUSD.formatted(.currency(code: "USD").precision(.fractionLength(2)))
            : ""
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<AgentActivityAttributes>

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: context.state.needsAttention ? "exclamationmark.circle.fill" : "terminal")
                .font(.title2)
                .foregroundStyle(context.state.needsAttention ? .orange : .green)

            VStack(alignment: .leading, spacing: 2) {
                Text(context.attributes.sessionTitle)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(context.state.statusLabel) · \(context.state.detail)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if context.state.costUSD > 0 {
                Text(context.state.costUSD.formatted(.currency(code: "USD").precision(.fractionLength(2))))
                    .font(.callout.monospacedDigit())
            }
        }
    }
}
