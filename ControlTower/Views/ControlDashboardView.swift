import SwiftUI

struct ControlDashboardView: View {
    @Environment(WorkspaceStore.self) private var store
    let openTerminal: (TerminalSession) -> Void
    let openInbox: () -> Void
    let openCommandPalette: () -> Void

    private var recentSessions: [TerminalSession] {
        store.workspace.sessions.sorted {
            ($0.lastActivityAt ?? $0.lastLaunchedAt ?? .distantPast)
                > ($1.lastActivityAt ?? $1.lastLaunchedAt ?? .distantPast)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                dashboardHeader
                metrics

                if let waiting = store.waitingSessions.first {
                    attentionPanel(waiting)
                } else {
                    quietPanel
                }

                recentSessionsPanel
            }
            .padding(28)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(ControlTowerTheme.background)
    }

    private var dashboardHeader: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Control")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("\(store.activeSessions.count) active across \(store.workspace.name)")
                    .font(.callout)
                    .foregroundStyle(ControlTowerTheme.secondaryText)
            }

            Spacer()

            Button(action: openCommandPalette) {
                Label("New session", systemImage: "plus")
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
            .tint(ControlTowerTheme.accent)
            .controlSize(.large)
        }
    }

    private var metrics: some View {
        HStack(spacing: 12) {
            DashboardMetric(
                title: "Running",
                value: store.workspace.sessions.filter { $0.status == .running }.count,
                systemImage: "play.fill",
                tint: .green
            )
            DashboardMetric(
                title: "Waiting",
                value: store.waitingSessions.count,
                systemImage: "bell.fill",
                tint: .orange
            )
            DashboardMetric(
                title: "Sessions",
                value: store.workspace.sessions.count,
                systemImage: "rectangle.stack.fill",
                tint: ControlTowerTheme.accent
            )
            DashboardMetric(
                title: "Unread",
                value: store.workspace.sessions.reduce(0) { $0 + $1.unreadCount },
                systemImage: "circle.fill",
                tint: .pink
            )
        }
    }

    private func attentionPanel(_ session: TerminalSession) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Needs your attention", systemImage: "bell.badge.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Spacer()
                Button("Open inbox", action: openInbox)
                    .buttonStyle(.borderless)
            }

            HStack(alignment: .top, spacing: 14) {
                Image(systemName: session.profile.systemImage)
                    .font(.title2)
                    .foregroundStyle(ControlTowerTheme.accent)
                    .frame(width: 40, height: 40)
                    .background(ControlTowerTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(session.title)
                            .font(.title3.weight(.semibold))
                        StatusBadge(status: session.status)
                    }
                    Text(session.lastNotification ?? "This session is waiting for a decision.")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text(session.cwd.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(ControlTowerTheme.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 20)

                Button("Open") {
                    openTerminal(session)
                }
                .buttonStyle(.bordered)

                Button("Send interrupt") {
                    store.sendInterrupt(to: session)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .background(
            LinearGradient(
                colors: [.orange.opacity(0.10), ControlTowerTheme.panel],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 16)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(.orange.opacity(0.32), lineWidth: 1)
        }
    }

    private var quietPanel: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(ControlTowerTheme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("Nothing needs your attention")
                    .font(.headline)
                Text("Active sessions will surface here when they need a decision.")
                    .font(.callout)
                    .foregroundStyle(ControlTowerTheme.secondaryText)
            }
            Spacer()
        }
        .padding(20)
        .controlTowerPanel(radius: 16)
    }

    private var recentSessionsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent sessions")
                    .font(.headline)
                Spacer()
                if store.canReopenClosedSession {
                    Button("Reopen last closed") {
                        store.reopenLastClosedSession()
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(18)

            Divider()

            if recentSessions.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "terminal")
                        .font(.system(size: 30))
                        .foregroundStyle(ControlTowerTheme.secondaryText)
                    Text("No sessions yet")
                        .font(.headline)
                    Text("Start a terminal or agent session to begin.")
                        .foregroundStyle(.secondary)
                    Button("New session", action: openCommandPalette)
                        .buttonStyle(.borderedProminent)
                        .tint(ControlTowerTheme.accent)
                }
                .frame(maxWidth: .infinity)
                .padding(42)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(recentSessions.prefix(6).enumerated()), id: \.element.id) { index, session in
                        Button {
                            openTerminal(session)
                        } label: {
                            DashboardSessionRow(session: session)
                        }
                        .buttonStyle(.plain)

                        if index < min(recentSessions.count, 6) - 1 {
                            Divider().padding(.leading, 58)
                        }
                    }
                }
            }
        }
        .controlTowerPanel(radius: 16)
    }
}

private struct DashboardMetric: View {
    let title: String
    let value: Int
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                Spacer()
                Text("\(value)")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(ControlTowerTheme.secondaryText)
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .controlTowerPanel()
    }
}

private struct DashboardSessionRow: View {
    @Environment(WorkspaceStore.self) private var store
    let session: TerminalSession

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: session.profile.systemImage)
                .foregroundStyle(ControlTowerTheme.accent)
                .frame(width: 28, height: 28)
                .background(ControlTowerTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(session.title)
                        .font(.callout.weight(.semibold))
                    StatusBadge(status: session.status)
                }
                HStack(spacing: 8) {
                    Text(session.cwd.lastPathComponent)
                    if let summary = store.sessionMetadata[session.id]?.summary {
                        Text("•")
                        Text(summary)
                    }
                }
                .font(.caption)
                .foregroundStyle(ControlTowerTheme.secondaryText)
                .lineLimit(1)
            }

            Spacer()

            if let date = session.lastActivityAt ?? session.lastLaunchedAt {
                Text(date, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }
}

struct StatusBadge: View {
    let status: SessionStatus

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(status.controlTowerColor)
                .frame(width: 6, height: 6)
            Text(status.rawValue)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(status.controlTowerColor)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(status.controlTowerColor.opacity(0.11), in: Capsule())
    }
}

#Preview {
    ControlDashboardView(
        openTerminal: { _ in },
        openInbox: {},
        openCommandPalette: {}
    )
    .environment(WorkspaceStore.preview)
    .frame(width: 980, height: 720)
}
