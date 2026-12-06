import SwiftUI
import UIKit
import ImageIO
import VideoStickerDecoder
import RLottieKit

enum StickerFormat: String, Hashable {
    case unknown, webp, tgs, webm

    init(tdlibType: String) {
        switch tdlibType {
        case "stickerFormatWebp": self = .webp
        case "stickerFormatTgs": self = .tgs
        case "stickerFormatWebm": self = .webm
        default: self = .unknown
        }
    }
}

enum StickerPlayback: Equatable {
    case still, once, loop
}

struct StickerMedia: View {
    let path: String?
    var thumbnailPath: String? = nil
    var format: StickerFormat = .unknown
    let fallback: String
    var displaySize: CGFloat = 154
    var playback: StickerPlayback = .loop
    var loopDelay: TimeInterval = 0
    var frameRateLimit: Double = 30
    var onCompletion: (() -> Void)? = nil
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var visible = false

    private var isVideo: Bool {
        format == .webm || (format == .unknown && path.map { URL(fileURLWithPath: $0).pathExtension.lowercased() == "webm" } == true)
    }

    // Telegram-iOS decodes chat stickers into a 384 px buffer and caps playback
    // at 30 fps; the display size only costs pixels, not sharpness.
    private var videoPixelSize: Int {
        min(384, max(1, Int(displaySize * UIScreen.main.scale)))
    }

    var body: some View {
        Group {
            if isVideo, let path {
                VideoStickerPlayback(path: path, placeholder: image, fallback: fallback,
                                     pixelSize: videoPixelSize,
                                     playing: visible && scenePhase == .active,
                                     animated: !reduceMotion && playback != .still, loops: playback == .loop,
                                     loopDelay: loopDelay, onCompletion: onCompletion)
            } else if format == .tgs, let path {
                TGSStickerPlayback(path: path, placeholder: image, fallback: fallback,
                                   pixelSize: min(512, Int(displaySize * UIScreen.main.scale)),
                                   playing: visible && scenePhase == .active && !reduceMotion && playback != .still,
                                   loops: playback == .loop, loopDelay: loopDelay,
                                   frameRateLimit: frameRateLimit, onCompletion: onCompletion)
            } else if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Text(fallback.isEmpty ? "🙂" : fallback)
                    .font(.system(size: displaySize * 0.47))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityLabel(fallback.isEmpty ? "贴纸" : fallback)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: "\(path ?? ""):\(thumbnailPath ?? ""):\(format.rawValue)") {
            // Animated files are decoded by their native players; ImageIO only reads placeholders.
            let source = (isVideo || format == .tgs) ? nil : path
            let thumbnail = thumbnailPath
            let loaded = await Task.detached(priority: .utility) {
                source.flatMap(Self.rasterImage(at:)) ?? thumbnail.flatMap(Self.rasterImage(at:))
            }.value
            if !Task.isCancelled { image = loaded }
        }
    }

    // NSCache is thread-safe; the detached decode task reads and fills it.
    nonisolated(unsafe) private static let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 256
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    nonisolated static func rasterImage(at path: String) -> UIImage? {
        let key = path as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
              data.count >= 12 else { return nil }
        // TDLib paths do not always have extensions. Also reject animated TGS/
        // WebM/MP4 thumbnails by their bytes rather than trusting the filename.
        if data.starts(with: [0x1f, 0x8b]) || data.starts(with: [0x1a, 0x45, 0xdf, 0xa3])
            || data[4..<8].elementsEqual([0x66, 0x74, 0x79, 0x70]) { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) != nil,
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatus(source) == .statusComplete,
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let image = UIImage(cgImage: frame)
        thumbnails.setObject(image, forKey: key, cost: frame.bytesPerRow * frame.height)
        return image
    }
}

// Telegram-iOS funnels every animated sticker through one serial decode queue
// (AnimatedStickerNode.sharedQueue). Decoding video stickers on the main actor
// or on one thread per sticker is what makes a chat full of them stutter.
let stickerFrameQueue = DispatchQueue(label: "Wegram.StickerFrames", qos: .userInitiated)

func withStickerFrameQueue<T>(_ body: @escaping () -> T) async -> T {
    await withCheckedContinuation { continuation in
        stickerFrameQueue.async {
            continuation.resume(returning: body())
        }
    }
}

enum VideoStickerFrameStep {
    case frame(UIImage, interval: TimeInterval)
    case rewound
    case ended
}

