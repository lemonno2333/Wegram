import XCTest
import Combine
@testable import Wegram

@MainActor
final class AdaptationFlowTests: XCTestCase {
    private final class Requests {
        var items: [[String: Any]] = []
        func last(_ type: String) throws -> [String: Any] {
            try XCTUnwrap(items.last { $0["@type"] as? String == type }, "Missing request: \(type)")
        }
        func count(_ type: String) -> Int { items.filter { $0["@type"] as? String == type }.count }
    }

    private func store(_ requests: Requests) -> TelegramStore {
        let defaults = UserDefaults(suiteName: "WegramTests.\(UUID().uuidString)")!
        let store = TelegramStore(requestSender: { requests.items.append($0) }, sessionDefaults: defaults)
        store.stage = .ready
        return store
    }

    private func answer(_ request: [String: Any], with result: [String: Any], in store: TelegramStore) {
        var result = result
        result["@extra"] = request["@extra"]
        store.handle(result)
    }

    private func setPremium(_ isPremium: Bool, in store: TelegramStore) {
        store.handle(["@type": "user", "id": 9001, "first_name": "Me",
                      "is_premium": isPremium, "@extra": "me"])
    }

    private func chat(_ id: Int64 = 44, group: Bool = false, channel: Bool = false) -> [String: Any] {
        ["@type": "chat", "id": id, "title": "测试聊天",
         "type": group || channel
            ? ["@type": "chatTypeSupergroup", "supergroup_id": 101, "is_channel": channel]
            : ["@type": "chatTypePrivate", "user_id": id],
         "positions": [["@type": "chatPosition", "list": ["@type": "chatListMain"], "order": 100]],
         "permissions": ChatPermissions.all.tdPermissions]
    }

