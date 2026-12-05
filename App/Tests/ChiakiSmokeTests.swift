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
        s.apply(.custom)
        XCTAssertEqual(s.bitrateKbps, 10000) // custom keeps values
    }

    func testLatencyModesOrdered() {
        let targets = LatencyMode.allCases.map { $0.audioBuffer.target }
        XCTAssertEqual(targets, targets.sorted()) // competition smallest ... balanced largest
    }

    func testOldSettingsFallBackToDefaults() {
        let old = #"{"width":1280,"height":720,"fps":60,"bitrateKbps":8000,"hevc":true,"packetLossMax":0.05,"debugLog":false}"#
        XCTAssertNil(try? JSONDecoder().decode(StreamSettings.self, from: Data(old.utf8)))
        // load() then returns defaults instead of crashing
    }
}