/// Decodes one video sticker, replaying its disk frame cache when available.
/// Every member must be touched on `stickerFrameQueue`.
final class VideoStickerFrameSource: @unchecked Sendable {
    private let path: String
    private let pixelSize: Int
    private let cachingEnabled: Bool
    private var cacheURL: URL?
    private var reader: VideoStickerFrameCacheReader?
    private var readerIndex = 0
    private var decoder: OpaquePointer?
    private var writer: VideoStickerFrameCacheWriter?
    private var finishedWriter = false
    private var completedCacheURL: URL?
    private var started = false
    private(set) var isReadingFromCache = false

    init(path: String, pixelSize: Int, cachingEnabled: Bool) {
        self.path = path
        self.pixelSize = pixelSize
        self.cachingEnabled = cachingEnabled
    }

    deinit {
        if let decoder {
            WGStickerDecoderDestroy(decoder)
        }
    }

    func step(loops: Bool) -> VideoStickerFrameStep {
        if !self.started {
            self.started = true
            let url = VideoStickerFrameCache.url(for: self.path, maxDimension: self.pixelSize)
            self.cacheURL = url
            if let reader = VideoStickerFrameCacheReader(url: url) {
                self.reader = reader
                self.isReadingFromCache = true
            } else if FileManager.default.fileExists(atPath: url.path) {
                VideoStickerFrameCache.discard(url)
            }
        }

        if let reader = self.reader {
            if self.readerIndex >= reader.frameCount {
                if !loops { return .ended }
                self.readerIndex = 0
                return .rewound
            }
            if let image = reader.frame(at: self.readerIndex) {
                self.readerIndex += 1
                return .frame(image, interval: Self.interval(for: reader.frameDuration))
            }
            self.reader = nil
            self.isReadingFromCache = false
            self.readerIndex = 0
            VideoStickerFrameCache.discard(reader.url)
        }

        if self.decoder == nil {
            guard let decoder = WGStickerDecoderCreate(self.path, Int32(self.pixelSize)) else {
                return .ended
            }
            self.decoder = decoder
        }
        guard let decoder = self.decoder else { return .ended }

        var timestamp = 0.0
        if let frame = WGStickerDecoderCopyFrame(decoder, &timestamp) {
            if !self.finishedWriter, self.cachingEnabled, self.writer == nil, let cacheURL = self.cacheURL {
                self.writer = VideoStickerFrameCacheWriter(
                    url: cacheURL,
                    width: frame.width,
                    height: frame.height,
                    bytesPerRow: frame.bytesPerRow,
                    frameDuration: WGStickerDecoderFrameDuration(decoder),
                    completionQueue: stickerFrameQueue,
                    completion: { [weak self] url in
                        self?.completedCacheURL = url
                    }
                )
            }
            self.writer?.append(frame)
            return .frame(UIImage(cgImage: frame), interval: Self.interval(for: WGStickerDecoderFrameDuration(decoder)))
        }

        self.writer?.finish()
        self.writer = nil
        self.finishedWriter = true
        guard loops, WGStickerDecoderRewind(decoder) else { return .ended }

        // Switch to the cache only at a loop boundary so playback never jumps
        // back to frame zero mid-animation.
        if let url = self.completedCacheURL {
            self.completedCacheURL = nil
            if let reader = VideoStickerFrameCacheReader(url: url) {
                self.reader = reader
                self.readerIndex = 0
                self.isReadingFromCache = true
                WGStickerDecoderDestroy(decoder)
                self.decoder = nil
            }
        }
        return .rewound
    }

    func dispose() {
        self.writer?.cancel()
        self.writer = nil
        if let decoder = self.decoder {
            WGStickerDecoderDestroy(decoder)
            self.decoder = nil
        }
        self.reader = nil
    }

    private static func interval(for duration: Double) -> TimeInterval {
        guard duration.isFinite, duration > 0 else { return 1.0 / 30.0 }
        return min(1.0, max(1.0 / 30.0, duration))
    }
}

private struct VideoStickerPlayback: UIViewRepresentable {
    let path: String
    let placeholder: UIImage?
    let fallback: String
    let pixelSize: Int
    let playing: Bool
    let animated: Bool
    let loops: Bool
    let loopDelay: TimeInterval
    let onCompletion: (() -> Void)?

    func makeUIView(context: Context) -> StickerImageView {
        StickerImageView()
    }