    private func group(in store: TelegramStore, channel: Bool = false, owner: Bool = true) {
        store.handle(chat(-100101, group: !channel, channel: channel))
        store.handle(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 101,
            "is_channel": channel, "status": ["@type": owner ? "chatMemberStatusCreator" : "chatMemberStatusMember", "is_member": true]]])
    }

    private func message(_ id: Int64, chatID: Int64, text: String) -> [String: Any] {
        ["@type": "message", "id": id, "chat_id": chatID, "date": 1_700_000_000,
         "sender_id": ["@type": "messageSenderUser", "user_id": 44],
         "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": text, "entities": []]]]
    }

    private func folderInviteInfo(title: String, folderID: Int32,
                                  missing: [Int64], added: [Int64]) -> [String: Any] {
        ["@type": "chatFolderInviteLinkInfo",
         "chat_folder_info": ["@type": "chatFolderInfo", "id": Int(folderID),
             "name": ["@type": "chatFolderName",
                      "text": ["@type": "formattedText", "text": title, "entities": []],
                      "animate_custom_emoji": false],
             "icon": ["@type": "chatFolderIcon", "name": "Favorite"],
             "color_id": -1, "is_shareable": true, "has_my_invite_links": false],
         "missing_chat_ids": missing, "added_chat_ids": added]
    }

    func testDeepLinksPreserveEncodedParametersAndDistinguishDomainBoundaries() throws {
        for string in [
            "tg://resolve?domain=examplebot&start=a%2Bb%26c",
            "tg:resolve?domain=examplebot&startapp=hello%20world",
            "tg://resolve?domain=example&post=12&thread=3&comment=4&t=1m20s",
            "tg://addstickers?set=Animals", "tg://privatepost?channel=123&post=7",
            "https://t.me/+886912345678?text=hello", "https://t.me/+inviteHash",
            "https://examplebot.t.me/?start=payload", "https://www.telegram.me/example"
        ] {
            let url = try XCTUnwrap(URL(string: string))
            XCTAssertEqual(DeepLink.parse(url), .webLink(url.absoluteString), string)
        }
        XCTAssertEqual(DeepLink.parse(URL(string: "wegram://resolve?domain=example&start=keep")!),
                       .webLink("tg://resolve?domain=example&start=keep"))
        XCTAssertEqual(DeepLink.parse(URL(string: "tg:user?id=42")!), .user(id: 42))
        XCTAssertNil(DeepLink.parse(URL(string: "tg://user?id=invalid")!))
        for string in ["https://t.me.evil.test/example", "https://evil.test/t.me", "https://fake-telegram.me/example"] {
            XCTAssertFalse(DeepLink.isTelegramURL(URL(string: string)!))
        }
    }

    func testBotLinkWaitsForStartAndRetriesFailureWithoutDuplicateSends() throws {
        let requests = Requests()
        let subject = self.store(requests)
        subject.handleDeepLink(URL(string: "tg://resolve?domain=examplebot&start=payload")!)
        answer(try requests.last("getInternalLinkType"), with: ["@type": "internalLinkTypeBotStart",
            "bot_username": "examplebot", "start_parameter": "payload", "autostart": false], in: subject)
        answer(try requests.last("searchPublicChat"), with: chat(), in: subject)
        answer(try requests.last("getUser"), with: ["@type": "user", "id": 44, "first_name": "Bot", "type": ["@type": "userTypeBot"]], in: subject)
        answer(try requests.last("createPrivateChat"), with: chat(), in: subject)
        XCTAssertEqual(subject.pendingBotStarts[44]?.parameter, "payload")
        XCTAssertEqual(requests.count("sendBotStartMessage"), 0)
        subject.confirmBotStart(in: 44)
        subject.confirmBotStart(in: 44)
        XCTAssertEqual(requests.count("sendBotStartMessage"), 1)
        XCTAssertEqual(try requests.last("sendBotStartMessage")["parameter"] as? String, "payload")
        answer(try requests.last("sendBotStartMessage"), with: ["@type": "error", "code": 400, "message": "FAILED"], in: subject)
        XCTAssertNotNil(subject.pendingBotStarts[44])
        XCTAssertFalse(subject.botStartsSending.contains(44))
        subject.confirmBotStart(in: 44)
        answer(try requests.last("sendBotStartMessage"), with: ["@type": "message", "id": 1], in: subject)
        XCTAssertNil(subject.pendingBotStarts[44])
    }

    func testBusinessLinkUsesLinkInfoAndInsertsDraftWithoutSending() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(["@type": "internalLinkTypeBusinessChat", "@extra": "deep-link-type", "link_name": "slug"])
        XCTAssertEqual(requests.count("searchPublicChat"), 0)
        answer(try requests.last("getBusinessChatLinkInfo"), with: ["@type": "businessChatLinkInfo", "chat_id": 44,
            "text": ["@type": "formattedText", "text": "@hello", "entities": []]], in: store)
        answer(try requests.last("getChat"), with: chat(), in: store)
        XCTAssertEqual(store.chat(by: 44)?.draftText, " @hello")
        XCTAssertEqual(store.requestedChatID, 44)
        XCTAssertEqual(requests.count("setChatDraftMessage"), 1)
        XCTAssertEqual(requests.count("sendMessage"), 0)
    }

    func testQuickReplyUpdatesFollowServerOrderAndLoadMessages() throws {
        let requests = Requests()
        let store = self.store(requests)
        setPremium(true, in: store)
        store.loadQuickReplyShortcuts()
        let load = try requests.last("loadQuickReplyShortcuts")
        answer(load, with: ["@type": "ok"], in: store)

        store.handle(["@type": "updateQuickReplyShortcut", "shortcut": ["@type": "quickReplyShortcut",
            "id": 7, "name": "later", "message_count": 1,
            "first_message": ["@type": "quickReplyMessage", "id": 701,
                "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": "稍后回复", "entities": []]]]]])
        store.handle(["@type": "updateQuickReplyShortcut", "shortcut": ["@type": "quickReplyShortcut",
            "id": 3, "name": "hello", "message_count": 2,
            "first_message": ["@type": "quickReplyMessage", "id": 301,
                "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": "你好", "entities": []]]]]])
        store.handle(["@type": "updateQuickReplyShortcuts", "shortcut_ids": [3, 7]])
        XCTAssertEqual(store.quickReplyShortcuts.map(\.id), [3, 7])
        XCTAssertEqual(store.quickReplyShortcuts.first?.preview, "你好")

        store.reorderQuickReplyShortcuts(Array(store.quickReplyShortcuts.reversed()))
        let reorder = try requests.last("reorderQuickReplyShortcuts")
        XCTAssertEqual(reorder["shortcut_ids"] as? [Int32], [7, 3])
        XCTAssertEqual(store.quickReplyShortcuts.map(\.id), [7, 3])
        answer(reorder, with: ["@type": "error", "code": 500, "message": "FAILED"], in: store)
        XCTAssertEqual(store.quickReplyShortcuts.map(\.id), [3, 7])

        store.loadQuickReplyMessages(shortcutID: 3)
        let messagesRequest = try requests.last("loadQuickReplyShortcutMessages")
        XCTAssertEqual(messagesRequest["shortcut_id"] as? Int32, 3)
        store.handle(["@type": "updateQuickReplyShortcutMessages", "shortcut_id": 3, "messages": [
            ["@type": "quickReplyMessage", "id": 301, "can_be_edited": true, "reply_to_message_id": 0,
             "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": "你好", "entities": []]]],
            ["@type": "quickReplyMessage", "id": 302, "can_be_edited": true, "reply_to_message_id": 301,
             "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": "欢迎回来", "entities": []]]]
        ]])
        XCTAssertEqual(store.quickReplyMessages[3]?.map(\.id), [301, 302])
        XCTAssertEqual(store.quickReplyShortcuts.first?.messageCount, 2)
    }

    func testQuickRepliesAreLimitedToWritableRegularUserChats() {
        let regular = ChatItem(id: 44, title: "联系人", preview: "", time: nil, unread: 0, order: 0,
                               isGroup: false, isPinned: false, isMuted: false, userID: 44)
        XCTAssertTrue(regular.canUseQuickReplies)

        var bot = regular
        bot.isBot = true
        XCTAssertFalse(bot.canUseQuickReplies)

        var group = regular
        group.isGroup = true
        XCTAssertFalse(group.canUseQuickReplies)

        var channel = regular
        channel.isChannel = true
        XCTAssertFalse(channel.canUseQuickReplies)

        var secret = regular
        secret.isSecret = true
        XCTAssertFalse(secret.canUseQuickReplies)

        var savedMessages = regular
        savedMessages.isSavedMessages = true
        XCTAssertFalse(savedMessages.canUseQuickReplies)

        var readOnly = regular
        readOnly.membershipStatus = "chatMemberStatusBanned"
        XCTAssertFalse(readOnly.canUseQuickReplies)
    }

    func testQuickReplyCreateRenameDeleteAndSendRequests() throws {
        let requests = Requests()
        let store = self.store(requests)
        setPremium(true, in: store)
        store.loadQuickReplyShortcuts()
        let initialLoad = try requests.last("loadQuickReplyShortcuts")
        store.handle(["@type": "updateQuickReplyShortcuts", "shortcut_ids": [], "@extra": initialLoad["@extra"] as Any])

        var createError: String?
        store.createQuickReply(name: "  greeting ", text: "  你好  ") { createError = $0 }
        let check = try requests.last("checkQuickReplyShortcutName")
        XCTAssertEqual(check["name"] as? String, "greeting")
        answer(check, with: ["@type": "ok"], in: store)

        let add = try requests.last("addQuickReplyShortcutMessage")
        XCTAssertEqual(add["shortcut_name"] as? String, "greeting")
        XCTAssertEqual(add["reply_to_message_id"] as? Int, 0)
        let input = try XCTUnwrap(add["input_message_content"] as? [String: Any])
        XCTAssertEqual(input["@type"] as? String, "inputMessageText")
        XCTAssertEqual((input["text"] as? [String: Any])?["text"] as? String, "你好")
        answer(add, with: ["@type": "quickReplyMessage", "id": 501], in: store)
        XCTAssertNil(createError)
        XCTAssertEqual(requests.count("loadQuickReplyShortcuts"), 2)

        store.handle(["@type": "updateQuickReplyShortcut", "shortcut": ["@type": "quickReplyShortcut",
            "id": 5, "name": "greeting", "message_count": 1,
            "first_message": ["@type": "quickReplyMessage", "id": 501,
                "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": "你好", "entities": []]]]]])
        store.handle(["@type": "updateQuickReplyShortcuts", "shortcut_ids": [5]])

        store.renameQuickReply(5, to: "welcome") { createError = $0 }
        let renameCheck = try requests.last("checkQuickReplyShortcutName")
        answer(renameCheck, with: ["@type": "ok"], in: store)
        let rename = try requests.last("setQuickReplyShortcutName")
        XCTAssertEqual(rename["shortcut_id"] as? Int32, 5)
        XCTAssertEqual(rename["name"] as? String, "welcome")
        answer(rename, with: ["@type": "ok"], in: store)
        XCTAssertNil(createError)

        store.deleteQuickReplyMessages([501, 501], in: 5) { createError = $0 }
        let deleteMessages = try requests.last("deleteQuickReplyShortcutMessages")
        XCTAssertEqual(deleteMessages["message_ids"] as? [Int64], [501])
        answer(deleteMessages, with: ["@type": "ok"], in: store)
        XCTAssertNil(createError)

        store.deleteQuickReply(5) { createError = $0 }
        let delete = try requests.last("deleteQuickReplyShortcut")
        XCTAssertEqual(delete["shortcut_id"] as? Int32, 5)
        answer(delete, with: ["@type": "ok"], in: store)
        XCTAssertNil(createError)

        store.handle(["@type": "updateQuickReplyShortcut", "shortcut": ["@type": "quickReplyShortcut",
            "id": 5, "name": "welcome", "message_count": 1,
            "first_message": ["@type": "quickReplyMessage", "id": 501,
                "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": "你好", "entities": []]]]]])
        store.handle(["@type": "updateQuickReplyShortcuts", "shortcut_ids": [5]])
        store.handle(chat(-100101, group: true))
        store.sendQuickReply(5, to: -100101)
        XCTAssertEqual(requests.count("sendQuickReplyShortcutMessages"), 0)

        store.handle(chat())
        store.sendQuickReply(5, to: 44)
        let send = try requests.last("sendQuickReplyShortcutMessages")
        XCTAssertEqual(send["chat_id"] as? Int64, 44)
        XCTAssertEqual(send["shortcut_id"] as? Int32, 5)
        XCTAssertEqual(send["sending_id"] as? Int32, 1)
    }

    func testQuickReplyNameAndOperationErrorsAreReturned() throws {
        let requests = Requests()
        let store = self.store(requests)
        setPremium(true, in: store)
        store.handle(["@type": "updateQuickReplyShortcuts", "shortcut_ids": []])
        var error: String?
        store.createQuickReply(name: "  ", text: "内容") { error = $0 }
        XCTAssertEqual(error, "快捷回复名称需为 1 到 32 个字符")
        XCTAssertEqual(requests.count("checkQuickReplyShortcutName"), 0)

        store.createQuickReply(name: "same", text: "内容") { error = $0 }
        let check = try requests.last("checkQuickReplyShortcutName")
        answer(check, with: ["@type": "error", "code": 400, "message": "QUICK_REPLY_SHORTCUT_NAME_INVALID"], in: store)
        XCTAssertTrue(error?.contains("QUICK_REPLY_SHORTCUT_NAME_INVALID") == true)
        XCTAssertEqual(requests.count("addQuickReplyShortcutMessage"), 0)
    }

    func testQuickRepliesRequirePremiumAndClearStateAfterDowngrade() throws {
        let requests = Requests()
        let store = self.store(requests)

        store.loadQuickReplyShortcuts()
        XCTAssertEqual(requests.count("loadQuickReplyShortcuts"), 0)

        var error: String?
        store.createQuickReply(name: "hello", text: "你好") { error = $0 }
        XCTAssertEqual(error, "快捷回复是 Telegram Premium 功能")
        XCTAssertEqual(requests.count("checkQuickReplyShortcutName"), 0)

        setPremium(true, in: store)
        let load = try requests.last("loadQuickReplyShortcuts")
        store.handle(["@type": "updateQuickReplyShortcut", "shortcut": ["@type": "quickReplyShortcut",
            "id": 5, "name": "hello", "message_count": 1,
            "first_message": ["@type": "quickReplyMessage", "id": 501,
                "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": "你好", "entities": []]]]]])
        store.handle(["@type": "updateQuickReplyShortcuts", "shortcut_ids": [5], "@extra": load["@extra"] as Any])
        XCTAssertEqual(store.quickReplyShortcuts.map(\.id), [5])

        setPremium(false, in: store)
        XCTAssertTrue(store.quickReplyShortcuts.isEmpty)
        XCTAssertTrue(store.quickReplyMessages.isEmpty)
        store.sendQuickReply(5, to: 44)
        store.loadQuickReplyShortcuts()
        XCTAssertEqual(requests.count("sendQuickReplyShortcutMessages"), 0)
        XCTAssertEqual(requests.count("loadQuickReplyShortcuts"), 1)
    }

    func testPhoneLinkCanOpenProfileWithoutCheckingInvite() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handleDeepLink(URL(string: "https://t.me/+886912345678?profile")!)
        answer(try requests.last("getInternalLinkType"), with: ["@type": "internalLinkTypeUserPhoneNumber",
            "phone_number": "+886912345678", "draft_text": "", "open_profile": true], in: store)
        answer(try requests.last("searchUserByPhoneNumber"), with: ["@type": "user", "id": 44, "first_name": "Alice"], in: store)
        answer(try requests.last("createPrivateChat"), with: chat(), in: store)
        XCTAssertEqual(store.linkedProfileChatID, 44)
        XCTAssertEqual(requests.count("checkChatInviteLink"), 0)
    }

    func testBotTokenLoginTrimsTokenAndAllowsRetryAfterInvalidToken() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.stage = .phone
        store.beginBotTokenLogin()

        XCTAssertEqual(store.stage, .botToken)
        store.submitBotToken(" \n ")
        XCTAssertEqual(requests.count("checkAuthenticationBotToken"), 0)
        XCTAssertEqual(store.errorMessage, "请输入 Bot Token")

        store.submitBotToken(" 123456:secret-token \n")
        let first = try requests.last("checkAuthenticationBotToken")
        XCTAssertEqual(first["token"] as? String, "123456:secret-token")
        XCTAssertEqual((first["@extra"] as? String)?.hasPrefix("auth-bot-token"), true)
        XCTAssertTrue(store.botTokenRequestPending)
        store.submitBotToken("123456:secret-token")
        XCTAssertEqual(requests.count("checkAuthenticationBotToken"), 1)

        store.handle(["@type": "error", "code": 401, "message": "ACCESS_TOKEN_INVALID",
                      "@extra": first["@extra"]!])
        XCTAssertFalse(store.botTokenRequestPending)
        XCTAssertEqual(store.stage, .botToken)
        XCTAssertEqual(store.errorMessage, "Bot Token 无效，请检查后重试。")

        store.submitBotToken("123456:corrected-token")
        XCTAssertEqual(requests.count("checkAuthenticationBotToken"), 2)
        let retry = try requests.last("checkAuthenticationBotToken")
        store.cancelBotTokenLogin()
        XCTAssertEqual(store.stage, .botToken)
        XCTAssertTrue(store.botTokenRequestPending)

        answer(retry, with: ["@type": "error", "code": 401, "message": "ACCESS_TOKEN_INVALID"], in: store)
        XCTAssertEqual(store.stage, .botToken)
        XCTAssertFalse(store.botTokenRequestPending)

        store.cancelBotTokenLogin()
        XCTAssertEqual(store.stage, .phone)
        XCTAssertFalse(store.botTokenRequestPending)
    }

    func testChatFolderInviteLinkAddsEveryChatAfterConfirmation() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handleDeepLink(URL(string: "https://t.me/addlist/wegram_demo")!)
        answer(try requests.last("getInternalLinkType"),
               with: ["@type": "internalLinkTypeChatFolderInvite",
                      "invite_link": "https://t.me/addlist/wegram_demo"], in: store)
        let check = try requests.last("checkChatFolderInviteLink")
        XCTAssertEqual(check["invite_link"] as? String, "https://t.me/addlist/wegram_demo")
        answer(check, with: folderInviteInfo(title: "精选", folderID: 0,
                                             missing: [44, 55], added: [66, 44]), in: store)
        let preview = try XCTUnwrap(store.folderInvitePreview)
        XCTAssertEqual(preview.title, "精选")
        XCTAssertEqual(preview.iconName, "Favorite")
        XCTAssertEqual(preview.chatIDs, [44, 55, 66])
        XCTAssertFalse(preview.isExistingFolder)

        store.confirmFolderInviteLink()
        XCTAssertNil(store.folderInvitePreview)
        let add = try requests.last("addChatFolderByInviteLink")
        XCTAssertEqual(add["invite_link"] as? String, "https://t.me/addlist/wegram_demo")
        XCTAssertEqual(add["chat_ids"] as? [Int64], [44, 55, 66])
        answer(add, with: ["@type": "ok"], in: store)
        XCTAssertEqual(store.toastMessage, "已加入聊天文件夹")
    }

    func testFolderInviteCheckIgnoresStaleResponsesAndReportsInvalidLinks() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handleDeepLink(URL(string: "https://t.me/addlist/first")!)
        answer(try requests.last("getInternalLinkType"),
               with: ["@type": "internalLinkTypeChatFolderInvite",
                      "invite_link": "https://t.me/addlist/first"], in: store)
        let first = try requests.last("checkChatFolderInviteLink")
        store.handleDeepLink(URL(string: "https://t.me/addlist/second")!)
        answer(try requests.last("getInternalLinkType"),
               with: ["@type": "internalLinkTypeChatFolderInvite",
                      "invite_link": "https://t.me/addlist/second"], in: store)
        let second = try requests.last("checkChatFolderInviteLink")
        answer(first, with: folderInviteInfo(title: "旧文件夹", folderID: 0,
                                             missing: [44], added: []), in: store)
        XCTAssertNil(store.folderInvitePreview)
        answer(second, with: folderInviteInfo(title: "新文件夹", folderID: 9,
                                              missing: [55], added: [66]), in: store)
        XCTAssertEqual(store.folderInvitePreview?.title, "新文件夹")
        XCTAssertTrue(store.folderInvitePreview?.isExistingFolder == true)
        answer(first, with: ["@type": "error", "code": 400, "message": "INVITE_LINK_INVALID"], in: store)
        XCTAssertEqual(store.folderInvitePreview?.title, "新文件夹")
        XCTAssertTrue(store.errorMessage.isEmpty)

        store.dismissFolderInviteLink()
        store.handleDeepLink(URL(string: "https://t.me/addlist/expired")!)
        answer(try requests.last("getInternalLinkType"),
               with: ["@type": "internalLinkTypeChatFolderInvite",
                      "invite_link": "https://t.me/addlist/expired"], in: store)
        answer(try requests.last("checkChatFolderInviteLink"),
               with: ["@type": "error", "code": 400, "message": "INVITE_LINK_INVALID"], in: store)
        XCTAssertNil(store.folderInvitePreview)
        XCTAssertEqual(store.errorMessage, "聊天文件夹邀请链接无效或已过期")
    }

    func testFolderTabsTrackLiveMembershipAndOrder() throws {
        let requests = Requests()
        let store = self.store(requests)
        func folderPosition(_ folderID: Int, _ order: Int64) -> [String: Any] {
            ["@type": "chatPosition",
             "list": ["@type": "chatListFolder", "chat_folder_id": folderID], "order": order]
        }
        var first = chat(44)
        first["positions"] = [["@type": "chatPosition", "list": ["@type": "chatListMain"], "order": 100],
                              folderPosition(7, 300)]
        var second = chat(45)
        second["positions"] = [["@type": "chatPosition", "list": ["@type": "chatListMain"], "order": 90],
                               folderPosition(7, 200)]
        store.handle(first)
        store.handle(second)
        XCTAssertEqual(store.folderChats(7).map(\.id), [44, 45])

        store.handle(["@type": "updateChatPosition", "chat_id": 44, "position": folderPosition(7, 100)])
        XCTAssertEqual(store.folderChats(7).map(\.id), [45, 44])

        store.handle(["@type": "updateChatAddedToList", "chat_id": 46,
                      "chat_list": ["@type": "chatListFolder", "chat_folder_id": 7]])
        store.handle(chat(46))
        XCTAssertEqual(store.folderChats(7).map(\.id), [45, 44, 46])

        store.handle(["@type": "updateChatPosition", "chat_id": 45, "position": folderPosition(7, 0)])
        XCTAssertEqual(store.folderChats(7).map(\.id), [44, 46])

        store.handle(["@type": "updateChatRemovedFromList", "chat_id": 44,
                      "chat_list": ["@type": "chatListFolder", "chat_folder_id": 7]])
        XCTAssertEqual(store.folderChats(7).map(\.id), [46])

        store.handle(["@type": "updateChatAddedToList", "chat_id": 47,
                      "chat_list": ["@type": "chatListFolder", "chat_folder_id": 8]])
        store.handle(chat(47))
        XCTAssertEqual(store.folderChats(8).map(\.id), [47])

        store.handle(["@type": "updateChatFolders", "chat_folders": [], "main_chat_list_position": 0,
                      "are_tags_enabled": false])
        XCTAssertTrue(store.folderChats(7).isEmpty)
        XCTAssertTrue(store.folderChats(8).isEmpty)
    }

    func testArchivePaginationLoadsMoreAndStopsAtEnd() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.loadMoreArchiveChats()
        let load = try requests.last("loadChats")
        XCTAssertEqual((load["chat_list"] as? [String: Any])?["@type"] as? String, "chatListArchive")
        XCTAssertTrue(store.loadingMoreArchive)

        answer(load, with: ["@type": "ok"], in: store)
        XCTAssertFalse(store.archiveAllLoaded)
        XCTAssertFalse(store.loadingMoreArchive)
        XCTAssertEqual(requests.count("getChats"), 0)

        store.loadMoreArchiveChats()
        let finalLoad = try requests.last("loadChats")
        answer(finalLoad, with: ["@type": "error", "code": 404, "message": "Not Found"], in: store)
        XCTAssertTrue(store.archiveAllLoaded)
        XCTAssertFalse(store.loadingMoreArchive)

        store.loadMoreArchiveChats()
        XCTAssertEqual(requests.count("loadChats"), 2)
        XCTAssertEqual(requests.count("getChats"), 0)
    }

    func testMainPaginationUsesChatUpdatesWithoutRefetchingThePrefix() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(["@type": "updateNewChat", "chat": chat(44)])

        store.loadMoreChats()
        let load = try requests.last("loadChats")
        XCTAssertEqual(load["limit"] as? Int, 100)
        store.handle(["@type": "updateNewChat", "chat": chat(45)])
        answer(load, with: ["@type": "ok"], in: store)

        XCTAssertEqual(store.chats.map(\.id), [45, 44])
        XCTAssertEqual(requests.count("getChats"), 0)
        XCTAssertEqual(requests.count("getChat"), 0)

        store.loadMoreChats()
        answer(try requests.last("loadChats"), with: ["@type": "error", "code": 404, "message": "Not Found"], in: store)
        XCTAssertTrue(store.allChatsLoaded)
        store.loadMoreChats()
        XCTAssertEqual(requests.count("loadChats"), 2)
    }

    func testChatListRefreshDeduplicatesLoadsAndFailuresAllowRetry() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.refresh()
        let loads = requests.items.filter { $0.string("@type") == "loadChats" }
        let main = try XCTUnwrap(loads.first { $0.object("chat_list").string("@type") == "chatListMain" })
        let archive = try XCTUnwrap(loads.first { $0.object("chat_list").string("@type") == "chatListArchive" })
        store.refresh()
        XCTAssertEqual(requests.count("loadChats"), 2)
        XCTAssertEqual(requests.count("getChats"), 0)

        answer(main, with: ["@type": "error", "code": 500, "message": "NETWORK_ERROR"], in: store)
        XCTAssertFalse(store.loadingMoreChats)
        XCTAssertTrue(store.mainChatsLoadFailed)
        XCTAssertTrue(store.errorMessage.isEmpty)
        store.loadMoreChats()
        XCTAssertTrue(store.loadingMoreChats)
        XCTAssertFalse(store.mainChatsLoadFailed)
        answer(try requests.last("loadChats"), with: ["@type": "ok"], in: store)
        XCTAssertFalse(store.loadingMoreChats)

        answer(archive, with: ["@type": "error", "code": 500, "message": "NETWORK_ERROR"], in: store)
        XCTAssertFalse(store.loadingMoreArchive)
        XCTAssertTrue(store.archiveChatsLoadFailed)
        store.loadMoreArchiveChats()
        XCTAssertTrue(store.loadingMoreArchive)
        XCTAssertFalse(store.archiveChatsLoadFailed)
        answer(try requests.last("loadChats"), with: ["@type": "ok"], in: store)
        XCTAssertFalse(store.loadingMoreArchive)
        XCTAssertEqual(requests.count("loadChats"), 4)
    }

    func testContactRefreshReusesKnownUsersAndStillPopulatesTheList() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(["@type": "user", "id": 44, "first_name": "Alice"])

        store.loadContactsIfNeeded()
        answer(try requests.last("getContacts"), with: ["@type": "users", "user_ids": [44, 45]], in: store)

        XCTAssertEqual(store.contacts.map(\.id), [44])
        XCTAssertEqual(requests.count("getUser"), 1)
        XCTAssertEqual(try requests.last("getUser")["user_id"] as? Int64, 45)

        store.handle(["@type": "user", "id": 45, "first_name": "Bob", "is_contact": true])
        XCTAssertEqual(store.contacts.map(\.id), [44, 45])
        store.loadContactsIfNeeded()
        answer(try requests.last("getContacts"), with: ["@type": "users", "user_ids": [44, 45]], in: store)
        XCTAssertEqual(requests.count("getUser"), 1)
    }

    func testChatListsOnlyRequestMissingChatDetails() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(["@type": "updateNewChat", "chat": chat(44)])
        store.handle(["@type": "chats", "@extra": "folder:7", "chat_ids": [44, 45]])

        XCTAssertEqual(requests.count("getChat"), 1)
        XCTAssertEqual(try requests.last("getChat")["chat_id"] as? Int64, 45)
        XCTAssertEqual(store.folderChats(7).map(\.id), [44])
    }

    func testContactRefreshKeepsTheOrderOfUsersWithTheSameName() throws {
        let requests = Requests()
        let store = self.store(requests)
        for id in [Int64(45), 44] {
            store.handle(["@type": "user", "id": id, "first_name": "Alice", "is_contact": true])
        }
        XCTAssertEqual(store.contacts.map(\.id), [44, 45])

        store.loadContactsIfNeeded()
        answer(try requests.last("getContacts"), with: ["@type": "users", "user_ids": [44, 45]], in: store)
        XCTAssertEqual(store.contacts.map(\.id), [44, 45])
    }

    func testCreatingGroupNavigatesToNegativeIDOnlyAfterSuccess() throws {
        let requests = Requests()
        let store = self.store(requests)
        var failure: String?
        store.createGroup(title: "测试群", userIDs: [44, 44]) { failure = $0 }
        XCTAssertNil(store.requestedChatID)
        XCTAssertEqual(try requests.last("createNewBasicGroupChat")["user_ids"] as? [Int64], [44])
        answer(try requests.last("createNewBasicGroupChat"), with: ["@type": "createdBasicGroupChat", "chat_id": -123], in: store)
        XCTAssertNil(failure)
        XCTAssertEqual(store.requestedChatID, -123)
        store.requestedChatID = nil
        store.createGroup(title: "测试群", userIDs: []) { failure = $0 }
        answer(try requests.last("createNewBasicGroupChat"), with: ["@type": "error", "message": "FAILED"], in: store)
        XCTAssertNotNil(failure)
        XCTAssertNil(store.requestedChatID)
    }

    func testChannelCreationAndUnavailableUsernameDoNotCreateAgain() throws {
        let requests = Requests()
        let store = self.store(requests)
        group(in: store, channel: true)
        var createdID: Int64?
        store.createChannel(title: "频道", description: "说明") { id, _ in createdID = id }
        let request = try requests.last("createNewSupergroupChat")
        XCTAssertEqual(request["is_channel"] as? Bool, true)
        XCTAssertEqual(request["is_forum"] as? Bool, false)
        answer(request, with: chat(-100101, channel: true), in: store)
        XCTAssertEqual(createdID, -100101)
        var failure: String?
        store.setChannelUsername("occupied", in: -100101) { failure = $0 }
        answer(try requests.last("checkChatUsername"), with: ["@type": "checkChatUsernameResultUsernameOccupied"], in: store)
        XCTAssertNotNil(failure)
        XCTAssertEqual(requests.count("setSupergroupUsername"), 0)
        XCTAssertEqual(requests.count("createNewSupergroupChat"), 1)
    }

    func testPermissionsPreserveFieldsAndReportPartialSlowModeFailure() throws {
        let requests = Requests()
        let store = self.store(requests)
        group(in: store)
        var permissions = ChatPermissions.all
        permissions.canSendPhotos = false
        permissions.canCreateTopics = false
        var failure: String?
        store.saveGroupPermissions(permissions, slowModeDelay: 30, in: -100101) { failure = $0 }
        let request = try requests.last("setChatPermissions")
        let sent = try XCTUnwrap(request["permissions"] as? [String: Any])
        XCTAssertEqual(ChatPermissions.from(sent), permissions)
        XCTAssertEqual(sent.count, 17)
        answer(request, with: ["@type": "ok"], in: store)
        XCTAssertEqual(store.chat(by: -100101)?.defaultPermissions.canSendPhotos, false)
        answer(try requests.last("setChatSlowModeDelay"), with: ["@type": "error", "message": "FAILED"], in: store)
        XCTAssertTrue(failure?.contains("成员权限已保存") == true)
        XCTAssertNil(store.supergroupFullInfo[-100101]?["slow_mode_delay"])
    }

    func testMakingChannelPrivateDeactivatesCollectibleUsernames() throws {
        let requests = Requests()
        let store = self.store(requests)
        group(in: store, channel: true)
        store.handle(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 101,
            "is_channel": true, "status": ["@type": "chatMemberStatusCreator", "is_member": true],
            "usernames": ["active_usernames": ["editable", "collectible"], "editable_username": "editable"]]])
        var completed = false
        store.setChannelUsername("", in: -100101) { error in completed = error == nil }
        answer(try requests.last("setSupergroupUsername"), with: ["@type": "ok"], in: store)
        XCTAssertFalse(completed)
        let deactivate = try requests.last("toggleSupergroupUsernameIsActive")
        XCTAssertEqual(deactivate["username"] as? String, "collectible")
        XCTAssertEqual(deactivate["is_active"] as? Bool, false)
        answer(deactivate, with: ["@type": "ok"], in: store)
        XCTAssertTrue(completed)
    }

    func testPermissionWritesAreRejectedForOrdinaryMember() {
        let requests = Requests()
        let store = self.store(requests)
        group(in: store, owner: false)
        var failure: String?
        store.saveGroupPermissions(.none, slowModeDelay: 0, in: -100101) { failure = $0 }
        XCTAssertNotNil(failure)
        XCTAssertEqual(requests.count("setChatPermissions"), 0)
    }

    func testGroupStatusReceivedBeforeChatSurvivesChatReloads() {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 101,
            "is_channel": true, "status": ["@type": "chatMemberStatusCreator", "is_member": true]]])
        store.handle(chat(-100101, channel: true))
        XCTAssertTrue(store.chat(by: -100101)?.rights.isOwner == true)
        store.handle(chat(-100101, channel: true))
        XCTAssertTrue(store.chat(by: -100101)?.rights.isOwner == true)
        store.handle(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 101,
            "is_channel": true, "status": ["@type": "chatMemberStatusLeft"]]])
        store.handle(chat(-100101, channel: true))
        XCTAssertEqual(store.chat(by: -100101)?.membershipStatus, "chatMemberStatusLeft")
        XCTAssertFalse(store.chat(by: -100101)?.isMember ?? true)
        XCTAssertFalse(store.chat(by: -100101)?.rights.isOwner ?? true)
    }

    func testBannedMembersUseRawPageOffsetAndUnbanDoesNotAddMember() throws {
        let requests = Requests()
        let store = self.store(requests)
        group(in: store)
        store.loadBannedMembers(in: -100101, reset: true)
        answer(try requests.last("getSupergroupMembers"), with: ["@type": "chatMembers", "total_count": 3, "members": [
            ["member_id": ["@type": "messageSenderUser", "user_id": 44]],
            ["member_id": ["@type": "messageSenderChat", "chat_id": -44]]]], in: store)
        XCTAssertEqual(store.bannedMemberPages[-100101]?.items.count, 2)
        store.loadBannedMembers(in: -100101)
        XCTAssertEqual(try requests.last("getSupergroupMembers")["offset"] as? Int, 2)
        answer(try requests.last("getSupergroupMembers"), with: ["@type": "chatMembers", "total_count": 3,
            "members": [["member_id": ["@type": "messageSenderUser", "user_id": 45]]]], in: store)
        XCTAssertFalse(store.bannedMemberPages[-100101]!.hasMore)
        store.unbanMember(BannedMemberItem(peerID: -44, isChat: true), in: -100101)
        let request = try requests.last("setChatMemberStatus")
        XCTAssertEqual((request["status"] as? [String: Any])?["@type"] as? String, "chatMemberStatusLeft")
        XCTAssertEqual((request["member_id"] as? [String: Any])?["chat_id"] as? Int64, -44)
        XCTAssertEqual(requests.count("addChatMember"), 0)
    }

    func testContactImportRequiresInternationalNumbersAndMergesDuplicates() throws {
        let requests = Requests()
        let store = self.store(requests)
        let first = ContactImportDraft(firstName: "Alice", phoneNumber: "+886 (912) 345-678")
        let duplicate = ContactImportDraft(firstName: "Alice", phoneNumber: "00886912345678")
        XCTAssertEqual(first.internationalPhone, "+886912345678")
        XCTAssertEqual(first.internationalPhone, duplicate.internationalPhone)
        for raw in ["0912345678", "+886912345678 ext 12", "+886+912345678", "+１２３４５６７８９"] {
            XCTAssertNil(ContactImportDraft(firstName: "A", phoneNumber: raw).internationalPhone)
        }
        var result: ContactImportResult?
        store.importPhoneContacts([first, duplicate]) { imported, _ in result = imported }
        let request = try requests.last("importContacts")
        let contacts = try XCTUnwrap(request["contacts"] as? [[String: Any]])
        XCTAssertEqual(contacts.count, 1)
        XCTAssertEqual(contacts.first?["@type"] as? String, "importedContact")
        answer(request, with: ["@type": "importedContacts", "user_ids": [44], "importer_count": [1]], in: store)
        XCTAssertEqual(result?.submittedCount, 1)
        XCTAssertEqual(result?.matchedCount, 1)
        XCTAssertEqual(requests.count("getContacts"), 1)
        XCTAssertEqual(requests.count("changeImportedContacts"), 0)
    }

    func testHomeSearchIgnoresOldFilterResponsesAndKeepsSameMessageIDsAcrossChats() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.searchHome("会议")
        let old = try requests.last("searchMessages")
        store.setHomeSearchChatType(.privateChats)
        let current = try requests.last("searchMessages")
        answer(old, with: ["@type": "foundMessages", "next_offset": "old",
                           "messages": [message(1, chatID: 1, text: "旧筛选")]], in: store)
        XCTAssertTrue(store.isSearchingMessages)
        XCTAssertTrue(store.globalMessageResults.isEmpty)
        answer(current, with: ["@type": "foundMessages", "next_offset": "next",
                               "messages": [message(10, chatID: 44, text: "新筛选")]], in: store)
        store.loadMoreHomeSearchMessages()
        answer(try requests.last("searchMessages"), with: ["@type": "foundMessages", "next_offset": "",
            "messages": [message(10, chatID: 44, text: "重复项"), message(10, chatID: 45, text: "另一会话")]], in: store)
        XCTAssertEqual(store.globalMessageResults.map(\.chatScopedID), ["44:10", "45:10"])
        XCTAssertFalse(store.homeSearchHasMore)
    }

    func testChatSearchIgnoresOldQueriesErrorsAndResponsesAfterClear() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.searchMessages("旧词", in: 44)
        let old = try requests.last("searchChatMessages")
        store.searchMessages("新词", in: 44)
        let current = try requests.last("searchChatMessages")
        answer(old, with: ["@type": "error", "code": 400, "message": "OLD_ERROR"], in: store)
        XCTAssertTrue(store.chatSearchLoading.contains(44))
        XCTAssertNil(store.chatSearchErrors[44])
        store.searchMessages("", in: 44)
        answer(current, with: ["@type": "foundChatMessages", "next_from_message_id": 99,
                               "messages": [message(20, chatID: 44, text: "新词")]], in: store)
        XCTAssertTrue(store.searchResults[44]?.isEmpty == true)
        XCTAssertFalse(store.chatSearchLoading.contains(44))
        XCTAssertFalse(store.chatSearchHasMore.contains(44))
    }

    private func stickerFixture() -> [String: Any] {
        ["@type": "sticker", "id": 501, "set_id": 0, "width": 512, "height": 512, "emoji": "🎁",
         "format": ["@type": "stickerFormatWebp"],
         "thumbnail": ["@type": "thumbnail", "format": ["@type": "thumbnailFormatJpeg"],
                       "width": 128, "height": 128,
                       "file": ["id": 502, "size": 20, "local": ["path": "", "is_downloading_completed": false]]],
         "sticker": ["id": 503, "size": 200, "local": ["path": "", "is_downloading_completed": false]]]
    }

    private func effectFixture(_ id: Int64, emoji: String, premium: Bool = false) -> [String: Any] {
        ["@type": "messageEffect", "id": id, "emoji": emoji, "is_premium": premium,
         "static_icon": stickerFixture(),
         "type": ["@type": "messageEffectTypeEmojiReaction",
                  "select_animation": NSNull(), "effect_animation": NSNull()]]
    }

    private func contentMessage(_ id: Int64, content: [String: Any], extra: [String: Any] = [:]) -> [String: Any] {
        var value: [String: Any] = ["@type": "message", "id": id, "chat_id": 44, "date": 1_700_000_100,
            "sender_id": ["@type": "messageSenderUser", "user_id": 44], "content": content]
        for (key, item) in extra { value[key] = item }
        return value
    }

    private func paidMediaFile(_ id: Int64, path: String = "", completed: Bool = false) -> [String: Any] {
        ["@type": "file", "id": id, "size": 2_000,
         "local": ["path": path, "downloaded_size": completed ? 2_000 : 0,
                   "is_downloading_active": false, "is_downloading_completed": completed]]
    }

    private func paidPhoto(_ fileID: Int64) -> [String: Any] {
        ["@type": "paidMediaPhoto", "photo": ["@type": "photo", "sizes": [
            ["@type": "photoSize", "type": "y", "width": 1280, "height": 960,
             "photo": paidMediaFile(fileID)]]]]
    }

    private func paidVideo(_ fileID: Int64, coverID: Int64) -> [String: Any] {
        ["@type": "paidMediaVideo",
         "video": ["@type": "video", "duration": 12, "width": 720, "height": 1280,
                   "video": paidMediaFile(fileID)],
         "cover": ["@type": "photo", "sizes": [["@type": "photoSize", "type": "y",
             "width": 720, "height": 1280, "photo": paidMediaFile(coverID)]]],
         "start_timestamp": 0]
    }

    private func paidMediaMessage(_ id: Int64, media: [[String: Any]], stars: Int64 = 99) -> [String: Any] {
        contentMessage(id, content: ["@type": "messagePaidMedia", "star_count": stars,
            "show_caption_above_media": false, "caption": ["@type": "formattedText", "text": "付费内容"],
            "media": media])
    }

    private func addLockedPaidMedia(_ store: TelegramStore, requests: Requests, id: Int64 = 900) throws -> MessageItem {
        store.openChat(44)
        let raw = paidMediaMessage(id, media: [["@type": "paidMediaPreview", "width": 1280, "height": 960, "duration": 0]])
        answer(try requests.last("getChatHistory"), with: ["@type": "messages", "messages": [raw]], in: store)
        store.updateHistoryViewport(ChatHistoryViewport(position: .init(messageID: id, offset: 0), visibleMessageIDs: [id],
            atLatest: true, nearOlder: false, nearNewer: false, settled: true), in: 44)
        return try XCTUnwrap(store.message(id, in: 44))
    }

    private func starsPaymentForm(_ id: Int64, stars: Int64) -> [String: Any] {
        ["@type": "paymentForm", "id": id,
         "type": ["@type": "paymentFormTypeStars", "star_count": stars]]
    }

    private func beginPaidMediaPayment(_ store: TelegramStore, requests: Requests,
                                       message: MessageItem, formID: Int64 = 701,
                                       stars: Int64 = 12) throws -> [String: Any] {
        store.unlockPaidMedia(message)
        answer(try requests.last("getMessageProperties"), with: [
            "@type": "messageProperties", "can_be_paid": true
        ], in: store)
        answer(try requests.last("getPaymentForm"), with: starsPaymentForm(formID, stars: stars), in: store)
        store.confirmPaidMediaUnlock()
        answer(try requests.last("getMessageProperties"), with: [
            "@type": "messageProperties", "can_be_paid": true
        ], in: store)
        answer(try requests.last("getPaymentForm"), with: starsPaymentForm(formID, stars: stars), in: store)
        return try requests.last("sendPaymentForm")
    }

    private func liveLocationContent(period: Int, expiresIn: Int,
                                     latitude: Double = 31.2, longitude: Double = 121.4) -> [String: Any] {
        ["@type": "messageLiveLocation",
         "location": ["@type": "liveLocation",
                      "location": ["@type": "location", "latitude": latitude, "longitude": longitude,
                                   "horizontal_accuracy": 0],
                      "live_period": period, "heading": 0, "proximity_alert_radius": 0],
         "expires_in": expiresIn]
    }

    func testStarGiftSendingIsLimitedToWritableOneToOneUserChats() {
        let personal = ChatItem(id: 44, title: "Alice", preview: "", time: nil, unread: 0,
                                order: 1, isGroup: false, isPinned: false, isMuted: false, userID: 45)
        XCTAssertTrue(personal.canSendStarGift(currentUserID: 44))

        var cases = [personal]
        var value = personal; value.userID = 44; cases.append(value)
        value = personal; value.userID = nil; cases.append(value)
        value = personal; value.isGroup = true; cases.append(value)
        value = personal; value.isChannel = true; cases.append(value)
        value = personal; value.isSecret = true; cases.append(value)
        value = personal; value.isSavedMessages = true; cases.append(value)
        value = personal; value.isBot = true; cases.append(value)
        value = personal; value.membershipStatus = "chatMemberStatusLeft"; cases.append(value)
        XCTAssertTrue(cases.dropFirst().allSatisfy { !$0.canSendStarGift(currentUserID: 44) })
    }

    func testStarGiftCatalogFailureCanBeRetried() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.loadAvailableGifts()
        let firstRequest = try requests.last("getAvailableGifts")
        answer(firstRequest, with: ["@type": "error", "code": 500, "message": "网络不可用"], in: store)
        XCTAssertFalse(store.availableGiftsLoading)
        XCTAssertTrue(store.availableGiftsError?.contains("网络不可用") == true)

        store.loadAvailableGifts()
        XCTAssertEqual(requests.count("getAvailableGifts"), 2)
        let retry = try requests.last("getAvailableGifts")
        answer(retry, with: ["@type": "availableGifts", "gifts": [[
            "@type": "availableGift", "title": "星星", "resale_count": 0,
            "min_resale_star_count": 0,
            "gift": ["@type": "gift", "id": 90, "star_count": 50]
        ]]], in: store)
        XCTAssertNil(store.availableGiftsError)
        XCTAssertEqual(store.availableGifts.map(\.id), [90])
    }

    func testStarGiftEligibilityReasonAndPrivateSendRequest() throws {
        let requests = Requests()
        let store = self.store(requests)
        var eligibilityError: String?
        store.checkCanSendGift(90) { eligibilityError = $0 }
        let eligibilityRequest = try requests.last("canSendGift")
        XCTAssertEqual(eligibilityRequest["gift_id"] as? Int64, 90)
        answer(eligibilityRequest, with: ["@type": "canSendGiftResultFail",
                                          "reason": ["@type": "formattedText", "text": "该礼物已售罄", "entities": []]],
               in: store)
        XCTAssertEqual(eligibilityError, "该礼物已售罄")

        var sendError: String?
        store.sendStarGift(90, to: 45) { sendError = $0 }
        let sendRequest = try requests.last("sendGift")
        XCTAssertEqual(sendRequest["gift_id"] as? Int64, 90)
        let owner = try XCTUnwrap(sendRequest["owner_id"] as? [String: Any])
        XCTAssertEqual(owner["@type"] as? String, "messageSenderUser")
        XCTAssertEqual(owner["user_id"] as? Int64, 45)
        XCTAssertEqual(sendRequest["is_private"] as? Bool, true)
        XCTAssertEqual(sendRequest["pay_for_upgrade"] as? Bool, false)
        let text = try XCTUnwrap(sendRequest["text"] as? [String: Any])
        XCTAssertEqual(text["@type"] as? String, "formattedText")
        XCTAssertEqual(text["text"] as? String, "")
        answer(sendRequest, with: ["@type": "error", "code": 400,
                                  "message": "STARGIFT_USAGE_LIMITED"], in: store)
        XCTAssertEqual(sendError, "发送礼物失败：STARGIFT_USAGE_LIMITED")
    }

    func testGiftGiveawayChecklistPaidMediaAndGroupCallContentParsing() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.openChat(44)
        store.handle(chat(44))
        let party: (Int64) -> [String: Any] = { ["@type": "messageSenderUser", "user_id": $0] }

        store.handle(["@type": "updateNewMessage", "message": contentMessage(1, content: [
            "@type": "messageGift",
            "gift": ["@type": "gift", "id": 90, "star_count": 50, "is_premium": false, "sticker": stickerFixture()],
            "sender_id": party(45), "receiver_id": party(44),
            "text": ["text": "生日快乐"], "unique_gift_number": 123])])
        let gift = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(gift.kind, .gift)
        XCTAssertEqual(gift.gift?.starCount, 50)
        XCTAssertEqual(gift.gift?.uniqueNumber, 123)
        XCTAssertEqual(gift.gift?.note, "生日快乐")
        XCTAssertEqual(gift.gift?.senderUserID, 45)
        XCTAssertEqual(gift.gift?.sticker?.id, 501)

        store.handle(["@type": "updateNewMessage", "message": contentMessage(2, content: [
            "@type": "messageUpgradedGift",
            "gift": ["@type": "upgradedGift", "id": 91, "title": "星光玫瑰", "name": "星光玫瑰", "number": 88,
                     "model": ["@type": "upgradedGiftModel", "sticker": stickerFixture()],
                     "symbol": ["@type": "upgradedGiftSymbol", "sticker": stickerFixture()]],
            "sender_id": party(45), "receiver_id": party(44), "text": ["text": ""]])])
        let upgraded = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(upgraded.kind, .gift)
        XCTAssertEqual(upgraded.gift?.title, "星光玫瑰")
        XCTAssertEqual(upgraded.gift?.uniqueNumber, 88)
        XCTAssertTrue(upgraded.gift?.isUpgraded == true)

        store.handle(["@type": "updateNewMessage", "message": contentMessage(3, content: [
            "@type": "messageGiveaway",
            "parameters": ["@type": "giveawayParameters", "boosted_chat_id": -100101, "additional_chat_ids": [],
                           "winners_selection_date": 1_800_000_000, "only_new_members": true,
                           "has_public_winners": true, "country_codes": [], "prize_description": "三个月 Premium"],
            "winner_count": 3, "prize": ["@type": "giveawayPrizePremium", "month_count": 3],
            "sticker": stickerFixture()])])
        let giveaway = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(giveaway.kind, .giveaway)
        XCTAssertEqual(giveaway.giveaway?.style, .active)
        XCTAssertEqual(giveaway.giveaway?.winnerCount, 3)
        XCTAssertEqual(giveaway.giveaway?.premiumMonths, 3)
        XCTAssertTrue(giveaway.giveaway?.onlyNewMembers == true)
        XCTAssertNotNil(giveaway.giveaway?.selectionDate)

        store.handle(["@type": "updateNewMessage", "message": contentMessage(4, content: [
            "@type": "messageGiveawayWinners", "boosted_chat_id": -100101, "giveaway_message_id": 3,
            "additional_chat_count": 2, "actual_winners_selection_date": 1_700_000_000,
            "only_new_members": false, "was_refunded": true, "prize": ["@type": "giveawayPrizeStars", "star_count": 500],
            "prize_description": "", "winner_count": 2, "winner_user_ids": [45, 46], "unclaimed_prize_count": 1,
            "sticker": stickerFixture()])])
        let winners = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(winners.giveaway?.style, .winners)
        XCTAssertEqual(winners.giveaway?.starCount, 500)
        XCTAssertEqual(winners.giveaway?.winnerUserIDs, [45, 46])
        XCTAssertEqual(winners.giveaway?.additionalChatCount, 2)
        XCTAssertTrue(winners.giveaway?.wasRefunded == true)

        store.handle(["@type": "updateNewMessage", "message": contentMessage(5, content: [
            "@type": "messageChecklist", "list": ["@type": "checklist",
                "title": ["text": "露营准备"],
                "tasks": [["@type": "checklistTask", "id": 1, "text": ["text": "预订营地"],
                           "completed_by": party(45), "completion_date": 1_700_000_000],
                          ["@type": "checklistTask", "id": 2, "text": ["text": "采购食材"],
                           "completed_by": party(0), "completion_date": 0]],
                "others_can_add_tasks": false, "can_add_tasks": false,
                "others_can_mark_tasks_as_done": true, "can_mark_tasks_as_done": true]])])
        let checklist = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(checklist.kind, .checklist)
        XCTAssertEqual(checklist.checklist?.title, "露营准备")
        XCTAssertEqual(checklist.checklist?.completedCount, 1)
        XCTAssertTrue(checklist.checklist?.canMarkTasks == true)

        let paidFile: [String: Any] = ["id": 601, "size": 2_000,
                                       "local": ["path": "", "is_downloading_completed": false]]
        let paidSize: [String: Any] = ["type": "y", "width": 1280, "height": 960, "photo": paidFile]
        store.handle(["@type": "updateNewMessage", "message": contentMessage(6, content: [
            "@type": "messagePaidMedia", "star_count": 25, "show_caption_above_media": false,
            "caption": ["text": "后台花絮"],
            "media": [["@type": "paidMediaPhoto", "video": NSNull(),
                       "photo": ["sizes": [paidSize]]]]])])
        let paid = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(paid.kind, .paidMedia)
        XCTAssertEqual(paid.paidMedia?.starCount, 25)
        XCTAssertEqual(paid.paidMedia?.caption, "后台花絮")
        XCTAssertEqual(paid.paidMedia?.thumbnails.first?.width, 1280)

        store.handle(["@type": "updateNewMessage", "message": contentMessage(7, content: [
            "@type": "messageGroupCall", "unique_id": 9_001, "is_active": true, "was_missed": false,
            "is_video": true, "duration": 0,
            "other_participant_ids": [party(45), party(46)]])])
        let call = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(call.kind, .groupCall)
        XCTAssertEqual(call.groupCall?.participantCount, 2)
        XCTAssertTrue(call.groupCall?.isVideo == true)
    }

    func testFactCheckAndSuggestedPostUpdatesAndActions() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.openChat(44)
        store.handle(chat(44))
        store.handle(["@type": "updateNewMessage", "message": contentMessage(8,
            content: ["@type": "messageText", "text": ["text": "待核查", "entities": []]],
            extra: ["fact_check": ["text": ["text": "旧说明"], "country_code": "CN"],
                    "suggested_post_info": ["@type": "suggestedPostInfo",
                        "price": ["@type": "suggestedPostPriceStar", "star_count": 50],
                        "send_date": 1_700_003_600, "state": ["@type": "suggestedPostStatePending"],
                        "can_be_approved": true, "can_be_declined": true]])])
        var message = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(message.factCheck?.text, "旧说明")
        XCTAssertEqual(message.suggestedPost?.state, .pending)
        XCTAssertEqual(message.suggestedPost?.price, .stars(50))

        store.handle(["@type": "updateMessageFactCheck", "chat_id": 44, "message_id": 8,
                      "fact_check": ["text": ["text": "新说明"], "country_code": "TW"]])
        XCTAssertEqual(store.messages[44]?.last?.factCheck?.text, "新说明")
        store.handle(["@type": "updateMessageSuggestedPostInfo", "chat_id": 44, "message_id": 8,
                      "suggested_post_info": ["@type": "suggestedPostInfo",
                          "price": ["@type": "suggestedPostPriceStar", "star_count": 50],
                          "send_date": 1_700_003_600, "state": ["@type": "suggestedPostStatePending"],
                          "can_be_approved": false, "can_be_declined": true]])
        message = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(message.suggestedPost?.canApprove, false)

        store.handle(["@type": "updateOwnedStarCount", "star_amount": ["@type": "starAmount",
                                                                       "star_count": 320, "nanostar_count": 0]])
        XCTAssertEqual(store.starBalance, 320)

        store.declineSuggestedPost(message, comment: "内容不合适")
        let decline = try requests.last("declineSuggestedPost")
        XCTAssertEqual(decline["comment"] as? String, "内容不合适")
        answer(decline, with: ["@type": "ok"], in: store)
        XCTAssertEqual(store.messages[44]?.last?.suggestedPost?.state, .declined)
        XCTAssertEqual(store.messages[44]?.last?.suggestedPost?.canDecline, false)

        store.handle(["@type": "updateNewMessage", "message": contentMessage(9,
            content: ["@type": "messageText", "text": ["text": "待同意", "entities": []]],
            extra: ["suggested_post_info": ["@type": "suggestedPostInfo",
                "price": ["@type": "suggestedPostPriceGram", "gram_cent_count": 250],
                "send_date": 1_700_003_600, "state": ["@type": "suggestedPostStatePending"],
                "can_be_approved": true, "can_be_declined": false]])])
        let approvable = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(approvable.suggestedPost?.price, .gram(250))
        store.approveSuggestedPost(approvable)
        let approve = try requests.last("approveSuggestedPost")
        XCTAssertEqual(approve["send_date"] as? Int, 0)
        answer(approve, with: ["@type": "ok"], in: store)
        XCTAssertEqual(store.messages[44]?.last?.suggestedPost?.state, .approved)
    }

    func testLiveLocationParseKeepsPeriodExpiryAndHeading() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.openChat(44)
        store.handle(chat(44))
        let now = Int(Date().timeIntervalSince1970)
        store.handle(["@type": "updateNewMessage", "message": contentMessage(20,
            content: ["@type": "messageLiveLocation",
                      "location": ["@type": "liveLocation",
                                   "location": ["@type": "location", "latitude": 31.23, "longitude": 121.47,
                                                "horizontal_accuracy": 0],
                                   "live_period": 3600, "heading": 90, "proximity_alert_radius": 0],
                      "expires_in": 3500],
            extra: ["date": now])])
        let message = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(message.kind, .location)
        XCTAssertEqual(message.location?.isLive, true)
        XCTAssertEqual(message.location?.livePeriod, 3600)
        XCTAssertEqual(message.location?.expiresIn, 3500)
        XCTAssertEqual(message.location?.heading, 90)
        XCTAssertEqual(message.location?.liveExpiresAt(from: message.date)?.timeIntervalSince1970,
                       Double(now + 3600))
    }

    func testLiveLocationStartEditAndStopUseTDlibRequests() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        store.startLiveLocation(latitude: 31.2, longitude: 121.4, period: 900, to: 44)
        XCTAssertTrue(store.startingLiveLocation)
        let permission = try requests.last("canSendMessageToUser")
        answer(permission, with: ["@type": "canSendMessageToUserResultOk"], in: store)
        let send = try requests.last("sendMessage")
        let content = try XCTUnwrap(send["input_message_content"] as? [String: Any])
        XCTAssertEqual(content["@type"] as? String, "inputMessageLiveLocation")
        let live = try XCTUnwrap(content["location"] as? [String: Any])
        XCTAssertEqual(live["live_period"] as? Int, 900)
        let point = try XCTUnwrap(live["location"] as? [String: Any])
        XCTAssertEqual(point["latitude"] as? Double, 31.2)
        XCTAssertEqual((send["options"] as? [String: Any])?["@type"] as? String, "messageSendOptions")

        let now = Date()
        answer(send, with: contentMessage(21, content: liveLocationContent(period: 900, expiresIn: 900),
                                         extra: ["date": Int(now.timeIntervalSince1970), "is_outgoing": true]),
               in: store)
        XCTAssertFalse(store.startingLiveLocation)
        let session = try XCTUnwrap(store.activeLiveLocation)
        XCTAssertEqual(session.chatID, 44)
        XCTAssertEqual(session.messageID, 21)
        XCTAssertEqual(session.livePeriod, 900)
        XCTAssertEqual(store.messages[44]?.last?.location?.isLive, true)

        store.applyLiveLocationFix(latitude: 31.21, longitude: 121.41, force: true)
        let edit = try requests.last("editMessageLiveLocation")
        XCTAssertEqual(edit["chat_id"] as? Int64, 44)
        XCTAssertEqual(edit["message_id"] as? Int64, 21)
        let edited = try XCTUnwrap(edit["location"] as? [String: Any])
        XCTAssertEqual(edited["@type"] as? String, "liveLocation")
        let editedPeriod = try XCTUnwrap(edited["live_period"] as? Int)
        XCTAssertTrue((899...900).contains(editedPeriod), "remaining period was \(editedPeriod)")
        let editedPoint = try XCTUnwrap(edited["location"] as? [String: Any])
        XCTAssertEqual(editedPoint["latitude"] as? Double, 31.21)
        XCTAssertEqual(store.activeLiveLocation?.latitude, 31.21)

        store.stopLiveLocation()
        XCTAssertTrue(store.stoppingLiveLocation)
        let stop = try requests.last("editMessageLiveLocation")
        XCTAssertTrue(stop["location"] is NSNull)
        XCTAssertTrue(stop["reply_markup"] is NSNull)
        answer(stop, with: contentMessage(21, content: [
            "@type": "messageLocation",
            "location": ["@type": "location", "latitude": 31.21, "longitude": 121.41,
                         "horizontal_accuracy": 0]]), in: store)
        XCTAssertNil(store.activeLiveLocation)
        XCTAssertFalse(store.stoppingLiveLocation)
        XCTAssertEqual(store.messages[44]?.last?.location?.isLive, false)
    }

    func testLiveLocationTopicSendCarriesForumTopicAndExpiredShareIsIgnored() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(-100101, group: true))
        store.startLiveLocation(latitude: 30, longitude: 120, period: 3600, to: -100101, topicID: 7)
        let send = try requests.last("sendMessage")
        let topic = try XCTUnwrap(send["topic_id"] as? [String: Any])
        XCTAssertEqual(topic["@type"] as? String, "messageTopicForum")
        XCTAssertEqual(topic["forum_topic_id"] as? Int32, 7)

        let expiredDate = Int(Date().timeIntervalSince1970) - 7200
        answer(send, with: contentMessage(22, content: liveLocationContent(period: 3600, expiresIn: 0),
                                         extra: ["chat_id": -100101, "date": expiredDate,
                                                 "is_outgoing": true]), in: store)
        XCTAssertFalse(store.startingLiveLocation)
        XCTAssertNil(store.activeLiveLocation)
    }

    func testActiveLiveLocationMessagesRestoreAndClearTheSession() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        let now = Int(Date().timeIntervalSince1970)
        let raw = contentMessage(30, content: liveLocationContent(period: 3600, expiresIn: 3600),
                                 extra: ["date": now, "is_outgoing": true])
        store.handle(["@type": "updateActiveLiveLocationMessages", "messages": [raw]])
        XCTAssertEqual(store.activeLiveLocation?.messageID, 30)
        XCTAssertEqual(store.activeLiveLocation?.chatID, 44)
        store.handle(["@type": "updateActiveLiveLocationMessages", "messages": []])
        XCTAssertNil(store.activeLiveLocation)
    }

    func testChecklistToggleSendsTaskIDsAndKeepsOptimisticStateOnSuccess() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.openChat(44)
        store.handle(chat(44))
        store.handle(["@type": "updateNewMessage", "message": contentMessage(10, content: [
            "@type": "messageChecklist", "list": ["@type": "checklist",
                "title": ["text": "清单"],
                "tasks": [["@type": "checklistTask", "id": 2, "text": ["text": "采购"],
                           "completed_by": ["@type": "messageSenderUser", "user_id": 0], "completion_date": 0]],
                "others_can_add_tasks": false, "can_add_tasks": false,
                "others_can_mark_tasks_as_done": true, "can_mark_tasks_as_done": true]])])
        let message = try XCTUnwrap(store.messages[44]?.last)
        store.toggleChecklistTask(2, in: message)
        XCTAssertTrue(store.pendingChecklistTasks.contains("44:10:2"))
        XCTAssertEqual(store.messages[44]?.last?.checklist?.tasks.first?.isCompleted, true)
        let request = try requests.last("markChecklistTasksAsDone")
        XCTAssertEqual(request["marked_as_done_task_ids"] as? [Int], [2])
        XCTAssertEqual(request["marked_as_not_done_task_ids"] as? [Int], [])
        answer(request, with: ["@type": "ok"], in: store)
        XCTAssertFalse(store.pendingChecklistTasks.contains("44:10:2"))
        XCTAssertEqual(store.messages[44]?.last?.checklist?.tasks.first?.isCompleted, true)
    }

    func testMessageEffectsResolveDetailsDedupeAndPlayOnlyInTheActiveChat() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        store.openChat(44)
        store.handle(["@type": "updateAvailableMessageEffects",
                      "reaction_effect_ids": [701, 702, 702],
                      "sticker_effect_ids": [703]])
        XCTAssertEqual(store.availableMessageEffectIDs, [701, 702, 703])
        let details = requests.items.filter { $0.string("@type") == "getMessageEffect" }
        XCTAssertEqual(details.compactMap { $0["effect_id"] as? Int64 }, [701, 702, 703])

        store.handle(["@type": "updateAvailableMessageEffects",
                      "reaction_effect_ids": [701, 702], "sticker_effect_ids": [703]])
        XCTAssertEqual(requests.count("getMessageEffect"), 3)

        answer(details[0], with: effectFixture(701, emoji: "🎉"), in: store)
        answer(details[1], with: effectFixture(702, emoji: "❤️"), in: store)
        XCTAssertEqual(store.availableMessageEffects.map(\.emoji), ["🎉", "❤️"])
        XCTAssertEqual(store.availableMessageEffects.first?.staticIcon?.id, 503)
        XCTAssertEqual(store.availableMessageEffects.first?.staticIcon?.thumbnailFileID, 502)

        store.handle(["@type": "updateNewMessage", "message": contentMessage(40, content: [
            "@type": "messageText", "text": ["@type": "formattedText", "text": "上线", "entities": []]],
            extra: ["effect_id": 701])])
        XCTAssertEqual(store.messages[44]?.last?.effectID, 701)
        XCTAssertEqual(store.activeMessageEffect?.chatID, 44)
        XCTAssertEqual(store.activeMessageEffect?.effect.id, 701)
        store.dismissMessageEffect()
        XCTAssertNil(store.activeMessageEffect)

        store.handle(["@type": "updateNewMessage", "message": contentMessage(41, content: [
            "@type": "messageText", "text": ["@type": "formattedText", "text": "别处", "entities": []]],
            extra: ["chat_id": 45, "effect_id": 702])])
        XCTAssertNil(store.activeMessageEffect)

        store.handle(["@type": "updateMessageSendSucceeded",
                      "message": contentMessage(42, content: [
                        "@type": "messageText", "text": ["@type": "formattedText", "text": "上线了", "entities": []]],
                        extra: ["effect_id": 701, "is_outgoing": true]),
                      "old_message_id": 41])
        let outgoingPlayback = try XCTUnwrap(store.activeMessageEffect)
        XCTAssertEqual(outgoingPlayback.chatID, 44)
        XCTAssertEqual(outgoingPlayback.effect.id, 701)

        // The same effect message delivered through both updates must play once.
        store.handle(["@type": "updateNewMessage", "message": contentMessage(42, content: [
            "@type": "messageText", "text": ["@type": "formattedText", "text": "上线了", "entities": []]],
            extra: ["effect_id": 701, "is_outgoing": true])])
        XCTAssertEqual(store.activeMessageEffect?.id, outgoingPlayback.id)
        store.dismissMessageEffect()
    }

    func testMessageEffectPremiumFlagAndSendOption() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        store.handle(["@type": "updateAvailableMessageEffects",
                      "reaction_effect_ids": [703], "sticker_effect_ids": []])
        let detail = try requests.last("getMessageEffect")
        answer(detail, with: effectFixture(703, emoji: "⭐", premium: true), in: store)
        XCTAssertEqual(store.availableMessageEffects.first?.needsPremium, true)

        var options = MessageSendOptions.immediate
        options.effectID = 703
        store.sendText("生日快乐", to: 44, options: options)
        let firstPermission = try requests.last("canSendMessageToUser")
        answer(firstPermission, with: ["@type": "canSendMessageToUserResultOk"], in: store)
        let send = try requests.last("sendMessage")
        let tdlib = try XCTUnwrap(send["options"] as? [String: Any])
        XCTAssertEqual(tdlib["effect_id"] as? Int64, 703)
        answer(send, with: message(801, chatID: 44, text: "生日快乐"), in: store)

        store.sendText("普通消息", to: 44)
        answer(try requests.last("canSendMessageToUser"),
               with: ["@type": "canSendMessageToUserResultOk"], in: store)
        let plain = try requests.last("sendMessage")
        XCTAssertNil((plain["options"] as? [String: Any])?["effect_id"])
        answer(plain, with: message(802, chatID: 44, text: "普通消息"), in: store)
    }

    func testPrivateUserTextChecksPermissionAndSendsFreeMessages() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        var sent: Bool?

        store.sendText("你好", to: 44) { sent = $0 }
        let permission = try requests.last("canSendMessageToUser")
        XCTAssertEqual(permission["user_id"] as? Int64, 44)
        XCTAssertEqual(permission["only_local"] as? Bool, false)
        XCTAssertEqual(requests.count("sendMessage"), 0)

        answer(permission, with: ["@type": "canSendMessageToUserResultOk"], in: store)
        let send = try requests.last("sendMessage")
        XCTAssertNil(send.object("options")["paid_message_star_count"])
        XCTAssertEqual(send.object("input_message_content").bool("clear_draft"), true)
        answer(send, with: message(803, chatID: 44, text: "你好"), in: store)
        XCTAssertEqual(sent, true)
    }

    func testPrivateUserTextConfirmsAndRechecksChangedStarPrice() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        var sent: Bool?

        store.sendText("付费消息", to: 44) { sent = $0 }
        answer(try requests.last("canSendMessageToUser"), with: [
            "@type": "canSendMessageToUserResultUserHasPaidMessages",
            "outgoing_paid_message_star_count": 8
        ], in: store)
        XCTAssertEqual(store.paidMessageConfirmation?.starCount, 8)
        XCTAssertEqual(requests.count("sendMessage"), 0)

        store.confirmPaidMessage()
        let recheck = try requests.last("canSendMessageToUser")
        answer(recheck, with: [
            "@type": "canSendMessageToUserResultUserHasPaidMessages",
            "outgoing_paid_message_star_count": 10
        ], in: store)
        XCTAssertEqual(store.paidMessageConfirmation?.starCount, 10)
        XCTAssertEqual(requests.count("sendMessage"), 0)

        store.confirmPaidMessage()
        answer(try requests.last("canSendMessageToUser"), with: [
            "@type": "canSendMessageToUserResultUserHasPaidMessages",
            "outgoing_paid_message_star_count": 10
        ], in: store)
        let send = try requests.last("sendMessage")
        XCTAssertEqual(send.object("options").int64("paid_message_star_count"), 10)
        answer(send, with: message(804, chatID: 44, text: "付费消息"), in: store)
        XCTAssertEqual(sent, true)
        XCTAssertNil(store.paidMessageConfirmation)
    }

    func testPrivateUserTextCancellationAndPermissionFailureDoNotSend() throws {
        let canceledRequests = Requests()
        let canceledStore = self.store(canceledRequests)
        canceledStore.handle(chat(44))
        var canceledResult: Bool?
        canceledStore.sendText("取消这条", to: 44) { canceledResult = $0 }
        answer(try canceledRequests.last("canSendMessageToUser"), with: [
            "@type": "canSendMessageToUserResultUserHasPaidMessages",
            "outgoing_paid_message_star_count": 3
        ], in: canceledStore)
        canceledStore.cancelPaidMessage()
        XCTAssertEqual(canceledResult, false)
        XCTAssertEqual(canceledRequests.count("sendMessage"), 0)

        let deniedRequests = Requests()
        let deniedStore = self.store(deniedRequests)
        deniedStore.handle(chat(44))
        var deniedResult: Bool?
        deniedStore.sendText("无法发送", to: 44) { deniedResult = $0 }
        answer(try deniedRequests.last("canSendMessageToUser"), with: [
            "@type": "canSendMessageToUserResultUserRestrictsNewChats"
        ], in: deniedStore)
        XCTAssertEqual(deniedResult, false)
        XCTAssertTrue(deniedStore.errorMessage.contains("限制了新私聊"))
        XCTAssertEqual(deniedRequests.count("sendMessage"), 0)
    }

    func testServerPaymentRequiredErrorRequestsConfirmationBeforeResendingText() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        var sent: Bool?
        store.sendText("服务端要求付费", to: 44) { sent = $0 }
        answer(try requests.last("canSendMessageToUser"),
               with: ["@type": "canSendMessageToUserResultOk"], in: store)
        let initialSend = try requests.last("sendMessage")
        answer(initialSend, with: ["@type": "error", "code": 400,
                                   "message": "ALLOW_PAYMENT_REQUIRED_4"], in: store)
        XCTAssertEqual(store.paidMessageConfirmation?.starCount, 4)
        XCTAssertEqual(sent, nil)

        store.confirmPaidMessage()
        answer(try requests.last("canSendMessageToUser"), with: [
            "@type": "canSendMessageToUserResultUserHasPaidMessages",
            "outgoing_paid_message_star_count": 4
        ], in: store)
        let paidSend = try requests.last("sendMessage")
        XCTAssertEqual(paidSend.object("options").int64("paid_message_star_count"), 4)
        answer(paidSend, with: message(805, chatID: 44, text: "服务端要求付费"), in: store)
        XCTAssertEqual(sent, true)
    }

    func testFailedMessageParsesRequiredPaidStarsAndPaidRetryRequest() throws {
        var raw = message(806, chatID: 44, text: "待重试")
        raw["sending_state"] = ["@type": "messageSendingStateFailed", "can_retry": true,
                                "required_paid_message_star_count": 6]
        let parsed = try XCTUnwrap(MessageItem.parse(raw))
        XCTAssertEqual(parsed.requiredPaidMessageStarCount, 6)
        XCTAssertTrue(parsed.canRetry)

        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        store.handle(["@type": "updateNewMessage", "message": raw])
        store.retryMessage(806, in: 44)
        answer(try requests.last("canSendMessageToUser"), with: [
            "@type": "canSendMessageToUserResultUserHasPaidMessages",
            "outgoing_paid_message_star_count": 6
        ], in: store)
        XCTAssertEqual(store.paidMessageConfirmation?.starCount, 6)
        XCTAssertEqual(requests.count("resendMessages"), 0)

        store.confirmPaidMessage()
        answer(try requests.last("canSendMessageToUser"), with: [
            "@type": "canSendMessageToUserResultUserHasPaidMessages",
            "outgoing_paid_message_star_count": 6
        ], in: store)
        let retry = try requests.last("resendMessages")
        XCTAssertEqual(retry["message_ids"] as? [Int64], [806])
        XCTAssertEqual(retry["paid_message_star_count"] as? Int64, 6)
        answer(retry, with: ["@type": "messages", "total_count": 1,
                             "messages": [message(807, chatID: 44, text: "待重试")]], in: store)
        XCTAssertNil(store.paidMessageConfirmation)
        XCTAssertTrue(store.errorMessage.isEmpty)
    }

    func testPaidSendFailureUpdateDoesNotLeaveStaleErrorAfterCancel() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        store.sendText("需要付费的消息", to: 44)
        answer(try requests.last("canSendMessageToUser"),
               with: ["@type": "canSendMessageToUserResultOk"], in: store)
        let send = try requests.last("sendMessage")
        answer(send, with: ["@type": "error", "code": 400,
                            "message": "ALLOW_PAYMENT_REQUIRED_4"], in: store)
        XCTAssertEqual(store.paidMessageConfirmation?.starCount, 4)

        var failed = message(809, chatID: 44, text: "需要付费的消息")
        failed["sending_state"] = ["@type": "messageSendingStateFailed", "can_retry": true,
                                    "required_paid_message_star_count": 4]
        store.handle(["@type": "updateMessageSendFailed", "old_message_id": 809,
                      "message": failed,
                      "error": ["@type": "error", "code": 400,
                                "message": "ALLOW_PAYMENT_REQUIRED_4"]])
        XCTAssertTrue(store.errorMessage.isEmpty)

        store.cancelPaidMessage()
        XCTAssertNil(store.paidMessageConfirmation)
        XCTAssertTrue(store.errorMessage.isEmpty)
    }

    func testRetryFailureResponseDoesNotFinishAsSuccess() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        var raw = message(808, chatID: 44, text: "重试失败")
        raw["sending_state"] = ["@type": "messageSendingStateFailed", "can_retry": true]
        store.handle(["@type": "updateNewMessage", "message": raw])
        store.retryMessage(808, in: 44)
        answer(try requests.last("canSendMessageToUser"),
               with: ["@type": "canSendMessageToUserResultOk"], in: store)
        let retry = try requests.last("resendMessages")
        var failed = message(808, chatID: 44, text: "重试失败")
        failed["sending_state"] = ["@type": "messageSendingStateFailed", "can_retry": true,
                                   "error": ["@type": "error", "code": 400, "message": "MESSAGE_NOT_MODIFIED"]]
        answer(retry, with: ["@type": "messages", "total_count": 1, "messages": [failed]], in: store)
        XCTAssertTrue(store.errorMessage.contains("MESSAGE_NOT_MODIFIED"))
    }

    func testForumTopicTextCarriesEffectAndKeepsTopic() throws {
        let requests = Requests()
        let store = self.store(requests)
        let key = ForumTopicKey(chatID: 77, topicID: 9)
        store.sendForumTopicText("话题特效", key: key, effectID: 701)
        let send = try requests.last("sendMessage")
        XCTAssertEqual(send.object("topic_id").string("@type"), "messageTopicForum")
        XCTAssertEqual(send.object("topic_id").int("forum_topic_id"), 9)
        XCTAssertEqual(send.object("options").int64("effect_id"), 701)
        XCTAssertEqual(send.object("input_message_content").object("text").string("text"), "话题特效")

        store.sendForumTopicText("普通话题消息", key: key)
        let plain = try requests.last("sendMessage")
        XCTAssertNil(plain.object("options")["effect_id"])
        XCTAssertEqual(plain.object("topic_id").int("forum_topic_id"), 9)
    }

    func testSelfDestructAndRestrictionFieldsParse() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.openChat(44)
        store.handle(chat(44))
        store.handle(["@type": "updateNewMessage", "message": contentMessage(50, content: [
            "@type": "messageText", "text": ["@type": "formattedText", "text": "倒计时", "entities": []]],
            extra: ["self_destruct_type": ["@type": "messageSelfDestructTypeTimer",
                                           "self_destruct_time": 60],
                    "self_destruct_in": 45.0,
                    "restriction_info": ["@type": "restrictionInfo",
                                         "restriction_reason": "版权限制",
                                         "has_sensitive_content": true]])])
        let timer = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(timer.selfDestruct, .timer(seconds: 60))
        XCTAssertEqual(timer.selfDestructIn, 45)
        let deadline = try XCTUnwrap(timer.selfDestructDeadline)
        XCTAssertEqual(deadline.timeIntervalSinceNow, 45, accuracy: 5)
        XCTAssertEqual(timer.restriction?.reason, "版权限制")
        XCTAssertEqual(timer.restriction?.hasSensitiveContent, true)
        XCTAssertEqual(timer.restriction?.label, "版权限制")

        store.handle(["@type": "updateNewMessage", "message": contentMessage(51, content: [
            "@type": "messageText", "text": ["@type": "formattedText", "text": "阅后即焚", "entities": []]],
            extra: ["self_destruct_type": ["@type": "messageSelfDestructTypeImmediately"],
                    "restriction_info": ["@type": "restrictionInfo",
                                         "restriction_reason": "",
                                         "has_sensitive_content": true]])])
        let immediate = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(immediate.selfDestruct, .immediately)
        XCTAssertNil(immediate.selfDestructDeadline)
        XCTAssertEqual(immediate.restriction?.label, "该消息包含敏感内容")

        store.handle(["@type": "updateNewMessage", "message": contentMessage(52, content: [
            "@type": "messageText", "text": ["@type": "formattedText", "text": "普通", "entities": []]])])
        let plain = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertNil(plain.selfDestruct)
        XCTAssertNil(plain.restriction)
    }

    func testEphemeralContentReplacesRegularContentAndUpdates() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.openChat(44)
        store.handle(chat(44))
        let ephemeral: (String, Bool) -> [String: Any] = { text, canSave in
            ["@type": "ephemeralMessageContent", "can_be_saved": canSave, "has_timestamped_media": false,
             "content": ["@type": "messageText",
                         "text": ["@type": "formattedText", "text": text, "entities": []]],
             "reply_markup": ["@type": "replyMarkupNone"]]
        }
        store.handle(["@type": "updateNewMessage", "message": contentMessage(60, content: [
            "@type": "messageText", "text": ["@type": "formattedText", "text": "常规内容", "entities": []]],
            extra: ["ephemeral_content": ephemeral("仅你可见", false)])])
        let initial = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(initial.text, "仅你可见")
        XCTAssertTrue(initial.hasEphemeralContent)
        XCTAssertFalse(initial.canBeSaved)

        store.handle(["@type": "updateMessageEphemeralContent", "chat_id": 44, "message_id": 60,
                      "ephemeral_content": ephemeral("更新后的临时内容", true)])
        let updated = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(updated.text, "更新后的临时内容")
        XCTAssertTrue(updated.hasEphemeralContent)
        XCTAssertTrue(updated.canBeSaved)

        store.handle(["@type": "updateMessageEphemeralContent", "chat_id": 44, "message_id": 60,
                      "ephemeral_content": NSNull()])
        let restored = try XCTUnwrap(store.messages[44]?.last)
        XCTAssertEqual(restored.text, "常规内容")
        XCTAssertFalse(restored.hasEphemeralContent)
        XCTAssertTrue(restored.canBeSaved)
    }

    func testStorageStatisticsLoadsChatBreakdownAndKeepsAggregateInTypeTotals() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        store.loadStorageStatistics()

        let request = try requests.last("getStorageStatistics")
        XCTAssertEqual(request.int("chat_limit"), 100)
        answer(request, with: ["@type": "storageStatistics", "size": 48, "count": 8,
            "by_chat": [
                ["chat_id": 44, "size": 30, "count": 5, "by_file_type": [
                    ["file_type": ["@type": "fileTypePhoto"], "size": 20, "count": 2],
                    ["file_type": ["@type": "fileTypeDocument"], "size": 10, "count": 3]]],
                ["chat_id": 77, "size": 8, "count": 1, "by_file_type": [
                    ["file_type": ["@type": "fileTypeVideo"], "size": 8, "count": 1]]],
                ["chat_id": 0, "size": 10, "count": 2, "by_file_type": [
                    ["file_type": ["@type": "fileTypePhoto"], "size": 5, "count": 1],
                    ["file_type": ["@type": "fileTypeVoiceNote"], "size": 5, "count": 1]]]]], in: store)

        XCTAssertEqual(store.storageChatStats.map(\.id), [44, 77])
        XCTAssertEqual(store.storageChatStats.first?.size, 30)
        XCTAssertEqual(store.storageChatStats.first?.byFileType.map(\.id), ["fileTypePhoto", "fileTypeDocument"])
        XCTAssertEqual(store.storageStats.first(where: { $0.id == "fileTypePhoto" })?.size, 25)
        XCTAssertEqual(store.storageTotalSize, 48)
        XCTAssertFalse(requests.items.contains {
            $0["@type"] as? String == "getChat" && $0.int64("chat_id") == 44
        })
        XCTAssertTrue(requests.items.contains {
            $0["@type"] as? String == "getChat" && $0.int64("chat_id") == 77
        })
    }

    func testChatAndGlobalStorageCleanupAcceptStorageStatisticsResponses() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        store.loadStorageStatistics()
        answer(try requests.last("getStorageStatistics"), with: ["@type": "storageStatistics", "size": 30, "count": 5,
            "by_chat": [["chat_id": 44, "size": 30, "count": 5, "by_file_type": [
                ["file_type": ["@type": "fileTypePhoto"], "size": 20, "count": 2],
                ["file_type": ["@type": "fileTypeDocument"], "size": 10, "count": 3]]]]], in: store)

        store.clearChatCache(44)
        let chatClear = try requests.last("optimizeStorage")
        XCTAssertEqual(chatClear.int("ttl"), 0)
        XCTAssertEqual(chatClear["chat_ids"] as? [Int64], [44])
        let fileTypes = (chatClear["file_types"] as? [[String: Any]] ?? []).map { $0.string("@type") }.sorted()
        XCTAssertEqual(fileTypes, ["fileTypeDocument", "fileTypePhoto"])
        XCTAssertEqual(store.clearingStorageChatID, 44)
        answer(chatClear, with: ["@type": "storageStatistics", "size": 0, "count": 0, "by_chat": []], in: store)
        XCTAssertNil(store.clearingStorageChatID)
        XCTAssertEqual(store.storageTotalSize, 0)

        store.clearCache()
        let globalClear = try requests.last("optimizeStorage")
        XCTAssertEqual(globalClear["chat_ids"] as? [Int64], [])
        XCTAssertEqual(globalClear.int("chat_limit"), 100)
        XCTAssertTrue(store.clearingStorage)
        answer(globalClear, with: ["@type": "storageStatistics", "size": 12, "count": 1,
                                  "by_chat": [["chat_id": 44, "size": 12, "count": 1, "by_file_type": [
                                    ["file_type": ["@type": "fileTypePhoto"], "size": 12, "count": 1]]]]], in: store)
        XCTAssertFalse(store.clearingStorage)
        XCTAssertEqual(store.storageTotalSize, 12)
        XCTAssertEqual(requests.count("getStorageStatistics"), 1)
    }

    func testStorageCleanupErrorsReleaseBusyState() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(44))
        store.loadStorageStatistics()
        answer(try requests.last("getStorageStatistics"), with: ["@type": "storageStatistics", "size": 5, "count": 1,
            "by_chat": [["chat_id": 44, "size": 5, "count": 1, "by_file_type": [
                ["file_type": ["@type": "fileTypePhoto"], "size": 5, "count": 1]]]]], in: store)

        store.clearChatCache(44)
        let chatClear = try requests.last("optimizeStorage")
        var chatError: [String: Any] = ["@type": "error", "message": "缓存清理失败"]
        chatError["@extra"] = chatClear["@extra"]
        store.handle(chatError)
        XCTAssertNil(store.clearingStorageChatID)

        store.clearCache()
        let globalClear = try requests.last("optimizeStorage")
        var globalError: [String: Any] = ["@type": "error", "message": "缓存清理失败"]
        globalError["@extra"] = globalClear["@extra"]
        store.handle(globalError)
        XCTAssertFalse(store.clearingStorage)
    }

    func testPaidMediaEligibilityRejectsPurchaseAndDeduplicatesRepeatedTaps() throws {
        let requests = Requests()
        let store = self.store(requests)
        let message = try addLockedPaidMedia(store, requests: requests)

        store.unlockPaidMedia(message)
        store.unlockPaidMedia(message)
        XCTAssertEqual(requests.count("getMessageProperties"), 1)
        XCTAssertTrue(store.isUnlockingPaidMedia(message))

        answer(try requests.last("getMessageProperties"), with: [
            "@type": "messageProperties", "can_be_paid": false
        ], in: store)

        XCTAssertEqual(requests.count("getPaymentForm"), 0)
        XCTAssertEqual(requests.count("sendPaymentForm"), 0)
        XCTAssertNil(store.paidMediaConfirmation)
        XCTAssertFalse(store.isUnlockingPaidMedia(message))
        XCTAssertEqual(store.errorMessage, "这条消息目前无法购买")
    }

    func testPaidMediaUsesServerStarsPriceAndCancelDoesNotSubmitPayment() throws {
        let requests = Requests()
        let store = self.store(requests)
        let message = try addLockedPaidMedia(store, requests: requests)
        XCTAssertEqual(message.paidMedia?.starCount, 99)

        store.unlockPaidMedia(message)
        answer(try requests.last("getMessageProperties"), with: [
            "@type": "messageProperties", "can_be_paid": true
        ], in: store)
        answer(try requests.last("getPaymentForm"), with: starsPaymentForm(702, stars: 13), in: store)

        XCTAssertEqual(store.paidMediaConfirmation?.starCount, 13)
        store.cancelPaidMediaUnlock()
        store.confirmPaidMediaUnlock()

        XCTAssertNil(store.paidMediaConfirmation)
        XCTAssertFalse(store.isUnlockingPaidMedia(message))
        XCTAssertEqual(requests.count("getMessageProperties"), 1)
        XCTAssertEqual(requests.count("sendPaymentForm"), 0)
    }

    func testPaidMediaRejectsUnsupportedAndInvalidPaymentForms() throws {
        let formResponses: [[String: Any]] = [
            ["@type": "paymentForm", "id": 703,
             "type": ["@type": "paymentFormTypeRegular"]],
            ["@type": "paymentForm", "id": 704,
             "type": ["@type": "paymentFormTypeStars", "star_count": 0]]
        ]

        for (index, response) in formResponses.enumerated() {
            let requests = Requests()
            let store = self.store(requests)
            let message = try addLockedPaidMedia(store, requests: requests, id: 910 + Int64(index))
            store.unlockPaidMedia(message)
            answer(try requests.last("getMessageProperties"), with: [
                "@type": "messageProperties", "can_be_paid": true
            ], in: store)
            answer(try requests.last("getPaymentForm"), with: response, in: store)

            XCTAssertNil(store.paidMediaConfirmation)
            XCTAssertFalse(store.isUnlockingPaidMedia(message))
            XCTAssertEqual(requests.count("sendPaymentForm"), 0)
            XCTAssertFalse(store.errorMessage.isEmpty)
        }
    }

    func testPaidMediaPriceChangeRequiresFreshConfirmationAtNewAmount() throws {
        let requests = Requests()
        let store = self.store(requests)
        let message = try addLockedPaidMedia(store, requests: requests, id: 920)

        store.unlockPaidMedia(message)
        answer(try requests.last("getMessageProperties"), with: [
            "@type": "messageProperties", "can_be_paid": true
        ], in: store)
        answer(try requests.last("getPaymentForm"), with: starsPaymentForm(705, stars: 5), in: store)
        XCTAssertEqual(store.paidMediaConfirmation?.starCount, 5)

        store.confirmPaidMediaUnlock()
        answer(try requests.last("getMessageProperties"), with: [
            "@type": "messageProperties", "can_be_paid": true
        ], in: store)
        answer(try requests.last("getPaymentForm"), with: starsPaymentForm(706, stars: 8), in: store)
        XCTAssertEqual(store.paidMediaConfirmation?.starCount, 8)
        XCTAssertEqual(requests.count("sendPaymentForm"), 0)

        store.confirmPaidMediaUnlock()
        answer(try requests.last("getMessageProperties"), with: [
            "@type": "messageProperties", "can_be_paid": true
        ], in: store)
        answer(try requests.last("getPaymentForm"), with: starsPaymentForm(707, stars: 8), in: store)

        let payment = try requests.last("sendPaymentForm")
        XCTAssertEqual(payment.int64("payment_form_id"), 707)
        XCTAssertEqual(payment.object("input_invoice").string("@type"), "inputInvoiceMessage")
        XCTAssertEqual(payment.object("input_invoice").int64("chat_id"), 44)
        XCTAssertEqual(payment.object("input_invoice").int64("message_id"), 920)
        XCTAssertTrue(payment["credentials"] is NSNull)
        XCTAssertEqual(payment.int("tip_amount"), 0)
    }

    func testPaidMediaPaymentErrorsAndVerificationDoNotRefreshMessage() throws {
        let results: [[String: Any]] = [
            ["@type": "error", "code": 400, "message": "PAYMENT_FAILED"],
            ["@type": "paymentResult", "success": false, "verification_url": "https://verify.example/pay"]
        ]

        for (index, result) in results.enumerated() {
            let requests = Requests()
            let store = self.store(requests)
            let message = try addLockedPaidMedia(store, requests: requests, id: 930 + Int64(index))
            let payment = try beginPaidMediaPayment(store, requests: requests, message: message)
            answer(payment, with: result, in: store)

            XCTAssertEqual(requests.count("sendPaymentForm"), 1)
            XCTAssertEqual(requests.count("getMessage"), 0)
            XCTAssertNil(store.paidMediaConfirmation)
            XCTAssertFalse(store.isUnlockingPaidMedia(message))
            XCTAssertFalse(store.errorMessage.isEmpty)
            if index == 1 { XCTAssertTrue(store.errorMessage.contains("https://verify.example/pay")) }
        }
    }

    func testPaidMediaSuccessfulPurchaseRefreshRetryDoesNotChargeTwiceAndDownloadsPhoto() throws {
        let requests = Requests()
        let store = self.store(requests)
        let locked = try addLockedPaidMedia(store, requests: requests, id: 940)
        let payment = try beginPaidMediaPayment(store, requests: requests, message: locked)
        answer(payment, with: ["@type": "paymentResult", "success": true, "verification_url": ""], in: store)

        let failedRefresh = try requests.last("getMessage")
        answer(failedRefresh, with: ["@type": "error", "code": 500, "message": "TEMPORARY_FAILURE"], in: store)
        XCTAssertEqual(requests.count("sendPaymentForm"), 1)
        XCTAssertTrue(store.errorMessage.contains("不会重复扣费"))

        store.unlockPaidMedia(locked)
        let retryRefresh = try requests.last("getMessage")
        XCTAssertEqual(requests.count("getMessage"), 2)
        XCTAssertEqual(requests.count("sendPaymentForm"), 1)
        answer(retryRefresh, with: paidMediaMessage(940, media: [paidPhoto(602)]), in: store)

        let unlocked = try XCTUnwrap(store.message(940, in: 44))
        XCTAssertFalse(try XCTUnwrap(unlocked.paidMedia).isLocked)
        let photoDownload = try XCTUnwrap(requests.items.first {
            $0.string("@type") == "downloadFile" && $0.int64("file_id") == 602
        })
        XCTAssertEqual(photoDownload.int("priority"), 16)

        let localPath = "/tmp/wegram-paid-photo.jpg"
        store.handle(["@type": "updateFile", "file": paidMediaFile(602, path: localPath, completed: true)])
        XCTAssertEqual(store.message(940, in: 44)?.paidMedia?.thumbnails.first?.mediaPath, localPath)
        XCTAssertEqual(store.localPath(for: 602, fallback: store.message(940, in: 44)?.paidMedia?.thumbnails.first?.mediaPath),
                       localPath)

        store.unlockPaidMedia(unlocked)
        XCTAssertEqual(requests.count("sendPaymentForm"), 1)
        XCTAssertEqual(requests.count("getMessage"), 2)
    }

    func testUnlockedPaidVideoDownloadsOnlyWhenRequestedAndUpdatesPath() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.openChat(44)
        let raw = paidMediaMessage(950, media: [paidVideo(612, coverID: 611)])
        answer(try requests.last("getChatHistory"), with: ["@type": "messages", "messages": [raw]], in: store)
        store.updateHistoryViewport(ChatHistoryViewport(position: .init(messageID: 950, offset: 0), visibleMessageIDs: [950],
            atLatest: true, nearOlder: false, nearNewer: false, settled: true), in: 44)
        let message = try XCTUnwrap(store.message(950, in: 44))
        let item = try XCTUnwrap(message.paidMedia?.thumbnails.first)

        XCTAssertFalse(requests.items.contains {
            $0.string("@type") == "downloadFile" && $0.int64("file_id") == 612
        })
        XCTAssertTrue(requests.items.contains {
            $0.string("@type") == "downloadFile" && $0.int64("file_id") == 611
        }, "The video cover can load without downloading the video payload")

        store.downloadPaidMediaVideo(item, in: message)
        XCTAssertEqual(try requests.last("downloadFile").int64("file_id"), 612)

        let localPath = "/tmp/wegram-paid-video.mp4"
        store.handle(["@type": "updateFile", "file": paidMediaFile(612, path: localPath, completed: true)])
        XCTAssertEqual(store.message(950, in: 44)?.paidMedia?.thumbnails.first?.mediaPath, localPath)
    }
}

