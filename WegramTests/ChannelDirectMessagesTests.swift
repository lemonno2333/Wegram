import XCTest
@testable import Wegram

@MainActor
final class ChannelDirectMessagesTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private let channel: Int64 = -100456, inbox: Int64 = -100789
    private let alice: Int64 = 5_000_000_001, bob: Int64 = 5_000_000_002
    private func makeStore(admin: Bool = true, owner: Bool = true) -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
            sessionDefaults: UserDefaults(suiteName: "ChannelDirectMessagesTests.\(UUID().uuidString)")!)
        store.stage = .ready
        store.handle(chat(channel, group: 456, channel: true)); store.handle(chat(inbox, group: 789))
        store.handle(group(456, owner: owner)); store.handle(group(789, admin: admin))
        return store
    }
    private func chat(_ id: Int64, group: Int64, channel: Bool = false) -> [String: Any] {
        ["@type": "chat", "id": id, "title": "频道", "type": ["@type": "chatTypeSupergroup", "supergroup_id": group, "is_channel": channel]]
    }
    private func group(_ id: Int64, admin: Bool = false, owner: Bool = true) -> [String: Any] {
        ["@type": "supergroup", "id": id, "is_channel": id == 456, "has_direct_messages_group": id == 456,
         "is_direct_messages_group": id == 789, "is_administered_direct_messages_group": admin,
         "paid_message_star_count": 5, "status": ["@type": owner ? "chatMemberStatusCreator" : "chatMemberStatusMember"]]
    }
    private func full(stars: Int64 = 5, canCharge: Bool = true) -> [String: Any] {
        ["@type": "supergroupFullInfo", "direct_messages_chat_id": inbox, "outgoing_paid_message_star_count": stars, "can_enable_paid_messages": canCharge]
    }
    private func topic(_ id: Int64, order: Int64 = 100, unread: Int = 0) -> [String: Any] {
        ["@type": "directMessagesChatTopic", "chat_id": inbox, "id": id, "order": order,
         "sender_id": ["@type": "messageSenderUser", "user_id": id], "unread_count": unread, "can_send_unpaid_messages": false]
    }
    private func message(_ id: Int64, topicID: Int64, text: String = "你好", outgoing: Bool = false,
                         failed: Bool = false, canRetry: Bool = true) -> [String: Any] {
        var raw: [String: Any] = ["@type": "message", "id": id, "chat_id": inbox, "date": 1_792_000_000, "is_outgoing": outgoing,
         "sender_id": ["@type": "messageSenderUser", "user_id": alice],
         "topic_id": ["@type": "messageTopicDirectMessages", "direct_messages_chat_topic_id": topicID],
         "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": text, "entities": []]]]
        if failed { raw["sending_state"] = ["@type": "messageSendingStateFailed", "can_retry": canRetry] }
        return raw
    }
    private func last(_ type: String) throws -> [String: Any] { try XCTUnwrap(requests.last { $0.string("@type") == type }) }
    private func answer(_ request: [String: Any], _ raw: [String: Any], in store: TelegramStore) {
        var response = raw; response["@extra"] = request["@extra"]; store.handle(response)
    }
    private func load(_ key: DirectMessageKey, in store: TelegramStore, stars: Int64 = 5,
                      ids: [Int64] = [100], failedIDs: Set<Int64> = []) throws {
        store.loadDirectConversation(key)
        if key.topicID > 0 { answer(try last("getDirectMessagesChatTopic"), topic(key.topicID), in: store) }
        else { answer(try last("getSupergroupFullInfo"), full(stars: stars), in: store) }
        answer(try last(key.topicID > 0 ? "getDirectMessagesChatTopicHistory" : "getChatHistory"),
            ["@type": "messages", "messages": ids.map {
                message($0, topicID: key.topicID, outgoing: failedIDs.contains($0), failed: failedIDs.contains($0))
            }], in: store)
    }
    private func loadSettings(_ store: TelegramStore, charge: Bool = true, max: Int64? = 100) throws {
        store.loadChannelDirectSettings(in: channel)
        answer(try last("getSupergroup"), group(456), in: store)
        answer(try last("getSupergroupFullInfo"), full(canCharge: charge), in: store)
        if let max { answer(try last("getOption"), ["@type": "optionValueInteger", "value": max], in: store) }
    }

    func testAdministratorRightRoundTripsAndOwnerHasIt() {
        let rights = ChatRights.from(status: ["@type": "chatMemberStatusAdministrator", "rights": ["can_manage_direct_messages": true]])
        XCTAssertTrue(rights.canManageDirectMessages); XCTAssertTrue(rights.tdRights.bool("can_manage_direct_messages"))
        XCTAssertTrue(ChatRights.from(status: ["@type": "chatMemberStatusCreator"]).canManageDirectMessages)
        XCTAssertFalse(ChatRights.promotedDefault.canManageDirectMessages)
    }

    func testAdminInboxNeverRequestsSubscriberHistoryOrZeroTopic() throws {
        let store = makeStore()
        store.openChat(inbox); store.loadDirectConversation(DirectMessageKey(chatID: inbox, topicID: 0))
        XCTAssertFalse(requests.contains { $0.string("@type") == "getChatHistory" })
        XCTAssertTrue(store.directConversations.isEmpty)
        try load(DirectMessageKey(chatID: inbox, topicID: alice), in: store)
        XCTAssertEqual(try last("getDirectMessagesChatTopicHistory").int64("topic_id"), alice)
        XCTAssertFalse(requests.contains { $0.string("@type") == "getChatHistory" })
    }

    func testSubscriberUsesOwnHistoryAndFreshOutgoingFee() throws {
        let store = makeStore(admin: false)
        let key = DirectMessageKey(chatID: inbox, topicID: 0)
        try load(key, in: store, stars: 7)
        XCTAssertEqual(store.directItems(key).map(\.id), [100]); XCTAssertEqual(store.directConversations[key]?.starCount, 7)
        XCTAssertFalse(requests.contains { $0.string("@type") == "getDirectMessagesChatTopicHistory" })
        store.loadDirectConversation(DirectMessageKey(chatID: inbox, topicID: alice))
        XCTAssertNil(store.directConversations[DirectMessageKey(chatID: inbox, topicID: alice)])
    }

    func testInboxUpdatesDeduplicateSortAndOnly404EndsPagination() throws {
        let store = makeStore(); store.loadDirectInbox(in: inbox); let request = try last("loadDirectMessagesChatTopics")
        store.loadDirectInbox(in: inbox)
        XCTAssertEqual(requests.filter { $0.string("@type") == "loadDirectMessagesChatTopics" }.count, 1)
        store.handle(["@type": "updateDirectMessagesChatTopic", "topic": topic(alice, order: 200)])
        store.handle(["@type": "updateDirectMessagesChatTopic", "topic": topic(bob, order: 100)])
        store.handle(["@type": "updateDirectMessagesChatTopic", "topic": topic(bob, order: 300, unread: 3)])
        answer(request, ["@type": "ok"], in: store)
        XCTAssertFalse(store.directInboxes[inbox]?.reachedEnd == true)
        XCTAssertEqual(store.directTopics(in: inbox).map(\.id), [bob, alice]); XCTAssertEqual(store.directTopics(in: inbox).first?.unread, 3)
        store.loadDirectInbox(in: inbox)
        answer(try last("loadDirectMessagesChatTopics"), ["@type": "error", "code": 500, "message": "网络中断"], in: store)
        XCTAssertNotNil(store.directInboxes[inbox]?.error); XCTAssertFalse(store.directInboxes[inbox]?.reachedEnd == true)
        store.loadDirectInbox(in: inbox)
        answer(try last("loadDirectMessagesChatTopics"), ["@type": "error", "code": 404], in: store)
        XCTAssertTrue(store.directInboxes[inbox]?.reachedEnd == true)
        XCTAssertTrue(store.errorMessage.isEmpty)
    }

    func testHistoryAndLiveMessagesStayInTheirInt53Topic() throws {
        let store = makeStore(); let a = DirectMessageKey(chatID: inbox, topicID: alice), b = DirectMessageKey(chatID: inbox, topicID: bob)
        try load(a, in: store, ids: [101]); try load(b, in: store, ids: [201])
        store.handle(["@type": "updateNewMessage", "message": message(102, topicID: alice)])
        store.handle(["@type": "updateNewMessage", "message": message(202, topicID: bob)])
        XCTAssertEqual(store.directItems(a).map(\.id), [101, 102]); XCTAssertEqual(store.directItems(b).map(\.id), [201, 202])
        store.loadDirectConversation(a)
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        answer(try last("getDirectMessagesChatTopicHistory"), ["@type": "messages", "messages": [message(203, topicID: bob)]], in: store)
        XCTAssertFalse(store.directItems(a).contains { $0.id == 203 }); XCTAssertFalse(store.directItems(b).contains { $0.id == 203 })
    }

    func testAdminReplyUsesDirectTopicAndFreeOptions() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice); try load(key, in: store)
        var completed = false
        store.sendDirectMessage(try XCTUnwrap(.text("回复内容")), key: key, approvedStars: 0, replyID: 100) { error in XCTAssertNil(error); completed = true }
        XCTAssertFalse(requests.contains { $0.string("@type") == "sendMessage" })
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        let send = try last("sendMessage")
        XCTAssertEqual(send.object("topic_id").string("@type"), "messageTopicDirectMessages")
        XCTAssertEqual(send.object("topic_id").int64("direct_messages_chat_topic_id"), alice)
        XCTAssertEqual(send.object("options").int64("paid_message_star_count"), 0)
        XCTAssertEqual(send.object("reply_to").int64("message_id"), 100)
        answer(send, message(110, topicID: alice, outgoing: true), in: store)
        XCTAssertTrue(completed); XCTAssertEqual(store.directItems(key).map(\.id), [100, 110])
    }

    func testDirectMessageCarriesEffectOnlyWhenProvided() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice); try load(key, in: store)
        store.sendDirectMessage(try XCTUnwrap(.text("带特效")), key: key, approvedStars: 0, effectID: 701) { _ in }
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        let send = try last("sendMessage")
        XCTAssertEqual(send.object("options").int64("effect_id"), 701)
        XCTAssertEqual(send.object("options").int64("paid_message_star_count"), 0)
        answer(send, message(111, topicID: alice, outgoing: true), in: store)

        store.sendDirectMessage(try XCTUnwrap(.text("无特效")), key: key, approvedStars: 0) { _ in }
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        let plain = try last("sendMessage")
        XCTAssertNil(plain.object("options")["effect_id"])
    }

    func testPaidSubscriberMessageRequiresExactFreshConsent() throws {
        let store = makeStore(admin: false); let key = DirectMessageKey(chatID: inbox, topicID: 0); try load(key, in: store)
        var error: String?
        store.sendDirectMessage(try XCTUnwrap(.text("有个问题")), key: key, approvedStars: 5) { error = $0 }
        answer(try last("getSupergroupFullInfo"), full(stars: 6), in: store)
        XCTAssertNotNil(error); XCTAssertFalse(requests.contains { $0.string("@type") == "sendMessage" })
        XCTAssertEqual(store.directConversations[key]?.starCount, 6)
        store.sendDirectMessage(try XCTUnwrap(.text("有个问题")), key: key, approvedStars: 6) { error = $0 }
        answer(try last("getSupergroupFullInfo"), full(stars: 6), in: store)
        let send = try last("sendMessage")
        XCTAssertNil(send["topic_id"]); XCTAssertEqual(send.object("options").int64("paid_message_star_count"), 6)
        answer(send, ["@type": "error", "code": 400, "message": "余额不足"], in: store)
        XCTAssertEqual(error, "发送私信失败：余额不足"); XCTAssertFalse(store.directConversations[key]?.sending == true)
    }

    func testFreeToPaidChangeCannotSendWithoutConsent() throws {
        let store = makeStore(admin: false); let key = DirectMessageKey(chatID: inbox, topicID: 0); try load(key, in: store, stars: 0)
        var error: String?
        store.sendDirectMessage(try XCTUnwrap(.text("你好")), key: key, approvedStars: 0) { error = $0 }
        answer(try last("getSupergroupFullInfo"), full(stars: 8), in: store)
        XCTAssertNotNil(error); XCTAssertFalse(requests.contains { $0.string("@type") == "sendMessage" })
    }

    func testAdminReplyRetryUsesAuthorizedFreeTopicRequest() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice)
        try load(key, in: store, failedIDs: [100])
        var error: String?
        store.retryDirectMessage(100, key: key, approvedStars: 0) { error = $0 }
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        let retry = try last("resendMessages")
        XCTAssertEqual(retry.int64("chat_id"), inbox)
        XCTAssertEqual(retry.array("message_ids") as? [Int64], [100])
        XCTAssertEqual(retry.int64("paid_message_star_count"), 0)
        XCTAssertFalse(retry.string("@extra").isEmpty)
        XCTAssertFalse(requests.contains { $0.string("@type") == "getChatHistory" })
        answer(retry, ["@type": "ok"], in: store)
        XCTAssertNil(error); XCTAssertFalse(store.directConversations[key]?.sending == true)
    }

    func testPaidSubscriberRetryUsesFreshApprovedStars() throws {
        let store = makeStore(admin: false); let key = DirectMessageKey(chatID: inbox, topicID: 0)
        try load(key, in: store, failedIDs: [100])
        var error: String?
        store.retryDirectMessage(100, key: key, approvedStars: 5) { error = $0 }
        answer(try last("getSupergroupFullInfo"), full(stars: 5), in: store)
        let retry = try last("resendMessages")
        XCTAssertEqual(retry.int64("paid_message_star_count"), 5)
        answer(retry, ["@type": "ok"], in: store)
        XCTAssertNil(error); XCTAssertFalse(store.directConversations[key]?.sending == true)
    }

    func testRetryRejectsChangedPaidMessagePrice() throws {
        let store = makeStore(admin: false); let key = DirectMessageKey(chatID: inbox, topicID: 0)
        try load(key, in: store, failedIDs: [100])
        var error: String?
        store.retryDirectMessage(100, key: key, approvedStars: 5) { error = $0 }
        answer(try last("getSupergroupFullInfo"), full(stars: 8), in: store)
        XCTAssertNil(requests.last { $0.string("@type") == "resendMessages" })
        XCTAssertTrue(error?.contains("费用") == true)
        XCTAssertEqual(store.directConversations[key]?.starCount, 8)
        XCTAssertFalse(store.directConversations[key]?.sending == true)
    }

    func testAttachmentsUseSameConsentAndScopedReply() throws {
        let store = makeStore(admin: false); let key = DirectMessageKey(chatID: inbox, topicID: 0); try load(key, in: store)
        let content = DirectMessageContent.file(URL(fileURLWithPath: "/tmp/test.pdf"), kind: .document)
        store.sendDirectMessage(content, key: key, approvedStars: 5, replyID: 100) { _ in }
        answer(try last("getSupergroupFullInfo"), full(), in: store)
        let send = try last("sendMessage")
        XCTAssertEqual(send.object("input_message_content").string("@type"), "inputMessageDocument")
        XCTAssertEqual(send.object("input_message_content").object("document").object("document").string("path"), "/tmp/test.pdf")
        XCTAssertEqual(send.object("options").int64("paid_message_star_count"), 5)
        XCTAssertEqual(send.object("reply_to").int64("message_id"), 100)
    }

    func testStickerUsesPaidSubscriberSendAndAdminTopicRouting() throws {
        let sticker = StickerItem(id: 9001, emoji: "👋")
        let subscriber = makeStore(admin: false)
        let subscriberKey = DirectMessageKey(chatID: inbox, topicID: 0)
        try load(subscriberKey, in: subscriber)
        var subscriberError: String?
        subscriber.sendDirectMessage(.sticker(sticker), key: subscriberKey, approvedStars: 5) { subscriberError = $0 }
        answer(try last("getSupergroupFullInfo"), full(stars: 5), in: subscriber)
        let subscriberSend = try last("sendMessage")
        let subscriberContent = subscriberSend.object("input_message_content")
        XCTAssertEqual(subscriberContent.string("@type"), "inputMessageSticker")
        XCTAssertEqual(subscriberContent.object("sticker").object("sticker").int64("id"), sticker.id)
        XCTAssertEqual(subscriberContent.string("emoji"), sticker.emoji)
        XCTAssertEqual(subscriberSend.object("options").int64("paid_message_star_count"), 5)
        XCTAssertNil(subscriberSend["topic_id"])
        XCTAssertNil(subscriberError)

        let admin = makeStore()
        let adminKey = DirectMessageKey(chatID: inbox, topicID: alice)
        try load(adminKey, in: admin)
        var adminError: String?
        admin.sendDirectMessage(.sticker(sticker), key: adminKey, approvedStars: 0, replyID: 100) { adminError = $0 }
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: admin)
        let adminSend = try last("sendMessage")
        XCTAssertEqual(adminSend.object("topic_id").string("@type"), "messageTopicDirectMessages")
        XCTAssertEqual(adminSend.object("topic_id").int64("direct_messages_chat_topic_id"), alice)
        XCTAssertEqual(adminSend.object("options").int64("paid_message_star_count"), 0)
        XCTAssertEqual(adminSend.object("reply_to").int64("message_id"), 100)
        XCTAssertNil(adminError)
    }

    func testSubscriberVoiceNoteUsesPaidSendAndOggPayload() throws {
        let store = makeStore(admin: false); let key = DirectMessageKey(chatID: inbox, topicID: 0)
        try load(key, in: store, stars: 5)
        let recording = VoiceRecording(data: Data("OggSvoice".utf8), duration: 3.4, waveform: Data([0x0f, 0x21, 0xaa]))
        let content = try DirectMessageContent.voice(recording)
        let filePath = content.payload.object("voice_note").object("voice_note").string("path")
        defer { try? FileManager.default.removeItem(atPath: filePath) }

        var error: String?
        store.sendDirectMessage(content, key: key, approvedStars: 5) { error = $0 }
        answer(try last("getSupergroupFullInfo"), full(stars: 5), in: store)

        let send = try last("sendMessage")
        let input = send.object("input_message_content")
        let note = input.object("voice_note")
        XCTAssertEqual(input.string("@type"), "inputMessageVoiceNote")
        XCTAssertEqual(note.object("voice_note").string("@type"), "inputFileLocal")
        XCTAssertEqual(URL(fileURLWithPath: filePath).pathExtension, "ogg")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: filePath)), recording.data)
        XCTAssertEqual(note.int("duration"), 3)
        XCTAssertEqual(note.string("waveform"), recording.waveform.base64EncodedString())
        XCTAssertEqual(input.object("caption").string("text"), "")
        XCTAssertEqual(send.object("options").int64("paid_message_star_count"), 5)
        XCTAssertNil(send["topic_id"])
        XCTAssertNil(error)
    }

    func testAdminVoiceNoteKeepsDirectMessageTopicAndFreePrice() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice)
        try load(key, in: store)
        let recording = VoiceRecording(data: Data("OggSadmin".utf8), duration: 2.2, waveform: Data([0x13, 0x07]))
        let content = try DirectMessageContent.voice(recording)
        let filePath = content.payload.object("voice_note").object("voice_note").string("path")
        defer { try? FileManager.default.removeItem(atPath: filePath) }

        store.sendDirectMessage(content, key: key, approvedStars: 0) { _ in }
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)

        let send = try last("sendMessage")
        XCTAssertEqual(send.object("topic_id").string("@type"), "messageTopicDirectMessages")
        XCTAssertEqual(send.object("topic_id").int64("direct_messages_chat_topic_id"), alice)
        XCTAssertEqual(send.object("options").int64("paid_message_star_count"), 0)
        XCTAssertEqual(send.object("input_message_content").object("voice_note").int("duration"), 2)
    }

    func testVoiceNotePermissionIsCheckedBeforeRefreshingPrice() throws {
        let store = makeStore(admin: false, owner: false)
        store.handle(group(789, admin: false, owner: false))
        var deniedChat = chat(inbox, group: 789)
        var permissions = ChatPermissions.all
        permissions.canSendVoiceNotes = false
        deniedChat["permissions"] = permissions.tdPermissions
        store.handle(deniedChat)
        let key = DirectMessageKey(chatID: inbox, topicID: 0)
        try load(key, in: store)
        XCTAssertFalse(store.chat(by: inbox)?.canSendVoiceNotes ?? true)

        let content = try DirectMessageContent.voice(VoiceRecording(data: Data("OggS".utf8), duration: 1, waveform: Data()))
        let requestCount = requests.count
        var error: String?
        store.sendDirectMessage(content, key: key, approvedStars: 5) { error = $0 }
        XCTAssertEqual(requests.count, requestCount)
        XCTAssertTrue(error?.contains("不允许发送语音") == true)
    }

    func testDuplicateSendAndForeignReplyAreRejected() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice); try load(key, in: store)
        var rejected = false
        store.sendDirectMessage(try XCTUnwrap(.text("你好")), key: key, approvedStars: 0, replyID: 999) { rejected = $0 != nil }
        XCTAssertTrue(rejected); XCTAssertFalse(store.directConversations[key]?.sending == true)
        store.sendDirectMessage(try XCTUnwrap(.text("你好")), key: key, approvedStars: 0) { _ in }
        let count = requests.count
        store.sendDirectMessage(try XCTUnwrap(.text("重复")), key: key, approvedStars: 0) { rejected = $0 != nil }
        XCTAssertEqual(requests.count, count); XCTAssertTrue(rejected)
    }

    func testGenericSendAndForwardCannotBypassTopicOrPaidConsent() throws {
        let store = makeStore(); store.sendText("错误入口", to: inbox)
        store.forwardMessage(1, from: channel, to: inbox)
        XCTAssertFalse(requests.contains { ["sendMessage", "forwardMessages"].contains($0.string("@type")) })
        XCTAssertTrue(store.errorMessage.contains("频道私信"))
    }

    func testPartialHistoryKeepsPaginationAndUsesExclusiveOldest() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice)
        let first: Int64 = 10 << 20, latest: Int64 = 20 << 20, earlier: Int64 = 5 << 20
        try load(key, in: store, ids: [first, latest])
        XCTAssertFalse(store.directConversations[key]?.reachedEnd == true)
        store.loadDirectConversation(key, older: true)
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        let request = try last("getDirectMessagesChatTopicHistory")
        let cursor = request.int64("from_message_id")
        XCTAssertEqual(cursor, first - 6) // valid TDLib local cursor, strictly before server anchor
        XCTAssertEqual(cursor & 7, 2)
        answer(request, ["@type": "messages", "messages": [message(earlier, topicID: alice)]], in: store)
        XCTAssertEqual(store.directItems(key).map(\.id), [earlier, first, latest]); XCTAssertFalse(store.directConversations[key]?.reachedEnd == true)
        store.loadDirectConversation(key, older: true)
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        answer(try last("getDirectMessagesChatTopicHistory"), ["@type": "messages", "messages": []], in: store)
        XCTAssertTrue(store.directConversations[key]?.reachedEnd == true)
    }

    func testHistoryCursorPreservesLocalMessagesAndNeverReturnsZeroAsOlderCursor() {
        let server: Int64 = 10 << 20
        XCTAssertEqual(TelegramStore.directHistoryCursor(before: server + 2), server + 1)
        XCTAssertEqual(TelegramStore.directHistoryCursor(before: server + 1), server)
        XCTAssertEqual(TelegramStore.directHistoryCursor(before: server), server - 6)
        XCTAssertEqual(TelegramStore.directHistoryCursor(before: 2), 1)
        XCTAssertNil(TelegramStore.directHistoryCursor(before: 1))
        XCTAssertNil(TelegramStore.directHistoryCursor(before: 0))
    }

    func testLiveEditAndDeletionWinOverPendingHistorySnapshot() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice)
        try load(key, in: store, ids: [100, 200])
        store.loadDirectConversation(key)
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        let pending = try last("getDirectMessagesChatTopicHistory")
        store.handle(["@type": "updateMessageContent", "chat_id": inbox, "message_id": 100,
            "new_content": ["@type": "messageText", "text": ["@type": "formattedText", "text": "已编辑", "entities": []]]])
        store.handle(["@type": "updateDeleteMessages", "chat_id": inbox, "message_ids": [200], "is_permanent": true])
        answer(pending, ["@type": "messages", "messages": [message(100, topicID: alice), message(200, topicID: alice)]], in: store)
        XCTAssertEqual(store.directItems(key).map(\.id), [100])
        XCTAssertEqual(store.directItems(key).first?.text, "已编辑")
    }

    func testLiveMessageWinsOverOlderInFlightHistoryCopy() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice)
        store.loadDirectConversation(key)
        answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        let pending = try last("getDirectMessagesChatTopicHistory")
        store.handle(["@type": "updateNewMessage", "message": message(100, topicID: alice, text: "实时内容")])
        answer(pending, ["@type": "messages", "messages": [message(100, topicID: alice)]], in: store)
        XCTAssertEqual(store.directItems(key).first?.text, "实时内容")
    }

    func testLiveSubscriberFeeUpdateChangesDisplayedConsentAmount() throws {
        let store = makeStore(admin: false); let key = DirectMessageKey(chatID: inbox, topicID: 0)
        try load(key, in: store)
        store.handle(["@type": "updateSupergroupFullInfo", "supergroup_id": 789, "supergroup_full_info": full(stars: 9)])
        XCTAssertEqual(store.directConversations[key]?.starCount, 9)
    }

    func testClosingConversationDiscardsLateHistory() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice)
        store.loadDirectConversation(key); answer(try last("getDirectMessagesChatTopic"), topic(alice), in: store)
        let pending = try last("getDirectMessagesChatTopicHistory"); store.closeDirectConversation(key)
        answer(pending, ["@type": "messages", "messages": [message(100, topicID: alice)]], in: store)
        XCTAssertTrue(store.directItems(key).isEmpty); XCTAssertFalse(store.directConversations[key]?.loading == true)
    }

    func testRevokedAdministrationClearsTopicsDraftsAndPendingSend() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice); try load(key, in: store)
        store.directDrafts[key] = DirectMessageDraft(text: "管理员草稿")
        store.sendDirectMessage(try XCTUnwrap(.text("你好")), key: key, approvedStars: 0) { _ in }
        let pending = try last("getDirectMessagesChatTopic")
        store.handle(["@type": "updateSupergroup", "supergroup": group(789, admin: false, owner: false)])
        answer(pending, topic(alice), in: store)
        XCTAssertFalse(requests.contains { $0.string("@type") == "sendMessage" })
        XCTAssertNil(store.directDrafts[key]); XCTAssertTrue(store.directItems(key).isEmpty); XCTAssertNil(store.directInboxes[inbox])
        XCTAssertNil(store.message(100, in: inbox))
    }

    func testSettingsOwnerPriceLimitAndFreeFallback() throws {
        let store = makeStore(); try loadSettings(store, max: 50)
        store.saveChannelDirectSettings(in: channel, enabled: true, stars: 51)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatDirectMessagesGroup" })
        store.saveChannelDirectSettings(in: channel, enabled: true, stars: 10)
        let set = try last("setChatDirectMessagesGroup")
        XCTAssertEqual(set.int64("paid_message_star_count"), 10); XCTAssertTrue(set.bool("is_enabled"))
        answer(set, ["@type": "error", "message": "保存失败"], in: store)
        XCTAssertFalse(store.directSettings[channel]?.saving == true); XCTAssertEqual(store.directSettings[channel]?.error, "保存私信设置失败：保存失败")
        try loadSettings(store, charge: false, max: nil)
        store.saveChannelDirectSettings(in: channel, enabled: true, stars: 0)
        XCTAssertEqual(try last("setChatDirectMessagesGroup").int64("paid_message_star_count"), 0)
    }

    func testFailedPriceLimitLoadClearsOldLimitAndAllowsFreeFallback() throws {
        let store = makeStore(); try loadSettings(store, max: 50)
        store.loadChannelDirectSettings(in: channel)
        XCTAssertNil(store.directSettings[channel]?.maxStars)
        answer(try last("getSupergroup"), group(456), in: store)
        answer(try last("getSupergroupFullInfo"), full(), in: store)
        answer(try last("getOption"), ["@type": "error", "message": "网络中断"], in: store)
        XCTAssertNotNil(store.directSettings[channel]?.error)
        store.saveChannelDirectSettings(in: channel, enabled: true, stars: 10)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatDirectMessagesGroup" })
        store.saveChannelDirectSettings(in: channel, enabled: true, stars: 0)
        XCTAssertEqual(try last("setChatDirectMessagesGroup").int64("paid_message_star_count"), 0)
    }

    func testMissingPriceLimitAndNonOwnerCannotSetPaidMessages() throws {
        let store = makeStore(); try loadSettings(store, max: nil)
        store.saveChannelDirectSettings(in: channel, enabled: true, stars: 1)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatDirectMessagesGroup" })
        store.handle(["@type": "updateSupergroup", "supergroup": group(456, owner: false)])
        store.saveChannelDirectSettings(in: channel, enabled: true, stars: 0)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatDirectMessagesGroup" })
    }

    func testChannelEntryResolvesAndChecksDirectChatBeforeOpening() throws {
        let store = makeStore(); var destination: Int64?, failure: String?
        store.openChannelDirectMessages(in: channel) { destination = $0; failure = $1 }
        answer(try last("getSupergroup"), group(456), in: store)
        answer(try last("getSupergroupFullInfo"), full(), in: store)
        answer(try last("getChat"), chat(inbox, group: 789), in: store)
        XCTAssertNil(destination)
        answer(try last("getSupergroup"), group(789, admin: true), in: store)
        XCTAssertNil(failure); XCTAssertEqual(destination, inbox)
    }

    func testDeletedAndReplacedMessagesUpdateOnlyTheirConversation() throws {
        let store = makeStore(); let key = DirectMessageKey(chatID: inbox, topicID: alice); try load(key, in: store)
        store.handle(["@type": "updateMessageSendSucceeded", "old_message_id": Int64(100), "message": message(110, topicID: alice, outgoing: true)])
        XCTAssertEqual(store.directItems(key).map(\.id), [110])
        store.handle(["@type": "updateDeleteMessages", "chat_id": inbox, "message_ids": [Int64(110)]])
        XCTAssertTrue(store.directItems(key).isEmpty)
    }

    func testLogoutDiscardsCallbacksAndClearsDirectState() throws {
        let store = makeStore(admin: false); let key = DirectMessageKey(chatID: inbox, topicID: 0); try load(key, in: store)
        store.directDrafts[key] = DirectMessageDraft(text: "账号草稿")
        store.sendDirectMessage(try XCTUnwrap(.text("你好")), key: key, approvedStars: 5) { _ in }
        let pending = try last("getSupergroupFullInfo")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        answer(pending, full(), in: store)
        XCTAssertTrue(store.directConversations.isEmpty); XCTAssertTrue(store.directDrafts.isEmpty); XCTAssertTrue(store.channelDirectInfo.isEmpty)
        XCTAssertFalse(requests.contains { $0.string("@type") == "sendMessage" })
    }
}
