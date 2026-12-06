import Combine
import Observation
import SwiftUI
import UIKit
import XCTest
@testable import Wegram

@MainActor
final class ChatRegressionTests: XCTestCase {
    private var requests: [[String: Any]] = []

    private func store() -> TelegramStore {
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready
        store.handle(["@type": "chat", "id": Int64(44), "title": "测试",
                      "type": ["@type": "chatTypeBasicGroup", "basic_group_id": 55],
                      "permissions": ChatPermissions.all.tdPermissions,
                      "positions": [["list": ["@type": "chatListMain"], "order": 100]]])
        return store
    }

    private func answer(_ request: [String: Any], _ response: [String: Any], in store: TelegramStore) {
        var raw = response; raw["@extra"] = request["@extra"]; store.handle(raw)
    }

    private func openHistory(in store: TelegramStore) throws {
        store.openChat(44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        answer(request, ["@type": "messages", "messages": []], in: store)
        XCTAssertEqual(store.chatHistories[44]?.reachedNewest, true)
    }

    private func folders(_ ids: [Int]) -> [String: Any] {
        ["@type": "updateChatFolders", "main_chat_list_position": 1,
         "chat_folders": ids.map { ["@type": "chatFolderInfo", "id": $0,
                                    "name": ["text": ["text": "文件夹 \($0)"]]] }]
    }

    func testImportedFileKeepsOriginalNameAndContentsAfterSourceDisappears() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("毕业论文（设计）资料.docx")
        let data = Data("test-file".utf8)
        try data.write(to: source)
        let first = try ChatAttachmentFile.copy(source, into: root.appendingPathComponent("drafts"))
        let second = try ChatAttachmentFile.copy(source, into: root.appendingPathComponent("drafts"))
        try FileManager.default.removeItem(at: source)
        XCTAssertEqual(first.lastPathComponent, "毕业论文（设计）资料.docx")
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first), data)
        XCTAssertEqual(try Data(contentsOf: second), data)
    }

    func testFileImportRejectsFoldersAndMissingFilesWithoutLeavingDrafts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let output = root.appendingPathComponent("drafts")
        XCTAssertThrowsError(try ChatAttachmentFile.copy(root, into: output))
        XCTAssertThrowsError(try ChatAttachmentFile.copy(root.appendingPathComponent("missing.txt"), into: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testPendingFileRetainsDraftOnFailureAndDeletesOnlyItsOwnedCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("test.txt")
        try Data("file".utf8).write(to: source)
        let local = try ChatAttachmentFile.copy(source, into: root.appendingPathComponent("drafts"))
        let file = PendingChatFile()
        file.replace(with: local)
        XCTAssertEqual(file.begin(), local)
        XCTAssertNil(file.begin())
        file.remove()
        XCTAssertEqual(file.url, local, "Cannot remove the draft while submitting")
        file.complete(sent: false)
        XCTAssertFalse(file.isSending)
        XCTAssertEqual(file.url, local)
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.path))
        _ = file.begin()
        file.complete(sent: true)
        XCTAssertNil(file.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testDocumentSendCopiesFileAndReportsAcceptanceWithoutDeletingUploadSource() async throws {
        let store = store()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("项目资料.txt")
        try Data("contents".utf8).write(to: source)
        let queue = PendingChatFile()
        queue.replace(with: try ChatAttachmentFile.copy(source, into: root.appendingPathComponent("drafts")))
        let url = try XCTUnwrap(queue.begin())
        var result: Bool?
        store.sendFile(url, to: 44, kind: .document, caption: "**说明**", replyingTo: 123,
                       options: MessageSendOptions(disableNotification: true), topicID: 88) { sent in
            queue.complete(sent: sent)
            result = sent
        }
        for _ in 0..<200 {
            if requests.contains(where: { $0.string("@type") == "sendMessage" }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessage" })
        let content = request.object("input_message_content")
        XCTAssertEqual(content.string("@type"), "inputMessageDocument")
        XCTAssertEqual(content.object("caption").string("text"), "说明")
        XCTAssertEqual(request.object("reply_to").int64("message_id"), 123)
        XCTAssertEqual(request.object("topic_id").int("forum_topic_id"), 88)
        XCTAssertTrue(request.object("options").bool("disable_notification"))
        let upload = URL(fileURLWithPath: content.object("document").object("document").string("path"))
        defer { try? FileManager.default.removeItem(at: upload.deletingLastPathComponent()) }
        XCTAssertEqual(upload.lastPathComponent, source.lastPathComponent)
        XCTAssertNotEqual(upload, url)
        XCTAssertEqual(try Data(contentsOf: upload), Data("contents".utf8))
        XCTAssertNil(result)
        answer(request, message(900, pending: true, photo: false), in: store)
        XCTAssertEqual(result, true)
        XCTAssertNil(queue.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: upload.path), "TDLib still needs this source for upload/retry")
    }

    func testMissingDocumentCompletesWithFailureAndNoSendRequest() async throws {
        let store = store()
        var result: Bool?
        store.sendFile(URL(fileURLWithPath: "/missing/文件.txt"), to: 44, kind: .document) { result = $0 }
        for _ in 0..<200 {
            if result != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(result, false)
        XCTAssertTrue(store.errorMessage.contains("无法读取所选文件"))
        XCTAssertFalse(requests.contains { $0.string("@type") == "sendMessage" })
        XCTAssertNil(store.preparingAttachments[44])
    }

    func testSelfProfileMessageActionOpensExistingSavedChatWithoutCreatingAnother() {
        let store = store()
        store.handle(["@type": "user", "@extra": "me", "id": Int64(1000), "first_name": "我"])
        store.handle(["@type": "chat", "id": Int64(1000), "title": "我的收藏",
                      "type": ["@type": "chatTypePrivate", "user_id": Int64(1000)]])
        requests.removeAll()
        store.openSavedMessages()
        XCTAssertEqual(store.requestedChatID, 1000)
        XCTAssertFalse(requests.contains { $0.string("@type") == "createPrivateChat" })
    }

    func testSelfProfileMessageActionCreatesSavedChatForCurrentAccountWhenMissing() throws {
        let store = store()
        store.handle(["@type": "user", "@extra": "me", "id": Int64(2000), "first_name": "我"])
        requests.removeAll()
        store.openSavedMessages()
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "createPrivateChat" })
        XCTAssertEqual(request.int64("user_id"), 2000)
        XCTAssertFalse(request.bool("force"))
        XCTAssertNil(store.requestedChatID)
        answer(request, ["@type": "chat", "id": Int64(2000), "title": "我的收藏",
                         "type": ["@type": "chatTypePrivate", "user_id": Int64(2000)]], in: store)
        XCTAssertEqual(store.requestedChatID, 2000)
        XCTAssertTrue(store.chat(by: 2000)?.isSavedMessages == true)
    }

    func testFolderDetailsWithoutIDPreserveRequestIdentityAndServerOrder() throws {
        let store = store()
        store.handle(folders([19, 3, 7]))
        XCTAssertEqual(store.chatFolders.map(\.id), [19, 3, 7])
        let pending = requests.filter { $0.string("@type") == "getChatFolder" }
        for request in pending.reversed() {
            let id = request.int("chat_folder_id")
            answer(request, ["@type": "chatFolder", "name": ["text": ["text": "完整 \(id)"]],
                             "include_groups": true], in: store)
        }
        XCTAssertEqual(store.chatFolders.map(\.id), [19, 3, 7])
        XCTAssertEqual(store.chatFolders.map(\.title), ["完整 19", "完整 3", "完整 7"])
        store.loadChatFolders(); store.loadFolderChats(0); store.loadFolderChats(999)
        XCTAssertFalse(requests.contains { ["getChatFolder", "getChats"].contains($0.string("@type")) &&
            ($0.string("@type") == "getChatFolder" ? $0.int("chat_folder_id") == 0 : $0.object("chat_list").int("chat_folder_id") == 999) })
        XCTAssertTrue(store.errorMessage.isEmpty)
    }

    func testRemovedFolderCannotReturnThroughLateDetails() throws {
        let store = store(); store.handle(folders([7]))
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatFolder" })
        store.handle(folders([]))
        answer(request, ["@type": "chatFolder", "name": ["text": ["text": "旧文件夹"]]], in: store)
        XCTAssertTrue(store.chatFolders.isEmpty)
    }

    private func textMessage(_ id: Int64, outgoing: Bool, extra: [String: Any] = [:]) -> [String: Any] {
        var raw: [String: Any] = ["@type": "message", "id": id, "chat_id": Int64(44), "date": 1_700_000_000 + Int(id >> 20),
                                  "is_outgoing": outgoing, "sender_id": ["@type": "messageSenderUser", "user_id": outgoing ? 1 : 2],
                                  "content": ["@type": "messageText", "text": ["text": "消息 \(id >> 20)"]]]
        raw.merge(extra) { _, new in new }
        return raw
    }

    func testOlderHistoryIncludesMessagesBetweenServerIDs() throws {
        let store = store()
        store.openChat(44)
        let initial = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        let first: Int64 = 10 << 20
        answer(initial, ["@type": "messages", "messages": [textMessage(first, outgoing: true)]], in: store)
        store.loadOlderMessages(in: 44)
        let older = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        XCTAssertEqual(older.int64("from_message_id"), first - 6)
        let local = first - 6
        answer(older, ["@type": "messages", "messages": [textMessage(local, outgoing: false)]], in: store)
        XCTAssertEqual(store.historyMessages(in: 44).map(\.id), [local, first])
        XCTAssertEqual(store.chatHistories[44]?.reachedOldest, false, "A short page must keep paging")
        store.loadOlderMessages(in: 44)
        let next = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        XCTAssertEqual(next.int64("from_message_id"), local - 1)
    }

    func testOlderHistoryPreservesLocalOnlyIDsAndStopsOnEmptyPage() throws {
        let store = store()
        store.openChat(44)
        let initial = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        answer(initial, ["@type": "messages", "messages": [textMessage(18, outgoing: true)]], in: store)
        requests = []
        store.loadOlderMessages(in: 44)
        let older = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        XCTAssertEqual(older.int64("from_message_id"), 17)
        answer(older, ["@type": "messages", "messages": [textMessage(10, outgoing: false)]], in: store)
        XCTAssertEqual(store.historyMessages(in: 44).map(\.id), [10, 18])
        store.loadOlderMessages(in: 44)
        let end = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        answer(end, ["@type": "messages", "messages": []], in: store)
        XCTAssertEqual(store.chatHistories[44]?.reachedOldest, true)
    }

    func testDelayedOlderPageIsSerializedDeduplicatedAndPreservesLiveMessage() throws {
        let store = store()
        store.openChat(44)
        let initial = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        answer(initial, ["@type": "messages", "messages": [textMessage(100, outgoing: false)]], in: store)
        let navigation = store.chatHistories[44]?.scrollRequest
        requests = []
        for _ in 0..<10 { store.loadOlderMessages(in: 44) }
        let pages = requests.filter { $0.string("@type") == "getChatHistory" }
        XCTAssertEqual(pages.count, 1)
        let older = try XCTUnwrap(pages.first)
        store.handle(["@type": "updateNewMessage", "message": textMessage(101, outgoing: false)])
        let response: [String: Any] = ["@type": "messages", "messages": [
            textMessage(90, outgoing: false), textMessage(90, outgoing: false), textMessage(100, outgoing: false)
        ]]
        answer(older, response, in: store)
        answer(older, response, in: store)
        XCTAssertEqual(store.chatHistories[44]?.messageIDs, [90, 100, 101])
        XCTAssertEqual(store.chatHistories[44]?.scrollRequest, navigation,
                       "a page must not issue another navigation to the request-time position")
        XCTAssertEqual(store.chatHistories[44]?.loadingOlder, false)
    }

    func testTDLibCacheEvictionDoesNotRemoveLoadedHistory() throws {
        let store = store()
        store.openChat(44)
        let initial = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        let ids: [Int64] = [10 << 20, 11 << 20, 12 << 20]
        answer(initial, ["@type": "messages", "messages": ids.map { textMessage($0, outgoing: false) }], in: store)
        store.handle(["@type": "updateDeleteMessages", "chat_id": Int64(44),
                      "message_ids": [ids[1]], "is_permanent": false, "from_cache": true])
        XCTAssertEqual(store.historyMessages(in: 44).map(\.id), ids)
        XCTAssertEqual(store.chatHistories[44]?.messageIDs, ids)
        // Losing access is different from an eviction and must still remove it.
        store.handle(["@type": "updateDeleteMessages", "chat_id": Int64(44),
                      "message_ids": [ids[1]], "is_permanent": false, "from_cache": false])
        XCTAssertEqual(store.historyMessages(in: 44).map(\.id), [ids[0], ids[2]])
    }

    func testVisibleMentionsAndReactionsAreReportedEvenBehindTheReadPointer() throws {
        let store = store()
        let mention: Int64 = 1 << 20, reacted: Int64 = 2 << 20, latest: Int64 = 3 << 20
        store.handle(["@type": "updateChatUnreadMentionCount", "chat_id": Int64(44), "unread_mention_count": 1])
        store.handle(["@type": "updateChatUnreadReactionCount", "chat_id": Int64(44), "unread_reaction_count": 1])
        store.handle(["@type": "updateChatReadInbox", "chat_id": Int64(44), "last_read_inbox_message_id": latest,
                      "unread_count": 0])
        store.openChat(44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        let reaction: [String: Any] = ["@type": "unreadReaction", "type": ["@type": "reactionTypeEmoji", "emoji": "❤️"],
                                       "sender_id": ["@type": "messageSenderUser", "user_id": 2], "is_big": false]
        answer(request, ["@type": "messages", "messages": [
            textMessage(latest, outgoing: false),
            textMessage(reacted, outgoing: true, extra: ["unread_reactions": [reaction]]),
            textMessage(mention, outgoing: false, extra: ["contains_unread_mention": true]),
        ]], in: store)
        requests = []

        // Everything is already read, yet the @mention and the reaction still need clearing.
        store.markVisibleMessagesRead([mention, reacted, latest], in: 44)
        let view = try XCTUnwrap(requests.last { $0.string("@type") == "viewMessages" })
        XCTAssertEqual(view.array("message_ids").compactMap { $0 as? Int64 }, [mention, reacted])

        requests = []
        store.markVisibleMessagesRead([mention, reacted, latest], in: 44)
        XCTAssertFalse(requests.contains { $0.string("@type") == "viewMessages" }, "Pending ids are not resent")

        store.handle(["@type": "updateMessageMentionRead", "chat_id": Int64(44), "message_id": mention,
                      "unread_mention_count": 0])
        store.handle(["@type": "updateMessageUnreadReactions", "chat_id": Int64(44), "message_id": reacted,
                      "unread_reactions": [], "unread_reaction_count": 0])
        XCTAssertEqual(store.chat(by: 44)?.unreadMentionCount, 0)
        XCTAssertEqual(store.chat(by: 44)?.unreadReactionCount, 0)
        XCTAssertEqual(store.message(mention, in: 44)?.containsUnreadMention, false)
        XCTAssertEqual(store.message(reacted, in: 44)?.unreadReactionCount, 0)
    }

    func testFailedVisibleReadAllowsTheFlaggedMessagesAgain() throws {
        let store = store()
        let mention: Int64 = 1 << 20
        store.openChat(44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        answer(request, ["@type": "messages", "messages": [
            textMessage(mention, outgoing: false, extra: ["contains_unread_mention": true])]], in: store)
        requests = []
        store.markVisibleMessagesRead([mention], in: 44)
        let first = try XCTUnwrap(requests.last { $0.string("@type") == "viewMessages" })
        answer(first, ["@type": "error", "code": 500, "message": "Timeout"], in: store)
        requests = []
        store.markVisibleMessagesRead([mention], in: 44)
        let retry = try XCTUnwrap(requests.last { $0.string("@type") == "viewMessages" })
        XCTAssertEqual(retry.array("message_ids").compactMap { $0 as? Int64 }, [mention])
    }

    func testTypingDoesNotPublishOrSortTheChatListPerCharacter() {
        let store = store(); store.openChat(44)
        var publications = 0
        store.onChatsWrite = { _ in publications += 1 }
        for index in 1...100 { store.updateActiveDraftPreview("草稿 \(index)", in: 44) }
        XCTAssertEqual(publications, 0)
        XCTAssertEqual(store.chat(by: 44)?.draftText, "草稿 100")
        store.closeChat(44)
        XCTAssertEqual(store.chats.first?.draftText, "草稿 100")
        XCTAssertEqual(publications, 1)
    }

    private func message(_ id: Int64, pending: Bool, photo: Bool = true) -> [String: Any] {
        ["@type": "message", "id": id, "chat_id": Int64(44), "date": 1_700_000_000,
         "is_outgoing": true, "sender_id": ["@type": "messageSenderUser", "user_id": 1],
         "media_album_id": photo ? Int64(-777) : Int64(0),
         "sending_state": pending ? ["@type": "messageSendingStatePending"] : NSNull(),
         "content": photo ? ["@type": "messagePhoto", "photo": ["sizes": []], "caption": ["text": "图片"]]
            : ["@type": "messageText", "text": ["text": "发送后滚动"]]]
    }

    private func media() throws -> ([TelegramMediaOutput], URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 60), format: format).image { _ in UIColor.red.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 80, height: 60)) }
        let outputs = try (1...2).map { index -> TelegramMediaOutput in
            let url = directory.appendingPathComponent("\(index).jpg")
            try XCTUnwrap(image.jpegData(compressionQuality: 0.8)).write(to: url)
            return TelegramMediaOutput(url: url, isVideo: false, caption: "\(index)", hasSpoiler: index == 1)
        }
        return (outputs, directory)
    }

    func testLateAlbumReceiptDoesNotRestoreAlreadySentSpinners() throws {
        let store = store(); try openHistory(in: store)
        let (outputs, directory) = try media(); defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(store.sendEditedMedia(outputs, to: 44))
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessageAlbum" })
        let contents = request.array("input_message_contents").compactMap { $0 as? [String: Any] }
        XCTAssertEqual(contents.map { $0.object("photo").int("width") }, [80, 80])
        let pending = [message(100, pending: true), message(200, pending: true)]
        XCTAssertEqual(MessageItem.parse(pending[0])?.mediaAlbumID, -777)
        for (index, raw) in pending.enumerated() {
            store.handle(["@type": "updateNewMessage", "message": raw])
            store.handle(["@type": "updateMessageSendSucceeded", "old_message_id": raw.int64("id"),
                          "message": message(Int64(1000 + index), pending: false)])
        }
        answer(request, ["@type": "messages", "messages": pending], in: store)
        for raw in pending { store.handle(["@type": "updateNewMessage", "message": raw]) }
        XCTAssertEqual(store.historyMessages(in: 44).map(\.id), [1000, 1001])
        XCTAssertFalse(store.historyMessages(in: 44).contains(where: \.isSending))
        XCTAssertEqual(store.sentMessageRevision, 1)
        XCTAssertNil(store.chatHistories[44]?.scrollRequest?.messageID)
    }

    func testAlbumRejectionReportsErrorAndDoesNotSignalSent() throws {
        let store = store()
        let (outputs, directory) = try media(); defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(store.sendEditedMedia(outputs, to: 44))
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessageAlbum" })
        answer(request, ["@type": "error", "code": 400, "message": "MEDIA_INVALID"], in: store)
        XCTAssertFalse(store.errorMessage.isEmpty)
        XCTAssertEqual(store.sentMessageRevision, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputs[0].url.path))
    }

    func testTextResponseEntersHistoryBeforeLatestScroll() throws {
        let store = store(); try openHistory(in: store)
        store.sendText("发送后滚动", to: 44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessage" })
        answer(request, message(5000, pending: true, photo: false), in: store)
        XCTAssertEqual(store.historyMessages(in: 44).map(\.id), [5000])
        XCTAssertNotNil(store.chatHistories[44]?.scrollRequest)
        XCTAssertNil(store.chatHistories[44]?.scrollRequest?.messageID)
        store.handle(["@type": "updateMessageContent", "chat_id": Int64(44), "message_id": Int64(5000),
                      "new_content": ["@type": "messageText", "text": ["text": "已编辑"]]])
        XCTAssertEqual(store.historyMessages(in: 44).first?.text, "已编辑")
    }

    func testEdgePopIsEnabledOnlyAboveNavigationRoot() {
        let root = UIViewController()
        let navigation = UINavigationController(rootViewController: root)
        let controller = InteractivePopGesture.Controller()
        root.addChild(controller); controller.didMove(toParent: root); controller.install()
        let gesture = navigation.interactivePopGestureRecognizer!
        XCTAssertTrue(gesture.isEnabled)
        XCTAssertFalse(controller.gestureRecognizerShouldBegin(gesture))
        navigation.pushViewController(UIViewController(), animated: false)
        XCTAssertTrue(controller.gestureRecognizerShouldBegin(gesture))
    }

    func testContactIndexTracksClampedFingerPosition() {
        XCTAssertNil(ContactSectionIndex.index(at: 0, height: 100, count: 0))
        XCTAssertEqual(ContactSectionIndex.index(at: -20, height: 416, count: 26), 0)
        XCTAssertEqual(ContactSectionIndex.index(at: 200, height: 416, count: 26), 12)
        XCTAssertEqual(ContactSectionIndex.index(at: 500, height: 416, count: 26), 25)
    }

    func testPreparedAlbumKeepsFilesAndCaptionOnErrorThenHandsOffOnAcceptance() throws {
        let store = store()
        let queue = PendingChatMedia()
        let (outputs, directory) = try media(); defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(queue.append(outputs))
        let submitted = try XCTUnwrap(queue.begin(caption: "照片和说明一起发送"))
        XCTAssertEqual(submitted.map(\.hasSpoiler), [true, false])
        XCTAssertNil(queue.begin(caption: "不能重复提交"))
        XCTAssertNil(store.sendEditedMedia(submitted, to: 44, completion: { queue.complete(sent: $0) }))
        var request = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessageAlbum" })
        let first = request.array("input_message_contents").first as? [String: Any]
        XCTAssertEqual(first?.object("caption").string("text"), "照片和说明一起发送")
        answer(request, ["@type": "error", "code": 400, "message": "MEDIA_INVALID"], in: store)
        XCTAssertFalse(queue.isSending); XCTAssertEqual(queue.items.count, 2)
        XCTAssertEqual(queue.items.map(\.hasSpoiler), [true, false])
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputs[0].url.path))
        XCTAssertNil(store.sendEditedMedia(try XCTUnwrap(queue.begin(caption: "重试说明")), to: 44, completion: { queue.complete(sent: $0) }))
        request = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessageAlbum" })
        XCTAssertEqual(request.array("input_message_contents").compactMap { ($0 as? [String: Any])?.bool("has_spoiler") }, [true, false])
        answer(request, ["@type": "messages", "messages": [message(100, pending: true), message(200, pending: true)]], in: store)
        XCTAssertFalse(queue.isSending); XCTAssertTrue(queue.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputs[0].url.path), "TDLib owns accepted files until upload finishes")
    }

    func testRemovingPreparedMediaDeletesOnlyOwnedUnsentFile() throws {
        let (outputs, directory) = try media(); defer { try? FileManager.default.removeItem(at: directory) }
        let queue = PendingChatMedia()
        queue.remove(outputs[0].url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputs[0].url.path))
        XCTAssertNil(queue.append(outputs))
        queue.remove(outputs[0].url)
        XCTAssertEqual(queue.items.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputs[0].url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputs[1].url.path))
    }

    func testSyntheticPreviewSeedsIncomingHistoryBeforeOpeningChat() {
        let store = store()
        store.loadPreview([["@type": "updateNewMessage", "message": message(100, pending: false, photo: false)]])
        XCTAssertEqual(store.messages[44]?.map(\.id), [100])
    }
    func testMessageViewersRespectServerEligibilityAndOutgoingGroupScope() throws {
        let store = store()
        var message = try XCTUnwrap(MessageItem.parse(textMessage(30 << 20, outgoing: true)))
        XCTAssertTrue(store.canGetMessageViewers(message, properties: ["can_get_viewers": true]))
        // TDLib applies server-configured group size, expiry and participant privacy limits.
        XCTAssertFalse(store.canGetMessageViewers(message, properties: ["can_get_viewers": false]))
        XCTAssertFalse(store.canGetMessageViewers(message, properties: [:]))
        let incoming = try XCTUnwrap(MessageItem.parse(textMessage(31 << 20, outgoing: false)))
        XCTAssertFalse(store.canGetMessageViewers(incoming, properties: ["can_get_viewers": true]))
        message.isSending = true
        XCTAssertFalse(store.canGetMessageViewers(message, properties: ["can_get_viewers": true]))
        message.isSending = false; message.scheduledDate = Date()
        XCTAssertFalse(store.canGetMessageViewers(message, properties: ["can_get_viewers": true]))
        message.scheduledDate = nil
        for type: [String: Any] in [
            ["@type": "chatTypePrivate", "user_id": 2],
            ["@type": "chatTypeSupergroup", "supergroup_id": 55, "is_channel": true],
            ["@type": "chatTypeSupergroup", "supergroup_id": 55, "is_channel": false]
        ] {
            store.handle(["@type": "chat", "id": Int64(44), "title": "测试", "type": type])
            XCTAssertEqual(store.canGetMessageViewers(message, properties: ["can_get_viewers": true]),
                           type.string("@type") == "chatTypeSupergroup" && !type.bool("is_channel"))
        }
    }

    func testMessageViewersSortEarliestFirstExcludeAuthorsAndDeduplicate() {
        let raw: [String: Any] = ["viewers": [
            ["user_id": 9, "view_date": 300], ["user_id": 3, "view_date": 200],
            ["user_id": 9, "view_date": 100], ["user_id": 9, "view_date": 0],
            ["user_id": 4, "view_date": 0], ["user_id": 5, "view_date": 200],
            ["user_id": 1, "view_date": 50], ["user_id": 2, "view_date": 60],
            ["user_id": 0, "view_date": 10]]]
        let viewers = MessageViewerItem.parse(raw, excluding: [1, 2])
        XCTAssertEqual(viewers.map(\.userID), [9, 3, 5, 4])
        XCTAssertEqual(viewers.map(\.readDate), [100, 200, 200, 0])
        XCTAssertEqual(viewers.last?.timeText, "时间未知")
        XCTAssertFalse(viewers[0].timeText.isEmpty)
    }

    func testMessageViewersRequestsAreIsolatedAndErrorsAreNotZeroReaders() throws {
        let store = store()
        let first = try XCTUnwrap(MessageItem.parse(textMessage(30 << 20, outgoing: true)))
        let second = try XCTUnwrap(MessageItem.parse(textMessage(31 << 20, outgoing: true)))
        var firstReaders: [MessageViewerItem]?, secondReaders: [MessageViewerItem]?, firstError: String?
        store.loadMessageViewers(first, properties: ["can_get_viewers": true]) { firstReaders = $0; firstError = $1 }
        let firstRequest = try XCTUnwrap(requests.last { $0.string("@type") == "getMessageViewers" })
        store.loadMessageViewers(second, properties: ["can_get_viewers": true]) { secondReaders = $0; XCTAssertNil($1) }
        let secondRequest = try XCTUnwrap(requests.last { $0.string("@type") == "getMessageViewers" })
        XCTAssertEqual(firstRequest.int64("chat_id"), 44)
        XCTAssertEqual(firstRequest.int64("message_id"), first.id)
        XCTAssertNotEqual(firstRequest.string("@extra"), secondRequest.string("@extra"))
        answer(secondRequest, ["@type": "messageViewers", "viewers": []], in: store)
        XCTAssertEqual(secondReaders, [])
        XCTAssertNil(firstReaders)
        answer(firstRequest, ["@type": "error", "code": 400, "message": "MESSAGE_TOO_OLD"], in: store)
        XCTAssertNil(firstReaders)
        XCTAssertNotNil(firstError)
        store.loadMessageViewers(first, properties: ["can_get_viewers": true]) { firstReaders = $0; firstError = $1 }
        let retry = try XCTUnwrap(requests.last { $0.string("@type") == "getMessageViewers" })
        answer(retry, ["@type": "messageViewers", "viewers": [["user_id": 2, "view_date": 123]]], in: store)
        XCTAssertNil(firstError)
        XCTAssertEqual(firstReaders?.map(\.userID), [2])
        XCTAssertTrue(requests.contains { $0.string("@type") == "getUser" && $0.int64("user_id") == 2 })
    }

    func testIneligibleMessageDoesNotSendViewerRequest() throws {
        let store = store()
        let message = try XCTUnwrap(MessageItem.parse(textMessage(30 << 20, outgoing: true)))
        store.loadMessageViewers(message, properties: ["can_get_viewers": false]) {
            XCTAssertNil($0); XCTAssertNotNil($1)
        }
        XCTAssertFalse(requests.contains { $0.string("@type") == "getMessageViewers" })
    }

    private func reactedMessage(_ counts: [Int], complete: Bool = true, allowed: Bool = true) throws -> MessageItem {
        let types: [MessageReaction] = [.emoji("👍"), .emoji("❤️"), .customEmoji(123), .emoji("🔥")]
        let reactions: [[String: Any]] = counts.enumerated().map { index, count in
            let peers = (0..<min(3, complete ? count : max(0, count - 1))).map {
                MessageReactionSender.user(Int64(100 + index * 3 + $0)).tdlib
            }
            return ["type": types[index].tdlib, "total_count": count, "recent_sender_ids": peers]
        }
        return try XCTUnwrap(MessageItem.parse(textMessage(30 << 20, outgoing: true, extra: [
            "interaction_info": ["reactions": ["reactions": reactions, "can_get_added_reactions": allowed]]])))
    }

    func testSmallCompleteReactionsUseAvatarsAndThresholdsUseCounts() throws {
        for counts in [[1], [2], [3], [1, 2], [1, 1, 1]] {
            XCTAssertTrue(try reactedMessage(counts).showsReactionAvatars, "\(counts)")
        }
        for counts in [[], [4], [1, 3], [2, 2], [1, 1, 1, 1]] {
            XCTAssertFalse(try reactedMessage(counts).showsReactionAvatars, "\(counts)")
        }
        XCTAssertFalse(try reactedMessage([3], complete: false).showsReactionAvatars)
        var sharedSenders = try reactedMessage([3])
        sharedSenders.reactions.append(ReactionItem(reaction: .emoji("❤️"), count: 3, chosen: false,
                                                  recentSenders: sharedSenders.reactions[0].recentSenders))
        XCTAssertTrue(sharedSenders.showsReactionAvatars, "The same three people adding multiple emoji are still three people")
        sharedSenders.reactions.append(ReactionItem(reaction: .emoji("🔥"), count: 1, chosen: false,
                                                   recentSenders: [.user(999)]))
        XCTAssertFalse(sharedSenders.showsReactionAvatars)

    }

    func testReactionSendersParseUsersAndChatsWithoutDuplicatesOrInventedPeers() throws {
        let peers: [[String: Any]] = [MessageReactionSender.user(123).tdlib, MessageReactionSender.chat(123).tdlib,
            MessageReactionSender.user(123).tdlib, ["@type": "messageSenderUser", "user_id": 0], [:]]
        let message = try XCTUnwrap(MessageItem.parse(textMessage(30 << 20, outgoing: false, extra: [
            "interaction_info": ["reactions": ["can_get_added_reactions": true, "reactions": [[
                "type": MessageReaction.customEmoji(99).tdlib, "total_count": 2, "recent_sender_ids": peers]]]]])))
        XCTAssertEqual(message.reactions[0].recentSenders, [.user(123), .chat(123)])
        XCTAssertTrue(message.canGetAddedReactions)
        XCTAssertTrue(message.showsReactionAvatars)
        XCTAssertNil(MessageReactionSender(tdlib: [:]))
    }

    func testReactionMembersPermissionUsesServerFlagAndSupportsIncomingMessages() throws {
        let store = store()
        var message = try reactedMessage([2])
        XCTAssertTrue(store.canGetMessageAddedReactions(message))
        message.outgoing = false
        XCTAssertTrue(store.canGetMessageAddedReactions(message))
        message.canGetAddedReactions = false
        XCTAssertFalse(store.canGetMessageAddedReactions(message))
        message.canGetAddedReactions = true; message.isSending = true
        XCTAssertFalse(store.canGetMessageAddedReactions(message))
        message.isSending = false; message.schedulingWhenOnline = true
        XCTAssertFalse(store.canGetMessageAddedReactions(message))
        message.schedulingWhenOnline = false
        for type: [String: Any] in [
            ["@type": "chatTypePrivate", "user_id": 2],
            ["@type": "chatTypeSupergroup", "supergroup_id": 55, "is_channel": false],
            ["@type": "chatTypeSupergroup", "supergroup_id": 55, "is_channel": true],
            ["@type": "chatTypeSecret", "secret_chat_id": 2, "user_id": 2]] {
            store.handle(["@type": "chat", "id": Int64(44), "title": "测试", "type": type])
            XCTAssertEqual(store.canGetMessageAddedReactions(message),
                type.string("@type") != "chatTypeSecret" && !type.bool("is_channel"))
        }
    }

    func testReactionMemberPagesPreserveCursorTypesAndDistinctSenderIdentities() throws {
        let store = store(), message = try reactedMessage([3])
        var page: MessageAddedReactionsPage?, failure: String?
        store.loadMessageAddedReactions(message) { page = $0; failure = $1 }
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getMessageAddedReactions" })
        XCTAssertEqual(request.int64("chat_id"), 44)
        XCTAssertEqual(request.int64("message_id"), message.id)
        XCTAssertEqual(request.int("limit"), 100)
        XCTAssertTrue(request["reaction_type"] is NSNull)
        XCTAssertEqual(request.string("offset"), "")
        let entries: [[String: Any]] = [
            ["type": MessageReaction.emoji("👍").tdlib, "sender_id": MessageReactionSender.user(2).tdlib],
            ["type": MessageReaction.customEmoji(99).tdlib, "sender_id": MessageReactionSender.user(2).tdlib],
            ["type": MessageReaction.emoji("👍").tdlib, "sender_id": MessageReactionSender.chat(2).tdlib]]
        answer(request, ["@type": "addedReactions", "total_count": 20, "next_offset": "opaque:next", "reactions": entries + [entries[0], [:]]], in: store)
        XCTAssertNil(failure)
        XCTAssertEqual(page?.reactions.count, 3)
        XCTAssertEqual(Set(page?.reactions.map(\.id) ?? []).count, 3)
        XCTAssertEqual(page?.totalCount, 20)
        XCTAssertEqual(page?.nextOffset, "opaque:next")
        XCTAssertTrue(requests.contains { $0.string("@type") == "getUser" && $0.int64("user_id") == 2 })
        XCTAssertTrue(requests.contains { $0.string("@type") == "getChat" && $0.int64("chat_id") == 2 })
        store.loadMessageAddedReactions(message, offset: "opaque:next") { page = $0; failure = $1 }
        let more = try XCTUnwrap(requests.last { $0.string("@type") == "getMessageAddedReactions" })
        XCTAssertEqual(more.string("offset"), "opaque:next")
        answer(more, ["@type": "addedReactions", "reactions": [], "total_count": 20, "next_offset": ""], in: store)
        XCTAssertEqual(page?.nextOffset, "")
    }

    func testReactionMemberRequestsAreIsolatedAndErrorsCanRetryWithoutBecomingZero() throws {
        let store = store(), first = try reactedMessage([1])
        var second = first; second.canGetAddedReactions = false
        store.loadMessageAddedReactions(second) { XCTAssertNil($0); XCTAssertNotNil($1) }
        XCTAssertFalse(requests.contains { $0.string("@type") == "getMessageAddedReactions" })
        var page: MessageAddedReactionsPage?, error: String?, other: MessageAddedReactionsPage?
        store.loadMessageAddedReactions(first) { page = $0; error = $1 }
        let firstRequest = try XCTUnwrap(requests.last)
        store.loadMessageAddedReactions(first) { other = $0; XCTAssertNil($1) }
        let secondRequest = try XCTUnwrap(requests.last)
        XCTAssertNotEqual(firstRequest.string("@extra"), secondRequest.string("@extra"))
        answer(secondRequest, ["@type": "addedReactions", "total_count": 0, "reactions": []], in: store)
        XCTAssertEqual(other?.reactions, [])
        XCTAssertNil(page)
        answer(firstRequest, ["@type": "error", "code": 403], in: store)
        XCTAssertNil(page); XCTAssertNotNil(error)
        store.loadMessageAddedReactions(first) { page = $0; error = $1 }
        let retry = try XCTUnwrap(requests.last)
        answer(retry, ["@type": "addedReactions", "total_count": 0, "reactions": []], in: store)
        XCTAssertNotNil(page); XCTAssertNil(error)
    }

    func testReactionListPermissionRevocationRejectsInFlightResults() throws {
        let store = store()
        try openHistory(in: store)
        let raw = textMessage(30 << 20, outgoing: true, extra: ["interaction_info": ["reactions": [
            "can_get_added_reactions": true, "reactions": [["type": MessageReaction.emoji("👍").tdlib, "total_count": 1]]]]])
        store.handle(["@type": "updateNewMessage", "message": raw])
        let snapshot = try XCTUnwrap(store.message(30 << 20, in: 44))
        var page: MessageAddedReactionsPage?, failure: String?
        store.loadMessageAddedReactions(snapshot) { page = $0; failure = $1 }
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getMessageAddedReactions" })
        store.handle(["@type": "updateMessageInteractionInfo", "chat_id": Int64(44), "message_id": snapshot.id,
                      "interaction_info": ["reactions": ["can_get_added_reactions": false, "reactions": []]]])
        XCTAssertFalse(store.canGetMessageAddedReactions(snapshot), "A stale menu must not override updated server permission")
        answer(request, ["@type": "addedReactions", "total_count": 1, "reactions": [[
            "type": MessageReaction.emoji("👍").tdlib, "sender_id": MessageReactionSender.user(2).tdlib]]], in: store)
        XCTAssertNil(page); XCTAssertNotNil(failure)
    }

    func testInteractionUpdateRefreshesReactionAvatarsAndListEligibility() throws {
        let store = store(), id: Int64 = 30 << 20
        try openHistory(in: store)
        let message = textMessage(id, outgoing: true)
        store.handle(["@type": "updateNewMessage", "message": message])
        let info: [String: Any] = ["reactions": ["can_get_added_reactions": true, "reactions": [[
            "type": MessageReaction.emoji("👍").tdlib, "total_count": 1,
            "recent_sender_ids": [MessageReactionSender.user(2).tdlib]]]]]
        store.handle(["@type": "updateMessageInteractionInfo", "chat_id": Int64(44), "message_id": id, "interaction_info": info])
        XCTAssertTrue(try XCTUnwrap(store.message(id, in: 44)).showsReactionAvatars)
        XCTAssertTrue(try XCTUnwrap(store.message(id, in: 44)).canGetAddedReactions)
        store.handle(["@type": "updateMessageInteractionInfo", "chat_id": Int64(44), "message_id": id,
            "interaction_info": ["reactions": ["can_get_added_reactions": false, "reactions": []]]])
        XCTAssertFalse(try XCTUnwrap(store.message(id, in: 44)).showsReactionAvatars)
        XCTAssertFalse(try XCTUnwrap(store.message(id, in: 44)).canGetAddedReactions)
    }

}