// Only a phone request made in this process may advance to code entry.
// Once there, the displayed number comes from TDLib, not transient SwiftUI input.
extension AdaptationFlowTests {
    func testLoginCodeUsesTDLibPhoneNumberDuringCurrentLaunch() {
        let requests = Requests()
        let subject = store(requests)
        subject.stage = .phone
        subject.submitPhone(countryCode: "+1", phone: "2025550123")
        subject.handle(["@type": "updateAuthorizationState", "authorization_state": [
            "@type": "authorizationStateWaitCode", "code_info": [
                "phone_number": "+12025550123",
                "type": ["@type": "authenticationCodeTypeTelegramMessage"]]]])
        XCTAssertEqual(subject.stage, .code)
        XCTAssertEqual(subject.loginPhoneNumber, "+12025550123")
        XCTAssertTrue(subject.codeDeliveryMessage.contains("已登录的 Telegram"))
        XCTAssertEqual(requests.count("setAuthenticationPhoneNumber"), 1)

        subject.errorMessage = "PHONE_CODE_INVALID"
        subject.useAnotherPhoneNumber()
        XCTAssertEqual(subject.stage, .phone)
        XCTAssertTrue(subject.errorMessage.isEmpty)
        XCTAssertTrue(subject.codeDeliveryMessage.isEmpty)
        XCTAssertEqual(requests.count("logOut"), 0)
        XCTAssertEqual(requests.count("close"), 0)
    }

