import Compression
import CryptoKit
import Foundation
import UIKit

/// Disk cache for decoded video sticker frames, modeled on Telegram-iOS
/// `VideoStickerFrameSourceCache`. Frames are LZFSE-compressed RGBA and only
/// published once a full loop has been decoded, so a cache file always holds a
/// complete, playable animation.
enum VideoStickerFrameCache {
    static let maximumFrames = 300
    static let maximumTotalBytes = 128 * 1024 * 1024
    static let maximumFileBytes = 24 * 1024 * 1024
    static let headerSize = 32 + maximumFrames * 8

    fileprivate static let magic: UInt32 = 0x57534643
    fileprivate static let version: UInt32 = 1

    static let directory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("VideoStickerFrames", isDirectory: true)
    }()

    private static let prepare: Void = {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        prune()
    }()

    static func url(for path: String, maxDimension: Int) -> URL {
        _ = prepare
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        var hasher = SHA256()
        hasher.update(data: Data(path.utf8))
        let signature = "|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(maxDimension)|v\(version)"
        hasher.update(data: Data(signature.utf8))
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(digest).wsvfc")
    }

    static func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func prune() {
        let manager = FileManager.default
        guard let urls = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else { return }

        var files: [(url: URL, size: Int, date: Date)] = []
        var total = 0
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let date = values?.contentModificationDate ?? .distantPast
            let size = values?.fileSize ?? 0
            if url.pathExtension == "tmp" {
                if date < Date(timeIntervalSinceNow: -3600) {
                    try? manager.removeItem(at: url)
                }
            } else if url.pathExtension == "wsvfc" {
                files.append((url, size, date))
                total += size
            }
        }
        guard total > maximumTotalBytes else { return }
        for file in files.sorted(by: { $0.date < $1.date }) {
            try? manager.removeItem(at: file.url)
            total -= file.size
            if total <= maximumTotalBytes { break }
        }
    }

    fileprivate static func compress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        var result = Data(count: data.count)
        let scratchSize = compression_encode_scratch_buffer_size(COMPRESSION_LZFSE)
        let scratch = UnsafeMutableRawPointer.allocate(byteCount: scratchSize, alignment: MemoryLayout<UInt8>.alignment)
        defer { scratch.deallocate() }

        var encoded = 0
        data.withUnsafeBytes { source in
            guard let sourceBytes = source.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            result.withUnsafeMutableBytes { destination in
                guard let destinationBytes = destination.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                encoded = compression_encode_buffer(
                    destinationBytes, destination.count,
                    sourceBytes, source.count,
                    scratch, COMPRESSION_LZFSE
                )
            }
        }
        guard encoded > 0 else { return nil }
        result.count = encoded
        return result
    }
}

/// A completed cache file. Reads frames lazily; every call to `frame(at:)`
/// must happen on the same serial queue that owns the reader.
final class VideoStickerFrameCacheReader {
    let url: URL
    let width: Int
    let height: Int
    let frameCount: Int
    let frameDuration: TimeInterval

    private let bytesPerRow: Int
    private let data: Data
    private let ranges: [Range<Int>]
    private var scratch: Data

    private static let colorSpace = CGColorSpaceCreateDeviceRGB()
    private static let bitmapInfo = CGBitmapInfo(
        rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    )

    init?(url: URL) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count >= VideoStickerFrameCache.headerSize else { return nil }

        let header = data.withUnsafeBytes { raw -> (width: Int, height: Int, bytesPerRow: Int, frameCount: Int, frameDuration: Double, ranges: [Range<Int>])? in
            guard raw.count >= VideoStickerFrameCache.headerSize else { return nil }
            guard raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self) == VideoStickerFrameCache.magic,
                  raw.loadUnaligned(fromByteOffset: 4, as: UInt32.self) == VideoStickerFrameCache.version else { return nil }
            let width = Int(raw.loadUnaligned(fromByteOffset: 8, as: Int32.self))
            let height = Int(raw.loadUnaligned(fromByteOffset: 12, as: Int32.self))
            let bytesPerRow = Int(raw.loadUnaligned(fromByteOffset: 16, as: Int32.self))
            let frameCount = Int(raw.loadUnaligned(fromByteOffset: 20, as: Int32.self))
            let frameDuration = raw.loadUnaligned(fromByteOffset: 24, as: Double.self)
            guard width > 0, width <= 512,
                  height > 0, height <= 512,
                  bytesPerRow >= width * 4, bytesPerRow <= width * 8,
                  frameCount > 0, frameCount <= VideoStickerFrameCache.maximumFrames,
                  frameDuration.isFinite, frameDuration > 0, frameDuration <= 10 else { return nil }

