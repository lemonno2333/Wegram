import SwiftUI
import UIKit
import AVFoundation
import OpusBinding

/// A finished Ogg/Opus recording, ready for inputMessageVoiceNote.
struct VoiceRecording {
    let data: Data
    let duration: TimeInterval
    let waveform: Data
}

/// Port of Telegram-iOS ManagedAudioRecorderContext: 48 kHz mono 16-bit PCM is cut into
/// 20 ms (960 sample) frames for TGOggOpusWriter, peaks feed the waveform and mic level.
@MainActor
final class VoiceRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var level: Float = 0
    @Published private(set) var duration: TimeInterval = 0

    private let engine = AVAudioEngine()
    private let queue = DispatchQueue(label: "wegram.voice-recorder")
    private var context: RecorderContext?
    private var startDate: Date?

    func requestPermission() async -> Bool {
        if AVAudioApplication.shared.recordPermission == .granted { return true }
        return await AVAudioApplication.requestRecordPermission()
    }

    func start() -> Bool {
        guard !isRecording, AVAudioApplication.shared.recordPermission == .granted else { return false }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            let input = engine.inputNode
            let inputFormat = input.outputFormat(forBus: 0)
            guard inputFormat.sampleRate > 0,
                  let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 1, interleaved: true),
                  let converter = AVAudioConverter(from: inputFormat, to: target) else { return false }
            let context = RecorderContext(converter: converter, target: target)
            guard context.begin() else { return false }
            self.context = context
            input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self, queue] buffer, _ in
                queue.async {
                    let update = context.process(buffer)
                    if let update { Task { @MainActor in self?.apply(update) } }
                }
            }
            engine.prepare()
            try engine.start()
            startDate = Date()
            duration = 0
            level = 0
            isRecording = true
            return true
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            context = nil
            return false
        }
    }

    private func apply(_ update: RecorderContext.Update) {
        guard isRecording else { return }
        if let level = update.level { self.level = level }
        duration = update.duration
    }

    /// Stops recording; returns nil when cancelled or shorter than Telegram's 0.5 s minimum.
    func stop(cancel: Bool) async -> VoiceRecording? {
        guard isRecording, let context else { return nil }
        isRecording = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.context = nil
        level = 0
        let result: VoiceRecording? = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: cancel ? nil : context.finish()) }
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        guard let result, result.duration >= 0.5 else { return nil }
        return result
    }
}

/// State owned by the recorder queue.
private final class RecorderContext: @unchecked Sendable {
    struct Update { var level: Float?; var duration: TimeInterval }

    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private let writer = TGOggOpusWriter()
    private let dataItem = TGDataItem()
    private var pending = Data()
    private var compressedWaveformSamples = Data()
    private var currentPeak: Int64 = 0
    private var currentPeakCount = 0
    private var peakCompressionFactor = 1
    private var micLevelPeak: Int16 = 0
    private var micLevelPeakCount = 0
    private let frameBytes = 960 * 2

    init(converter: AVAudioConverter, target: AVAudioFormat) {
        self.converter = converter
        self.target = target
    }

    func begin() -> Bool { writer.begin(with: dataItem) }

