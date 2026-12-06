import XCTest
@testable import Wegram

@MainActor
final class DiscussionGroupTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private let channel: Int64 = -100456, group: Int64 = -100123, basic: Int64 = -77, upgraded: Int64 = -100777
    private func makeStore(changeInfo: Bool = true) -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
            sessionDefaults: UserDefaults(suiteName: "DiscussionGroupTests.\(UUID().uuidString)")!)
        store.stage = .ready
        store.handle(chat(channel, supergroup: 456, channel: true))
        store.handle(chat(group, supergroup: 123))
        store.handle(["@type": "chat", "id": basic, "title": "普通群", "type": ["@type": "chatTypeBasicGroup", "basic_group_id": 77]])
        rights(in: store, changeInfo: changeInfo)
        return store
    }
    private func chat(_ id: Int64, supergroup: Int64, channel: Bool = false) -> [String: Any] {
        ["@type": "chat", "id": id, "title": "聊天 \(id)", "type": ["@type": "chatTypeSupergroup", "supergroup_id": supergroup, "is_channel": channel]]
    }
    private func rights(in store: TelegramStore, changeInfo: Bool, id: Int64 = 456, pin: Bool = false, member: Bool = false) {
        store.handle(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": id,
            "status": ["@type": member ? "chatMemberStatusMember" : "chatMemberStatusAdministrator",
                       "rights": ["@type": "chatAdministratorRights", "can_change_info": changeInfo, "can_pin_messages": pin]]]])
    }
    private func full(link: Int64 = 0, history: Bool = true) -> [String: Any] {
        ["@type": "supergroupFullInfo", "linked_chat_id": link, "is_all_history_available": history]
    }
    private func last(_ type: String) throws -> [String: Any] { try XCTUnwrap(requests.last { $0.string("@type") == type }) }
    private func answer(_ request: [String: Any], _ result: [String: Any], in store: TelegramStore) {
        var raw = result; raw["@extra"] = request["@extra"]; store.handle(raw)
    }
    private func load(_ store: TelegramStore, link: Int64 = 0, ids: [Int64]? = nil) throws {
        store.loadDiscussionGroup(in: channel)
        answer(try last("getSupergroupFullInfo"), full(link: link), in: store)
        if link == 0 && store.canManageDiscussion(in: channel) {
            answer(try last("getSuitableDiscussionChats"), ["@type": "chats", "chat_ids": ids ?? [group, basic]], in: store)
        }
    }

    func testPermissionGatesAndOrdinaryMemberCanReadRelation() throws {
        let store = makeStore(changeInfo: false)
        XCTAssertFalse(store.canManageDiscussion(in: channel))
        try load(store, link: group)
        XCTAssertTrue(store.discussionGroups[channel]?.loaded == true)
        store.unlinkDiscussionGroup(in: channel)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatDiscussionGroup" })
        XCTAssertNotNil(store.discussionGroups[channel]?.operationError)
        store.supergroupFullInfo[group] = full(link: channel)
        rights(in: store, changeInfo: false, id: 123, pin: true)
        XCTAssertTrue(store.canManageDiscussion(in: group))
        store.handle(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 123, "status": ["@type": "chatMemberStatusLeft"]]])
        XCTAssertFalse(store.canManageDiscussion(in: group))
        XCTAssertFalse(store.canManageDiscussion(in: basic))
        store.handle(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 123,
            "status": ["@type": "chatMemberStatusAdministrator", "rights": ["can_edit_messages": true, "can_pin_messages": false]]]])
        XCTAssertFalse(store.canManageDiscussion(in: group), "Discussion unlink requires pin permission; editing alone is insufficient")
    }

    func testCandidatesDeduplicateHydrateAndExcludeNonGroups() throws {
        let store = makeStore()
        store.loadDiscussionGroup(in: channel)
        answer(try last("getSupergroupFullInfo"), full(), in: store)
        answer(try last("getSuitableDiscussionChats"), ["@type": "chats", "chat_ids": [group, group, 0, upgraded, channel]], in: store)
        XCTAssertTrue(store.discussionGroups[channel]?.loading == true)
        XCTAssertEqual(try last("getChat").int64("chat_id"), upgraded)
        answer(try last("getChat"), chat(upgraded, supergroup: 777), in: store)
        XCTAssertEqual(store.discussionGroups[channel]?.candidateIDs, [group, upgraded])
        XCTAssertTrue(store.discussionGroups[channel]?.loaded == true)
    }

    func testStaleLoadAndFailureRetry() throws {
        let store = makeStore(); store.loadDiscussionGroup(in: channel)
        let old = try last("getSupergroupFullInfo")
        store.loadDiscussionGroup(in: channel)
        let new = try last("getSupergroupFullInfo")
        answer(new, ["@type": "error", "message": "网络断开"], in: store)
        answer(old, full(link: group), in: store)
        XCTAssertNil(store.supergroupFullInfo[channel]); XCTAssertNotNil(store.discussionGroups[channel]?.error)
        try load(store)
        XCTAssertNil(store.discussionGroups[channel]?.error); XCTAssertTrue(store.discussionGroups[channel]?.loaded == true)
    }

    func testSupergroupLinkPublishesBothSidesOnlyAfterServerSuccess() throws {
        let store = makeStore(); try load(store)
        store.setDiscussionGroup(in: channel, groupID: group)
        answer(try last("getSupergroupFullInfo"), full(), in: store)
        let set = try last("setChatDiscussionGroup")
        XCTAssertEqual(set.int64("chat_id"), channel); XCTAssertEqual(set.int64("discussion_chat_id"), group)
        XCTAssertEqual(store.supergroupFullInfo[channel]?.int64("linked_chat_id"), 0)
        answer(set, ["@type": "ok"], in: store)
        XCTAssertEqual(store.supergroupFullInfo[channel]?.int64("linked_chat_id"), group)
        XCTAssertEqual(store.supergroupFullInfo[group]?.int64("linked_chat_id"), channel)
        XCTAssertFalse(store.discussionGroups[channel]?.working == true)
        XCTAssertTrue(store.discussionGroups[channel]?.candidateIDs.isEmpty == true)
    }

    func testHiddenHistoryMustBeEnabledBeforeLinking() throws {
        let store = makeStore(); try load(store)
        store.setDiscussionGroup(in: channel, groupID: group)
        answer(try last("getSupergroupFullInfo"), full(history: false), in: store)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatDiscussionGroup" })
        let toggle = try last("toggleSupergroupIsAllHistoryAvailable")
        XCTAssertTrue(toggle.bool("is_all_history_available")); XCTAssertEqual(toggle.int64("supergroup_id"), 123)
        answer(toggle, ["@type": "error", "message": "没有权限"], in: store)
        XCTAssertNotNil(store.discussionGroups[channel]?.operationError)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatDiscussionGroup" })
        store.setDiscussionGroup(in: channel, groupID: group)
        answer(try last("getSupergroupFullInfo"), full(history: false), in: store)
        answer(try last("toggleSupergroupIsAllHistoryAvailable"), ["@type": "ok"], in: store)
        answer(try last("setChatDiscussionGroup"), ["@type": "error", "message": "关联失败"], in: store)
        XCTAssertTrue(store.supergroupFullInfo[group]?.bool("is_all_history_available") == true)
        XCTAssertTrue(store.discussionGroups[channel]?.operationError?.contains("已允许新成员查看历史消息") == true)
    }

    func testBasicGroupUpgradeUsesNewIDAndCanRetryAfterLinkFailure() throws {
        let store = makeStore(); try load(store)
        store.setDiscussionGroup(in: channel, groupID: basic)
        XCTAssertEqual(try last("upgradeBasicGroupChatToSupergroupChat").int64("chat_id"), basic)
        answer(try last("upgradeBasicGroupChatToSupergroupChat"), chat(upgraded, supergroup: 777), in: store)
        XCTAssertEqual(try last("getSupergroupFullInfo").int64("supergroup_id"), 777)
        answer(try last("getSupergroupFullInfo"), full(), in: store)
        XCTAssertEqual(try last("setChatDiscussionGroup").int64("discussion_chat_id"), upgraded)
        answer(try last("setChatDiscussionGroup"), ["@type": "error", "message": "网络错误"], in: store)
        XCTAssertFalse(store.discussionGroups[channel]?.candidateIDs.contains(basic) == true)
        XCTAssertTrue(store.discussionGroups[channel]?.candidateIDs.contains(upgraded) == true)
        XCTAssertTrue(store.discussionGroups[channel]?.operationError?.contains("已升级") == true)
        let count = requests.filter { $0.string("@type") == "upgradeBasicGroupChatToSupergroupChat" }.count
        store.setDiscussionGroup(in: channel, groupID: upgraded)
        XCTAssertEqual(requests.filter { $0.string("@type") == "upgradeBasicGroupChatToSupergroupChat" }.count, count)
    }

    func testCreateGroupFailurePreservesCreatedGroupForRetry() throws {
        let store = makeStore(); try load(store)
        store.createDiscussionGroup(in: channel, title: "  新讨论组  ")
        let create = try last("createNewSupergroupChat")
        XCTAssertEqual(create.string("title"), "新讨论组"); XCTAssertFalse(create.bool("is_channel")); XCTAssertFalse(create.bool("is_forum"))
        answer(create, chat(upgraded, supergroup: 777), in: store)
        answer(try last("getSupergroupFullInfo"), full(), in: store)
        answer(try last("setChatDiscussionGroup"), ["@type": "error", "message": "关联失败"], in: store)
        XCTAssertTrue(store.discussionGroups[channel]?.candidateIDs.contains(upgraded) == true)
        XCTAssertTrue(store.discussionGroups[channel]?.operationError?.contains("讨论组已创建") == true)
        XCTAssertNotNil(store.chat(by: upgraded))
        XCTAssertFalse(requests.contains { $0.string("@type") == "deleteChat" || $0.string("@type") == "deleteChatHistory" })
    }

    func testInvalidAndConcurrentMutationsDoNotSendRequests() throws {
        let store = makeStore(); try load(store)
        let before = requests.count
        store.setDiscussionGroup(in: channel, groupID: channel)
        store.createDiscussionGroup(in: channel, title: " ")
        store.createDiscussionGroup(in: channel, title: String(repeating: "字", count: 129))
        XCTAssertEqual(requests.count, before)
        store.setDiscussionGroup(in: channel, groupID: group)
        let busy = requests.count
        store.setDiscussionGroup(in: channel, groupID: basic)
        store.createDiscussionGroup(in: channel, title: "新群")
        store.loadDiscussionGroup(in: channel)
        XCTAssertEqual(requests.count, busy)
    }

    func testAlreadyLinkedPeerDoesNotGetReassigned() throws {
        let store = makeStore(); try load(store)
        store.setDiscussionGroup(in: channel, groupID: group)
        answer(try last("getSupergroupFullInfo"), full(link: -100888, history: false), in: store)
        XCTAssertFalse(requests.contains { $0.string("@type") == "toggleSupergroupIsAllHistoryAvailable" || $0.string("@type") == "setChatDiscussionGroup" })
        XCTAssertTrue(store.discussionGroups[channel]?.operationError?.contains("已关联其他频道") == true)
    }

    func testUnlinkPayloadsAndErrorsKeepExistingRelation() throws {
        let store = makeStore(); try load(store, link: group)
        store.supergroupFullInfo[group] = full(link: channel)
        store.unlinkDiscussionGroup(in: channel)
        let unlink = try last("setChatDiscussionGroup")
        XCTAssertEqual(unlink.int64("chat_id"), channel); XCTAssertEqual(unlink.int64("discussion_chat_id"), 0)
        answer(unlink, ["@type": "error", "message": "拒绝"], in: store)
        XCTAssertEqual(store.supergroupFullInfo[channel]?.int64("linked_chat_id"), group)
        rights(in: store, changeInfo: false, id: 123, pin: true)
        store.loadDiscussionGroup(in: group)
        answer(try last("getSupergroupFullInfo"), full(link: channel), in: store)
        store.unlinkDiscussionGroup(in: group)
        let groupUnlink = try last("setChatDiscussionGroup")
        XCTAssertEqual(groupUnlink.int64("chat_id"), 0); XCTAssertEqual(groupUnlink.int64("discussion_chat_id"), group)
        answer(groupUnlink, ["@type": "ok"], in: store)
        XCTAssertEqual(store.supergroupFullInfo[group]?.int64("linked_chat_id"), 0)
        XCTAssertEqual(store.supergroupFullInfo[channel]?.int64("linked_chat_id"), 0)
    }

    func testPermissionLossStopsRemainingStepsAndLogoutDropsResponses() throws {
        let store = makeStore(); try load(store)
        store.setDiscussionGroup(in: channel, groupID: group)
        let pending = try last("getSupergroupFullInfo")
        rights(in: store, changeInfo: false)
        answer(pending, full(history: false), in: store)
        XCTAssertFalse(store.discussionGroups[channel]?.working == true)
        XCTAssertTrue(store.discussionGroups[channel]?.candidateIDs.isEmpty == true)
        XCTAssertFalse(requests.contains { $0.string("@type") == "toggleSupergroupIsAllHistoryAvailable" })
        rights(in: store, changeInfo: true); try load(store)
        store.createDiscussionGroup(in: channel, title: "新群"); let create = try last("createNewSupergroupChat")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        answer(create, chat(upgraded, supergroup: 777), in: store)
        XCTAssertTrue(store.discussionGroups.isEmpty); XCTAssertNil(store.chat(by: upgraded))
    }

    func testChangedChannelRelationStopsHistoryVisibilityChange() throws {
        let store = makeStore(); try load(store)
        store.setDiscussionGroup(in: channel, groupID: group)
        let pending = try last("getSupergroupFullInfo")
        store.supergroupFullInfo[channel] = full(link: -100888)
        answer(pending, full(history: false), in: store)
        XCTAssertFalse(requests.contains { $0.string("@type") == "toggleSupergroupIsAllHistoryAvailable" || $0.string("@type") == "setChatDiscussionGroup" })
        XCTAssertFalse(store.discussionGroups[channel]?.working == true)
        XCTAssertTrue(store.discussionGroups[channel]?.operationError?.contains("频道关联已变化") == true)
    }

    func testDiscardedContextRepliesCannotRestoreChatsOrPublishGlobalErrors() throws {
        let store = makeStore(); try load(store)
        store.createDiscussionGroup(in: channel, title: "新群")
        let pending = try last("createNewSupergroupChat")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        store.stage = .ready
        answer(pending, chat(upgraded, supergroup: 777), in: store)
        answer(pending, ["@type": "error", "message": "旧账号错误"], in: store)
        XCTAssertNil(store.chat(by: upgraded)); XCTAssertTrue(store.errorMessage.isEmpty)
        // Ordinary responses and updates still populate the current session.
        var current = chat(group, supergroup: 123); current["@extra"] = "chat:\(group)"
        store.handle(current)
        XCTAssertNotNil(store.chat(by: group))
        store.handle(["@type": "updateNewChat", "chat": chat(upgraded, supergroup: 777)])
        XCTAssertNotNil(store.chat(by: upgraded))
    }

    func testOpenUsesCurrentRelationAndValidatesTarget() throws {
        let store = makeStore(changeInfo: false)
        var opened: Int64?, error: String?
        store.resolveDiscussionPeer(in: channel) { opened = $0; error = $1 }
        answer(try last("getSupergroupFullInfo"), full(link: group), in: store)
        answer(try last("getChat"), chat(group, supergroup: 123), in: store)
        XCTAssertEqual(opened, group); XCTAssertNil(error)
        opened = nil
        store.resolveDiscussionPeer(in: channel) { opened = $0; error = $1 }
        answer(try last("getSupergroupFullInfo"), full(), in: store)
        XCTAssertNil(opened); XCTAssertNotNil(error)
        store.resolveDiscussionPeer(in: channel) { opened = $0; error = $1 }
        answer(try last("getSupergroupFullInfo"), full(link: group), in: store)
        answer(try last("getChat"), chat(channel, supergroup: 456, channel: true), in: store)
        XCTAssertNil(opened); XCTAssertNotNil(error)
    }
}
