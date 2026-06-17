import Foundation

enum RemoteControlSettings {
    static let enabledKey = "remoteControlEnabled"
    static let allowTextInputKey = "remoteControlAllowTextInput"
    static let confirmsDestructiveActionsKey = "remoteControlConfirmsDestructiveActions"
    /// When on, the Mac only exchanges sealed payloads and each new iPhone must complete the
    /// pairing-code handshake. On by default.
    static let encryptionEnabledKey = "remoteControlEncryptionEnabled"

    /// Defaults applied at launch. Remote control and encryption are opt-out (on by default), and
    /// the server reads these keys directly from `UserDefaults`, so they must be registered before
    /// any connection is handled.
    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            enabledKey: true,
            encryptionEnabledKey: true,
            confirmsDestructiveActionsKey: true,
        ])
    }
}
