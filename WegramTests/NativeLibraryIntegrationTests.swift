import XCTest
import Darwin
import TgVoipFramework

final class NativeLibraryIntegrationTests: XCTestCase {
    func testVoipIsADynamicFrameworkWithPrivateThirdPartySymbols() throws {
        let bundle = Bundle(for: OngoingCallThreadLocalContextWebrtc.self)
        XCTAssertEqual(bundle.bundleIdentifier, "com.leo.wegram.TgVoipFramework")
        let executable = try XCTUnwrap(bundle.executableURL)
        let handle = try XCTUnwrap(dlopen(executable.path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST))
        defer { dlclose(handle) }
        // These incompatible ABIs must never resolve through VoIP for TDLib/SQLCipher.
        for symbol in ["EVP_CIPHER_CTX_new", "CRYPTO_malloc", "OPENSSL_malloc", "SSL_new",
                       "avcodec_open2", "opus_encoder_create", "vpx_codec_decode"] {
            XCTAssertNil(dlsym(handle, symbol), "VoIP must keep \(symbol) private")
        }
    }
}