    func testLoginPhoneCorrectionReplacesOriginalNumberAndCanRetry() throws {
        let requests = Requests()
        let subject = store(requests)
        subject.stage = .phone
        subject.submitPhone(countryCode: "+1", phone: "202 555 0123")
        XCTAssertEqual(subject.loginPhoneNumber, "+12025550123")
        XCTAssertTrue(subject.phoneRequestPending)
        subject.handle(["@type": "updateAuthorizationState", "authorization_state": [
            "@type": "authorizationStateWaitCode", "code_info": [
                "phone_number": "+12025550123", "type": ["@type": "authenticationCodeTypeSms"]]]])
        XCTAssertFalse(subject.phoneRequestPending)
        subject.useAnotherPhoneNumber()
        subject.submitPhone(countryCode: "+1", phone: "202-555-0145")
        let corrected = try requests.last("setAuthenticationPhoneNumber")
        XCTAssertEqual(corrected["phone_number"] as? String, "+12025550145")
        XCTAssertEqual(subject.loginPhoneNumber, "+12025550145")
        subject.submitPhone(countryCode: "+1", phone: "2025550199")
        XCTAssertEqual(requests.count("setAuthenticationPhoneNumber"), 2)
        subject.handle(["@type": "error", "code": 400, "message": "PHONE_NUMBER_INVALID"])
        XCTAssertFalse(subject.phoneRequestPending)
        XCTAssertEqual(subject.stage, .phone)
        subject.submitPhone(countryCode: "+1", phone: "2025550145")
        XCTAssertEqual(requests.count("setAuthenticationPhoneNumber"), 3)
        XCTAssertEqual(requests.count("logOut"), 0)
        XCTAssertEqual(requests.count("close"), 0)
    }

