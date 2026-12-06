import SwiftUI
import Combine
import UIKit

/// 微信式单一全屏通话界面，所有操作复用 CallManager 的真实会话。
struct CallScreen: View {
    let manager: CallManager
    let call: ActiveCall
    let store: TelegramStore
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private var peerName: String { store.userNames[call.userID] ?? "Telegram 用户" }
    private var compact: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack {
            Color(white: 0.12).ignoresSafeArea()
            if call.remoteVideoActive, let video = call.incomingVideoView {
                CallVideoSurface(video: video).ignoresSafeArea()
                Color.black.opacity(0.3).ignoresSafeArea()
            }
            if compact {
                HStack(spacing: 32) {
                    peer.padding(.leading, 24).frame(maxWidth: .infinity)
                    ScrollView { controls.padding(.vertical, 16) }.frame(maxWidth: .infinity)
                }.padding(.horizontal, 16)
            } else {
                GeometryReader { geometry in
                    ScrollView {
                        VStack(spacing: 24) {
                            peer.padding(.top, 40)
                            Spacer(minLength: 16)
                            controls.padding(.vertical, 8)
                        }
                        .padding(.horizontal, 24).padding(.bottom, 24)
                        .frame(minHeight: geometry.size.height)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if !compact, call.isCameraEnabled, let video = call.outgoingVideoView {
                CallVideoSurface(video: video)
                    .frame(width: compact ? 72 : 96, height: compact ? 96 : 132)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(16).accessibilityLabel("本机视频预览")
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            if let message = store.toastMessage {
                Text(message).font(.subheadline).foregroundStyle(.white)
                    .multilineTextAlignment(.center).padding(12)
                    .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
                    .padding(16).allowsHitTesting(false)
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .onReceive(timer) { now = $0 }
        .accessibilityIdentifier("call.screen")
    }

    private var peer: some View {
        VStack(spacing: 16) {
            if !call.remoteVideoActive {
                Avatar(name: peerName, group: false, size: compact ? 72 : 100,
                       photoPath: store.userAvatarPaths[call.userID])
                    .accessibilityHidden(true)
            }
            if compact, call.isCameraEnabled, let video = call.outgoingVideoView {
                CallVideoSurface(video: video).frame(width: 72, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("本机视频预览")
            }
            Text(peerName).font(.title2.weight(.semibold)).foregroundStyle(.white)
                .lineLimit(2).multilineTextAlignment(.center)
            Text(status).font(.body).foregroundStyle(.white.opacity(0.85))
                .monospacedDigit().multilineTextAlignment(.center)
                .accessibilityIdentifier("call.status")
            if !call.remoteAudioActive, !call.phase.isEnded {
                Label("对方已静音", systemImage: "mic.slash.fill")
                    .font(.footnote).foregroundStyle(.white.opacity(0.85))
            }
        }.frame(maxWidth: .infinity)
    }

    private var status: String {
        switch call.phase {
        case .dialing: return "等待对方接受邀请…"
        case .incoming: return call.isVideo ? "邀请你视频通话" : "邀请你语音通话"
        case .ringing: return "正在等待对方接听…"
        case .exchangingKeys, .connecting: return "正在连接…"
        case .active(let since):
            let interval = max(0, Int(now.timeIntervalSince(since)))
            return String(format: "%02d:%02d", interval / 60, interval % 60)
        case .reconnecting: return "网络不佳，正在重新连接…"
        case .ended(let reason): return reason
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch call.phase {
        case .incoming:
            controlRow(spacing: 64).callAsFunction {
                control("phone.down.fill", label: "拒绝", color: .red, large: true, action: manager.hangUp)
                control(call.isVideo ? "video.fill" : "phone.fill", label: "接听", color: WeColors.green, large: true, action: manager.answer)
            }.frame(maxWidth: .infinity)
        case .ended:
            Button("返回", action: manager.dismissIfEnded)
                .font(.body.weight(.medium)).foregroundStyle(.white)
                .padding(.horizontal, 32).frame(minHeight: 48)
                .background(.white.opacity(0.18), in: Capsule())
                .accessibilityIdentifier("call.return")
        default:
            VStack(spacing: 24) {
                controlRow(spacing: 24).callAsFunction {
                    control(call.isMuted ? "mic.slash.fill" : "mic.fill", label: "麦克风",
                            selected: call.isMuted, value: call.isMuted ? "已静音" : "已开启", action: manager.toggleMute)
                    control(call.isSpeaker ? "speaker.wave.3.fill" : "speaker.wave.1.fill", label: "扬声器",
                            selected: call.isSpeaker, value: call.isSpeaker ? "已开启" : "已关闭", action: manager.toggleSpeaker)
                    if call.isVideo {
                        control(call.isCameraEnabled ? "video.fill" : "video.slash.fill", label: "摄像头",
                                selected: !call.isCameraEnabled, value: call.isCameraEnabled ? "已开启" : "已关闭", action: manager.toggleCamera)
                    }
                }
                controlRow(spacing: 24).callAsFunction {
                    if call.isVideo && !dynamicTypeSize.isAccessibilitySize { Color.clear.frame(width: 72, height: 1).accessibilityHidden(true) }
                    control("phone.down.fill", label: "挂断", color: .red, large: true, action: manager.hangUp)
                    if call.isVideo {
                        control("arrow.triangle.2.circlepath.camera", label: "翻转", action: manager.switchCamera)
                    }
                }
            }.frame(maxWidth: .infinity)
        }
    }

    private func controlRow(spacing: CGFloat) -> AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: spacing))
    }

    private var controlLabelLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(spacing: 16))
            : AnyLayout(VStackLayout(spacing: 10))
    }

    private func control(_ symbol: String, label: String, color: Color = .white,
                         large: Bool = false, selected: Bool = false, value: String = "",
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            controlLabelLayout {
                Image(systemName: symbol)
                    .font(.system(size: large ? 28 : 23, weight: .medium))
                    .foregroundStyle(large ? .white : selected ? Color.black : .white)
                    .frame(width: large ? 72 : 60, height: large ? 72 : 60)
                    .background(large ? color : selected ? .white : .white.opacity(0.2), in: Circle())
                Text(label).font(.subheadline).foregroundStyle(.white)
            }
            .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : 72)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(CallControlButtonStyle())
        .accessibilityLabel(label).accessibilityValue(value)
        .accessibilityIdentifier("call.\(label)")
    }
}

private struct CallVideoSurface: UIViewRepresentable {
    let video: UIView
    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.clipsToBounds = true
        return host
    }
    func updateUIView(_ host: UIView, context: Context) {
        guard video.superview !== host else { return }
        host.subviews.forEach { $0.removeFromSuperview() }
        video.removeFromSuperview()
        host.addSubview(video)
        video.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            video.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            video.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            video.topAnchor.constraint(equalTo: host.topAnchor),
            video.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
    }
}

