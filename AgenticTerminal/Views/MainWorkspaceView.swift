import SwiftUI

struct MainWorkspaceView: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            HeaderView()

            Divider()

            switch store.layout {
            case .focus:
                if let session = store.selectedSession {
                    TerminalWorkspaceView(session: session)
                } else {
                    ContentUnavailableView(
                        "No Session Selected",
                        systemImage: "terminal",
                        description: Text("Create or select an embedded terminal session from the sidebar.")
                    )
                }
            case .grid:
                SessionGridView()
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct HeaderView: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        @Bindable var store = store
        return HStack {
            if let session = store.selectedSession {
                HStack(spacing: 8) {
                    Image(systemName: session.profile.systemImage)
                        .foregroundStyle(.secondary)
                    Text(session.title)
                        .font(.headline)
                    Text(session.cwd.path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let summary = store.sessionMetadata[session.id]?.summary {
                        Label(summary, systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: Capsule())
                    }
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

            if let message = store.lastErrorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }

            Picker("Layout", selection: $store.layout) {
                ForEach(WorkspaceLayout.allCases) { layout in
                    Text(layout.rawValue).tag(layout)
                        .accessibilityIdentifier(layout.accessibilityIdentifier)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)
            .accessibilityIdentifier("workspace-layout-picker")
        }
        .padding()
    }
}

#Preview {
    MainWorkspaceView()
        .environment(WorkspaceStore.preview)
        .frame(width: 900, height: 600)
}
