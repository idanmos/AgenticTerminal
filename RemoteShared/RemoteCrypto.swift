import Foundation
import CryptoKit

/// End-to-end encryption for the remote-control channel using a pairing-code pre-shared key.
///
/// The Mac shows a 6-digit code; the iPhone enters it. Both sides run HKDF-SHA256 over the
/// code to derive the same AES-256-GCM key, and every `RemoteCommand`/`RemoteEvent` is sealed
/// with it. The Watch inherits the key from the iPhone, so the relay only ever forwards
/// ciphertext. The key is never transmitted - only the short code, out of band (typed by the user).
enum RemoteCrypto {
    /// Derives the shared symmetric key from a pairing code. Whitespace is ignored so "48 29 17"
    /// and "482917" produce the same key.
    static func deriveKey(pairingCode: String) -> SymmetricKey {
        let normalized = String(pairingCode.filter { !$0.isWhitespace })
        let inputKeyMaterial = SymmetricKey(data: Data(normalized.utf8))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: inputKeyMaterial,
            salt: Data("AgenticTerminal.pairing.v1".utf8),
            info: Data("e2e-aes256gcm".utf8),
            outputByteCount: 32
        )
    }

    /// Seals plaintext, returning the combined nonce + ciphertext + tag blob, or nil on failure.
    static func seal(_ plaintext: Data, with key: SymmetricKey) -> Data? {
        try? AES.GCM.seal(plaintext, using: key).combined
    }

    /// Opens a sealed blob. Returns nil if the key is wrong or the data is not a valid sealed box -
    /// which is exactly how a pairing-code mismatch surfaces.
    static func open(_ sealed: Data, with key: SymmetricKey) -> Data? {
        guard let box = try? AES.GCM.SealedBox(combined: sealed) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }

    /// A fresh 6-digit pairing code.
    static func randomPairingCode() -> String {
        (0..<6).map { _ in String(Int.random(in: 0...9)) }.joined()
    }
}
