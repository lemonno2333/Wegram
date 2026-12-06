import UIKit
import WebKit
@preconcurrency import LocalAuthentication
import Security

/// Supplied by TelegramStore only. Neither a bot ID nor an account scope comes from JS.
struct MiniAppBiometryIdentity: Equatable {
    let accountID: Int64
    let botID: Int64
    let sessionID: UUID
    let requestID: UUID
    let botName: String
}
typealias MiniAppBiometryIdentityProvider = () -> MiniAppBiometryIdentity?

struct MiniAppBiometryPrompt {
    let title: String
    let message: String
    let allowTitle: String
    var cancelTitle = "不允许"
    var destructive = false
}

/// Observes real UIKit touches without recognizing or delaying WebKit gestures.
/// A page-supplied isTrusted/gesture boolean cannot authorize opening native settings.
final class MiniAppBiometryTouchObserver: UIGestureRecognizer {
    var onTouch: (() -> Void)?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch?()
        state = .failed
    }
}

@MainActor
final class MiniAppBiometry {
    // ponytail: one visible Mini App host; use per-window ownership if multiwindow is added.
    private static weak var current: MiniAppBiometry?
    private weak var model: BrowserModel?
    private let identityProvider: MiniAppBiometryIdentityProvider
    private var observers: [NSObjectProtocol] = []
    private var operation: MiniAppStorageOperation?
    private var context: LAContext?
    private var identity: MiniAppBiometryIdentity?
    private var documentID: UUID?
    private var scope: MiniAppBiometryVault.Scope?
    private var activeEvent: String?
    private var pending: [(String, [String: Any])] = []
    private var answer: ((Bool) -> Void)?
    private var activationWork: (() -> Void)?
    private var interruptedEvents: [String] = []
    private var interruptedIdentity: MiniAppBiometryIdentity?
    private var interruptedDocument: UUID?
    private var lastTouch: TimeInterval?
    private var initialized = false