// Message entities use UTF-16 offsets, not Swift Character indices.
extension ChatRegressionTests {
    private func entity(_ type: String, in text: String, substring: String, value: String = "") -> MessageEntity {
        let range = (text as NSString).range(of: substring)
        return MessageEntity(offset: range.location, length: range.length, type: "textEntityType" + type, value: value)
    }

    func testClientMarkdownParsesFormattingAndNamedLinksWithoutBotAPIEscaping() throws {
        let formatted = TelegramFormattedText.parse("😀 **粗体** __斜体__ ~~删除~~ `代码` [Telegram](https://telegram.org)！")
        let text = formatted.string("text")
        XCTAssertEqual(text, "😀 粗体 斜体 删除 代码 Telegram！")
        let entities = formatted.array("entities").compactMap { $0 as? [String: Any] }
        for (kind, label) in [("Bold", "粗体"), ("Italic", "斜体"), ("Strikethrough", "删除"), ("Code", "代码"), ("TextUrl", "Telegram")] {
            let item = try XCTUnwrap(entities.first { $0.object("type").string("@type") == "textEntityType" + kind })
            XCTAssertEqual((text as NSString).substring(with: NSRange(location: item.int("offset"), length: item.int("length"))), label)
        }
        XCTAssertEqual(entities.first { $0.object("type").string("@type") == "textEntityTypeTextUrl" }?.object("type").string("url"), "https://telegram.org/")
    }

