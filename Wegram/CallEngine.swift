import Foundation
import Combine
import AVFoundation
import UIKit
@preconcurrency import TgVoipFramework

// TDLib owns call negotiation; tgcalls owns encrypted media transport.
enum CallPhase: Equatable {
    case dialing, incoming, ringing, exchangingKeys, connecting
    case active(connectedAt: Date)
    case reconnecting
    case ended(reason: String)

    var isEnded: Bool { if case .ended = self { return true }; return false }
}

@MainActor
@Observable
final class ActiveCall: Identifiable {
    let id: Int32
    let userID: Int64
    let isOutgoing: Bool
    let isVideo: Bool
    var phase: CallPhase
    var isMuted = false
    var isSpeaker: Bool
    var remoteAudioActive = true
    var signalBars: Int32 = 4
    var remoteVideoActive = false
    var isCameraEnabled: Bool
    var isFrontCamera = true
    var incomingVideoView: UIView?
    var outgoingVideoView: UIView?
    @ObservationIgnored fileprivate var media: CallMediaSession?
    @ObservationIgnored fileprivate var connectedAt: Date?
    @ObservationIgnored fileprivate var pendingSignaling: [Data] = []
    @ObservationIgnored fileprivate var accepting = false

    init(id: Int32, userID: Int64, isOutgoing: Bool, isVideo: Bool, phase: CallPhase) {
        self.id = id; self.userID = userID; self.isOutgoing = isOutgoing
        self.isVideo = isVideo; self.phase = phase
        isSpeaker = isVideo; isCameraEnabled = isVideo
    }
}

@MainActor
@Observable
final class CallManager {
    private(set) var activeCall: ActiveCall? { didSet { onActiveCallChange?() } }
    private(set) var isStarting = false
    private var hasActiveSession: Bool { activeCall.map { !$0.phase.isEnded } == true }
    var hasOngoingCall: Bool { isStarting || hasActiveSession }
    /// Lets AccountManager route an incoming call on a background account without
    /// observing every change of that account's store.
    @ObservationIgnored var onActiveCallChange: (() -> Void)?
    @ObservationIgnored private weak var store: TelegramStore?
    private let permissions: (Bool) async -> Bool
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var endedIDs = Set<Int32>()
    @ObservationIgnored private var audioSessionActive = false
    @ObservationIgnored private var networkType: OngoingCallNetworkTypeWebrtc = .wifi
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private var endTask: Task<Void, Never>?
    @ObservationIgnored private var networkHintPlayed = false

    init(permissions: @escaping (Bool) async -> Bool = CallManager.requestPermissions) {
        self.permissions = permissions
    }

    deinit {
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        endTask?.cancel()
    }

    func attach(store: TelegramStore) { self.store = store }

    func startCall(to userID: Int64, video: Bool) {
        guard !hasOngoingCall, let store else { return }
        guard store.stage == .ready else { store.showToast("连接成功后再发起通话"); return }
        guard userID > 0, userID != store.myUserID, store.userProfiles[userID]?.isBot != true else {
            store.showToast("无法向此用户发起通话"); return
        }
        isStarting = true
        let token = generation
        Task { [weak self] in
            guard let self else { return }
            let allowed = store.isPreview ? true : await self.permissions(video)
            guard token == self.generation, store.stage == .ready else { return }
            guard !self.hasActiveSession else { self.isStarting = false; return }
            guard allowed else {
                self.isStarting = false
                store.showToast(video ? "请在系统设置中允许麦克风和相机权限" : "请在系统设置中允许麦克风权限")
                return
            }
            store.sendWithContext(["@type": "createCall", "user_id": userID,
                                   "protocol": Self.callProtocol(), "is_video": video]) { [weak self] raw in
                guard let self, token == self.generation else { return }
                self.isStarting = false
                guard raw.string("@type") == "callId" else {
                    store.showToast(Self.actionError(raw, fallback: "无法发起通话")); return
                }
                // updateCall can precede the response. Never replace an existing session.
                let id = Int32(raw.int("id"))
                guard !self.endedIDs.contains(id) else { return }
                if self.activeCall == nil {
                    self.activeCall = ActiveCall(id: id, userID: userID,
                                                 isOutgoing: true, isVideo: video, phase: .dialing)
                    self.updateCallSounds()
                }
            }
        }
    }

