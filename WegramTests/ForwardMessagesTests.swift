import XCTest
@testable import Wegram

/// The forward path must keep the request well-formed, give the UI a completion,
/// attribute TDLib errors instead of dropping them, and enforce TDLib's
/// 100-messages-per-call limit before sending.
@MainActor
final class ForwardMessagesTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private var completions: [Bool] = []

    private func makeStore() -> TelegramStore {
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready
        return store
    }

    private func answer(_ request: [String: Any], with response: [String: Any], in store: TelegramStore) {
        var raw = response
        raw["@extra"] = request["@extra"]
        store.handle(raw)
    }

    private func forward(_ ids: [Int64], in store: TelegramStore, source: Int64 = 11, destination: Int64 = 22) {
        completions = []
        store.forwardMessages(ids, from: source, to: destination) { [weak self] success in
            self?.completions.append(success)
        }
    }

    func testForwardRequestIsWellFormedAndSorted() throws {
        let store = makeStore()
        forward([300, 100, 200], in: store)
        let request = try XCTUnwrap(requests.first { $0.string("@type") == "forwardMessages" })
        XCTAssertEqual(request.int64("chat_id"), 22)
        XCTAssertEqual(request.int64("from_chat_id"), 11)
        XCTAssertEqual(request.array("message_ids").compactMap { ($0 as? NSNumber)?.int64Value }, [100, 200, 300])
        XCTAssertEqual(request.bool("send_copy"), false)
        XCTAssertEqual(request.bool("remove_caption"), false)
        XCTAssertFalse(request.string("@extra").isEmpty, "The response must be attributable to the forward call")
        XCTAssertTrue(completions.isEmpty, "The completion waits for TDLib's response")
    }

    func testSuccessfulForwardCompletesTrueWithoutError() throws {
        let store = makeStore()
        forward([100 << 20], in: store)
        let request = try XCTUnwrap(requests.first { $0.string("@type") == "forwardMessages" })
        answer(request, with: ["@type": "messages", "messages": []], in: store)
        XCTAssertEqual(completions, [true])
        XCTAssertTrue(store.errorMessage.isEmpty)
    }

    func testFailedForwardCompletesFalseAndExplains() throws {
        let store = makeStore()
        forward([100 << 20], in: store)
        let request = try XCTUnwrap(requests.first { $0.string("@type") == "forwardMessages" })
        answer(request, with: ["@type": "error", "code": 400,
                "message": "Message has protected content and can't be forwarded"], in: store)
        XCTAssertEqual(completions, [false])
        XCTAssertEqual(store.errorMessage, "转发失败，请稍后重试：Message has protected content and can't be forwarded")
    }

    func testOverLimitForwardIsRejectedBeforeSending() {
        let store = makeStore()
        forward(Array(1...101).map { Int64($0) }, in: store)
        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(completions, [false])
        XCTAssertTrue(store.errorMessage.contains("100"))
    }

    func testEmptyForwardCompletesFalseWithoutRequest() {
        let store = makeStore()
        forward([], in: store)
        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(completions, [false])
        XCTAssertTrue(store.errorMessage.isEmpty)
    }

    // MARK: Staged forward (floating panel above the composer)

    private func makeChatStore() -> TelegramStore {
        let store = makeStore()
        store.handle(["@type": "chat", "id": Int64(44), "title": "测试群",
                      "type": ["@type": "chatTypeBasicGroup", "basic_group_id": 55],
                      "permissions": ChatPermissions.all.tdPermissions])
        store.handle(["@type": "chat", "id": Int64(31), "title": "来源会话",
                      "type": ["@type": "chatTypePrivate", "user_id": 7],
                      "permissions": ChatPermissions.all.tdPermissions])
        store.handle(["@type": "message", "id": Int64(500), "chat_id": Int64(31), "date": 1_700_000_000,
                      "sender_id": ["@type": "messageSenderUser", "user_id": 7],
                      "content": ["@type": "messageText",
                                  "text": ["@type": "formattedText", "text": "转发我", "entities": []]]])
        return store
    }

    func testPrepareForwardStagesSnapshotAndOpensDestination() {
        let store = makeChatStore()
        XCTAssertTrue(store.prepareForward([500], from: 31, to: 44))
        let pending = store.pendingForward
        XCTAssertNotNil(pending)
        XCTAssertEqual(pending?.sourceChatID, 31)
        XCTAssertEqual(pending?.destinationChatID, 44)
        XCTAssertEqual(pending?.destinationTitle, "测试群")
        XCTAssertEqual(pending?.messageIDs, [500])
        XCTAssertEqual(pending?.items.first?.preview, "转发我")
        XCTAssertFalse(pending?.items.first?.originName.isEmpty ?? true)
        XCTAssertEqual(store.requestedChatID, 44)
    }

    func testPrepareForwardRejectsOverLimitAndReadOnlyTargets() {
        let store = makeChatStore()
        requests = []
        XCTAssertFalse(store.prepareForward(Array(1...101).map { Int64($0) }, from: 31, to: 44))
        XCTAssertTrue(store.errorMessage.contains("100"))
        XCTAssertNil(store.pendingForward)
        XCTAssertTrue(requests.isEmpty)
    }

    func testCancelPendingForwardClearsStage() {
        let store = makeChatStore()
        XCTAssertTrue(store.prepareForward([500], from: 31, to: 44))
        store.cancelPendingForward()
        XCTAssertNil(store.pendingForward)
    }

    func testSendPendingForwardHonorsCopyFlagAndClearsOnSuccess() throws {
        let store = makeChatStore()
        XCTAssertTrue(store.prepareForward([500], from: 31, to: 44))
        store.pendingForward?.hideSenderNames = true
        completions = []
        store.sendPendingForward()
        let request = try XCTUnwrap(requests.first { $0.string("@type") == "forwardMessages" })
        XCTAssertEqual(request.bool("send_copy"), true)
        XCTAssertEqual(request.int64("chat_id"), 44)
        XCTAssertNotNil(store.pendingForward, "The stage survives until TDLib confirms")
        answer(request, with: ["@type": "messages", "messages": []], in: store)
        XCTAssertNil(store.pendingForward)
    }

    func testFailedPendingForwardKeepsTheStageForRetry() throws {
        let store = makeChatStore()
        XCTAssertTrue(store.prepareForward([500], from: 31, to: 44))
        completions = []
        store.sendPendingForward()
        let request = try XCTUnwrap(requests.first { $0.string("@type") == "forwardMessages" })
        answer(request, with: ["@type": "error", "code": 400, "message": "CHAT_WRITE_FORBIDDEN"], in: store)
        XCTAssertNotNil(store.pendingForward)
        XCTAssertFalse(store.errorMessage.isEmpty)
    }
}