    func testUnfinishedMarkdownAndCodeRemainLiteral() {
        XCTAssertEqual(TelegramFormattedText.parse("**未闭合").string("text"), "**未闭合")
        let code = TelegramFormattedText.parse("`[链接](https://example.com) **不是粗体**`")
        XCTAssertEqual(code.string("text"), "[链接](https://example.com) **不是粗体**")
        XCTAssertEqual(code.array("entities").count, 1)
        XCTAssertEqual((code.array("entities").first as? [String: Any])?.object("type").string("@type"), "textEntityTypeCode")
        let source = "**字面文本** [标签](url)"
        XCTAssertEqual(RichMessageText.makeAttributedString(text: source, entities: []).string, source)
    }

    func testNamedLinkOverridesVisibleURLAndPreservesEmojiOffsets() throws {
        let source = "😀 请看 example.com"
        let link = entity("TextUrl", in: source, substring: "example.com", value: "https://telegram.org/faq")
        let rendered = RichMessageText.makeAttributedString(text: source, entities: [link])
        XCTAssertNil(rendered.attribute(.link, at: 0, effectiveRange: nil))
        XCTAssertEqual((rendered.attribute(.link, at: link.offset, effectiveRange: nil) as? URL)?.absoluteString, "https://telegram.org/faq")
        let swiftUI = RichMessageText.makeDisplayString(text: source, entities: [link])
        XCTAssertEqual(swiftUI.runs.compactMap(\.link).map(\.absoluteString), ["https://telegram.org/faq"])
    }

    func testBareLinksAreAbsoluteAndUnsafeSchemesAreNotClickable() throws {
        for (input, expected) in [("example.com/path", "https://example.com/path"),
                                  ("www.example.com", "https://www.example.com"),
                                  ("example.com:8443/path", "https://example.com:8443/path"),
                                  ("//example.com/path", "https://example.com/path"),
                                  ("t.me/telegram", "https://t.me/telegram"),
                                  ("mailto:user@example.com", "mailto:user@example.com")] {
            XCTAssertEqual(RichMessageText.linkURL(input)?.absoluteString, expected)
        }
        for input in ["", "javascript:alert(1)", "data:text/html,test", "file:///tmp/test", "https://", "https://example.com\nother"] {
            XCTAssertNil(RichMessageText.linkURL(input), input)
        }
        let store = store()
        store.openLink(try XCTUnwrap(RichMessageText.linkURL("example.com")))
        XCTAssertEqual(store.browserRequest?.url.host, "example.com")
    }

