import XCTest
@testable import RemotePlay

/// Runs in the iOS simulator on CI. Checks that libchiaki links and works, and tests the
/// app's pure logic (stream parsing, PSN helpers, controller mapping, audio buffer).
final class ChiakiSmokeTests: XCTestCase {
    func testLibInit() throws {
        if case .failure(let error) = ChiakiCore.initialize() { XCTFail("init: \(error)") }
    }

    func testCryptoRandom() throws {
        let a = try XCTUnwrap(ChiakiCore.secureRandom(count: 32))
        let b = try XCTUnwrap(ChiakiCore.secureRandom(count: 32))
        XCTAssertNotEqual(a, b)
    }

    func testBase64() {
        XCTAssertEqual(ChiakiCore.base64(Array("remote play".utf8)), "cmVtb3RlIHBsYXk=")
    }

    func testClientDUID() throws {
        let duid = try XCTUnwrap(ChiakiCore.newClientDUID())
        XCTAssertGreaterThanOrEqual(duid.count, 32)
        XCTAssertNotEqual(duid, ChiakiCore.newClientDUID())
    }

    func testErrorString() {
        XCTAssertFalse(ChiakiError(7).description.isEmpty)
    }
}

final class AnnexBTests: XCTestCase {
    func testSplitMixedStartCodes() {
        // 4-byte SPS, 4-byte PPS, 3-byte IDR slice
        let bytes: [UInt8] = [0, 0, 0, 1, 0x67, 0xAA, 0, 0, 0, 1, 0x68, 0xBB, 0, 0, 1, 0x65, 0x01, 0x02]
        bytes.withUnsafeBytes { raw in
            let nals = AnnexB.split(raw)
            XCTAssertEqual(nals.count, 3)
            XCTAssertEqual(nals.map { AnnexB.type(of: $0, codec: .h264) }, [7, 8, 5])
            XCTAssertEqual(Array(nals[2]), [0x65, 0x01, 0x02])
            XCTAssertTrue(AnnexB.isParameterSet(7, codec: .h264))
            XCTAssertTrue(AnnexB.isKeyframe(5, codec: .h264))
        }
    }

    func testHEVCTypes() {
        let vps: [UInt8] = [0x40, 0x01] // type 32
        vps.withUnsafeBytes { XCTAssertEqual(AnnexB.type(of: $0, codec: .hevc), 32) }
        XCTAssertTrue(AnnexB.isParameterSet(33, codec: .hevc))
        XCTAssertTrue(AnnexB.isKeyframe(19, codec: .hevc))
        XCTAssertFalse(AnnexB.isKeyframe(1, codec: .hevc))
    }
}

final class PSNTests: XCTestCase {
    func testAccountIDLittleEndian() {
        XCTAssertEqual(PSNAuth.accountIDBytes(userID: "258"), [2, 1, 0, 0, 0, 0, 0, 0])
        XCTAssertNil(PSNAuth.accountIDBytes(userID: "abc"))
    }

    func testRedirectCode() {
        let url = URL(string: "https://remoteplay.dl.playstation.net/remoteplay/redirect?code=ABC123&cid=x")!
        XCTAssertEqual(PSNAuth.code(fromRedirect: url), "ABC123")
        XCTAssertNil(PSNAuth.code(fromRedirect: URL(string: "https://example.com/?code=1")!))
    }

    func testLoginURLEncodesScope() {
        let s = PSNAuth.loginURL(duid: "abcd").absoluteString
        XCTAssertTrue(s.contains("duid=abcd"))
        XCTAssertFalse(s.contains(" "))
    }

    func testFormEncode() {
        XCTAssertEqual(PSNAuth.formEncode(["b": "x y", "a": "1&2"]), "a=1%262&b=x%20y")
    }
}

final class InputTests: XCTestCase {
    func testAxisScaling() {
        XCTAssertEqual(GamepadInput.axis(1), 32767)
        XCTAssertEqual(GamepadInput.axis(-1), -32767)
        XCTAssertEqual(GamepadInput.axis(2), 32767)
        XCTAssertEqual(GamepadInput.axis(0), 0)
    }
}

