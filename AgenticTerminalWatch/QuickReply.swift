import SwiftUI

/// A one-tap canned answer the Watch can send into a session that is waiting on input.
struct QuickReply: Identifiable {
    let label: String
    /// The literal text written to the session (a trailing newline is added by the caller).
    let text: String
    let systemImage: String
    let tint: Color

    var id: String { label }
}