    func process(_ buffer: AVAudioPCMBuffer) -> Update? {
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let samples = output.int16ChannelData?[0], output.frameLength > 0 else { return nil }
        pending.append(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
        var level: Float?
        while pending.count >= frameBytes {
            let frame = pending.prefix(frameBytes)
            frame.withUnsafeBytes { raw in
                let pointer = raw.bindMemory(to: Int16.self)
                if let measured = processWaveformPreview(pointer) { level = measured }
                _ = writer.writeFrame(UnsafeMutablePointer(mutating: raw.bindMemory(to: UInt8.self).baseAddress),
                                      frameByteCount: UInt(frameBytes))
            }
            pending.removeFirst(frameBytes)
        }
        return Update(level: level, duration: writer.encodedDuration())
    }

    /// ManagedAudioRecorderContext.processWaveformPreview.
    private func processWaveformPreview(_ samples: UnsafeBufferPointer<Int16>) -> Float? {
        var level: Float?
        for var sample in samples {
            if sample < 0 { sample = sample == Int16.min ? Int16.max : -sample }
            currentPeak = max(Int64(sample), currentPeak)
            currentPeakCount += 1
            if currentPeakCount == peakCompressionFactor {
                var compressed = Int16(clamping: currentPeak)
                withUnsafeBytes(of: &compressed) { compressedWaveformSamples.append(contentsOf: $0) }
                currentPeak = 0
                currentPeakCount = 0
                if compressedWaveformSamples.count / 2 == 200 {
                    compressedWaveformSamples.withUnsafeMutableBytes { raw in
                        let values = raw.bindMemory(to: Int16.self)
                        for i in 0 ..< 100 { values[i] = max(values[i * 2], values[i * 2 + 1]) }
                    }
                    compressedWaveformSamples.count = 200
                    peakCompressionFactor *= 2
                }
            }
            if micLevelPeak < sample { micLevelPeak = sample }
            micLevelPeakCount += 1
            if micLevelPeakCount >= 1200 {
                level = Float(micLevelPeak) / 4000
                micLevelPeak = 0
                micLevelPeakCount = 0
            }
        }
        return level
    }

    /// ManagedAudioRecorderContext.takeData: scale peaks to 100 samples and pack 5 bits each.
    func finish() -> VoiceRecording? {
        guard writer.writeFrame(nil, frameByteCount: 0) else { return nil }
        var scaled = [Int16](repeating: 0, count: 100)
        let samples: [Int16] = compressedWaveformSamples.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        for (i, sample) in samples.enumerated() {
            let index = i * 100 / max(1, samples.count)
            if scaled[index] < sample { scaled[index] = sample }
        }
        let sum = scaled.reduce(Int64(0)) { $0 + Int64($1) }
        let peak = max(Int64(2500), Int64(Double(sum) * 1.8 / 100))
        let values = scaled.map { Int32(min(31, min(Int64($0), peak) * 31 / peak)) }
        return VoiceRecording(data: dataItem.data(), duration: writer.encodedDuration(),
                              waveform: VoiceWaveform.pack(values))
    }
}

/// Telegram AudioWaveform 5-bit bitstream (little-endian bit order).
enum VoiceWaveform {
    static func pack(_ values: [Int32]) -> Data {
        let length = (values.count * 5 + 7) / 8
        var bytes = [UInt8](repeating: 0, count: length + 4)
        for (i, value) in values.enumerated() {
            let bit = i * 5
            let word = UInt32(value & 31) << UInt32(bit % 8)
            for k in 0 ..< 4 { bytes[bit / 8 + k] |= UInt8((word >> (8 * UInt32(k))) & 0xFF) }
        }
        return Data(bytes.prefix(length))
    }

    static func unpack(_ data: Data) -> [Int] {
        let count = data.count * 8 / 5
        let bytes = [UInt8](data) + [0, 0, 0, 0]
        return (0 ..< count).map { i in
            let bit = i * 5
            var word: UInt32 = 0
            for k in 0 ..< 4 { word |= UInt32(bytes[bit / 8 + k]) << (8 * UInt32(k)) }
            return Int((word >> UInt32(bit % 8)) & 31)
        }
    }
}

/// Plays voice notes and audio files. Ogg/Opus is decoded once with Telegram's OggOpusReader
/// into a cached WAV so AVAudioPlayer can apply Telegram's 1×/1.5×/2× rates.
@MainActor
final class VoicePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = VoicePlayer()