final class AudioRingTests: XCTestCase {
    func testPrimesThenPlays() {
        let ring = PCMRing(capacity: 100, target: 4, max: 50)
        var out: [Float] = []
        ring.read(frames: 2, channels: 1) { _, _, v in out.append(v) }
        XCTAssertEqual(out, [0, 0]) // not primed yet: silence
        let samples: [Int16] = [16384, 16384, 16384, 16384]
        samples.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 4) }
        out = []
        ring.read(frames: 2, channels: 1) { _, _, v in out.append(v) }
        XCTAssertEqual(out, [0.5, 0.5])
        XCTAssertEqual(ring.count, 2)
    }

    func testDropsWhenTooFarBehind() {
        let ring = PCMRing(capacity: 100, target: 10, max: 20)
        let samples = [Int16](repeating: 1, count: 30)
        samples.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 30) }
        XCTAssertEqual(ring.count, 10) // trimmed back to the target
    }

    func testUnderrunCounted() {
        let ring = PCMRing(capacity: 100, target: 2, max: 50)
        let samples: [Int16] = [1, 1]
        samples.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: 2) }
        ring.read(frames: 4, channels: 1) { _, _, _ in }
        XCTAssertEqual(ring.underruns, 1)
    }
}

final class LogRedactionTests: XCTestCase {
    func testKnownSecretRemoved() {
        let out = Log.redact("token is abcDEF123456789 ok", secrets: ["abcDEF123456789"])
        XCTAssertFalse(out.contains("abcDEF123456789"))
    }

    func testPatterns() {
        let msg = "Authorization: Bearer eyJhbGciOi.payload.sig RP-Registkey: 0123456789abcdef0123456789abcdef access_token=SECRETVALUE1"
        let out = Log.redact(msg, secrets: [])
        XCTAssertFalse(out.contains("eyJhbGciOi"))
        XCTAssertFalse(out.contains("0123456789abcdef0123456789abcdef"))
        XCTAssertFalse(out.contains("SECRETVALUE1"))
        XCTAssertTrue(out.contains("Authorization"))
    }

    func testNormalLinesUntouched() {
        let msg = "stats fps 60 video 14.8 Mbps rtt 310 ms loss 2.1%"
        XCTAssertEqual(Log.redact(msg, secrets: []), msg)
    }
}

final class ReconnectPolicyTests: XCTestCase {
    func testBackoffThenGiveUp() {
        XCTAssertEqual(ReconnectPolicy.delay(attempt: 0, everStreamed: true), 2)
        XCTAssertEqual(ReconnectPolicy.delay(attempt: 2, everStreamed: true), 10)
        XCTAssertNil(ReconnectPolicy.delay(attempt: 3, everStreamed: true))
    }

    func testNoRetryIfNeverStreamed() {
        XCTAssertNil(ReconnectPolicy.delay(attempt: 0, everStreamed: false))
    }
}

final class PSNErrorTests: XCTestCase {
    func testRejectedStatuses() {
        XCTAssertTrue(PSNAuthError.http(400).isRejected)
        XCTAssertTrue(PSNAuthError.http(401).isRejected)
        XCTAssertFalse(PSNAuthError.http(503).isRejected)
        XCTAssertFalse(PSNAuthError.badResponse("x").isRejected)
    }
}

final class SettingsTests: XCTestCase {
    func testPresetApplies() {
        var s = StreamSettings()
        s.apply(.normal)
        XCTAssertEqual([s.width, s.height, s.fps, s.bitrateKbps], [1280, 720, 60, 10000])
        s.apply(.advanced)
        XCTAssertEqual(s.bitrateKbps, 10000) // advanced keeps values
    }

    func testDefaultIsLongDistance() {
        let s = StreamSettings()
        XCTAssertEqual(s.preset, .longDistance)
        XCTAssertEqual([s.width, s.height, s.fps, s.bitrateKbps], [1920, 1080, 60, 15000])
        XCTAssertEqual(s.audioBufferMs.target, 100)
    }

    func testAutoBitrateFollowsResolution() {
        var s = StreamSettings()
        s.bitrateMode = .auto
        s.resolution = .p540
        XCTAssertEqual(s.bitrateKbps, 6000)
        XCTAssertEqual(s.width, 960)
    }

