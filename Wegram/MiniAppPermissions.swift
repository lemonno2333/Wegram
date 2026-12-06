import SwiftUI
import AVFoundation

struct MiniAppPhoneConfirmation {
    let botName: String
    let phoneNumber: String
    let requiresUnblock: Bool

    var message: String {
        let action = requiresUnblock ? "解除对该机器人的拉黑，并向它发送" : "向该机器人发送"
        return "「\(botName)」请求获取你的手机号。\n\n\(phoneNumber)\n\n允许后将\(action)你的 Telegram 联系人名片，包含姓名和手机号。"
    }
}

typealias MiniAppPhoneAccessConfirmation = (MiniAppPhoneConfirmation, @escaping (Bool) -> Void) -> Void
typealias MiniAppCustomRequestHandler = (String, String, String, @escaping MiniAppWriteAccessReply) -> Void

typealias MiniAppPhoneAccessHandler = (@escaping MiniAppWriteAccessReply, @escaping MiniAppPhoneAccessConfirmation) -> Void

struct MiniAppQRRequest: Identifiable {
    let id = UUID()
    let documentID: UUID
    let text: String
}

/// WeUI dialog spacing and separated actions; the Flutter WeChat replica's dialog
/// also keeps authorization actions outside the scrollable body. No web-supplied buttons.
struct MiniAppPermissionDialog: View {
    let title: String
    let message: String
    let allowTitle: String
    let onAnswer: (Bool) -> Void
    var cancelTitle = "不允许"
    var destructive = false
    @AccessibilityFocusState private var titleFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.55).ignoresSafeArea()
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 16) {
                            Text(title)
                                .font(.headline)
                                .foregroundStyle(WeUIStyle.primaryText)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityFocused($titleFocused)
                            Text(message)
                                .font(.body)
                                .foregroundStyle(WeUIStyle.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 32)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    WeChatSeparator()
                    if dynamicTypeSize.isAccessibilitySize {
                        action(cancelTitle, allowed: false)
                        WeChatSeparator()
                        action(allowTitle, allowed: true)
                    } else {
                        HStack(spacing: 0) {
                            action(cancelTitle, allowed: false)
                            Rectangle().fill(WeUIStyle.separator).frame(width: 0.5)
                            action(allowTitle, allowed: true)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: 360, maxHeight: min(geometry.size.height * 0.85, 440))
                .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { onAnswer(false) }
            }
        }
        .onAppear { titleFocused = true }
    }

    private func action(_ title: String, allowed: Bool) -> some View {
        Button { onAnswer(allowed) } label: {
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(allowed ? (destructive ? WeUIStyle.warning : WeUIStyle.link) : WeUIStyle.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: 64)
                .contentShape(Rectangle())
        }
        .buttonStyle(WeUICellButtonStyle())
    }
}

/// A purpose-specific scan surface: raw results only go to this Mini App's bridge,
/// never to Telegram deep-link handling. Telegram's custom QR scanner supplies the
/// lifecycle; WeChat camera-picker references supply the quiet chrome and torch control.
struct MiniAppQRScanner: View {
    let botName: String
    let text: String
    let onScan: (String) -> Void
    let onClose: () -> Void
    let onFailure: (String) -> Void
    @State private var hasTorch = false
    @State private var torchOn = false
    @State private var ready = false
    @State private var hasScanned = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            MiniAppCameraPreview(torchOn: torchOn, onReady: { available in
                hasTorch = available
                ready = true
            }, onTorchChanged: { torchOn = $0 }, onScan: { value in
                if !hasScanned { SoundEffects.playScanSuccess() }
                hasScanned = true
                onScan(value)
            }, onFailure: onFailure)
            .ignoresSafeArea()
            .accessibilityHidden(true)
            if !ready { ProgressView().tint(.white).accessibilityLabel("正在打开相机") }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 20))
                        .frame(width: 48, height: 48)
                }
                .accessibilityLabel("关闭扫码")
                Spacer()
                Text("扫一扫").font(.headline)
                Spacer()
                Color.clear.frame(width: 48, height: 48)
            }
            .padding(.horizontal, 8)
            .background(.black.opacity(0.6))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 16) {
                if hasTorch {
                    Button { torchOn.toggle() } label: {
                        Label(torchOn ? "关闭手电筒" : "打开手电筒",
                              systemImage: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.body).padding(.horizontal, 20).frame(minHeight: 48)
                            .background(.white.opacity(0.15), in: Capsule())
                    }
                    .accessibilityValue(torchOn ? "已打开" : "已关闭")
                }
                Text(hasScanned ? "已识别，请按小程序提示继续" : "将二维码放入取景框内")
                    .font(.headline)
                    .accessibilityLabel(hasScanned ? "已识别二维码" : "将二维码放入取景框内")
                if !text.isEmpty { Text(text).font(.subheadline) }
                Text("识别结果将发送给「\(botName)」")
                    .font(.footnote).foregroundStyle(.white.opacity(0.85))
            }
            .multilineTextAlignment(.center)
            .padding(20).frame(maxWidth: .infinity)
            .background(.black.opacity(0.7))
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .interactiveDismissDisabled()
        .accessibilityAction(.escape, onClose)
    }
}