    func testLoginCodePhoneNumberIsRestoredForEveryDeliveryChannel() {
        for kind in ["authenticationCodeTypeTelegramMessage", "authenticationCodeTypeSms",
                     "authenticationCodeTypeCall", "authenticationCodeTypeMissedCall"] {
            let requests = Requests()
            let subject = store(requests)
            subject.stage = .phone
            subject.submitPhone(countryCode: "+1", phone: "2025550145")
            subject.handle(["@type": "updateAuthorizationState", "authorization_state": [
                "@type": "authorizationStateWaitCode", "code_info": [
                    "phone_number": "+12025550145", "type": ["@type": kind]]]])
            XCTAssertEqual(subject.stage, .code, kind)
            XCTAssertEqual(subject.loginPhoneNumber, "+12025550145", kind)
            XCTAssertFalse(subject.codeDeliveryMessage.isEmpty, kind)
            subject.useAnotherPhoneNumber()
            XCTAssertEqual(subject.stage, .phone, kind)
            XCTAssertEqual(requests.count("setAuthenticationPhoneNumber"), 1, kind)
            XCTAssertEqual(requests.count("logOut"), 0, kind)
            XCTAssertEqual(requests.count("close"), 0, kind)
        }
    }

    func testLoginChangeNumberCannotLeaveAnAuthorizedOrUnrelatedStage() {
        for stage: LoginStage in [.ready, .loading, .credentials, .password, .qrCode] {
            let requests = Requests()
            let subject = store(requests)
            subject.stage = stage
            subject.useAnotherPhoneNumber()
            XCTAssertEqual(subject.stage, stage)
            XCTAssertTrue(requests.items.isEmpty)
        }
    }

