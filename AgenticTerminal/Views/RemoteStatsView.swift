import SwiftUI

/// macOS workspace statistics, presented as a sheet from the main window. Reads the same
/// `RemoteWorkspaceStats` the iOS companion renders, so both platforms report identical numbers.
struct RemoteStatsView: View {
    let stats: RemoteWorkspaceStats
    var onClose: () -> Void

    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Statistics", systemImage: "chart.bar.xaxis")
                    .font(.title2.bold())
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)

            Divider()

            if stats.isEmpty {
                ContentUnavailableView("No sessions yet", systemImage: "chart.bar")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        LazyVGrid(columns: columns, spacing: 12) {
                            StatTile(title: "Sessions", value: stats.totalSessions, systemImage: "square.grid.2x2", tint: .blue)
                            StatTile(title: "Active", value: stats.activeSessions, systemImage: "play.circle.fill", tint: .green)
                            StatTile(title: "Need attention", value: stats.attentionSessions, systemImage: "bell.badge.fill", tint: .orange)
                            StatTile(title: "Unread", value: stats.totalUnread, systemImage: "envelope.badge.fill", tint: .pink)
                        }

                        if !stats.orderedStatusCounts.isEmpty {
                            StatSection(title: "By status") {
                                ForEach(stats.orderedStatusCounts, id: \.status) { entry in
                                    StatBar(label: entry.status.rawValue, systemImage: entry.status.systemImage,
                                            count: entry.count, total: stats.totalSessions, tint: .accentColor)
                                }
                            }
                        }

                        if !stats.orderedProfileCounts.isEmpty {
                            StatSection(title: "By profile") {
                                ForEach(stats.orderedProfileCounts, id: \.profile) { entry in
                                    StatBar(label: entry.profile.rawValue, systemImage: entry.profile.systemImage,
                                            count: entry.count, total: stats.totalSessions, tint: .teal)
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(minWidth: 420, minHeight: 460)
    }
}

private struct StatSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            content
        }
    }
}

private struct StatTile: View {
    let title: String
    let value: Int
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(tint.opacity(0.12)))
    }
}

private struct StatBar: View {
    let label: String
    let systemImage: String
    let count: Int
    let total: Int
    let tint: Color

    private var fraction: Double {
        total > 0 ? Double(count) / Double(total) : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(label, systemImage: systemImage)
                    .font(.subheadline)
                Spacer()
                Text("\(count)")
                    .font(.subheadline.monospacedDigit().bold())
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.15))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(proxy.size.width * fraction, count > 0 ? 6 : 0))
                }
            }
            .frame(height: 8)
        }
    }
}

#if DEBUG
#Preview {
    RemoteStatsView(stats: RemoteWorkspaceStats(snapshot: RemoteWorkspaceSnapshot(store: .preview)), onClose: {})
}
#endif
