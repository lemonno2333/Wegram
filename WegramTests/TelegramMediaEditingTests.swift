import XCTest
import UIKit
import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
@testable import Wegram

@MainActor final class TelegramMediaEditingTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("media-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func image() -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 160, height: 100), format: format).image { _ in
            UIColor.red.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 80, height: 100))
            UIColor.blue.setFill(); UIRectFill(CGRect(x: 80, y: 0, width: 80, height: 100))
        }
    }
    func testFullCropViewportPreservesOriginalImageFit() {
        let frame = MediaCropViewport.imageFrame(imageSize: CGSize(width: 160, height: 100),
                                                canvasSize: CGSize(width: 400, height: 600), viewport: MediaCropViewport.full)
        XCTAssertEqual(frame.minX, 26, accuracy: 0.001)
        XCTAssertEqual(frame.width, 348, accuracy: 0.001)
        XCTAssertEqual(frame.height, 217.5, accuracy: 0.001)
        XCTAssertEqual(frame.midY, 300, accuracy: 0.001)
    }

    func testCropViewportCentersAndFitsSelectionWithoutDistortion() {
        let selections = [CGRect(x: 0, y: 0, width: 0.6, height: 0.6),
                          CGRect(x: 0.45, y: 0.15, width: 0.5, height: 0.7),
                          CGRect(x: 0.9, y: 0, width: 0.01, height: 1),
                          CGRect(x: 0, y: 0.8, width: 1, height: 0.02)]
        for image in [CGSize(width: 160, height: 100), CGSize(width: 100, height: 160)] {
            for canvas in [CGSize(width: 400, height: 600), CGSize(width: 600, height: 300)] {
                for selected in selections {
                    let frame = MediaCropViewport.imageFrame(imageSize: image, canvasSize: canvas, viewport: selected)
                    let displayed = CGRect(x: frame.minX + selected.minX * frame.width,
                                           y: frame.minY + selected.minY * frame.height,
                                           width: selected.width * frame.width, height: selected.height * frame.height)
                    XCTAssertEqual(displayed.midX, canvas.width / 2, accuracy: 0.001)
                    XCTAssertEqual(displayed.midY, canvas.height / 2, accuracy: 0.001)
                    XCTAssertLessThanOrEqual(displayed.width, canvas.width - 52 + 0.001)
                    XCTAssertLessThanOrEqual(displayed.height, canvas.height - 52 + 0.001)
                    XCTAssertEqual(max(displayed.width / (canvas.width - 52), displayed.height / (canvas.height - 52)), 1, accuracy: 0.001)
                    XCTAssertEqual(frame.width / image.width, frame.height / image.height, accuracy: 0.001)
                }
            }
        }
    }

    func testCropViewportAllowsSecondAdjustmentInOriginalImageCoordinates() {
        let image = CGSize(width: 160, height: 100), canvas = CGSize(width: 400, height: 600)
        let first = CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.6)
        let fitted = MediaCropViewport.imageFrame(imageSize: image, canvasSize: canvas, viewport: first)
        let full = MediaCropViewport.imageFrame(imageSize: image, canvasSize: canvas, viewport: MediaCropViewport.full)
        XCTAssertEqual(fitted.width / full.width, 1 / first.width, accuracy: 0.001)
        // A second 34.8pt inward drag must use the zoomed image, not the initial fit.
        let next = CGRect(x: first.minX, y: first.minY, width: first.width - 34.8 / fitted.width, height: first.height)
        XCTAssertEqual(next.width, 0.54, accuracy: 0.001)
        let refitted = MediaCropViewport.imageFrame(imageSize: image, canvasSize: canvas, viewport: next)
        let displayedX = refitted.minX + next.minX * refitted.width
        let displayedWidth = next.width * refitted.width
        XCTAssertEqual((displayedX - refitted.minX) / refitted.width, next.minX, accuracy: 0.001)
        XCTAssertEqual(displayedWidth / refitted.width, next.width, accuracy: 0.001)
        XCTAssertEqual(displayedX + displayedWidth / 2, canvas.width / 2, accuracy: 0.001)
    }

    func testCropViewportRejectsInvalidSizesAndClampsSelection() {
        let valid = CGSize(width: 400, height: 600)
        for invalid in [CGSize.zero, CGSize(width: -1, height: 100), CGSize(width: CGFloat.nan, height: 100), CGSize(width: 100, height: CGFloat.infinity)] {
            XCTAssertEqual(MediaCropViewport.imageFrame(imageSize: invalid, canvasSize: valid, viewport: MediaCropViewport.full), .zero)
            XCTAssertEqual(MediaCropViewport.imageFrame(imageSize: valid, canvasSize: invalid, viewport: MediaCropViewport.full), .zero)
        }
        let viewport = CGRect(x: -1, y: 2, width: 3, height: 0)
        XCTAssertEqual(MediaCropViewport.imageFrame(imageSize: valid, canvasSize: valid, viewport: viewport),
                       MediaCropViewport.imageFrame(imageSize: valid, canvasSize: valid, viewport: MediaPhotoEdits.clampedCropRect(viewport)))
    }

    func testTrimClampsToSourceAndStoryMaximum() {
        XCTAssertEqual(MediaVideoRange(start: 100, duration: 80).clamped(to: 90, maximum: 60), MediaVideoRange(start: 30, duration: 60))
        XCTAssertEqual(MediaVideoRange(start: -8, duration: 2).clamped(to: 4), MediaVideoRange(start: 0, duration: 2))
        XCTAssertEqual(MediaVideoRange(start: .nan, duration: .nan).clamped(to: 4), MediaVideoRange(start: 0, duration: 4))
        XCTAssertEqual(MediaVideoRange(start: 9, duration: 8).clamped(to: 0), MediaVideoRange())
    }
    func testPlaybackPositionClampsWithinTrimmedSelection() {
        let range = MediaVideoRange(start: 1, duration: 1.5)
        XCTAssertEqual(range.clampedPosition(-5), 1)
        XCTAssertEqual(range.clampedPosition(99), 2.5)
        XCTAssertEqual(range.clampedPosition(1.8), 1.8)
        XCTAssertEqual(range.clampedPosition(.nan), 1)
        XCTAssertEqual(range.clampedPosition(.infinity), 1)
    }
    func testTrimSelectionMovesAsWholeAndPreservesDurationAtBounds() {
        let range = MediaVideoRange(start: 10, duration: 20)
        XCTAssertEqual(range.shifted(by: 5, source: 90), .init(start: 15, duration: 20))
        XCTAssertEqual(range.shifted(by: -50, source: 90), .init(start: 0, duration: 20))
        XCTAssertEqual(range.shifted(by: 100, source: 90), .init(start: 70, duration: 20))
        XCTAssertEqual(range.shifted(by: .nan, source: 90), range)
    }
    func testTrimAtStoryLimitPushesOppositeEdgeLikeOfficialEditor() {
        let range = MediaVideoRange(start: 10, duration: 60)
        XCTAssertEqual(range.trimming(leading: true, to: 0, source: 90, maximum: 60), .init(start: 0, duration: 60))
        XCTAssertEqual(range.trimming(leading: false, to: 80, source: 90, maximum: 60), .init(start: 20, duration: 60))
        XCTAssertEqual(range.trimming(leading: true, to: 100, source: 90, maximum: 60), .init(start: 69, duration: 1))
        XCTAssertEqual(range.trimming(leading: false, to: 0, source: 90, maximum: 60), .init(start: 10, duration: 1))
        XCTAssertEqual(MediaVideoRange(start: 0, duration: 0.4).trimming(leading: false, to: 0, source: 0.4, maximum: 60), .init(start: 0, duration: 0.4))
    }
    private func waitForPlayback(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<250 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Playback did not reach expected state", file: file, line: line)
    }
    func testVideoScrubbingSeeksActualPlayerAndReleaseResumes() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        let playback = TelegramMediaPlayer(); defer { playback.teardown() }
        playback.configure(url: url, range: .init(start: 0.4, duration: 2), muted: true)
        try await waitForPlayback { abs(playback.player.currentTime().seconds - 0.4) < 0.04 }
        playback.seek(to: 1.2, andPlay: false)
        try await waitForPlayback { abs(playback.player.currentTime().seconds - 1.2) < 0.04 }
        XCTAssertFalse(playback.playing)
        XCTAssertEqual(playback.position, 1.2, accuracy: 0.04)
        XCTAssertTrue(playback.player.isMuted)
        playback.seek(to: 1.2, andPlay: true)
        try await waitForPlayback { playback.playing && playback.position > 1.35 }
        playback.pause()
        XCTAssertEqual(playback.player.rate, 0)
        XCTAssertFalse(playback.playing)
    }
    func testVideoTrimPreviewsChangedEdgeAndReleaseLoopsSelectedRange() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        let playback = TelegramMediaPlayer(); defer { playback.teardown() }
        let range = MediaVideoRange(start: 0.8, duration: 0.6)
        playback.configure(url: url, range: .init(start: 0, duration: 2.5), muted: false)
        playback.trim(to: range, previewingEnd: true, finished: false, andPlay: false)
        try await waitForPlayback { abs(playback.player.currentTime().seconds - range.end) < 0.04 }
        XCTAssertTrue(playback.trimming)
        XCTAssertFalse(playback.playing)
        XCTAssertEqual(playback.position, range.end, accuracy: 0.04)
        playback.trim(to: range, previewingEnd: false, finished: true, andPlay: true)
        try await waitForPlayback { playback.playing && playback.position > 1.1 }
        XCTAssertFalse(playback.trimming)
        XCTAssertEqual(playback.player.currentItem?.forwardPlaybackEndTime.seconds, range.end)
        try await waitForPlayback { playback.playing && playback.position < 0.95 }
        XCTAssertGreaterThanOrEqual(playback.position, range.start)
        // The subsequent SwiftUI range update must not reset the trim release.
        playback.configure(url: url, range: range, muted: true)
        XCTAssertTrue(playback.playing)
        XCTAssertTrue(playback.player.isMuted)
    }
    func testVideoLatestSeekWinsAndPauseCancelsPendingResume() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        let playback = TelegramMediaPlayer(); defer { playback.teardown() }
        playback.configure(url: url, range: .init(start: 0.5, duration: 2), muted: false)
        for index in 0..<20 { playback.seek(to: Double(index) / 10, andPlay: false) }
        playback.seek(to: 1.7, andPlay: true)
        playback.pause()
        try await waitForPlayback { abs(playback.player.currentTime().seconds - 1.7) < 0.04 }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(playback.position, 1.7, accuracy: 0.04)
        XCTAssertEqual(playback.player.rate, 0)
        XCTAssertFalse(playback.playing)
        playback.seek(to: -9, andPlay: false)
        try await waitForPlayback { abs(playback.player.currentTime().seconds - 0.5) < 0.04 }
        playback.seek(to: 99, andPlay: true)
        XCTAssertEqual(playback.position, 0.5, "Playing from the end restarts the selected range")
        playback.teardown()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(playback.player.currentItem)
        XCTAssertFalse(playback.playing)
        XCTAssertEqual(playback.position, 0)
    }
    func testVideoSourceChangeWithSameRangeDoesNotSkipInitialSeek() async throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        let other = directory.appendingPathComponent("other.mp4")
        try FileManager.default.copyItem(at: source, to: other)
        let playback = TelegramMediaPlayer(); defer { playback.teardown() }
        let range = MediaVideoRange(start: 0.7, duration: 1)
        playback.configure(url: source, range: range, muted: false)
        playback.seek(to: 1.3, andPlay: true)
        playback.configure(url: other, range: range, muted: false)
        try await waitForPlayback { abs(playback.player.currentTime().seconds - 0.7) < 0.04 }
        XCTAssertEqual((playback.player.currentItem?.asset as? AVURLAsset)?.url, other)
        XCTAssertEqual(playback.position, 0.7, accuracy: 0.04)
        XCTAssertFalse(playback.playing)
    }
    func testPhotoRotationCropAndMirrorChangeActualPixels() throws {
        let source = image()
        let rotated = TelegramMediaRendering.base(source, edits: MediaPhotoEdits(quarterTurns: 1))
        XCTAssertEqual(rotated.size, CGSize(width: 100, height: 160))
        let square = TelegramMediaRendering.base(source, edits: MediaPhotoEdits(crop: .square))
        XCTAssertEqual(square.size, CGSize(width: 100, height: 100))
        let mirrored = TelegramMediaRendering.base(source, edits: MediaPhotoEdits(mirrored: true))
        XCTAssertNotEqual(mirrored.pngData(), source.pngData())
        XCTAssertEqual(mirrored.size, source.size)
    }
    func testCropZoomAndPanAffectOutput() {
        let source = image()
        let left = TelegramMediaRendering.base(source, edits: MediaPhotoEdits(crop: .square, cropCenter: CGPoint(x: 0, y: 0.5), cropZoom: 2))
        let right = TelegramMediaRendering.base(source, edits: MediaPhotoEdits(crop: .square, cropCenter: CGPoint(x: 1, y: 0.5), cropZoom: 2))
        XCTAssertEqual(left.size, CGSize(width: 50, height: 50))
        XCTAssertNotEqual(left.pngData(), right.pngData())
    }
    func testFreeCropRectRendersSelectedAreaAndIgnoresLegacyZoom() throws {
        let source = image()
        var right = MediaPhotoEdits()
        right.cropRect = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        right.cropCenter = CGPoint(x: 0, y: 0)
        right.cropZoom = 4
        let rightOutput = TelegramMediaRendering.base(source, edits: right)
        XCTAssertEqual(rightOutput.size, CGSize(width: 80, height: 100))
        let rightPixel = try pixel(rightOutput, x: 40, y: 50)
        XCTAssertGreaterThan(rightPixel[2], rightPixel[0] + 0.15, "右半自由裁剪应只包含蓝色区域")
        var left = right
        left.cropRect = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        let leftOutput = TelegramMediaRendering.base(source, edits: left)
        XCTAssertEqual(leftOutput.size, CGSize(width: 80, height: 100))
        let leftPixel = try pixel(leftOutput, x: 40, y: 50)
        XCTAssertGreaterThan(leftPixel[0], leftPixel[2] + 0.15, "左半自由裁剪应只包含红色区域")
    }
    func testFreeCropFrameFollowsRotationAndMirror() throws {
        var edits = MediaPhotoEdits()
        edits.cropRect = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        edits.rotateLeft()
        XCTAssertEqual(edits.quarterTurns, 3)
        XCTAssertEqual(edits.cropRect, CGRect(x: 0, y: 0, width: 1, height: 0.5))
        let rotated = TelegramMediaRendering.base(image(), edits: edits)
        XCTAssertEqual(rotated.size, CGSize(width: 100, height: 80))
        let sample = try pixel(rotated, x: 50, y: 40)
        XCTAssertGreaterThan(sample[2], sample[0] + 0.15, "右半画面逆时针旋转后应保持为同内容区域")
        edits.cropRect = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        edits.toggleMirror()
        XCTAssertEqual(edits.cropRect?.minX ?? -1, 0.6, accuracy: 0.0001)
        XCTAssertEqual(edits.cropRect?.minY ?? -1, 0.2, accuracy: 0.0001)
        XCTAssertEqual(edits.cropRect?.width ?? -1, 0.3, accuracy: 0.0001)
        XCTAssertEqual(edits.cropRect?.height ?? -1, 0.4, accuracy: 0.0001)
    }
    func testCropPresetClearsFreeFrameAndLockedRotationRefits() {
        var edits = MediaPhotoEdits()
        edits.cropRect = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
        edits.selectCropPreset(.square)
        XCTAssertEqual(edits.crop, .square)
        XCTAssertNil(edits.cropRect)
        XCTAssertEqual(edits.cropCenter, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(edits.cropZoom, 1)
        edits.cropRect = CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        edits.rotateLeft()
        XCTAssertNil(edits.cropRect, "锁定比例旋转后应让预设重新取整，避免比例倒置")
        XCTAssertEqual(MediaPhotoEdits.Crop.original.title, "自由")
    }
    func testFreeCropRectClampsAndSurvivesCoding() throws {
        let clamped = MediaPhotoEdits.clampedCropRect(CGRect(x: -0.2, y: 0.9, width: 0.5, height: 0.5))
        XCTAssertEqual(clamped.minX, 0)
        XCTAssertEqual(clamped.minY, 0.9, accuracy: 0.0001)
        XCTAssertEqual(clamped.width, 0.5, accuracy: 0.0001)
        XCTAssertEqual(clamped.height, 0.1, accuracy: 0.0001)
        var edits = MediaPhotoEdits()
        let legacy = try JSONDecoder().decode(MediaPhotoEdits.self, from: JSONEncoder().encode(edits))
        XCTAssertNil(legacy.cropRect)
        edits.cropRect = CGRect(x: 0.125, y: 0.25, width: 0.5, height: 0.375)
        let decoded = try JSONDecoder().decode(MediaPhotoEdits.self, from: JSONEncoder().encode(edits))
        XCTAssertEqual(decoded, edits)
        XCTAssertEqual(decoded.resolvedCropRect(for: CGSize(width: 160, height: 100)), try XCTUnwrap(edits.cropRect))
    }
    func testDrawingTextAndAdjustmentsAreInExportedJPEG() throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("original.png")
        let sourceData = try XCTUnwrap(image().pngData()); try sourceData.write(to: sourceURL)
        var draft = TelegramMediaDraft(url: sourceURL, isVideo: false)
        draft.photo.strokes = [.init(points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.9)], color: 3)]
        draft.photo.text = "Hello"; draft.photo.brightness = 0.1; draft.photo.saturation = 0.4
        let output = try TelegramMediaRendering.exportPhoto(draft, directory: directory)
        XCTAssertEqual(output.pathExtension, "jpg")
        let exported = try XCTUnwrap(UIImage(contentsOfFile: output.path))
        XCTAssertEqual(exported.size, image().size)
        XCTAssertNotEqual(exported.pngData(), image().pngData())
        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceData, "Original must remain untouched")
        var plain = draft; plain.photo = MediaPhotoEdits()
        let plainOutput = try TelegramMediaRendering.exportPhoto(plain, directory: directory)
        XCTAssertNotEqual(try Data(contentsOf: output), try Data(contentsOf: plainOutput))
    }
    private func textImage(_ edits: MediaPhotoEdits) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { context in
            TelegramMediaRendering.drawText(in: context.cgContext, size: CGSize(width: 400, height: 400), edits: edits)
        }
    }
    private func whiteBounds(_ image: UIImage, red: Bool = false) throws -> CGRect {
        let cg = try XCTUnwrap(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: cg.width, height: cg.height,
                bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
        var minX = cg.width, minY = cg.height, maxX = -1, maxY = -1
        for y in 0..<cg.height {
            for x in 0..<cg.width {
                let i = (y * cg.width + x) * 4
                if pixels[i] > 180 && (red ? pixels[i + 1] < 80 && pixels[i + 2] < 80 : pixels[i + 1] > 180 && pixels[i + 2] > 180) {
                    minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
                }
            }
        }
        guard maxX >= minX else { throw CocoaError(.coderValueNotFound) }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
    private func checkerboard() -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 384), format: format).image { output in
            for row in 0..<48 {
                for column in 0..<64 {
                    (row + column).isMultiple(of: 2) ? UIColor.black.setFill() : UIColor.white.setFill()
                    output.fill(CGRect(x: column * 8, y: row * 8, width: 8, height: 8))
                }
            }
        }
    }
    func testBlurPixelsMatchOfficialFastBlurByteForByte() {
        // Generated by compiling local FastBlur.m, not by the Swift implementation.
        // Reproduce with build/adaptation-official-blur-kernel-20261021/official-oracle.py.
        let cases: [(Int, Int, Int, String)] = [
            (17, 19, 80, "7d86621563d14d7a09a4f3227b4df80459636fdd26ab6eb1cc8f04d83d9a1474"),
            (32, 29, 128, "237d92a638fcb8ce0cc3e43aafd9dcc62f6d4e4245e4d56cdf421d2c41a2365c"),
            (256, 192, 1040, "d3d90dbccef404a810af5f78aa911af299d5f915969d39b6289424e9b0ca58af"),
            (15, 23, 64, "50b8e40abf30b28ce81ba30e28136158d7cd2d7b77cc9cf63f7dfb855efda8ee"),
            (20, 15, 80, "60517399ebd031f2b4227e50449c13bca9fbb6cd1a51b32f5c3da7f545eb76ae")
        ]
        for (width, height, stride, expected) in cases {
            var bytes = (0..<(stride * height)).map { UInt8(($0 * 73 + ($0 / 7) * 19 + 31) % 256) }
            let original = bytes
            bytes.withUnsafeMutableBufferPointer { TelegramMediaRendering.blurPixels($0, width: width, height: height, bytesPerRow: stride) }
            let digest = SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(digest, expected, "Official output for \(width)×\(height), stride \(stride)")
            for y in 0..<height {
                for x in 0..<width { XCTAssertEqual(bytes[y * stride + x * 4 + 3], original[y * stride + x * 4 + 3]) }
                XCTAssertEqual(Array(bytes[(y * stride + width * 4)..<((y + 1) * stride)]), Array(original[(y * stride + width * 4)..<((y + 1) * stride)]))
            }
        }
    }
    func testBlurPreservesAsymmetricPhotoOrientationAndEncodedColors() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let source = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 192), format: format).image { output in
            UIColor.red.setFill(); output.fill(CGRect(x: 0, y: 0, width: 256, height: 96))
            UIColor.blue.setFill(); output.fill(CGRect(x: 0, y: 96, width: 256, height: 96))
        }
        var edits = MediaPhotoEdits()
        edits.strokes = [.init(points: [.init(x: 0.5, y: 0.1), .init(x: 0.5, y: 0.9)], color: 0, width: 0.12, brush: .blur)]
        let result = TelegramMediaRendering.render(source, edits: edits)
        let top = try pixel(result, x: 128, y: 40), bottom = try pixel(result, x: 128, y: 152)
        XCTAssertGreaterThan(top[0], 0.99); XCTAssertLessThan(top[2], 0.01)
        XCTAssertGreaterThan(bottom[2], 0.99); XCTAssertLessThan(bottom[0], 0.01)
        let edge = try pixel(result, x: 128, y: 95)
        XCTAssertEqual(edge[0], 0.5, accuracy: 0.06); XCTAssertEqual(edge[2], 0.5, accuracy: 0.06)
        XCTAssertLessThan(edge[1], 0.01)
        XCTAssertEqual(try pixel(result, x: 50, y: 95), try pixel(source, x: 50, y: 95))
    }
    func testBlurUsesPhotoPixelsOnlyInsideStrokeAndKeepsUndoRedo() throws {
        XCTAssertNotNil(UIImage(named: "TGDrawingToolBlur"))
        XCTAssertEqual(MediaPhotoEdits.Brush.available(isVideo: false).filter { $0 == .blur }.count, 1)
        XCTAssertFalse(MediaPhotoEdits.Brush.available(isVideo: true).contains(.blur))
        XCTAssertFalse(MediaPhotoEdits.Brush.blur.usesColor)
        let source = checkerboard()
        var edits = MediaPhotoEdits()
        let stroke = MediaPhotoEdits.Stroke(points: [.init(x: 0.2, y: 0.5), .init(x: 0.8, y: 0.5)], color: 2, width: 0.12, brush: .blur)
        edits.appendStroke(stroke)
        let output = TelegramMediaRendering.render(source, edits: edits)
        let blurred = try pixel(output, x: 244, y: 196)
        XCTAssertGreaterThan(blurred[0], 0.35); XCTAssertLessThan(blurred[0], 0.65)
        XCTAssertEqual(blurred[0], blurred[1], accuracy: 0.01)
        XCTAssertEqual(try pixel(output, x: 244, y: 100), try pixel(source, x: 244, y: 100))
        XCTAssertEqual(try pixel(output, x: 40, y: 196), try pixel(source, x: 40, y: 196))
        let snapshot = output.pngData()
        edits.undoStroke(); XCTAssertFalse(edits.hasChanges)
        XCTAssertEqual(TelegramMediaRendering.render(source, edits: edits).pngData(), TelegramMediaRendering.render(source, edits: MediaPhotoEdits()).pngData())
        edits.redoStroke(); XCTAssertEqual(TelegramMediaRendering.render(source, edits: edits).pngData(), snapshot)
        edits.appendStroke(stroke)
        XCTAssertEqual(try pixel(TelegramMediaRendering.render(source, edits: edits), x: 244, y: 196)[0], blurred[0], accuracy: 0.01)
        edits.strokes = [.init(points: [.init(x: 0.5, y: 0.5)], color: 0, width: 0.12, brush: .blur)]
        let tap = TelegramMediaRendering.render(source, edits: edits)
        XCTAssertGreaterThan(try pixel(tap, x: 256, y: 192)[0], 0.35)
        XCTAssertEqual(try pixel(tap, x: 200, y: 192), try pixel(source, x: 200, y: 192))
    }
    func testBlurIncludesEarlierDrawingButEraserRevealsMediaAndTextStaysSharp() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let size = CGSize(width: 512, height: 384)
        let source = UIGraphicsImageRenderer(size: size, format: format).image { output in
            UIColor.black.setFill(); output.fill(CGRect(origin: .zero, size: size))
        }
        var edits = MediaPhotoEdits()
        edits.appendStroke(.init(points: [.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.5)], color: 0, width: 0.012))
        edits.appendStroke(.init(points: [.init(x: 0.5, y: 0.2), .init(x: 0.5, y: 0.8)], color: 0, width: 0.12, brush: .blur))
        let blurred = TelegramMediaRendering.render(source, edits: edits)
        let center = try pixel(blurred, x: 256, y: 192)[0]
        XCTAssertGreaterThan(center, 0.1); XCTAssertLessThan(center, 0.7)
        XCTAssertGreaterThan(try pixel(blurred, x: 150, y: 192)[0], 0.99)
        edits.appendStroke(.init(points: [.init(x: 0.5, y: 0.2), .init(x: 0.5, y: 0.8)], color: 0, width: 0.06, brush: .eraser))
        XCTAssertLessThan(try pixel(TelegramMediaRendering.render(source, edits: edits), x: 256, y: 192)[0], 0.01)
        edits.undoStroke(); XCTAssertEqual(TelegramMediaRendering.render(source, edits: edits).pngData(), blurred.pngData())
        edits.text = "█"; edits.textPosition = .init(x: 0.5, y: 0.5); edits.textColor = 0
        XCTAssertGreaterThan(try pixel(TelegramMediaRendering.render(source, edits: edits), x: 256, y: 192)[0], 0.99)
        edits.text = ""
        edits.strokes.append(.init(points: [.init(x: 0.1, y: 0.4), .init(x: 0.9, y: 0.4)], color: 2, width: 0.012))
        edits.strokes.append(.init(points: [.init(x: 0.5, y: 0.2), .init(x: 0.5, y: 0.8)], color: 0, width: 0.12, brush: .blur))
        let second = try pixel(TelegramMediaRendering.render(source, edits: edits), x: 256, y: 154)
        XCTAssertGreaterThan(second[0], second[1] * 1.5, "Reentering blur must include the newly drawn red stroke")
    }
    func testBlurSurvivesPhotoTransformsJPEGAndStoryPhotoEncoding() throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = checkerboard()
        let sourceURL = directory.appendingPathComponent("checker.png")
        let originalData = try XCTUnwrap(source.pngData()); try originalData.write(to: sourceURL)
        var draft = TelegramMediaDraft(url: sourceURL, isVideo: false)
        draft.photo.quarterTurns = 1; draft.photo.mirrored = true
        draft.photo.crop = .square; draft.photo.cropZoom = 1.25; draft.photo.cropCenter = .init(x: 0.6, y: 0.4)
        draft.photo.strokes = [.init(points: [.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.5)], color: 0, width: 0.12, brush: .blur)]
        let base = TelegramMediaRendering.base(source, edits: draft.photo)
        let rendered = TelegramMediaRendering.render(source, edits: draft.photo)
        let x = Int(base.size.width / 2), y = Int(base.size.height / 2)
        let center = try pixel(rendered, x: x, y: y)
        XCTAssertGreaterThan(center[0], 0.3); XCTAssertLessThan(center[0], 0.7)
        XCTAssertEqual(try pixel(rendered, x: x, y: 20), try pixel(base, x: x, y: 20))
        // The preview annotation overlay and final photo share the transformed base.
        let overlay = TelegramMediaRendering.annotationImage(size: base.size, edits: draft.photo, media: base)
        XCTAssertEqual(try pixel(overlay, x: x, y: y)[0], center[0], accuracy: 0.01)
        XCTAssertLessThan(try pixel(overlay, x: x, y: 20)[3], 0.01)
        let output = try TelegramMediaRendering.exportPhoto(draft, directory: directory)
        let jpegData = try Data(contentsOf: output)
        let jpeg = try XCTUnwrap(UIImage(data: jpegData))
        XCTAssertEqual(jpeg.size, base.size)
        XCTAssertEqual(try pixel(jpeg, x: x, y: y)[0], center[0], accuracy: 0.05)
        let story = try XCTUnwrap(UIImage(data: StoryPhotoEncoder.encode(jpegData)))
        XCTAssertEqual(story.size, CGSize(width: 1080, height: 1920))
        XCTAssertEqual(try pixel(story, x: 540, y: 960)[0], center[0], accuracy: 0.08)
        XCTAssertEqual(try Data(contentsOf: sourceURL), originalData)
    }
    func testArrowFollowsFinalDirectionAndKeepsHeadThroughHistory() throws {
        let size = CGSize(width: 400, height: 400)
        var edits = MediaPhotoEdits()
        edits.appendStroke(.init(points: [.init(x: 0.2, y: 0.3), .init(x: 0.8, y: 0.3), .init(x: 0.8, y: 0.3)], color: 0, width: 0.02, brush: .arrow))
        let output = TelegramMediaRendering.annotationImage(size: size, edits: edits)
        // Arrowhead wings are behind the tip, outside the horizontal shaft.
        XCTAssertGreaterThan(try pixel(output, x: 300, y: 111)[3], 0.7)
        XCTAssertGreaterThan(try pixel(output, x: 300, y: 129)[3], 0.7)
        XCTAssertLessThan(try pixel(output, x: 340, y: 111)[3], 0.01)
        let snapshot = output.pngData()
        edits.undoStroke(); XCTAssertFalse(edits.hasChanges)
        edits.redoStroke()
        XCTAssertEqual(TelegramMediaRendering.annotationImage(size: size, edits: edits).pngData(), snapshot)
        edits.strokes[0].points = [.init(x: 0.2, y: 0.2), .init(x: 0.5, y: 0.2), .init(x: 0.5, y: 0.8)]
        let vertical = TelegramMediaRendering.annotationImage(size: size, edits: edits)
        XCTAssertGreaterThan(try pixel(vertical, x: 191, y: 300)[3], 0.7)
        XCTAssertGreaterThan(try pixel(vertical, x: 209, y: 300)[3], 0.7)
        XCTAssertLessThan(try pixel(vertical, x: 191, y: 340)[3], 0.01)
        edits.strokes[0].points = [.init(x: 0.5, y: 0.5)]
        XCTAssertNotNil(TelegramMediaRendering.annotationImage(size: size, edits: edits).cgImage)
    }
    func testOfficialMarkerTextureKeepsDensityAcrossSamplesAndResolution() throws {
        XCTAssertNotNil(UIImage(named: "TGDrawingMarker"))
        var edits = MediaPhotoEdits()
        edits.appendStroke(.init(points: [.init(x: 0.2, y: 0.5), .init(x: 0.8, y: 0.5)], color: 2, width: 0.06, brush: .marker))
        let original = TelegramMediaRendering.annotationImage(size: CGSize(width: 400, height: 400), edits: edits)
        let center = try pixel(original, x: 200, y: 200)
        XCTAssertGreaterThan(center[3], 0.1)
        let edgeAlpha = try (180...220).map { try pixel(original, x: 200, y: $0)[3] }
        XCTAssertTrue(edgeAlpha.contains { $0 > 0.01 && $0 < 0.95 }, "Marker texture must retain soft edges")
        XCTAssertGreaterThan(center[0], center[1] * 2)
        edits.strokes[0].points = (0...24).map { .init(x: 0.2 + CGFloat($0) * 0.025, y: 0.5) }
        let dense = TelegramMediaRendering.annotationImage(size: CGSize(width: 400, height: 400), edits: edits)
        XCTAssertEqual(try pixel(dense, x: 200, y: 200)[3], center[3], accuracy: 0.04)
        let large = TelegramMediaRendering.annotationImage(size: CGSize(width: 800, height: 800), edits: edits)
        XCTAssertEqual(try pixel(large, x: 400, y: 400)[3], center[3], accuracy: 0.08)
        edits.strokes[0].brush = .pen
        let pen = TelegramMediaRendering.annotationImage(size: CGSize(width: 400, height: 400), edits: edits)
        XCTAssertNotEqual(pen.pngData(), original.pngData())
        XCTAssertGreaterThan(try pixel(pen, x: 200, y: 200)[3], 0.99)
    }
    func testNeonHasBrightCoreColoredHaloAndCanBeErased() throws {
        let size = CGSize(width: 400, height: 400)
        var edits = MediaPhotoEdits()
        edits.appendStroke(.init(points: [.init(x: 0.2, y: 0.5), .init(x: 0.8, y: 0.5)], color: 2, width: 0.025, brush: .neon))
        let red = TelegramMediaRendering.annotationImage(size: size, edits: edits)
        let core = try pixel(red, x: 200, y: 200), halo = try pixel(red, x: 200, y: 210)
        XCTAssertGreaterThan(core[0], 0.95); XCTAssertGreaterThan(core[1], 0.95); XCTAssertGreaterThan(core[2], 0.95)
        XCTAssertGreaterThan(halo[0], halo[1] * 2); XCTAssertGreaterThan(halo[3], 0.01)
        edits.strokes[0].color = 1
        let black = TelegramMediaRendering.annotationImage(size: size, edits: edits)
        let darkCore = try pixel(black, x: 200, y: 200), purple = try pixel(black, x: 200, y: 210)
        XCTAssertLessThan(darkCore[0], 0.02); XCTAssertGreaterThan(darkCore[3], 0.99)
        XCTAssertGreaterThan(purple[2], purple[1] * 2)
        edits.appendStroke(.init(points: [.init(x: 0.5, y: 0.3), .init(x: 0.5, y: 0.7)], color: 0, width: 0.12, brush: .eraser))
        let erased = TelegramMediaRendering.annotationImage(size: size, edits: edits)
        XCTAssertLessThan(try pixel(erased, x: 200, y: 200)[3], 0.01)
        XCTAssertLessThan(try pixel(erased, x: 200, y: 210)[3], 0.01)
        edits.undoStroke()
        XCTAssertEqual(TelegramMediaRendering.annotationImage(size: size, edits: edits).pngData(), black.pngData())
    }
    func testNewBrushesSurviveJPEGVideoAndStoryEncoding() async throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        var edits = MediaPhotoEdits()
        edits.appendStroke(.init(points: [.init(x: 0.2, y: 0.55), .init(x: 0.8, y: 0.55)], color: 0, width: 0.04, brush: .arrow))
        edits.appendStroke(.init(points: [.init(x: 0.2, y: 0.7), .init(x: 0.8, y: 0.7)], color: 5, width: 0.08, brush: .marker))
        edits.appendStroke(.init(points: [.init(x: 0.2, y: 0.85), .init(x: 0.8, y: 0.85)], color: 4, width: 0.04, brush: .neon))
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 640), format: format).image { _ in
            UIColor.black.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 400, height: 640))
        }
        let sourcePhoto = directory.appendingPathComponent("black.jpg")
        try XCTUnwrap(photo.jpegData(compressionQuality: 1)).write(to: sourcePhoto)
        var draft = TelegramMediaDraft(url: sourcePhoto, isVideo: false); draft.photo = edits
        let jpeg = try TelegramMediaRendering.exportPhoto(draft, directory: directory)
        let sourceVideo = try await rotatedBlackVideo(in: directory)
        let originalVideo = try Data(contentsOf: sourceVideo)
        var video = TelegramMediaDraft(url: sourceVideo, isVideo: true); video.photo = edits
        video.video = .init(start: 0.4, duration: 1)
        let output = try await TelegramMediaRendering.exportVideo(video, directory: directory)
        let story = try await StoryVideoEncoder.encode(output, selection: .init(start: 0, duration: 1), muted: false, directory: directory)
        var images = [try XCTUnwrap(UIImage(contentsOfFile: jpeg.path))]
        for url in [output, story.url] {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url)); generator.appliesPreferredTrackTransform = true
            for time in [0.1, 0.5, 0.9] {
                images.append(UIImage(cgImage: try generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil)))
            }
        }
        for image in images {
            let scale = image.size.width / 100, offset = (image.size.height - 160 * scale) / 2
            let shaft = try pixel(image, x: Int(50 * scale), y: Int(88 * scale + offset))
            let wing = try pixel(image, x: Int(74 * scale), y: Int(85 * scale + offset))
            let marker = try pixel(image, x: Int(50 * scale), y: Int(112 * scale + offset))
            let neon = try pixel(image, x: Int(50 * scale), y: Int(136 * scale + offset))
            XCTAssertGreaterThan(shaft[0], 0.8); XCTAssertGreaterThan(wing[0], 0.5)
            XCTAssertGreaterThan(marker[2], 0.15); XCTAssertGreaterThan(marker[2], marker[0] * 1.5)
            XCTAssertGreaterThan(neon[0], 0.7); XCTAssertGreaterThan(neon[1], 0.7); XCTAssertGreaterThan(neon[2], 0.7)
        }
        XCTAssertEqual(try Data(contentsOf: sourceVideo), originalVideo)
    }
    func testDrawingHistoryBranchesAndIgnoresEmptyEraser() {
        let pen = MediaPhotoEdits.Stroke(points: [.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.5)], color: 0, width: 0.04)
        let erase = MediaPhotoEdits.Stroke(points: [.init(x: 0.5, y: 0.2), .init(x: 0.5, y: 0.8)], color: 0, width: 0.08, brush: .eraser)
        var edits = MediaPhotoEdits(); edits.appendStroke(erase)
        XCTAssertTrue(edits.strokes.isEmpty); XCTAssertFalse(edits.hasChanges)
        edits.appendStroke(pen); edits.appendStroke(erase)
        let snapshot = edits
        edits.undoStroke(); XCTAssertEqual(edits.strokes, [pen]); XCTAssertEqual(edits.undoneStrokes, [erase])
        edits.redoStroke(); XCTAssertEqual(edits.strokes, snapshot.strokes)
        edits.undoStroke(); edits.undoStroke(); XCTAssertFalse(edits.hasChanges)
        edits.appendStroke(erase); XCTAssertEqual(edits.undoneStrokes.count, 2)
        edits.redoStroke(); edits.appendStroke(pen)
        XCTAssertTrue(edits.undoneStrokes.isEmpty); XCTAssertEqual(edits.strokes, [pen, pen])
        XCTAssertEqual(snapshot.strokes, [pen, erase])
        edits.appendStroke(.init(points: [], color: 2)); XCTAssertEqual(edits.strokes.count, 2)
    }
    func testBrushWidthControlsActualPixelsAndClampsInvalidSizes() throws {
        var edits = MediaPhotoEdits()
        let size = CGSize(width: 400, height: 400)
        edits.appendStroke(.init(points: [.init(x: 0.2, y: 0.5), .init(x: 0.8, y: 0.5)], color: 0))
        let narrow = try whiteBounds(TelegramMediaRendering.annotationImage(size: size, edits: edits))
        edits.strokes[0].width = 0.08
        let wide = try whiteBounds(TelegramMediaRendering.annotationImage(size: size, edits: edits))
        XCTAssertGreaterThan(wide.height, narrow.height * 5)
        XCTAssertEqual(wide.height, 32, accuracy: 2)
        XCTAssertEqual(MediaPhotoEdits.Stroke(points: [], color: 0, width: .nan).clampedWidth, 0.009)
        XCTAssertEqual(MediaPhotoEdits.Stroke(points: [], color: 0, width: -1).clampedWidth, 0.003)
        XCTAssertEqual(MediaPhotoEdits.Stroke(points: [], color: 0, width: 2).clampedWidth, 0.12)
    }
    private func pixel(_ image: UIImage, x: Int, y: Int) throws -> [Double] {
        let cg = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { data in
            let context = try XCTUnwrap(CGContext(data: data.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return bytes.map { Double($0) / 255 }
    }
    func testEraserRevealsPhotoWithoutErasingTextAndJPEGMatchesPreview() throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let sourceImage = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { _ in
            UIColor(red: 0.1, green: 0.4, blue: 0.7, alpha: 1).setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 400, height: 400))
        }
        let source = directory.appendingPathComponent("eraser.png")
        let original = try XCTUnwrap(sourceImage.pngData()); try original.write(to: source)
        var draft = TelegramMediaDraft(url: source, isVideo: false)
        draft.photo.appendStroke(.init(points: [.init(x: 0.1, y: 0.4), .init(x: 0.9, y: 0.4)], color: 0, width: 0.12))
        draft.photo.appendStroke(.init(points: [.init(x: 0.5, y: 0.1), .init(x: 0.5, y: 0.95)], color: 0, width: 0.1, brush: .eraser))
        draft.photo.text = "MMMM"; draft.photo.textPosition.y = 0.75
        let preview = TelegramMediaRendering.render(sourceImage, edits: draft.photo)
        let exportedURL = try TelegramMediaRendering.exportPhoto(draft, directory: directory)
        let exported = try XCTUnwrap(UIImage(contentsOfFile: exportedURL.path))
        for image in [preview, exported] {
            let crossing = try pixel(image, x: 200, y: 160)
            XCTAssertEqual(crossing[0], 0.1, accuracy: 0.04); XCTAssertEqual(crossing[1], 0.4, accuracy: 0.04)
            XCTAssertEqual(crossing[2], 0.7, accuracy: 0.04); XCTAssertEqual(crossing[3], 1, accuracy: 0.01)
            XCTAssertGreaterThan(try pixel(image, x: 100, y: 160)[0], 0.9)
            let bottom = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: 0, y: 260, width: 400, height: 100)))
            XCTAssertGreaterThan(try whiteBounds(UIImage(cgImage: bottom)).width, 80)
        }
        draft.photo.undoStroke()
        XCTAssertGreaterThan(try pixel(TelegramMediaRendering.render(sourceImage, edits: draft.photo), x: 200, y: 160)[0], 0.9)
        draft.photo.redoStroke()
        XCTAssertEqual(TelegramMediaRendering.render(sourceImage, edits: draft.photo).pngData(), preview.pngData())
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
    func testEraserAndLaterDrawingSurviveVideoFramesAndStoryEncoding() async throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = try await rotatedBlackVideo(in: directory)
        let original = try Data(contentsOf: source)
        var draft = TelegramMediaDraft(url: source, isVideo: true)
        draft.video = .init(start: 0.4, duration: 1)
        draft.photo.appendStroke(.init(points: [.init(x: 0.1, y: 0.7), .init(x: 0.9, y: 0.7)], color: 0, width: 0.08))
        draft.photo.appendStroke(.init(points: [.init(x: 0.5, y: 0.6), .init(x: 0.5, y: 0.9)], color: 0, width: 0.12, brush: .eraser))
        draft.photo.appendStroke(.init(points: [.init(x: 0.1, y: 0.85), .init(x: 0.9, y: 0.85)], color: 2, width: 0.08))
        let output = try await TelegramMediaRendering.exportVideo(draft, directory: directory)
        let prepared = try await StoryVideoEncoder.encode(output, selection: .init(start: 0, duration: 1), muted: false, directory: directory)
        for url in [output, prepared.url] {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url)); generator.appliesPreferredTrackTransform = true
            for time in [0.1, 0.5, 0.9] {
                let cg = try generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil)
                let image = UIImage(cgImage: cg)
                let scale = Double(cg.width) / 100
                let yOffset = (Double(cg.height) - 160 * scale) / 2
                let retained = try pixel(image, x: Int(25 * scale), y: Int(112 * scale + yOffset))
                let erased = try pixel(image, x: Int(50 * scale), y: Int(112 * scale + yOffset))
                let later = try pixel(image, x: Int(50 * scale), y: Int(136 * scale + yOffset))
                XCTAssertGreaterThan(retained[0], 0.85); XCTAssertGreaterThan(retained[1], 0.85)
                XCTAssertLessThan(erased[0], 0.12); XCTAssertLessThan(erased[1], 0.12); XCTAssertLessThan(erased[2], 0.12)
                XCTAssertGreaterThan(later[0], 0.75); XCTAssertLessThan(later[1], 0.25)
            }
        }
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
    func testTextLayersKeepIndependentDraftsAndReuseEmptyLayer() throws {
        var edits = MediaPhotoEdits()
        edits.addText(); let first = try XCTUnwrap(edits.selectedTextID)
        edits.addText(); XCTAssertEqual(edits.textLayers.count, 1); XCTAssertFalse(edits.hasChanges)
        edits.text = "First"; edits.textColor = 2; edits.textStyle = .filled
        edits.textFont = .serif; edits.textAlignment = .right; edits.textScale = 2
        edits.addText(); let second = try XCTUnwrap(edits.selectedTextID)
        XCTAssertNotEqual(first, second); XCTAssertEqual(edits.textColor, 2)
        XCTAssertEqual(edits.textFont, .serif); XCTAssertEqual(edits.textStyle, .filled)
        XCTAssertEqual(edits.textAlignment, .right); XCTAssertEqual(edits.textScale, 1)
        XCTAssertTrue(edits.hasText); XCTAssertTrue(edits.hasChanges)
        edits.text = "Second"; edits.textPosition = CGPoint(x: 0.2, y: 0.8)
        edits.selectedTextID = first; edits.text = "Updated"
        XCTAssertEqual(edits.textLayers[1].text, "Second")
        XCTAssertEqual(edits.textLayers[1].textPosition, CGPoint(x: 0.2, y: 0.8))
        XCTAssertEqual(edits.textScale, 2)
        edits.deleteSelectedText(); XCTAssertEqual(edits.selectedTextID, second)
        edits.deleteSelectedText(); XCTAssertNil(edits.selectedText); XCTAssertFalse(edits.hasChanges)
    }
    func testTextLayerHitTestingUsesTransformsAndTopmostOrder() throws {
        var edits = MediaPhotoEdits(); edits.text = "MMMM"
        edits.textScale = 1.8; edits.textRotation = .pi / 3; edits.textAlignment = .right
        let size = CGSize(width: 400, height: 400)
        let first = try XCTUnwrap(edits.selectedText)
        let rect = TelegramMediaRendering.textFrame(first, size: size)
        let point = CGPoint(x: rect.midX, y: rect.midY).applying(TelegramMediaRendering.textTransform(first, size: size))
        XCTAssertEqual(TelegramMediaRendering.textLayer(at: point, size: size, edits: edits), first.id)
        XCTAssertNil(TelegramMediaRendering.textLayer(at: CGPoint(x: -200, y: -200), size: size, edits: edits))
        edits.addText(); edits.text = "MMMM"; edits.textPosition = first.textPosition
        edits.textScale = first.textScale; edits.textRotation = first.textRotation
        let second = try XCTUnwrap(edits.selectedTextID)
        XCTAssertEqual(TelegramMediaRendering.textLayer(at: point, size: size, edits: edits), second)
        let before = textImage(edits).pngData()
        edits.selectedTextID = first.id
        XCTAssertEqual(TelegramMediaRendering.textLayer(at: point, size: size, edits: edits), second)
        XCTAssertEqual(textImage(edits).pngData(), before)
    }
    func testMultipleTextLayersSurviveJPEGAndDeletionRemovesOnlySelected() throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let black = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { _ in
            UIColor.black.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 400, height: 400))
        }
        let source = directory.appendingPathComponent("layers.png")
        let data = try XCTUnwrap(black.pngData()); try data.write(to: source)
        var draft = TelegramMediaDraft(url: source, isVideo: false)
        draft.photo.text = "ONE"; draft.photo.textColor = 2; draft.photo.textStyle = .filled
        draft.photo.textPosition = CGPoint(x: 0.25, y: 0.25)
        let first = try XCTUnwrap(draft.photo.selectedTextID)
        draft.photo.addText(); draft.photo.text = "TWO"; draft.photo.textColor = 0; draft.photo.textStyle = .regular
        draft.photo.textPosition = CGPoint(x: 0.75, y: 0.75)
        let output = try TelegramMediaRendering.exportPhoto(draft, directory: directory)
        let image = try XCTUnwrap(UIImage(contentsOfFile: output.path))
        let red = try whiteBounds(image, red: true)
        let corner = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: 200, y: 200, width: 200, height: 200)))
        let white = try whiteBounds(UIImage(cgImage: corner))
        XCTAssertLessThan(red.midX, 160); XCTAssertLessThan(red.midY, 160)
        XCTAssertGreaterThan(white.midX, 40); XCTAssertGreaterThan(white.midY, 40)
        draft.photo.selectedTextID = first; draft.photo.deleteSelectedText()
        let remaining = textImage(draft.photo)
        XCTAssertThrowsError(try whiteBounds(remaining, red: true))
        XCTAssertGreaterThan(try whiteBounds(remaining).midX, 240)
        XCTAssertEqual(try Data(contentsOf: source), data)
    }
    func testMultipleVideoTextLayersExportWhenActiveLayerIsBlank() async throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = try await rotatedBlackVideo(in: directory)
        var draft = TelegramMediaDraft(url: source, isVideo: true)
        draft.video = MediaVideoRange(start: 0.4, duration: 1)
        draft.photo.text = "MM"; draft.photo.textColor = 2; draft.photo.textStyle = .filled
        draft.photo.textPosition = CGPoint(x: 0.25, y: 0.65)
        draft.photo.addText(); draft.photo.text = "MM"; draft.photo.textColor = 0; draft.photo.textStyle = .regular
        draft.photo.textPosition = CGPoint(x: 0.75, y: 0.85)
        draft.photo.addText(); XCTAssertTrue(draft.photo.text.isEmpty); XCTAssertTrue(draft.photo.hasText)
        let output = try await TelegramMediaRendering.exportVideo(draft, directory: directory)
        let prepared = try await StoryVideoEncoder.encode(output, selection: StoryVideoSelection(start: 0, duration: 1), muted: false, directory: directory)
        for url in [output, prepared.url] {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url)); generator.appliesPreferredTrackTransform = true
            let frame = try generator.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil)
            let bottom = try XCTUnwrap(frame.cropping(to: CGRect(x: 0, y: frame.height / 2, width: frame.width, height: frame.height / 2)))
            let red = try whiteBounds(UIImage(cgImage: bottom), red: true)
            let right = try XCTUnwrap(bottom.cropping(to: CGRect(x: bottom.width / 2, y: 0, width: bottom.width / 2, height: bottom.height)))
            let white = try whiteBounds(UIImage(cgImage: right))
            XCTAssertEqual(red.midX / CGFloat(frame.width), 0.25, accuracy: 0.08)
            XCTAssertEqual(0.5 + white.midX / CGFloat(frame.width), 0.75, accuracy: 0.08)
            XCTAssertLessThan(red.midY, white.midY)
        }
    }
    func testTextMovesInBothAxesAndEmptyTextAddsNoPixels() throws {
        var edits = MediaPhotoEdits(); edits.text = "MMMM"
        let center = try whiteBounds(textImage(edits))
        edits.textPosition = CGPoint(x: 0.75, y: 0.25)
        let moved = try whiteBounds(textImage(edits))
        XCTAssertEqual(moved.midX - center.midX, 100, accuracy: 2)
        XCTAssertEqual(moved.midY - center.midY, -100, accuracy: 2)
        XCTAssertThrowsError(try whiteBounds(textImage(MediaPhotoEdits())))
    }
    func testTextRotationAndScaleChangeRealPixelGeometry() throws {
        var edits = MediaPhotoEdits(); edits.text = "MMMM"
        let normal = try whiteBounds(textImage(edits))
        edits.textScale = 2
        let enlarged = try whiteBounds(textImage(edits))
        XCTAssertEqual(enlarged.width / normal.width, 2, accuracy: 0.1)
        XCTAssertEqual(enlarged.height / normal.height, 2, accuracy: 0.1)
        edits.textScale = 1; edits.textRotation = .pi / 2
        let rotated = try whiteBounds(textImage(edits))
        XCTAssertEqual(rotated.width, normal.height, accuracy: 2)
        XCTAssertEqual(rotated.height, normal.width, accuracy: 2)
        XCTAssertEqual(rotated.midX, normal.midY, accuracy: 6)
    }
    func testTextAlignmentMovesMultilineGlyphsAndFontsChangePixels() throws {
        var edits = MediaPhotoEdits(); edits.text = "MMMM\nMM"
        let centered = try whiteBounds(textImage(edits))
        edits.textAlignment = .left
        let left = try whiteBounds(textImage(edits))
        edits.textAlignment = .right
        let right = try whiteBounds(textImage(edits))
        XCTAssertLessThan(left.midX, centered.midX - 60)
        XCTAssertGreaterThan(right.midX, centered.midX + 60)
        XCTAssertEqual(left.height, right.height, accuracy: 1)
        edits.textAlignment = .center
        let standard = textImage(edits).pngData()
        for font in MediaPhotoEdits.TextFont.allCases where font != .standard {
            edits.textFont = font
            XCTAssertNotEqual(textImage(edits).pngData(), standard, font.rawValue)
            XCTAssertGreaterThan(try whiteBounds(textImage(edits)).height, 30)
        }
    }
    func testTextStylesRenderDistinctPixelsAndFilledJPEGKeepsColor() throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        var edits = MediaPhotoEdits(); edits.text = "MMMM\nMM"; edits.textColor = 2
        var outputs = Set<Data>()
        for style in MediaPhotoEdits.TextStyle.allCases {
            edits.textStyle = style
            outputs.insert(try XCTUnwrap(textImage(edits).pngData()))
            if style == .filled {
                let filled = try whiteBounds(textImage(edits), red: true)
                edits.textStyle = .regular
                let plain = try whiteBounds(textImage(edits), red: true)
                XCTAssertGreaterThan(filled.width, plain.width + 4)
                XCTAssertGreaterThan(filled.height, plain.height)
            }
        }
        XCTAssertEqual(outputs.count, MediaPhotoEdits.TextStyle.allCases.count)
        let source = directory.appendingPathComponent("source.png")
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let black = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { _ in
            UIColor.black.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 400, height: 400))
        }
        let original = try XCTUnwrap(black.pngData()); try original.write(to: source)
        var draft = TelegramMediaDraft(url: source, isVideo: false)
        edits.textStyle = .filled; edits.textFont = .serif; edits.textAlignment = .right
        draft.photo = edits
        let preview = try whiteBounds(TelegramMediaRendering.render(black, edits: edits), red: true)
        let output = try TelegramMediaRendering.exportPhoto(draft, directory: directory)
        let exported = try whiteBounds(XCTUnwrap(UIImage(contentsOfFile: output.path)), red: true)
        XCTAssertEqual(exported.midX, preview.midX, accuracy: 2)
        XCTAssertEqual(exported.midY, preview.midY, accuracy: 2)
        XCTAssertEqual(exported.width, preview.width, accuracy: 3)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
    func testStyledVideoTextSurvivesExportAndStoryEncoding() async throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = try await rotatedBlackVideo(in: directory)
        var draft = TelegramMediaDraft(url: source, isVideo: true)
        draft.video = MediaVideoRange(start: 0.4, duration: 1)
        draft.photo.text = "MM"; draft.photo.textColor = 2
        draft.photo.textStyle = .filled; draft.photo.textFont = .mono
        draft.photo.textAlignment = .right; draft.photo.textPosition.y = 0.75
        let output = try await TelegramMediaRendering.exportVideo(draft, directory: directory)
        let prepared = try await StoryVideoEncoder.encode(output, selection: StoryVideoSelection(start: 0, duration: 1), muted: false, directory: directory)
        for url in [output, prepared.url] {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url)); generator.appliesPreferredTrackTransform = true
            let frame = try generator.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil)
            let bottom = try XCTUnwrap(frame.cropping(to: CGRect(x: 0, y: frame.height / 2, width: frame.width, height: frame.height / 2)))
            let red = try whiteBounds(UIImage(cgImage: bottom), red: true)
            XCTAssertGreaterThan(red.midX / CGFloat(frame.width), 0.8)
            XCTAssertGreaterThan(red.width / CGFloat(frame.width), 0.07)
            XCTAssertLessThan(red.width / CGFloat(frame.width), 0.25)
        }
    }
    func testTransformedTextSurvivesJPEGExportWithoutChangingSource() throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let black = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { _ in
            UIColor.black.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 400, height: 400))
        }
        let source = directory.appendingPathComponent("source.png")
        let data = try XCTUnwrap(black.pngData()); try data.write(to: source)
        var draft = TelegramMediaDraft(url: source, isVideo: false)
        draft.photo.text = "MMMM"; draft.photo.textPosition = CGPoint(x: 0.7, y: 0.3)
        draft.photo.textRotation = .pi / 2; draft.photo.textScale = 1.5
        let output = try TelegramMediaRendering.exportPhoto(draft, directory: directory)
        let bounds = try whiteBounds(XCTUnwrap(UIImage(contentsOfFile: output.path)))
        XCTAssertGreaterThan(bounds.midX, 260); XCTAssertLessThan(bounds.midY, 140)
        XCTAssertGreaterThan(bounds.height, bounds.width * 2)
        XCTAssertEqual(try Data(contentsOf: source), data)
        XCTAssertTrue(draft.photo.hasChanges)
    }
    func testVideoExportsSelectedRangeAndDropsAudioOnlyWhenMuted() async throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        var draft = TelegramMediaDraft(url: source, isVideo: true)
        draft.video = MediaVideoRange(start: 1, duration: 1.5)
        for muted in [false, true] {
            draft.muted = muted
            let output = try await TelegramMediaRendering.exportVideo(draft, directory: directory)
            let info = try await StoryVideoEncoder.inspect(output)
            XCTAssertEqual(info.duration, 1.5, accuracy: 0.08)
            XCTAssertEqual(info.hasAudio, !muted)
            XCTAssertEqual(output.pathExtension, "mp4")
            XCTAssertNotEqual(output, source)
        }
    }
    private func rotatedBlackVideo(in directory: URL) async throws -> URL {
        let url = directory.appendingPathComponent("rotated-source.mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 100])
        input.transform = CGAffineTransform(rotationAngle: .pi / 2).translatedBy(x: 0, y: -100)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 100])
        writer.add(input)
        XCTAssertTrue(writer.startWriting()); writer.startSession(atSourceTime: .zero)
        for frame in 0..<20 {
            while !input.isReadyForMoreMediaData {
                if writer.status == .failed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                await Task.yield()
            }
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 160, 100, kCVPixelFormatType_32ARGB, nil, &buffer), kCVReturnSuccess)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixels)
            for y in 0..<100 { for x in 0..<160 {
                let i = y * stride + x * 4
                bytes[i] = 255; bytes[i + 1] = x < 80 && y < 50 ? 220 : 0
                bytes[i + 2] = 0; bytes[i + 3] = 0
            } }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(frame), timescale: 10)))
        }
        input.markAsFinished(); await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }
    func testVideoAnnotationsSurviveRotationTrimmingAndEveryExportedFrame() async throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = try await rotatedBlackVideo(in: directory)
        let original = try Data(contentsOf: source)
        var draft = TelegramMediaDraft(url: source, isVideo: true)
        draft.hasSpoiler = true // Sending metadata must not obscure exported video frames.
        draft.video = MediaVideoRange(start: 0.4, duration: 1)
        draft.photo.text = "MMMM"; draft.photo.textPosition = CGPoint(x: 0.65, y: 0.72)
        draft.photo.textScale = 1.3; draft.photo.textRotation = .pi / 2
        draft.photo.strokes = [.init(points: [CGPoint(x: 0.15, y: 0.18), CGPoint(x: 0.65, y: 0.18)], color: 0)]
        let output = try await TelegramMediaRendering.exportVideo(draft, directory: directory)
        let info = try await StoryVideoEncoder.inspect(output)
        XCTAssertEqual(info.duration, 1, accuracy: 0.08); XCTAssertFalse(info.hasAudio)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output)); generator.appliesPreferredTrackTransform = true
        let sourceGenerator = AVAssetImageGenerator(asset: AVURLAsset(url: source)); sourceGenerator.appliesPreferredTrackTransform = true
        let sourceFrame = try sourceGenerator.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil)
        let originalRed = try whiteBounds(UIImage(cgImage: sourceFrame), red: true)
        for time in [0.1, 0.5, 0.9] {
            let frame = try generator.copyCGImage(at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil)
            XCTAssertEqual(frame.width, 100); XCTAssertEqual(frame.height, 160)
            let exportedRed = try whiteBounds(UIImage(cgImage: frame), red: true)
            XCTAssertEqual(exportedRed.midX, originalRed.midX, accuracy: 3)
            XCTAssertEqual(exportedRed.midY, originalRed.midY, accuracy: 3)
            let top = try XCTUnwrap(frame.cropping(to: CGRect(x: 0, y: 0, width: 100, height: 80)))
            let bottom = try XCTUnwrap(frame.cropping(to: CGRect(x: 0, y: 80, width: 100, height: 80)))
            let stroke = try whiteBounds(UIImage(cgImage: top))
            XCTAssertEqual(stroke.midX, 40, accuracy: 3); XCTAssertEqual(stroke.midY, 29, accuracy: 3)
            XCTAssertGreaterThan(stroke.width, 45)
            let text = try whiteBounds(UIImage(cgImage: bottom))
            XCTAssertEqual(text.midX, 65, accuracy: 4); XCTAssertEqual(text.midY + 80, 115, accuracy: 4)
            XCTAssertGreaterThan(text.height, text.width * 2)
        }
        let prepared = try await StoryVideoEncoder.encode(output, selection: StoryVideoSelection(start: 0, duration: 1), muted: false, directory: directory)
        let storyGenerator = AVAssetImageGenerator(asset: AVURLAsset(url: prepared.url)); storyGenerator.appliesPreferredTrackTransform = true
        let storyFrame = try storyGenerator.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil)
        XCTAssertEqual(storyFrame.width, 720); XCTAssertEqual(storyFrame.height, 1280)
        let storyTop = try XCTUnwrap(storyFrame.cropping(to: CGRect(x: 0, y: 0, width: 720, height: 640)))
        let storyStroke = try whiteBounds(UIImage(cgImage: storyTop))
        XCTAssertEqual(storyStroke.midX, 288, accuracy: 15); XCTAssertEqual(storyStroke.midY, 273, accuracy: 15)
        let storyBottom = try XCTUnwrap(storyFrame.cropping(to: CGRect(x: 0, y: 640, width: 720, height: 640)))
        let storyText = try whiteBounds(UIImage(cgImage: storyBottom))
        XCTAssertEqual(storyText.midX, 468, accuracy: 25); XCTAssertEqual(storyText.midY + 640, 892, accuracy: 25)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
    func testAnnotatedVideoRetainsAudioUnlessMuted() async throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        var draft = TelegramMediaDraft(url: source, isVideo: true)
        draft.video = MediaVideoRange(start: 1, duration: 0.5); draft.photo.text = "Video"
        for muted in [false, true] {
            draft.muted = muted
            let output = try await TelegramMediaRendering.exportVideo(draft, directory: directory)
            let info = try await StoryVideoEncoder.inspect(output)
            XCTAssertEqual(info.hasAudio, !muted); XCTAssertEqual(info.duration, 0.5, accuracy: 0.08)
        }
    }
    func testCorruptVideoDoesNotLeaveExportedFile() async throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("invalid.mov"); try Data([0, 1, 2]).write(to: source)
        do { _ = try await TelegramMediaRendering.exportVideo(TelegramMediaDraft(url: source, isVideo: true), directory: directory); XCTFail("Must reject corrupt video") }
        catch { XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["invalid.mov"]) }
    }
    func testAlbumPreservesOrderCaptionsReplyAndTopic() throws {
        var requests: [[String: Any]] = []
        let store = TelegramStore(requestSender: { requests.append($0) }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready
        // Forum-topic serialization belongs to a supergroup; private payment checks have separate tests.
        store.handle(["@type": "chat", "id": Int64(44), "title": "测试", "type": ["@type": "chatTypeSupergroup", "supergroup_id": Int64(88), "is_channel": false], "permissions": ChatPermissions.all.tdPermissions])
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("one.jpg"), second = directory.appendingPathComponent("two.mp4")
        try Data([1]).write(to: first); try Data([2]).write(to: second)
        let media = [TelegramMediaOutput(url: first, isVideo: false, caption: "照片", hasSpoiler: true), TelegramMediaOutput(url: second, isVideo: true, caption: "视频")]
        XCTAssertNil(store.sendEditedMedia(media, to: 44, replyingTo: 123, topicID: 88))
        let request = try XCTUnwrap(requests.last(where: { $0.string("@type") == "sendMessageAlbum" }))
        let contents = try XCTUnwrap(request["input_message_contents"] as? [[String: Any]])
        XCTAssertEqual(contents.map { $0.bool("has_spoiler") }, [true, false])
        XCTAssertEqual(contents.map { $0.string("@type") }, ["inputMessagePhoto", "inputMessageVideo"])
        XCTAssertEqual(contents.map { $0.object("caption").string("text") }, ["照片", "视频"])
        XCTAssertEqual(contents[0].object("photo").object("photo").string("path"), first.path)
        XCTAssertEqual(contents[1].object("video").object("video").string("path"), second.path)
        XCTAssertEqual(request.object("reply_to").int64("message_id"), 123)
        XCTAssertEqual(request.object("topic_id").int("forum_topic_id"), 88)
        XCTAssertNil(store.sendEditedMedia([media[0]], to: 44))
        XCTAssertEqual(requests.last?.string("@type"), "sendMessage")
        XCTAssertTrue(requests.last?.object("input_message_content").bool("has_spoiler") == true)
        XCTAssertEqual(requests.last?.object("input_message_content").object("caption").string("text"), "照片")
        var video = media[1]; video.hasSpoiler = true
        XCTAssertNil(store.sendEditedMedia([video], to: 44))
        XCTAssertTrue(requests.last?.object("input_message_content").bool("has_spoiler") == true)
        XCTAssertEqual(requests.last?.object("input_message_content").object("caption").string("text"), "视频")
    }
    func testInvalidSelectionAndPermissionChangesNeverSubmit() throws {
        var requests: [[String: Any]] = []
        let store = TelegramStore(requestSender: { requests.append($0) }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready
        var permissions = ChatPermissions.all; permissions.canSendVideos = false
        store.handle(["@type": "chat", "id": Int64(44), "title": "测试", "type": ["@type": "chatTypeBasicGroup", "basic_group_id": Int64(44)], "permissions": permissions.tdPermissions])
        let output = TelegramMediaOutput(url: URL(fileURLWithPath: "/missing"), isVideo: true, caption: "")
        XCTAssertNotNil(store.sendEditedMedia([], to: 44))
        XCTAssertNotNil(store.sendEditedMedia(Array(repeating: output, count: 11), to: 44))
        XCTAssertNotNil(store.sendEditedMedia([output], to: 44))
        XCTAssertNotNil(store.sendEditedMedia([.init(url: output.url, isVideo: false, caption: "")], to: 44))
        XCTAssertFalse(requests.contains { ["sendMessage", "sendMessageAlbum"].contains($0.string("@type")) })
    }
    func testSpoilerIsMetadataAndNeverBakedIntoExportedPhoto() throws {
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.png")
        let original = try XCTUnwrap(image().pngData()); try original.write(to: source)
        var draft = TelegramMediaDraft(url: source, isVideo: false)
        XCTAssertFalse(draft.hasSpoiler)
        draft.photo.quarterTurns = 1
        draft.photo.brightness = 0.1
        let plain = try TelegramMediaRendering.exportPhoto(draft, directory: directory)
        let edits = draft.photo
        draft.hasSpoiler = true
        XCTAssertEqual(draft.photo, edits)
        let hidden = try TelegramMediaRendering.exportPhoto(draft, directory: directory)
        XCTAssertEqual(try Data(contentsOf: plain), try Data(contentsOf: hidden))
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testSecretChatRejectsSpoilerBeforeSubmittingButStillAllowsPlainPhoto() throws {
        var requests: [[String: Any]] = []
        let store = TelegramStore(requestSender: { requests.append($0) }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready
        store.handle(["@type": "chat", "id": Int64(44), "title": "秘密聊天",
                      "type": ["@type": "chatTypeSecret", "secret_chat_id": 7, "user_id": Int64(44)], "permissions": ChatPermissions.all.tdPermissions])
        let directory = try directory(); defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("photo.jpg"); try Data([1]).write(to: source)
        var media = TelegramMediaOutput(url: source, isVideo: false, caption: "", hasSpoiler: true)
        XCTAssertEqual(store.sendEditedMedia([media], to: 44), "秘密聊天不支持防剧透遮罩")
        XCTAssertFalse(requests.contains { $0.string("@type") == "sendMessage" })
        media.hasSpoiler = false
        XCTAssertNil(store.sendEditedMedia([media], to: 44))
        XCTAssertFalse(try XCTUnwrap(requests.last).object("input_message_content").bool("has_spoiler"))
    }

    func testPaidDirectMessageKeepsMediaCaption() {
        let content = DirectMessageContent.file(URL(fileURLWithPath: "/tmp/example.jpg"), kind: .photo, caption: "编辑后的说明", hasSpoiler: true)
        XCTAssertEqual(content.payload.object("caption").string("text"), "编辑后的说明")
        XCTAssertTrue(content.payload.bool("has_spoiler"))
        XCTAssertFalse(DirectMessageContent.file(URL(fileURLWithPath: "/tmp/plain.jpg"), kind: .photo).payload.bool("has_spoiler"))
    }
}


extension TelegramMediaEditingTests {
    func testPreviewSerializesCancelledWorkAndRetainsOriginalForFurtherAdjustments() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("preview.jpg")
        try XCTUnwrap(image().jpegData(compressionQuality: 0.9)).write(to: source)
        let renderer = PhotoPreviewRenderer()
        let first = try await renderer.render(url: source, edits: .init(), uncropped: false)
        try FileManager.default.removeItem(at: source)
        var edits = MediaPhotoEdits(); edits.brightness = 0.3
        let next = try await renderer.render(url: source, edits: edits, uncropped: false)
        XCTAssertEqual(first.size, next.size)
        XCTAssertNotEqual(first.pngData(), next.pngData())
        let cancelled = Task { try await renderer.render(url: root.appendingPathComponent("missing.jpg"), edits: edits, uncropped: false) }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Cancelled work must not produce a preview") }
        catch { XCTAssertTrue(error is CancellationError, "Cancellation must precede reading the missing source") }
    }

    func testInlineGIFDecodesOneScaledFrameAtATimeAndLoopsWithOriginalDelays() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("long.gif")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 3, nil))
        for color in [UIColor.red, .green, .blue] {
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            let frame = UIGraphicsImageRenderer(size: CGSize(width: 500, height: 500), format: format).image { _ in
                color.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 500, height: 500))
            }
            CGImageDestinationAddImage(destination, try XCTUnwrap(frame.cgImage),
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.12]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let decoder = InlineGIFDecoder(path: url.path)
        var first: Data?
        for index in 0..<4 {
            let decoded = await decoder.nextFrame()
            let (frame, delay) = try XCTUnwrap(decoded)
            XCTAssertLessThanOrEqual(frame.size.width, 320)
            XCTAssertEqual(delay, 0.12, accuracy: 0.01)
            if index == 0 { first = frame.pngData() }
            if index == 3 { XCTAssertEqual(frame.pngData(), first) }
        }
    }

    func testInlinePlaybackVisibilityExcludesClippedRowsAndNeighborPages() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        let clip = UIView(frame: CGRect(x: 0, y: 100, width: 390, height: 200)); clip.clipsToBounds = true
        window.addSubview(clip); window.isHidden = false
        defer { window.isHidden = true }
        let media = UIView(frame: CGRect(x: 10, y: 10, width: 64, height: 64)); clip.addSubview(media)
        XCTAssertTrue(InlinePlaybackObserver.isVisible(media))
        media.frame.origin.x = 400
        XCTAssertFalse(InlinePlaybackObserver.isVisible(media))
        media.frame.origin = CGPoint(x: 10, y: 220)
        XCTAssertFalse(InlinePlaybackObserver.isVisible(media))
        media.frame.origin = CGPoint(x: 10, y: 10); clip.isHidden = true
        XCTAssertFalse(InlinePlaybackObserver.isVisible(media))
    }
}