    func testLoginPremiumChangeNumberKeepsExistingRecoveryPath() {
        let requests = Requests()
        let subject = store(requests)
        subject.stage = .premiumRequired
        subject.premiumLoginDays = 30
        subject.premiumLoginSupportEmail = "support@example.com"
        subject.premiumLoginSupportSubject = "Premium login"
        subject.useAnotherPhoneNumber()
        XCTAssertEqual(subject.stage, .phone)
        XCTAssertEqual(subject.premiumLoginDays, 0)
        XCTAssertTrue(subject.premiumLoginSupportEmail.isEmpty)
        XCTAssertTrue(subject.premiumLoginSupportSubject.isEmpty)
        XCTAssertTrue(requests.items.isEmpty)
    }
}

// Source-only regression coverage for the 2026-10-23 changes; not run this round.
extension AdaptationFlowTests {
    func testColdLaunchIgnoresRestoredCodeUntilNewPhoneSubmission() {
        let requests = Requests()
        let subject = store(requests)
        subject.stage = .loading
        let waiting: [String: Any] = ["@type": "updateAuthorizationState", "authorization_state": [
            "@type": "authorizationStateWaitCode", "code_info": [
                "phone_number": "+12025550123", "type": ["@type": "authenticationCodeTypeSms"]]]]
        subject.handle(waiting)
        subject.handle(waiting)
        XCTAssertEqual(subject.stage, .phone)
        XCTAssertTrue(subject.loginPhoneNumber.isEmpty)
        XCTAssertTrue(subject.codeDeliveryMessage.isEmpty)
        XCTAssertTrue(requests.items.isEmpty)

        subject.submitPhone(countryCode: "+1", phone: "2025550123")
        subject.handle(waiting)
        XCTAssertEqual(subject.stage, .code)
        XCTAssertEqual(subject.loginPhoneNumber, "+12025550123")
        subject.useAnotherPhoneNumber()
        subject.handle(waiting)
        XCTAssertEqual(subject.stage, .phone, "A late update must not undo explicit phone editing")
        XCTAssertEqual(requests.count("logOut"), 0)
        XCTAssertEqual(requests.count("close"), 0)
    }

