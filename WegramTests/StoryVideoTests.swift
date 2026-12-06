import XCTest
import AVFoundation
@testable import Wegram

final class StoryVideoTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "mp4")
            ?? Bundle.main.url(forResource: name, withExtension: "mp4"))
    }
    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    func testSelectionRejectsInvalidAndOutOfBoundsRanges() {
        for selection in [StoryVideoSelection(start: -1, duration: 1), .init(start: 0, duration: 0),
                          .init(start: 0, duration: 61), .init(start: 65, duration: 1),
                          .init(start: .nan, duration: 1), .init(start: 0, duration: .infinity)] {
            XCTAssertFalse(selection.isValid(sourceDuration: 65))
        }
        XCTAssertTrue(StoryVideoSelection(start: 5, duration: 60).isValid(sourceDuration: 65))
        XCTAssertFalse(StoryVideoSelection(start: 0, duration: 1).isValid(sourceDuration: .infinity))
    }
    func testTransformPreservesFullFrameAndCentersLandscapePortraitRotationAndMirror() throws {
        for (size, transform) in [(CGSize(width: 320, height: 180), CGAffineTransform.identity),
                                  (CGSize(width: 180, height: 320), .identity),
                                  (CGSize(width: 320, height: 180), CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 180, ty: 0)),
                                  (CGSize(width: 320, height: 180), CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 320, ty: 0))] {
            let result = CGRect(origin: .zero, size: size).applying(try StoryVideoEncoder.fitTransform(size: size, preferred: transform))
            XCTAssertEqual(result.midX, 360, accuracy: 0.001); XCTAssertEqual(result.midY, 640, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(result.minX, -0.001); XCTAssertGreaterThanOrEqual(result.minY, -0.001)
            XCTAssertLessThanOrEqual(result.maxX, 720.001); XCTAssertLessThanOrEqual(result.maxY, 1280.001)
            XCTAssertTrue(abs(result.width - 720) < 0.001 || abs(result.height - 1280) < 0.001)
        }
        XCTAssertThrowsError(try StoryVideoEncoder.fitTransform(size: .zero, preferred: .identity))
    }
    func testInspectSoundAndLongSilentSource() async throws {
        let sound = try await StoryVideoEncoder.inspect(fixture("story-video"))
        XCTAssertEqual(sound.duration, 4, accuracy: 0.1); XCTAssertTrue(sound.hasAudio)
        let silent = try await StoryVideoEncoder.inspect(fixture("story-long"))
        XCTAssertEqual(silent.duration, 65, accuracy: 0.1); XCTAssertFalse(silent.hasAudio)
    }
    func testHEVCOutputHasCorrectDimensionsAudioDurationKeyframesAndFastStart() async throws {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let prepared = try await StoryVideoEncoder.encode(fixture("story-video"), selection: .init(start: 1, duration: 2.2), muted: false, directory: folder)
        XCTAssertFalse(prepared.isAnimation); XCTAssertEqual(prepared.duration, 2.2, accuracy: 0.001)
        try await checkOutput(prepared, audio: true, duration: 2.2)
    }
    func testRotatedMutedOutputHasNoAudioAndUprightGeometry() async throws {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let source = AVURLAsset(url: try fixture("story-rotated"))
        let sourceTracks = try await source.loadTracks(withMediaType: .video)
        let sourceTrack = try XCTUnwrap(sourceTracks.first)
        let sourceTransform = try await sourceTrack.load(.preferredTransform)
        XCTAssertNotEqual(sourceTransform, .identity, "The fixture must carry real rotation metadata")
        let sourceSize = try await sourceTrack.load(.naturalSize)
        let displayedSize = CGRect(origin: .zero, size: sourceSize).applying(sourceTransform).size
        XCTAssertLessThan(displayedSize.width, displayedSize.height)
        let prepared = try await StoryVideoEncoder.encode(fixture("story-rotated"), selection: .init(start: 0.5, duration: 1), muted: true, directory: folder)
        XCTAssertTrue(prepared.isAnimation)
        try await checkOutput(prepared, audio: false, duration: 1)
        let asset = AVURLAsset(url: prepared.url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let transform = try await track.load(.preferredTransform)
        XCTAssertEqual(transform, .identity)
        // Rotation is baked into the encoded frame, rather than left as track metadata.
        let generator = AVAssetImageGenerator(asset: asset)
        let image = try await generator.image(at: .zero).image
        XCTAssertEqual(image.width, 720); XCTAssertEqual(image.height, 1280)
        // A truly rotated 16:9 source fills this 9:16 canvas. Without rotation,
        // both rows would be black letterboxing even though output dimensions pass.
        var rgba = [UInt8](repeating: 0, count: 720 * 1280 * 4)
        try rgba.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 720, height: 1280, bitsPerComponent: 8,
                                                 bytesPerRow: 720 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 720, height: 1280))
        }
        for row in [64, 1216] {
            let brightness = (0..<720).reduce(0) { total, x in
                let offset = (row * 720 + x) * 4
                return total + Int(rgba[offset]) + Int(rgba[offset + 1]) + Int(rgba[offset + 2])
            }
            XCTAssertGreaterThan(brightness, 10_000, "Portrait content must reach both ends of the output frame")
        }
    }
    func testLongSilentSourceCanTrimNonzeroRange() async throws {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let prepared = try await StoryVideoEncoder.encode(fixture("story-long"), selection: .init(start: 62, duration: 1), muted: false, directory: folder)
        XCTAssertTrue(prepared.isAnimation)
        try await checkOutput(prepared, audio: false, duration: 1)
    }
    func testFullMinuteOutputKeepsEncodedSamplesWithinTDLibDurationLimit() async throws {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let prepared = try await StoryVideoEncoder.encode(fixture("story-long"), selection: .init(start: 5, duration: 60), muted: false, directory: folder)
        XCTAssertLessThanOrEqual(prepared.duration, 60)
        XCTAssertEqual(prepared.duration, 60, accuracy: 0.001)
        try await checkOutput(prepared, audio: false, duration: 60)
    }
    func testInvalidRangeAndCancellationLeaveNoOutput() async throws {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        do {
            _ = try await StoryVideoEncoder.encode(fixture("story-video"), selection: .init(start: 3, duration: 2), muted: false, directory: folder)
            XCTFail("Invalid range accepted")
        } catch {}
        let url = try fixture("story-long")
        let task = Task { try await StoryVideoEncoder.encode(url, selection: .init(start: 0, duration: 60), muted: false, directory: folder) }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled conversion succeeded") } catch is CancellationError {} catch { XCTFail("Unexpected cancellation: \(error)") }
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        XCTAssertTrue(leftovers.isEmpty, "Leftover output: \(leftovers)")
    }
    func testCancellationDuringConversionRemovesPartialMP4() async throws {
        let folder = directory(); defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = folder.appendingPathComponent("existing.mp4"), preserved = Data("existing".utf8)
        try preserved.write(to: existing)
        let url = try fixture("story-long")
        let task = Task { try await StoryVideoEncoder.encode(url, selection: .init(start: 0, duration: 60), muted: false, directory: folder) }
        var beganWriting = false
        for _ in 0..<400 {
            if let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]),
               files.compactMap({ $0 as? URL }).contains(where: {
                   guard let values = try? $0.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
                   return values.isRegularFile == true && (values.fileSize ?? 0) > 32
               }) {
                beganWriting = true; break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Conversion was not cancelled") } catch is CancellationError {} catch { XCTFail("Unexpected failure: \(error)") }
        XCTAssertTrue(beganWriting, "Exercise cancellation after output writing starts")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(leftovers, ["existing.mp4"], "Leftover output: \(leftovers)")
        XCTAssertEqual(try Data(contentsOf: existing), preserved, "Other pending uploads must remain untouched")
    }
    private func checkOutput(_ prepared: StoryVideoEncoder.Prepared, audio: Bool, duration: Double) async throws {
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: prepared.url.deletingLastPathComponent().path), [prepared.url.lastPathComponent])
        let asset = AVURLAsset(url: prepared.url)
        let actualDuration = try await asset.load(.duration).seconds
        XCTAssertEqual(actualDuration, duration, accuracy: 0.05)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(tracks.first)
        let size = try await video.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 720, height: 1280))
        let formats = try await video.load(.formatDescriptions)
        let format = try XCTUnwrap(formats.first)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), kCMVideoCodecType_HEVC)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(!audioTracks.isEmpty, audio)
        let wire = prepared.content
        XCTAssertEqual(wire.string("@type"), "inputStoryContentVideo"); XCTAssertEqual(wire.object("video").string("path"), prepared.url.path)
        XCTAssertEqual(wire["cover_frame_timestamp"] as? Double, 0); XCTAssertEqual(wire["is_animation"] as? Bool, !audio)
        let data = try Data(contentsOf: prepared.url)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.mpeg-4")
        attachment.name = "HEVC-\(audio ? "sound" : "silent")-\(duration).mp4"; attachment.lifetime = .keepAlways; add(attachment)
        var offset = 0, boxes: [String] = []
        while offset + 8 <= data.count {
            let count = data[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            let type = String(data: data[(offset + 4)..<(offset + 8)], encoding: .ascii) ?? "?"
            boxes.append(type)
            guard count >= 8, Int(count) <= data.count - offset else { break }
            offset += Int(count)
        }
        XCTAssertLessThan(try XCTUnwrap(boxes.firstIndex(of: "moov")), try XCTUnwrap(boxes.firstIndex(of: "mdat")))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        reader.add(output); XCTAssertTrue(reader.startReading())
        var keys: [Double] = [], last: Double = 0, mediaEnd: Double = 0
        var frameCount = 0
        while let sample = output.copyNextSampleBuffer() {
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sample)
            if CMSampleBufferGetNumSamples(sample) == 0 {
                XCTAssertEqual(CMSampleBufferGetTotalSampleSize(sample), 0)
                continue // AVAssetReader also returns empty trim/empty-media markers.
            }
            XCTAssertTrue(timestamp.isNumeric, "Every encoded frame needs a presentation timestamp")
            guard timestamp.isNumeric else { continue }
            last = timestamp.seconds
            frameCount += 1
            let frameDuration = CMSampleBufferGetDuration(sample)
            XCTAssertTrue(frameDuration.isNumeric)
            if frameDuration.isNumeric { mediaEnd = max(mediaEnd, last + frameDuration.seconds) }
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
            if attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true { keys.append(last) }
        }
        XCTAssertEqual(reader.status, .completed); XCTAssertFalse(keys.isEmpty)
        XCTAssertEqual(frameCount, Int(ceil(duration * 30)), "Sparse source frames must cover the entire output timeline")
        XCTAssertEqual(mediaEnd, duration, accuracy: 0.05, "Actual encoded samples must match the declared story duration")
        XCTAssertEqual(keys.first ?? -1, 0, accuracy: 0.05)
        for (a, b) in zip(keys, keys.dropFirst()) { XCTAssertLessThanOrEqual(b - a, 1.05) }
        XCTAssertLessThanOrEqual(last - (keys.last ?? 0), 1.05)
    }
}