    func testLongURLWrappingDoesNotChangeDestination() throws {
        let url = "https://example.com/" + String(repeating: "long-path-", count: 10) + "?q=test&v=1"
        let text = "😀 " + url
        for entities in [[], [entity("Url", in: text, substring: url)]] {
            let rendered = RichMessageText.makeAttributedString(text: text, entities: entities)
            XCTAssertTrue(rendered.string.contains("\u{200B}"))
            XCTAssertEqual(rendered.string.replacingOccurrences(of: "\u{200B}", with: ""), text)
            XCTAssertEqual((rendered.attribute(.link, at: 3, effectiveRange: nil) as? URL)?.absoluteString, url)
        }
    }

    func testFallbackLinksDoNotActivateCodeOrReplaceExplicitLinks() throws {
        let text = "https://example.com"
        let plain = RichMessageText.makeAttributedString(text: text, entities: [])
        XCTAssertNotNil(plain.attribute(.link, at: 0, effectiveRange: nil))
        for kind in ["Code", "Pre", "PreCode"] {
            let code = RichMessageText.makeAttributedString(text: text, entities: [entity(kind, in: text, substring: text)])
            XCTAssertNil(code.attribute(.link, at: 0, effectiveRange: nil))
            XCTAssertNotNil(code.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        }
        let invalidLink = RichMessageText.makeAttributedString(text: text, entities: [entity("TextUrl", in: text, substring: text, value: "javascript:alert(1)")])
        XCTAssertNil(invalidLink.attribute(.link, at: 0, effectiveRange: nil))
    }

    func testOverlappingBoldItalicLinksComposeInEitherOrderAndBridgeToSwiftUI() throws {
        let text = "bold both"
        let bold = entity("Bold", in: text, substring: text)
        let italic = entity("Italic", in: text, substring: "both")
        let link = entity("TextUrl", in: text, substring: "both", value: "https://example.com")
        for entities in [[bold, italic, link], [italic, link, bold]] {
            let rendered = RichMessageText.makeAttributedString(text: text, entities: entities)
            let font = try XCTUnwrap(rendered.attribute(.font, at: 5, effectiveRange: nil) as? UIFont)
            XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains([.traitBold, .traitItalic]))
            let display = RichMessageText.makeDisplayString(text: text, entities: entities)
            let run = try XCTUnwrap(display.runs.first { $0.link != nil })
            XCTAssertEqual(run.font, Font(font))
            XCTAssertNotNil(run.foregroundColor)
        }
    }

    func testInvalidEntityRangesCannotOverflowOrSplitEmoji() {
        let text = "😀 ok"
        let malformed = [(Int.max, 1), (1, Int.max), (-1, 2), (0, -1), (1, 1), (0, 99)]
            .map { MessageEntity(offset: $0.0, length: $0.1, type: "textEntityTypeTextUrl", value: "https://example.com") }
        let rendered = RichMessageText.makeAttributedString(text: text, entities: malformed)
        XCTAssertEqual(rendered.string, text)
        rendered.enumerateAttribute(.link, in: NSRange(location: 0, length: rendered.length)) { value, _, _ in
            XCTAssertNil(value)
        }
    }

    func testAllTextSendPathsAndCaptionEditingUseClientMarkdown() throws {
        let store = store()
        let text = "**你好** [官网](https://telegram.org)"
        store.sendText(text, to: 44)
        store.sendThreadText(text, chatID: 44, threadMessageID: 100)
        store.sendForumTopicText(text, key: ForumTopicKey(chatID: 44, topicID: 20))
        store.editText(text, messageID: 100, in: 44)
        store.editCaption(text, messageID: 101, in: 44)
        var payloads = requests.filter { ["sendMessage", "editMessageText"].contains($0.string("@type")) }
            .map { $0.object("input_message_content").object("text") }
        XCTAssertEqual(payloads.count, 4)
        payloads.append(try XCTUnwrap(requests.last { $0.string("@type") == "editMessageCaption" }).object("caption"))
        payloads.append(try XCTUnwrap(DirectMessageContent.text(text)).payload.object("text"))
        payloads.append(DirectMessageContent.file(URL(fileURLWithPath: "/tmp/image.jpg"), kind: .photo, caption: text).payload.object("caption"))
        for payload in payloads {
            XCTAssertEqual(payload.string("text"), "你好 官网")
            XCTAssertEqual(payload.array("entities").count, 2)
        }
    }

    func testEditingRestoresNamedLinkSyntaxAndPreservesUntouchedEntities() throws {
        let store = store()
        let raw: [String: Any] = ["@type": "formattedText", "text": "😀 官网",
            "entities": [["@type": "textEntity", "offset": 3, "length": 2,
                          "type": ["@type": "textEntityTypeTextUrl", "url": "https://telegram.org/"]],
                         ["@type": "textEntity", "offset": 3, "length": 2,
                          "type": ["@type": "textEntityTypeUnderline"]]]]
        let message = textMessage(100, outgoing: true, extra: ["content": ["@type": "messageText", "text": raw]])
        let parsed = try XCTUnwrap(MessageItem.parse(message))
        store.messages[44] = [parsed]
        XCTAssertTrue(parsed.editableText.contains("[官网](https://telegram.org/)"))
        store.editText(parsed.editableText, messageID: 100, in: 44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "editMessageText" })
        XCTAssertEqual(request.object("input_message_content").object("text") as NSDictionary, raw as NSDictionary)
        store.editText(parsed.editableText + " 更新", messageID: 100, in: 44)
        let edited = try XCTUnwrap(requests.last { $0.string("@type") == "editMessageText" }).object("input_message_content").object("text")
        XCTAssertEqual(edited.string("text"), "😀 官网 更新")
        XCTAssertTrue(edited.array("entities").contains { ($0 as? [String: Any])?.object("type").string("url") == "https://telegram.org/" })
    }
}

