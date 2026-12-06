import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers

/// Copy Photos' temporary file before the transferable callback returns.
struct StoryMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let suffix = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + suffix)
            try FileManager.default.copyItem(at: received.file, to: url)
            return StoryMovie(url: url)
        }
    }
}

struct StoryVideoSelection: Equatable {
    var start: Double
    var duration: Double
    func isValid(sourceDuration: Double) -> Bool {
        start.isFinite && duration.isFinite && sourceDuration.isFinite && start >= 0 && duration > 0 && duration <= 60
            && start + duration <= sourceDuration + 0.001
    }
}

enum StoryVideoEncoder {
    struct Info {
        let duration: Double
        let hasAudio: Bool
    }
    struct Prepared {
        let url: URL
        let duration: Double
        let isAnimation: Bool
        var content: [String: Any] {
            ["@type": "inputStoryContentVideo", "video": ["@type": "inputFileLocal", "path": url.path],
             "added_sticker_file_ids": [], "duration": duration, "cover_frame_timestamp": 0.0, "is_animation": isAnimation]
        }
    }
    enum Failure: LocalizedError {
        case invalidVideo, invalidRange, unsupportedEncoder, conversionFailed
        var errorDescription: String? {
            switch self {
            case .invalidVideo: return "无法读取视频，请选择其他视频"
            case .invalidRange: return "请选择不超过 60 秒的视频片段"
            case .unsupportedEncoder: return "当前设备无法将视频转换为动态所需的 H.265 格式"
            case .conversionFailed: return "视频处理失败，请重试或选择其他视频"
            }
        }
    }
    static func inspect(_ url: URL) async throws -> Info {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { throw Failure.invalidVideo }
        return Info(duration: duration, hasAudio: !(try await asset.loadTracks(withMediaType: .audio)).isEmpty)
    }
    /// Normalize rotation and letterbox without cropping, in the same way as photo stories.
    static func fitTransform(size: CGSize, preferred: CGAffineTransform) throws -> CGAffineTransform {
        let rect = CGRect(origin: .zero, size: size).applying(preferred)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              rect.minX.isFinite, rect.minY.isFinite, rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else { throw Failure.invalidVideo }
        let scale = min(720 / rect.width, 1280 / rect.height)
        return preferred.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: (720 - rect.width * scale) / 2, y: (1280 - rect.height * scale) / 2))
    }
    static func encode(_ url: URL, selection: StoryVideoSelection, muted: Bool, directory: URL) async throws -> Prepared {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard selection.isValid(sourceDuration: duration) else { throw Failure.invalidRange }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.invalidVideo }
        let size = try await track.load(.naturalSize), transform = try await track.load(.preferredTransform)
        let audio = muted ? nil : try await asset.loadTracks(withMediaType: .audio).first
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID().uuidString
        let staging = directory.appendingPathComponent(".story-video-" + id, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        // AVAssetWriter may create .sb-* sidecars during network optimization.
        // Keep them isolated so cancellation cleans up only this conversion.
        defer { try? FileManager.default.removeItem(at: staging) }
        let outputURL = staging.appendingPathComponent(id + ".mp4")
        let destination = directory.appendingPathComponent(id + ".mp4")
        do {
            let reader = try AVAssetReader(asset: asset)
            let range = CMTimeRange(start: CMTime(seconds: selection.start, preferredTimescale: 60000),
                                    duration: CMTime(seconds: selection.duration, preferredTimescale: 60000))
            reader.timeRange = range
            let composition = AVMutableVideoComposition()
            composition.renderSize = CGSize(width: 720, height: 1280)
            composition.frameDuration = CMTime(value: 1, timescale: 30)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = range
            instruction.backgroundColor = CGColor(gray: 0, alpha: 1)
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            layer.setTransform(try fitTransform(size: size, preferred: transform), at: range.start)
            instruction.layerInstructions = [layer]; composition.instructions = [instruction]
            let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            videoOutput.videoComposition = composition; videoOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(videoOutput) else { throw Failure.invalidVideo }
            reader.add(videoOutput)
            let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: 720, AVVideoHeightKey: 1280,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000,
                    AVVideoMaxKeyFrameIntervalKey: 30, AVVideoMaxKeyFrameIntervalDurationKey: 1.0,
                    AVVideoExpectedSourceFrameRateKey: 30, AVVideoAllowFrameReorderingKey: false]
            ]
            guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else { throw Failure.unsupportedEncoder }
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = false
            guard writer.canAdd(videoInput) else { throw Failure.unsupportedEncoder }
            writer.add(videoInput)
            let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: nil)
            var streams: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(videoOutput, videoInput)]
            if let audio {
                let audioOutput = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
                audioOutput.alwaysCopiesSampleData = false
                let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128000
                ])
                audioInput.expectsMediaDataInRealTime = false
                guard reader.canAdd(audioOutput), writer.canAdd(audioInput) else { throw Failure.conversionFailed }
                reader.add(audioOutput); writer.add(audioInput); streams.append((audioOutput, audioInput))
            }
            let pump = StoryVideoPump(reader: reader, writer: writer, streams: streams, pixels: pixels, range: range)
            try await withTaskCancellationHandler(operation: { try await pump.run() }, onCancel: { pump.cancel() })
            try Task.checkCancellation()
            let encoded = AVURLAsset(url: outputURL)
            let encodedDuration = try await encoded.load(.duration).seconds
            guard encodedDuration.isFinite, encodedDuration > 0, encodedDuration <= 60,
                  !(try await encoded.loadTracks(withMediaType: .video)).isEmpty else { throw Failure.conversionFailed }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: outputURL, to: destination)
            return Prepared(url: destination, duration: encodedDuration, isAnimation: audio == nil)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

