import UIKit
import XCTest
@testable import Wegram

final class VideoStickerCacheTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VideoStickerCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    func testWriterReaderRoundtrip() throws {
        let cacheURL = temporaryDirectory.appendingPathComponent("roundtrip.wsvfc")
        let images = [
            try makeImage(color: .red, width: 32, height: 24),
            try makeImage(color: .green, width: 32, height: 24),
            try makeImage(color: .blue, width: 32, height: 24)
        ]

        let finished = expectation(description: "cache finalized")
        var completedURL: URL?
        let writer = try XCTUnwrap(VideoStickerFrameCacheWriter(
            url: cacheURL,
            width: 32,
            height: 24,
            bytesPerRow: 32 * 4,
            frameDuration: 0.1,
            completionQueue: DispatchQueue(label: "VideoStickerCacheTests.completion"),
            completion: {
                completedURL = $0
                finished.fulfill()
            }
        ))
        images.forEach { writer.append($0) }
        writer.finish()
        wait(for: [finished], timeout: 5)

        XCTAssertEqual(completedURL, cacheURL)
        let reader = try XCTUnwrap(VideoStickerFrameCacheReader(url: cacheURL))
        XCTAssertEqual(reader.frameCount, images.count)
        XCTAssertEqual(reader.width, 32)
        XCTAssertEqual(reader.height, 24)
        XCTAssertEqual(reader.frameDuration, 0.1, accuracy: 0.0001)

        for (index, source) in images.enumerated() {
            let frame = try XCTUnwrap(reader.frame(at: index)?.cgImage)
            XCTAssertEqual(frame.width, 32)
            XCTAssertEqual(frame.height, 24)
            XCTAssertEqual(frame.dataProvider?.data as Data?, source.dataProvider?.data as Data?, "frame \(index) must survive compression")
        }
        XCTAssertNil(reader.frame(at: images.count))
    }

    func testReaderRejectsCorruptFiles() throws {
        let corrupt = temporaryDirectory.appendingPathComponent("corrupt.wsvfc")
        try Data(repeating: 0x73, count: 8192).write(to: corrupt)
        XCTAssertNil(VideoStickerFrameCacheReader(url: corrupt))

        let truncated = temporaryDirectory.appendingPathComponent("truncated.wsvfc")
        try Data(repeating: 0, count: 64).write(to: truncated)
        XCTAssertNil(VideoStickerFrameCacheReader(url: truncated))
    }

    func testVideoStickerUsesDiskCacheFromSecondLoop() async throws {
        let videoURL = try VideoStickerTestMedia.write(to: temporaryDirectory)
        let cacheURL = await withStickerFrameQueue {
            VideoStickerFrameCache.url(for: videoURL.path, maxDimension: 32)
        }
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let source = VideoStickerFrameSource(path: videoURL.path, pixelSize: 32, cachingEnabled: true)
        defer { stickerFrameQueue.async { source.dispose() } }

        func runLoop() async -> Int {
            var frames = 0
            while true {
                let step = await withStickerFrameQueue { source.step(loops: true) }
                switch step {
                case .frame:
                    frames += 1
                case .rewound:
                    return frames
                case .ended:
                    return -1
                }
            }
        }

        let firstLoopFrames = await runLoop()
        XCTAssertEqual(firstLoopFrames, 4, "sample clip has four frames")

        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if await withStickerFrameQueue({ source.isReadingFromCache }) { break }
            let frames = await runLoop()
            XCTAssertEqual(frames, 4)
            try await Task.sleep(for: .milliseconds(10))
        }

        let readingCache = await withStickerFrameQueue { source.isReadingFromCache }
        XCTAssertTrue(readingCache, "playback should switch to the disk cache after the writer finishes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path))

        let cachedLoopFrames = await runLoop()
        XCTAssertEqual(cachedLoopFrames, 4)
    }

    private func makeImage(color: UIColor, width: Int, height: Int) throws -> CGImage {
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ))
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}

enum VideoStickerTestMedia {
    static func write(to directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("sample.webm")
        let data = try XCTUnwrap(Data(base64Encoded: videoSticker))
        try data.write(to: url)
        return url
    }

    // Four-frame 32x32 10 fps transparent VP9 WebM used by the decoder checks.
    private static let videoSticker =
        "GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQJChYECGFOAZwEAAAAAAAPfEU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZU" +
        "rmtTrIHWTbuMU6uEElTDZ1OsggEnTbuMU6uEHFO7a1OsggPJ7AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" +
        "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmsCrXsYMPQkBNgIxM" +
        "YXZmNjIuMy4xMDBXQYxMYXZmNjIuMy4xMDBEiYhAeQAAAAAAABZUrmvMrgEAAAAAAABD14EBc8WI/V1NKN2RGoycgQAitZyDdW5k" +
        "iIEAhoVWX1ZQOYOBASPjg4QF9eEA4JSwgSC6gSCagQJTwIEBVbCEVbmBARJUw2dAf3Nzn2PAgGfImUWjh0VOQ09ERVJEh4xMYXZm" +
        "NjIuMy4xMDBzc9pjwItjxYj9XU0o3ZEajGfIpUWjh0VOQ09ERVJEh5hMYXZjNjIuMTEuMTAwIGxpYnZweC12cDlnyKFFo4hEVVJB" +
        "VElPTkSHkzAwOjAwOjAwLjQwMDAwMDAwMAAfQ7Z1QhfngQCgQIqh04EAAACCSYNCAAHwAfYAOCQcGAAAAJB9jr2jcJwGAABje9yv" +
        "Nb0gvnrbvQeWmefyeBNrhx25ReAweD1uTsTSniSksEL7Zo9PxWJepxjkVpb3rORgdaGyprDugQGlq4JJg0IAAfAB9gA4JBwYAAAA" +
        "IAAAY3z///91fiBAf///urogE8rczhpJ9oCgQKmhQIqBAGQAhgBAkpwAQAAACXqMCwWSas6QAH6KDxrv3+pX6l7UWU8vIop8GoOv" +
        "2bW/LFvWaGn7CIDRupc/Ph+kRtJs2tU1jg3hWnQaCH5qPVRNiczoYNPMBgMnsp3BYgdr8KQtV1C1t4LZdKA1o25Wk3G9/c7ycK31" +
        "z6ZGroR7k/n+RnPkKeZrlltbZAB1oZamlO6BAaWPhgBAkpwAQAAAAgAATIkA+4GcoLGhlIEAyACGAECSnABAAAACAABS6WgAdaGV" +
        "ppPugQGljoYAQJKcAEAAAAIAAENA+4GcoECloUCHgQEsAIYAQJKcAEAAAAQtWgAAfooPGqXinu0YeNImSHtdit2WH68BSq0Z+EoB" +
        "nE4QAX8nPAvc7AmWXjcHN/bU/n74iW4zmf5Uk2tUjiKZdgUMWnJ1BIH71cpZlOMKLSS394qZo+6g4MzLm0C/Rfy3HYOHjdTheGaZ" +
        "HiGwFij6uNgyww2y2BoAdaGVppPugQGljoYAQJKcAEAAAAIAAENA+4GcHFO7a5G7j7OBALeK94EB8YIBrPCBAw=="
}
