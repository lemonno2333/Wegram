import SwiftUI
import AVFoundation
import ImageIO
import CoreImage

@MainActor
enum StoryCaptureState {
    static var isCaptured: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.contains { $0.screen.isCaptured }
    }
}

/// Protected stories use the system video surface for both stills and video frames.
/// No ordinary UIImageView/AVPlayerLayer is displayed behind this surface.
struct StoryProtectedMedia: UIViewRepresentable {
    let url: URL
    let isVideo: Bool
    let paused: Bool
    let obscured: Bool

    func makeUIView(context: Context) -> StoryProtectedMediaView { StoryProtectedMediaView() }
    func updateUIView(_ view: StoryProtectedMediaView, context: Context) {
        view.load(url: url, isVideo: isVideo)
        view.updatePlayback(paused: paused, obscured: obscured)
    }
    static func dismantleUIView(_ view: StoryProtectedMediaView, coordinator: ()) { view.stop() }
}

final class StoryProtectedMediaView: UIView {
    let displayLayer = AVSampleBufferDisplayLayer()
    private let statusLabel = UILabel()
    private(set) var player: AVPlayer?
    private var output: AVPlayerItemVideoOutput?
    private var videoTransform = CGAffineTransform.identity
    private let imageContext = CIContext()
    private var displayLink: CADisplayLink?
    private var loadTask: Task<Void, Never>?
    private var sourceURL: URL?
    private var paused = true
    private var obscured = false
    private var hasFrame = false
    private var failed = false
    private var captureObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        displayLayer.preventsCapture = true
        displayLayer.videoGravity = .resizeAspect
        layer.addSublayer(displayLayer)
        statusLabel.text = "正在加载…"
        statusLabel.textColor = .white
        statusLabel.textAlignment = .center
        statusLabel.font = .systemFont(ofSize: 13)
        addSubview(statusLabel)
        isAccessibilityElement = true
        accessibilityLabel = "受保护的动态媒体"
        captureObserver = NotificationCenter.default.addObserver(forName: UIScreen.capturedDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // Hide immediately rather than waiting for SwiftUI to update the viewer.
            self?.applyPlayback()
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        loadTask?.cancel()
        displayLink?.invalidate()
        if let captureObserver { NotificationCenter.default.removeObserver(captureObserver) }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        displayLayer.frame = bounds
        CATransaction.commit()
        statusLabel.frame = bounds
    }

    func load(url: URL, isVideo: Bool) {
        guard sourceURL != url else { return }
        stop()
        sourceURL = url
        statusLabel.text = "正在加载…"
        statusLabel.isHidden = false
        hasFrame = false; failed = false
        accessibilityLabel = "受保护的动态媒体"
        if isVideo {
            loadTask = Task { [weak self] in
                let asset = AVURLAsset(url: url)
                do {
                    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
                    let transform = try await track.load(.preferredTransform)
                    guard !Task.isCancelled, let self, self.sourceURL == url else { return }
                    let item = AVPlayerItem(asset: asset)
                    self.videoTransform = transform
                    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
                    item.add(output)
                    self.output = output
                    self.player = AVPlayer(playerItem: item)
                    let link = CADisplayLink(target: DisplayLinkTarget(self), selector: #selector(DisplayLinkTarget.tick))
                    link.preferredFramesPerSecond = 30
                    self.displayLink = link
                    link.add(to: .main, forMode: .common)
                    self.applyPlayback()
                } catch {
                    guard !Task.isCancelled, let self, self.sourceURL == url else { return }
                    self.showFailure()
                }
            }
        } else {
            loadTask = Task { [weak self] in
                let image = await Task.detached(priority: .userInitiated) {
                    StoryProtectedFrame.decodePhoto(at: url)
                }.value
                guard !Task.isCancelled, let self, self.sourceURL == url else { return }
                if let image, let sample = StoryProtectedFrame.photo(image) { self.enqueue(sample) }
                else { self.showFailure() }
            }
        }
    }

    func updatePlayback(paused: Bool, obscured: Bool) {
        self.paused = paused
        self.obscured = obscured
        applyPlayback()
    }
    private func applyPlayback() {
        let hidden = obscured || StoryCaptureState.isCaptured
        displayLayer.isHidden = hidden
        if paused || hidden || failed { player?.pause() } else { player?.play() }
        displayLink?.isPaused = failed || hidden || (paused && hasFrame)
    }
    fileprivate func displayFrame() {
        guard let player, let output else { return }
        let time = player.currentTime()
        guard output.hasNewPixelBuffer(forItemTime: time),
              let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil),
              let oriented = StoryProtectedFrame.orient(buffer, transform: videoTransform, context: imageContext),
              let sample = StoryProtectedFrame.sample(oriented) else {
            if player.currentItem?.status == .failed {
                showFailure()
            }
            return
        }
        enqueue(sample)
        applyPlayback()
    }
    private func showFailure() {
        guard !failed else { return }
        failed = true
        statusLabel.text = "无法加载此动态，请重新打开"
        statusLabel.isHidden = false
        accessibilityLabel = statusLabel.text
        player?.pause(); displayLink?.isPaused = true
        if window != nil { UIAccessibility.post(notification: .announcement, argument: statusLabel.text) }
    }
    private func enqueue(_ sample: CMSampleBuffer) {
        if displayLayer.status == .failed { displayLayer.flush() }
        guard displayLayer.isReadyForMoreMediaData else { return }
        displayLayer.enqueue(sample)
        hasFrame = true
        statusLabel.isHidden = true
    }
    func stop() {
        loadTask?.cancel(); loadTask = nil
        player?.pause(); player?.replaceCurrentItem(with: nil); player = nil
        displayLink?.invalidate(); displayLink = nil
        output = nil; sourceURL = nil
        displayLayer.flushAndRemoveImage()
    }

    /// CADisplayLink retains its target, so the target must not retain this view.
    private final class DisplayLinkTarget: NSObject {
        weak var view: StoryProtectedMediaView?
        init(_ view: StoryProtectedMediaView) { self.view = view }
        @objc func tick() { view?.displayFrame() }
    }
}

enum StoryProtectedFrame {
    static func orient(_ buffer: CVPixelBuffer, transform: CGAffineTransform, context: CIContext) -> CVPixelBuffer? {
        guard !transform.isIdentity else { return buffer }
        // Track transforms use top-left coordinates; Core Image uses bottom-left.
        let ciTransform = CGAffineTransform(scaleX: 1, y: -1).concatenating(transform).concatenating(CGAffineTransform(scaleX: 1, y: -1))
        let image = CIImage(cvPixelBuffer: buffer).transformed(by: ciTransform)
        let extent = image.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }
        var result: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, Int(extent.width), Int(extent.height), kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &result) == kCVReturnSuccess,
              let result else { return nil }
        context.render(image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)), to: result)
        return result
    }

    static func sample(_ buffer: CVPixelBuffer) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &format) == noErr,
              let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dictionary, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }

    static func photo(at url: URL) -> CMSampleBuffer? {
        decodePhoto(at: url).flatMap(photo)
    }

    static func decodePhoto(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2560
              ] as CFDictionary) else { return nil }
        return image
    }

    static func photo(_ image: CGImage) -> CMSampleBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, image.width, image.height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return sample(buffer)
    }
}