private struct CallControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.65 : 1)
    }
}

/// Reads only the active call's identity, so the presentation host is updated when a
/// call starts or ends without re-rendering the surrounding page for unrelated changes.
struct CallPresentationLayer: View {
    let store: TelegramStore
    var body: some View {
        CallPresentationHost(store: store, callID: store.callManager.activeCall?.id)
    }
}

/// Present above the currently open sheet/browser as well as ordinary chat pages.
/// A fullScreenCover on MainView alone cannot reliably interrupt another modal.
struct CallPresentationHost: UIViewControllerRepresentable {
    let store: TelegramStore
    /// Changes whenever a call is created or cleared; drives `updateUIViewController`.
    let callID: Int32?
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.schedule(from: controller, store: store)
    }
    static func dismantleUIViewController(_ controller: UIViewController, coordinator: Coordinator) {
        coordinator.cancel()
    }

    @MainActor
    final class Coordinator {
        var host: UIHostingController<CallScreen>?
        var cancelled = false
        private var scheduled = false
        private var callID: Int32?
        private weak var sourceController: UIViewController?
        private weak var observedStore: TelegramStore?
        private var callObservation: StoreObservation?

        func schedule(from controller: UIViewController, store: TelegramStore) {
            guard !cancelled else { return }
            sourceController = controller
            if observedStore !== store {
                callObservation?.cancel()
                observedStore = store
                callID = nil
                // UIKit's full-screen host can suspend updates of the SwiftUI
                // page underneath it. Observe here so clearing activeCall closes
                // the actual controller even while that page is off-screen.
                callObservation = StoreObservation(track: { [weak store] in
                    _ = store?.callManager.activeCall?.id
                }) { [weak self] in
                    guard let self, let controller = self.sourceController, let store = self.observedStore else { return }
                    self.schedule(from: controller, store: store)
                }
            }
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard !self.cancelled, let controller = self.sourceController, let store = self.observedStore else { return }
                self.present(from: controller, store: store)
            }
        }

        func cancel() {
            cancelled = true
            callObservation?.cancel()
            callObservation = nil
            host?.dismiss(animated: false)
            host = nil; callID = nil
        }

        private func present(from controller: UIViewController, store: TelegramStore) {
            // A quick hang-up can race presentation, or a new call can arrive
            // while the old screen is dismissing. Reconcile after the transition
            // rather than discarding the controller before UIKit has removed it.
            if let transition = host?.transitionCoordinator {
                transition.animate(alongsideTransition: nil) { [weak self, weak controller, weak store] _ in
                    guard let self, let controller, let store, self.observedStore === store else { return }
                    self.schedule(from: controller, store: store)
                }
                return
            }
            guard let call = store.callManager.activeCall else {
                guard let host else { return }
                host.dismiss(animated: !UIAccessibility.isReduceMotionEnabled) { [weak self, weak host] in
                    guard let self, self.host === host else { return }
                    self.host = nil; self.callID = nil
                    if let controller = self.sourceController, let store = self.observedStore {
                        self.schedule(from: controller, store: store)
                    }
                }
                return
            }
            if let host {
                if callID != call.id {
                    host.rootView = CallScreen(manager: store.callManager, call: call, store: store)
                    callID = call.id
                }
                return
            }
            guard let root = controller.view.window?.rootViewController else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak controller, weak store] in
                    guard let self, let controller, let store, self.observedStore === store else { return }
                    self.schedule(from: controller, store: store)
                }
                return
            }
            var presenter = root
            while let presented = presenter.presentedViewController { presenter = presented }
            if let transition = presenter.transitionCoordinator {
                transition.animate(alongsideTransition: nil) { [weak self, weak controller, weak store] _ in
                    guard let self, let controller, let store, self.observedStore === store else { return }
                    self.schedule(from: controller, store: store)
                }
                return
            }
            let host = UIHostingController(rootView: CallScreen(manager: store.callManager, call: call, store: store))
            host.modalPresentationStyle = .fullScreen
            host.isModalInPresentation = true
            self.host = host; callID = call.id
            presenter.present(host, animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }
}