    func updateUIView(_ view: StickerImageView, context: Context) {
        context.coordinator.update(view, playback: self)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleUIView(_ view: StickerImageView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator {
        private var task: Task<Void, Never>?
        private var key = ""
        private var playing = false

        func update(_ view: StickerImageView, playback: VideoStickerPlayback) {
            let key = "\(playback.path):\(playback.pixelSize):\(playback.animated):\(playback.loops):\(playback.loopDelay)"
            let changed = self.key != key
            if changed {
                stop()
                self.key = key
                view.hasFrame = false
                view.image = playback.placeholder
            } else if !view.hasFrame {
                view.image = playback.placeholder
            }
            view.fallback.text = playback.fallback.isEmpty ? "🙂" : playback.fallback
            view.fallback.isHidden = view.image != nil
            guard changed || playing != playback.playing else { return }
            stop()
            playing = playback.playing
            guard playing else { return }
            let path = playback.path
            let size = playback.pixelSize
            let loops = playback.loops
            let animated = playback.animated
            let loopDelay = max(0, playback.loopDelay)
            let onCompletion = playback.onCompletion
            task = Task.detached(priority: .userInitiated) { [weak view] in
                let source = VideoStickerFrameSource(path: path, pixelSize: size, cachingEnabled: animated)
                defer { stickerFrameQueue.async { source.dispose() } }
                let clock = ContinuousClock()
                var next: ContinuousClock.Instant?
                while !Task.isCancelled {
                    let step = await withStickerFrameQueue { source.step(loops: loops) }
                    switch step {
                    case .ended:
                        if animated && !loops && !Task.isCancelled {
                            await MainActor.run { if !Task.isCancelled { onCompletion?() } }
                        }
                        return
                    case .rewound:
                        if loopDelay > 0 {
                            do { try await clock.sleep(until: (next ?? clock.now).advanced(by: .seconds(loopDelay))) }
                            catch { return }
                            next = nil
                        }
                        continue
                    case let .frame(image, interval):
                        let now = clock.now
                        if let scheduled = next {
                            if now > scheduled.advanced(by: .seconds(interval)) {
                                // More than a whole frame late: drop it instead of
                                // presenting a burst of stale frames.
                                next = now
                                continue
                            }
                            if scheduled > now {
                                do {
                                    try await clock.sleep(until: scheduled)
                                } catch {
                                    return
                                }
                                guard !Task.isCancelled else { return }
                            }
                        }
                        let attached = await MainActor.run { [weak view] () -> Bool in
                            guard !Task.isCancelled, let view else { return false }
                            view.setFrame(image)
                            return true
                        }
                        guard attached else { return }
                        let presentedAt = clock.now
                        next = (next ?? presentedAt).advanced(by: .seconds(interval))
                        if !animated { return }
                    }
                }
            }
        }

        func stop() {
            task?.cancel()
            task = nil
            playing = false
        }

        deinit { task?.cancel() }
    }
}

// Like Telegram's DirectAnimatedStickerNode.frameImages, retain small decoded frames
// between repeats. All rlottie access stays on stickerFrameQueue; the cache is bounded.
private enum TGSFrameCache {
    nonisolated(unsafe) private static let frames: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.countLimit = 900
        return cache
    }()

    static func frame(animation: LottieAnimation, path: String, pixelSize: Int, index: Int) -> CGImage? {
        let key = "\(path):\(pixelSize):\(index)" as NSString
        if pixelSize <= 192, let cached = frames.object(forKey: key)?.cgImage { return cached }
        guard let image = animation.renderFrame(index: index, size: CGSize(width: pixelSize, height: pixelSize), scale: 1) else { return nil }
        if pixelSize <= 192 {
            frames.setObject(UIImage(cgImage: image), forKey: key, cost: image.bytesPerRow * image.height)
        }
        return image
    }
}

// Telegram's TGS renderer, with native-rate presentation on an absolute timeline.
// A repeat holds the final rendered frame during its pause; it never swaps to text.
private struct TGSStickerPlayback: UIViewRepresentable {
    let path: String
    let placeholder: UIImage?
    let fallback: String
    let pixelSize: Int
    let playing: Bool
    let loops: Bool
    let loopDelay: TimeInterval
    let frameRateLimit: Double
    let onCompletion: (() -> Void)?

