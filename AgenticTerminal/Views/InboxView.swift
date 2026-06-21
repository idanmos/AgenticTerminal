import SwiftUI

/// The cross-session attention Inbox: one chronological queue of every moment needing a human across
/// all agents (permission/blocked prompts, input requests, turns finished while you were away).
/// Tapping a row jumps to that pane and resolves it - the "stop polling each pane" surface.
struct InboxView: View {
    @Environment(WorkspaceStore.self) private var store
    let onClose: () -> Void

    private var items: [InboxItem] {
        store.unresolvedInboxItems.sorted { $0.createdAt > $1.createdAt } // newest first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Attention Inbox", systemImage: "tray.full")
                    .font(.headline)
                Spacer()
                if !items.isEmpty {
                    Button("Clear All") { store.clearInbox() }
                        .buttonStyle(.borderless)
                }
                Button("Done", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
            .padding()

            Divider()

            if items.isEmpty {
                ContentUnavailableView(
                    "All caught up",
                    systemImage: "checkmark.circle",
                    description: Text("No agents are waiting on you right now.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items) { item in
                    Button {
                        jump(to: item)
                    } label: {
                        InboxRow(item: item)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 460, height: 420)
    }

    private func jump(to item: InboxItem) {
        if let session = store.workspace.sessions.first(where: { $0.id == item.sessionID }) {
            store.focusSession(session) // selecting resolves this session's Inbox items
        } else {
            store.resolveInboxItems(for: item.sessionID) // session gone - just clear it
        }
        onClose()
    }
}

private struct InboxRow: View {
    let item: InboxItem

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.kind.systemImage)
                .foregroundStyle(item.kind.tint)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.sessionTitle)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Text(item.kind.label)
                        .font(.caption2)
                        .foregroundStyle(item.kind.tint)
                }
                Text(item.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()

            Text(item.createdAt, style: .relative)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 4)
    }
}

#Preview {
    InboxView(onClose: {})
        .environment(WorkspaceStore.preview)
}