            var ranges: [Range<Int>] = []
            for index in 0 ..< frameCount {
                let tableOffset = 32 + index * 8
                let offset = Int(raw.loadUnaligned(fromByteOffset: tableOffset, as: Int32.self))
                let length = Int(raw.loadUnaligned(fromByteOffset: tableOffset + 4, as: Int32.self))
                guard offset >= VideoStickerFrameCache.headerSize, length > 0, offset + length <= raw.count else { return nil }
                ranges.append(offset ..< offset + length)
            }
            return (width, height, bytesPerRow, frameCount, frameDuration, ranges)
        }

        guard let header = header else { return nil }
        self.url = url
        self.width = header.width
        self.height = header.height
        self.frameCount = header.frameCount
        self.frameDuration = header.frameDuration
        self.bytesPerRow = header.bytesPerRow
        self.data = data
        self.ranges = header.ranges
        self.scratch = Data(count: compression_decode_scratch_buffer_size(COMPRESSION_LZFSE))
    }

    func frame(at index: Int) -> UIImage? {
        guard index >= 0, index < self.frameCount else { return nil }
        let range = self.ranges[index]
        let expected = self.bytesPerRow * self.height
        var output = Data(count: expected)
        var decoded = 0

        self.data.withUnsafeBytes { source in
            guard let sourceBytes = source.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            output.withUnsafeMutableBytes { destination in
                guard let destinationBytes = destination.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                self.scratch.withUnsafeMutableBytes { scratch in
                    guard let scratchBytes = scratch.baseAddress else { return }
                    decoded = compression_decode_buffer(
                        destinationBytes, expected,
                        sourceBytes + range.lowerBound, range.count,
                        scratchBytes, COMPRESSION_LZFSE
                    )
                }
            }
        }
        guard decoded == expected,
              let provider = CGDataProvider(data: output as CFData),
              let image = CGImage(
                width: self.width,
                height: self.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: self.bytesPerRow,
                space: Self.colorSpace,
                bitmapInfo: Self.bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// Incrementally writes a cache file while a video sticker is decoded for the
/// first time. Compression and disk I/O run on a shared background queue; the
/// caller never blocks on either. State is guarded by `lock`, file handles and
/// entry offsets are touched only on `VideoStickerFrameCacheWriter.queue`.
final class VideoStickerFrameCacheWriter {
    private static let queue = DispatchQueue(label: "Wegram.VideoStickerFrameCacheWriter", qos: .utility)
    private static let maximumPendingFrames = 4

    private let width: Int
    private let height: Int
    private let bytesPerRow: Int
    private let frameDuration: Double
    private let temporaryURL: URL
    private let finalURL: URL
    private let completionQueue: DispatchQueue
    private let completion: (URL?) -> Void

    private let lock = NSLock()
    private var expectedIndex = 0
    private var pending = 0
    private var failed = false
    private var finished = false
    private var cancelled = false

    private let file: FileHandle
    private var dataOffset = Int64(VideoStickerFrameCache.headerSize)
    private var entries: [(offset: Int32, length: Int32)] = []

    init?(
        url: URL,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        frameDuration: Double,
        completionQueue: DispatchQueue,
        completion: @escaping (URL?) -> Void
    ) {
        guard width > 0, width <= 512, height > 0, height <= 512,
              bytesPerRow >= width * 4, bytesPerRow <= width * 8,
              frameDuration.isFinite, frameDuration > 0, frameDuration <= 10 else { return nil }

        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporaryURL = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).part-\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temporaryURL.path, contents: Data(count: VideoStickerFrameCache.headerSize)),
              let file = try? FileHandle(forWritingTo: temporaryURL) else {
            try? manager.removeItem(at: temporaryURL)
            return nil
        }

        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.frameDuration = frameDuration
        self.temporaryURL = temporaryURL
        self.finalURL = url
        self.completionQueue = completionQueue
        self.completion = completion
        self.file = file
    }

    func append(_ image: CGImage) {
        let expectedBytes = self.bytesPerRow * self.height
        guard image.width == self.width, image.height == self.height,
              let providerData = image.dataProvider?.data as Data?,
              providerData.count >= expectedBytes else {
            self.fail()
            return
        }
        let frameData = providerData.prefix(expectedBytes)

        self.lock.lock()
        let index = self.expectedIndex
        let accepted = !self.failed && !self.finished && !self.cancelled
            && index < VideoStickerFrameCache.maximumFrames
            && self.pending < Self.maximumPendingFrames
        if accepted {
            self.expectedIndex += 1
            self.pending += 1
        }
        self.lock.unlock()
        guard accepted else {
            self.fail()
            return
        }

        Self.queue.async { [self] in
            self.lock.lock()
            let skip = self.failed || self.cancelled
            self.lock.unlock()
            if skip {
                self.lock.lock()
                self.pending -= 1
                self.lock.unlock()
                return
            }

            let compressed = VideoStickerFrameCache.compress(frameData)
            var wrote = false
            if let compressed = compressed {
                self.lock.lock()
                if !self.failed && !self.cancelled {
                    wrote = self.write(compressed)
                }
                self.lock.unlock()
            }

            self.lock.lock()
            self.pending -= 1
            if !wrote, !self.failed, !self.cancelled {
                self.failed = true
                self.lock.unlock()
                self.discard()
            } else {
                self.lock.unlock()
            }
        }
    }

    func finish() {
        self.lock.lock()
        guard !self.finished, !self.failed, !self.cancelled, self.expectedIndex > 0 else {
            self.lock.unlock()
            return
        }
        self.finished = true
        self.lock.unlock()
        Self.queue.async { [self] in
            self.finalize()
        }
    }

    func cancel() {
        self.lock.lock()
        guard !self.finished, !self.cancelled else {
            self.lock.unlock()
            return
        }
        self.cancelled = true
        self.lock.unlock()
        Self.queue.async { [self] in
            self.discard()
        }
    }

    private func write(_ compressed: Data) -> Bool {
        let offset = self.dataOffset
        guard offset + Int64(compressed.count) <= Int64(VideoStickerFrameCache.maximumFileBytes),
              offset <= Int64(Int32.max), compressed.count <= Int32.max else { return false }
        do {
            try self.file.seek(toOffset: UInt64(offset))
            try self.file.write(contentsOf: compressed)
        } catch {
            return false
        }
        self.dataOffset += Int64(compressed.count)
        self.entries.append((Int32(offset), Int32(compressed.count)))
        return true
    }

    /// Runs after every queued `append` on the shared queue.
    private func finalize() {
        self.lock.lock()
        let frameCount = self.entries.count
        let eligible = !self.failed && !self.cancelled && frameCount > 0
        self.lock.unlock()
        guard eligible else {
            self.discard()
            return
        }

        var header = Data()
        func append<T>(_ value: T) {
            withUnsafeBytes(of: value) { header.append(contentsOf: $0) }
        }
        append(VideoStickerFrameCache.magic)
        append(VideoStickerFrameCache.version)
        append(Int32(self.width))
        append(Int32(self.height))
        append(Int32(self.bytesPerRow))
        append(Int32(frameCount))
        append(self.frameDuration)
        for index in 0 ..< VideoStickerFrameCache.maximumFrames {
            if index < frameCount {
                append(self.entries[index].offset)
                append(self.entries[index].length)
            } else {
                append(Int32(0))
                append(Int32(0))
            }
        }
        assert(header.count == VideoStickerFrameCache.headerSize)

        do {
            try self.file.seek(toOffset: 0)
            try self.file.write(contentsOf: header)
            try self.file.close()
        } catch {
            self.discard()
            return
        }

        let manager = FileManager.default
        try? manager.removeItem(at: self.finalURL)
        do {
            try manager.moveItem(at: self.temporaryURL, to: self.finalURL)
        } catch {
            try? manager.removeItem(at: self.temporaryURL)
            return
        }
        VideoStickerFrameCache.prune()
        let finalURL = self.finalURL
        self.completionQueue.async {
            self.completion(finalURL)
        }
    }

    private func discard() {
        try? self.file.close()
        try? FileManager.default.removeItem(at: self.temporaryURL)
    }

    private func fail() {
        self.lock.lock()
        guard !self.failed, !self.finished, !self.cancelled else {
            self.lock.unlock()
            return
        }
        self.failed = true
        self.lock.unlock()
        Self.queue.async { [self] in
            self.discard()
        }
    }
}
