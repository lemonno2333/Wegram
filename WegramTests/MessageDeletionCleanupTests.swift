import XCTest
@testable import Wegram

@MainActor
final class MessageDeletionCleanupTests: XCTestCase {
    private func store() -> TelegramStore {
        let defaults = UserDefaults(suiteName: "WegramDeletionTests.\(UUID().uuidString)")!
        let store = TelegramStore(requestSender: { _ in }, sessionDefaults: defaults)
        store.stage = .ready
        return store
    }

    private func message(_ id: Int64, chatID: Int64) -> MessageItem {
        MessageItem(id: id, chatID: chatID, senderID: 44, text: "消息 \(id)",
                    date: Date(), outgoing: false)
    }

    func testDeleteMessagesPurgesSecondaryCaches() {
        let store = store()
        let chatID: Int64 = 44
        let deleted = message(10, chatID: chatID), kept = message(11, chatID: chatID)
        let other = message(10, chatID: 99)

        store.messages[chatID] = [deleted, kept]
        store.pinnedMessages[chatID] = deleted
        store.pinnedMessageLists[chatID] = [deleted, kept]
        store.scheduledMessages[chatID] = [deleted, kept]
        store.threadMessages[MessageThreadKey(chatID: chatID, messageID: 500)] = [deleted, kept]
        store.forumTopicMessages[ForumTopicKey(chatID: chatID, topicID: 7)] = [deleted, kept]
        store.searchResults[chatID] = [deleted, kept]
        store.globalMessageResults = [deleted, other]
        store.publicMessageResults = [deleted, other]
        store.savedMessagesTagResults = [deleted, kept]
        store.savedTopicMessages = [deleted, kept]
        store.savedPickerItems = [deleted, kept]
        store.sharedMediaItems["\(chatID):media"] = [deleted, kept]
        store.activeReplyMarkup[chatID] = deleted
        store.callHistory = [deleted, kept]
        store.directConversations[DirectMessageKey(chatID: chatID, topicID: 0)] =
            DirectConversationPage(messageIDs: [10, 11])

        store.handle(["@type": "updateDeleteMessages", "chat_id": chatID,
                      "message_ids": [10], "is_permanent": true, "from_cache": false])

        XCTAssertEqual(store.messages[chatID]?.map(\.id), [11])
        XCTAssertNil(store.pinnedMessages[chatID])
        XCTAssertEqual(store.pinnedMessageLists[chatID]?.map(\.id), [11])
        XCTAssertEqual(store.scheduledMessages[chatID]?.map(\.id), [11])
        XCTAssertEqual(store.threadMessages[MessageThreadKey(chatID: chatID, messageID: 500)]?.map(\.id), [11])
        XCTAssertEqual(store.forumTopicMessages[ForumTopicKey(chatID: chatID, topicID: 7)]?.map(\.id), [11])
        XCTAssertEqual(store.searchResults[chatID]?.map(\.id), [11])
        XCTAssertEqual(store.globalMessageResults.map(\.chatScopedID), ["99:10"])
        XCTAssertEqual(store.publicMessageResults.map(\.chatScopedID), ["99:10"])
        XCTAssertEqual(store.savedMessagesTagResults.map(\.id), [11])
        XCTAssertEqual(store.savedTopicMessages.map(\.id), [11])
        XCTAssertEqual(store.savedPickerItems.map(\.id), [11])
        XCTAssertEqual(store.sharedMediaItems["\(chatID):media"]?.map(\.id), [11])
        XCTAssertNil(store.activeReplyMarkup[chatID])
        XCTAssertEqual(store.callHistory.map(\.id), [11])
        XCTAssertEqual(store.directConversations[DirectMessageKey(chatID: chatID, topicID: 0)]?.messageIDs, [11])
    }

    func testDeletingThreadRootRemovesThreadButKeepsOtherThreads() {
        let store = store()
        let chatID: Int64 = 44
        let root = MessageThreadKey(chatID: chatID, messageID: 500)
        let otherRoot = MessageThreadKey(chatID: chatID, messageID: 501)
        store.threadMessages[root] = [message(600, chatID: 99)]
        store.threadMessages[otherRoot] = [message(601, chatID: 99)]
        store.threadUnreadCounts[root] = 3
        store.threadLocations[root] = MessageThreadLocation(chatID: 99, threadID: 500)
        store.threadReachedOldest.insert(root)

        store.handle(["@type": "updateDeleteMessages", "chat_id": chatID,
                      "message_ids": [500], "is_permanent": true, "from_cache": false])

        XCTAssertNil(store.threadMessages[root])
        XCTAssertNil(store.threadUnreadCounts[root])
        XCTAssertNil(store.threadLocations[root])
        XCTAssertFalse(store.threadReachedOldest.contains(root))
        XCTAssertEqual(store.threadMessages[otherRoot]?.map(\.id), [601])
    }

    func testDeletingReplyInDiscussionChatFiltersThreadAndTopicLists() {
        let store = store()
        let thread = MessageThreadKey(chatID: 44, messageID: 500)
        let topic = ForumTopicKey(chatID: 99, topicID: 7)
        store.threadMessages[thread] = [message(600, chatID: 99), message(601, chatID: 99)]
        store.forumTopicMessages[topic] = [message(600, chatID: 99), message(601, chatID: 99)]

        store.handle(["@type": "updateDeleteMessages", "chat_id": 99,
                      "message_ids": [600], "is_permanent": true, "from_cache": false])

        XCTAssertEqual(store.threadMessages[thread]?.map(\.id), [601])
        XCTAssertEqual(store.forumTopicMessages[topic]?.map(\.id), [601])
    }
}
