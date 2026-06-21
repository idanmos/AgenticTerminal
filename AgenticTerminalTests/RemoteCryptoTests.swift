import XCTest
import CryptoKit
@testable import AgenticTerminal

/// Covers the security-critical core of remote pairing: the authenticated ephemeral-ECDH session-key
/// derivation, the seal/open round-trip, the proof-token handshake that rejects a wrong code, forward
/// secrecy w.r.t. the code, and the transport frame codec.
final class RemoteCryptoTests: XCTestCase {
    /// Drives both sides of the ECDH handshake for a given code/salt and returns the two derived keys.
    private func handshake(
        code: String,
        phoneCode: String? = nil,
        salt: Data = RemoteCrypto.makePairingSalt()
    ) -> (mac: SymmetricKey, phone: SymmetricKey)? {
        let mac = RemoteCrypto.makeEphemeralKeyPair()
        let phone = RemoteCrypto.makeEphemeralKeyPair()
        guard let macKey = RemoteCrypto.deriveSessionKey(
            localPrivateKey: mac.privateKey, peerPublicKey: phone.publicKey, pairingCode: code, salt: salt
        ), let phoneKey = RemoteCrypto.deriveSessionKey(
            localPrivateKey: phone.privateKey, peerPublicKey: mac.publicKey, pairingCode: phoneCode ?? code, salt: salt
        ) else { return nil }
        return (macKey, phoneKey)
    }

    func testBothSidesDeriveTheSameSessionKey() throws {
        let keys = try XCTUnwrap(handshake(code: "482917"))
        // Prove key equality behaviorally: seal with one side, open with the other.
        let sealed = try XCTUnwrap(RemoteCrypto.seal(Data("hello".utf8), with: keys.mac))
        XCTAssertEqual(RemoteCrypto.open(sealed, with: keys.phone), Data("hello".utf8))
    }

    func testWhitespaceInCodeIsIgnored() throws {
        // "482 917" and "482917" must produce the same session key for a given handshake.
        let salt = RemoteCrypto.makePairingSalt()
        let mac = RemoteCrypto.makeEphemeralKeyPair()
        let phone = RemoteCrypto.makeEphemeralKeyPair()
        let macKey = try XCTUnwrap(RemoteCrypto.deriveSessionKey(
            localPrivateKey: mac.privateKey, peerPublicKey: phone.publicKey, pairingCode: "482 917", salt: salt))
        let phoneKey = try XCTUnwrap(RemoteCrypto.deriveSessionKey(
            localPrivateKey: phone.privateKey, peerPublicKey: mac.publicKey, pairingCode: "482917", salt: salt))
        let sealed = try XCTUnwrap(RemoteCrypto.seal(Data("ok".utf8), with: macKey))
        XCTAssertEqual(RemoteCrypto.open(sealed, with: phoneKey), Data("ok".utf8))
    }

    func testWrongCodeDerivesIncompatibleKeys() throws {
        // Phone enters the wrong code -> a different session key -> the Mac cannot open its proof.
        let keys = try XCTUnwrap(handshake(code: "111111", phoneCode: "222222"))
        let sealed = try XCTUnwrap(RemoteCrypto.seal(Data("secret".utf8), with: keys.mac))
        XCTAssertNil(RemoteCrypto.open(sealed, with: keys.phone),
                     "a different code must yield a key that cannot open the box")
    }

    func testForwardSecrecyWithRespectToTheCode() throws {
        // Two pairings with the SAME code produce DIFFERENT keys, because the ephemeral ECDH keys
        // differ - so recovering the code never reproduces a past session key.
        let first = try XCTUnwrap(handshake(code: "424242"))
        let second = try XCTUnwrap(handshake(code: "424242"))
        let sealed = try XCTUnwrap(RemoteCrypto.seal(Data("a".utf8), with: first.mac))
        XCTAssertNil(RemoteCrypto.open(sealed, with: second.phone),
                     "the same code must not reproduce a prior session key")
    }

    func testSealOpenRoundTrip() throws {
        let keys = try XCTUnwrap(handshake(code: "123456"))
        let payload = Data("a remote command".utf8)
        let sealed = try XCTUnwrap(RemoteCrypto.seal(payload, with: keys.mac))
        XCTAssertNotEqual(sealed, payload, "sealed blob must not be the plaintext")
        XCTAssertEqual(RemoteCrypto.open(sealed, with: keys.phone), payload)
    }

    func testOpeningGarbageReturnsNil() throws {
        let keys = try XCTUnwrap(handshake(code: "654321"))
        XCTAssertNil(RemoteCrypto.open(Data("not a sealed box".utf8), with: keys.mac))
    }

    func testMalformedPeerPublicKeyFailsDerivation() {
        let local = RemoteCrypto.makeEphemeralKeyPair()
        XCTAssertNil(RemoteCrypto.deriveSessionKey(
            localPrivateKey: local.privateKey,
            peerPublicKey: Data([0x00, 0x01, 0x02]), // not a valid Curve25519 public key
            pairingCode: "000000",
            salt: RemoteCrypto.makePairingSalt()
        ))
    }

    /// The full handshake: the phone seals the proof token with the session key it derived; the Mac
    /// opens it with the key it derived from its own private key + the code it is showing.
    func testPairingProofHandshake() throws {
        let salt = RemoteCrypto.makePairingSalt()
        let mac = RemoteCrypto.makeEphemeralKeyPair()
        let phone = RemoteCrypto.makeEphemeralKeyPair()
        let displayedCode = "739204"

        // Phone enters the correct code.
        let phoneKey = try XCTUnwrap(RemoteCrypto.deriveSessionKey(
            localPrivateKey: phone.privateKey, peerPublicKey: mac.publicKey, pairingCode: displayedCode, salt: salt))
        let proof = try XCTUnwrap(RemoteCrypto.seal(RemoteControlProtocol.pairingProof, with: phoneKey))
        let macKey = try XCTUnwrap(RemoteCrypto.deriveSessionKey(
            localPrivateKey: mac.privateKey, peerPublicKey: phone.publicKey, pairingCode: displayedCode, salt: salt))
        XCTAssertEqual(RemoteCrypto.open(proof, with: macKey), RemoteControlProtocol.pairingProof)

        // Phone enters a wrong code -> the Mac's key cannot open the proof.
        let macKeyWrong = try XCTUnwrap(RemoteCrypto.deriveSessionKey(
            localPrivateKey: mac.privateKey, peerPublicKey: phone.publicKey, pairingCode: "000000", salt: salt))
        XCTAssertNil(RemoteCrypto.open(proof, with: macKeyWrong))
    }

    func testRandomPairingCodeIsSixDigits() {
        for _ in 0..<50 {
            let code = RemoteCrypto.randomPairingCode()
            XCTAssertEqual(code.count, 6)
            XCTAssertTrue(code.allSatisfy(\.isNumber))
        }
    }

    func testRemoteFrameCodecRoundTrips() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let pairing = RemoteFrame.pairing(.codeRequired(
            macID: "mac-1", macName: "Studio", ephemeralPublicKey: Data([0xAA, 0xBB]), salt: Data([0x01, 0x02])))
        let decodedPairing = try decoder.decode(RemoteFrame.self, from: encoder.encode(pairing))
        XCTAssertEqual(decodedPairing, pairing)

        let blob = Data([0x01, 0x02, 0x03, 0xFF])
        let data = RemoteFrame.data(blob)
        let decodedData = try decoder.decode(RemoteFrame.self, from: encoder.encode(data))
        XCTAssertEqual(decodedData, data)
    }
}