    func makeUIView(context: Context) -> StickerImageView { StickerImageView() }
    func updateUIView(_ view: StickerImageView, context: Context) {
        context.coordinator.update(view, playback: self)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    static func dismantleUIView(_ view: StickerImageView, coordinator: Coordinator) { coordinator.stop() }

    final class Coordinator {
        private var task: Task<Void, Never>?
        private var key = ""
        private var resourceKey = ""

        func update(_ view: StickerImageView, playback: TGSStickerPlayback) {
            let resourceKey = "\(playback.path):\(playback.pixelSize)"
            let key = "\(resourceKey):\(playback.playing):\(playback.loops):\(playback.loopDelay):\(playback.frameRateLimit)"
            guard self.key != key else {
                if !view.hasFrame { view.image = playback.placeholder }
                view.fallback.isHidden = view.image != nil
                return
            }
            stop()
            let sameResource = self.resourceKey == resourceKey
            self.resourceKey = resourceKey
            self.key = key
            // Keep the previous native frame through entry -> idle/preview changes.
            // Clearing it here briefly exposed the Unicode fallback between players.
            if !view.hasFrame { view.image = playback.placeholder }
            view.fallback.text = playback.fallback.isEmpty ? "🙂" : playback.fallback
            view.fallback.isHidden = view.image != nil
            if !playback.playing && sameResource && view.hasFrame { return }
            let path = playback.path
            let pixelSize = playback.pixelSize
            let playing = playback.playing
            let loops = playback.loops
            let loopDelay = loops ? max(0, playback.loopDelay) : 0
            let frameRateLimit = max(1, min(60, playback.frameRateLimit))
            let onCompletion = playback.onCompletion
            task = Task.detached(priority: .userInitiated) { [weak view] in
                let animation = await withStickerFrameQueue { LottieAnimation(tgsFileURL: URL(fileURLWithPath: path)) }
                guard !Task.isCancelled, let animation, animation.frameCount > 0 else { return }
                let clock = ContinuousClock()
                let start = clock.now
                let frameRate = Double(max(1, animation.frameRate))
                let cadence = min(frameRateLimit, frameRate)
                let duration = animation.duration
                let cycleDuration = duration + loopDelay
                var lastRenderedIndex: Int?
                while !Task.isCancelled {
                    let elapsed = start.duration(to: clock.now).components
                    let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
                    let position = loops ? seconds.truncatingRemainder(dividingBy: cycleDuration) : seconds
                    let index = playing ? min(animation.frameCount - 1, Int(position * frameRate)) : 0
                    if lastRenderedIndex != index {
                        let rendered = await withStickerFrameQueue {
                            TGSFrameCache.frame(animation: animation, path: path, pixelSize: pixelSize, index: index)
                        }
                        guard let frame = rendered, !Task.isCancelled else { return }
                        let attached = await MainActor.run { [weak view] in
                            guard !Task.isCancelled, let view else { return false }
                            view.setFrame(UIImage(cgImage: frame))
                            return true
                        }
                        guard attached else { return }
                        lastRenderedIndex = index
                    }
                    guard playing else { return }
                    if !loops && index == animation.frameCount - 1 {
                        await MainActor.run { if !Task.isCancelled { onCompletion?() } }
                        return
                    }
                    let nextTime: Double
                    if loops && position >= duration {
                        // Sleep through the hold without decoding/presenting duplicate frames.
                        nextTime = seconds - position + cycleDuration
                    } else {
                        // Decode time must not be added to every frame's interval.
                        nextTime = (floor(seconds * cadence) + 1) / cadence
                    }
                    do { try await clock.sleep(until: start.advanced(by: .seconds(nextTime))) }
                    catch { return }
                }
            }
        }

        func stop() { task?.cancel(); task = nil }
        deinit { task?.cancel() }
    }
}

private final class StickerImageView: UIImageView {
    let fallback = UILabel()
    var hasFrame = false

    init() {
        super.init(frame: .zero)
        contentMode = .scaleAspectFit
        backgroundColor = .clear
        isOpaque = false
        fallback.textAlignment = .center
        fallback.adjustsFontSizeToFitWidth = true
        addSubview(fallback)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        fallback.frame = bounds
        fallback.font = .systemFont(ofSize: min(bounds.width, bounds.height) * 0.47)
    }

    func setFrame(_ image: UIImage) {
        self.image = image
        hasFrame = true
        fallback.isHidden = true
    }

    // Keep image pixel dimensions from changing SwiftUI's layout proposal.
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric) }
}