    @Published private(set) var currentMessageID: Int64?
    @Published private(set) var currentChatID: Int64?
    @Published private(set) var progress: Double = 0
    @Published private(set) var isLoading = false
    @Published var rate: Float = UserDefaults.standard.object(forKey: "voice-playback-rate") as? Float ?? 1 {
        didSet {
            player?.rate = rate
            UserDefaults.standard.set(rate, forKey: "voice-playback-rate")
        }
    }

    /// Returns the next message to play after one finishes (WeChat continues through unplayed voice).
    var nextMessage: ((MessageItem) -> MessageItem?)?
    var onStart: ((MessageItem) -> Void)?

    private var player: AVAudioPlayer?
    private var current: MessageItem?
    private var timer: Timer?
    private var loadTask: Task<Void, Never>?

    func isPlaying(_ message: MessageItem) -> Bool {
        currentMessageID == message.id && currentChatID == message.chatID
    }

    func toggle(_ message: MessageItem, path: String) {
        if isPlaying(message) { stop(); return }
        play(message, path: path)
    }

    func play(_ message: MessageItem, path: String) {
        stop()
        current = message
        currentMessageID = message.id
        currentChatID = message.chatID
        isLoading = true
        onStart?(message)
        loadTask = Task { [weak self] in
            let url = await Self.playableURL(for: path)
            guard let self, !Task.isCancelled, self.current?.id == message.id else { return }
            self.isLoading = false
            guard let url else { self.stop(); return }
            self.begin(url)
        }
    }

    private func begin(_ url: URL) {
        do {
            updateRoute(nearEar: UIDevice.current.proximityState)
            let player = try AVAudioPlayer(contentsOf: url)
            player.enableRate = true
            player.rate = rate
            player.delegate = self
            player.prepareToPlay()
            player.play()
            self.player = player
            UIDevice.current.isProximityMonitoringEnabled = true
            NotificationCenter.default.addObserver(self, selector: #selector(proximityChanged),
                                                   name: UIDevice.proximityStateDidChangeNotification, object: nil)
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let player = self.player, player.duration > 0 else { return }
                    self.progress = player.currentTime / player.duration
                }
            }
        } catch {
            stop()
        }
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        current = nil
        currentMessageID = nil
        currentChatID = nil
        progress = 0
        isLoading = false
        NotificationCenter.default.removeObserver(self, name: UIDevice.proximityStateDidChangeNotification, object: nil)
        UIDevice.current.isProximityMonitoringEnabled = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard let finished = self.current else { return }
            self.stop()
            if let next = self.nextMessage?(finished), let path = next.filePath { self.play(next, path: path) }
        }
    }

    /// Holding the phone to the ear switches to the receiver, as in WeChat and Telegram.
    @objc private func proximityChanged() {
        updateRoute(nearEar: UIDevice.current.proximityState)
    }

    private func updateRoute(nearEar: Bool) {
        let session = AVAudioSession.sharedInstance()
        if nearEar {
            try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
        } else {
            try? session.setCategory(.playback, mode: .spokenAudio)
        }
        try? session.setActive(true)
    }

    private static func playableURL(for path: String) async -> URL? {
        let source = URL(fileURLWithPath: path)
        let header = (try? FileHandle(forReadingFrom: source))
            .flatMap { handle -> Data? in defer { try? handle.close() }; return try? handle.read(upToCount: 4) }
        guard header == Data("OggS".utf8) else { return source }
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("voice-pcm", isDirectory: true)
        let name = String(path.hashValue, radix: 16) + "-" + source.lastPathComponent + ".wav"
        let output = cache.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: output.path) { return output }
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            guard let reader = OggOpusReader(path: path) else { return nil }
            var pcm = Data()
            var buffer = [Int16](repeating: 0, count: 5760)
            while true {
                let count = buffer.withUnsafeMutableBytes { reader.read($0.baseAddress!, bufSize: 5760) }
                if count <= 0 { break }
                buffer.withUnsafeBytes { pcm.append(contentsOf: $0.prefix(Int(count) * 2)) }
            }
            guard !pcm.isEmpty else { return nil }
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            var wav = Data()
            func append<T>(_ value: T) { withUnsafeBytes(of: value) { wav.append(contentsOf: $0) } }
            wav.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + pcm.count).littleEndian)
            wav.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian)
            append(UInt16(1).littleEndian); append(UInt16(1).littleEndian)
            append(UInt32(48_000).littleEndian); append(UInt32(96_000).littleEndian)
            append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
            wav.append(contentsOf: Array("data".utf8)); append(UInt32(pcm.count).littleEndian)
            wav.append(pcm)
            return (try? wav.write(to: output, options: .atomic)) == nil ? nil : output
        }.value
    }
}

