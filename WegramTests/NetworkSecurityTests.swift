import Security
import XCTest
@testable import Wegram

@MainActor
final class NetworkSecurityTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
            sessionDefaults: UserDefaults(suiteName: "NetworkSecurityTests.\(UUID().uuidString)")!)
        store.stage = .ready
        return store
    }
    private func last(_ type: String) throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@type") == type })
    }
    private func answer(_ request: [String: Any], _ result: [String: Any], in store: TelegramStore) {
        var raw = result; raw["@extra"] = request["@extra"]; store.handle(raw)
    }
    private func proxy(_ id: Int, enabled: Bool = false, server: String = "proxy.example.com") -> [String: Any] {
        ["@type": "addedProxy", "id": id, "is_enabled": enabled, "comment": "test",
         "proxy": ["@type": "proxy", "server": server, "port": 1080,
                   "type": ["@type": "proxyTypeSocks5", "username": "alice", "password": "secret"]]]
    }
    private func session(_ id: Int64, current: Bool = false, unconfirmed: Bool = false) -> [String: Any] {
        ["id": id, "is_current": current, "is_unconfirmed": unconfirmed, "application_name": "Telegram",
         "device_model": "MacBook", "platform": "macOS", "location": "Taipei", "ip_address": "192.0.2.1",
         "log_in_date": 1_700_000_000, "last_active_date": 1_700_000_001]
    }
    private func loadSessions(_ store: TelegramStore) throws {
        store.loadActiveSessions()
        answer(try last("getActiveSessions"), ["@type": "sessions", "sessions": [session(5, current: true), session(9, unconfirmed: true)],
                                               "inactive_session_ttl_days": 90], in: store)
    }

    func testProxyValidationAndNestedSchemaPreserveCredentials() throws {
        let store = makeStore()
        var draft = ProxyDraft(); draft.server = " proxy.example.com "; draft.port = "1080"
        draft.username = "user+name"; draft.password = " secret "
        var result: String?
        store.saveProxy(draft) { result = $0 }
        let request = try last("addProxy")
        XCTAssertNil(request["server"])
        XCTAssertEqual(request.object("proxy").string("@type"), "proxy")
        XCTAssertEqual(request.object("proxy").string("server"), "proxy.example.com")
        XCTAssertEqual(request.object("proxy").object("type").string("password"), " secret ")
        XCTAssertTrue(store.proxyBusy)
        answer(request, ["@type": "error", "message": "PROXY_INVALID"], in: store)
        XCTAssertEqual(result, "PROXY_INVALID")
        XCTAssertFalse(store.proxyBusy)
        XCTAssertTrue(store.proxies.isEmpty)
        for invalid in ["0", "65536", "-1", "12.3", "abc", "１０８０"] {
            draft.port = invalid; XCTAssertNotNil(draft.validationError)
        }
        draft.port = "443"; draft.server = "[2001:db8::1]"
        XCTAssertNil(draft.validationError)
        XCTAssertEqual(draft.tdProxy.string("server"), "2001:db8::1")
        draft.kind = .mtproto; draft.secret = ""
        XCTAssertNotNil(draft.validationError)
    }

    func testProxyRefreshIgnoresOutdatedListsAndPingResponses() throws {
        let store = makeStore()
        store.loadProxies(); let first = try last("getProxies")
        answer(first, ["@type": "addedProxies", "proxies": [proxy(1)]], in: store)
        let oldPing = try last("pingProxy")
        XCTAssertEqual(oldPing.object("proxy").string("@type"), "proxy")
        XCTAssertNil(oldPing["proxy_id"])
        store.loadProxies(); let second = try last("getProxies")
        store.loadProxies(); let third = try last("getProxies")
        answer(third, ["@type": "addedProxies", "proxies": [proxy(2, enabled: true)]], in: store)
        answer(second, ["@type": "addedProxies", "proxies": [proxy(3)]], in: store)
        answer(oldPing, ["@type": "seconds", "seconds": 1.5], in: store)
        XCTAssertEqual(store.proxies.map(\.id), [2]); XCTAssertNil(store.proxyPings[1])
        answer(try last("pingProxy"), ["@type": "seconds", "seconds": 0.125], in: store)
        XCTAssertEqual(store.proxyPings[2], "延迟 125 ms")
        store.setProxyEnabled(nil)
        answer(try last("disableProxy"), ["@type": "error", "message": "FAILED"], in: store)
        XCTAssertTrue(store.proxies[0].isEnabled)
        XCTAssertEqual(store.proxyError, "FAILED")
    }

    func testProxyLinkOpensEditableDraftWithoutConnecting() throws {
        let store = makeStore()
        store.handle(["@type": "internalLinkTypeProxy", "@extra": "deep-link-type", "proxy": proxy(1).object("proxy")])
        XCTAssertEqual(store.proxyLinkDraft?.server, "proxy.example.com")
        XCTAssertFalse(requests.contains { ["addProxy", "enableProxy"].contains($0.string("@type")) })
        store.handle(["@type": "internalLinkTypeProxy", "@extra": "deep-link-type", "proxy": NSNull()])
        XCTAssertNotNil(store.toastMessage)
    }

    func testSessionsRetainServerOrderAndDoNotRemoveOnFailureOrTerminateCurrentDevice() throws {
        let store = makeStore(); try loadSessions(store)
        XCTAssertEqual(store.activeSessions.map(\.id), [5, 9])
        XCTAssertEqual(store.inactiveSessionTTLDays, 90)
        XCTAssertEqual(store.activeSessions[1].ipAddress, "192.0.2.1")
        store.terminateSession(5)
        XCTAssertFalse(requests.contains { $0.string("@type") == "terminateSession" })
        var error: String?
        store.terminateSession(9) { error = $0 }; store.terminateSession(9)
        XCTAssertEqual(requests.filter { $0.string("@type") == "terminateSession" }.count, 1)
        answer(try last("terminateSession"), ["@type": "error", "message": "FRESH_RESET_AUTHORISATION_FORBIDDEN"], in: store)
        XCTAssertTrue(error?.contains("新登录") == true)
        XCTAssertEqual(store.activeSessions.map(\.id), [5, 9])
        XCTAssertTrue(store.sessionOperations.isEmpty)
        store.terminateSession(9)
        answer(try last("terminateSession"), ["@type": "ok"], in: store)
        XCTAssertEqual(store.activeSessions.map(\.id), [5])
    }

    func testUnconfirmedSessionUsesSessionTypeDeviceAndPreservesOnFailedConfirmation() throws {
        let store = makeStore(); try loadSessions(store)
        store.handle(["@type": "updateUnconfirmedSession", "unconfirmed_session_count": 2,
            "session": ["@type": "unconfirmedSession", "type": ["@type": "sessionTypeDevice", "session_id": Int64(9)],
                        "device_model": "MacBook", "location": "Taipei", "date": 1_700_000_000]])
        XCTAssertEqual(store.unconfirmedSession?.id, 9)
        XCTAssertEqual(store.unconfirmedSessionCount, 2)
        var error: String?
        store.confirmDeviceSession(9) { error = $0 }
        answer(try last("confirmSession"), ["@type": "error", "message": "FAILED"], in: store)
        XCTAssertEqual(error, "FAILED"); XCTAssertNotNil(store.unconfirmedSession)
        store.confirmDeviceSession(9) { error = $0 }
        answer(try last("confirmSession"), ["@type": "ok"], in: store)
        XCTAssertNil(error); XCTAssertNil(store.unconfirmedSession)
        XCTAssertFalse(store.activeSessions[1].isUnconfirmed)
        store.handle(["@type": "updateUnconfirmedSession", "session": NSNull(), "unconfirmed_session_count": 0])
        XCTAssertNil(store.unconfirmedSession)
        XCTAssertEqual(store.unconfirmedSessionCount, 0)
        XCTAssertNil(UnconfirmedDeviceSession(raw: ["type": ["@type": "sessionTypeBusiness", "bot_user_id": 33]]))
    }

    func testSessionTTLWaitsForServerSuccessAndValidatesBounds() throws {
        let store = makeStore(); try loadSessions(store)
        store.setSessionTTL(0); store.setSessionTTL(367)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setInactiveSessionTtl" })
        store.setSessionTTL(30)
        XCTAssertEqual(store.inactiveSessionTTLDays, 90)
        answer(try last("setInactiveSessionTtl"), ["@type": "error", "message": "FAILED"], in: store)
        XCTAssertEqual(store.inactiveSessionTTLDays, 90)
        store.setSessionTTL(30)
        answer(try last("setInactiveSessionTtl"), ["@type": "ok"], in: store)
        XCTAssertEqual(store.inactiveSessionTTLDays, 30)
    }

    func testAbsentBusinessBotAndLateSessionResponsesAfterLogout() throws {
        let store = makeStore(); try loadSessions(store)
        XCTAssertFalse(requests.contains { $0.string("@type") == "getBusinessConnectedBot" })
        store.handle(["@type": "user", "id": Int64(9001), "first_name": "Me", "@extra": "me"])
        store.loadConnectedBusinessBot()
        let businessBotRequest = try last("getBusinessConnectedBot")
        answer(businessBotRequest, ["@type": "businessConnectedBotInfo", "bot": NSNull()], in: store)
        XCTAssertNil(store.connectedBusinessBot)
        store.terminateSession(9)
        let termination = try last("terminateSession")
        store.setSessionTTL(30)
        let ttl = try last("setInactiveSessionTtl")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        let count = requests.count
        answer(termination, ["@type": "ok"], in: store)
        answer(ttl, ["@type": "ok"], in: store)
        XCTAssertEqual(requests.count, count)
        XCTAssertTrue(store.activeSessions.isEmpty)
        XCTAssertFalse(store.terminatingOtherSessions)
        XCTAssertTrue(store.sessionOperations.isEmpty)
        XCTAssertEqual(store.inactiveSessionTTLDays, 90)
        XCTAssertFalse(store.businessBotLoading)
        XCTAssertFalse(store.businessBotBusy)
        XCTAssertNil(store.connectedBusinessBot)
    }

    func testConfirmingOlderDeviceDoesNotClearNewerUnconfirmedSession() throws {
        let store = makeStore(); try loadSessions(store)
        store.confirmDeviceSession(9) { _ in }
        let request = try last("confirmSession")
        store.handle(["@type": "updateUnconfirmedSession", "unconfirmed_session_count": 2,
            "session": ["@type": "unconfirmedSession", "type": ["@type": "sessionTypeDevice", "session_id": Int64(10)],
                        "device_model": "iPhone", "date": 1_700_000_000]])
        answer(request, ["@type": "ok"], in: store)
        XCTAssertEqual(store.unconfirmedSession?.id, 10)
        XCTAssertEqual(store.unconfirmedSessionCount, 2)
    }

    func testTranslationUsesMessageIdentityAndReportKeepsOpaqueOptionBytes() throws {
        let store = makeStore()
        let message = MessageItem(id: 1024, chatID: -10055, senderID: 44, text: "Hello", date: Date(), outgoing: false)
        var translation: String?
        store.translateMessage(message, language: "ja") { translation = $0.string("text") }
        let request = try last("translateMessageText")
        XCTAssertEqual(request.int64("chat_id"), -10055)
        XCTAssertEqual(request.int64("message_id"), 1024)
        XCTAssertEqual(request.string("to_language_code"), "ja")
        answer(request, ["@type": "formattedText", "text": "こんにちは", "entities": []], in: store)
        XCTAssertEqual(translation, "こんにちは")
        let opaqueID = "AP8rLz0="
        store.reportMessage(message, optionID: opaqueID, text: "补充说明") { _ in }
        XCTAssertEqual(try last("reportChat").string("option_id"), opaqueID)
        XCTAssertEqual(try last("reportChat")["message_ids"] as? [Int64], [1024])
        XCTAssertEqual(ChatReportStep(raw: ["@type": "reportChatResultTextRequired", "option_id": opaqueID, "is_optional": false], optionID: ""),
                       .text(optionID: opaqueID, optional: false))
        XCTAssertEqual(ChatReportStep(raw: ["@type": "reportChatResultMessagesRequired"], optionID: opaqueID), .messages(optionID: opaqueID))
        XCTAssertNil(ChatReportStep(raw: ["@type": "error", "message": "FAILED"], optionID: opaqueID))
    }
}

