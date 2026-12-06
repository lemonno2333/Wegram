import XCTest
import UIKit
import SwiftUI
@testable import Wegram

@MainActor
final class ChatInputSuggestionsTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private func store(supergroup: Bool = true) -> TelegramStore {
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready
        store.handle(["@type": "chat", "id": Int64(44), "title": "测试群",
                      "type": supergroup ? ["@type": "chatTypeSupergroup", "supergroup_id": 55, "is_channel": false]
                                         : ["@type": "chatTypeBasicGroup", "basic_group_id": 55],
                      "permissions": ChatPermissions.all.tdPermissions])
        return store
    }
    private func answer(_ request: [String: Any], _ response: [String: Any], store: TelegramStore) {
        var raw = response; raw["@extra"] = request["@extra"]; store.handle(raw)
    }
    private func query(_ text: String) -> ComposerQuery? {
        ComposerQuery.detect(in: text, selection: NSRange(location: text.utf16.count, length: 0))
    }
    private func bot(_ id: Int64, username: String, store: TelegramStore) {
        store.handle(["@type": "user", "id": id, "first_name": username,
                      "usernames": ["active_usernames": [username]], "type": ["@type": "userTypeBot"]])
    }
    private func fullInfo() -> [String: Any] {
        ["@type": "supergroupFullInfo", "bot_commands": [
            ["bot_user_id": Int64(7), "commands": [["command": "help", "description": "帮助"], ["command": "settings", "description": "设置"]]],
            ["bot_user_id": Int64(8), "commands": [["command": "help", "description": "第二个机器人的帮助"]]]
        ]]
    }

    func testQueriesUseCursorAndUTF16InsteadOfDraftSuffix() throws {
        let text = "😀 好的 @张三 后面的消息"
        let caret = ("😀 好的 @张" as NSString).length
        let result = try XCTUnwrap(ComposerQuery.detect(in: text, selection: NSRange(location: caret, length: 0)))
        XCTAssertEqual(result.kind, .mention)
        XCTAssertEqual(result.text, "张")
        XCTAssertEqual((text as NSString).substring(with: result.range), "@张")
        XCTAssertEqual(query("@")?.text, "")
        XCTAssertEqual(query("hi,@al")?.text, "al")
        XCTAssertEqual(query("第一行\n/he")?.kind, .command)
    }

    func testQueriesRejectEmailURLsSelectionsAndMarkedText() {
        for text in ["a@b.com", "https://host/path", "hello@alice", "@alice ", "/help argument", "@gifbot cats", "plain"] {
            XCTAssertNil(query(text), text)
        }
        XCTAssertNil(ComposerQuery.detect(in: "@bob", selection: NSRange(location: 1, length: 2)))
        XCTAssertNil(ComposerQuery.detect(in: "@张", selection: NSRange(location: 2, length: 0), marked: true))
        XCTAssertNil(ComposerQuery.detect(in: "@😀", selection: NSRange(location: 2, length: 0)))
        XCTAssertNil(ComposerQuery.detect(in: "@", selection: NSRange(location: NSNotFound, length: 0)))
        XCTAssertEqual(query("/help@helper")?.kind, .command)
        XCTAssertEqual(query("/help@helper")?.text, "help@helper")
    }

    func testCommandFilteringAndRoutingKeepBotsDistinct() {
        let a = ChatInputCommand(botUserID: 7, command: "help", description: "", botUsername: "AlphaBot")
        let b = ChatInputCommand(botUserID: 8, command: "help", description: "", botUsername: "BetaBot")
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertTrue(a.matches("HE"))
        XCTAssertTrue(a.matches("help@aLp"))
        XCTAssertTrue(a.matches("help@"))
        XCTAssertFalse(b.matches("help@al"))
        XCTAssertFalse(a.matches("elp"))
        XCTAssertEqual(a.text(inGroup: true), "/help@AlphaBot")
        XCTAssertEqual(a.text(inGroup: false), "/help")
    }

    func testGroupCommandsComeFromScopedFullInfoAndLiveUpdates() throws {
        let store = store()
        bot(7, username: "alpha", store: store); bot(8, username: "beta", store: store)
        store.botCommands[7] = [BotCommandItem(command: "private_only", description: "不应出现在群里")]
        store.requestBotCommands(for: 44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getSupergroupFullInfo" })
        answer(request, fullInfo(), store: store)
        XCTAssertEqual(store.inputCommands(in: 44).map(\.command), ["help", "settings", "help"])
        XCTAssertEqual(store.inputCommands(in: 44).map { $0.text(inGroup: true) }, ["/help@alpha", "/settings@alpha", "/help@beta"])
        store.handle(["@type": "updateSupergroupFullInfo", "supergroup_id": 55,
                      "supergroup_full_info": ["@type": "supergroupFullInfo", "bot_commands": []]])
        XCTAssertTrue(store.inputCommands(in: 44).isEmpty)
    }

    func testBasicGroupCommandsAndMissingBotUserAreResolved() throws {
        let store = store(supergroup: false)
        store.requestBotCommands(for: 44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getBasicGroupFullInfo" })
        var full = fullInfo(); full["@type"] = "basicGroupFullInfo"
        answer(request, full, store: store)
        XCTAssertTrue(requests.contains { $0.string("@type") == "getUser" && $0.int64("user_id") == 7 })
        XCTAssertTrue(store.inputCommands(in: 44).isEmpty, "Never send an ambiguous group command before resolving its bot")
        bot(7, username: "alpha", store: store)
        XCTAssertEqual(store.inputCommands(in: 44).count, 2)
    }

    func testPrivateBotDoesNotInventStartOrHelpAndUpdatesCommands() {
        let store = store()
        bot(7, username: "alpha", store: store)
        store.handle(["@type": "chat", "id": Int64(7), "title": "机器人", "type": ["@type": "chatTypePrivate", "user_id": 7]])
        XCTAssertTrue(store.inputCommands(in: 7).isEmpty)
        store.handle(["@type": "updateUserFullInfo", "user_id": 7,
                      "user_full_info": ["bot_info": ["commands": [["command": "status", "description": "状态"]]]]])
        XCTAssertEqual(store.inputCommands(in: 7).map(\.command), ["status"])
        store.handle(["@type": "updateUserFullInfo", "user_id": 7, "user_full_info": ["bot_info": ["commands": []]]])
        XCTAssertTrue(store.inputCommands(in: 7).isEmpty)
    }

    func testMentionSearchUsesAuthoritativeFilterAndForumTopic() throws {
        let store = store()
        store.handle(["@type": "user", "@extra": "me", "id": Int64(1000), "first_name": "我"])
        var ids: [Int64] = []
        store.searchInputMembers(in: 44, topicID: 9, query: "张") { ids = $0; XCTAssertNil($1) }
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "searchChatMembers" })
        XCTAssertEqual(request.string("query"), "张")
        XCTAssertEqual(request.object("filter").string("@type"), "chatMembersFilterMention")
        XCTAssertEqual(request.object("filter").object("topic_id").string("@type"), "messageTopicForum")
        XCTAssertEqual(request.object("filter").object("topic_id").int("forum_topic_id"), 9)
        let members: [[String: Any]] = [7, 8, 7, 1000].map { ["member_id": ["@type": "messageSenderUser", "user_id": $0]] }
        answer(request, ["@type": "chatMembers", "members": members + [["member_id": ["@type": "messageSenderChat", "chat_id": 9]]]], store: store)
        XCTAssertEqual(ids, [7, 8])
    }

    func testOrdinaryGroupSearchHasNullTopicAndReturnsErrors() throws {
        let store = store(supergroup: false)
        var error: String?
        store.searchInputMembers(in: 44, topicID: nil, query: "") { XCTAssertTrue($0.isEmpty); error = $1 }
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "searchChatMembers" })
        XCTAssertTrue(request.object("filter")["topic_id"] is NSNull)
        answer(request, ["@type": "error", "message": "OFFLINE"], store: store)
        XCTAssertEqual(error, "OFFLINE")
    }

    func testNamedMentionRoundTripsDraftsWithUnicodeAndLiteralMarkup() throws {
        for name in ["张三", "😀 小明", "A [B] \\ C", "**不是粗体**", "`literal`", "x](https://example.com)"] {
            let source = "😀 **你好** " + ComposerMentionText.source(name: name, userID: 7) + " !"
            let formatted = TelegramFormattedText.parse(source)
            XCTAssertEqual(formatted.string("text"), "😀 你好 \(name) !", name)
            let mention = try XCTUnwrap(formatted.array("entities").compactMap { $0 as? [String: Any] }.first {
                $0.object("type").string("@type") == "textEntityTypeMentionName"
            })
            XCTAssertEqual(mention.object("type").int64("user_id"), 7)
            XCTAssertEqual(mention.int("offset"), "😀 你好 ".utf16.count)
            XCTAssertEqual(mention.int("length"), name.utf16.count)
            let restored = TelegramFormattedText.parse(TelegramFormattedText.markdown(formatted))
            XCTAssertEqual(restored.string("text"), formatted.string("text"), name)
            XCTAssertTrue(restored.array("entities").compactMap { $0 as? [String: Any] }.contains {
                $0.object("type").string("@type") == "textEntityTypeMentionName" && $0.object("type").int64("user_id") == 7
            }, name)
        }
    }

    func testComposerInsertsAtCursorKeepsSuffixAndRejectsStaleSelection() throws {
        let view = ComposerTextView(), context = ComposerContext()
        view.inputContext = context
        view.text = "😀 @al 后文"
        view.selectedRange = NSRange(location: "😀 @al".utf16.count, length: 0)
        context.update(view)
        XCTAssertTrue(context.insert("@alice"))
        XCTAssertEqual(view.text, "😀 @alice  后文")
        XCTAssertEqual(view.selectedRange.location, "😀 @alice ".utf16.count)
        view.text = "@bo"; view.selectedRange = NSRange(location: 3, length: 0); context.update(view)
        view.selectedRange = NSRange(location: 0, length: 0)
        XCTAssertFalse(context.insert("@bob"))
        XCTAssertEqual(view.text, "@bo")
    }

    func testComposerShowsNameButPublishesRealMentionAndNoTypingLeak() throws {
        let view = ComposerTextView(), context = ComposerContext()
        view.inputContext = context
        view.text = "@张"; view.selectedRange = NSRange(location: 2, length: 0); context.update(view)
        XCTAssertTrue(context.insert("张三😀", mentionUserID: 7))
        XCTAssertEqual(view.text, "张三😀 ")
        XCTAssertEqual(view.draftText, ComposerMentionText.source(name: "张三😀", userID: 7) + " ")
        XCTAssertNil(view.typingAttributes[ComposerMentionText.attribute])
        let source = view.draftText
        view.setDraftText(source)
        XCTAssertEqual(view.text, "张三😀 ")
        XCTAssertEqual(view.draftText, source)
        view.setDraftText("")
        XCTAssertEqual(view.text, "")
        XCTAssertEqual(view.draftText, "")
    }

    func testEditingMentionLabelDoesNotKeepHiddenWrongRecipient() {
        let decoded = ComposerMentionText.decode(ComposerMentionText.source(name: "Alice", userID: 7))
        decoded.replaceCharacters(in: NSRange(location: 0, length: 1), with: "M")
        XCTAssertEqual(ComposerMentionText.encode(decoded), "Mlice")
    }

    func testSendingAndSavingDraftCarryMentionNameEntities() throws {
        let store = store()
        let source = "Hi " + ComposerMentionText.source(name: "张三", userID: 7)
        store.sendText(source, to: 44)
        let send = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessage" })
        let formatted = send.object("input_message_content").object("text")
        XCTAssertEqual(formatted.string("text"), "Hi 张三")
        XCTAssertEqual((formatted.array("entities").first as? [String: Any])?.object("type").string("@type"), "textEntityTypeMentionName")
        store.saveDraft(source, in: 44, replyingTo: nil)
        let draft = try XCTUnwrap(requests.last { $0.string("@type") == "setChatDraftMessage" })
        let entities = draft.object("draft_message").object("content").object("text").array("entities")
        XCTAssertEqual((entities.first as? [String: Any])?.object("type").int64("user_id"), 7)
    }
    func testMentionUndoRedoKeepsEntityNotJustVisibleName() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 500))
        let controller = UIViewController(), view = ComposerTextView(), context = ComposerContext()
        window.rootViewController = controller; controller.view.addSubview(view)
        view.frame = CGRect(x: 20, y: 80, width: 320, height: 100)
        window.makeKeyAndVisible()
        defer { view.resignFirstResponder(); window.isHidden = true }
        view.becomeFirstResponder(); view.inputContext = context
        view.text = "@张"; view.selectedRange = NSRange(location: 2, length: 0); context.update(view)
        let undo = try XCTUnwrap(view.undoManager)
        undo.removeAllActions()
        var published = ""; view.onChange = { published = $0 }
        XCTAssertTrue(context.insert("张三", mentionUserID: 7))
        let source = view.draftText
        undo.undo()
        XCTAssertEqual(view.text, "@张")
        undo.redo()
        XCTAssertEqual(view.text, "张三 ")
        XCTAssertEqual(view.draftText, source)
        XCTAssertEqual(published, source)
    }

    func testNormalMentionDoesNotBecomeAnInlineBotSession() async throws {
        let store = store()
        store.handle(["@type": "user", "id": 7, "first_name": "Alice", "type": ["@type": "userTypeRegular"]])
        store.updateInlineQuery(chatID: 44, draft: "@alice @bo")
        try await Task.sleep(for: .milliseconds(400))
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "searchPublicChat" })
        answer(request, ["@type": "chat", "id": 7, "title": "Alice", "type": ["@type": "chatTypePrivate", "user_id": 7]], store: store)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(requests.contains { $0.string("@type") == "getInlineQueryResults" })
        XCTAssertNil(store.inlineQuerySession)
    }

    func testUserMentionLinksInsideCodeStayLiteral() {
        for source in ["`[Alice](tg://user?id=7)`", "```\n[Alice](tg://user?id=7)\n```"] {
            let parsed = TelegramFormattedText.parse(source)
            XCTAssertTrue(parsed.string("text").contains("[Alice](tg://user?id=7)"))
            XCTAssertFalse(parsed.array("entities").compactMap { $0 as? [String: Any] }.contains {
                $0.object("type").string("@type") == "textEntityTypeMentionName"
            })
        }
    }

    func testNamedMentionDraftUpdateRestoresTokenAndKeepsPlainMarkdown() throws {
        let store = store()
        let source = "**未完成 " + ComposerMentionText.source(name: "Bob", userID: 7)
        store.saveDraft(source, in: 44)
        let saved = try XCTUnwrap(requests.last { $0.string("@type") == "setChatDraftMessage" })
        XCTAssertEqual(saved.object("draft_message").object("content").object("text").string("text"), "**未完成 Bob")
        store.handle(["@type": "updateChatDraftMessage", "chat_id": 44,
                      "draft_message": saved.object("draft_message"), "positions": []])
        let restored = try XCTUnwrap(store.chat(by: 44)?.draftText)
        let view = ComposerTextView()
        view.setDraftText(restored)
        XCTAssertEqual(view.text, "**未完成 Bob")
        XCTAssertEqual(view.draftText, source)
        view.textColor = .label; view.tintColor = .systemGreen
        view.refreshMentionAppearance()
        let offset = "**未完成 ".utf16.count
        XCTAssertEqual(view.textStorage.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? UIColor, .systemGreen)
    }

    func testMultipleLiteralMentionsKeepOffsetsAndRecipients() {
        let source = "**粗体** " + ComposerMentionText.source(name: "**张😀**", userID: 7) + " 和 " +
            ComposerMentionText.source(name: "__Bob__", userID: 8)
        let parsed = TelegramFormattedText.parse(source)
        XCTAssertEqual(parsed.string("text"), "粗体 **张😀** 和 __Bob__")
        let mentions = parsed.array("entities").compactMap { $0 as? [String: Any] }.filter {
            $0.object("type").string("@type") == "textEntityTypeMentionName"
        }
        XCTAssertEqual(mentions.map { $0.object("type").int64("user_id") }, [7, 8])
        XCTAssertEqual(mentions.map { $0.int("offset") }, [3, "粗体 **张😀** 和 ".utf16.count])
    }

    func testThreadSuggestionsAndCommandsUseDiscussionGroupLocation() throws {
        let store = store()
        store.threadLocations[MessageThreadKey(chatID: 99, messageID: 100)] = MessageThreadLocation(chatID: 44, threadID: 200)
        store.searchInputMembers(in: 44, topicID: nil, messageThreadID: 200, query: "") { _, _ in }
        let search = try XCTUnwrap(requests.last { $0.string("@type") == "searchChatMembers" })
        XCTAssertEqual(search.object("filter").object("topic_id").string("@type"), "messageTopicThread")
        XCTAssertEqual(search.object("filter").object("topic_id").int64("message_thread_id"), 200)
        store.sendThreadText("/help@gifbot", chatID: 99, threadMessageID: 100)
        let send = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessage" })
        XCTAssertEqual(send.int64("chat_id"), 44)
        XCTAssertEqual(send.object("topic_id").int64("message_thread_id"), 200)
        XCTAssertEqual(send.object("reply_to").int64("message_id"), 200)
    }

    func testCommandPanelAt375PointsLightDarkAndLargestText() {
        let store = store()
        bot(7, username: "helperbot", store: store); bot(8, username: "otherbot", store: store)
        store.supergroupFullInfo[44] = fullInfo()
        let view = ComposerTextView(), context = ComposerContext()
        view.text = "/"; view.selectedRange = NSRange(location: 1, length: 0); context.update(view)
        for dark in [false, true] {
            for large in [false, true] {
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 210))
                let host = UIHostingController(rootView: VStack(spacing: 0) {
                    ChatInputSuggestions(store: store, chatID: 44, context: context, maxHeight: 180) { _ in }
                    Spacer(minLength: 0)
                }.background(WeUIStyle.surface).ignoresSafeArea()
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .environment(\.dynamicTypeSize, large ? .accessibility5 : .large))
                host.overrideUserInterfaceStyle = dark ? .dark : .light
                window.rootViewController = host; window.makeKeyAndVisible()
                host.view.frame = window.bounds; host.view.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.15))
                let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                    host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "commands-375-\(dark ? "dark" : "light")-\(large ? "largest" : "normal")"
                attachment.lifetime = .keepAlways; add(attachment)
                window.isHidden = true
            }
        }
    }

}

