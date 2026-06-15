import SwiftUI

struct SessionGridView: View {
    @Environment(WorkspaceStore.self) private var store

    private let columns = [
        GridItem(.adaptive(minimum: 280), spacing: 16)
    ]

    var body: some View {
        Group {
            if store.visibleActiveSessions.isEmpty {
                ContentUnavailableView(
                    store.minimizedSessions.isEmpty ? "No Active Sessions" : "All Sessions Minimized",
                    systemImage: "terminal",
                    description: Text(store.minimizedSessions.isEmpty
                        ? "Start a terminal profile from the sidebar to see it here."
                        : "Click a session in the dock below to bring it back.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(store.visibleActiveSessions) { session in
                            EmbeddedSessionCard(session: session)
                                .transition(.scale(scale: 0.92).combined(with: .opacity))
                        }
                    }
                    .padding()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !store.minimizedSessions.isEmpty {
                MinimizedDock()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}

/// A macOS Dock-style strip of minimized sessions. Clicking a chip restores it to the grid.
private struct MinimizedDock: View {
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(store.minimizedSessions) { session in
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            store.restoreSession(session)
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: session.profile.systemImage)
                                .foregroundStyle(.secondary)
                            Text(session.title)
                                .lineLimit(1)
                            Circle()
                                .fill(session.status.indicatorColor)
                                .frame(width: 6, height: 6)
                        }
                        .font(.callout)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .help("Restore \(session.title)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(.bar)
    }
}

private struct EmbeddedSessionCard: View {
    @Environment(WorkspaceStore.self) private var store
    let session: TerminalSession

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TrafficLightControls(session: session)

                Label(session.title, systemImage: session.profile.systemImage)
                    .font(.headline)
                    .lineLimit(1)

                Spacer()
            }
            .padding(10)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                store.focusSession(session)
            }
            .help("Double-click to enlarge")

            RuntimeBackedTerminalView(session: session, autoStart: false)
                .frame(height: 230)
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(session.status == .running ? Color.blue.opacity(0.28) : Color.secondary.opacity(0.18))
        }
        .accessibilityIdentifier("session-card-\(session.title)")
    }
}

#Preview {
    SessionGridView()
        .environment(WorkspaceStore.preview)
        .frame(width: 900, height: 600)
}