final class KeychainAuditTests: XCTestCase {
    func testOnlyNotFoundIsTreatedAsMissing() throws {
        XCTAssertNil(try Keychain.load("fixture", copy: { _, _ in errSecItemNotFound }))
        for status in [errSecInteractionNotAllowed, errSecAuthFailed, errSecNotAvailable] {
            XCTAssertThrowsError(try Keychain.load("fixture", copy: { _, _ in status })) { error in
                XCTAssertEqual((error as NSError).code, Int(status))
            }
        }
    }

    func testWriteNeverInsertsAfterUpdateFailure() {
        var adds = 0
        XCTAssertFalse(Keychain.write(Data([1]), for: "fixture", update: { _, _ in errSecInteractionNotAllowed }, add: { _, _ in adds += 1; return errSecSuccess }))
        XCTAssertEqual(adds, 0)
        XCTAssertTrue(Keychain.write(Data([1]), for: "fixture", update: { _, _ in errSecSuccess }, add: { _, _ in adds += 1; return errSecSuccess }))
        XCTAssertEqual(adds, 0)
        XCTAssertTrue(Keychain.write(Data([1]), for: "fixture", update: { _, _ in errSecItemNotFound }, add: { _, _ in adds += 1; return errSecSuccess }))
        XCTAssertEqual(adds, 1)
    }
}
