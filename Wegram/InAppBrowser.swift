// In-app browser and Telegram Mini App (Web App) container.
//
// Telegram never hands an http(s) link to the system browser: tapping a link opens its own
// `WebBrowser` in-app, and Mini Apps run inside the same container with a JS bridge
// (`TelegramWebviewProxy`). WeChat's built-in browser uses the same idea with its own chrome,
// so Wegram keeps the WeChat chrome (关闭 / 标题 / ··· plus a bottom toolbar) around a WKWebView
// and follows Telegram's Web App protocol for the bridge.

import SwiftUI
import WebKit
import CoreFoundation

typealias MiniAppWriteAccessReply = (String, [String: Any]) -> Void
typealias MiniAppWriteAccessConfirmation = (@escaping (Bool) -> Void) -> Void
typealias MiniAppWriteAccessHandler = (@escaping MiniAppWriteAccessReply, @escaping MiniAppWriteAccessConfirmation) -> Void

/// A URL the app should show in its own browser instead of handing to the system.
struct BrowserRequest: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var title: String = ""
    /// TDLib `webAppInfo.launch_id` for Mini App sessions.
    var launchID: Int64 = 0
    /// TDLib `webAppUrl.require_same_origin` — only accept bridge events from the loaded origin.
    var requireSameOrigin = false
    /// `openWebApp` / `getWebAppUrl` / `getMainWebApp` sessions install the JS bridge.
    var isMiniApp = false
    var botUserID: Int64 = 0
    /// Only reply-keyboard launches may send data on behalf of the user.
    var dataButtonText: String? = nil
    var initialFullscreen = false
}

/// Button state requested by a Mini App through its main or secondary button API.
struct MiniAppButton: Equatable {
    enum Position: String {
        case top, bottom, left, right
    }

    var isVisible = false
    var text = ""
    var isActive = true
    var isProgressVisible = false
    var colorHex = "#07C160"
    var textColorHex = "#FFFFFF"
    var position: Position = .bottom
}

struct MiniAppPopupButton: Identifiable, Equatable {
    let id: String
    let text: String
    let isDestructive: Bool
    var isCancel = false
}

struct MiniAppPopup: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let message: String
    let buttons: [MiniAppPopupButton]
    var reportsToWebApp = true
}

/// Observable navigation state shared between SwiftUI chrome and the `WKWebView`.
@MainActor
final class BrowserModel: ObservableObject {
    @Published var title = ""
    @Published var currentURL: URL?
    @Published var progress: Double = 0
    @Published var isLoading = false
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var errorText: String?
    @Published var mainButton = MiniAppButton()
    @Published var secondaryButton = MiniAppButton()
    @Published var backButtonVisible = false
    @Published var closingConfirmation = false
    @Published var popup: MiniAppPopup?
    @Published private(set) var writeAccessConfirmationPresented = false
    @Published private(set) var phoneConfirmation: MiniAppPhoneConfirmation?
    @Published private(set) var storageConfirmation: MiniAppStorageRestorePrompt?
    @Published var pendingStorageRestoreID: String?
    var pendingStorageRequests: Set<String> = []
    private var storageAccessDecision: ((String?) -> Void)?
    private var queuedStorageConfirmation: MiniAppStorageRestorePrompt?
    @Published private(set) var qrScanner: MiniAppQRRequest?
    @Published var pendingPermissionEvent: String?
    private(set) var documentID = UUID()
    var bridgeDocumentToken: String?
    private var phoneAccessDecision: ((Bool) -> Void)?
    private var queuedPhoneConfirmation: MiniAppPhoneConfirmation?
    @Published private var scannerDismissing = false
    private var presentedScannerID: UUID?
    private var scannerError: String?
    var expanded = true // The full-screen host already uses all available window height.
    var isMiniApp = false
    @Published private(set) var isFullscreen = false
    @Published private(set) var windowInsets = UIEdgeInsets.zero
    var orientationLock: UIInterfaceOrientationMask?
    var initialFullscreenPending = false
    private var confirmedFullscreen = false
    private var orientationErrorPending = false
    private var geometry: MiniAppGeometry?
    private var viewportStable = true
    private var viewportTask: Task<Void, Never>?
    private var fullscreenTask: Task<Void, Never>?
    private var pendingFullscreen: (id: UUID, documentID: UUID, value: Bool)?
    private var writeAccessDecision: ((Bool) -> Void)?

    weak var webView: WKWebView?
    var initialURL: URL?
    var biometry: MiniAppBiometry?
    @Published var biometryPrompt: MiniAppBiometryPrompt?
    @Published var biometryBusy = false
    private(set) var browserVisible = false
    private var motionPresentationBlocked = false

    var biometryPresentationAvailable: Bool {
        browserVisible && !motionPresentationBlocked && !nativeInteractionPending
            && popup == nil && webView != nil
    }

    var motionAvailable: Bool {
        biometryPresentationAvailable && errorText == nil && bridgeDocumentToken != nil
    }

    func setMotionVisibility(_ visible: Bool, blocked: Bool = false) {
        browserVisible = visible
        motionPresentationBlocked = blocked
        if visible {
            MiniAppOrientation.shared.activate(self)
            applyInitialPresentation()
            presentOrientationFailureIfPossible()
        } else {
            biometry?.cancel()
            MiniAppOrientation.shared.deactivate(documentID: documentID)
        }
        MiniAppMotion.shared.synchronize(documentID: documentID)
    }

