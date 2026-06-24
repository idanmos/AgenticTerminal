import SwiftUI

struct InboxView: View {
    @Environment(WorkspaceStore.self) private var store
    let onClose: (() -> Void)?
    var onOpenSession: ((TerminalSession) -> Void)?

    @State private var selectedItemID: InboxItem.ID?
    @State private var customReply = ""
    @State private var showsReplyField = false

    private var items: [InboxItem] {
        store.unresolvedInboxItems.sorted { $0.createdAt > $1.createdAt }
    }

    private var selectedItem: InboxItem? {
        let id = selectedItemID ?? items.first?.id
        return items.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            inboxHeader
            Divider()

            if items.isEmpty {
                ContentUnavailableView(
                    "All caught up",
                    systemImage: "checkmark.circle",
                    description: Text("No agents are waiting on you right now.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    requestList
                        .frame(maxWidth: .infinity)

                    if let selectedItem {
                        Divider()
                        RequestDetailsView(
                            item: selectedItem,
                            customReply: $customReply,
                            showsReplyField: $showsReplyField,
                            openSession: { open(selectedItem) },
                            sendReply: { sendCustomReply(for: selectedItem) },
                            markHandled: { markHandled(selectedItem) }
                        )
                        .frame(width: 330)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ControlTowerTheme.background)
        .onChange(of: items.map(\.id)) { _, ids in
            if let selectedItemID, ids.contains(selectedItemID) {
                return
            }
            self.selectedItemID = ids.first
        }
    }

    private var inboxHeader: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Attention Inbox")
                    .font(.system(size: 27, weight: .bold, design: .rounded))
                Text("\(items.count) \(items.count == 1 ? "agent needs" : "agents need") your decision")
                    .font(.callout)
                    .foregroundStyle(ControlTowerTheme.secondaryText)
            }

            Spacer()

            if !items.isEmpty {
                Button("Mark all handled") {
                    store.clearInbox()
                }
                .buttonStyle(.bordered)
            }

            if let onClose {
                Button("Done", action: onClose)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 78)
        .background(ControlTowerTheme.panel)
    }

    private var requestList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(items) { item in
                    InboxRequestCard(
                        item: item,
                        session: session(for: item),
                        isSelected: selectedItem?.id == item.id,
                        select: { selectedItemID = item.id },
                        open: { open(item) },
                        sendNo: { send("n\n", for: item) },
                        sendYes: { send("y\n", for: item) },
                        markHandled: { markHandled(item) }
                    )
                }
            }
            .padding(20)
        }
        .background(ControlTowerTheme.background)
    }

    private func session(for item: InboxItem) -> TerminalSession? {
        store.workspace.sessions.first { $0.id == item.sessionID }
    }

    private func open(_ item: InboxItem) {
        guard let session = session(for: item) else {
            store.resolveInboxItems(for: item.sessionID)
            return
        }
        if let onOpenSession {
            onOpenSession(session)
        } else {
            store.focusSession(session)
        }
        onClose?()
    }

    private func send(_ text: String, for item: InboxItem) {
        guard let session = session(for: item) else { return }
        store.runtime(for: session).write(text)
        store.markSessionHandled(session)
    }

    private func sendCustomReply(for item: InboxItem) {
        let reply = customReply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { return }
        send(reply + "\n", for: item)
        customReply = ""
        showsReplyField = false
    }

    private func markHandled(_ item: InboxItem) {
        if let session = session(for: item) {
            store.markSessionHandled(session)
        } else {
            store.resolveInboxItems(for: item.sessionID)
        }
    }
}

private struct InboxRequestCard: View {
    let item: InboxItem
    let session: TerminalSession?
    let isSelected: Bool
    let select: () -> Void
    let open: () -> Void
    let sendNo: () -> Void
    let sendYes: () -> Void
    let markHandled: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: session?.profile.systemImage ?? item.kind.systemImage)
                    .font(.title3)
                    .foregroundStyle(ControlTowerTheme.accent)
                    .frame(width: 36, height: 36)
                    .background(ControlTowerTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(item.sessionTitle)
                            .font(.headline)
                        InboxKindBadge(kind: item.kind)
                    }
                    Text(item.message)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                    HStack(spacing: 6) {
                        if let session {
                            Text(session.cwd.lastPathComponent)
                        }
                        Text("•")
                        Text(item.createdAt, style: .relative)
                    }
                    .font(.caption)
                    .foregroundStyle(ControlTowerTheme.secondaryText)
                }

                Spacer()
            }

            HStack {
                if item.kind == .needsInput || item.kind == .blocked {
                    Button("No", action: sendNo)
                    Button("Open terminal", action: open)
                    Button("Yes", action: sendYes)
                        .buttonStyle(.borderedProminent)
                        .tint(ControlTowerTheme.accent)
                } else {
                    Button("Open terminal", action: open)
                    Button("Mark handled", action: markHandled)
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(17)
        .background(
            isSelected ? ControlTowerTheme.elevatedPanel : ControlTowerTheme.panel,
            in: RoundedRectangle(cornerRadius: 15)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 15)
                .stroke(
                    isSelected ? item.kind.tint.opacity(0.72) : ControlTowerTheme.border.opacity(0.72),
                    lineWidth: isSelected ? 1.4 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 15))
        .onTapGesture(perform: select)
    }
}

