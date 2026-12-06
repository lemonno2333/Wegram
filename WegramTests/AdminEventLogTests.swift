import XCTest
@testable import Wegram

@MainActor
final class AdminEventLogTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private let chatID: Int64 = -100101
    private func makeStore(admin: Bool = true, channel: Bool = false) -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
            sessionDefaults: UserDefaults(suiteName: "AdminEventLogTests.\(UUID().uuidString)")!)
        store.stage = .ready
        store.handle(["@type": "chat", "id": chatID, "title": "测试群",
                      "type": ["@type": "chatTypeSupergroup", "supergroup_id": 101, "is_channel": channel],
                      "positions": [["@type": "chatPosition", "list": ["@type": "chatListMain"], "order": 100]]])
        setAdmin(admin, in: store)
        return store
    }
    private func setAdmin(_ admin: Bool, in store: TelegramStore) {
        store.handle(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 101,
            "status": ["@type": admin ? "chatMemberStatusAdministrator" : "chatMemberStatusMember",
                       "rights": ["@type": "chatAdministratorRights", "can_manage_chat": true]]]])
    }
    private func last(_ type: String = "getChatEventLog") throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@type") == type })
    }
    private func answer(_ request: [String: Any], _ result: [String: Any], in store: TelegramStore) {
        var result = result; result["@extra"] = request["@extra"]; store.handle(result)
    }
    private func event(_ id: Int64, action: [String: Any] = ["@type": "chatEventTitleChanged", "old_title": "旧名", "new_title": "新名"], chatActor: Bool = false) -> [String: Any] {
        ["@type": "chatEvent", "id": String(id), "date": 1_790_000_000,
         "member_id": chatActor ? ["@type": "messageSenderChat", "chat_id": chatID] : ["@type": "messageSenderUser", "user_id": 8], "action": action]
    }
    private func message(_ id: Int64 = 1024, text: String = "正文") -> [String: Any] {
        ["@type": "message", "id": id, "chat_id": chatID, "date": 1_790_000_000,
         "sender_id": ["@type": "messageSenderUser", "user_id": 8],
         "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": text, "entities": []]]]
    }

    func testOnlySupergroupAndChannelAdministratorsCanRequestEvents() throws {
        let store = makeStore(admin: false)
        store.loadAdminLog(in: chatID)
        XCTAssertFalse(requests.contains { $0.string("@type") == "getChatEventLog" })
        XCTAssertNotNil(store.adminLogPages[chatID]?.error)
        setAdmin(true, in: store); store.loadAdminLog(in: chatID)
        XCTAssertEqual(try last().int64("chat_id"), chatID)
        store.handle(["@type": "chat", "id": 55, "title": "小群", "type": ["@type": "chatTypeBasicGroup", "basic_group_id": 5]])
        XCTAssertFalse(store.canViewAdminLog(in: 55))
        XCTAssertFalse(store.canViewAdminLog(in: 0))
        let channel = makeStore(channel: true)
        XCTAssertTrue(channel.canViewAdminLog(in: chatID))
    }

    func testFiltersUseEveryCurrentTDLibFieldAndActorIDs() throws {
        let store = makeStore()
        var filter = AdminLogFilter(); filter.categories = [.messageEdits, .forums, .subscriptions, .memberTags]; filter.userIDs = [9, 8]
        store.loadAdminLog(in: chatID, query: "  项目  ", filter: filter)
        let request = try last()
        XCTAssertEqual(request.string("query"), "项目")
        XCTAssertEqual(request["user_ids"] as? [Int64], [8, 9])
        XCTAssertEqual(request.int("limit"), 50)
        let flags = request.object("filters")
        XCTAssertEqual(Set(flags.keys), Set(["@type", "message_edits", "message_deletions", "message_pins", "member_joins", "member_leaves", "member_invites", "member_promotions", "member_restrictions", "member_tag_changes", "info_changes", "setting_changes", "invite_link_changes", "video_chat_changes", "forum_changes", "subscription_extensions"]))
        XCTAssertTrue(flags.bool("forum_changes")); XCTAssertTrue(flags.bool("subscription_extensions")); XCTAssertFalse(flags.bool("message_deletions"))
        let count = requests.count
        filter.categories = []; store.loadAdminLog(in: chatID, filter: filter)
        XCTAssertEqual(requests.count, count); XCTAssertNotNil(store.adminLogPages[chatID]?.error)
    }

    func testPaginationKeepsLargeIDsDeduplicatesAndStopsAtNonAdvancingCursor() throws {
        let store = makeStore(), high: Int64 = 9_007_199_254_740_999
        store.loadAdminLog(in: chatID)
        answer(try last(), ["@type": "chatEvents", "events": [event(high), event(high - 1)]], in: store)
        store.loadAdminLog(in: chatID, more: true)
        XCTAssertEqual(try last().int64("from_event_id"), high - 1)
        answer(try last(), ["@type": "chatEvents", "events": [event(high - 1), event(high - 2), event(high - 2)]], in: store)
        XCTAssertEqual(store.adminLogPages[chatID]?.events.map(\.id), [high, high - 1, high - 2])
        store.loadAdminLog(in: chatID, more: true)
        answer(try last(), ["@type": "chatEvents", "events": [event(high - 2)]], in: store)
        XCTAssertFalse(try XCTUnwrap(store.adminLogPages[chatID]).hasMore)
    }

    func testNewSearchRejectsOldSuccessAndError() throws {
        let store = makeStore()
        store.loadAdminLog(in: chatID, query: "旧"); let old = try last()
        store.loadAdminLog(in: chatID, query: "新"); let new = try last()
        answer(old, ["@type": "chatEvents", "events": [event(9)]], in: store)
        XCTAssertTrue(try XCTUnwrap(store.adminLogPages[chatID]).loading)
        XCTAssertTrue(try XCTUnwrap(store.adminLogPages[chatID]).events.isEmpty)
        answer(new, ["@type": "chatEvents", "events": [event(8)]], in: store)
        answer(old, ["@type": "error", "message": "旧请求失败"], in: store)
        XCTAssertEqual(store.adminLogPages[chatID]?.events.map(\.id), [8]); XCTAssertNil(store.adminLogPages[chatID]?.error)
    }

    func testPageFailurePreservesHistoryAndRetryCursor() throws {
        let store = makeStore(); store.loadAdminLog(in: chatID)
        answer(try last(), ["@type": "chatEvents", "events": [event(100)]], in: store)
        store.loadAdminLog(in: chatID, more: true)
        answer(try last(), ["@type": "error", "message": "网络错误"], in: store)
        XCTAssertEqual(store.adminLogPages[chatID]?.events.map(\.id), [100])
        XCTAssertNotNil(store.adminLogPages[chatID]?.error)
        store.loadAdminLog(in: chatID, more: true)
        XCTAssertEqual(try last().int64("from_event_id"), 100)
        answer(try last(), ["@type": "chatEvents", "events": []], in: store)
        XCTAssertFalse(try XCTUnwrap(store.adminLogPages[chatID]).hasMore)
        XCTAssertNil(store.adminLogPages[chatID]?.error)
    }

    func testPermissionLossAndLogoutDiscardPendingResults() throws {
        let store = makeStore(); store.loadAdminLog(in: chatID); let pending = try last()
        setAdmin(false, in: store)
        answer(pending, ["@type": "chatEvents", "events": [event(100)]], in: store)
        XCTAssertTrue(try XCTUnwrap(store.adminLogPages[chatID]).events.isEmpty)
        setAdmin(true, in: store); store.loadAdminLog(in: chatID); let logoutPending = try last()
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        answer(logoutPending, ["@type": "chatEvents", "events": [event(99)]], in: store)
        XCTAssertTrue(store.adminLogPages.isEmpty)
    }

    func testChatActorsAndMemberPermissionAndSubscriptionSnapshots() throws {
        let store = makeStore()
        let chatEvent = try XCTUnwrap(AdminLogEvent(event(9, chatActor: true)))
        XCTAssertEqual(chatEvent.actor, .chat(chatID)); XCTAssertEqual(store.adminLogActorName(chatEvent.actor), "测试群")
        let restricted = try XCTUnwrap(AdminLogEvent(event(8, action: ["@type": "chatEventMemberRestricted",
            "member_id": ["@type": "messageSenderChat", "chat_id": chatID],
            "old_status": ["@type": "chatMemberStatusMember"],
            "new_status": ["@type": "chatMemberStatusRestricted", "is_member": true, "restricted_until_date": 1_800_000_000,
                           "permissions": ["can_send_basic_messages": false, "can_send_photos": true]]])))
        let details = restricted.details(name: store.adminLogActorName)
        XCTAssertEqual(details.first?.value, "测试群")
        XCTAssertTrue(details.last?.value.contains("发送消息：不允许") == true)
        XCTAssertTrue(details.last?.value.contains("发送图片：允许") == true)
        let subscription = try XCTUnwrap(AdminLogEvent(event(7, action: ["@type": "chatEventMemberSubscriptionExtended", "user_id": 8,
            "old_status": ["@type": "chatMemberStatusMember", "member_until_date": 1_790_000_000],
            "new_status": ["@type": "chatMemberStatusMember", "member_until_date": 1_800_000_000]])))
        let changed = subscription.details(name: store.adminLogActorName)
        XCTAssertNotEqual(changed[1].value, changed[2].value)
    }

    func testMessageEditAndDeletionPreserveSnapshotAndDeletionCannotNavigate() throws {
        let store = makeStore()
        let edit = try XCTUnwrap(AdminLogEvent(event(2, action: ["@type": "chatEventMessageEdited", "old_message": message(text: "原文"), "new_message": message(text: "修改后的正文")])))
        let details = edit.details(name: store.adminLogActorName)
        XCTAssertTrue(details[0].value.contains("原文")); XCTAssertTrue(details[1].value.contains("修改后的正文"))
        let deleted = try XCTUnwrap(AdminLogEvent(event(1, action: ["@type": "chatEventMessageDeleted", "message": message(text: "已删除内容")])))
        XCTAssertNil(deleted.messageReference)
        var error: String?
        store.openAdminLogMessage(deleted, in: chatID) { error = $0 }
        XCTAssertNotNil(error); XCTAssertFalse(requests.contains { $0.string("@type") == "getMessage" })
        XCTAssertTrue(deleted.details(name: store.adminLogActorName)[0].value.contains("已删除内容"))
    }

    func testNavigationRequiresExistingMessageAndCurrentRights() throws {
        let store = makeStore()
        let edit = try XCTUnwrap(AdminLogEvent(event(2, action: ["@type": "chatEventMessageEdited", "new_message": message()])))
        var error: String?
        store.openAdminLogMessage(edit, in: chatID) { error = $0 }
        answer(try last("getMessage"), ["@type": "error", "code": 404], in: store)
        XCTAssertNotNil(error); XCTAssertNil(store.requestedChatID)
        store.openAdminLogMessage(edit, in: chatID) { error = $0 }
        answer(try last("getMessage"), message(), in: store)
        XCTAssertNil(error); XCTAssertEqual(store.requestedMessageJump[chatID], 1024)
        store.requestedChatID = nil
        store.openAdminLogMessage(edit, in: chatID) { error = $0 }; setAdmin(false, in: store)
        answer(try last("getMessage"), message(), in: store)
        XCTAssertNotNil(error); XCTAssertNil(store.requestedChatID)
    }

    func testPermissionLossClearsAlreadyLoadedHistoryAndInvalidatesPendingPage() throws {
        let store = makeStore(); store.loadAdminLog(in: chatID)
        answer(try last(), ["@type": "chatEvents", "events": [event(100)]], in: store)
        store.loadAdminLog(in: chatID, more: true); let page = try last()
        setAdmin(false, in: store)
        XCTAssertTrue(try XCTUnwrap(store.adminLogPages[chatID]).events.isEmpty)
        setAdmin(true, in: store)
        answer(page, ["@type": "chatEvents", "events": [event(99)]], in: store)
        XCTAssertTrue(try XCTUnwrap(store.adminLogPages[chatID]).events.isEmpty)
    }

    func testForumInviteTranslationVolumeAndUnknownEventsHaveUsefulDetails() throws {
        let store = makeStore()
        let samples: [[String: Any]] = [
            ["@type": "chatEventForumTopicEdited", "old_topic_info": ["name": "旧话题", "forum_topic_id": 7], "new_topic_info": ["name": "新话题", "forum_topic_id": 7, "is_closed": true]],
            ["@type": "chatEventInviteLinkEdited", "old_invite_link": ["invite_link": "https://t.me/+old"], "new_invite_link": ["invite_link": "https://t.me/+new", "creates_join_request": true]],
            ["@type": "chatEventAutomaticTranslationToggled", "has_automatic_translation": true],
            ["@type": "chatEventVideoChatParticipantVolumeLevelChanged", "participant_id": ["@type": "messageSenderUser", "user_id": 8], "volume_level": 12550]
        ]
        let values = try samples.map { try XCTUnwrap(AdminLogEvent(event(1, action: $0))).details(name: store.adminLogActorName).map(\.value).joined(separator: "\n") }
        XCTAssertTrue(values[0].contains("旧话题")); XCTAssertTrue(values[0].contains("新话题")); XCTAssertTrue(values[0].contains("已关闭"))
        XCTAssertTrue(values[1].contains("需要批准：是")); XCTAssertTrue(values[1].contains("https://t.me/+old"))
        XCTAssertEqual(values[2], "已开启"); XCTAssertTrue(values[3].contains("125.50%"))
        let unknown = try XCTUnwrap(AdminLogEvent(event(1, action: ["@type": "chatEventFutureAction"])))
        XCTAssertTrue(unknown.details(name: store.adminLogActorName).last?.value.contains("官方客户端") == true)
        XCTAssertNil(unknown.messageReference)
    }
}
