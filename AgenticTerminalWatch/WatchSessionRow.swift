import SwiftUI

struct WatchSessionRow: View {
    let session: RemoteSessionSnapshot

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: session.status.systemImage)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(session.status.rawValue)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if session.unreadCount > 0 {
                Text("\(session.unreadCount)")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.orange))
            }
        }
    }

    private var tint: Color {
        switch session.status {
        case .needsInput, .blocked: return .orange
        case .failed: return .red
        case .running: return .green
        default: return .secondary
        }
    }
}

#if DEBUG
#Preview {
    List {
        WatchSessionRow(session: .preview)
    }
}
#endif