    func testReadySessionIsNotResetToPhoneEntry() {
        let requests = Requests()
        let subject = store(requests)
        subject.stage = .loading
        subject.handle(["@type": "updateAuthorizationState", "authorization_state": [
            "@type": "authorizationStateReady"]])
        XCTAssertEqual(subject.stage, .ready)
        XCTAssertTrue(subject.hasAuthorizedSession)
        XCTAssertEqual(requests.count("logOut"), 0)
        XCTAssertEqual(requests.count("close"), 0)
    }

    func testChatListPublishesOneSortedSnapshotPerEventBatch() {
        let requests = Requests()
        let subject = store(requests)
        var snapshots: [[Int64]] = []
        subject.onChatsWrite = { snapshots.append($0.map(\.id)) }
        subject.handleEvents([chat(44), chat(45), ["@type": "updateChatReadInbox", "chat_id": 44,
            "unread_count": 9, "last_read_inbox_message_id": 1]])
        XCTAssertEqual(snapshots, [[45, 44]])
        XCTAssertEqual(subject.chat(by: 44)?.unread, 9)
    }

    func testUnopenedCatchUpDoesNotCacheOrDownloadMessageBodies() throws {
        let requests = Requests()
        let subject = store(requests)
        subject.handle(chat(44))
        let raw = paidMediaMessage(1200, media: [paidPhoto(7701)])
        subject.handle(["@type": "updateNewMessage", "message": raw])
        subject.handle(["@type": "updateMessageContent", "chat_id": 44, "message_id": 1200,
                        "new_content": raw["content"]!])
        subject.handle(["@type": "updateChatReadInbox", "chat_id": 44, "unread_count": 3,
                        "last_read_inbox_message_id": 1])
        XCTAssertNil(subject.messages[44])
        XCTAssertEqual(requests.count("downloadFile"), 0)
        XCTAssertEqual(requests.count("getMessage"), 0)
        XCTAssertEqual(subject.chat(by: 44)?.unread, 3)

        subject.openChat(44)
        subject.handle(["@type": "updateNewMessage", "message": raw])
        XCTAssertEqual(subject.message(1200, in: 44)?.id, 1200)
        XCTAssertEqual(requests.count("downloadFile"), 0, "Opening alone does not make a message visible")
        answer(try requests.last("getChatHistory"), with: ["@type": "messages", "messages": [raw]], in: subject)
        subject.updateHistoryViewport(ChatHistoryViewport(position: .init(messageID: 1200, offset: 0), visibleMessageIDs: [1200],
            atLatest: true, nearOlder: false, nearNewer: false, settled: true), in: 44)
        XCTAssertGreaterThan(requests.count("downloadFile"), 0)
    }
}
