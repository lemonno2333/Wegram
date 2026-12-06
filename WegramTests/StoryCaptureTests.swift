import XCTest
import AVFoundation
import ImageIO
import CoreImage
@testable import Wegram

@MainActor
final class StoryCaptureTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func photo(size: CGSize = CGSize(width: 40, height: 20)) throws -> URL {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.red.setFill(); context.fill(CGRect(origin: .zero, size: size))
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2))
        }
        let url = directory.appendingPathComponent("photo.png")
        try XCTUnwrap(image.pngData()).write(to: url)
        return url
    }
    func testProtectionUsesServerPermissionIncludingMissingPermission() throws {
        var raw: [String: Any] = ["id": 1, "poster_chat_id": 5]
        XCTAssertTrue(try XCTUnwrap(StoryItem.parse(raw)).requiresCaptureProtection)
        raw["can_be_forwarded"] = false
        XCTAssertTrue(try XCTUnwrap(StoryItem.parse(raw)).requiresCaptureProtection)
        raw["can_be_forwarded"] = true
        XCTAssertFalse(try XCTUnwrap(StoryItem.parse(raw)).requiresCaptureProtection)
    }
    func testPhotoProducesRealProtectedSurfaceFrameWithCorrectPixels() throws {
        let url = try photo()
        let before = try Data(contentsOf: url)
        let frame = try XCTUnwrap(StoryProtectedFrame.photo(at: url))
        let buffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(frame))
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), 40)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), 20)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        XCTAssertGreaterThan(bytes[2], 240, "Top of image must stay red")
        XCTAssertLessThan(bytes[0], 15)
        let bottom = CVPixelBufferGetBytesPerRow(buffer) * 19
        XCTAssertGreaterThan(bytes[bottom], 240, "Bottom of image must stay blue")
        XCTAssertEqual(try Data(contentsOf: url), before)
    }
    func testDecodeRespectsExifRotationAndLimitsSize() throws {
        let url = try photo(size: CGSize(width: 3000, height: 1500))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let rotatedURL = directory.appendingPathComponent("rotated.jpg")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(rotatedURL as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let sample = try XCTUnwrap(StoryProtectedFrame.photo(at: rotatedURL))
        let buffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), 1280)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), 2560)
    }
    func testVideoTrackRotationKeepsPixelOrientation() throws {
        let sample = try XCTUnwrap(StoryProtectedFrame.photo(at: photo()))
        let source = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 20, ty: 0)
        let buffer = try XCTUnwrap(StoryProtectedFrame.orient(source, transform: rotation, context: CIContext()))
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), 20)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), 40)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer) * 20
        XCTAssertGreaterThan(bytes[row + 2 * 4], 240, "Clockwise rotation places blue on the left")
        XCTAssertGreaterThan(bytes[row + 17 * 4 + 2], 240, "Clockwise rotation places red on the right")
    }
    func testInitiallyPausedProtectedVideoStillDisplaysFirstFrame() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        let view = StoryProtectedMediaView()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController(); controller.view = view
        window.rootViewController = controller; window.isHidden = false
        defer { window.isHidden = true; view.stop() }
        view.load(url: url, isVideo: true)
        view.updatePlayback(paused: true, obscured: false)
        let deadline = Date().addingTimeInterval(8)
        while view.displayLayer.status != .rendering && Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(view.displayLayer.status, .rendering)
        XCTAssertEqual(view.player?.rate, 0)
    }
    func testInvalidPhotoNeverCreatesUnprotectedFallback() throws {
        let url = directory.appendingPathComponent("broken.jpg")
        try Data("invalid".utf8).write(to: url)
        XCTAssertNil(StoryProtectedFrame.photo(at: url))
    }
    func testFailedVideoStaysStoppedAcrossPlaybackUpdates() async throws {
        let url = directory.appendingPathComponent("invalid.mp4")
        try Data([0, 1, 2]).write(to: url)
        let view = StoryProtectedMediaView()
        view.load(url: url, isVideo: true)
        view.updatePlayback(paused: false, obscured: false)
        let deadline = Date().addingTimeInterval(5)
        while view.accessibilityLabel != "无法加载此动态，请重新打开" && Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(view.accessibilityLabel, "无法加载此动态，请重新打开")
        view.updatePlayback(paused: false, obscured: false)
        XCTAssertNil(view.player)
        XCTAssertNotEqual(view.displayLayer.status, .rendering)
        XCTAssertTrue(view.displayLayer.preventsCapture)
        view.stop()
    }
    func testSurfaceProtectionIsEnabledBeforeAnyMediaAndObscuringHidesIt() {
        let view = StoryProtectedMediaView()
        XCTAssertTrue(view.displayLayer.preventsCapture)
        XCTAssertEqual(view.displayLayer.videoGravity, .resizeAspect)
        view.updatePlayback(paused: true, obscured: true)
        XCTAssertTrue(view.displayLayer.isHidden)
        view.updatePlayback(paused: true, obscured: false)
        XCTAssertFalse(view.displayLayer.isHidden)
        XCTAssertTrue(view.displayLayer.preventsCapture)
    }
    func testProtectedVideoLoadsFramesPausesAndReleasesPlayer() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        let view = StoryProtectedMediaView()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController(); controller.view = view
        window.rootViewController = controller; window.isHidden = false
        defer { window.isHidden = true; view.stop() }
        view.load(url: url, isVideo: true)
        view.updatePlayback(paused: false, obscured: false)
        let deadline = Date().addingTimeInterval(8)
        while view.displayLayer.status != .rendering && Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(view.player)
        XCTAssertEqual(view.displayLayer.status, .rendering, "Video must reach the protected surface; player=\(String(describing: view.player?.currentItem?.status)), error=\(String(describing: view.player?.currentItem?.error)), surface=\(String(describing: view.displayLayer.error))")
        view.updatePlayback(paused: true, obscured: false)
        XCTAssertEqual(view.player?.rate, 0)
        view.updatePlayback(paused: false, obscured: true)
        XCTAssertEqual(view.player?.rate, 0)
        XCTAssertTrue(view.displayLayer.isHidden)
        view.stop()
        XCTAssertNil(view.player)
        XCTAssertTrue(view.displayLayer.preventsCapture)
    }
    func testChangingSourceCannotLeaveOldVideoPlaying() async throws {
        let video = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        let view = StoryProtectedMediaView()
        view.load(url: video, isVideo: true)
        view.updatePlayback(paused: false, obscured: false)
        let deadline = Date().addingTimeInterval(8)
        while view.player == nil && Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        let oldPlayer = try XCTUnwrap(view.player)
        view.load(url: try photo(), isVideo: false)
        XCTAssertEqual(oldPlayer.rate, 0)
        XCTAssertNil(oldPlayer.currentItem)
        XCTAssertNil(view.player)
        view.stop()
    }
}