    init(model: BrowserModel, identity: @escaping MiniAppBiometryIdentityProvider) {
        self.model = model
        self.identityProvider = identity
        Self.current = self
        // Face ID itself may make the app inactive. Only actual backgrounding cancels it.
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.cancel(resumeFailures: true) }
            })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.resume() }
            })
    }

    deinit {
        operation?.cancel()
        context?.invalidate()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    static func cancel(requestID: UUID) {
        guard current?.identityProvider()?.requestID == requestID || current?.identity?.requestID == requestID else { return }
        current?.cancel()
    }

    func recordTouch() {
        guard UIApplication.shared.applicationState == .active, model?.motionAvailable == true else { return }
        lastTouch = ProcessInfo.processInfo.systemUptime
    }

    func handle(_ event: String, payload: [String: Any] = [:]) {
        if event == "web_app_biometry_open_settings" {
            guard let lastTouch, ProcessInfo.processInfo.systemUptime - lastTouch <= 10 else { return }
            self.lastTouch = nil // Consume even when another native dialog is busy.
            openSettings()
            return
        }
        guard model?.browserVisible == true else { return }
        // The SDK has no request IDs and permits one pending callback per method.
        // In particular, get_info must not settle requestAccess before its dialog is answered.
        guard activeEvent != event, !pending.contains(where: { $0.0 == event }), pending.count < 4 else { return }
        pending.append((event, payload))
        resume()
    }

    func openSettings() {
        guard model?.browserVisible == true, model?.nativeInteractionPending == false,
              model?.popup == nil, operation == nil, !pending.contains(where: { $0.0 == "native_settings" }) else { return }
        pending.append(("native_settings", [:]))
        resume()
    }

    func answerPrompt(_ allowed: Bool) {
        let decision = answer
        answer = nil
        model?.biometryPrompt = nil
        decision?(allowed)
    }

    func cancel(resumeFailures: Bool = false) {
        if resumeFailures, interruptedIdentity == nil {
            interruptedEvents = ([activeEvent].compactMap { $0 } + pending.map { $0.0 })
                .filter { $0 != "native_settings" }
            interruptedIdentity = identity ?? identityProvider()
            interruptedDocument = documentID ?? model?.documentID
        } else if !resumeFailures {
            interruptedEvents.removeAll()
            interruptedIdentity = nil
            interruptedDocument = nil
            initialized = false
        }
        operation?.cancel()
        context?.invalidate()
        operation = nil
        context = nil
        answer = nil
        activationWork = nil
        activeEvent = nil
        pending.removeAll()
        scope = nil
        identity = nil
        documentID = nil
        lastTouch = nil
        model?.biometryPrompt = nil
        model?.biometryBusy = false
    }

    func resume() {
        guard UIApplication.shared.applicationState == .active, let model, model.browserVisible else { return }
        if interruptedIdentity != nil {
            let events = interruptedEvents
            let valid = interruptedIdentity == identityProvider() && interruptedDocument == model.documentID
            interruptedEvents.removeAll()
            interruptedIdentity = nil
            interruptedDocument = nil
            if valid {
                for event in Set(events) where event == "web_app_biometry_request_auth" || event == "web_app_biometry_update_token" {
                    sendFailure(event)
                }
                if !events.isEmpty, !pending.contains(where: { $0.0 == "web_app_biometry_get_info" }) {
                    // A token write can commit just before background cancellation. Refresh
                    // actual state rather than guessing whether that mutation was rolled back.
                    pending.append(("web_app_biometry_get_info", [:]))
                }
            }
        }
        if let work = activationWork {
            activationWork = nil
            work()
            return
        }
        guard operation == nil, !pending.isEmpty, model.biometryPresentationAvailable else { return }
        guard pending.first?.0 == "native_settings" || model.bridgeDocumentToken != nil else { return }
        let (event, payload) = pending.removeFirst()
        guard let identity = identityProvider() else {
            sendFailure(event)
            scheduleResume()
            return
        }
        self.identity = identity
        documentID = model.documentID
        activeEvent = event
        let operation = MiniAppStorageOperation()
        self.operation = operation
        model.biometryBusy = true
        let context = LAContext()
        context.localizedFallbackTitle = ""
        context.localizedCancelTitle = "取消"
        context.touchIDAuthenticationAllowableReuseDuration = 0
        self.context = context
        let available = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        MiniAppStorage.shared.resolveSession(accountID: identity.accountID, operation: operation) { [weak self] session in
            guard let self, self.isCurrent(operation), let session else { return }
            self.scope = .init(accountID: identity.accountID, botID: identity.botID, session: session)
            self.perform(.info, operation: operation) { [weak self] result in
                guard let self else { return }
                guard case let .success(.state(state)) = result else { self.fail(); return }
                self.process(event, payload: payload, state: state, available: available,
                             context: context, operation: operation)
            }
        }
    }

    private func process(_ event: String, payload: [String: Any], state: MiniAppBiometryVault.State,
                         available: Bool, context: LAContext, operation: MiniAppStorageOperation) {
        guard let identity else { fail(); return }
        let reason: String?
        if let raw = payload["reason"] {
            guard let text = raw as? String, (1...128).contains(text.utf16.count) else { fail(); return }
            reason = text
        } else { reason = nil }
        let type: String = context.biometryType == .faceID ? "face" : context.biometryType == .touchID ? "finger" : "unknown"
        let label = type == "face" ? "面容 ID" : type == "finger" ? "触控 ID" : "生物识别"
        let info = infoPayload(state, available: available, type: type)
        if event == "web_app_biometry_get_info" {
            if let index = pending.firstIndex(where: { $0.0 == "web_app_biometry_request_access" }) {
                // A concurrent info request must not resolve an unanswered SDK access callback.
                let (accessEvent, accessPayload) = pending.remove(at: index)
                activeEvent = accessEvent
                process(accessEvent, payload: accessPayload, state: state, available: available,
                        context: context, operation: operation)
            } else { finishInfo(info) }
            return
        }
        if event == "native_settings" {
            if !available && !state.granted {
                finishInfo(info)
                showError("此设备暂时无法使用生物识别。请在 iOS 设置中检查面容 ID／触控 ID、设备密码及 Wegram 的使用权限。")
                return
            }
            present(.init(title: "生物识别权限",
                message: "「\(identity.botName)」\n\n" + (state.granted
                    ? "已允许使用\(label)。关闭权限将同时删除此小程序在当前登录会话保存的生物识别凭据，不影响其他小程序。"
                    : "允许使用\(label)验证身份。小程序只能获得验证结果和它自己保存的凭据，不会获得你的面容或指纹数据。"),
                allowTitle: state.granted ? "关闭并删除凭据" : "允许", cancelTitle: "取消", destructive: state.granted)) { [weak self] allowed in
                guard let self else { return }
                guard allowed else { self.finishInfo(info); return }
                self.perform(state.granted ? .revoke : .grant, operation: operation) { [weak self] result in
                    guard let self else { return }
                    guard case let .success(.state(updated)) = result else { self.fail(nativeError: true); return }
                    self.finishInfo(self.infoPayload(updated, available: available, type: type))
                }
            }
            return
        }
        if event == "web_app_biometry_request_access" {
            guard available, !state.requested else { finishInfo(info); return }
            // Commit requested before presenting: cancel/background must not enable repeated prompts.
            perform(.markRequested, operation: operation) { [weak self] result in
                guard let self else { return }
                guard case let .success(.state(requested)) = result else { self.fail(nativeError: true); return }
                let message = "「\(identity.botName)」请求使用\(label)验证身份。小程序不会获得你的面容或指纹数据。"
                    + (reason.map { "\n\n小程序提供的说明：\n\($0)" } ?? "")
                self.present(.init(title: "允许使用\(label)？", message: message, allowTitle: "允许")) { [weak self] allowed in
                    guard let self else { return }
                    guard allowed else { self.finishInfo(self.infoPayload(requested, available: available, type: type)); return }
                    self.perform(.grant, operation: operation) { [weak self] result in
                        guard let self else { return }
                        guard case let .success(.state(updated)) = result else { self.fail(nativeError: true); return }
                        self.finishInfo(self.infoPayload(updated, available: available, type: type))
                    }
                }
            }
            return
        }
        guard event == "web_app_biometry_request_auth" || event == "web_app_biometry_update_token" else { fail(); return }
        if !initialized { sendInfo(info) }
        guard available, state.granted else { fail(); return }
        let token: String?
        if event == "web_app_biometry_update_token" {
            guard let value = payload["token"] as? String, value.utf16.count <= 1024 else { fail(); return }
            token = value
        } else {
            guard !state.invalidatedToken else { fail(); return }
            token = nil
        }
        let explanation = "为「\(identity.botName)」" + (token == nil ? "验证身份" : token == "" ? "删除生物识别凭据" : "保存生物识别凭据")
            + (reason.map { "。小程序说明：\($0)" } ?? "")
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: explanation) { [weak self] success, _ in
            Task { @MainActor in
                guard let self, self.isCurrent(operation) else { return }
                self.whenActive(operation) { [weak self] in
                    guard let self else { return }
                    guard success else { self.fail(); return }
                    let command: MiniAppBiometryVault.Command = token.map {
                        .update($0, context: context)
                    } ?? .authenticate(context: context)
                    self.perform(command, operation: operation) { [weak self] result in
                        guard let self else { return }
                        switch result {
                        case let .success(.token(value)):
                            self.model?.sendEvent("biometry_auth_requested", ["status": "authorized", "token": value])
                        case let .success(.updated(removed)):
                            self.model?.sendEvent("biometry_token_updated", ["status": removed ? "removed" : "updated"])
                        default: self.sendFailure(event)
                        }
                        self.finish()
                    }
                }
            }
        }
    }

    private func infoPayload(_ state: MiniAppBiometryVault.State, available: Bool, type: String) -> [String: Any] {
        var info: [String: Any] = ["available": available, "access_requested": state.requested,
            "access_granted": state.granted, "token_saved": state.tokenID != nil, "device_id": state.deviceID]
        if available { info["type"] = type }
        return info
    }

    private func isCurrent(_ operation: MiniAppStorageOperation) -> Bool {
        self.operation === operation && !operation.isCancelled && model?.browserVisible == true
            && model?.documentID == documentID && identity != nil && identity == identityProvider()
    }

    private func perform(_ command: MiniAppBiometryVault.Command, operation: MiniAppStorageOperation,
                         completion: @escaping (Result<MiniAppBiometryVault.Output, MiniAppBiometryVault.Failure>) -> Void) {
        guard isCurrent(operation), let scope else { return }
        MiniAppBiometryVault.shared.execute(command, scope: scope, operation: operation) { [weak self] result in
            self?.whenActive(operation) { completion(result) }
        }
    }

    private func whenActive(_ operation: MiniAppStorageOperation, work: @escaping () -> Void) {
        guard isCurrent(operation) else { return }
        if UIApplication.shared.applicationState == .active { work() }
        else { activationWork = { [weak self] in if self?.isCurrent(operation) == true { work() } } }
    }

    private func present(_ prompt: MiniAppBiometryPrompt, decision: @escaping (Bool) -> Void) {
        model?.webView?.endEditing(true)
        model?.biometryPrompt = prompt
        answer = decision
    }

    private func sendInfo(_ info: [String: Any]) {
        initialized = true
        model?.sendEvent("biometry_info_received", info)
    }
    private func finishInfo(_ info: [String: Any]) { sendInfo(info); finish() }
    private func sendFailure(_ event: String) {
        switch event {
        case "web_app_biometry_request_auth": model?.sendEvent("biometry_auth_requested", ["status": "failed"])
        case "web_app_biometry_update_token": model?.sendEvent("biometry_token_updated", ["status": "failed"])
        default: sendInfo(["available": false])
        }
    }
    private func fail(nativeError: Bool = false) {
        sendFailure(activeEvent ?? "")
        let settings = activeEvent == "native_settings"
        finish()
        if nativeError || settings { showError("无法读取或更新此小程序的生物识别权限，未确认保存成功。请解锁设备后重试。") }
    }
    private func showError(_ message: String) {
        guard model?.popup == nil else { return }
        model?.popup = MiniAppPopup(title: "生物识别", message: message,
            buttons: [MiniAppPopupButton(id: "close", text: "知道了", isDestructive: false, isCancel: true)], reportsToWebApp: false)
    }
    private func finish() {
        context?.invalidate()
        context = nil
        operation = nil
        identity = nil
        documentID = nil
        scope = nil
        activeEvent = nil
        answer = nil
        model?.biometryPrompt = nil
        model?.biometryBusy = false
        scheduleResume()
    }
    private func scheduleResume() { DispatchQueue.main.async { [weak self] in self?.resume() } }
}

