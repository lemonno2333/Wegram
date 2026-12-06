import XCTest
@testable import Wegram

@MainActor
final class ForumTypingTests: XCTestCase {
    private func store() -> TelegramStore {
        let defaults = UserDefaults(suiteName: "WegramForumTypingTests.\(UUID().uuidString)")!
        let store = TelegramStore(requestSender: { _ in }, sessionDefaults: defaults)
        store.stage = .ready
        store.userNames[7] = "小明"
        return store
    }

    private func action(topicID: Int32?, type: String) -> [String: Any] {
        var event: [String: Any] = ["@type": "updateChatAction", "chat_id": 50,
                                    "sender_id": ["@type": "messageSenderUser", "user_id": 7],
                                    "action": ["@type": type]]
        if let topicID {
            event["topic_id"] = ["@type": "messageTopicForum", "forum_topic_id": topicID]
        } else {
            event["topic_id"] = NSNull()
        }
        return event
    }

    func testTopicTypingIsScopedToItsTopic() {
        let store = store()
        let key = ForumTopicKey(chatID: 50, topicID: 9)

        store.handle(action(topicID: 9, type: "chatActionTyping"))

        XCTAssertEqual(store.forumTopicActionText(for: key), "小明 正在输入…")
        XCTAssertNil(store.forumTopicActionText(for: ForumTopicKey(chatID: 50, topicID: 10)),
                     "另一个话题不应显示这条输入状态")
        XCTAssertTrue(store.chatActions.isEmpty, "话题输入状态不应出现在主聊天头部")
    }

    func testChatTypingDoesNotLeakIntoTopics() {
        let store = store()

        store.handle(action(topicID: nil, type: "chatActionTyping"))

        XCTAssertTrue(store.forumTopicActions.isEmpty)
        XCTAssertNotNil(store.chatActions[50])
    }

    func testCancelClearsOnlyThatTopic() {
        let store = store()
        let first = ForumTopicKey(chatID: 50, topicID: 9)
        let second = ForumTopicKey(chatID: 50, topicID: 10)

        store.handle(action(topicID: 9, type: "chatActionTyping"))
        store.handle(action(topicID: 10, type: "chatActionRecordingVoiceNote"))
        store.handle(action(topicID: 9, type: "chatActionCancel"))

        XCTAssertNil(store.forumTopicActionText(for: first))
        XCTAssertEqual(store.forumTopicActionText(for: second), "小明 正在录音…")
    }

    func testNewTopicMessageEndsTyping() {
        let store = store()
        let key = ForumTopicKey(chatID: 50, topicID: 9)
        store.handle(action(topicID: 9, type: "chatActionTyping"))

        let message: [String: Any] = ["@type": "message", "id": 1, "chat_id": 50, "date": 1_700_000_100,
                                      "sender_id": ["@type": "messageSenderUser", "user_id": 7],
                                      "topic_id": ["@type": "messageTopicForum", "forum_topic_id": 9],
                                      "content": ["@type": "messageText",
                                                  "text": ["@type": "formattedText", "text": "到了", "entities": []]]]
        store.handle(["@type": "updateNewMessage", "message": message])

        XCTAssertNil(store.forumTopicActionText(for: key))
    }
}