// MARK: - WeChat voice UI

/// WeChat voice bubble: width grows with duration, speaker arcs animate while playing,
/// incoming unplayed notes carry a red dot. Artwork is from the WeChat IPA (ChatRoom_Bubble_Voice_*).
struct VoiceBubble: View {
    @ObservedObject var player: VoicePlayer
    let message: MessageItem
    let maxWidth: CGFloat
    var captionAbove = false
    var isLoading = false

    private var playing: Bool { player.isPlaying(message) }
    private var widthRatio: CGFloat {
        let duration = CGFloat(max(1, message.duration))
        return min(1, 0.30 + min(duration, 60) / 60 * 0.62)
    }
    private var assetBase: String { message.outgoing ? "WeChatVoiceSender" : "WeChatVoiceReceiver" }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                if message.outgoing {
                    durationLabel
                    icon
                } else {
                    icon
                    durationLabel
                }
            }
            .padding(.horizontal, 12)
            .frame(width: max(76, maxWidth * widthRatio), height: 40,
                   alignment: message.outgoing ? .trailing : .leading)
            .background(BubbleShape(outgoing: message.outgoing, captionAbove: captionAbove)
                .fill(message.outgoing ? WeColors.outgoing : WeColors.incomingBubble))
            if !message.outgoing && !message.isListened {
                Circle().fill(WeUIStyle.warning).frame(width: 8, height: 8)
                    .accessibilityLabel("未播放")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("语音 \(max(1, message.duration)) 秒")
        .accessibilityHint(playing ? "轻点停止播放" : "轻点播放")
    }

    private var durationLabel: some View {
        Group {
            if isLoading || (playing && player.isLoading) {
                ProgressView().controlSize(.mini)
            } else {
                Text("\(max(1, message.duration))\"")
                    .font(.system(size: 16)).monospacedDigit()
                    .foregroundStyle(WeUIStyle.primaryText)
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        if playing && !player.isLoading {
            TimelineView(.periodic(from: .now, by: 0.33)) { context in
                let frame = Int(context.date.timeIntervalSinceReferenceDate / 0.33) % 3 + 1
                Image("\(assetBase)Playing\(frame)").renderingMode(.template).resizable()
                    .foregroundStyle(WeUIStyle.primaryText).frame(width: 24, height: 24)
            }
        } else {
            Image(assetBase).renderingMode(.template).resizable()
                .foregroundStyle(WeUIStyle.primaryText).frame(width: 24, height: 24)
        }
    }
}

/// Coordinates WeChat's hold-to-talk: slide up to cancel, 60 s limit with a 10 s countdown.
@MainActor
final class VoiceInputController: ObservableObject {
    enum Phase: Equatable { case idle, recording, cancelling, tooShort }
    @Published private(set) var phase: Phase = .idle
    let recorder = VoiceRecorder()
    private var limitTask: Task<Void, Never>?
    private var actionTask: Task<Void, Never>?
    private var isFinishing = false
    private var cancellationRequested = false
    var onSend: ((VoiceRecording) -> Void)?
    var onAction: ((String?) -> Void)?
    static let maximumDuration: TimeInterval = 60

    var isActive: Bool { phase == .recording || phase == .cancelling }

    private var touching = false

    /// Called on every drag change; only the first touch of a gesture starts recording.
    func begin() {
        guard !touching else { return }
        touching = true
        guard phase == .idle || phase == .tooShort else { return }
        Task { [weak self] in
            guard let self, await self.recorder.requestPermission(), self.touching else { return }
            let recorder = self.recorder
            guard recorder.start() else { return }
            VoicePlayer.shared.stop()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            self.phase = .recording
            self.onAction?("chatActionRecordingVoiceNote")
            self.actionTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard let self, self.isActive else { return }
                    self.onAction?("chatActionRecordingVoiceNote")
                }
            }
            self.limitTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.maximumDuration))
                guard let self, self.isActive else { return }
                await self.finish(cancel: false)
            }
        }
    }

    func update(dragOffset: CGFloat) {
        guard isActive else { return }
        let cancelling = dragOffset < -60
        if cancelling != (phase == .cancelling) {
            phase = cancelling ? .cancelling : .recording
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    func end() {
        touching = false
        guard isActive else { return }
        Task { await finish(cancel: phase == .cancelling) }
    }

    func cancel() {
        touching = false
        guard isActive else { phase = .idle; return }
        cancellationRequested = true
        if !isFinishing { Task { await finish(cancel: true) } }
    }

    private func finish(cancel: Bool) async {
        guard !isFinishing else {
            if cancel { cancellationRequested = true }
            return
        }
        isFinishing = true
        cancellationRequested = cancel
        limitTask?.cancel()
        actionTask?.cancel()
        let recordedTime = recorder.duration
        let recording = await recorder.stop(cancel: cancellationRequested)
        onAction?(nil)
        let shouldCancel = cancellationRequested
        isFinishing = false
        cancellationRequested = false
        if let recording, !shouldCancel {
            phase = .idle
            onSend?(recording)
        } else if !shouldCancel && recordedTime < 0.5 {
            phase = .tooShort
            try? await Task.sleep(for: .seconds(1))
            if phase == .tooShort { phase = .idle }
        } else {
            phase = .idle
        }
    }
}

/// WeChat's recording HUD (RecordingBkg / MessageTooShort artwork from the IPA).
struct VoiceRecordHUD: View {
    @ObservedObject var input: VoiceInputController
    @ObservedObject var recorder: VoiceRecorder

    var body: some View {
        if input.phase != .idle {
            VStack(spacing: 12) {
                switch input.phase {
                case .tooShort:
                    Image("WeChatMessageTooShort").renderingMode(.template).resizable()
                        .foregroundStyle(.white).frame(width: 80, height: 80)
                    Text("说话时间太短").font(.system(size: 14)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                case .cancelling:
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 54, weight: .light)).foregroundStyle(.white)
                        .frame(width: 80, height: 80)
                    Text("松开手指，取消发送").font(.system(size: 14)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color(red: 0.62, green: 0.21, blue: 0.20), in: RoundedRectangle(cornerRadius: 3))
                default:
                    let remaining = Int(ceil(VoiceInputController.maximumDuration - recorder.duration))
                    if remaining <= 10 {
                        Text("\(max(0, remaining))").font(.system(size: 64, weight: .light)).foregroundStyle(.white)
                            .frame(height: 80)
                    } else {
                        HStack(alignment: .bottom, spacing: 6) {
                            Image("WeChatRecordingMic").renderingMode(.template).resizable().scaledToFit()
                                .foregroundStyle(.white).frame(width: 46, height: 80)
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach((0 ..< 7).reversed(), id: \.self) { index in
                                    Rectangle().fill(.white)
                                        .frame(width: CGFloat(10 + index * 3), height: 3)
                                        .opacity(Float(index) < recorder.level * 7 ? 1 : 0.15)
                                }
                            }
                        }
                    }
                    Text("手指上滑，取消发送").font(.system(size: 14)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                }
            }
            .frame(width: 150, height: 150)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
        }
    }
}
