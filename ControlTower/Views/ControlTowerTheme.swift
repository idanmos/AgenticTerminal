import SwiftUI

enum ControlTowerTheme {
    static let background = Color(red: 5 / 255, green: 7 / 255, blue: 7 / 255)
    static let sidebar = Color(red: 11 / 255, green: 15 / 255, blue: 14 / 255)
    static let panel = Color(red: 17 / 255, green: 23 / 255, blue: 22 / 255)
    static let elevatedPanel = Color(red: 23 / 255, green: 33 / 255, blue: 31 / 255)
    static let border = Color(red: 48 / 255, green: 65 / 255, blue: 61 / 255)
    static let accent = Color(red: 31 / 255, green: 157 / 255, blue: 138 / 255)
    static let secondaryText = Color(red: 151 / 255, green: 166 / 255, blue: 161 / 255)
}

enum AppDestination: Hashable {
    case control
    case terminal
    case inbox
}

struct ControlTowerPanelModifier: ViewModifier {
    var radius: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .background(ControlTowerTheme.panel, in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .stroke(ControlTowerTheme.border.opacity(0.72), lineWidth: 1)
            }
    }
}

extension View {
    func controlTowerPanel(radius: CGFloat = 14) -> some View {
        modifier(ControlTowerPanelModifier(radius: radius))
    }
}

extension SessionStatus {
    var controlTowerColor: Color {
        switch self {
        case .ready, .exited:
            return ControlTowerTheme.secondaryText
        case .running:
            return .green
        case .needsInput:
            return .orange
        case .blocked:
            return .yellow
        case .paused:
            return .purple
        case .failed:
            return .red
        }
    }
}
