import XCTest
import CryptoKit
@testable import AgenticTerminal

/// Covers the security-critical core of remote pairing: key derivation, the seal/open round-trip,
/// the proof-token handshake that rejects a wrong code, and the transport frame codec.
final class RemoteCryptoTests: XCTestCase {
    func testDeriveKeyIsDeterministicAndWhitespaceInsensitive() {
        // The same code (with or without the display grouping) must derive the same key. We prove
        // key equality behaviorally: seal with one, open with the other.
        let grouped = RemoteCrypto.deriveKey(pairingCode: "482 917")
        let plain = RemoteCrypto.deriveKey(pairingCode: "482917")

        let sealed = RemoteCrypto.seal(Data("hello".utf8), with: grouped)
        XCTAssertNotNil(sealed)
        XCTAssertEqual(RemoteCrypto.open(sealed!, with: plain), Data("hello".utf8))
    }

    func testSealOpenRoundTrip() {
        let key = RemoteCrypto.deriveKey(pairingCode: "123456")
        let payload = Data("a remote command".utf8)
        let sealed = RemoteCrypto.seal(payload, with: key)
        XCTAssertNotNil(sealed)
        XCTAssertNotEqual(sealed, payload, "sealed blob must not be the plaintext")
        XCTAssertEqual(RemoteCrypto.open(sealed!, with: key), payload)
    }

    func testWrongKeyFailsToOpen() {
        let right = RemoteCrypto.deriveKey(pairingCode: "111111")
        let wrong = RemoteCrypto.deriveKey(pairingCode: "222222")
        let sealed = RemoteCrypto.seal(Data("secret".utf8), with: right)!
        XCTAssertNil(RemoteCrypto.open(sealed, with: wrong),
                     "a different code must not be able to open the box")
    }

    func testOpeningGarbageReturnsNil() {
        let key = RemoteCrypto.deriveKey(pairingCode: "654321")
        XCTAssertNil(RemoteCrypto.open(Data("not a sealed box".utf8), with: key))
    }

    /// The handshake: the phone seals the proof token with the candidate key; the Mac opens it with
    /// the key derived from the code it is showing. Right code -> token recovered; wrong code -> nil.
    func testPairingProofHandshake() {
        let displayedCode = "739204"
        let macKey = RemoteCrypto.deriveKey(pairingCode: displayedCode)

        // Phone enters the correct code.
        let phoneKeyOK = RemoteCrypto.deriveKey(pairingCode: displayedCode)
        let proofOK = RemoteCrypto.seal(RemoteControlProtocol.pairingProof, with: phoneKeyOK)!
        XCTAssertEqual(RemoteCrypto.open(proofOK, with: macKey), RemoteControlProtocol.pairingProof)

        // Phone enters a wrong code.
        let phoneKeyBad = RemoteCrypto.deriveKey(pairingCode: "000000")
        let proofBad = RemoteCrypto.seal(RemoteControlProtocol.pairingProof, with: phoneKeyBad)!
        XCTAssertNil(RemoteCrypto.open(proofBad, with: macKey))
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

        let pairing = RemoteFrame.pairing(.codeRequired(macID: "mac-1", macName: "Studio"))
        let decodedPairing = try decoder.decode(RemoteFrame.self, from: encoder.encode(pairing))
        XCTAssertEqual(decodedPairing, pairing)

        let blob = Data([0x01, 0x02, 0x03, 0xFF])
        let data = RemoteFrame.data(blob)
        let decodedData = try decoder.decode(RemoteFrame.self, from: encoder.encode(data))
        XCTAssertEqual(decodedData, data)
    }
}