    func testLatencyModesOrdered() {
        let targets = LatencyMode.allCases.map { $0.audioBuffer.target }
        XCTAssertEqual(targets, targets.sorted()) // competition smallest ... normal largest
    }

    func testOldSettingsKeepWhatTheyCan() throws {
        let old = #"{"fps":30,"hevc":false,"debugLog":true,"width":1280}"#
        let s = try JSONDecoder().decode(StreamSettings.self, from: Data(old.utf8))
        XCTAssertEqual(s.fps, 30)
        XCTAssertFalse(s.hevc)
        XCTAssertTrue(s.debugLog)
        XCTAssertEqual(s.resolution, .p1080) // missing -> default
    }
}

final class ChordTests: XCTestCase {
    // Button bits as in rp_session.h (the test target doesn't see the C names)
    let cross: UInt32 = 1 << 0, l3: UInt32 = 1 << 10, options: UInt32 = 1 << 12, ps: UInt32 = 1 << 15
    var chords: [GamepadInput.Chord] { [.init(a: l3, b: options, action: .psButton)] }

    func testChordBecomesPSButton() {
        let (b, fired) = GamepadInput.applyChords(l3 | options | cross, chords)
        XCTAssertEqual(b, ps | cross)
        XCTAssertEqual(fired, [.psButton])
    }

    func testSingleButtonPassesThrough() {
        let (b, fired) = GamepadInput.applyChords(l3, chords)
        XCTAssertEqual(b, l3)
        XCTAssertTrue(fired.isEmpty)
    }
}

final class RumbleMixTests: XCTestCase {
    func testMix() {
        XCTAssertEqual(ControllerFeedback.mix(left: 0, right: 0).0, 0)
        XCTAssertEqual(ControllerFeedback.mix(left: 255, right: 0).0, 1)
        XCTAssertLessThan(ControllerFeedback.mix(left: 200, right: 0).1, 0)   // heavy motor = duller
        XCTAssertGreaterThan(ControllerFeedback.mix(left: 0, right: 200).1, 0) // light motor = sharper
    }
}

final class CloudCatalogTests: XCTestCase {
    func testDecodesCatalog() throws {
        let json = #"{"schemaVersion":14,"total":1,"nativeMode":true,"settledLocale":"en-CA","games":[{"name":"Game","streamServiceType":"pscloud","streamIdentifier":"ID1","isOwned":true,"streamingSupported":true,"isPlayable":true,"platform":"ps5"}]}"#
        let c = try JSONDecoder().decode(CloudCatalog.self, from: Data(json.utf8))
        XCTAssertEqual(c.games.count, 1)
        XCTAssertEqual(c.games[0].service, "pscloud")
        XCTAssertTrue(c.games[0].canStream)
        XCTAssertEqual(c.games[0].platformLabel, "PS5")
    }

    func testPremiumMessage() {
        XCTAssertTrue(PSCloud.friendly("error PS_PLUS_SUBSCRIPTION_REQUIRED", code: 1).contains("Premium"))
    }
}

final class MoonlightLinkTests: XCTestCase {
    func testMoonlightOpusOpenSSLLinkTogether() {
        XCTAssertEqual(SteamCore.probe(), 0)
    }
}

final class SunshinePairingTests: XCTestCase {
    func testPairingKeyIsFirst16BytesOfSHA256OfSaltThenPIN() {
        let salt = Data(repeating: 0xAB, count: 16)
        let key = SunshineCrypto.pairingKey(salt: salt, pin: "1234")
        XCTAssertEqual(key.count, 16)
        XCTAssertEqual(key, SunshineCrypto.sha256(salt + Data("1234".utf8)).prefix(16))
    }