/// Serialize both reader streams and cancellation; never block the main actor or buffer a whole movie.
private final class StoryVideoPump: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Wegram.StoryVideoEncoder", qos: .userInitiated)
    private let reader: AVAssetReader
    private let writer: AVAssetWriter
    private let streams: [(AVAssetReaderOutput, AVAssetWriterInput)]
    private let range: CMTimeRange
    private let pixels: AVAssetWriterInputPixelBufferAdaptor
    private var videoFrame: CMSampleBuffer?
    private var nextVideoFrame: CMSampleBuffer?
    private var frameIndex: Int64 = 0
    private var continuation: CheckedContinuation<Void, Error>?
    private var finishedStreams = Set<Int>()
    private var cancelled = false
    private var finished = false
    init(reader: AVAssetReader, writer: AVAssetWriter, streams: [(AVAssetReaderOutput, AVAssetWriterInput)],
         pixels: AVAssetWriterInputPixelBufferAdaptor, range: CMTimeRange) {
        self.reader = reader; self.writer = writer; self.streams = streams; self.pixels = pixels; self.range = range
    }
    func run() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                self.continuation = continuation
                if self.cancelled { self.fail(CancellationError()); return }
                guard self.writer.startWriting() else { self.fail(self.writer.error ?? StoryVideoEncoder.Failure.unsupportedEncoder); return }
                self.writer.startSession(atSourceTime: self.range.start)
                guard self.reader.startReading() else { self.fail(self.reader.error ?? StoryVideoEncoder.Failure.invalidVideo); return }
                for (index, stream) in self.streams.enumerated() {
                    stream.1.requestMediaDataWhenReady(on: self.queue) { [weak self] in self?.copy(stream, index: index) }
                }
            }
        }
    }
    func cancel() {
        queue.async {
            self.cancelled = true
            if self.continuation != nil { self.fail(CancellationError()) }
        }
    }
    private func copy(_ stream: (AVAssetReaderOutput, AVAssetWriterInput), index: Int) {
        guard !finished, !finishedStreams.contains(index) else { return }
        if index == 0 { copyVideo(stream); return }
        while stream.1.isReadyForMoreMediaData {
            guard let sample = stream.0.copyNextSampleBuffer() else {
                if reader.status == .failed { fail(reader.error ?? StoryVideoEncoder.Failure.conversionFailed); return }
                finishStream(stream, index: index); return
            }
            guard stream.1.append(sample) else { fail(writer.error ?? StoryVideoEncoder.Failure.conversionFailed); return }
        }
        if writer.status == .failed { fail(writer.error ?? StoryVideoEncoder.Failure.conversionFailed) }
    }
    private func readVideoFrame(_ output: AVAssetReaderOutput) -> CMSampleBuffer? {
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetImageBuffer(sample) != nil { return sample }
        }
        return nil
    }
    private func copyVideo(_ stream: (AVAssetReaderOutput, AVAssetWriterInput)) {
        // The reader can preserve sparse/VFR source timestamps despite frameDuration.
        // Emit a fixed 30 fps timeline, retaining only the current and next source frame.
        if videoFrame == nil {
            videoFrame = readVideoFrame(stream.0)
            nextVideoFrame = readVideoFrame(stream.0)
        }
        guard videoFrame != nil else { fail(reader.error ?? StoryVideoEncoder.Failure.invalidVideo); return }
        while stream.1.isReadyForMoreMediaData {
            let timestamp = CMTimeAdd(range.start, CMTime(value: frameIndex, timescale: 30))
            if CMTimeCompare(timestamp, range.end) >= 0 {
                videoFrame = nil; nextVideoFrame = nil
                finishStream(stream, index: 0); return
            }
            while let next = nextVideoFrame, CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(next), timestamp) <= 0 {
                videoFrame = next; nextVideoFrame = readVideoFrame(stream.0)
            }
            if reader.status == .failed { fail(reader.error ?? StoryVideoEncoder.Failure.conversionFailed); return }
            guard let sample = videoFrame, let buffer = CMSampleBufferGetImageBuffer(sample),
                  pixels.append(buffer, withPresentationTime: timestamp) else {
                fail(writer.error ?? StoryVideoEncoder.Failure.conversionFailed); return
            }
            frameIndex += 1
        }
        if writer.status == .failed { fail(writer.error ?? StoryVideoEncoder.Failure.conversionFailed) }
    }
    private func finishStream(_ stream: (AVAssetReaderOutput, AVAssetWriterInput), index: Int) {
        stream.1.markAsFinished(); finishedStreams.insert(index)
        if finishedStreams.count == streams.count {
            reader.cancelReading()
            writer.endSession(atSourceTime: range.end)
            writer.finishWriting { self.queue.async {
                guard !self.finished else { return }
                if self.writer.status == .completed {
                    self.finished = true; self.continuation?.resume(); self.continuation = nil
                } else { self.fail(self.writer.error ?? StoryVideoEncoder.Failure.conversionFailed) }
            } }
        }
    }
    private func fail(_ error: Error) {
        guard !finished else { return }
        finished = true; reader.cancelReading(); writer.cancelWriting()
        continuation?.resume(throwing: error); continuation = nil
    }
}