    func handleCallEvent(_ raw: [String: Any]) {
        guard store?.stage == .ready else { return }
        let id = Int32(raw.int("id")), userID = raw.int64("user_id")
        let state = raw.object("state"), type = state.string("@type")
        guard id > 0, userID > 0, !endedIDs.contains(id) else { return }
        if ["callStateDiscarded", "callStateError", "callStateHangingUp"].contains(type) {
            endedIDs.insert(id)
            guard let call = activeCall, call.id == id, !call.phase.isEnded else { return }
            finish(call, reason: Self.endReason(state))
            return
        }
        guard ["callStatePending", "callStateExchangingKeys", "callStateReady"].contains(type) else { return }
        if activeCall == nil || activeCall?.phase.isEnded == true {
            endTask?.cancel()
            activeCall = ActiveCall(id: id, userID: userID, isOutgoing: raw.bool("is_outgoing"),
                                    isVideo: raw.bool("is_video"), phase: raw.bool("is_outgoing") ? .dialing : .incoming)
        }
        guard let call = activeCall, !call.phase.isEnded else { return }
        guard call.id == id else {
            // One media session per account. Decline a second incoming call as busy.
            if !raw.bool("is_outgoing"), type == "callStatePending" {
                endedIDs.insert(id)
                discard(id: id, video: raw.bool("is_video"), duration: 0)
            }
            return
        }
        isStarting = false
        switch type {
        case "callStatePending":
            if !call.accepting { call.phase = call.isOutgoing ? (state.bool("is_received") ? .ringing : .dialing) : .incoming }
        case "callStateExchangingKeys": call.phase = .exchangingKeys
        case "callStateReady":
            guard call.media == nil else { return }
            call.phase = .connecting
            startMedia(call, state: state)
        default: break
        }
        updateCallSounds()
    }

    /// WeChat-style call sounds: the ring loops while waiting for an answer and
    /// the network hint plays once per reconnecting episode; preview UI stays silent.
    private func updateCallSounds() {
        guard store?.isPreview != true else { return }
        guard let call = activeCall, !call.phase.isEnded else {
            CallSoundPlayer.shared.stopRing()
            return
        }
        switch call.phase {
        case .incoming, .dialing, .ringing:
            networkHintPlayed = false
            CallSoundPlayer.shared.startRing()
        case .reconnecting:
            CallSoundPlayer.shared.stopRing()
            guard !networkHintPlayed else { return }
            networkHintPlayed = true
            CallSoundPlayer.shared.playNetworkHint()
        case .exchangingKeys, .connecting, .active:
            networkHintPlayed = false
            CallSoundPlayer.shared.stopRing()
        case .ended:
            CallSoundPlayer.shared.stopRing()
        }
    }

    func updateNetworkType(cellular: Bool) {
        networkType = cellular ? .cellularLte : .wifi
        activeCall?.media?.setNetworkType(networkType)
    }

    #if DEBUG
    /// Synthetic call UI only; never starts media or sends TDLib requests.
    func preview(phase: CallPhase, video: Bool) {
        guard store?.isPreview == true else { return }
        let call = activeCall ?? ActiveCall(id: 9001, userID: PreviewData.alice,
            isOutgoing: phase != .incoming, isVideo: video, phase: phase)
        call.phase = phase; activeCall = call
    }
    #endif

