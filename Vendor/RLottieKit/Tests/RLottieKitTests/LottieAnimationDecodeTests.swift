import XCTest
@testable import RLottieKit
import CoreGraphics

final class LottieAnimationDecodeTests: XCTestCase {
    func testValidTgsLoads() throws {
        let url = Bundle.module.url(forResource: "tiny", withExtension: "tgs")!
        let animation = try XCTUnwrap(LottieAnimation(tgsFileURL: url))
        XCTAssertEqual(animation.dimensions, CGSize(width: 100, height: 100))
        XCTAssertEqual(animation.frameRate, 30)
        XCTAssertEqual(animation.frameCount, 30)
        XCTAssertEqual(animation.duration, 1.0, accuracy: 0.0001)
    }

    func testRandomBytesReturnsNil() throws {
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("bogus-\(UUID().uuidString).tgs")
        let bogus = Data((0..<256).map { _ in UInt8.random(in: 0...255) })
        try bogus.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(LottieAnimation(tgsFileURL: url))
    }

    func testRawJsonReturnsNil() throws {
        // We accept TGS (gzipped) only — raw JSON should fail the gunzip step.
        let url = Bundle.module.url(forResource: "tiny", withExtension: "json")!
        XCTAssertNil(LottieAnimation(tgsFileURL: url))
    }

    func testRenderFrameProducesNonEmptyImage() throws {
        let url = Bundle.module.url(forResource: "tiny", withExtension: "tgs")!
        let animation = try XCTUnwrap(LottieAnimation(tgsFileURL: url))
        let image = animation.renderFrame(index: 0, size: CGSize(width: 32, height: 32), scale: 1.0)
        XCTAssertNotNil(image)
        XCTAssertEqual(image?.width, 32)
        XCTAssertEqual(image?.height, 32)
    }

    func testConcurrentRenderingDoesNotCorruptRlottieState() throws {
        // tiny.tgs has no layers, so use a stroked shape: it exercises the shared
        // rlottie rasterizer/outline buffers that concurrent players used to corrupt.
        let url = Bundle.module.url(forResource: "stroked", withExtension: "tgs")!
        let animations = try (0..<8).map { _ in try XCTUnwrap(LottieAnimation(tgsFileURL: url)) }
        XCTAssertEqual(animations[0].frameCount, 30)
        let iterations = 400
        let lock = NSLock()
        var rendered = 0
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "RLottieKitTests.concurrent", attributes: .concurrent)
        for animation in animations {
            group.enter()
            queue.async {
                defer { group.leave() }
                for index in 0..<iterations {
                    let image = animation.renderFrame(
                        index: index % animation.frameCount,
                        size: CGSize(width: 160, height: 160),
                        scale: 1.0
                    )
                    if image != nil {
                        lock.lock()
                        rendered += 1
                        lock.unlock()
                    }
                }
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 120), .success)
        XCTAssertEqual(rendered, animations.count * iterations)
    }
}