struct MiniAppCameraPreview: UIViewControllerRepresentable {
    let torchOn: Bool
    let onReady: (Bool) -> Void
    let onTorchChanged: (Bool) -> Void
    let onScan: (String) -> Void
    let onFailure: (String) -> Void

    func makeUIViewController(context: Context) -> MiniAppCameraController {
        MiniAppCameraController(onReady: onReady, onTorchChanged: onTorchChanged,
                                onScan: onScan, onFailure: onFailure)
    }

    func updateUIViewController(_ controller: MiniAppCameraController, context: Context) {
        controller.setTorch(torchOn)
    }

    static func dismantleUIViewController(_ controller: MiniAppCameraController, coordinator: ()) {
        controller.shutdown()
    }
}

final class MiniAppCameraController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "wegram.mini-app-qr-camera")
    private let output = AVCaptureMetadataOutput()
    private var preview: AVCaptureVideoPreviewLayer!
    private let guide = CAShapeLayer()
    private var scanFrame = CGRect.zero
    // Device/configuration are owned by sessionQueue, never configured on the UI thread.
    private var device: AVCaptureDevice?
    private var configured = false
    private var visible = false
    private var stoppedPermanently = false
    private var lastValue: String?
    private var lastScanTime: TimeInterval = 0
    private let onReady: (Bool) -> Void
    private let onTorchChanged: (Bool) -> Void
    private let onScan: (String) -> Void
    private let onFailure: (String) -> Void

    init(onReady: @escaping (Bool) -> Void, onTorchChanged: @escaping (Bool) -> Void,
         onScan: @escaping (String) -> Void, onFailure: @escaping (String) -> Void) {
        self.onReady = onReady
        self.onTorchChanged = onTorchChanged
        self.onScan = onScan
        self.onFailure = onFailure
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        guide.fillColor = UIColor.clear.cgColor
        guide.strokeColor = UIColor.white.withAlphaComponent(0.85).cgColor
        guide.lineWidth = 3
        guide.lineCap = .round
        view.layer.addSublayer(guide)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(resume), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(pause), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(cameraFailed), name: AVCaptureSession.runtimeErrorNotification, object: session)
        center.addObserver(self, selector: #selector(cameraInterrupted), name: AVCaptureSession.wasInterruptedNotification, object: session)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = view.bounds
        if let connection = preview.connection {
            let angle: CGFloat
            switch view.window?.windowScene?.interfaceOrientation {
            case .landscapeLeft: angle = 0
            case .landscapeRight: angle = 180
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
        let side = max(0, min(260, min(view.bounds.width - 64, view.bounds.height - 64)))
        scanFrame = CGRect(x: (view.bounds.width - side) / 2, y: (view.bounds.height - side) / 2, width: side, height: side)
        let path = UIBezierPath()
        let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (scanFrame.minX, scanFrame.minY, 1, 1), (scanFrame.maxX, scanFrame.minY, -1, 1),
            (scanFrame.minX, scanFrame.maxY, 1, -1), (scanFrame.maxX, scanFrame.maxY, -1, -1)
        ]
        for (x, y, dx, dy) in corners {
            path.move(to: CGPoint(x: x, y: y + 24 * dy))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x + 24 * dx, y: y))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guide.path = path.cgPath
        CATransaction.commit()
        let region = preview.metadataOutputRectConverted(fromLayerRect: scanFrame)
        if region.width > 0, region.height > 0 {
            sessionQueue.async { [weak self] in self?.output.rectOfInterest = region }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        resume()
    }

    override func viewWillDisappear(_ animated: Bool) {
        visible = false
        pause()
        super.viewWillDisappear(animated)
    }

    @objc private func resume() {
        guard visible, !stoppedPermanently, UIApplication.shared.applicationState == .active else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: startCapture()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self, self.visible, !self.stoppedPermanently else { return }
                    if allowed { self.resume() }
                    else { self.fail("未获相机权限。可在系统设置中允许 Wegram 使用相机后重新扫码。") }
                }
            }
        default: fail("未获相机权限。可在系统设置中允许 Wegram 使用相机后重新扫码。")
        }
    }

    private func startCapture() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            do {
                if !self.configured {
                    guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                        throw NSError(domain: "WegramQR", code: 1)
                    }
                    let input = try AVCaptureDeviceInput(device: camera)
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .high
                    guard self.session.canAddInput(input), self.session.canAddOutput(self.output) else {
                        self.session.commitConfiguration()
                        throw NSError(domain: "WegramQR", code: 2)
                    }
                    self.session.addInput(input)
                    self.session.addOutput(self.output)
                    guard self.output.availableMetadataObjectTypes.contains(.qr) else {
                        self.session.commitConfiguration()
                        throw NSError(domain: "WegramQR", code: 3)
                    }
                    self.output.setMetadataObjectsDelegate(self, queue: .main)
                    self.output.metadataObjectTypes = [.qr]
                    self.session.commitConfiguration()
                    self.device = camera
                    self.configured = true
                }
                if !self.session.isRunning { self.session.startRunning() }
                let hasTorch = self.device?.hasTorch == true
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.visible, !self.stoppedPermanently else { return }
                    self.view.setNeedsLayout()
                    self.onReady(hasTorch)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.fail("无法打开相机，请稍后重新扫码。") }
            }
        }
    }

    func setTorch(_ enabled: Bool) {
        // Retain through this short queue operation so torch-off survives dismissal.
        sessionQueue.async { [self] in
            guard let device = self.device, device.hasTorch else { return }
            let mode: AVCaptureDevice.TorchMode = enabled && self.session.isRunning ? .on : .off
            guard device.torchMode != mode else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                guard device.isTorchModeSupported(mode) else {
                    DispatchQueue.main.async { [weak self] in self?.onTorchChanged(false) }
                    return
                }
                device.torchMode = mode
            } catch {
                DispatchQueue.main.async { [weak self] in self?.onTorchChanged(false) }
            }
        }
    }

    @objc private func pause() {
        setTorch(false)
        // Capture the session strongly so dismissing the controller cannot drop cleanup.
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
        lastValue = nil
        onTorchChanged(false)
    }

    @objc private func cameraFailed() {
        DispatchQueue.main.async { [weak self] in self?.fail("相机暂时不可用，请关闭后重新扫码。") }
    }

    @objc private func cameraInterrupted() {
        DispatchQueue.main.async { [weak self] in
            guard UIApplication.shared.applicationState == .active else { return }
            self?.fail("相机被占用，请稍后重新扫码。")
        }
    }

    private func fail(_ message: String) {
        guard visible, !stoppedPermanently else { return }
        shutdown()
        onFailure(message)
    }

    func shutdown() {
        guard !stoppedPermanently else { return }
        stoppedPermanently = true
        visible = false
        NotificationCenter.default.removeObserver(self)
        pause()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard visible, !stoppedPermanently, UIApplication.shared.applicationState == .active,
              let code = metadataObjects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject })
                .first(where: { code in
                    guard code.type == .qr, let transformed = preview.transformedMetadataObject(for: code) else { return false }
                    return scanFrame.contains(CGPoint(x: transformed.bounds.midX, y: transformed.bounds.midY))
                }),
              let value = code.stringValue, !value.isEmpty, value.utf8.count <= 8192 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard value != lastValue || now - lastScanTime > 2 else { return }
        lastValue = value
        lastScanTime = now
        onScan(value)
    }
}
