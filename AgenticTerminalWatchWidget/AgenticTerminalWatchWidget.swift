import SwiftUI
import WidgetKit

/// Timeline entry carrying the latest workspace summary the Watch app wrote to the App Group.
struct AgenticEntry: TimelineEntry {
    let date: Date
    let summary: WatchWidgetSummary
}

/// Reads the shared summary. The Watch app calls `WidgetCenter.reloadAllTimelines()` on each
/// snapshot, so a `.never` refresh policy is enough - we are push-driven, not polled.
struct AgenticProvider: TimelineProvider {
    func placeholder(in context: Context) -> AgenticEntry {
        AgenticEntry(date: Date(), summary: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (AgenticEntry) -> Void) {
        completion(AgenticEntry(date: Date(), summary: .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AgenticEntry>) -> Void) {
        completion(Timeline(entries: [AgenticEntry(date: Date(), summary: .load())], policy: .never))
    }
}

/// Renders across the watch accessory families. Tapping any of them opens the Watch app.
struct AgenticWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AgenticEntry

    private var attention: Int { entry.summary.attentionCount }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("\(entry.summary.sessionCount) sessions\(attention > 0 ? " · \(attention)!" : "")",
                  systemImage: "terminal")

        case .accessoryCircular:
            Gauge(value: Double(min(attention, entry.summary.sessionCount)),
                  in: 0...Double(max(entry.summary.sessionCount, 1))) {
                Image(systemName: "terminal")
            } currentValueLabel: {
                Text("\(entry.summary.sessionCount)")
            }
            .gaugeStyle(.accessoryCircular)
            .tint(attention > 0 ? .orange : .green)

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label(entry.summary.workspaceName, systemImage: "terminal")
                    .font(.headline)
                    .lineLimit(1)
                Text("\(entry.summary.sessionCount) session\(entry.summary.sessionCount == 1 ? "" : "s")")
                    .foregroundStyle(.secondary)
                if attention > 0 {
                    Text("\(attention) need input")
                        .foregroundStyle(.orange)
                }
            }

        default:
            Image(systemName: "terminal")
        }
    }
}

@main
struct AgenticTerminalWatchWidget: Widget {
    private let kind = "AgenticTerminalWatchWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AgenticProvider()) { entry in
            AgenticWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Agentic")
        .description("Session count and what needs your input.")
        .supportedFamilies([.accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