@MainActor
final class ComposerReturnTests: XCTestCase {
    func testReturnPublishesCurrentDraftThenSendsWithoutNewline() {
        let view = ComposerTextView()
        view.sendsOnReturn = true; view.setDraftText("你好 **世界**")
        var actions: [String] = []
        view.onChange = { actions.append($0) }
        view.onSend = { actions.append("send") }
        XCTAssertFalse(view.textView(view, shouldChangeTextIn: NSRange(location: view.text.utf16.count, length: 0), replacementText: "\n"))
        XCTAssertEqual(actions, ["你好 **世界**", "send"])
        XCTAssertEqual(view.draftText, "你好 **世界**")
    }

    func testSeparateButtonCaptionsAndMultilinePasteNeverSendOnReturn() {
        let view = ComposerTextView()
        view.setDraftText("消息")
        var sends = 0; view.onSend = { sends += 1 }
        let range = NSRange(location: 2, length: 0)
        XCTAssertTrue(view.textView(view, shouldChangeTextIn: range, replacementText: "\n"))
        view.sendsOnReturn = true
        XCTAssertTrue(view.textView(view, shouldChangeTextIn: range, replacementText: "第一行\n第二行"))
        XCTAssertEqual(sends, 0)
    }

    func testEmptyOrDisabledDraftCannotBeSent() {
        let view = ComposerTextView(); view.sendsOnReturn = true
        var sends = 0; view.onSend = { sends += 1 }
        view.setDraftText(" \n ")
        XCTAssertFalse(view.textView(view, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementText: "\n"))
        view.setDraftText("不能发送"); view.isEditable = false
        XCTAssertFalse(view.textView(view, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementText: "\n"))
        XCTAssertEqual(sends, 0)
    }

    func testMarkedTextAcceptsIMEWithoutSending() {
        let view = ComposerTextView(); view.sendsOnReturn = true
        var sends = 0; view.onSend = { sends += 1 }
        view.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0))
        XCTAssertNotNil(view.markedTextRange)
        XCTAssertTrue(view.textView(view, shouldChangeTextIn: NSRange(location: 5, length: 0), replacementText: "\n"))
        XCTAssertEqual(sends, 0)
        view.unmarkText()
    }

    func testSendSettingDefaultsOffAndPersistsPerAccount() {
        let suite = "ComposerReturnTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = TelegramStore(requestSender: { _ in }, sessionDefaults: defaults)
        XCTAssertFalse(first.usesSeparateSendButton)
        first.usesSeparateSendButton = true
        let restored = TelegramStore(requestSender: { _ in }, sessionDefaults: defaults)
        XCTAssertTrue(restored.usesSeparateSendButton)
        let other = TelegramStore(requestSender: { _ in }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        XCTAssertFalse(other.usesSeparateSendButton)
    }
}
