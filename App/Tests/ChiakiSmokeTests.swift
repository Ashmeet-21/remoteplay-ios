import XCTest
import CChiaki
@testable import RemotePlay

/// Runs in the iOS simulator on CI. Proves the xcframework links and works:
/// libchiaki itself, OpenSSL (random, base64 path), and the internet-play code
/// (curl + json-c + libevent + miniupnpc are pulled in by the hole-punch symbol).
final class ChiakiSmokeTests: XCTestCase {
    func testLibInit() throws {
        if case .failure(let error) = ChiakiCore.initialize() { XCTFail("init: \(error)") }
    }

    func testCryptoRandom() throws {
        let a = try XCTUnwrap(ChiakiCore.secureRandom(count: 32))
        let b = try XCTUnwrap(ChiakiCore.secureRandom(count: 32))
        XCTAssertEqual(a.count, 32)
        XCTAssertNotEqual(a, b)
    }

    func testBase64RoundTrip() throws {
        let input: [UInt8] = Array("remote play".utf8)
        var encoded = [CChar](repeating: 0, count: 64)
        XCTAssertEqual(chiaki_base64_encode(input, input.count, &encoded, encoded.count), CHIAKI_ERR_SUCCESS)
        XCTAssertEqual(String(cString: encoded), "cmVtb3RlIHBsYXk=")

        var decoded = [UInt8](repeating: 0, count: 64)
        var size = decoded.count
        XCTAssertEqual(chiaki_base64_decode(encoded, strlen(encoded), &decoded, &size), CHIAKI_ERR_SUCCESS)
        XCTAssertEqual(Array(decoded.prefix(size)), input)
    }

    func testErrorStrings() {
        XCTAssertFalse(ChiakiError(CHIAKI_ERR_TIMEOUT).description.isEmpty)
    }

    func testInternetPlayCodeIsLinked() {
        // Taking the function's address forces the linker to resolve the whole hole-punch stack.
        let fn = chiaki_holepunch_session_init
        XCTAssertNotNil(unsafeBitCast(fn, to: UnsafeRawPointer.self))
    }
}
