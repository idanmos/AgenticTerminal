import Foundation
import CommonCrypto
import CryptoKit

/// End-to-end encryption for the remote-control channel.
///
/// Pairing uses an **authenticated ephemeral ECDH** (Curve25519) exchange: the Mac and the phone
/// each generate a one-time key pair, exchange public keys, and derive a shared secret neither a
/// passive eavesdropper nor anyone holding only the pairing code can reproduce. The 6-digit code is
/// folded into the key-derivation salt (after a slow PBKDF2 stretch) so BOTH the ECDH secret and the
/// code are required to derive the AES-256-GCM session key. This gives forward secrecy with respect
/// to the code: recovering the code later does not decrypt recorded traffic, because the session key
/// depends on ephemeral private keys that are never transmitted.
///
/// Residual limit (interim, below a full PAKE): an active man-in-the-middle present *at pairing time*
/// can still attack that single pairing via online code guesses; `RemoteControlServer` rate-limits
/// and expires those. Once paired, both sides store the random ECDH-derived session key (never the
/// code), so a later code recovery is worthless. The Watch inherits the key from the iPhone, so the
/// relay only ever forwards ciphertext.
enum RemoteCrypto {
    private static let hkdfInfo = Data("AgenticTerminal.session.v2".utf8)
    /// PBKDF2 rounds applied to the low-entropy code, to make each online guess non-trivial.
    private static let codeIterations: UInt32 = 200_000

    typealias EphemeralPrivateKey = Curve25519.KeyAgreement.PrivateKey

    /// A fresh one-time key-agreement key pair. The raw public key travels in the clear during pairing.
    static func makeEphemeralKeyPair() -> (privateKey: EphemeralPrivateKey, publicKey: Data) {
        let privateKey = EphemeralPrivateKey()
        return (privateKey, privateKey.publicKey.rawRepresentation)
    }

    /// A random per-pairing salt, exchanged in the clear alongside the Mac's public key.
    static func makePairingSalt(byteCount: Int = 16) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    /// Derives the shared AES-256-GCM session key from the local ephemeral private key, the peer's
    /// ephemeral public key, the pairing code, and the per-pairing salt. Returns nil if the peer's
    /// public key is malformed. Both sides, given the same code + salt, derive an identical key.
    static func deriveSessionKey(
        localPrivateKey: EphemeralPrivateKey,
        peerPublicKey: Data,
        pairingCode: String,
        salt: Data
    ) -> SymmetricKey? {
        guard let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey),
              let sharedSecret = try? localPrivateKey.sharedSecretFromKeyAgreement(with: peerKey) else {
            return nil
        }

        let normalizedCode = String(pairingCode.filter { !$0.isWhitespace })
        let stretchedCode = pbkdf2SHA256(password: normalizedCode, salt: salt, rounds: codeIterations)

        // Salt binds BOTH the random per-pairing salt and the stretched code into the HKDF, so the
        // session key requires the ECDH secret AND the code.
        return sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt + stretchedCode,
            sharedInfo: hkdfInfo,
            outputByteCount: 32
        )
    }

    /// Seals plaintext, returning the combined nonce + ciphertext + tag blob, or nil on failure.
    static func seal(_ plaintext: Data, with key: SymmetricKey) -> Data? {
        try? AES.GCM.seal(plaintext, using: key).combined
    }

    /// Opens a sealed blob. Returns nil if the key is wrong or the data is not a valid sealed box.
    static func open(_ sealed: Data, with key: SymmetricKey) -> Data? {
        guard let box = try? AES.GCM.SealedBox(combined: sealed) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }

    /// A fresh 6-digit pairing code, from the cryptographically secure system RNG.
    static func randomPairingCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<6).map { _ in String(Int.random(in: 0...9, using: &generator)) }.joined()
    }

    // MARK: - Slow code stretch

    private static func pbkdf2SHA256(password: String, salt: Data, rounds: UInt32) -> Data {
        let passwordBytes = Array(password.utf8)
        var derived = [UInt8](repeating: 0, count: 32)

        let status = derived.withUnsafeMutableBufferPointer { derivedBuffer in
            salt.withUnsafeBytes { saltBuffer in
                passwordBytes.withUnsafeBytes { passwordRaw in
                    let passwordBuffer = passwordRaw.bindMemory(to: CChar.self)
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.baseAddress, passwordBuffer.count,
                        saltBuffer.bindMemory(to: UInt8.self).baseAddress, saltBuffer.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        rounds,
                        derivedBuffer.baseAddress, derivedBuffer.count
                    )
                }
            }
        }

        // On the vanishingly unlikely PBKDF2 failure, fall back to a plain hash of the inputs rather
        // than returning zeros (which would weaken the salt). Both sides compute this identically.
        guard status == kCCSuccess else {
            return Data(SHA256.hash(data: Data(passwordBytes) + salt))
        }
        return Data(derived)
    }
}