/// Metadata and tokens are local Keychain items; no secrets or permission decisions in
/// UserDefaults. Versioned tokens make replacing a credential failure-safe.
final class MiniAppBiometryVault {
    static let shared = MiniAppBiometryVault()
    private let queue = DispatchQueue(label: "Wegram.MiniAppBiometry", qos: .userInitiated)
    private let prefix = (Bundle.main.bundleIdentifier ?? "Wegram") + ".mini-app-biometry.v1."

    struct Scope {
        let accountID: Int64
        let botID: Int64
        let session: String
        var key: String { "\(session):\(botID)" }
    }
    struct State: Codable {
        var deviceID = UUID().uuidString
        var requested = false
        var granted = false
        var tokenID: String?
        // Transient: a lost credential is not a successful empty-token authentication.
        var invalidatedToken = false
        enum CodingKeys: String, CodingKey { case deviceID, requested, granted, tokenID }
    }
    enum Command {
        case info, markRequested, grant, revoke
        case authenticate(context: LAContext)
        case update(String, context: LAContext)
    }
    enum Output { case state(State), token(String), updated(removed: Bool) }
    enum Failure: Error { case unavailable, cancelled }

    func execute(_ command: Command, scope: Scope, operation: MiniAppStorageOperation,
                 completion: @escaping (Result<Output, Failure>) -> Void) {
        queue.async {
            let result: Result<Output, Failure>
            do {
                try self.check(operation)
                var state = try self.load(scope)
                switch command {
                case .info:
                    if let tokenID = state.tokenID {
                        var query = self.query(scope, account: tokenID)
                        query[kSecReturnAttributes as String] = true
                        query[kSecMatchLimit as String] = kSecMatchLimitOne
                        query[kSecUseAuthenticationContext as String] = Self.nonInteractiveContext()
                        let status = SecItemCopyMatching(query as CFDictionary, nil)
                        if status == errSecItemNotFound {
                            state.tokenID = nil
                            state.invalidatedToken = true
                        } else if status != errSecSuccess && status != errSecInteractionNotAllowed {
                            throw Failure.unavailable
                        }
                    }
                    // This also persists the first random device ID. Merely asking for info
                    // never reads a protected token or destroys one based on a domain hash.
                    try self.save(state, scope: scope, operation: operation)
                    result = .success(.state(state))
                case .markRequested, .grant, .revoke:
                    let old = state.tokenID
                    state.requested = true
                    if case .grant = command { state.granted = true }
                    if case .revoke = command { state.granted = false; state.tokenID = nil }
                    try self.save(state, scope: scope, operation: operation)
                    if case .revoke = command, let old { self.deleteToken(old, scope: scope) }
                    result = .success(.state(state))
                case let .authenticate(context):
                    guard state.granted else { throw Failure.unavailable }
                    if let tokenID = state.tokenID {
                        var query = self.query(scope, account: tokenID)
                        query[kSecReturnData as String] = true
                        query[kSecMatchLimit as String] = kSecMatchLimitOne
                        // Reuse the evaluated context; never show a second prompt.
                        context.interactionNotAllowed = true
                        query[kSecUseAuthenticationContext as String] = context
                        var value: CFTypeRef?
                        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
                              let data = value as? Data, let token = String(data: data, encoding: .utf8) else { throw Failure.unavailable }
                        result = .success(.token(token))
                    } else { result = .success(.token("")) }
                case let .update(token, context):
                    guard state.granted else { throw Failure.unavailable }
                    let old = state.tokenID
                    let new = token.isEmpty ? nil : scope.key + ":" + UUID().uuidString
                    if let new {
                        guard let access = SecAccessControlCreateWithFlags(nil,
                            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil) else { throw Failure.unavailable }
                        var query = self.query(scope, account: new)
                        query[kSecValueData as String] = Data(token.utf8)
                        query[kSecAttrAccessControl as String] = access
                        query[kSecUseAuthenticationContext as String] = context
                        try self.check(operation)
                        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
                    }
                    state.tokenID = new
                    do { try self.save(state, scope: scope, operation: operation) }
                    catch {
                        if let new { self.deleteToken(new, scope: scope) }
                        throw error
                    }
                    if let old { self.deleteToken(old, scope: scope) }
                    result = .success(.updated(removed: new == nil))
                }
            } catch let failure as Failure { result = .failure(failure) }
            catch { result = .failure(.unavailable) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func logOut(accountID: Int64) {
        guard accountID > 0 else { return }
        queue.async {
            // Best effort physical cleanup. The shared login namespace is also retired,
            // so a locked-device deletion failure cannot expose old tokens after re-login.
            SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: self.prefix + String(accountID),
                kSecAttrSynchronizable as String: false] as CFDictionary)
        }
    }

    /// Keychain lookups that must fail with errSecInteractionNotAllowed instead of prompting.
    private static func nonInteractiveContext() -> LAContext {
        let context = LAContext()
        context.interactionNotAllowed = true
        return context
    }
    private func query(_ scope: Scope, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: prefix + String(scope.accountID),
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }
    private func load(_ scope: Scope) throws -> State {
        var query = query(scope, account: scope.key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = Self.nonInteractiveContext()
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return State() }
        guard status == errSecSuccess, let data = value as? Data else { throw Failure.unavailable }
        return try JSONDecoder().decode(State.self, from: data)
    }
    private func save(_ state: State, scope: Scope, operation: MiniAppStorageOperation) throws {
        let data = try JSONEncoder().encode(state)
        let query = query(scope, account: scope.key)
        try check(operation)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            try check(operation)
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
        } else if status != errSecSuccess { throw Failure.unavailable }
    }
    private func check(_ operation: MiniAppStorageOperation) throws {
        if operation.isCancelled { throw Failure.cancelled }
    }
    private func deleteToken(_ tokenID: String, scope: Scope) { SecItemDelete(query(scope, account: tokenID) as CFDictionary) }
}
