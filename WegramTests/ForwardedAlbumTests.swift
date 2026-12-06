import XCTest
@testable import Wegram

/// Forwarded channel albums can lose TDLib's positive media_album_id when they
/// appear in the linked discussion group. The fallback must therefore derive a
/// stable negative key from the original channel post.
@MainActor
final class ForwardedAlbumTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private let sourceChatID: Int64 = -1001234

    private func makeStore() -> TelegramStore {
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready
        store.handle(["@type": "chat", "id": Int64(44), "title": "测试群",
                      "type": ["@type": "chatTypeBasicGroup", "basic_group_id": 55],
                      "permissions": ChatPermissions.all.tdPermissions])
        return store
    }

    private func photo(_ id: Int64, chatID: Int64 = 44, originID: Int64? = nil,
                       albumID: Int64 = 0) -> [String: Any] {
        var raw: [String: Any] = ["@type": "message", "id": id, "chat_id": chatID,
                                  "date": 1_700_000_000, "media_album_id": albumID,
                                  "content": ["@type": "messagePhoto", "photo": ["sizes": []],
                                              "caption": ["text": "转发图片"]]]
        if let originID {
            raw["forward_info"] = ["origin": ["@type": "messageOriginChannel", "chat_id": sourceChatID,
                                              "message_id": originID]]
        }
        return raw
    }

    private func answer(_ request: [String: Any], with response: [String: Any], in store: TelegramStore) {
        var raw = response
        raw["@extra"] = request["@extra"]
        store.handle(raw)
    }

    private func originRequest(_ id: Int64) throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@extra") == "album-origin:\(sourceChatID):\(id)" })
    }

    private func loadHistory(_ photos: [[String: Any]], in store: TelegramStore) throws {
        store.navigateHistory(in: 44, to: .latest, animated: false, forceReload: true)
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getChatHistory" })
        answer(request, with: ["@type": "messages", "messages": photos], in: store)
    }

    func testForwardedAlbumKeysAreStableNegativeAndDistinct() {
        let first = TelegramStore.forwardedAlbumID(originChatID: -1001234, albumID: 77)
        let same = TelegramStore.forwardedAlbumID(originChatID: -1001234, albumID: 77)
        let otherAlbum = TelegramStore.forwardedAlbumID(originChatID: -1001234, albumID: 78)
        let otherChat = TelegramStore.forwardedAlbumID(originChatID: -1005678, albumID: 77)

        XCTAssertEqual(first, same)
        XCTAssertLessThan(first, 0)
        XCTAssertNotEqual(first, otherAlbum)
        XCTAssertNotEqual(first, otherChat)
    }

    func testSourceLookupErrorsAreSilentAndKeepVisibleMessages() throws {
        for code in [400, 404, 406, 500] {
            requests = []
            let store = makeStore()
            try loadHistory([photo(100 << 20, originID: 50 << 20)], in: store)
            let before = store.historyMessages(in: 44)
            answer(try originRequest(50 << 20), with: ["@type": "error", "code": code,
                    "message": "Can't access the chat"], in: store)
            XCTAssertTrue(store.errorMessage.isEmpty, "Auxiliary errors must not show an alert (\(code))")
            XCTAssertNil(store.toastMessage)
            XCTAssertEqual(store.stage, .ready)
            XCTAssertNil(store.chatHistories[44]?.error)
            XCTAssertEqual(store.historyMessages(in: 44), before)
            XCTAssertEqual(before.count, 1)
        }
    }

    func testSourceFailureDoesNotOverwriteExistingErrorOrAuthenticationState() throws {
        let store = makeStore()
        store.handle(photo(100 << 20, originID: 50 << 20))
        store.errorMessage = "已有错误"
        store.phoneRequestPending = true
        answer(try originRequest(50 << 20), with: ["@type": "error", "code": 406,
                "message": "Can't access the chat"], in: store)
        XCTAssertEqual(store.errorMessage, "已有错误")
        XCTAssertTrue(store.phoneRequestPending)
    }

    func testFailedLookupStopsWaitingAndIsNotRepeatedWhenCopiesUpdate() throws {
        let store = makeStore()
        let first = photo(100 << 20, originID: 50 << 20)
        let second = photo(101 << 20, originID: 50 << 20)
        store.handle(first)
        answer(try originRequest(50 << 20), with: ["@type": "error", "code": 400,
                "message": "Can't access the chat"], in: store)
        store.handle(first)
        store.handle(second)
        XCTAssertEqual(requests.filter { $0.string("@extra").hasPrefix("album-origin:") }.count, 1)
        // Another lookup later supplies source data. Copies behind the failed
        // request must no longer be retained as waiting for an album response.
        store.handle(photo(50 << 20, chatID: sourceChatID, albumID: 77))
        XCTAssertNil(store.message(100 << 20, in: 44)?.mediaAlbumID)
        XCTAssertNil(store.message(101 << 20, in: 44)?.mediaAlbumID)
        // A fresh copy update can still use genuinely available source data.
        store.handle(second)
        XCTAssertEqual(store.message(101 << 20, in: 44)?.mediaAlbumID,
                       TelegramStore.forwardedAlbumID(originChatID: sourceChatID, albumID: 77))
    }

    func testOneInaccessibleSourceDoesNotBlockOtherAlbumLookups() throws {
        let store = makeStore()
        try loadHistory([photo(100 << 20, originID: 50 << 20), photo(101 << 20, originID: 51 << 20),
                         photo(102 << 20, originID: 52 << 20)], in: store)
        answer(try originRequest(50 << 20), with: ["@type": "error", "code": 400,
                "message": "Can't access the chat"], in: store)
        for origin in [Int64(51 << 20), Int64(52 << 20)] {
            answer(try originRequest(origin), with: photo(origin, chatID: sourceChatID, albumID: 77), in: store)
        }
        let items = store.historyMessages(in: 44)
        XCTAssertEqual(items.map(\.id), [100 << 20, 101 << 20, 102 << 20])
        XCTAssertNil(items[0].mediaAlbumID)
        let expected = TelegramStore.forwardedAlbumID(originChatID: sourceChatID, albumID: 77)
        XCTAssertEqual(items[1].mediaAlbumID, expected)
        XCTAssertEqual(items[2].mediaAlbumID, expected)
        XCTAssertTrue(store.errorMessage.isEmpty)
    }

    func testNewSessionCanRetryAPreviouslyInaccessibleOrigin() throws {
        let store = makeStore()
        let copy = photo(100 << 20, originID: 50 << 20)
        store.handle(copy)
        answer(try originRequest(50 << 20), with: ["@type": "error", "code": 400,
                "message": "Can't access the chat"], in: store)
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        store.stage = .ready
        requests = []
        store.handle(copy)
        XCTAssertEqual(try originRequest(50 << 20).string("@type"), "getMessage")
    }

    func testRealChatAccessErrorIsStillReported() {
        let store = makeStore()
        store.handle(["@type": "error", "code": 400, "message": "Can't access the chat", "@extra": "open-chat:44"])
        XCTAssertEqual(store.errorMessage, "Can't access the chat")
    }
}