    func handleSignaling(callID: Int32, data: String) {
        guard let call = activeCall, call.id == callID, !call.phase.isEnded,
              let bytes = Self.decodeBytes(data), !bytes.isEmpty else { return }
        if let media = call.media { media.addSignaling(bytes) }
        else if call.pendingSignaling.count < 256 { call.pendingSignaling.append(bytes) }
    }

    func answer() {
        guard let call = activeCall, call.phase == .incoming, !call.accepting else { return }
        call.accepting = true
        let token = generation
        Task { [weak self, weak call] in
            guard let self, let call else { return }
            let allowed = self.store?.isPreview == true ? true : await self.permissions(call.isVideo)
            guard token == self.generation, self.activeCall === call, !call.phase.isEnded else { return }
            guard allowed else {
                call.accepting = false
                self.store?.showToast(call.isVideo ? "请在系统设置中允许麦克风和相机权限" : "请在系统设置中允许麦克风权限")
                return
            }
            call.phase = .exchangingKeys
            updateCallSounds()
            self.store?.sendWithContext(["@type": "acceptCall", "call_id": call.id, "protocol": Self.callProtocol()]) { [weak self, weak call] raw in
                guard let self, let call, self.activeCall === call, !call.phase.isEnded,
                      raw.string("@type") != "ok" else { return }
                call.accepting = false; call.phase = .incoming
                updateCallSounds()
                self.store?.showToast(Self.actionError(raw, fallback: "接听失败"))
            }
        }
    }

    func hangUp() {
        guard let call = activeCall, !call.phase.isEnded else { return }
        discard(id: call.id, video: call.isVideo, duration: call.connectedAt.map { Int32(max(0, Date().timeIntervalSince($0))) } ?? 0)
        finish(call, reason: call.phase == .incoming ? "已拒绝" : "已挂断")
    }

    private func discard(id: Int32, video: Bool, duration: Int32, disconnected: Bool = false) {
        store?.sendWithContext(["@type": "discardCall", "call_id": id, "is_disconnected": disconnected,
                                "invite_link": "", "duration": duration, "is_video": video, "connection_id": 0]) { _ in }
    }

    func toggleMute() {
        guard let call = activeCall, !call.phase.isEnded else { return }
        call.isMuted.toggle(); call.media?.setMuted(call.isMuted)
    }

    func toggleSpeaker() {
        guard let call = activeCall, !call.phase.isEnded else { return }
        do {
            if audioSessionActive { try AVAudioSession.sharedInstance().overrideOutputAudioPort(call.isSpeaker ? .none : .speaker) }
            call.isSpeaker.toggle()
        } catch { store?.showToast("无法切换音频输出") }
    }

    func toggleCamera() {
        guard let call = activeCall, call.isVideo, !call.phase.isEnded else { return }
        call.isCameraEnabled.toggle(); call.media?.setCameraEnabled(call.isCameraEnabled)
    }

    func switchCamera() {
        guard let call = activeCall, call.isVideo, !call.phase.isEnded else { return }
        call.isFrontCamera.toggle(); call.media?.switchCamera(front: call.isFrontCamera)
    }

    func dismissIfEnded() {
        guard activeCall?.phase.isEnded == true else { return }
        endTask?.cancel(); activeCall = nil
    }

    func reset() {
        generation = UUID(); isStarting = false; endTask?.cancel(); endedIDs.removeAll()
        if let call = activeCall {
            call.phase = .ended(reason: "账号已关闭")
            call.media?.stop(); call.media = nil
            call.pendingSignaling.removeAll()
            call.incomingVideoView = nil; call.outgoingVideoView = nil
        }
        activeCall = nil
        networkHintPlayed = false
        CallSoundPlayer.shared.stopRing()
        releaseAudioSession()
    }

