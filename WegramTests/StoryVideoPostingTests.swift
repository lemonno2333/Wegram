import XCTest
@testable import Wegram

@MainActor
final class StoryVideoPostingTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private let me: Int64 = 5_000_000_001
    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: "StoryVideoPostingTests.\(UUID().uuidString)")!)
        store.stage = .ready; store.myUserID = me
        return store
    }
    private func video() throws -> URL { try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4")) }
    private func post(_ store: TelegramStore, muted: Bool = true, options: StoryPostOptions = .init(), completion: @escaping (String?) -> Void = { _ in }) throws {
        store.postVideoStory(chatID: me, url: try video(), selection: .init(start: 1, duration: 1), muted: muted,
                             caption: "视频说明", privacy: StoryPrivacy(.selectedUsers, userIDs: [5_000_000_002]), options: options, completion: completion)
    }
    private func waitRequest() async throws -> [String: Any] {
        for _ in 0..<2_400 {
            if let request = requests.last(where: { $0.string("@type") == "postStory" }) { return request }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw NSError(domain: "StoryVideoPostingTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "postStory not sent"])
    }
    private func answer(_ request: [String: Any], _ response: [String: Any], in store: TelegramStore) {
        var response = response; response["@extra"] = request["@extra"]; store.handle(response)
    }
    private func close(_ store: TelegramStore) {
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
    }
    func testPostUsesPreparedVideoAndPreservesPrivacyCaptionAndLargeID() async throws {
        let store = makeStore(); var called = false
        store.handle(["@type": "user", "id": me, "is_premium": true])
        try post(store, muted: false, options: .init(activePeriod: 21_600, protectContent: true, keepOnProfile: true)) {
            XCTAssertNil($0); called = true
        }
        let request = try await waitRequest(), content = request.object("content")
        let path = content.object("video").string("path"); defer { try? FileManager.default.removeItem(atPath: path) }
        XCTAssertEqual(request.int64("chat_id"), me)
        XCTAssertEqual(request.object("caption").string("text"), "视频说明")
        XCTAssertEqual(StoryPrivacy.parse(request.object("privacy_settings")), StoryPrivacy(.selectedUsers, userIDs: [5_000_000_002]))
        XCTAssertEqual(content.string("@type"), "inputStoryContentVideo"); XCTAssertTrue(path.hasSuffix(".mp4"))
        XCTAssertNotEqual(path, try video().path); XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        XCTAssertEqual(content["duration"] as? Double, 1); XCTAssertEqual(content["is_animation"] as? Bool, false)
        XCTAssertEqual(request.int("active_period"), 21_600); XCTAssertTrue(request["from_story_full_id"] is NSNull)
        XCTAssertEqual(request["protect_content"] as? Bool, true)
        XCTAssertEqual(request["is_posted_to_chat_page"] as? Bool, true)
        XCTAssertTrue(store.storyPhotoPosting); XCTAssertFalse(called)
        answer(request, ["@type": "story", "id": -20, "poster_chat_id": me, "date": 1_700_000_000], in: store)
        XCTAssertTrue(called); XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertEqual(store.toastMessage, "动态已提交，正在上传")
        store.handle(["@type": "updateStoryPostSucceeded", "old_story_id": -20,
                      "story": ["@type": "story", "id": 6, "poster_chat_id": me, "date": 1_700_000_000]])
        XCTAssertEqual(store.toastMessage, "动态已发布")
    }
    func testFailureRemovesPreparedCopyAndRetainsSourceForRetry() async throws {
        let store = makeStore(); var failure: String?
        try post(store) { failure = $0 }
        let first = try await waitRequest(), path = first.object("content").object("video").string("path")
        XCTAssertEqual(first.object("content")["is_animation"] as? Bool, true)
        answer(first, ["@type": "error", "message": "VIDEO_DENIED"], in: store)
        XCTAssertEqual(failure, "VIDEO_DENIED"); XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path)); XCTAssertTrue(FileManager.default.fileExists(atPath: try video().path))
        requests = []; failure = nil
        try post(store) { failure = $0 }
        let retry = try await waitRequest(), retryPath = retry.object("content").object("video").string("path")
        XCTAssertNotEqual(path, retryPath)
        answer(retry, ["@type": "error", "message": "SECOND_FAILURE"], in: store)
        XCTAssertEqual(failure, "SECOND_FAILURE"); XCTAssertFalse(FileManager.default.fileExists(atPath: retryPath))
    }
    func testPhotoAndVideoShareDuplicateSubmissionGuard() async throws {
        let store = makeStore(); try post(store)
        var rejected = 0
        try post(store) { if $0 != nil { rejected += 1 } }
        store.postPhotoStory(chatID: me, url: try video()) { if $0 != nil { rejected += 1 } }
        XCTAssertEqual(rejected, 2)
        let request = try await waitRequest()
        XCTAssertEqual(requests.filter { $0.string("@type") == "postStory" }.count, 1)
        answer(request, ["@type": "error", "message": "CLEANUP"], in: store)
    }
    func testInvalidSelectionDoesNotSubmitAndAllowsAnotherAttempt() async throws {
        let store = makeStore(), done = expectation(description: "invalid range")
        store.postVideoStory(chatID: me, url: try video(), selection: .init(start: 3, duration: 5)) { error in
            XCTAssertNotNil(error); done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertFalse(store.storyPhotoPosting); XCTAssertFalse(requests.contains { $0.string("@type") == "postStory" })
    }
    func testForeignChatEmptyAudienceAndMissingSourceAreRejectedBeforeProcessing() throws {
        let store = makeStore(), url = try video(); var errors = 0
        store.postVideoStory(chatID: me + 1, url: url, selection: .init(start: 0, duration: 1)) { if $0 != nil { errors += 1 } }
        store.postVideoStory(chatID: me, url: url, selection: .init(start: 0, duration: 1), privacy: StoryPrivacy(.selectedUsers)) { if $0 != nil { errors += 1 } }
        store.postVideoStory(chatID: me, url: URL(fileURLWithPath: "/missing-video"), selection: .init(start: 0, duration: 1)) { if $0 != nil { errors += 1 } }
        XCTAssertEqual(errors, 3); XCTAssertFalse(store.storyPhotoPosting); XCTAssertTrue(requests.isEmpty)
    }
    func testLogoutCancelsPreparationWithoutPostingOrCallingOldDraft() async throws {
        let store = makeStore(); var called = false
        try post(store) { _ in called = true }; close(store)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(called); XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertFalse(requests.contains { $0.string("@type") == "postStory" })
    }
    func testLogoutRemovesUnacceptedVideoAndIgnoresLateReply() async throws {
        let store = makeStore(); var called = false
        try post(store) { _ in called = true }
        let request = try await waitRequest(), path = request.object("content").object("video").string("path")
        close(store)
        answer(request, ["@type": "story", "id": -20, "poster_chat_id": me], in: store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path)); XCTAssertFalse(called)
        XCTAssertFalse(store.storyPhotoPosting); XCTAssertTrue(store.storyItems.isEmpty)
    }
}