    func testSHA256KnownValue() {
        XCTAssertEqual(SunshineCrypto.hex(SunshineCrypto.sha256(Data("abc".utf8))),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testAESECBKnownValueAndRoundTrip() {
        // FIPS-197 appendix C.1 vector
        let key = SunshineCrypto.unhex("000102030405060708090a0b0c0d0e0f")!
        let plain = SunshineCrypto.unhex("00112233445566778899aabbccddeeff")!
        let enc = SunshineCrypto.aes(plain, key: key, encrypt: true)!
        XCTAssertEqual(SunshineCrypto.hex(enc), "69c4e0d86a7b0430d8cdb78070b4c55a")
        XCTAssertEqual(SunshineCrypto.aes(enc, key: key, encrypt: false), plain)
        XCTAssertNil(SunshineCrypto.aes(Data(count: 15), key: key, encrypt: true))
    }

    func testIdentitySignVerifyAndCertificate() {
        let id = SunshineIdentity.make()!
        let certPEM = id.certPEM, keyPEM = id.keyPEM
        XCTAssertTrue(certPEM.hasPrefix("-----BEGIN CERTIFICATE-----"))
        XCTAssertNotNil(id.secIdentity()) // PKCS#12 imports as an iOS TLS identity

        let msg = SunshineCrypto.random(16)
        let sig = SunshineCrypto.sign(msg, keyPEM: keyPEM)!
        XCTAssertEqual(sig.count, 256) // RSA-2048
        XCTAssertTrue(SunshineCrypto.verify(msg, signature: sig, certPEM: certPEM))
        XCTAssertFalse(SunshineCrypto.verify(SunshineCrypto.random(16), signature: sig, certPEM: certPEM))
        XCTAssertEqual(SunshineCrypto.certSignature(certPEM)?.count, 256)
        XCTAssertNotNil(SunshineCrypto.certDER(certPEM))
    }

    func testHexRoundTripAndPIN() {
        let d = Data([0x00, 0x7f, 0xff, 0x10])
        XCTAssertEqual(SunshineCrypto.unhex(SunshineCrypto.hex(d)), d)
        XCTAssertNil(SunshineCrypto.unhex("abc"))
        XCTAssertEqual(SunshineClient.newPIN().count, 4)
    }

    func testGameStreamXMLParsing() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <root status_code="200"><App><AppTitle>Desktop</AppTitle><ID>1</ID></App>\
        <App><AppTitle>Steam Big Picture</AppTitle><ID>2</ID></App></root>
        """
        let x = GameStreamXML(Data(xml.utf8))
        XCTAssertEqual(x.status, 200)
        XCTAssertEqual(x["AppTitle"], "Desktop")
        XCTAssertEqual(x.items.filter { $0.0 == "ID" }.count, 2)
        let bad = GameStreamXML(Data(#"<root status_code="401" status_message="The client is not authorized"/>"#.utf8))
        XCTAssertEqual(bad.status, 401)
        XCTAssertEqual(bad.statusMessage, "The client is not authorized")
    }
}

final class SteamInputTests: XCTestCase {
    func testPlayStationButtonsMapToMoonlightFlags() {
        XCTAssertEqual(SteamInput.buttons(1 << 0), 0x1000)        // cross -> A
        XCTAssertEqual(SteamInput.buttons(1 << 3), 0x8000)        // triangle -> Y
        XCTAssertEqual(SteamInput.buttons(1 << 15), 0x0400)       // PS -> guide (Steam button)
        XCTAssertEqual(SteamInput.buttons(1 << 12 | 1 << 13), 0x0010 | 0x0020) // options + share -> start + back
        XCTAssertEqual(SteamInput.buttons(1 << 6 | 1 << 7), 0x0001 | 0x0002)   // up + down
        XCTAssertEqual(SteamInput.buttons(0), 0)
    }

    func testStickYIsFlippedForMoonlight() {
        XCTAssertEqual(SteamInput.flipY(32767), -32767)
        XCTAssertEqual(SteamInput.flipY(-32767), 32767)
        XCTAssertEqual(SteamInput.flipY(.min), .max)
        XCTAssertEqual(SteamInput.flipY(0), 0)
    }
}

final class WeakConnectionTests: XCTestCase {
    func testWeakWhenLossAboveModeLimitOrDelayVeryHigh() {
        XCTAssertFalse(StreamSession.isWeak(loss: 0.01, rttMs: 180, maxLoss: 0.05))  // Canada-India normal
        XCTAssertTrue(StreamSession.isWeak(loss: 0.06, rttMs: 180, maxLoss: 0.05))
        XCTAssertTrue(StreamSession.isWeak(loss: 0.0, rttMs: 350, maxLoss: 0.05))
    }
}