extension ChatRegressionTests {
    func testEditedMediaCaptionKeepsMarkdownEntities() throws {
        let store = store()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("format-\(UUID()).jpg")
        try Data([0]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let item = TelegramMediaOutput(url: url, isVideo: false, caption: "**照片** [说明](https://example.com)")
        XCTAssertNil(store.sendEditedMedia([item], to: 44))
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessage" })
        let caption = request.object("input_message_content").object("caption")
        XCTAssertEqual(caption.string("text"), "照片 说明")
        XCTAssertEqual(caption.array("entities").count, 2)
    }

    func testRichMessageTextVisualSnapshot() throws {
        let source = "😀 **粗体 Bold** __斜体 Italic__ **__粗斜体 Both__**\n~~删除线~~ `inline code`\n[文字超链接](https://telegram.org/faq) · example.com\nhttps://example.com/a-very-long-link-that-needs-to-wrap-without-changing-the-target?q=hello"
        let message = try XCTUnwrap(MessageItem.parse(textMessage(100, outgoing: false,
            extra: ["content": ["@type": "messageText", "text": TelegramFormattedText.parse(source)]])))
        for scheme in [ColorScheme.light, .dark] {
            let content = VStack(alignment: .leading, spacing: 20) {
                Text("消息格式与超链接").font(.headline)
                RichMessageText(text: message.text, entities: message.entities)
                    .padding(12).background(Color(uiColor: WeUIStyle.bubbleIncoming), in: RoundedRectangle(cornerRadius: 8))
                Text("图片说明同样使用此渲染器").font(.caption).foregroundStyle(.secondary)
            }
            .padding(20).frame(width: 360, alignment: .leading)
            .background(WeUIStyle.background).environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertLessThan(image.size.height, 600)
            let attachment = XCTAttachment(image: image)
            attachment.name = "message-formatting-\(scheme)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}


extension ChatRegressionTests {
    func testFileCaptionFontSizeAndDecorationSurviveSwiftUIConversion() throws {
        let text = "under strike code"
        let entities = [entity("Underline", in: text, substring: "under"),
                        entity("Strikethrough", in: text, substring: "strike"),
                        entity("Code", in: text, substring: "code")]
        let rendered = RichMessageText.makeAttributedString(text: text, entities: entities, fontSize: 14)
        XCTAssertEqual((rendered.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize, 14)
        XCTAssertEqual((rendered.attribute(.font, at: 13, effectiveRange: nil) as? UIFont)?.pointSize, 13)
        let display = RichMessageText.makeDisplayString(text: text, entities: entities, fontSize: 14)
        XCTAssertTrue(display.runs.contains { $0.underlineStyle == .single })
        XCTAssertTrue(display.runs.contains { $0.strikethroughStyle == .single })
        XCTAssertTrue(display.runs.contains { $0.backgroundColor != nil })
    }
}


extension ChatRegressionTests {
    func testSpoilerMarkdownSendAndEditRoundTrip() throws {
        let source = "😀 结果：||**秘密** [详情](https://example.com)||"
        let formatted = TelegramFormattedText.parse(source)
        XCTAssertEqual(formatted.string("text"), "😀 结果：秘密 详情")
        let message = try XCTUnwrap(MessageItem.parse(textMessage(100, outgoing: true,
            extra: ["content": ["@type": "messageText", "text": formatted]])))
        // TDLib may split one spoiler span around a nested text URL.
        let spoilers = message.entities.filter { $0.type == "textEntityTypeSpoiler" }
        XCTAssertFalse(spoilers.isEmpty)
        let hidden = try spoilers.map { (message.text as NSString).substring(with: try XCTUnwrap($0.range(in: message.text))) }.joined()
        XCTAssertEqual(hidden, "秘密 详情")
        XCTAssertTrue(message.editableText.contains("||"))
        let reparsed = TelegramFormattedText.parse(message.editableText)
        XCTAssertEqual(reparsed as NSDictionary, formatted as NSDictionary)
        let store = store()
        store.messages[44] = [message]
        store.sendText(source, to: 44)
        store.editText(message.editableText + "！", messageID: 100, in: 44)
        store.editCaption(source, messageID: 101, in: 44)
        let sends = requests.filter { ["sendMessage", "editMessageText", "editMessageCaption"].contains($0.string("@type")) }
        XCTAssertEqual(sends.count, 3)
        for request in sends {
            let text = request.string("@type") == "editMessageCaption" ? request.object("caption") : request.object("input_message_content").object("text")
            XCTAssertTrue(text.array("entities").contains { ($0 as? [String: Any])?.object("type").string("@type") == "textEntityTypeSpoiler" })
        }
    }

    func testSpoilerConcealsEmojiAndWrappedLinksUntilExplicitReveal() throws {
        let hidden = "😀 秘密 https://example.com/this-is-a-very-long-url-that-wraps-to-several-lines"
        let text = "公开 example.org\n" + hidden + "\n结束"
        let entities = [entity("Spoiler", in: text, substring: hidden), entity("Bold", in: text, substring: "秘密")]
        let attributed = RichMessageText.makeAttributedString(text: text, entities: entities)
        let view = SpoilerTextView()
        view.frame = CGRect(x: 0, y: 0, width: 220, height: 500)
        view.setContent(attributed, id: 1)
        view.layoutIfNeeded()
        let rects = view.spoilerLayout.spoilerRects(in: view.textContainer)
        XCTAssertGreaterThan(rects.count, 1)
        XCTAssertTrue(view.hasHiddenSpoilers)
        XCTAssertFalse(view.isSelectable)
        XCTAssertEqual(view.accessibilityLabel, "公开 example.org\n［剧透］\n结束")
        let hiddenGlyphs = view.spoilerLayout.hiddenGlyphRanges(in: view.layoutManager.glyphRange(for: view.textContainer))
        XCTAssertFalse(hiddenGlyphs.isEmpty)
        let emojiRange = (attributed.string as NSString).range(of: "😀")
        let emojiGlyphs = view.layoutManager.glyphRange(forCharacterRange: emojiRange, actualCharacterRange: nil)
        XCTAssertTrue(hiddenGlyphs.contains { NSIntersectionRange($0, emojiGlyphs) == emojiGlyphs })
        var opened: [URL] = []
        view.onOpenLink = { opened.append($0) }
        let publicLink = (attributed.string as NSString).range(of: "example.org")
        let publicRect = view.layoutManager.boundingRect(forGlyphRange: view.layoutManager.glyphRange(forCharacterRange: publicLink, actualCharacterRange: nil), in: view.textContainer)
        view.activate(at: CGPoint(x: publicRect.minX + 2, y: publicRect.midY))
        XCTAssertEqual(opened.count, 1)
        XCTAssertTrue(view.hasHiddenSpoilers)
        view.activate(at: CGPoint(x: 219, y: 490))
        XCTAssertTrue(view.hasHiddenSpoilers)
        let before = view.sizeThatFits(CGSize(width: 220, height: 500))
        let rect = try XCTUnwrap(rects.last)
        view.activate(at: CGPoint(x: rect.minX + 2, y: rect.midY))
        XCTAssertFalse(view.hasHiddenSpoilers)
        XCTAssertTrue(view.isSelectable)
        XCTAssertEqual(opened.count, 1, "The reveal tap must not follow a concealed link")
        XCTAssertTrue(view.accessibilityLabel?.contains("秘密") == true)
        XCTAssertEqual(view.sizeThatFits(CGSize(width: 220, height: 500)), before)
        view.activate(at: CGPoint(x: rect.minX + 2, y: rect.midY))
        XCTAssertEqual(opened.count, 2)
        view.setContent(attributed, id: 1)
        XCTAssertFalse(view.hasHiddenSpoilers, "An unrelated SwiftUI update must not hide revealed text")
        view.setContent(attributed, id: 2)
        XCTAssertTrue(view.hasHiddenSpoilers, "A recycled view must conceal the next message")
        XCTAssertTrue(view.accessibilityActivate())
        XCTAssertFalse(view.hasHiddenSpoilers)
    }

    func testSpoilerCaptionAndInvalidEntityRanges() {
        let text = "😀 caption"
        let entities = [entity("Spoiler", in: text, substring: text), entity("Strikethrough", in: text, substring: "caption")]
        for attributed in [RichMessageText.makeAttributedString(text: text, entities: entities, fontSize: 14),
                           GalleryCaption.attributed(text, entities: entities)] {
            XCTAssertEqual(attributed.attribute(.wegramSpoiler, at: 0, effectiveRange: nil) as? Bool, true)
            let view = SpoilerTextView()
            view.setContent(attributed)
            XCTAssertTrue(view.hasHiddenSpoilers)
            XCTAssertEqual(view.accessibilityLabel, "［剧透］")
        }
        let invalid = [MessageEntity(offset: Int.max, length: 2, type: "textEntityTypeSpoiler", value: ""),
                       MessageEntity(offset: 1, length: 1, type: "textEntityTypeSpoiler", value: "")]
        let view = SpoilerTextView()
        view.setContent(GalleryCaption.attributed(text, entities: invalid))
        XCTAssertFalse(view.hasHiddenSpoilers)
        XCTAssertEqual(view.accessibilityLabel, text)
    }

    func testSpoilerVisualSnapshotsLightDarkAndReveal() throws {
        let source = "公开文字 · [正常链接](https://example.org)\n||😀 剧透内容 **粗体** [隐藏链接](https://example.com)\n这段很长的隐藏内容应当跨行遮盖，不露出表情或文字。||\n不隐藏的结尾 · ||سر مخفي||"
        let message = try XCTUnwrap(MessageItem.parse(textMessage(100, outgoing: false,
            extra: ["content": ["@type": "messageText", "text": TelegramFormattedText.parse(source)]])))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 400))
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }
        for style in [UIUserInterfaceStyle.light, .dark] {
            window.overrideUserInterfaceStyle = style
            controller.overrideUserInterfaceStyle = style
            controller.view.backgroundColor = .systemGroupedBackground
            let view = SpoilerTextView()
            view.overrideUserInterfaceStyle = style
            view.backgroundColor = WeUIStyle.bubbleIncoming
            view.layer.cornerRadius = 8
            view.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
            view.setContent(RichMessageText.makeAttributedString(text: message.text, entities: message.entities))
            controller.view.addSubview(view)
            for width in [CGFloat(335), CGFloat(660)] {
                window.frame.size.width = width + 40
                controller.view.frame = CGRect(x: 0, y: 0, width: width + 40, height: 400)
                view.frame = CGRect(x: 20, y: 40, width: width, height: 300)
                view.frame.size.height = ceil(view.sizeThatFits(CGSize(width: width, height: 1000)).height)
                view.layoutIfNeeded()
                XCTAssertFalse(view.spoilerLayout.spoilerRects(in: view.textContainer).isEmpty)
                XCTAssertEqual(view.traitCollection.userInterfaceStyle, style)
                controller.view.layoutIfNeeded()
                let image = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { context in
                    controller.view.layer.render(in: context.cgContext)
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "spoiler-\(style == .dark ? "dark" : "light")-\(Int(width))-hidden"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            view.revealSpoilers(animated: false)
            XCTAssertTrue(view.spoilerLayout.spoilerRects(in: view.textContainer).isEmpty)
            controller.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { context in
                controller.view.layer.render(in: context.cgContext)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "spoiler-\(style == .dark ? "dark" : "light")-revealed"
            attachment.lifetime = .keepAlways
            add(attachment)
            view.removeFromSuperview()
        }
    }
}


extension ChatRegressionTests {
    func testSpoilerSwiftUIHostingLayout() throws {
        let text = "公开文字 😀 隐藏文字和一个比较长的剧透段落，用于检查窄屏气泡。"
        let entities = [entity("Spoiler", in: text, substring: "😀 隐藏文字和一个比较长的剧透段落，用于检查窄屏气泡。")]
        let content = VStack(alignment: .leading, spacing: 12) {
            Text("剧透消息").font(.headline)
            RichMessageText(text: text, entities: entities)
                .padding(12).background(Color(uiColor: WeUIStyle.bubbleIncoming), in: RoundedRectangle(cornerRadius: 8))
            Text("消息后的正常内容")
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(WeUIStyle.background)
        let host = UIHostingController(rootView: content)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 400))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        func findSpoiler(_ view: UIView) -> SpoilerTextView? {
            if let text = view as? SpoilerTextView { return text }
            return view.subviews.lazy.compactMap { findSpoiler($0) }.first
        }
        let view = try XCTUnwrap(findSpoiler(host.view))
        XCTAssertGreaterThan(view.bounds.height, 30)
        XCTAssertLessThan(view.bounds.width, 335)
        XCTAssertTrue(view.hasHiddenSpoilers)
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "spoiler-swiftui-bubble"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension ChatRegressionTests {
    private func applying(_ edit: ComposerEdit, to text: String) -> String {
        (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    func testComposerFormatsUnicodeAndToggleRoundTrip() throws {
        let text = "前缀 👨‍👩‍👧‍👦 中文 العربية 后缀"
        let range = (text as NSString).range(of: "👨‍👩‍👧‍👦 中文 العربية")
        let types = ["textEntityTypeBold", "textEntityTypeItalic", "textEntityTypeStrikethrough",
                     "textEntityTypeSpoiler", "textEntityTypeCode", "textEntityTypePre"]
        for (format, type) in zip(ComposerFormat.allCases, types) {
            let edit = try XCTUnwrap(ComposerEdit.format(format, text: text, range: range))
            let result = applying(edit, to: text)
            let parsed = TelegramFormattedText.parse(result)
            XCTAssertEqual(parsed.string("text"), text, format.rawValue)
            XCTAssertTrue(parsed.array("entities").contains { ($0 as? [String: Any])?.object("type").string("@type") == type }, format.rawValue)
            XCTAssertEqual((result as NSString).substring(with: edit.selection), (text as NSString).substring(with: range))
            let remove = try XCTUnwrap(ComposerEdit.format(format, text: result, range: edit.selection))
            XCTAssertEqual(applying(remove, to: result), text)
            XCTAssertEqual(remove.selection, range)
        }
    }

    func testComposerNestedFormatsAndInvalidSelections() throws {
        let text = "**中文 😀**"
        let edit = try XCTUnwrap(ComposerEdit.format(.spoiler, text: text, range: NSRange(location: 2, length: 5)))
        let parsed = TelegramFormattedText.parse(applying(edit, to: text))
        XCTAssertEqual(parsed.string("text"), "中文 😀")
        XCTAssertEqual(Set(parsed.array("entities").compactMap { ($0 as? [String: Any])?.object("type").string("@type") }),
                       Set(["textEntityTypeBold", "textEntityTypeSpoiler"]))
        for range in [NSRange(location: NSNotFound, length: 2), NSRange(location: 0, length: Int.max),
                      NSRange(location: 1, length: 1), NSRange(location: 0, length: 0)] {
            XCTAssertNil(ComposerEdit.format(.bold, text: "😀文字", range: range))
        }
        XCTAssertNil(ComposerEdit.format(.code, text: "a\nb", range: NSRange(location: 0, length: 3)))
        XCTAssertNil(ComposerEdit.format(.pre, text: "a```b", range: NSRange(location: 0, length: 5)))
        XCTAssertNil(ComposerEdit.format(.code, text: "a`b", range: NSRange(location: 0, length: 3)))
    }


    func testComposerAmbiguousDelimitersDoNotCorruptText() throws {
        for (format, text) in [(ComposerFormat.bold, "a**b"), (.italic, "a__b"), (.spoiler, "a||b"), (.strikethrough, "a~~b")] {
            XCTAssertNil(ComposerEdit.format(format, text: text, range: NSRange(location: 0, length: text.utf16.count)))
        }
        for format in [ComposerFormat.code, .pre] {
            let text = "**literal**"
            let edit = try XCTUnwrap(ComposerEdit.format(format, text: text, range: NSRange(location: 0, length: text.utf16.count)))
            XCTAssertEqual(TelegramFormattedText.parse(edit.replacement).string("text"), text)
        }
    }

    func testComposerLinksValidationEditingAndMarkdownSend() throws {
        let text = "前面 官网😀 后面"
        let range = (text as NSString).range(of: "官网😀")
        let edit = try XCTUnwrap(ComposerEdit.link(text: text, range: range, url: "https://example.com/a(b)?x=1&y=2"))
        let linked = applying(edit, to: text)
        let parsed = TelegramFormattedText.parse(linked)
        XCTAssertEqual(parsed.string("text"), text)
        XCTAssertTrue(linked.contains("a%28b%29"))
        let existing = try XCTUnwrap(ComposerEdit.existingLink(text: linked, range: edit.selection))
        XCTAssertEqual(existing.url, "https://example.com/a%28b%29?x=1&y=2")
        let changed = try XCTUnwrap(ComposerEdit.link(text: linked, range: edit.selection, url: "telegram.org"))
        let result = applying(changed, to: linked)
        XCTAssertEqual(result, "前面 [官网😀](https://telegram.org) 后面")
        XCTAssertEqual(TelegramFormattedText.parse(result).string("text"), text)
        for url in ["", "https://", "javascript:alert(1)", "file:///tmp/a", "data:text/html,hi", "https://example.com/\nsecret"] {
            XCTAssertNil(ComposerEdit.link(text: text, range: range, url: url), url)
        }
        let store = store()
        store.sendText(result, to: 44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "sendMessage" })
        XCTAssertEqual(request.object("input_message_content").object("text").string("text"), text)
        XCTAssertEqual(request.object("input_message_content").object("text").array("entities").count, 1)
    }

    func testComposerLinkLabelsDoNotLoseMarkdownOrUnicode() throws {
        for label in ["👩🏽‍💻 中文", "**粗体**", "||秘密||", "方括号[测试]", "左]右", "a](b"] {
            let edit = ComposerEdit.link(text: label, range: NSRange(location: 0, length: label.utf16.count), url: "https://telegram.org")
            if let edit {
                XCTAssertEqual(TelegramFormattedText.parse(edit.replacement).string("text"), TelegramFormattedText.parse(label).string("text"), label)
            } else {
                // Unrepresentable labels are rejected by the dialog, never corrupted.
                XCTAssertTrue(label.contains("]"), label)
            }
        }
    }

    func testComposerClearFormattingPreservesUnicodeAndSurroundingDraft() throws {
        let text = "**前面** **||[你好😀](https://telegram.org)||** __后面__"
        let range = (text as NSString).range(of: "你好😀")
        let edit = try XCTUnwrap(ComposerEdit.clearFormatting(text: text, range: range))
        let result = applying(edit, to: text)
        XCTAssertEqual(result, "**前面** 你好😀 __后面__")
        XCTAssertEqual((result as NSString).substring(with: edit.selection), "你好😀")
        let parsed = TelegramFormattedText.parse(result)
        XCTAssertEqual(parsed.string("text"), TelegramFormattedText.parse(text).string("text"))
        XCTAssertEqual(parsed.array("entities").count, 2)
        for source in ["**粗体** 和 __斜体__", "`中文😀`", "```\n第一行\n第二行```", "[官网](https://telegram.org)"] {
            let edit = try XCTUnwrap(ComposerEdit.clearFormatting(text: source, range: NSRange(location: 0, length: source.utf16.count)))
            let cleared = applying(edit, to: source)
            XCTAssertEqual(cleared, TelegramFormattedText.parse(source).string("text"))
            XCTAssertTrue(TelegramFormattedText.parse(cleared).array("entities").isEmpty)
        }
    }

    func testComposerClearFormattingRejectsLiteralCodeAndPartialSpans() {
        for source in ["普通文字😀", "`**literal**`", "**Hello world**", "**a**b**"] {
            let range: NSRange
            if source == "**Hello world**" { range = (source as NSString).range(of: "Hello") }
            else if source == "**a**b**" { range = (source as NSString).range(of: "b") }
            else { range = NSRange(location: 0, length: source.utf16.count) }
            XCTAssertNil(ComposerEdit.clearFormatting(text: source, range: range), source)
        }
        XCTAssertNil(ComposerEdit.clearFormatting(text: "**😀**", range: NSRange(location: 3, length: 1)))
        XCTAssertNil(ComposerEdit.clearFormatting(text: "**文字**", range: NSRange(location: NSNotFound, length: 2)))
    }

    func testComposerClearMenuAvailabilityAndStaleDraftGuard() throws {
        let view = ComposerTextView()
        view.text = "**文字😀**"
        let range = (view.text as NSString).range(of: "文字😀")
        view.selectedRange = range
        let menu = try XCTUnwrap(view.textView(view, editMenuForTextIn: range, suggestedActions: []))
        let format = try XCTUnwrap(menu.children.first as? UIMenu)
        let clear = try XCTUnwrap(format.children.last as? UIAction)
        XCTAssertEqual(clear.title, "清除格式")
        XCTAssertFalse(clear.attributes.contains(.disabled))
        let button = UIButton()
        button.addAction(clear, for: .touchUpInside)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(view.text, "文字😀")
        XCTAssertEqual(view.selectedRange, NSRange(location: 0, length: 4))
        let plainMenu = try XCTUnwrap(view.textView(view, editMenuForTextIn: view.selectedRange, suggestedActions: []))
        let plainFormat = try XCTUnwrap(plainMenu.children.first as? UIMenu)
        XCTAssertTrue(try XCTUnwrap(plainFormat.children.last as? UIAction).attributes.contains(.disabled))
        view.text = "另一份草稿"
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(view.text, "另一份草稿")
    }

    func testComposerNativeMenuAndIMEGuard() throws {
        let view = ComposerTextView()
        view.text = "中文😀"
        let range = NSRange(location: 0, length: view.text.utf16.count)
        view.selectedRange = range
        let copy = UIAction(title: "复制") { _ in }
        let menu = try XCTUnwrap(view.textView(view, editMenuForTextIn: range, suggestedActions: [copy]))
        XCTAssertTrue(menu.children.first === copy)
        let formatMenu = try XCTUnwrap(menu.children.last as? UIMenu)
        XCTAssertEqual(formatMenu.title, "格式")
        XCTAssertEqual(formatMenu.children.map(\.title), ["粗体", "斜体", "删除线", "剧透", "链接…", "等宽", "代码块", "清除格式"])
        let button = UIButton()
        button.addAction(try XCTUnwrap(formatMenu.children[3] as? UIAction), for: .touchUpInside)
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(view.text, "||中文😀||")
        // A menu opened on an older draft must not format a subsequently restored draft.
        view.text = "另一份草稿"
        button.sendActions(for: .touchUpInside)
        XCTAssertEqual(view.text, "另一份草稿")
        XCTAssertEqual(view.textView(view, editMenuForTextIn: NSRange(location: 0, length: 0), suggestedActions: [copy])?.children.count, 1)
        view.allowsFormatting = false
        XCTAssertEqual(view.textView(view, editMenuForTextIn: range, suggestedActions: [copy])?.children.count, 1)
        view.allowsFormatting = true
        view.text = ""
        view.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0))
        XCTAssertNotNil(view.markedTextRange)
        let markedRange = NSRange(location: 0, length: view.text.utf16.count)
        XCTAssertEqual(view.textView(view, editMenuForTextIn: markedRange, suggestedActions: [copy])?.children.count, 1)
        let before = view.text
        view.apply(try XCTUnwrap(ComposerEdit.format(.bold, text: view.text, range: markedRange)))
        XCTAssertEqual(view.text, before)
        view.unmarkText()
    }

    func testComposerUIKitUndoAndRedoPreserveDraft() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 500))
        let controller = UIViewController()
        let view = ComposerTextView()
        window.rootViewController = controller
        controller.view.addSubview(view)
        view.frame = CGRect(x: 20, y: 80, width: 320, height: 100)
        window.makeKeyAndVisible()
        defer { view.resignFirstResponder(); window.isHidden = true }
        view.becomeFirstResponder()
        view.text = "你好😀"
        let original = view.text!
        var draft = original
        view.onChange = { draft = $0 }
        let undo = try XCTUnwrap(view.undoManager)
        undo.removeAllActions()
        undo.beginUndoGrouping()
        view.apply(try XCTUnwrap(ComposerEdit.format(.bold, text: original, range: NSRange(location: 0, length: original.utf16.count))))
        undo.endUndoGrouping()
        XCTAssertEqual(draft, "**你好😀**")
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertEqual(view.text, original)
        XCTAssertEqual(draft, original)
        undo.redo()
        XCTAssertEqual(view.text, "**你好😀**")
        XCTAssertEqual(draft, view.text)
        view.selectedRange = (view.text as NSString).range(of: original)
        undo.beginUndoGrouping()
        view.apply(try XCTUnwrap(ComposerEdit.clearFormatting(text: view.text, range: view.selectedRange)))
        undo.endUndoGrouping()
        XCTAssertEqual(draft, original)
        undo.undo()
        XCTAssertEqual(view.text, "**你好😀**")
        XCTAssertEqual(draft, view.text)
        undo.redo()
        XCTAssertEqual(view.text, original)
        XCTAssertEqual(draft, original)
    }

    func testComposerSmallPhoneLandscapeAndDynamicTypeSizing() throws {
        for size in [CGSize(width: 375, height: 667), CGSize(width: 812, height: 375)] {
            for category: UIContentSizeCategory in [.large, .accessibilityExtraExtraExtraLarge] {
                let traits = UITraitCollection(preferredContentSizeCategory: category)
                let view = ComposerTextView()
                view.font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
                view.maxLines = 4
                view.text = String(repeating: "中文😀 text\n", count: 20)
                let width = size.width - 24
                let capped = view.composerSize(width: width)
                XCTAssertEqual(capped.width, width)
                XCTAssertEqual(capped.height, ceil(view.font!.lineHeight) * 4)
                XCTAssertTrue(view.isScrollEnabled)
                view.text = ""
                view.refresh()
                let emptyHeight = view.composerSize(width: width).height
                XCTAssertGreaterThanOrEqual(emptyHeight, ceil(view.font!.lineHeight))
                XCTAssertLessThan(emptyHeight, ceil(view.font!.lineHeight) * 2)
                XCTAssertFalse(view.isScrollEnabled)
                XCTAssertFalse(view.placeholderLabel.isHidden)
            }
        }
    }

    func testComposerMultilineLayoutAndVisualSnapshot() throws {
        for style: UIUserInterfaceStyle in [.light, .dark] {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
            let host = UIHostingController(rootView: MessageComposer(text: .constant("选中文字 → 格式\n**粗体**  ||剧透||  [官网](https://telegram.org)"), placeholder: "消息", maxLines: 4)
                .padding(12).background(WeColors.canvas))
            host.overrideUserInterfaceStyle = style
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            func find(_ view: UIView) -> ComposerTextView? {
                if let view = view as? ComposerTextView { return view }
                return view.subviews.lazy.compactMap(find).first
            }
            let view = try XCTUnwrap(find(host.view))
            XCTAssertGreaterThan(view.bounds.height, 40)
            XCTAssertLessThanOrEqual(view.bounds.height, ceil(view.font!.lineHeight) * 4 + 1)
            XCTAssertTrue(view.placeholderLabel.isHidden)
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "composer-\(style == .dark ? "dark" : "light")"
            attachment.lifetime = .keepAlways
            add(attachment)
            view.text = String(repeating: "多行文字测试😀\n", count: 20)
            let capped = view.composerSize(width: 180)
            XCTAssertLessThanOrEqual(capped.height, ceil(view.font!.lineHeight) * 4)
            XCTAssertTrue(view.isScrollEnabled)
            view.text = ""
            view.refresh()
            XCTAssertFalse(view.placeholderLabel.isHidden)
            XCTAssertGreaterThanOrEqual(view.composerSize(width: 180).height, ceil(view.font!.lineHeight))
            XCTAssertLessThan(view.composerSize(width: 180).height, ceil(view.font!.lineHeight) * 2)
            XCTAssertFalse(view.isScrollEnabled)
            window.isHidden = true
        }
    }
}

private final class ComposerTestState: ObservableObject {
    @Published var text = "草稿"
    @Published var focused = false
}

private struct ComposerTestHost: View {
    @ObservedObject var state: ComposerTestState
    var body: some View {
        MessageComposer(text: $state.text, placeholder: "消息", focus: $state.focused)
            .padding(12)
    }
}

extension ChatRegressionTests {
    func testComposerHostedFocusAndExternalDraftUpdates() throws {
        let state = ComposerTestState()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 500))
        let host = UIHostingController(rootView: ComposerTestHost(state: state))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.endEditing(true); window.isHidden = true }
        func settle() {
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        func find(_ view: UIView) -> ComposerTextView? {
            if let view = view as? ComposerTextView { return view }
            return view.subviews.lazy.compactMap(find).first
        }
        settle()
        let view = try XCTUnwrap(find(host.view))
        XCTAssertTrue(view.isEditable)
        let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: window)
        let hit = try XCTUnwrap(window.hitTest(point, with: nil))
        XCTAssertTrue(hit === view || hit.isDescendant(of: view))
        XCTAssertEqual(view.text, state.text)
        XCTAssertFalse(view.isFirstResponder)
        view.becomeFirstResponder()
        settle()
        XCTAssertTrue(state.focused)
        XCTAssertTrue(view.isFirstResponder)
        state.focused = false
        settle()
        XCTAssertFalse(view.isFirstResponder)
        state.focused = true
        settle()
        XCTAssertTrue(view.isFirstResponder)
        state.text = "恢复草稿😀"
        settle()
        XCTAssertEqual(view.text, state.text)
        view.selectedRange = NSRange(location: 0, length: 4)
        view.apply(try XCTUnwrap(ComposerEdit.format(.spoiler, text: view.text, range: view.selectedRange)))
        settle()
        XCTAssertEqual(state.text, "||恢复草稿||😀")
        XCTAssertEqual(view.selectedRange, NSRange(location: 2, length: 4))
        state.text = ""
        settle()
        XCTAssertEqual(view.text, "")
        XCTAssertFalse(view.placeholderLabel.isHidden)
    }
}