private struct RequestDetailsView: View {
    @Environment(WorkspaceStore.self) private var store
    let item: InboxItem
    @Binding var customReply: String
    @Binding var showsReplyField: Bool
    let openSession: () -> Void
    let sendReply: () -> Void
    let markHandled: () -> Void

    private var session: TerminalSession? {
        store.workspace.sessions.first { $0.id == item.sessionID }
    }

    private var metadata: WorkspaceMetadata? {
        session.flatMap { store.sessionMetadata[$0.id] }
    }

    private var terminalExcerpt: String {
        guard let session else { return "Session is no longer available." }
        let text = store.runtime(for: session).scrollback
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "No terminal output captured yet." }
        return String(text.suffix(1_400))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("Request details")
                        .font(.headline)
                    Spacer()
                    InboxKindBadge(kind: item.kind)
                }

                VStack(spacing: 12) {
                    DetailRow(label: "Session", value: item.sessionTitle)
                    if let session {
                        DetailRow(label: "Status", value: session.status.rawValue)
                        DetailRow(label: "Working directory", value: session.cwd.lastPathComponent)
                    }
                    if let branch = metadata?.branch {
                        DetailRow(label: "Branch", value: metadata?.isDirty == true ? "\(branch) *" : branch)
                    }
                    DetailRow(label: "Received") {
                        Text(item.createdAt, style: .relative)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 12) {
                    Text("Latest activity")
                        .font(.headline)
                    ActivityRow(
                        systemImage: item.kind.systemImage,
                        tint: item.kind.tint,
                        title: item.kind.label,
                        detail: item.message
                    )
                    if let session, let activity = session.lastActivityAt {
                        ActivityRow(
                            systemImage: "waveform",
                            tint: ControlTowerTheme.accent,
                            title: "Terminal activity",
                            detail: activity.formatted(date: .omitted, time: .shortened)
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Terminal excerpt")
                        .font(.headline)
                    ScrollView {
                        Text(terminalExcerpt)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color(red: 214 / 255, green: 244 / 255, blue: 239 / 255))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(12)
                    }
                    .frame(height: 180)
                    .background(.black, in: RoundedRectangle(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(ControlTowerTheme.border, lineWidth: 1)
                    }
                }

                if showsReplyField {
                    HStack {
                        TextField("Send custom reply", text: $customReply)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(sendReply)
                        Button("Send", action: sendReply)
                            .buttonStyle(.borderedProminent)
                            .tint(ControlTowerTheme.accent)
                    }
                }

                VStack(spacing: 10) {
                    Button(action: openSession) {
                        Label("Open terminal", systemImage: "terminal")
                            .frame(maxWidth: .infinity)
                    }
                    Button {
                        showsReplyField.toggle()
                    } label: {
                        Label("Send custom reply", systemImage: "text.bubble")
                            .frame(maxWidth: .infinity)
                    }
                    Button(action: markHandled) {
                        Label("Mark handled", systemImage: "checkmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding(20)
        }
        .background(ControlTowerTheme.sidebar)
    }
}

private struct InboxKindBadge: View {
    let kind: InboxItem.Kind

    var body: some View {
        Label(kind.label, systemImage: kind.systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(kind.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(kind.tint.opacity(0.12), in: Capsule())
    }
}

private struct DetailRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    init(label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.caption)
                .foregroundStyle(ControlTowerTheme.secondaryText)
            Spacer()
            content
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.trailing)
        }
    }
}

private extension DetailRow where Content == Text {
    init(label: String, value: String) {
        self.init(label: label) {
            Text(value)
        }
    }
}

private struct ActivityRow: View {
    let systemImage: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
    }
}

#Preview {
    InboxView(onClose: {})
        .environment(WorkspaceStore.preview)
        .frame(width: 980, height: 680)
}