    func setMotionPresentationBlocked(_ blocked: Bool) {
        motionPresentationBlocked = blocked
        MiniAppMotion.shared.synchronize(documentID: documentID)
        if !blocked {
            presentOrientationFailureIfPossible()
            biometry?.resume()
        }
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() {
        errorText = nil
        guard let webView else { return }
        if webView.url != nil { webView.reload() }
        else if let initialURL { webView.load(URLRequest(url: initialURL)) }
    }
    func stop() { webView?.stopLoading() }

    /// Sends a native event to the Telegram Web App SDK (`TelegramGameProxy_receiveEvent`).
    func sendEvent(_ name: String, _ payload: Any? = nil, completion: (() -> Void)? = nil) {
        guard let webView, let bridgeDocumentToken else { completion?(); return }
        let data: String
        if let payload,
           let encoded = try? JSONSerialization.data(withJSONObject: payload),
           let text = String(data: encoded, encoding: .utf8) {
            data = text
        } else {
            data = "null"
        }
        let script = "window.__wegramBridgeDocumentToken === \(Self.jsString(bridgeDocumentToken)) && "
            + "window.TelegramGameProxy_receiveEvent && "
            + "window.TelegramGameProxy_receiveEvent(\(Self.jsString(name)), \(data));"
        webView.evaluateJavaScript(script) { _, _ in completion?() }
    }

    var viewportPayload: [String: Any] {
        let size = geometry?.size ?? webView?.bounds.size ?? .zero
        return ["height": Int(size.height.rounded()), "width": Int(size.width.rounded()),
                "is_state_stable": viewportStable, "is_expanded": expanded]
    }

    private static func insetsPayload(_ insets: UIEdgeInsets) -> [String: Any] {
        ["top": Int(ceil(insets.top)), "bottom": Int(ceil(insets.bottom)),
         "left": Int(ceil(insets.left)), "right": Int(ceil(insets.right))]
    }

    var safeAreaPayload: [String: Any] { Self.insetsPayload(geometry?.safeInsets ?? .zero) }
    var contentSafeAreaPayload: [String: Any] {
        // Separate from the system safe area, as in Telegram's FullscreenControls.
        Self.insetsPayload(UIEdgeInsets(top: confirmedFullscreen ? 60 : 0, left: 0, bottom: 0, right: 0))
    }

    func receiveGeometry(_ value: MiniAppGeometry) {
        guard isMiniApp else { return }
        MiniAppOrientation.shared.activate(self)
        applyInitialPresentation()
        if windowInsets != value.windowInsets { windowInsets = value.windowInsets }
        var changed = geometry != value
        geometry = value
        if let pending = pendingFullscreen, pending.documentID == documentID {
            let fillsTop = abs(value.frame.minY - value.windowBounds.minY) < 1
                && abs(value.frame.width - value.windowBounds.width) < 1
            let hasHeader = value.frame.minY >= value.windowBounds.minY + value.windowInsets.top + 43
            if (pending.value && fillsTop) || (!pending.value && hasHeader) {
                fullscreenTask?.cancel()
                pendingFullscreen = nil
                changed = changed || confirmedFullscreen != pending.value
                confirmedFullscreen = pending.value
                sendEvent("fullscreen_changed", ["is_fullscreen": pending.value])
            }
        }
        guard changed else { return }
        viewportTask?.cancel()
        viewportStable = false
        sendLayoutEvents()
        let documentID = self.documentID
        viewportTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 180_000_000) } catch { return }
            guard let self, !Task.isCancelled, self.documentID == documentID else { return }
            self.viewportStable = true
            self.sendEvent("viewport_changed", self.viewportPayload)
        }
    }

    func sendLayoutEvents() {
        sendEvent("viewport_changed", viewportPayload)
        sendEvent("safe_area_changed", safeAreaPayload)
        sendEvent("content_safe_area_changed", contentSafeAreaPayload)
    }

    func applyInitialPresentation() {
        // Launch mode is native TDLib metadata, not a script capability. Apply it even
        // before the SDK starts; web_app_ready will receive the confirmed actual state.
        guard initialFullscreenPending, browserVisible, webView?.window != nil else { return }
        initialFullscreenPending = false
        setFullscreen(true)
    }

    func sendFullscreenState() {
        guard pendingFullscreen == nil else { return }
        sendEvent("fullscreen_changed", ["is_fullscreen": confirmedFullscreen])
    }

    func setFullscreen(_ value: Bool) {
        guard isMiniApp, browserVisible, webView?.window != nil else {
            sendEvent("fullscreen_failed", ["error": "UNSUPPORTED"])
            return
        }
        guard value != isFullscreen else {
            if pendingFullscreen != nil { return } // One final event settles duplicate in-flight requests.
            if value { sendEvent("fullscreen_failed", ["error": "ALREADY_FULLSCREEN"]) }
            else { sendEvent("fullscreen_changed", ["is_fullscreen": false]) }
            return
        }
        fullscreenTask?.cancel()
        let id = UUID(), documentID = self.documentID
        pendingFullscreen = (id, documentID, value)
        isFullscreen = value
        webView?.setNeedsLayout()
        // Report success only after native geometry reflects the requested mode.
        fullscreenTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            guard let self, !Task.isCancelled, self.documentID == documentID,
                  self.pendingFullscreen?.id == id else { return }
            self.pendingFullscreen = nil
            self.isFullscreen = self.confirmedFullscreen
            self.webView?.setNeedsLayout()
            self.sendEvent("fullscreen_failed", ["error": "UNSUPPORTED"])
        }
    }

    func reportOrientationFailure() {
        orientationErrorPending = true
        presentOrientationFailureIfPossible()
    }

    private func presentOrientationFailureIfPossible() {
        guard orientationErrorPending, browserVisible, popup == nil,
              !nativeInteractionPending, !motionPresentationBlocked else { return }
        orientationErrorPending = false
        popup = MiniAppPopup(title: "无法锁定屏幕方向", message: "本次屏幕方向锁定未能应用，请稍后重试。",
            buttons: [MiniAppPopupButton(id: "close", text: "知道了", isDestructive: false, isCancel: true)], reportsToWebApp: false)
    }

    func sendTheme() {
        sendEvent("theme_changed", ["theme_params": Self.lightThemeParams])
    }

    func answerPopup(_ buttonID: String?) {
        guard let popup else { return }
        self.popup = nil
        if popup.reportsToWebApp { sendEvent("popup_closed", buttonID.map { ["button_id": $0] } ?? [:]) }
        if writeAccessDecision != nil { writeAccessConfirmationPresented = true }
        if phoneAccessDecision != nil { phoneConfirmation = queuedPhoneConfirmation }
        if storageAccessDecision != nil { storageConfirmation = queuedStorageConfirmation }
    }

    func requestWriteAccessConfirmation(_ completion: @escaping (Bool) -> Void) {
        guard !biometryBusy, writeAccessDecision == nil, phoneAccessDecision == nil, storageAccessDecision == nil,
              pendingStorageRestoreID == nil, qrScanner == nil, !scannerDismissing else {
            completion(false)
            return
        }
        webView?.endEditing(true)
        writeAccessDecision = completion
        if popup == nil { writeAccessConfirmationPresented = true }
    }

    func answerWriteAccessConfirmation(_ allowed: Bool) {
        guard let decision = writeAccessDecision else { return }
        writeAccessDecision = nil
        writeAccessConfirmationPresented = false
        decision(allowed)
    }

    var permissionVisible: Bool {
        writeAccessConfirmationPresented || phoneConfirmation != nil || storageConfirmation != nil || biometryPrompt != nil
    }
    var nativeInteractionPending: Bool {
        biometryBusy || pendingPermissionEvent != nil || writeAccessDecision != nil || phoneAccessDecision != nil
            || storageAccessDecision != nil || pendingStorageRestoreID != nil || qrScanner != nil || scannerDismissing
    }

    func requestPhoneConfirmation(_ info: MiniAppPhoneConfirmation, completion: @escaping (Bool) -> Void) {
        guard !biometryBusy, phoneAccessDecision == nil, writeAccessDecision == nil, storageAccessDecision == nil,
              pendingStorageRestoreID == nil, qrScanner == nil, !scannerDismissing else {
            completion(false)
            return
        }
        webView?.endEditing(true)
        phoneAccessDecision = completion
        queuedPhoneConfirmation = info
        if popup == nil { phoneConfirmation = info }
    }

    func answerPhoneConfirmation(_ allowed: Bool) {
        guard let decision = phoneAccessDecision else { return }
        phoneAccessDecision = nil
        queuedPhoneConfirmation = nil
        phoneConfirmation = nil
        decision(allowed)
    }

    func requestStorageConfirmation(_ info: MiniAppStorageRestorePrompt, completion: @escaping (String?) -> Void) {
        guard !biometryBusy, storageAccessDecision == nil, pendingPermissionEvent == nil,
              phoneAccessDecision == nil, writeAccessDecision == nil, qrScanner == nil, !scannerDismissing else {
            completion(nil)
            return
        }
        webView?.endEditing(true)
        storageAccessDecision = completion
        queuedStorageConfirmation = info
        if popup == nil { storageConfirmation = info }
    }

    func answerStorageConfirmation(_ snapshotID: String?) {
        guard let decision = storageAccessDecision else { return }
        storageAccessDecision = nil
        queuedStorageConfirmation = nil
        storageConfirmation = nil
        // Keep pendingStorageRestoreID until the asynchronous Keychain result.
        decision(snapshotID)
    }

    func openQRScanner(text: String) {
        // Ignore duplicates while active, but acknowledge a new request during dismissal.
        guard qrScanner == nil else { return }
        guard !nativeInteractionPending, popup == nil else {
            sendEvent("scan_qr_popup_closed")
            return
        }
        webView?.endEditing(true)
        qrScanner = MiniAppQRRequest(documentID: documentID, text: String(text.prefix(64)))
    }

    func scannerDidAppear(id: UUID) {
        guard qrScanner?.id == id else { return }
        presentedScannerID = id
    }

    func receiveQRCode(_ text: String, request: MiniAppQRRequest) {
        guard qrScanner?.id == request.id, documentID == request.documentID else { return }
        sendEvent("qr_text_received", ["data": text])
    }

    func closeQRScanner(id: UUID? = nil, notify: Bool, error: String? = nil) {
        guard let scanner = qrScanner, id == nil || id == scanner.id else { return }
        // A script can open and close before SwiftUI presents anything; in that
        // case onDismiss never runs, so do not leave permission requests blocked.
        scannerDismissing = presentedScannerID == scanner.id
        scannerError = error
        qrScanner = nil
        if notify, scanner.documentID == documentID { sendEvent("scan_qr_popup_closed") }
    }

    func scannerDidDismiss() {
        presentedScannerID = nil
        scannerDismissing = false
        if let error = scannerError {
            scannerError = nil
            popup = MiniAppPopup(title: "无法扫码", message: error,
                                 buttons: [MiniAppPopupButton(id: "close", text: "关闭", isDestructive: false, isCancel: true)],
                                 reportsToWebApp: false)
        }
    }

    /// Invalidate before invoking cancellations: no old permission/scanner result may
    /// be evaluated in a newly loaded document, including a same-URL reload.
    func invalidateDocument() {
        biometry?.cancel()
        let previousDocumentID = documentID
        documentID = UUID()
        MiniAppMotion.shared.invalidate(documentID: previousDocumentID)
        orientationLock = nil
        if browserVisible {
            // Replace document ownership in place, without a transient portrait request.
            MiniAppOrientation.shared.activate(self)
        } else {
            MiniAppOrientation.shared.deactivate(documentID: previousDocumentID)
        }
        orientationErrorPending = false
        fullscreenTask?.cancel()
        viewportTask?.cancel()
        pendingFullscreen = nil
        initialFullscreenPending = false
        confirmedFullscreen = false
        isFullscreen = false
        viewportStable = true
        bridgeDocumentToken = nil
        pendingPermissionEvent = nil
        pendingStorageRestoreID = nil
        pendingStorageRequests.removeAll()
        answerStorageConfirmation(nil)
        answerWriteAccessConfirmation(false)
        answerPhoneConfirmation(false)
        popup = nil
        closeQRScanner(notify: false)
        scannerError = nil
    }

    private static func jsString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let text = String(data: data, encoding: .utf8),
              text.hasPrefix("["), text.hasSuffix("]") else { return "\"\"" }
        return String(text.dropFirst().dropLast())
    }

    /// Wegram is light-only, so Mini Apps always receive the WeChat light palette.
    static let lightThemeParams: [String: String] = [
        "bg_color": "#EDEDED", "secondary_bg_color": "#FFFFFF",
        "text_color": "#191919", "hint_color": "#888888", "link_color": "#576B95",
        "button_color": "#07C160", "button_text_color": "#FFFFFF",
        "header_bg_color": "#F7F7F7", "accent_text_color": "#07C160",
        "section_bg_color": "#FFFFFF", "section_header_text_color": "#888888",
        "subtitle_text_color": "#888888", "destructive_text_color": "#FA5151",
        "section_separator_color": "#E5E5E5", "bottom_bar_bg_color": "#F7F7F7",
    ]
}

