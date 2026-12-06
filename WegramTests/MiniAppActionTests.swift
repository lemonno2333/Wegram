import XCTest
@testable import Wegram

@MainActor
final class MiniAppActionTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
            sessionDefaults: UserDefaults(suiteName: "MiniAppActionTests.\(UUID().uuidString)")!)
        store.stage = .ready
        return store
    }
    private func last(_ type: String) throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@type") == type })
    }
    private func count(_ type: String) -> Int { requests.filter { $0.string("@type") == type }.count }
    private func answer(_ request: [String: Any], _ raw: [String: Any], in store: TelegramStore) {
        var raw = raw; raw["@extra"] = request["@extra"]; store.handle(raw)
    }
    private func chat(_ store: TelegramStore, bar: [String: Any], group: Bool = false) {
        store.handle(["@type": "chat", "id": 44, "title": "测试聊天",
            "type": group ? ["@type": "chatTypeBasicGroup", "basic_group_id": 100] : ["@type": "chatTypePrivate", "user_id": 8],
            "positions": [["@type": "chatPosition", "list": ["@type": "chatListMain"], "order": 100]],
            "permissions": ChatPermissions.all.tdPermissions, "action_bar": bar])
    }
    private func webApp(_ id: Int64) -> [String: Any] {
        ["@type": "webAppInfo", "launch_id": id,
         "url": ["@type": "webAppUrl", "url": "https://bot.example/app", "require_same_origin": true]]
    }

    func testBridgeOriginValidatesFrameSchemeHostAndPort() {
        let request = BrowserRequest(url: URL(string: "https://APP.example:443/start")!, requireSameOrigin: true, isMiniApp: true)
        XCTAssertTrue(BrowserWebView.isTrusted(isMainFrame: true, scheme: "https", host: "app.example", port: 0, request: request))
        XCTAssertTrue(BrowserWebView.isTrusted(isMainFrame: true, scheme: "https", host: "APP.example", port: 443, request: request))
        for (frame, scheme, host, port) in [(false, "https", "app.example", 443), (true, "http", "app.example", 80),
                (true, "https", "app.example.evil", 443), (true, "https", "app.example", 8443)] {
            XCTAssertFalse(BrowserWebView.isTrusted(isMainFrame: frame, scheme: scheme, host: host, port: port, request: request))
        }
        let plain = BrowserRequest(url: request.url)
        XCTAssertFalse(BrowserWebView.isTrusted(isMainFrame: true, scheme: "https", host: "app.example", port: 443, request: plain))
        let unrestricted = BrowserRequest(url: request.url, isMiniApp: true)
        XCTAssertTrue(BrowserWebView.isTrusted(isMainFrame: true, scheme: "https", host: "other.example", port: 443, request: unrestricted))
        XCTAssertFalse(BrowserWebView.isTrusted(isMainFrame: false, scheme: "https", host: "other.example", port: 443, request: unrestricted))
    }

    func testBridgeDefaultsButtonsAndPopupWithoutDuplicateCancel() {
        let model = BrowserModel()
        let coordinator = BrowserWebView.Coordinator(model: model,
            request: BrowserRequest(url: URL(string: "https://bot.example")!, isMiniApp: true),
            onOpenExternal: { _ in }, onOpenTelegramLink: { _ in }, onWebAppEvent: { _, _ in })
        coordinator.handleBridgeEvent("web_app_setup_main_button", #"{"is_visible":true,"text":"确定","color":"invalid"}"#)
        XCTAssertTrue(model.mainButton.isVisible)
        XCTAssertEqual(model.mainButton.colorHex, "#07C160")
        XCTAssertEqual(model.mainButton.textColorHex, "#FFFFFF")
        coordinator.handleBridgeEvent("web_app_open_popup", #"{"message":"确定继续？","buttons":[{"id":"no","type":"cancel"},{"id":"yes","type":"ok"}]}"#)
        XCTAssertEqual(model.popup?.buttons.count, 2)
        XCTAssertEqual(model.popup?.buttons.filter(\.isCancel).count, 1)
        coordinator.handleBridgeEvent("web_app_open_popup", #"{"message":"覆盖弹窗","buttons":[]}"#)
        XCTAssertEqual(model.popup?.message, "确定继续？")
    }

    func testBridgeParsesSecondaryButtonPositionAndState() {
        let model = BrowserModel()
        let coordinator = BrowserWebView.Coordinator(model: model,
            request: BrowserRequest(url: URL(string: "https://bot.example")!, isMiniApp: true),
            onOpenExternal: { _ in }, onOpenTelegramLink: { _ in }, onWebAppEvent: { _, _ in })

        for position in ["top", "bottom", "left", "right"] {
            coordinator.handleBridgeEvent("web_app_setup_secondary_button",
                #"{"is_visible":true,"text":"继续","position":"\#(position)"}"#)
            XCTAssertTrue(model.secondaryButton.isVisible)
            XCTAssertEqual(model.secondaryButton.position.rawValue, position)
        }

        coordinator.handleBridgeEvent("web_app_setup_secondary_button",
            #"{"is_visible":true,"text":"继续","position":"center","is_active":false,"is_progress_visible":true}"#)
        XCTAssertEqual(model.secondaryButton.position, .bottom)
        XCTAssertFalse(model.secondaryButton.isActive)
        XCTAssertTrue(model.secondaryButton.isProgressVisible)

        coordinator.handleBridgeEvent("web_app_setup_secondary_button",
            #"{"is_visible":true,"text":"  \n  ","position":"left"}"#)
        XCTAssertFalse(model.secondaryButton.isVisible)
    }

    func testWriteAccessRequestShowsSingleNativeConfirmation() {
        let model = BrowserModel()
        var prompt: MiniAppWriteAccessConfirmation?
        let coordinator = BrowserWebView.Coordinator(model: model,
            request: BrowserRequest(url: URL(string: "https://bot.example")!, isMiniApp: true),
            onOpenExternal: { _ in }, onOpenTelegramLink: { _ in }, onWebAppEvent: { _, _ in },
            onRequestWriteAccess: { _, confirm in prompt = confirm })

        coordinator.handleBridgeEvent("web_app_request_write_access", "")
        prompt? { _ in }
        XCTAssertTrue(model.writeAccessConfirmationPresented)
        model.answerWriteAccessConfirmation(true)
        XCTAssertFalse(model.writeAccessConfirmationPresented)
    }

    func testLatestLaunchWinsAndStaleLaunchIsClosed() throws {
        let store = makeStore()
        store.openWebApp(url: "https://a.example", chatID: 44, botUserID: 8, buttonText: "A")
        let first = try last("openWebApp")
        store.openWebApp(url: "https://b.example", chatID: 44, botUserID: 9, buttonText: "B")
        let second = try last("openWebApp")
        XCTAssertNotEqual(first.string("@extra"), second.string("@extra"))
        answer(second, webApp(22), in: store)
        XCTAssertEqual(store.browserRequest?.botUserID, 9)
        answer(first, webApp(11), in: store)
        XCTAssertEqual(store.browserRequest?.launchID, 22)
        XCTAssertEqual(try last("closeWebApp").int64("web_app_launch_id"), 11)
        let theme = second.object("parameters").object("theme")
        XCTAssertEqual(theme.int("button_color"), 0x07C160)
        store.browserRequest = nil
        XCTAssertEqual(try last("closeWebApp").int64("web_app_launch_id"), 22)
        let closes = count("closeWebApp"); store.browserRequest = nil
        XCTAssertEqual(count("closeWebApp"), closes)
    }

    func testNormalBrowserSupersedesPendingLaunchAndOldEventsAreIgnored() throws {
        let store = makeStore()
        store.openWebApp(url: "https://app.example", chatID: 44, botUserID: 8, buttonText: "A")
        let pending = try last("openWebApp")
        let browser = BrowserRequest(url: URL(string: "https://news.example")!)
        store.browserRequest = browser
        answer(pending, webApp(11), in: store)
        XCTAssertEqual(store.browserRequest?.id, browser.id)
        XCTAssertEqual(try last("closeWebApp").int64("web_app_launch_id"), 11)
        store.handleWebAppEvent("web_app_close", "", requestID: UUID())
        XCTAssertEqual(store.browserRequest?.id, browser.id)
    }

    func testOlderBotLookupCannotSupersedeNewerMiniAppIntent() throws {
        let store = makeStore()
        store.handle(["@type": "internalLinkTypeWebApp", "@extra": "deep-link-type", "bot_username": "firstbot", "web_app_short_name": "first"])
        let firstLookup = try last("searchPublicChat")
        store.openWebApp(url: "https://new.example", chatID: 44, botUserID: 9, buttonText: "新会话")
        answer(try last("openWebApp"), webApp(22), in: store)
        answer(firstLookup, ["@type": "chat", "id": 8, "type": ["@type": "chatTypePrivate", "user_id": 8]], in: store)
        answer(try last("getUser"), ["@type": "user", "id": 8, "first_name": "Bot", "type": ["@type": "userTypeBot"]], in: store)
        XCTAssertEqual(count("getWebAppLinkUrl"), 0)
        XCTAssertEqual(store.browserRequest?.launchID, 22)
    }

    func testDataSendRequiresKeyboardSessionBoundsAndSuccessfulResponse() throws {
        let store = makeStore(); chat(store, bar: [:])
        store.openWebAppFromKeyboard(url: "https://bot.example", chatID: 44, buttonText: "选择")
        answer(try last("getWebAppUrl"), ["@type": "webAppUrl", "url": "https://bot.example/app"], in: store)
        let session = try XCTUnwrap(store.browserRequest)
        let oversize = String(data: try JSONSerialization.data(withJSONObject: ["data": String(repeating: "字", count: 1400)]), encoding: .utf8)!
        store.handleWebAppEvent("web_app_data_send", oversize, requestID: session.id)
        XCTAssertEqual(count("sendWebAppData"), 0)
        store.handleWebAppEvent("web_app_data_send", #"{"data":"payload"}"#, requestID: session.id)
        let first = try last("sendWebAppData")
        XCTAssertEqual(first.int64("bot_user_id"), 8)
        XCTAssertEqual(first.string("button_text"), "选择")
        store.handleWebAppEvent("web_app_data_send", #"{"data":"payload"}"#, requestID: session.id)
        XCTAssertEqual(count("sendWebAppData"), 1)
        answer(first, ["@type": "error", "message": "网络错误"], in: store)
        XCTAssertEqual(store.browserRequest?.id, session.id)
        store.handleWebAppEvent("web_app_data_send", #"{"data":"payload"}"#, requestID: session.id)
        answer(try last("sendWebAppData"), ["@type": "ok"], in: store)
        XCTAssertNil(store.browserRequest)
        store.browserRequest = BrowserRequest(url: session.url, isMiniApp: true, botUserID: 9)
        store.handleWebAppEvent("web_app_data_send", #"{"data":"payload"}"#, requestID: store.browserRequest!.id)
        XCTAssertEqual(count("sendWebAppData"), 2)
    }

    func testMiniAppWriteAccessAnswersExistingPermissionAndDenial() throws {
        let store = makeStore()
        let session = BrowserRequest(url: URL(string: "https://bot.example")!, isMiniApp: true, botUserID: 8)
        store.browserRequest = session
        var replies: [(String, [String: Any])] = []
        var confirmation: ((Bool) -> Void)?
        store.requestWebAppWriteAccess(requestID: session.id,
            reply: { replies.append(($0, $1)) }, confirm: { confirmation = $0 })
        let check = try last("canBotSendMessages")
        XCTAssertEqual(check.int64("bot_user_id"), 8)
        answer(check, ["@type": "ok"], in: store)
        XCTAssertEqual(replies.last?.0, "write_access_requested")
        XCTAssertEqual(replies.last?.1["status"] as? String, "allowed")
        XCTAssertNil(confirmation)

        replies = []
        store.requestWebAppWriteAccess(requestID: session.id,
            reply: { replies.append(($0, $1)) }, confirm: { confirmation = $0 })
        let deniedCheck = try last("canBotSendMessages")
        answer(deniedCheck, ["@type": "error", "code": 404, "message": "BOT cant send messages"], in: store)
        XCTAssertNotNil(confirmation)
        XCTAssertEqual(count("allowBotToSendMessages"), 0)
        confirmation?(false)
        XCTAssertEqual(replies.last?.1["status"] as? String, "cancelled")
        XCTAssertEqual(count("allowBotToSendMessages"), 0)
    }

    func testMiniAppWriteAccessRequiresSuccessfulGrantAndIgnoresStaleSessions() throws {
        let store = makeStore()
        let session = BrowserRequest(url: URL(string: "https://bot.example")!, isMiniApp: true, botUserID: 8)
        store.browserRequest = session
        var replies: [(String, [String: Any])] = []
        var confirmation: ((Bool) -> Void)?
        store.requestWebAppWriteAccess(requestID: session.id,
            reply: { replies.append(($0, $1)) }, confirm: { confirmation = $0 })
        let firstCheck = try last("canBotSendMessages")
        store.requestWebAppWriteAccess(requestID: session.id,
            reply: { replies.append(($0, $1)) }, confirm: { _ in XCTFail("duplicate confirmation") })
        XCTAssertEqual(count("canBotSendMessages"), 1)
        answer(firstCheck, ["@type": "error", "code": 404], in: store)
        let grantDecision = try XCTUnwrap(confirmation)
        confirmation = nil
        grantDecision(true)
        let failedGrant = try last("allowBotToSendMessages")
        answer(failedGrant, ["@type": "error", "code": 500, "message": "network error"], in: store)
        XCTAssertEqual(replies.last?.1["status"] as? String, "cancelled")

        store.requestWebAppWriteAccess(requestID: session.id,
            reply: { replies.append(($0, $1)) }, confirm: { confirmation = $0 })
        let staleCheck = try last("canBotSendMessages")
        store.browserRequest = BrowserRequest(url: URL(string: "https://other.example")!, isMiniApp: true, botUserID: 9)
        let replyCount = replies.count
        answer(staleCheck, ["@type": "error", "code": 404], in: store)
        XCTAssertEqual(replies.count, replyCount)
        XCTAssertNil(confirmation)
    }

    func testChatPromptParsesContextAndLiveRemoval() throws {
        let store = makeStore()
        chat(store, bar: ["@type": "chatActionBarReportAddBlock", "can_unarchive": true,
            "account_info": ["registration_month": 10, "registration_year": 2024, "phone_number_country_code": "TW"]])
        let bar = try XCTUnwrap(store.chat(by: 44)?.actionBar)
        XCTAssertTrue(bar.canReport); XCTAssertTrue(bar.canAddContact); XCTAssertTrue(bar.canUnarchive)
        XCTAssertEqual(bar.phoneCountryCode, "TW")
        XCTAssertEqual(bar.registrationYear, 2024)
        store.handle(["@type": "updateChatActionBar", "chat_id": 44,
            "action_bar": ["@type": "chatActionBarJoinRequest", "title": "开发群", "is_channel": false, "request_date": 1234]])
        XCTAssertEqual(store.chat(by: 44)?.actionBar.joinTitle, "开发群")
        store.handle(["@type": "updateChatActionBar", "chat_id": 44, "action_bar": NSNull()])
        XCTAssertFalse(store.chat(by: 44)?.actionBar.isKnown ?? true)
    }

    func testPromptFailureRetainsActionsAndOldSuccessDoesNotEraseNewPrompt() throws {
        let store = makeStore(); chat(store, bar: ["@type": "chatActionBarSharePhoneNumber"])
        var failure: String?
        store.performChatPrompt(.sharePhone, chatID: 44) { failure = $0 }
        XCTAssertEqual(try last("sharePhoneNumber").int64("user_id"), 8)
        answer(try last("sharePhoneNumber"), ["@type": "error", "message": "不能共享"], in: store)
        XCTAssertEqual(failure, "不能共享")
        XCTAssertEqual(store.chat(by: 44)?.actionBarType, "chatActionBarSharePhoneNumber")
        store.performChatPrompt(.dismiss, chatID: 44) { failure = $0 }
        let dismissal = try last("removeChatActionBar")
        store.handle(["@type": "updateChatActionBar", "chat_id": 44, "action_bar": ["@type": "chatActionBarAddContact"]])
        answer(dismissal, ["@type": "ok"], in: store)
        XCTAssertNil(failure)
        XCTAssertEqual(store.chat(by: 44)?.actionBarType, "chatActionBarAddContact")
        let before = count("sharePhoneNumber")
        store.performChatPrompt(.sharePhone, chatID: 44) { failure = $0 }
        XCTAssertNotNil(failure); XCTAssertEqual(count("sharePhoneNumber"), before)
        store.performChatPrompt(.addContact, chatID: 44) { failure = $0 }
        XCTAssertFalse(try last("addContact").bool("share_phone_number"))
    }

    func testUnarchiveRestoresNotificationDefaultsAndRetainsReportAction() throws {
        let store = makeStore(); chat(store, bar: ["@type": "chatActionBarReportSpam", "can_unarchive": true])
        var failure: String?
        store.performChatPrompt(.unarchive, chatID: 44) { failure = $0 }
        answer(try last("addChatToList"), ["@type": "ok"], in: store)
        let reset = try last("setChatNotificationSettings")
        XCTAssertTrue(reset.object("notification_settings").bool("use_default_mute_for"))
        XCTAssertTrue(reset.object("notification_settings").bool("use_default_sound"))
        answer(reset, ["@type": "error", "message": "通知设置失败"], in: store)
        XCTAssertNotNil(failure); XCTAssertEqual(store.chat(by: 44)?.actionBar.canUnarchive, true)
        store.performChatPrompt(.unarchive, chatID: 44) { failure = $0 }
        answer(try last("addChatToList"), ["@type": "ok"], in: store)
        answer(try last("setChatNotificationSettings"), ["@type": "ok"], in: store)
        XCTAssertNil(failure)
        XCTAssertEqual(store.chat(by: 44)?.actionBar.canUnarchive, false)
        XCTAssertEqual(store.chat(by: 44)?.actionBar.canReport, true)
    }

    func testInviteRecognizesPartialFailureAndChecksRights() throws {
        let store = makeStore(); chat(store, bar: ["@type": "chatActionBarInviteMembers"], group: true)
        var failure: String?
        store.inviteChatMember(9, chatID: 44) { failure = $0 }
        XCTAssertEqual(try last("addChatMember").int("forward_limit"), 0)
        answer(try last("addChatMember"), ["@type": "failedToAddMembers", "failed_to_add_members": [
            ["@type": "failedToAddMember", "user_id": 9, "premium_would_allow_invite": true]]], in: store)
        XCTAssertTrue(failure?.contains("隐私") == true)
        store.inviteChatMember(9, chatID: 44) { failure = $0 }
        answer(try last("addChatMember"), ["@type": "failedToAddMembers", "failed_to_add_members": []], in: store)
        XCTAssertNil(failure)
        chat(store, bar: [:])
        let before = count("addChatMember")
        store.inviteChatMember(9, chatID: 44) { failure = $0 }
        XCTAssertNotNil(failure); XCTAssertEqual(count("addChatMember"), before)
    }

    func testChatReportStartsWithoutMessagesAndKeepsOpaqueOptionID() throws {
        let store = makeStore(); chat(store, bar: ["@type": "chatActionBarReportSpam"])
        store.reportChat(44, messageIDs: [], optionID: "", text: "") { _ in }
        XCTAssertEqual(try last("reportChat").array("message_ids").count, 0)
        store.reportChat(44, messageIDs: [123], optionID: "AP8=", text: "说明") { _ in }
        XCTAssertEqual(try last("reportChat").string("option_id"), "AP8=")
        XCTAssertEqual(try last("reportChat").string("text"), "说明")
        let before = count("reportChat")
        store.reportChat(44, messageIDs: [-1], optionID: "", text: "") { _ in }
        XCTAssertEqual(count("reportChat"), before)
    }
}