extension ChatRegressionTests {
    func testComposerClearsSubmittedTextWhileIMECompositionIsStillMarked() throws {
        let state = ComposerTestState()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 500))
        let host = UIHostingController(rootView: ComposerTestHost(state: state))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.endEditing(true); window.isHidden = true }
        func settle() {
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        func find(_ view: UIView) -> ComposerTextView? {
            if let view = view as? ComposerTextView { return view }
            return view.subviews.lazy.compactMap(find).first
        }
        state.focused = true
        settle()
        let view = try XCTUnwrap(find(host.view))
        view.selectedRange = NSRange(location: 0, length: view.text.utf16.count)
        view.setMarkedText("待发送中文", selectedRange: NSRange(location: 5, length: 0))
        view.textViewDidChange(view)
        settle()
        XCTAssertNotNil(view.markedTextRange)
        XCTAssertEqual(state.text, "待发送中文")

        let store = store()
        store.openChatFromNotification(44)
        XCTAssertEqual(store.requestedChatID, 44)
        func submit() throws -> [String: Any] {
            let submittedText = state.text
            store.sendText(submittedText, to: 44) { sent in
                if sent, state.text == submittedText { state.text = "" }
            }
            return try XCTUnwrap(requests.last { $0.string("@type") == "sendMessage" })
        }
        // A failed request must not discard the draft or its live IME selection.
        answer(try submit(), ["@type": "error", "code": 400, "message": "SEND_FAILED"], in: store)
        settle()
        XCTAssertEqual(state.text, "待发送中文")
        XCTAssertEqual(view.text, state.text)
        XCTAssertNotNil(view.markedTextRange)

        // The send callback clears the SwiftUI draft without dismissing the keyboard.
        answer(try submit(), message(5000, pending: true, photo: false), in: store)
        settle()
        XCTAssertEqual(view.text, "")
        XCTAssertNil(view.markedTextRange)
        XCTAssertFalse(view.placeholderLabel.isHidden)
        XCTAssertTrue(view.isFirstResponder)
        view.unmarkText()
        view.textViewDidChange(view)
        settle()
        XCTAssertEqual(state.text, "", "A late input-method commit must not resurrect the sent draft")

        // An unchanged empty binding is NOT another reset: input services can
        // start composition before their delegate publishes the first character.
        view.delegate = nil // Model a native update before its delegate publishes it.
        view.setMarkedText("下一条候选", selectedRange: NSRange(location: 5, length: 0))
        view.delegate = view
        XCTAssertEqual(state.text, "")
        state.objectWillChange.send()
        settle()
        XCTAssertEqual(view.text, "下一条候选")
        XCTAssertNotNil(view.markedTextRange)
        view.textViewDidChange(view)
        settle()
        let request = try submit()
        view.setMarkedText("继续输入的新草稿", selectedRange: NSRange(location: 8, length: 0))
        view.textViewDidChange(view)
        settle()
        answer(request, message(5001, pending: true, photo: false), in: store)
        settle()
        XCTAssertEqual(state.text, "继续输入的新草稿", "A send reply must not delete later input")
        XCTAssertEqual(view.text, state.text)
        XCTAssertNotNil(view.markedTextRange)

        let nextRequest = try submit()
        view.delegate = nil
        view.setMarkedText("尚未同步的新候选", selectedRange: NSRange(location: 8, length: 0))
        view.delegate = view
        XCTAssertEqual(state.text, "继续输入的新草稿")
        answer(nextRequest, message(5002, pending: true, photo: false), in: store)
        settle()
        XCTAssertEqual(view.text, "尚未同步的新候选", "A reset must not erase newer, unpublished IME text")
        XCTAssertNotNil(view.markedTextRange)
        view.textViewDidChange(view)
        settle()
        XCTAssertEqual(state.text, "尚未同步的新候选")
    }
}