/// WeChat-style in-app browser chrome around `WKWebView`.
struct InAppBrowserView: View {
    let request: BrowserRequest
    let onOpenExternal: (URL) -> Void
    let onOpenTelegramLink: (URL) -> Void
    let onWebAppEvent: (String, String) -> Void
    let onRequestWriteAccess: MiniAppWriteAccessHandler
    var onRequestPhoneAccess: MiniAppPhoneAccessHandler? = nil
    var onCustomRequest: MiniAppCustomRequestHandler? = nil
    var onStorageRequest: MiniAppStorageHandler? = nil
    var biometryIdentity: MiniAppBiometryIdentityProvider? = nil
    var websiteDataStoreID: UUID? = nil
    var onInvalidatePermissions: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = BrowserModel()
    @State private var showMenu = false
    @State private var showCloseConfirm = false
    @State private var sharePayload: SharePayload?

    private var currentURL: URL { model.currentURL ?? request.url }

    private var displayTitle: String {
        if !model.title.isEmpty { return model.title }
        if !request.title.isEmpty { return request.title }
        return request.url.host ?? request.url.absoluteString
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.isFullscreen { header }
            ZStack(alignment: .top) {
                BrowserWebView(request: request, model: model,
                               onOpenExternal: onOpenExternal,
                               onOpenTelegramLink: onOpenTelegramLink,
                               onWebAppEvent: onWebAppEvent,
                               onRequestWriteAccess: onRequestWriteAccess,
                               onRequestPhoneAccess: onRequestPhoneAccess,
                               onCustomRequest: onCustomRequest,
                               onStorageRequest: onStorageRequest,
                               biometryIdentity: biometryIdentity,
                               websiteDataStoreID: websiteDataStoreID,
                               onInvalidatePermissions: onInvalidatePermissions)
                if model.isLoading {
                    ProgressView(value: max(0.02, model.progress))
                        .progressViewStyle(.linear)
                        .tint(WeColors.green)
                        .frame(height: 2)
                }
                if let errorText = model.errorText {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 40)).foregroundStyle(WeUIStyle.tertiaryText)
                        Text(errorText).font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                        if request.isMiniApp {
                            Button("重新加载") { model.reload() }
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(WeColors.green)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(WeUIStyle.background)
                }
            }
            if request.isMiniApp, model.mainButton.isVisible || model.secondaryButton.isVisible {
                miniAppButtons
                    .padding(.leading, model.isFullscreen ? model.windowInsets.left : 0)
                    .padding(.trailing, model.isFullscreen ? model.windowInsets.right : 0)
                    .padding(.bottom, model.isFullscreen ? model.windowInsets.bottom : 0)
                    .background(WeUIStyle.background)
            }
            if !request.isMiniApp { toolbar }
        }
        .overlay(alignment: .top) {
            if model.isFullscreen { fullscreenControls }
        }
        .ignoresSafeArea(.container, edges: model.isFullscreen ? .all : [])
        .background(WeUIStyle.background)
        .allowsHitTesting(!model.permissionVisible)
        .accessibilityHidden(model.permissionVisible)
        .overlay {
            if let prompt = model.biometryPrompt {
                MiniAppPermissionDialog(title: prompt.title, message: prompt.message, allowTitle: prompt.allowTitle,
                    onAnswer: { model.biometry?.answerPrompt($0) }, cancelTitle: prompt.cancelTitle,
                    destructive: prompt.destructive)
            } else if let confirmation = model.storageConfirmation {
                MiniAppStorageRestoreDialog(prompt: confirmation, onAnswer: model.answerStorageConfirmation)
            } else if let confirmation = model.phoneConfirmation {
                MiniAppPermissionDialog(title: "允许获取手机号？", message: confirmation.message,
                    allowTitle: confirmation.requiresUnblock ? "解除拉黑并发送" : "允许并发送",
                    onAnswer: model.answerPhoneConfirmation)
            } else if model.writeAccessConfirmationPresented {
                MiniAppPermissionDialog(title: "允许小程序发送消息？",
                    message: "允许「\(request.title.isEmpty ? "此小程序" : request.title)」通过 Telegram 向你发送消息。",
                    allowTitle: "允许", onAnswer: model.answerWriteAccessConfirmation)
            }
        }
        .interactiveDismissDisabled(request.isMiniApp && (model.closingConfirmation || model.permissionVisible))
        .confirmationDialog("网页操作", isPresented: $showMenu, titleVisibility: .hidden) {
            if request.isMiniApp {
                if biometryIdentity != nil {
                    Button("生物识别权限") {
                        // The menu has just closed; wait for its presentation blocker to clear.
                        DispatchQueue.main.async { model.biometry?.openSettings() }
                    }.disabled(model.nativeInteractionPending)
                }
                if model.isFullscreen { Button("退出全屏") { model.setFullscreen(false) } }
                if model.errorText == nil { Button("刷新") { model.reload() } }
            } else {
                Button("在浏览器中打开") { onOpenExternal(currentURL) }
                Button("拷贝链接") { UIPasteboard.general.url = currentURL }
            }
            Button("取消", role: .cancel) { }
        }
        .confirmationDialog("确定关闭小程序？", isPresented: $showCloseConfirm, titleVisibility: .visible) {
            Button("关闭", role: .destructive) { dismiss() }
            Button("取消", role: .cancel) { }
        }
        .sheet(item: $sharePayload) { ActivityView(url: $0.url) }
        .fullScreenCover(item: Binding(get: { model.qrScanner }, set: { value in
            if value == nil { model.closeQRScanner(notify: true) }
        }), onDismiss: { model.scannerDidDismiss() }) { scanner in
            MiniAppQRScanner(botName: request.title.isEmpty ? "此小程序" : request.title, text: scanner.text,
                onScan: { model.receiveQRCode($0, request: scanner) },
                onClose: { model.closeQRScanner(id: scanner.id, notify: true) },
                onFailure: { model.closeQRScanner(id: scanner.id, notify: true, error: $0) })
                .onAppear { model.scannerDidAppear(id: scanner.id) }
        }
        .alert(model.popup?.title ?? "提示", isPresented: Binding(get: { model.popup != nil }, set: { presented in
            if !presented, let popup = model.popup {
                Task { @MainActor in
                    await Task.yield()
                    if model.popup?.id == popup.id { model.answerPopup(nil) }
                }
            }
        })) {
            if let popup = model.popup {
                ForEach(popup.buttons) { button in
                    Button(button.text, role: button.isDestructive ? .destructive : (button.isCancel ? .cancel : nil)) {
                        model.answerPopup(button.id)
                    }
                }
                if popup.buttons.isEmpty { Button("关闭", role: .cancel) { model.answerPopup(nil) } }
            }
        } message: { Text(model.popup?.message ?? "") }
        .onAppear { model.setMotionVisibility(true, blocked: motionBlocked) }
        .onDisappear { model.setMotionVisibility(false) }
        .onChange(of: motionBlocked) { _, blocked in
            model.setMotionPresentationBlocked(blocked)
        }
    }

    private var motionBlocked: Bool {
        showMenu || showCloseConfirm || sharePayload != nil || model.nativeInteractionPending || model.popup != nil
    }

    private var fullscreenControls: some View {
        HStack(spacing: 8) {
            if model.backButtonVisible {
                Button { model.sendEvent("back_button_pressed") } label: {
                    WeChatSymbol(name: "chevron.left", size: 17, weight: .semibold)
                        .frame(width: 44, height: 44)
                }
                .background(WeUIStyle.surface, in: Capsule())
                .clipShape(Capsule())
                .accessibilityLabel("小程序返回")
            }
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                Button { showMenu = true } label: {
                    Group {
                        if model.biometryBusy { ProgressView().accessibilityLabel("正在处理生物识别请求") }
                        else { WeChatSymbol(name: "ellipsis", size: 18, weight: .semibold) }
                    }.frame(width: 44, height: 44)
                }
                .accessibilityLabel(model.biometryBusy ? "正在处理生物识别请求" : "小程序更多")
                .disabled(model.biometryBusy)
                Rectangle().fill(WeUIStyle.tertiaryText.opacity(0.25))
                    .frame(width: 0.5, height: 18).accessibilityHidden(true)
                Button {
                    if model.closingConfirmation { showCloseConfirm = true } else { dismiss() }
                } label: {
                    WeChatSymbol(name: "xmark", size: 16, weight: .medium)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("关闭小程序")
            }
            .background(WeUIStyle.surface, in: Capsule())
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(WeUIStyle.tertiaryText.opacity(0.2), lineWidth: 0.5))
        }
        .foregroundStyle(WeUIStyle.primaryText)
        .buttonStyle(WeUICellButtonStyle())
        .padding(.leading, model.windowInsets.left + 8)
        .padding(.trailing, model.windowInsets.right + 8)
        .padding(.top, model.windowInsets.top + 8)
        .padding(.bottom, 8)
    }

    private var miniAppButtons: some View {
        Group {
            if model.mainButton.isVisible && model.secondaryButton.isVisible {
                switch model.secondaryButton.position {
                case .left:
                    HStack(spacing: 8) {
                        miniAppButton(model.secondaryButton, event: "secondary_button_pressed")
                        miniAppButton(model.mainButton, event: "main_button_pressed")
                    }
                case .right:
                    HStack(spacing: 8) {
                        miniAppButton(model.mainButton, event: "main_button_pressed")
                        miniAppButton(model.secondaryButton, event: "secondary_button_pressed")
                    }
                case .top:
                    VStack(spacing: 8) {
                        miniAppButton(model.secondaryButton, event: "secondary_button_pressed")
                        miniAppButton(model.mainButton, event: "main_button_pressed")
                    }
                case .bottom:
                    VStack(spacing: 8) {
                        miniAppButton(model.mainButton, event: "main_button_pressed")
                        miniAppButton(model.secondaryButton, event: "secondary_button_pressed")
                    }
                }
            } else if model.mainButton.isVisible {
                miniAppButton(model.mainButton, event: "main_button_pressed")
            } else if model.secondaryButton.isVisible {
                miniAppButton(model.secondaryButton, event: "secondary_button_pressed")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(WeColors.bar)
        .overlay(alignment: .top) { WeChatSeparator() }
    }

    private func miniAppButton(_ button: MiniAppButton, event: String) -> some View {
        let active = button.isActive && !button.isProgressVisible
        return Button {
            model.biometry?.recordTouch()
            model.sendEvent(event)
        } label: {
            ZStack {
                if button.isProgressVisible {
                    ProgressView().tint(Color(hex: button.textColorHex))
                } else {
                    Text(button.text)
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .foregroundStyle(Color(hex: button.textColorHex))
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Color(hex: button.colorHex).opacity(active ? 1 : 0.45),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!active)
        .accessibilityLabel(button.text)
    }

    private var header: some View {
        ZStack {
            HStack(spacing: 8) {
                if model.pendingPermissionEvent != nil || model.biometryBusy {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("正在处理授权请求")
                }
                Text(displayTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, model.backButtonVisible ? 100 : 76)
            HStack(spacing: 0) {
                if model.backButtonVisible {
                    Button { model.sendEvent("back_button_pressed") } label: {
                        WeChatSymbol(name: "chevron.left", size: 17, weight: .semibold)
                            .foregroundStyle(WeUIStyle.primaryText)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("小程序返回")
                }
                Button {
                    if model.closingConfirmation { showCloseConfirm = true } else { dismiss() }
                } label: {
                    WeChatSymbol(name: "xmark", size: 17, weight: .medium)
                        .foregroundStyle(WeUIStyle.primaryText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("关闭")
                Spacer(minLength: 0)
                Button { showMenu = true } label: {
                    WeChatSymbol(name: "ellipsis", size: 18, weight: .medium)
                        .foregroundStyle(WeUIStyle.primaryText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("更多")
                .disabled(model.biometryBusy)
            }
        }
        .frame(height: 44)
        .background(WeColors.canvas)
        .overlay(alignment: .bottom) { WeChatSeparator() }
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            toolbarButton("chevron.left", label: "后退", enabled: model.canGoBack) { model.goBack() }
            toolbarButton("chevron.right", label: "前进", enabled: model.canGoForward) { model.goForward() }
            toolbarButton(model.isLoading ? "xmark" : "arrow.clockwise",
                          label: model.isLoading ? "停止" : "刷新", enabled: true) {
                model.isLoading ? model.stop() : model.reload()
            }
            toolbarButton("square.and.arrow.up", label: "分享", enabled: true) {
                sharePayload = SharePayload(url: currentURL)
            }
        }
        .frame(height: 49)
        .background(WeColors.bar)
        .overlay(alignment: .top) { WeChatSeparator() }
    }

    private func toolbarButton(_ symbol: String, label: String, enabled: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            WeChatSymbol(name: symbol, size: 20)
                .foregroundStyle(enabled ? WeUIStyle.primaryText : WeUIStyle.tertiaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// `WKWebView` wrapper. In Mini App mode it installs Telegram's `TelegramWebviewProxy` bridge.
struct BrowserWebView: UIViewRepresentable {
    let request: BrowserRequest
    @ObservedObject var model: BrowserModel
    let onOpenExternal: (URL) -> Void
    let onOpenTelegramLink: (URL) -> Void
    let onWebAppEvent: (String, String) -> Void
    let onRequestWriteAccess: MiniAppWriteAccessHandler
    var onRequestPhoneAccess: MiniAppPhoneAccessHandler? = nil
    var onCustomRequest: MiniAppCustomRequestHandler? = nil
    var onStorageRequest: MiniAppStorageHandler? = nil
    var biometryIdentity: MiniAppBiometryIdentityProvider? = nil
    var websiteDataStoreID: UUID? = nil
    var onInvalidatePermissions: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, request: request,
                    onOpenExternal: onOpenExternal,
                    onOpenTelegramLink: onOpenTelegramLink,
                    onWebAppEvent: onWebAppEvent,
                    onRequestWriteAccess: onRequestWriteAccess,
                    onRequestPhoneAccess: onRequestPhoneAccess,
                    onCustomRequest: onCustomRequest,
                    onStorageRequest: onStorageRequest,
                    onInvalidatePermissions: onInvalidatePermissions)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = websiteDataStoreID.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .nonPersistent()
        if request.isMiniApp {
            let controller = WKUserContentController()
            controller.add(context.coordinator, name: "wegramWebApp")
            let trustedOrigin = request.requireSameOrigin ? Self.originString(for: request.url) : nil
            controller.addUserScript(WKUserScript(source: Self.bridgeScript(trustedOrigin: trustedOrigin),
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true))
            configuration.userContentController = controller
            configuration.allowsInlineMediaPlayback = true
        }
        let webView = MiniAppWebView(frame: .zero, configuration: configuration)
        if request.isMiniApp, let biometryIdentity {
            model.biometry = MiniAppBiometry(model: model, identity: biometryIdentity)
            let touchObserver = MiniAppBiometryTouchObserver(target: nil, action: nil)
            touchObserver.cancelsTouchesInView = false
            touchObserver.delaysTouchesBegan = false
            touchObserver.delaysTouchesEnded = false
            touchObserver.onTouch = { [weak model] in model?.biometry?.recordTouch() }
            webView.addGestureRecognizer(touchObserver)
        }
        model.isMiniApp = request.isMiniApp
        if request.isMiniApp {
            webView.scrollView.contentInsetAdjustmentBehavior = .never
            webView.geometryChanged = { [weak model] in model?.receiveGeometry($0) }
        }
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.attach(webView)
        model.webView = webView
        model.initialURL = request.url
        webView.load(URLRequest(url: request.url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.request = request
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        (webView as? MiniAppWebView)?.geometryChanged = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "wegramWebApp")
        // Dismantling can run while SwiftUI tears down the hosting graph; publishing
        // BrowserModel/store changes then re-enters GraphHost (exclusivity trap).
        // Every cleanup step is keyed by documentID/requestID, so a newer browser is unaffected.
        DispatchQueue.main.async {
            coordinator.model.setMotionVisibility(false)
            coordinator.invalidatePermissions()
        }
    }

    /// Telegram's Mini App bridge, matching `TelegramWebviewProxy` from the official clients.
    /// When the server requires the same origin, the bridge is only installed on that origin.
    private static func bridgeScript(trustedOrigin: String?) -> String {
        let guardLine = trustedOrigin.map {
            "if (window.location.origin !== \(jsLiteral($0))) { return; }"
        } ?? ""
        return """
        (function() {
          \(guardLine)
          if (window.TelegramWebviewProxy) { return; }
          var bytes = new Uint8Array(16);
          window.crypto.getRandomValues(bytes);
          var documentToken = Array.from(bytes, function(b) { return b.toString(16).padStart(2, "0"); }).join("");
          Object.defineProperty(window, "__wegramBridgeDocumentToken", {value: documentToken});
          window.TelegramWebviewProxy = {
            postEvent: function(eventType, eventData) {
              try {
                window.webkit.messageHandlers.wegramWebApp.postMessage({
                  eventType: String(eventType),
                  documentToken: documentToken,
                  eventData: (eventData === undefined || eventData === null) ? "" : String(eventData)
                });
              } catch (e) {}
            }
          };
          window.TelegramWebviewProxyProto = window.TelegramWebviewProxy;
        })();
        """
    }

    private static func jsLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let text = String(data: data, encoding: .utf8),
              text.hasPrefix("["), text.hasSuffix("]") else { return "\"\"" }
        return String(text.dropFirst().dropLast())
    }

    /// Canonical `scheme://host[:port]` with default ports omitted.
    static func originString(for url: URL) -> String {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(),
              !scheme.isEmpty, !host.isEmpty else { return "" }
        if let port = url.port, port != 0,
           !((scheme == "https" && port == 443) || (scheme == "http" && port == 80)) {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    /// Main-frame events only, with TDLib's per-launch same-origin requirement.
    static func isTrusted(isMainFrame: Bool, scheme: String, host: String, port: Int,
                          request: BrowserRequest) -> Bool {
        guard request.isMiniApp, isMainFrame else { return false }
        guard request.requireSameOrigin else { return true }
        let expected = originString(for: request.url)
        guard !expected.isEmpty else { return false }
        let scheme = scheme.lowercased(), host = host.lowercased()
        guard !scheme.isEmpty, !host.isEmpty else { return false }
        let actual: String
        if port != 0, !((scheme == "https" && port == 443) || (scheme == "http" && port == 80)) {
            actual = "\(scheme)://\(host):\(port)"
        } else {
            actual = "\(scheme)://\(host)"
        }
        return actual == expected
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let model: BrowserModel
        var request: BrowserRequest
        let onOpenExternal: (URL) -> Void
        let onOpenTelegramLink: (URL) -> Void
        let onWebAppEvent: (String, String) -> Void
        let onRequestWriteAccess: MiniAppWriteAccessHandler?
        let onRequestPhoneAccess: MiniAppPhoneAccessHandler?
        let onCustomRequest: MiniAppCustomRequestHandler?
        let onStorageRequest: MiniAppStorageHandler?
        let onInvalidatePermissions: () -> Void
        private var observations: [NSKeyValueObservation] = []
        private var hasStartedNavigation = false

        init(model: BrowserModel, request: BrowserRequest,
             onOpenExternal: @escaping (URL) -> Void,
             onOpenTelegramLink: @escaping (URL) -> Void,
             onWebAppEvent: @escaping (String, String) -> Void,
             onRequestWriteAccess: MiniAppWriteAccessHandler? = nil,
             onRequestPhoneAccess: MiniAppPhoneAccessHandler? = nil,
             onCustomRequest: MiniAppCustomRequestHandler? = nil,
             onStorageRequest: MiniAppStorageHandler? = nil,
             onInvalidatePermissions: @escaping () -> Void = {}) {
            self.model = model
            self.request = request
            self.onOpenExternal = onOpenExternal
            self.onOpenTelegramLink = onOpenTelegramLink
            self.onWebAppEvent = onWebAppEvent
            self.onRequestWriteAccess = onRequestWriteAccess
            self.onRequestPhoneAccess = onRequestPhoneAccess
            self.onCustomRequest = onCustomRequest
            self.onStorageRequest = onStorageRequest
            self.onInvalidatePermissions = onInvalidatePermissions
        }

        func attach(_ webView: WKWebView) {
            observations = [
                webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor in self?.model.currentURL = view.url }
                },
                webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor in self?.model.title = view.title ?? "" }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor in self?.model.progress = view.estimatedProgress }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor in self?.model.isLoading = view.isLoading }
                },
                webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor in self?.model.canGoBack = view.canGoBack }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor in self?.model.canGoForward = view.canGoForward }
                },
            ]
        }

        func invalidatePermissions() {
            onInvalidatePermissions()
            model.invalidateDocument()
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            invalidatePermissions()
            if !hasStartedNavigation {
                hasStartedNavigation = true
                model.initialFullscreenPending = request.initialFullscreen
            }
            model.errorText = nil
            model.mainButton = MiniAppButton()
            model.secondaryButton = MiniAppButton()
            model.backButtonVisible = false
            model.closingConfirmation = false
            model.popup = nil
            model.applyInitialPresentation()
        }

        // Links with target=_blank stay in this browser; custom/TG URLs still pass
        // through the navigation policy before they are opened.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            model.isLoading = false
            model.errorText = nil
            webView.setNeedsLayout()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            invalidatePermissions()
            model.isLoading = false
            model.errorText = "页面已中断，请重新加载"
        }

        private func report(_ error: Error) {
            model.isLoading = false
            let code = (error as NSError).code
            // -999 is "cancelled", which happens on every user-initiated navigation.
            guard code != NSURLErrorCancelled else { return }
            invalidatePermissions()
            model.errorText = "无法打开页面，请检查网络连接"
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow); return
            }
            let allowed: Set<String> = ["http", "https", "about", "data", "file"]
            if let scheme = url.scheme?.lowercased(), !allowed.contains(scheme) {
                if DeepLink.isTelegramURL(url) {
                    onOpenTelegramLink(url)
                } else {
                    onOpenExternal(url)
                }
                decisionHandler(.cancel)
                return
            }
            if DeepLink.isTelegramURL(url) {
                onOpenTelegramLink(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        nonisolated func userContentController(_ userContentController: WKUserContentController,
                                               didReceive message: WKScriptMessage) {
            Task { @MainActor in
                guard let body = message.body as? [String: Any] else { return }
                let eventType = body["eventType"] as? String ?? ""
                let eventData = body["eventData"] as? String ?? ""
                guard !eventType.isEmpty, eventType.utf8.count <= 128 else { return }
                let maxPayloadBytes: Int
                switch eventType {
                case "web_app_device_storage_save_key", "web_app_device_storage_get_key", "web_app_device_storage_clear",
                     "web_app_secure_storage_save_key", "web_app_secure_storage_get_key", "web_app_secure_storage_restore_key",
                     "web_app_secure_storage_clear":
                    // 5 MiB of UTF-8 keys/values can expand sixfold when JSON-escaped.
                    // Keep the smaller existing limit for every unrelated bridge API.
                    maxPayloadBytes = MiniAppStorage.maxBytes * 6 + 2048
                default: maxPayloadBytes = 131_072
                }
                guard eventData.utf8.count <= maxPayloadBytes else { return }
                let frameInfo = message.frameInfo
                let origin = frameInfo.securityOrigin
                guard BrowserWebView.isTrusted(isMainFrame: frameInfo.isMainFrame, scheme: origin.protocol,
                                               host: origin.host, port: origin.port, request: self.request) else { return }
                guard let token = body["documentToken"] as? String, token.count == 32,
                      let webView = message.webView, webView === self.model.webView else { return }
                let documentID = self.model.documentID
                // The JS token is unique to a document, even when its URL is unchanged.
                // Check at execution time, not just when a queued WKScriptMessage arrived.
                // callAsyncJavaScript returns an optional; async evaluateJavaScript traps on undefined.
                let value = try? await webView.callAsyncJavaScript("return window.__wegramBridgeDocumentToken",
                                                                   in: nil, contentWorld: .page)
                guard value as? String == token, self.model.documentID == documentID,
                      self.model.webView === webView else { return }
                self.model.bridgeDocumentToken = token
                self.model.applyInitialPresentation()
                self.handleBridgeEvent(eventType, eventData)
            }
        }

        func handleBridgeEvent(_ eventType: String, _ eventData: String) {
            let payload = eventData.data(using: .utf8).flatMap {
                try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
            }
            switch eventType {
            case "web_app_biometry_get_info", "web_app_biometry_request_access", "web_app_biometry_request_auth",
                 "web_app_biometry_update_token", "web_app_biometry_open_settings":
                model.biometry?.handle(eventType, payload: payload ?? [:])
            case "web_app_start_accelerometer", "web_app_stop_accelerometer":
                MiniAppMotion.shared.handle(.accelerometer, start: eventType == "web_app_start_accelerometer",
                                           payload: payload, model: model)
            case "web_app_start_gyroscope", "web_app_stop_gyroscope":
                MiniAppMotion.shared.handle(.gyroscope, start: eventType == "web_app_start_gyroscope",
                                           payload: payload, model: model)
            case "web_app_start_device_orientation", "web_app_stop_device_orientation":
                MiniAppMotion.shared.handle(.deviceOrientation, start: eventType == "web_app_start_device_orientation",
                                           payload: payload, model: model)
            case "web_app_request_fullscreen":
                model.setFullscreen(true)
            case "web_app_exit_fullscreen":
                model.setFullscreen(false)
            case "web_app_toggle_orientation_lock":
                if let locked = payload?["locked"] as? NSNumber, CFGetTypeID(locked) == CFBooleanGetTypeID() {
                    MiniAppOrientation.shared.setLocked(locked.boolValue, model: model)
                }
            case "web_app_ready":
                model.sendTheme()
                model.sendLayoutEvents()
                model.sendFullscreenState()
            case "web_app_expand":
                model.expanded = true
                model.sendEvent("viewport_changed", model.viewportPayload)
            case "web_app_request_theme":
                model.sendTheme()
            case "web_app_request_viewport":
                model.sendEvent("viewport_changed", model.viewportPayload)
            case "web_app_request_safe_area":
                model.sendEvent("safe_area_changed", model.safeAreaPayload)
            case "web_app_request_content_safe_area":
                model.sendEvent("content_safe_area_changed", model.contentSafeAreaPayload)
            case "web_app_setup_main_button":
                guard let payload, payload["is_visible"] as? Bool != nil else { return }
                model.mainButton = Self.buttonState(payload, current: model.mainButton)
            case "web_app_setup_secondary_button":
                guard let payload, payload["is_visible"] as? Bool != nil else { return }
                let position = MiniAppButton.Position(rawValue: payload["position"] as? String ?? "") ?? .bottom
                model.secondaryButton = Self.buttonState(payload, current: model.secondaryButton,
                                                          position: position)
            case "web_app_setup_back_button":
                guard let payload, let isVisible = payload["is_visible"] as? Bool else { return }
                model.backButtonVisible = isVisible
            case "web_app_setup_closing_behavior":
                guard let payload, let needConfirmation = payload["need_confirmation"] as? Bool else { return }
                model.closingConfirmation = needConfirmation
            case "web_app_trigger_haptic_feedback":
                triggerHaptic(payload)
            case "web_app_open_popup":
                guard model.popup == nil else { return }
                guard !model.nativeInteractionPending else {
                    model.sendEvent("popup_closed", [:])
                    return
                }
                guard let payload, let message = payload["message"] as? String,
                      message.count <= 256 else { return }
                let buttons = (payload["buttons"] as? [[String: Any]] ?? []).compactMap { raw -> MiniAppPopupButton? in
                    guard let id = raw["id"] as? String else { return nil }
                    let text: String
                    switch raw["type"] as? String {
                    case "ok": text = "确定"
                    case "cancel": text = "取消"
                    case "close": text = "关闭"
                    default: text = raw["text"] as? String ?? "确定"
                    }
                    return MiniAppPopupButton(id: id, text: text,
                                              isDestructive: (raw["type"] as? String) == "destructive",
                                              isCancel: ["cancel", "close"].contains(raw["type"] as? String ?? ""))
                }
                guard buttons.count <= 3, Set(buttons.map(\.id)).count == buttons.count else { return }
                model.popup = MiniAppPopup(title: payload["title"] as? String ?? "提示",
                                           message: message, buttons: buttons)
            case "web_app_request_write_access", "web_app_request_phone":
                let responseEvent = eventType == "web_app_request_phone" ? "phone_requested" : "write_access_requested"
                // Repeated requests must not dismiss or answer the original prompt.
                guard model.pendingPermissionEvent != eventType else { return }
                guard !model.nativeInteractionPending else {
                    model.sendEvent(responseEvent, ["status": "cancelled"])
                    return
                }
                model.pendingPermissionEvent = eventType
                let documentID = model.documentID
                let reply: MiniAppWriteAccessReply = { [weak model] name, data in
                    guard let model, model.documentID == documentID else { return }
                    model.pendingPermissionEvent = nil
                    model.sendEvent(name, data)
                }
                if eventType == "web_app_request_phone", let onRequestPhoneAccess {
                    onRequestPhoneAccess(reply, { [weak model] info, completion in
                        guard let model, model.documentID == documentID else { completion(false); return }
                        model.requestPhoneConfirmation(info, completion: completion)
                    })
                } else if eventType == "web_app_request_write_access", let onRequestWriteAccess {
                    onRequestWriteAccess(reply, { [weak model] completion in
                        guard let model, model.documentID == documentID else { completion(false); return }
                        model.requestWriteAccessConfirmation(completion)
                    })
                } else {
                    reply(responseEvent, ["status": "cancelled"])
                }
            case "web_app_device_storage_save_key", "web_app_device_storage_get_key", "web_app_device_storage_clear",
                 "web_app_secure_storage_save_key", "web_app_secure_storage_get_key", "web_app_secure_storage_restore_key",
                 "web_app_secure_storage_clear":
                guard let payload, let callbackID = payload["req_id"] as? String,
                      !callbackID.isEmpty, callbackID.utf8.count <= 128 else { return }
                let failureEvent = eventType.hasPrefix("web_app_secure_") ? "secure_storage_failed" : "device_storage_failed"
                guard let onStorageRequest else {
                    model.sendEvent(failureEvent, ["req_id": callbackID, "error": "UNKNOWN_ERROR"])
                    return
                }
                guard !model.pendingStorageRequests.contains(callbackID) else { return }
                let restores = eventType == "web_app_secure_storage_restore_key"
                if restores {
                    // Do not resolve the original SDK callback on a duplicate request.
                    guard model.pendingStorageRestoreID != callbackID else { return }
                    guard !model.nativeInteractionPending else {
                        model.sendEvent(failureEvent, ["req_id": callbackID, "error": "RESTORE_CANCELLED"])
                        return
                    }
                    model.pendingStorageRestoreID = callbackID
                }
                model.pendingStorageRequests.insert(callbackID)
                let documentID = model.documentID
                onStorageRequest(eventType, payload, { [weak model] name, result in
                    guard let model, model.documentID == documentID else { return }
                    model.pendingStorageRequests.remove(callbackID)
                    if restores, model.pendingStorageRestoreID == callbackID { model.pendingStorageRestoreID = nil }
                    model.sendEvent(name, result)
                }, { [weak model] info, completion in
                    guard let model, model.documentID == documentID,
                          model.pendingStorageRestoreID == callbackID else { completion(nil); return }
                    model.requestStorageConfirmation(info, completion: completion)
                })
            case "web_app_invoke_custom_method":
                guard let payload, let requestID = payload["req_id"] as? String,
                      !requestID.isEmpty, requestID.utf8.count <= 128 else { return }
                guard let method = payload["method"] as? String, !method.isEmpty, method.utf8.count <= 128,
                      let onCustomRequest else {
                    model.sendEvent("custom_method_invoked", ["req_id": requestID, "error": "METHOD_INVALID"])
                    return
                }
                let parameters: String?
                if let raw = payload["params"] as? String {
                    parameters = raw
                } else if let data = try? JSONSerialization.data(withJSONObject: payload["params"] ?? [:], options: [.fragmentsAllowed]) {
                    parameters = String(data: data, encoding: .utf8)
                } else {
                    parameters = nil
                }
                guard let parameters, parameters.utf8.count <= 65_536,
                      let data = parameters.data(using: .utf8),
                      (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil else {
                    model.sendEvent("custom_method_invoked", ["req_id": requestID, "error": "PARAMS_INVALID"])
                    return
                }
                let documentID = model.documentID
                onCustomRequest(requestID, method, parameters) { [weak model] name, result in
                    guard let model, model.documentID == documentID else { return }
                    model.sendEvent(name, result)
                }
            case "web_app_open_scan_qr_popup":
                model.openQRScanner(text: payload?["text"] as? String ?? "")
            case "web_app_close_scan_qr_popup":
                model.closeQRScanner(notify: false)
            case "web_app_open_invoice":
                onWebAppEvent(eventType, eventData)
                let slug = payload?["slug"] as? String ?? ""
                model.sendEvent("invoice_closed", ["slug": slug, "status": "failed"])
            default:
                onWebAppEvent(eventType, eventData)
            }
        }

        private static func buttonColor(_ raw: Any?, fallback: String) -> String {
            guard let color = raw as? String,
                  color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { return fallback }
            return color
        }

        private static func buttonState(_ payload: [String: Any], current: MiniAppButton,
                                        position: MiniAppButton.Position? = nil) -> MiniAppButton {
            let text = payload["text"] as? String ?? current.text
            return MiniAppButton(
                isVisible: (payload["is_visible"] as? Bool ?? false)
                    && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                text: text,
                isActive: payload["is_active"] as? Bool ?? true,
                isProgressVisible: payload["is_progress_visible"] as? Bool ?? false,
                colorHex: buttonColor(payload["color"], fallback: "#07C160"),
                textColorHex: buttonColor(payload["text_color"], fallback: "#FFFFFF"),
                position: position ?? current.position)
        }

        private func triggerHaptic(_ payload: [String: Any]?) {
            switch payload?["type"] as? String {
            case "impact":
                let style: UIImpactFeedbackGenerator.FeedbackStyle
                switch payload?["impact_style"] as? String {
                case "light": style = .light
                case "heavy": style = .heavy
                case "rigid": style = .rigid
                case "soft": style = .soft
                default: style = .medium
                }
                let generator = UIImpactFeedbackGenerator(style: style)
                generator.prepare()
                generator.impactOccurred()
            case "notification":
                let type: UINotificationFeedbackGenerator.FeedbackType
                switch payload?["notification_type"] as? String {
                case "error": type = .error
                case "warning": type = .warning
                default: type = .success
                }
                UINotificationFeedbackGenerator().notificationOccurred(type)
            case "selection_change":
                UISelectionFeedbackGenerator().selectionChanged()
            default:
                break
            }
        }
    }
}
