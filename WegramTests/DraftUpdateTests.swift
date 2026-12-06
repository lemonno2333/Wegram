import XCTest
@testable import Wegram

@MainActor
final class DraftUpdateTests: XCTestCase {
    private func store() -> TelegramStore {
        let defaults = UserDefaults(suiteName: "WegramDraftTests.\(UUID().uuidString)")!
        return TelegramStore(requestSender: { _ in }, sessionDefaults: defaults)
    }

    private func chat(draft: String, order: Int64 = 100) -> [String: Any] {
        ["@type": "chat", "id": 44, "title": "测试聊天",
         "type": ["@type": "chatTypePrivate", "user_id": 44],
         "positions": [["@type": "chatPosition", "list": ["@type": "chatListMain"], "order": order]],
         "permissions": ChatPermissions.all.tdPermissions,
         "draft_message": ["@type": "draftMessage", "date": 1_700_000_000,
                           "content": ["@type": "draftMessageContentText",
                                       "text": ["@type": "formattedText", "text": draft, "entities": []]]]]
    }

    private func draftUpdate(_ text: String, order: Int64) -> [String: Any] {
        ["@type": "updateChatDraftMessage", "chat_id": 44,
         "draft_message": ["@type": "draftMessage", "date": 1_700_000_001,
                           "content": ["@type": "draftMessageContentText",
                                       "text": ["@type": "formattedText", "text": text, "entities": []]]],
         "positions": [["@type": "chatPosition", "list": ["@type": "chatListMain"], "order": order]]]
    }

    func testStaleDraftUpdateDoesNotReplaceActiveLocalDraftButUpdatesPosition() {
        let store = store()
        store.handle(chat(draft: "旧草稿"))
        store.openChat(44)
        store.updateActiveDraftPreview("正在编辑的新草稿", in: 44)

        store.handle(draftUpdate("过期的同步草稿", order: 200))

        XCTAssertEqual(store.chat(by: 44)?.draftText, "正在编辑的新草稿")
        XCTAssertEqual(store.chat(by: 44)?.order, 200)
    }

    func testDraftUpdatesApplyAgainAfterClosingChat() {
        let store = store()
        store.handle(chat(draft: "初始草稿"))
        store.openChat(44)
        store.updateActiveDraftPreview("本地草稿", in: 44)
        store.closeChat(44)

        store.handle(draftUpdate("离开后收到的新草稿", order: 300))

        XCTAssertEqual(store.chat(by: 44)?.draftText, "离开后收到的新草稿")
        XCTAssertEqual(store.chat(by: 44)?.order, 300)
    }
}
