import SwiftUI

/// One entry in the cross-session attention Inbox: a moment that needs the human (a permission/
/// blocked prompt, an input request, or an agent finishing while you were elsewhere). Aggregating
/// these into one chronological queue replaces "poll every pane" with a single triage surface.
struct InboxItem: Identifiable, Hashable {
    enum Kind: String, Hashable {
        case needsInput
        case blocked
        case finished

        var systemImage: String {
            switch self {
            case .needsInput: return "keyboard"
            case .blocked: return "exclamationmark.octagon.fill"
            case .finished: return "checkmark.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .needsInput: return .orange
            case .blocked: return .red
            case .finished: return .green
            }
        }

        var label: String {
            switch self {
            case .needsInput: return "Needs input"
            case .blocked: return "Blocked"
            case .finished: return "Finished"
            }
        }
    }

    let id: UUID
    let sessionID: TerminalSession.ID
    var sessionTitle: String
    var kind: Kind
    var message: String
    let createdAt: Date
    var isResolved: Bool

    init(
        id: UUID = UUID(),
        sessionID: TerminalSession.ID,
        sessionTitle: String,
        kind: Kind,
        message: String,
        createdAt: Date = Date(),
        isResolved: Bool = false
    ) {
        self.id = id
        self.sessionID = sessionID
        self.sessionTitle = sessionTitle
        self.kind = kind
        self.message = message
        self.createdAt = createdAt
        self.isResolved = isResolved
    }
}
