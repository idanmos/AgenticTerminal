import Foundation

enum RemoteControlSettings {
    static let enabledKey = "remoteControlEnabled"
    static let allowTextInputKey = "remoteControlAllowTextInput"
    static let confirmsDestructiveActionsKey = "remoteControlConfirmsDestructiveActions"
    /// When on, the Mac only exchanges sealed payloads and the iPhone must enter the pairing code.
    static let encryptionEnabledKey = "remoteControlEncryptionEnabled"
    /// The 6-digit pairing code the user types into the iPhone. Generated on first enable.
    static let pairingCodeKey = "remoteControlPairingCode"
}
