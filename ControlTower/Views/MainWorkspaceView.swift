import SwiftUI

struct MainWorkspaceView: View {
    @Environment(WorkspaceStore.self) private var store
    @State private var showsInspector = true

    var body: some View {
        VStack(spacing: 0) {
            TerminalContextHeader(showsInspector: $showsInspector)

            Divider()

            HStack(spacing: 0) {
                Group {
                    switch store.layout {
                    case .focus:
                        if let session = store.selectedSession {
                            TerminalWorkspaceView(session: session)
                        } else {
                            ContentUnavailableView(
                                "No session selected",
                                systemImage: "terminal",
                                description: Text("Create or select a session from the sidebar.")
                            )
                        }
                    case .grid:
                        SessionGridView()
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)

                if showsInspector, store.layout == .focus, let session = store.selectedSession {
                    Divider()
                    SessionInspectorView(session: session)
                        .frame(width: 240)
                }
            }
        }
        .background(ControlTowerTheme.background)
    }
}

private struct TerminalContextHeader: View {
    @Environment(WorkspaceStore.self) private var store
    @Binding var showsInspector: Bool

    var body: some View {
        @Bindable var store = store
        return HStack(spacing: 12) {
            if let session = store.selectedSession {
                if store.layout == .focus {
                    TrafficLightControls(session: session, zoomedOut: true)
                }

                HStack(spacing: 9) {
                    Image(systemName: session.profile.systemImage)
                        .foregroundStyle(ControlTowerTheme.accent)
                    Text(session.title)
                        .font(.headline)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    MetadataPill(text: session.cwd.lastPathComponent, systemImage: "folder")

                    if let metadata = store.sessionMetadata[session.id] {
                        if let branch = metadata.branch {
                            MetadataPill(
                                text: metadata.isDirty ? "\(branch) *" : branch,
                                systemImage: "arrow.triangle.branch"
                            )
                        }
                        if let port = metadata.listeningPorts.first {
                            MetadataPill(text: ":\(port)", systemImage: "network")
                        }
                    }

                    StatusBadge(status: session.status)
                }
                .contextMenu {
                    Button("Reveal Working Directory in Finder") {
                        LocalPathResolver.revealInFinder(session.cwd)
                    }

                    Button("Copy Working Directory Path") {
                        LocalPathResolver.copyPath(session.cwd)
                    }
                }
            }

            Spacer()

            if let session = store.selectedSession {
                Button {
                    store.sessionToReview = session
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                }
                .help("Review changes")

                Button {
                    store.duplicateSession(session)
                } label: {
                    Image(systemName: "plus.square.on.square")
                }
                .help("Duplicate session")

                Button {
                    store.sendInterrupt(to: session)
                } label: {
                    Image(systemName: "stop.circle")
                }
                .disabled(!session.isActive)
                .help("Send interrupt")

                Menu {
                    Button("Reveal in Finder") {
                        LocalPathResolver.revealInFinder(session.cwd)
                    }
                    Button("Copy working directory") {
                        LocalPathResolver.copyPath(session.cwd)
                    }
                    Divider()
                    Button("Mark unread") {
                        store.markSessionUnread(session)
                    }
                    Button("Mark handled") {
                        store.markSessionHandled(session)
                    }
                    .disabled(!session.needsAttention)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .frame(width: 28)
            }

            Picker("Layout", selection: $store.layout) {
                ForEach(WorkspaceLayout.allCases) { layout in
                    Text(layout.rawValue).tag(layout)
                        .accessibilityIdentifier(layout.accessibilityIdentifier)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 116)
            .accessibilityIdentifier("workspace-layout-picker")

            Button {
                showsInspector.toggle()
            } label: {
                Image(systemName: "sidebar.right")
            }
            .buttonStyle(.bordered)
            .tint(showsInspector ? ControlTowerTheme.accent : .secondary)
            .disabled(store.layout != .focus || store.selectedSession == nil)
            .help(showsInspector ? "Hide session details" : "Show session details")
        }
        .padding(.horizontal, 14)
        .frame(height: 58)
        .background(ControlTowerTheme.panel)
    }
}

private struct MetadataPill: View {
    let text: String
    let systemImage: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption2.monospaced())
            .foregroundStyle(ControlTowerTheme.secondaryText)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(ControlTowerTheme.elevatedPanel, in: Capsule())
    }
}

private struct SessionInspectorView: View {
    @Environment(WorkspaceStore.self) private var store
    let session: TerminalSession

    private var metadata: WorkspaceMetadata? {
        store.sessionMetadata[session.id]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("Session details")
                        .font(.headline)
                    Spacer()
                    Image(systemName: session.profile.systemImage)
                        .foregroundStyle(ControlTowerTheme.accent)
                }

                VStack(spacing: 12) {
                    InspectorRow(label: "Status") {
                        StatusBadge(status: session.status)
                    }
                    InspectorRow(label: "Profile", value: session.profile.rawValue)
                    if let branch = metadata?.branch {
                        InspectorRow(label: "Branch", value: metadata?.isDirty == true ? "\(branch) *" : branch)
                    }
                    InspectorRow(label: "Working directory", value: session.cwd.lastPathComponent)
                    if let port = metadata?.listeningPorts.first {
                        InspectorRow(label: "Port", value: "\(port)")
                    }
                    if let activity = session.lastActivityAt ?? session.lastLaunchedAt {
                        InspectorRow(label: "Last activity") {
                            Text(activity, style: .relative)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Divider()

                VStack(spacing: 10) {
                    Button {
                        store.sessionToReview = session
                    } label: {
                        Label("Review changes", systemImage: "doc.text.magnifyingglass")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button {
                        LocalPathResolver.revealInFinder(session.cwd)
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button {
                        store.sendInterrupt(to: session)
                    } label: {
                        Label("Send interrupt", systemImage: "stop.circle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(!session.isActive)
                }
                .buttonStyle(.bordered)
            }
            .padding(18)
        }
        .background(ControlTowerTheme.sidebar)
    }
}

private struct InspectorRow<Content: View>: View {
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

private extension InspectorRow where Content == Text {
    init(label: String, value: String) {
        self.init(label: label) {
            Text(value)
        }
    }
}

#Preview {
    MainWorkspaceView()
        .environment(WorkspaceStore.preview)
        .frame(width: 900, height: 600)
}
