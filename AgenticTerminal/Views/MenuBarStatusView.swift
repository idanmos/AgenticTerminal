import SwiftUI
import AppKit

/// The macOS menu-bar status item label: a quiet terminal glyph when nothing needs you, and a badged
/// alert glyph with the count when one or more agents are blocked/waiting. This is the Mac's
/// glanceable "which agent needs me" surface, mirroring the watch complication.
struct MenuBarStatusLabel: View {
    let waitingCount: Int

    var body: some View {
        if waitingCount > 0 {
            Label("\(waitingCount)", systemImage: "exclamationmark.circle.fill")
        } else {
            Image(systemName: "terminal")
        }
    }
}

/// The popover panel shown when the menu-bar item is clicked: the agents that need attention (with
/// their latest prompt), one-tap to jump to a session, and quick fleet actions.
struct MenuBarContentView: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            if store.waitingSessions.isEmpty {
                emptyState
            } else {
                attentionList
            }

            Divider()
            footer
        }
        .frame(width: 300)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal.fill")
                .foregroundStyle(.blue)
            Text("Agentic Terminal")
                .font(.headline)
            Spacer()
            if !store.waitingSessions.isEmpty {
                Text("\(store.waitingSessions.count)")
                    .font(.caption.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.orange, in: Capsule())
            }
        }
        .padding(12)
    }

    private var emptyState: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text("All agents are quiet")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private var attentionList: some View {
        VStack(spacing: 0) {
            ForEach(store.waitingSessions) { session in
                Button {
                    activateAndFocus(session)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: session.status.systemImage)
                            .foregroundStyle(session.status == .blocked ? .red : .orange)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(session.title)
                                .font(.callout.weight(.medium))
                            Text(session.lastNotification ?? session.status.rawValue)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Next Waiting") {
                store.jumpToNextWaitingSession()
                NSApp.activate(ignoringOtherApps: true)
            }
            .disabled(store.waitingSessions.isEmpty)

            if store.hasActiveSessions {
                Button(role: .destructive) {
                    store.interruptAllActiveSessions()
                } label: {
                    Label("Stop All", systemImage: "stop.circle")
                }
                .help("Send Ctrl-C to every running agent")
            }

            Spacer()

            if store.fleetCostUSD > 0 {
                Text(store.fleetCostUSD.formatted(.currency(code: "USD").precision(.fractionLength(2))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help("Total local spend across all sessions")
            }

            Text("\(store.activeSessions.count) active")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("Open") {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        .padding(12)
    }

    private func activateAndFocus(_ session: TerminalSession) {
        store.focusSession(session)
        NSApp.activate(ignoringOtherApps: true)
    }
}

#Preview {
    MenuBarContentView()
        .environment(WorkspaceStore.preview)
}
