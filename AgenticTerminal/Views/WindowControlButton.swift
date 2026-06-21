import SwiftUI

/// The standard macOS window "traffic light" trio, mapped to per-session actions:
/// red = close, yellow = interrupt (Ctrl-C), green = zoom (enlarge into focus, or back to the grid).
/// Glyphs only appear on hover, exactly like a real titlebar.
struct TrafficLightControls: View {
    @Environment(WorkspaceStore.self) private var store
    let session: TerminalSession
    /// In the focus layout the green light zooms back out to the grid instead of enlarging.
    var zoomedOut = false

    var body: some View {
        HStack(spacing: 8) {
            WindowControlButton(
                systemImage: "xmark",
                tint: .red,
                accessibilityLabel: "Close \(session.title)",
                accessibilityIdentifier: "close-session-\(session.title)"
            ) {
                store.requestCloseSession(session)
            }

            WindowControlButton(
                systemImage: "minus",
                tint: .yellow,
                accessibilityLabel: "Minimize \(session.title)"
            ) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    store.minimizeSession(session)
                }
            }

            WindowControlButton(
                systemImage: zoomedOut ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                tint: .green,
                accessibilityLabel: zoomedOut ? "Show all sessions" : "Enlarge \(session.title)"
            ) {
                if zoomedOut {
                    store.layout = .grid
                } else {
                    store.focusSession(session)
                }
            }
        }
    }
}

struct WindowControlButton: View {
    let systemImage: String
    let tint: Color
    let accessibilityLabel: String
    var accessibilityIdentifier: String?
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(tint.opacity(tint == .red ? 0.92 : 0.18))
                Image(systemName: systemImage)
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(tint == .red ? .black.opacity(isHovering ? 0.68 : 0) : tint.opacity(isHovering ? 1 : 0.72))
            }
            .frame(width: 14, height: 14)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityIdentifier ?? accessibilityLabel)
        .help(accessibilityLabel)
        .onHover { isHovering = $0 }
    }
}

extension SessionStatus {
    /// Status dot color shared across the sidebar, pane header, and minimized dock.
    var indicatorColor: Color {
        switch self {
        case .ready: return .secondary
        case .running: return .green
        case .needsInput: return .orange
        case .blocked: return .yellow
        case .paused: return .purple
        case .failed: return .red
        case .exited: return .secondary
        }
    }
}

extension WorkspaceLayout {
    var accessibilityIdentifier: String {
        switch self {
        case .focus:
            return "layout-focus"
        case .grid:
            return "layout-active"
        }
    }
}

#Preview {
    TrafficLightControls(session: .preview)
        .environment(WorkspaceStore.preview)
        .padding(40)
}