/// Regression coverage for the account-isolation / TDLib-contract audit.
@MainActor
final class AuditFixTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private var suites: [String] = []

    override func tearDown() {
        suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        suites = []
    }

    private func defaults() -> UserDefaults {
        let name = "AuditFixTests.\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func store(privateChat: Bool = false) -> TelegramStore {
        let store = TelegramStore(accountID: UUID().uuidString,
            requestSender: { [weak self] in self?.requests.append($0) }, sessionDefaults: defaults())
        store.stage = .ready
        store.handle(["@type": "chat", "id": Int64(44), "title": "测试",
                      "type": privateChat ? ["@type": "chatTypePrivate", "user_id": 77]
                          : ["@type": "chatTypeBasicGroup", "basic_group_id": 55],
                      "permissions": ChatPermissions.all.tdPermissions])
        return store
    }

    private func last(_ type: String) throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@type") == type })
    }

    private func answer(_ request: [String: Any], _ response: [String: Any], in store: TelegramStore) {
        var raw = response; raw["@extra"] = request["@extra"]; store.handle(raw)
    }

    private func message(_ id: Int64 = 100, failed: Bool = false) -> [String: Any] {
        let state: [String: Any] = failed
            ? ["@type": "messageSendingStateFailed", "error": ["@type": "error", "code": 400, "message": "SEND_FAILED"]]
            : ["@type": "messageSendingStatePending"]
        return ["@type": "message", "id": id, "chat_id": Int64(44), "date": 1_700_000_000,
                "sender_id": ["@type": "messageSenderUser", "user_id": 1], "is_outgoing": true,
                "sending_state": state,
                "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": "test", "entities": []]]]
    }

    func testPrivacyRejectionDoesNotReplaceConfirmedRules() throws {
        let store = store(), setting = "userPrivacySettingShowPhoneNumber"
        store.privacyRules[setting] = [["@type": "userPrivacySettingRuleRestrictAll"]]
        store.setPrivacyRules(setting, rules: [["@type": "userPrivacySettingRuleAllowAll"]])
        store.setPrivacyRules(setting, rules: [])
        XCTAssertEqual(requests.filter { $0.string("@type") == "setUserPrivacySettingRules" }.count, 1)
        XCTAssertEqual(store.privacyRules[setting]?.first?.string("@type"), "userPrivacySettingRuleRestrictAll")
        answer(try last("setUserPrivacySettingRules"), ["@type": "error", "message": "FAILED"], in: store)
        XCTAssertFalse(store.privacyRuleWrites.contains(setting))
        XCTAssertEqual(store.privacyRules[setting]?.first?.string("@type"), "userPrivacySettingRuleRestrictAll")
        XCTAssertEqual(store.errorMessage, "隐私设置未保存，请重试：FAILED")
    }

    func testPrivacySaveWaitsForAuthoritativeRead() throws {
        let store = store(), setting = "userPrivacySettingShowStatus"
        store.setPrivacyRules(setting, rules: [["@type": "userPrivacySettingRuleAllowAll"]])
        answer(try last("setUserPrivacySettingRules"), ["@type": "ok"], in: store)
        XCTAssertTrue(store.privacyRuleWrites.contains(setting))
        XCTAssertNil(store.privacyRules[setting])
        answer(try last("getUserPrivacySettingRules"), ["@type": "userPrivacySettingRules", "rules": [["@type": "userPrivacySettingRuleAllowContacts"]]], in: store)
        XCTAssertEqual(store.privacyRules[setting]?.first?.string("@type"), "userPrivacySettingRuleAllowContacts")
        XCTAssertFalse(store.privacyRuleWrites.contains(setting))
    }

    func testUnblockFailureKeepsBlockedSender() throws {
        let store = store(); store.blockedSenderIDs = [77]
        store.unblockSender(77)
        answer(try last("setMessageSenderBlockList"), ["@type": "error", "message": "FAILED"], in: store)
        XCTAssertEqual(store.blockedSenderIDs, [77])
        store.unblockSender(77)
        answer(try last("setMessageSenderBlockList"), ["@type": "ok"], in: store)
        XCTAssertTrue(store.blockedSenderIDs.isEmpty)
    }

    func testSharedMediaUsesServerCursorEvenForEmptyPageAndRetriesFailure() throws {
        let store = store(), filter = "searchMessagesFilterPhotoAndVideo"
        store.loadSharedMediaPage(chatID: 44, filter: filter)
        answer(try last("searchChatMessages"), ["@type": "foundChatMessages", "messages": [], "next_from_message_id": Int64(777)], in: store)
        XCTAssertFalse(store.sharedMediaReachedEnd(chatID: 44, filter: filter))
        store.loadSharedMediaPage(chatID: 44, filter: filter)
        XCTAssertEqual(try last("searchChatMessages").int64("from_message_id"), 777)
        answer(try last("searchChatMessages"), ["@type": "error", "message": "TEMPORARY"], in: store)
        XCTAssertEqual(store.sharedMediaError(chatID: 44, filter: filter), "加载失败，请重试：TEMPORARY")
        XCTAssertFalse(store.sharedMediaReachedEnd(chatID: 44, filter: filter))
        XCTAssertFalse(store.sharedMediaIsLoading(chatID: 44, filter: filter))
        store.loadSharedMediaPage(chatID: 44, filter: filter)
        XCTAssertEqual(try last("searchChatMessages").int64("from_message_id"), 777)
        answer(try last("searchChatMessages"), ["@type": "foundChatMessages", "messages": [], "next_from_message_id": 0], in: store)
        XCTAssertTrue(store.sharedMediaReachedEnd(chatID: 44, filter: filter))
        XCTAssertNil(store.sharedMediaError(chatID: 44, filter: filter))
    }

    func testSharedMediaResetDiscardsOldResponse() throws {
        let store = store(), filter = "searchMessagesFilterDocument"
        store.loadSharedMediaPage(chatID: 44, filter: filter)
        let old = try last("searchChatMessages")
        store.loadSharedMediaPage(chatID: 44, filter: filter, reset: true)
        let fresh = try last("searchChatMessages")
        answer(old, ["@type": "error", "message": "OLD"], in: store)
        XCTAssertTrue(store.sharedMediaIsLoading(chatID: 44, filter: filter))
        XCTAssertNil(store.sharedMediaError(chatID: 44, filter: filter))
        answer(fresh, ["@type": "foundChatMessages", "messages": [], "next_from_message_id": 0], in: store)
        XCTAssertTrue(store.sharedMediaReachedEnd(chatID: 44, filter: filter))
    }

    func testRawSendDistinguishesFailedFromPendingMessage() throws {
        let store = store(); var result: String?; var calls = 0
        let content: [String: Any] = ["@type": "inputMessageContact"]
        store.sendRawContent(to: 44, content: content) { result = $0; calls += 1 }
        answer(try last("sendMessage"), message(failed: true), in: store)
        XCTAssertEqual(calls, 1); XCTAssertEqual(result, "发送失败，请稍后重试：SEND_FAILED")
        store.sendRawContent(to: 44, content: content) { result = $0; calls += 1 }
        answer(try last("sendMessage"), message(), in: store)
        XCTAssertEqual(calls, 2); XCTAssertNil(result)
    }

    func testAlbumConfirmationShowsTotalAndSubmitsTotalStars() throws {
        let store = store(privateChat: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        try Data([1, 2, 3]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let output = TelegramMediaOutput(url: url, isVideo: false, caption: "", hasSpoiler: false)
        var sent: Bool?
        XCTAssertNil(store.sendEditedMedia([output, output], to: 44, completion: { sent = $0 }))
        let permission = ["@type": "canSendMessageToUserResultUserHasPaidMessages", "outgoing_paid_message_star_count": 7] as [String: Any]
        answer(try last("canSendMessageToUser"), permission, in: store)
        XCTAssertNil(sent)
        XCTAssertEqual(store.paidMessageConfirmation?.messageCount, 2)
        XCTAssertEqual(store.paidMessageConfirmation?.totalStarCount, 14)
        XCTAssertFalse(requests.contains { $0.string("@type") == "sendMessageAlbum" })
        store.confirmPaidMessage()
        answer(try last("canSendMessageToUser"), permission, in: store)
        let album = try last("sendMessageAlbum")
        XCTAssertEqual(album.object("options").int64("paid_message_star_count"), 14)
        answer(album, ["@type": "messages", "messages": [message(100), message(101)]], in: store)
        XCTAssertEqual(sent, true)
    }

    func testAdministratorTagIsSeparateAndReportsPartialFailure() throws {
        let store = store(); var result: String?
        store.promoteMember(chatID: 44, userID: 77, rights: ChatRights(), customTitle: "版主") { result = $0 }
        let status = try last("setChatMemberStatus")
        XCTAssertNil(status.object("status")["custom_title"])
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatMemberTag" })
        answer(status, ["@type": "ok"], in: store)
        let tag = try last("setChatMemberTag")
        XCTAssertEqual(tag.string("tag"), "版主")
        answer(tag, ["@type": "error", "message": "TAG_INVALID"], in: store)
        XCTAssertTrue(result?.contains("权限已保存，但头衔未保存") == true)
    }

    func testMissingClientFinishesLoadingInsteadOfHanging() {
        let store = TelegramStore(accountID: UUID().uuidString, sessionDefaults: defaults())
        store.stage = .ready
        store.loadActiveSessions()
        XCTAssertFalse(store.sessionsLoading)
        XCTAssertFalse(store.errorMessage.isEmpty)
    }

    func testClosingCancelsCallbackOnceAndIgnoresLateReply() throws {
        let store = store(); var results: [String?] = []
        store.sendRawContent(to: 44, content: ["@type": "inputMessageContact"]) { results.append($0) }
        let request = try last("sendMessage")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        XCTAssertEqual(results.count, 1); XCTAssertNotNil(results.first!)
        answer(request, message(), in: store)
        XCTAssertEqual(results.count, 1)
    }

    func testBrowserIDsPersistPerAccountAndStagingDirectoriesDoNotOverlap() {
        let preferences = defaults()
        let one = TelegramStore(accountID: "audit-one", requestSender: { _ in }, sessionDefaults: preferences)
        let reload = TelegramStore(accountID: "audit-one", requestSender: { _ in }, sessionDefaults: preferences)
        let two = store()
        XCTAssertEqual(one.browserDataStoreID, reload.browserDataStoreID)
        XCTAssertNotEqual(one.browserDataStoreID, two.browserDataStoreID)
        XCTAssertNotEqual(one.outgoingDirectory, two.outgoingDirectory)
    }
    func testSubmittedAttachmentSurvivesFailureAndComposerRemoval() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let pending = PendingChatMedia()
        XCTAssertNil(pending.append([TelegramMediaOutput(url: url, isVideo: false, caption: "", hasSpoiler: false)]))
        XCTAssertNotNil(pending.begin(caption: ""))
        pending.markSubmitted()
        pending.complete(sent: false)
        pending.remove(url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testUnsubmittedAttachmentIsDeletedWhenRemoved() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let pending = PendingChatMedia()
        XCTAssertNil(pending.append([TelegramMediaOutput(url: url, isVideo: false, caption: "", hasSpoiler: false)]))
        pending.remove(url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testMalformedRequestCompletesWithoutSending() {
        let store = store(); var result: String?
        store.sendRawContent(to: 44, content: ["@type": "inputMessageContact", "bad": Date()]) { result = $0 }
        XCTAssertNotNil(result)
        XCTAssertFalse(requests.contains { $0.string("@type") == "sendMessage" })
    }

    func testPartiallyRejectedAlbumDoesNotOfferResendOrAnotherPayment() throws {
        let store = store(privateChat: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let output = TelegramMediaOutput(url: url, isVideo: false, caption: "", hasSpoiler: false)
        var results: [Bool] = []
        XCTAssertNil(store.sendEditedMedia([output, output], to: 44, completion: { results.append($0) }))
        answer(try last("canSendMessageToUser"), ["@type": "canSendMessageToUserResultOk"], in: store)
        let album = try last("sendMessageAlbum")
        var rejected = message(101, failed: true)
        var state = rejected.object("sending_state")
        state["required_paid_message_star_count"] = 9
        rejected["sending_state"] = state
        answer(album, ["@type": "messages", "messages": [message(100), rejected]], in: store)
        XCTAssertEqual(results, [false])
        XCTAssertNil(store.paidMessageConfirmation)
        XCTAssertNotNil(store.message(100, in: 44))
        XCTAssertTrue(store.errorMessage.contains("部分消息已提交"))
        XCTAssertEqual(requests.filter { $0.string("@type") == "sendMessageAlbum" }.count, 1)
    }

    func testPrivateSendCloseCompletesOnceAndCannotRestorePaymentPrompt() throws {
        let store = store(privateChat: true)
        var results: [String?] = []
        store.sendRawContent(to: 44, content: ["@type": "inputMessageContact"]) { results.append($0) }
        answer(try last("canSendMessageToUser"), ["@type": "canSendMessageToUserResultOk"], in: store)
        let sent = try last("sendMessage")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        XCTAssertEqual(results.count, 1)
        XCTAssertNotNil(results.first!)
        answer(sent, ["@type": "error", "message": "ALLOW_PAYMENT_REQUIRED_9"], in: store)
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(store.paidMessageConfirmation)
    }

}

extension ChatRegressionTests {
    func testEmptyFilteredChatSearchPaginatesAndKeepsScopes() throws {
        let store = store()
        store.searchMessages("", in: 44, filter: .files, senderID: 12, topicID: 7)
        let first = try XCTUnwrap(requests.last { $0.string("@type") == "searchChatMessages" })
        XCTAssertEqual(first.string("query"), "")
        XCTAssertEqual(first.object("filter").string("@type"), "searchMessagesFilterDocument")
        XCTAssertEqual(first.object("sender_id").int64("user_id"), 12)
        XCTAssertEqual(first.object("topic_id").int("forum_topic_id"), 7)
        answer(first, ["@type": "foundChatMessages", "messages": [message(900, pending: false, photo: false)],
                       "next_from_message_id": Int64(800)], in: store)
        store.loadMoreSearchMessages(in: 44)
        let next = try XCTUnwrap(requests.last { $0.string("@type") == "searchChatMessages" })
        XCTAssertEqual(next.int64("from_message_id"), 800)
        XCTAssertEqual(next.object("filter").string("@type"), "searchMessagesFilterDocument")
        XCTAssertEqual(next.object("sender_id").int64("user_id"), 12)
        answer(next, ["@type": "foundChatMessages", "messages": [message(700, pending: false, photo: false)],
                      "next_from_message_id": 0], in: store)
        XCTAssertEqual(store.searchResults[44]?.map(\.id), [900, 700])
        XCTAssertFalse(store.chatSearchHasMore.contains(44))
    }

    func testClearingChatSearchInvalidatesPendingFilteredRequest() throws {
        let store = store()
        store.searchMessages("", in: 44, filter: .files)
        let old = try XCTUnwrap(requests.last { $0.string("@type") == "searchChatMessages" })
        let count = requests.count
        store.searchMessages("", in: 44)
        XCTAssertEqual(requests.count, count, "Unfiltered empty searches must not request every message")
        answer(old, ["@type": "foundChatMessages", "messages": [message(100, pending: false)],
                     "next_from_message_id": 99], in: store)
        XCTAssertEqual(store.searchResults[44], [])
        XCTAssertFalse(store.chatSearchLoading.contains(44))
        XCTAssertFalse(store.chatSearchHasMore.contains(44))
    }

    func testClearHistoryPreservesConversationAndOtherParticipantsRecords() throws {
        let store = store()
        var calls = 0
        var result: String?
        store.clearChatHistory(44) { result = $0; calls += 1 }
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "deleteChatHistory" })
        XCTAssertFalse(request.bool("remove_from_chat_list"))
        XCTAssertFalse(request.bool("revoke"))
        answer(request, ["@type": "error", "message": "DENIED"], in: store)
        XCTAssertEqual(calls, 1)
        XCTAssertNotNil(result)
        XCTAssertNotNil(store.chat(by: 44))
    }

    func testDateSearchDoesNotJumpToPreviousDayAndHighlightKeepsUnicode() throws {
        let store = store()
        let date = Date()
        var selected: Int64?
        var error: String?
        store.findChatMessage(on: date, in: 44) { selected = $0; error = $1 }
        var request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatMessageByDate" })
        var raw = message(123, pending: false, photo: false)
        raw["date"] = Int(date.addingTimeInterval(-172800).timeIntervalSince1970)
        answer(request, raw, in: store)
        XCTAssertNil(selected)
        XCTAssertEqual(error, "当天没有聊天记录")
        store.findChatMessage(on: date, in: 44) { selected = $0; error = $1 }
        request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatMessageByDate" })
        raw["date"] = Int(date.timeIntervalSince1970)
        answer(request, raw, in: store)
        XCTAssertEqual(selected, 123)
        XCTAssertNil(error)
        let text = "我👩🏻‍💻看我的 PDF 和 pdf"
        let marked = ChatHistorySearchView.highlight(text, query: "我")
        XCTAssertEqual(String(marked.characters), text)
        XCTAssertEqual(marked.runs.filter { $0.foregroundColor != nil }.count, 2)
        XCTAssertEqual(ChatHistorySearchView.highlight(text, query: "PDF").runs.filter { $0.foregroundColor != nil }.count, 2)
        XCTAssertEqual(ChatHistorySearchView.highlight(text, query: "").runs.count, 1)
    }
}

extension ChatRegressionTests {
    func testHashtagLinksIncludeEmojiGraphemesAndBridgeToSwiftUI() throws {
        let tags = ["#话题", "#hello_123", "#😀", "#👍🏽", "#👨‍👩‍👧‍👦", "#🇹🇼", "#1️⃣", "#❤️", "#咖啡☕️", "#e\u{301}"]
        let text = "前缀😀 " + tags.joined(separator: "， ") + "。"
        let explicit = tags.map { entity("Hashtag", in: text, substring: $0) }
        for entities in [[], explicit] {
            for rendered in [RichMessageText.makeAttributedString(text: text, entities: entities),
                             GalleryCaption.attributed(text, entities: entities)] {
                for tag in tags {
                    let range = (text as NSString).range(of: tag)
                    var effective = NSRange()
                    let url = try XCTUnwrap(rendered.attribute(.link, at: range.location, effectiveRange: &effective) as? URL)
                    XCTAssertEqual(MessageHashtag(url: url)?.query, tag)
                    XCTAssertEqual(effective, range, "The link must cover the entire emoji sequence")
                    XCTAssertNotNil(rendered.attribute(.foregroundColor, at: range.location, effectiveRange: nil))
                }
                XCTAssertNil(rendered.attribute(.link, at: rendered.length - 1, effectiveRange: nil))
            }
            let display = RichMessageText.makeDisplayString(text: text, entities: entities)
            XCTAssertEqual(display.runs.compactMap { $0.link.flatMap { MessageHashtag(url: $0)?.query } }, tags)
        }
    }

    func testHashtagFallbackRespectsBoundariesAndProtectedEntities() throws {
        let text = "# #! ##重复 word#内嵌 _#内嵌 😀#内嵌 #正常！\n(#👍🏽)"
        XCTAssertEqual(MessageHashtag.ranges(in: text, entities: []).map { (text as NSString).substring(with: $0) },
                       ["#正常", "#👍🏽"])
        for kind in ["Code", "Pre", "PreCode", "TextUrl", "Url", "Mention", "MentionName", "EmailAddress", "PhoneNumber", "BotCommand"] {
            let text = "#😀"
            let protected = entity(kind, in: text, substring: text, value: "https://example.com")
            for entities in [[protected], [entity("Hashtag", in: text, substring: text), protected]] {
                XCTAssertTrue(MessageHashtag.ranges(in: text, entities: entities).isEmpty, kind)
                for rendered in [RichMessageText.makeAttributedString(text: text, entities: entities),
                                 GalleryCaption.attributed(text, entities: entities)] {
                    let url = rendered.attribute(.link, at: 0, effectiveRange: nil) as? URL
                    XCTAssertNil(url.flatMap { MessageHashtag(url: $0) }, kind)
                }
            }
        }
        let url = "https://example.com/#话题"
        XCTAssertTrue(MessageHashtag.ranges(in: url, entities: []).isEmpty)
        let rendered = RichMessageText.makeAttributedString(text: url, entities: [])
        XCTAssertEqual((rendered.attribute(.link, at: 0, effectiveRange: nil) as? URL)?.host, "example.com")
    }

    func testHashtagFallbackExtendsEmojiSuffixWithoutBreakingFormatting() throws {
        let text = "😀 #话题👍🏽"
        let tag = "#话题👍🏽"
        let entities = [entity("Hashtag", in: text, substring: "#话题"),
                        entity("Bold", in: text, substring: tag), entity("Spoiler", in: text, substring: tag)]
        let ranges = MessageHashtag.ranges(in: text, entities: entities)
        XCTAssertEqual(ranges, [(text as NSString).range(of: tag)])
        for rendered in [RichMessageText.makeAttributedString(text: text, entities: entities),
                         GalleryCaption.attributed(text, entities: entities)] {
            let url = try XCTUnwrap(rendered.attribute(.link, at: rendered.length - 1, effectiveRange: nil) as? URL)
            XCTAssertEqual(MessageHashtag(url: url)?.query, tag)
            XCTAssertEqual(rendered.attribute(.wegramSpoiler, at: 3, effectiveRange: nil) as? Bool, true)
            XCTAssertTrue((rendered.attribute(.font, at: 3, effectiveRange: nil) as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
        }
    }

    func testHashtagLinkKeepsOriginalQueryAcrossWrappingAndSearch() throws {
        let tag = "#" + String(repeating: "长标签👍🏽", count: 12)
        let rendered = RichMessageText.makeAttributedString(text: tag, entities: [])
        XCTAssertTrue(rendered.string.contains("\u{200B}"))
        let url = try XCTUnwrap(rendered.attribute(.link, at: 0, effectiveRange: nil) as? URL)
        let query = try XCTUnwrap(MessageHashtag(url: url)?.query)
        XCTAssertEqual(query, tag)
        XCTAssertNil(url.fragment)
        let store = store()
        let search = ChatHistorySearchView(store: store, chatID: 44, chat: store.chat(by: 44),
                                          onSelectMessage: { _ in }, onOpenGallery: { _, _ in }, query: query)
        XCTAssertEqual(search.query, tag)
        store.searchMessages(query, in: 44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "searchChatMessages" })
        XCTAssertEqual(request.string("query"), tag)
        XCTAssertEqual(request.int64("chat_id"), 44)
    }

    func testMalformedHashtagLinksAndEntityRangesAreIgnored() {
        for raw in ["https://search_hashtag?hashtag=%23tag", "tg://search_hashtag", "tg://search_hashtag?hashtag=%23",
                    "tg://search_hashtag?hashtag=tag", "tg://search_hashtag?hashtag=%23one%20two"] {
            XCTAssertNil(MessageHashtag(url: URL(string: raw)!))
        }
        let text = "😀 plain"
        let entities = [(Int.max, 1), (0, Int.max), (1, 1), (-1, 2)].map {
            MessageEntity(offset: $0.0, length: $0.1, type: "textEntityTypeHashtag", value: "")
        }
        XCTAssertTrue(MessageHashtag.ranges(in: text, entities: entities).isEmpty)
    }

    func testHashtagMessageVisualSnapshot() throws {
        let text = "消息中的话题标签\n#😀 #👍🏽 #👨‍👩‍👧‍👦 #🇹🇼\n#中文话题 #hello_123 #咖啡☕️"
        for scheme in [ColorScheme.light, .dark] {
            let content = RichMessageText(text: text, entities: [])
                .padding(16).frame(width: 340, alignment: .leading)
                .background(WeUIStyle.background).environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            let attachment = XCTAttachment(image: image)
            attachment.name = "message-hashtags-\(scheme)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

extension ChatRegressionTests {
    func testHashtagTapOpensSearchWithTheOriginalEmojiQuery() async throws {
        let store = store()
        let text = "隐藏 #👍🏽"
        var message = try XCTUnwrap(MessageItem.parse(textMessage(100, outgoing: false,
            extra: ["content": ["@type": "messageText", "text": TelegramFormattedText.plain(text)]])))
        message.entities = [entity("Spoiler", in: text, substring: "隐藏")]
        let host = UIHostingController(rootView: MessageContentView(store: store, message: message, maxWidth: 300, captionAbove: false))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 700))
        window.rootViewController = host
        window.isHidden = false
        defer { host.dismiss(animated: false); window.isHidden = true }
        host.view.layoutIfNeeded()
        func findText(_ view: UIView) -> SpoilerTextView? {
            if let text = view as? SpoilerTextView { return text }
            return view.subviews.lazy.compactMap { findText($0) }.first
        }
        let view = try XCTUnwrap(findText(host.view))
        let url = try XCTUnwrap(view.attributedText.attribute(.link, at: 3, effectiveRange: nil) as? URL)
        let open = try XCTUnwrap(view.onOpenLink)
        open(url)
        for _ in 0..<100 {
            if requests.contains(where: { $0.string("@type") == "searchChatMessages" }) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNotNil(host.presentedViewController)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "searchChatMessages" })
        XCTAssertEqual(request.string("query"), "#👍🏽")
        XCTAssertEqual(request.int64("chat_id"), message.chatID)
        XCTAssertNil(store.browserRequest, "Hashtags must stay inside the chat, not open a browser")
    }
}


private final class PerformanceChangeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var changed = false
    func set() { lock.withLock { changed = true } }
    var value: Bool { lock.withLock { changed } }
}

extension ChatRegressionTests {
    func testHistoryWindowAndCacheStayBoundedWhilePagingAndKeepReadingAnchor() async throws {
        let store = store()
        store.openChat(44)
        let initial = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        answer(initial, ["@type": "messages", "messages": (951...1000).map { textMessage(Int64($0) << 20, outgoing: false) }], in: store)
        for page in 1...17 {
            let anchor = try XCTUnwrap(store.chatHistories[44]?.messageIDs.dropFirst(4).first)
            store.updateHistoryViewport(ChatHistoryViewport(position: .init(messageID: anchor, offset: -12),
                visibleMessageIDs: [anchor], atLatest: false, nearOlder: true, nearNewer: false, settled: true), in: 44)
            store.loadOlderMessages(in: 44)
            let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
            let lower = 951 - page * 50, upper = 1000 - page * 50
            answer(request, ["@type": "messages", "messages": (lower...upper).map { textMessage(Int64($0) << 20, outgoing: false) }], in: store)
            XCTAssertTrue(store.chatHistories[44]?.messageIDs.contains(anchor) == true)
            XCTAssertLessThanOrEqual(store.chatHistories[44]?.messageIDs.count ?? 0, TelegramStore.historyWindowLimit)
        }
        let pending = Int64(2001) << 20
        store.handle(["@type": "updateNewMessage", "message": textMessage(pending, outgoing: true,
            extra: ["sending_state": ["@type": "messageSendingStatePending"]])])
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertLessThanOrEqual(store.messages[44]?.count ?? 0, TelegramStore.messageCacheLimit)
        XCTAssertNotNil(store.message(pending, in: 44))
        XCTAssertEqual(store.chatHistories[44]?.reachedNewest, false, "Trimming newer history must allow it to be fetched again")
    }

    func testInactiveConversationCachesAreEvictedWithoutDroppingActiveHistory() async throws {
        let store = store(); try openHistory(in: store)
        for chatID in Int64(50)...65 {
            store.openChat(chatID)
            var raw = textMessage(chatID << 20, outgoing: false)
            raw["chat_id"] = chatID
            let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
            answer(request, ["@type": "messages", "messages": [raw]], in: store)
        }
        store.openChat(44)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertGreaterThan(store.messages.count, 0)
        XCTAssertLessThanOrEqual(store.messages.count, TelegramStore.cachedConversationLimit + 1)
        XCTAssertNotNil(store.message(65 << 20, in: 65))
        XCTAssertNil(store.message(50 << 20, in: 50))
        XCTAssertNotNil(store.chatHistories[44])
    }

    func testHistoryObservationIgnoresOtherConversationAndStillTracksOwnEdits() throws {
        let store = store(); store.openChat(44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        answer(request, ["@type": "messages", "messages": [textMessage(100, outgoing: false)]], in: store)
        let flag = PerformanceChangeFlag()
        let cacheFlag = PerformanceChangeFlag()
        withObservationTracking { _ = store.historyMessages(in: 44) } onChange: { flag.set() }
        withObservationTracking { _ = store.cachedMessages(in: 44) } onChange: { cacheFlag.set() }
        store.messages[99] = [MessageItem(id: 1, chatID: 99, senderID: 2, text: "other", date: Date(), outgoing: false)]
        XCTAssertFalse(flag.value)
        XCTAssertFalse(cacheFlag.value)
        store.messages[44]?[0].text = "updated"
        XCTAssertTrue(flag.value)
        XCTAssertTrue(cacheFlag.value)
        XCTAssertEqual(store.historyMessages(in: 44).first?.text, "updated")
        XCTAssertEqual(store.cachedMessages(in: 44).first?.text, "updated")
    }

    func testAutomaticMediaPrefetchIsBoundedAndDoesNotCancelExplicitDownloads() throws {
        let store = store(); store.openChat(44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        let page = (1...50).map { index -> [String: Any] in
            var raw = textMessage(Int64(index), outgoing: false)
            func file(_ id: Int) -> [String: Any] { ["id": id, "local": ["path": "", "is_downloading_completed": false]] }
            raw["content"] = ["@type": "messagePhoto", "photo": ["sizes": [
                ["width": 640, "height": 640, "photo": file(index + 1000)],
                ["width": 1280, "height": 1280, "photo": file(index + 100)]
            ]]]
            return raw
        }
        requests.removeAll()
        answer(request, ["@type": "messages", "messages": page], in: store)
        func viewport(_ id: Int64) {
            store.updateHistoryViewport(ChatHistoryViewport(position: .init(messageID: id, offset: 0), visibleMessageIDs: [id],
                atLatest: false, nearOlder: false, nearNewer: false, settled: true), in: 44)
        }
        XCTAssertFalse(requests.contains { $0.string("@type") == "downloadFile" })
        viewport(10)
        let downloads = requests.filter { $0.string("@type") == "downloadFile" }
        XCTAssertEqual(downloads.count, 7, "Only the visible photo and three neighbors each way need previews")
        let explicit = try XCTUnwrap(downloads.first).int64("file_id")
        store.downloadFile(explicit)
        requests.removeAll()
        viewport(40)
        let cancelled = requests.filter { $0.string("@type") == "cancelDownloadFile" }.map { $0.int64("file_id") }
        XCTAssertEqual(cancelled.count, 6)
        XCTAssertFalse(cancelled.contains(explicit))
        store.closeChat(44)
        XCTAssertEqual(requests.filter { $0.string("@type") == "cancelDownloadFile" }.count, 13)
    }

    func testRichTextCacheReusesWorkButSeparatesFormattingInputs() {
        let text = "long-example-without-spaces-abcdefghijklmnopqrstuvwxyz https://example.com"
        let entities = [MessageEntity(offset: 0, length: 4, type: "textEntityTypeBold", value: "")]
        let first = RichMessageText.makeAttributedString(text: text, entities: entities, fontSize: 16)
        XCTAssertTrue(first === RichMessageText.makeAttributedString(text: text, entities: entities, fontSize: 16))
        let large = RichMessageText.makeAttributedString(text: text, entities: entities, fontSize: 22)
        XCTAssertFalse(first === large)
        XCTAssertEqual((large.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize, 22)
        let plain = RichMessageText.makeAttributedString(text: text, entities: [], fontSize: 16)
        XCTAssertNotEqual(first, plain)
    }
}


extension ChatRegressionTests {
    func testPruningKeepsFarAwayQuoteSourcesWhileBoundingOrdinaryMessages() async throws {
        let store = store(); store.openChat(44)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        answer(request, ["@type": "messages", "messages": (901...950).map { textMessage(Int64($0), outgoing: false) }], in: store)
        store.messages[44] = (1...1000).map { id in
            var item = MessageItem(id: Int64(id), chatID: 44, senderID: 2, text: "message \(id)", date: Date(), outgoing: false)
            if id == 901 { item.replyToMessageID = 1 }
            return item
        }
        store.closeChat(44)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(store.message(901, in: 44)?.replyToMessageID, 1)
        XCTAssertNotNil(store.message(1, in: 44), "An on-screen quote must keep its source outside the recent cache tail")
        XCTAssertLessThanOrEqual(store.messages[44]?.count ?? 0, TelegramStore.messageCacheLimit)
    }
}