    private func startMedia(_ call: ActiveCall, state: [String: Any]) {
        let versions = OngoingCallThreadLocalContextWebrtc.versions(withIncludeReference: false)
        let offered = state.object("protocol").array("library_versions").compactMap { $0 as? String }
        guard let version = offered.first(where: { versions.contains($0) }),
              let key = Self.decodeBytes(state.string("encryption_key")), key.count == 256 else {
            fail(call, reason: "通话协议或加密密钥无效"); return
        }
        let connections = Self.connections(from: state.array("servers").compactMap { $0 as? [String: Any] })
        guard !connections.isEmpty else { fail(call, reason: "无可用通话服务器"); return }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: call.isVideo ? .videoChat : .voiceChat, options: [.allowBluetoothHFP])
            try audio.setActive(true)
            audioSessionActive = true
            try audio.overrideOutputAudioPort(call.isSpeaker ? .speaker : .none)
        } catch { fail(call, reason: "无法启用通话音频"); return }
        if interruptionObserver == nil {
            interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                          object: nil, queue: .main) { [weak self] note in
                let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
                Task { @MainActor in
                    guard began, let self, let call = self.activeCall, !call.phase.isEnded else { return }
                    self.fail(call, reason: "通话被系统中断")
                }
            }
        }
        let media = CallMediaSession()
        call.media = media
        media.start(version: version, key: key, call: call, state: state, connections: connections, networkType: networkType,
                    stateChanged: { [weak self, weak call] state, video, audio in
            guard let self, let call, self.activeCall === call, !call.phase.isEnded else { return }
            switch state {
            case .connected:
                if call.connectedAt == nil { call.connectedAt = Date() }
                call.phase = .active(connectedAt: call.connectedAt!)
            case .failed: self.fail(call, reason: "连接失败")
            case .reconnecting: call.phase = .reconnecting
            default: break
            }
            updateCallSounds()
            call.remoteVideoActive = video == .active; call.remoteAudioActive = audio == .active
        }, signalBars: { [weak call] bars in call?.signalBars = bars },
                    signaling: { [weak self, weak call] data in
            guard let self, let call, self.activeCall === call, !call.phase.isEnded else { return }
            self.store?.sendWithContext(["@type": "sendCallSignalingData", "call_id": call.id,
                                        "data": Self.encodeBytes(data)]) { [weak self, weak call] raw in
                guard raw.string("@type") == "error", let self, let call,
                      self.activeCall === call, !call.phase.isEnded else { return }
                self.fail(call, reason: "通话信令发送失败")
            }
        }, videoViews: { [weak call] incoming, outgoing in
            guard let call, !call.phase.isEnded else { return }
            call.incomingVideoView = incoming; call.outgoingVideoView = outgoing
        })
        for data in call.pendingSignaling { media.addSignaling(data) }
        call.pendingSignaling.removeAll()
    }

    private func fail(_ call: ActiveCall, reason: String) {
        guard activeCall === call, !call.phase.isEnded else { return }
        discard(id: call.id, video: call.isVideo, duration: 0, disconnected: true)
        finish(call, reason: reason)
    }

    private func finish(_ call: ActiveCall, reason: String) {
        guard !call.phase.isEnded else { return }
        // WeChat stays silent when an unanswered incoming call is declined or missed.
        let wasWaitingForAnswer = call.phase == .incoming
        endedIDs.insert(call.id)
        call.phase = .ended(reason: reason); isStarting = false
        networkHintPlayed = false
        if wasWaitingForAnswer {
            CallSoundPlayer.shared.stopRing()
        } else {
            CallSoundPlayer.shared.playEndTone()
        }
        call.media?.stop(); call.media = nil; call.pendingSignaling.removeAll()
        call.incomingVideoView = nil; call.outgoingVideoView = nil
        releaseAudioSession()
        endTask?.cancel()
        endTask = Task { [weak self, weak call] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self, let call, self.activeCall === call, call.phase.isEnded else { return }
            self.activeCall = nil
        }
    }

    private func releaseAudioSession() {
        guard audioSessionActive else { return }
        audioSessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func requestPermissions(video: Bool) async -> Bool {
        let microphone = await AVCaptureDevice.requestAccess(for: .audio)
        guard microphone else { return false }
        return video ? await AVCaptureDevice.requestAccess(for: .video) : true
    }

    static func callProtocol() -> [String: Any] {
        let maxLayer = OngoingCallThreadLocalContextWebrtc.maxLayer()
        return ["@type": "callProtocol", "udp_p2p": true, "udp_reflector": true,
                "min_layer": 65, "max_layer": maxLayer,
                "library_versions": OngoingCallThreadLocalContextWebrtc.versions(withIncludeReference: false)]
    }

    // Match TelegramVoip/OngoingCallContext: reflector ids are sorted identically on both peers.
    static func connections(from servers: [[String: Any]]) -> [OngoingCallConnectionDescriptionWebrtc] {
        let ids = Set(servers.filter { $0.object("type").string("@type") == "callServerTypeTelegramReflector" }.map { $0.int64("id") }).sorted()
        let mapping = Dictionary(uniqueKeysWithValues: ids.prefix(255).enumerated().map { ($0.element, UInt8($0.offset + 1)) })
        return servers.flatMap { server -> [OngoingCallConnectionDescriptionWebrtc] in
            let type = server.object("type"), name = type.string("@type")
            let reflector = name == "callServerTypeTelegramReflector"
            guard reflector || name == "callServerTypeWebrtc", server.int("port") > 0, server.int("port") <= 65535 else { return [] }
            let tag = decodeBytes(type.string("peer_tag"))
            if reflector && (tag?.count != 16 || mapping[server.int64("id")] == nil) { return [] }
            return [server.string("ip_address"), server.string("ipv6_address")].filter { !$0.isEmpty }.map { ip in
                OngoingCallConnectionDescriptionWebrtc(reflectorId: reflector ? mapping[server.int64("id")]! : 0,
                    hasStun: !reflector && type.bool("supports_stun"), hasTurn: reflector || type.bool("supports_turn"),
                    hasTcp: reflector && type.bool("is_tcp"), ip: ip, port: Int32(server.int("port")),
                    username: reflector ? "reflector" : type.string("username"),
                    password: reflector ? hexString(tag!) : type.string("password"))
            }
        }
    }

    nonisolated static func hexString(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
    // TDLib's td_json_client.h: bytes are Base64 strings, never UTF-8/Latin-1.
    nonisolated static func decodeBytes(_ string: String) -> Data? { Data(base64Encoded: string) }
    nonisolated static func encodeBytes(_ data: Data) -> String { data.base64EncodedString() }
    nonisolated static func actionError(_ raw: [String: Any], fallback: String) -> String {
        let message = raw.string("message"); return message.isEmpty ? fallback : message
    }
    nonisolated static func endReason(_ state: [String: Any]) -> String {
        if state.string("@type") == "callStateError" { return "通话出错：" + state.object("error").string("message") }
        switch state.object("reason").string("@type") {
        case "callDiscardReasonHungUp": return "通话已结束"
        case "callDiscardReasonMissed": return "未接听"
        case "callDiscardReasonDeclined": return "对方已拒绝"
        case "callDiscardReasonDisconnected": return "连接中断"
        default: return "通话已结束"
        }
    }
}

/// All context creation, mutations and destruction stay on the same serial queue.
/// UIView creation/completion is provided on main by the framework.
fileprivate final class CallMediaSession {
    private let queue = CallDispatchQueue()
    private var context: OngoingCallThreadLocalContextWebrtc?
    private var capturer: OngoingCallThreadLocalContextVideoCapturer?

    @MainActor
    func start(version: String, key: Data, call: ActiveCall, state: [String: Any],
               connections: [OngoingCallConnectionDescriptionWebrtc], networkType: OngoingCallNetworkTypeWebrtc,
               stateChanged: @escaping @MainActor (OngoingCallStateWebrtc, OngoingCallRemoteVideoStateWebrtc, OngoingCallRemoteAudioStateWebrtc) -> Void,
               signalBars: @escaping @MainActor (Int32) -> Void,
               signaling: @escaping @MainActor (Data) -> Void,
               videoViews: @escaping @MainActor (UIView?, UIView?) -> Void) {
        let outgoing = call.isOutgoing, video = call.isVideo
        let muted = call.isMuted, camera = call.isCameraEnabled, front = call.isFrontCamera
        let config = state.string("config"), custom = state.string("custom_parameters"), p2p = state.bool("allow_p2p")
        queue.dispatch {
            OngoingCallThreadLocalContextWebrtc.applyServerConfig(config)
            if video {
                self.capturer = OngoingCallThreadLocalContextVideoCapturer(deviceId: front ? "" : "back", keepLandscape: false)
                self.capturer?.setIsVideoEnabled(camera)
            }
            let context = OngoingCallThreadLocalContextWebrtc(version: version, customParameters: custom.isEmpty ? nil : custom,
                queue: self.queue, proxy: nil, networkType: networkType, dataSaving: .never, derivedState: Data(), key: key,
                isOutgoing: outgoing, connections: connections, maxLayer: OngoingCallThreadLocalContextWebrtc.maxLayer(),
                allowP2P: p2p, allowTCP: true, enableStunMarking: true,
                logPath: "", statsLogPath: "", sendSignalingData: { data in Task { @MainActor in signaling(data) } },
                videoCapturer: self.capturer, preferredVideoCodec: nil, audioInputDeviceId: "", audioDevice: nil, directConnection: nil)
            self.context = context
            context.stateChanged = { state, _, video, audio, _, _ in Task { @MainActor in stateChanged(state, video, audio) } }
            context.signalBarsChanged = { bars in Task { @MainActor in signalBars(bars) } }
            context.setIsMuted(muted)
            context.setManualAudioSessionIsActive(true)
            if video {
                let capturer = self.capturer
                context.makeIncomingVideoView { incoming in
                    capturer?.makeOutgoingVideoView(false) { outgoing, _ in
                        Task { @MainActor in videoViews(incoming, outgoing) }
                    }
                }
            }
        }
    }

    func addSignaling(_ data: Data) { queue.dispatch { self.context?.addSignaling(data) } }
    func setNetworkType(_ type: OngoingCallNetworkTypeWebrtc) { queue.dispatch { self.context?.setNetworkType(type) } }
    func setMuted(_ muted: Bool) { queue.dispatch { self.context?.setIsMuted(muted) } }
    func setCameraEnabled(_ enabled: Bool) { queue.dispatch { self.capturer?.setIsVideoEnabled(enabled) } }
    func switchCamera(front: Bool) { queue.dispatch { self.capturer?.switchVideoInput(front ? "" : "back") } }
    func stop() {
        queue.dispatch {
            self.capturer?.setIsVideoEnabled(false)
            self.context?.setManualAudioSessionIsActive(false)
            self.context?.beginTermination()
            self.context?.stop(nil)
            self.context = nil; self.capturer = nil
        }
    }
}

final class CallDispatchQueue: NSObject, OngoingCallThreadLocalContextQueueWebrtc {
    private let key = DispatchSpecificKey<UInt8>()
    private let queue = DispatchQueue(label: "com.leo.wegram.call")
    override init() { super.init(); queue.setSpecific(key: key, value: 1) }
    func dispatch(_ f: @escaping () -> Void) { queue.async(execute: f) }
    func isCurrent() -> Bool { DispatchQueue.getSpecific(key: key) != nil }
    func scheduleBlock(_ f: @escaping () -> Void, after timeout: Double) -> GroupCallDisposable {
        let work = DispatchWorkItem(block: f)
        queue.asyncAfter(deadline: .now() + timeout, execute: work)
        return GroupCallDisposable(block: { work.cancel() })
    }
}
