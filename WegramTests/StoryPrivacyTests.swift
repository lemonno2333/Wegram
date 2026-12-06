import XCTest
import UIKit
@testable import Wegram

@MainActor
final class StoryPrivacyTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private let me: Int64 = 5_000_000_001
    private let other: Int64 = 5_000_000_002
    private var own: StoryFullID { StoryFullID(posterChatID: me, storyID: 5) }
    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: "StoryPrivacyTests.\(UUID().uuidString)")!)
        store.stage = .ready; store.myUserID = me
        store.handle(["@type": "updateStory", "story": story()])
        return store
    }
    private func story(poster: Int64? = nil, id: Int32 = 5, permissions: Bool = true) -> [String: Any] {
        ["@type": "story", "id": id, "poster_chat_id": poster ?? me,
         "date": 1_700_000_000, "can_set_privacy_settings": permissions, "can_get_interactions": permissions,
         "has_expired_viewers": true, "privacy_settings": StoryPrivacy(.contacts, userIDs: [other]).tdlib,
         "interaction_info": ["view_count": 12]]
    }
    private func last(_ type: String) throws -> [String: Any] { try XCTUnwrap(requests.last { $0.string("@type") == type }) }
    private func answer(_ request: [String: Any], _ body: [String: Any], in store: TelegramStore) {
        var body = body; body["@extra"] = request["@extra"]; store.handle(body)
    }
    private func close(_ store: TelegramStore) {
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
    }
    private func interaction(_ actor: Int64 = 42, kind: String = "view", target: Int64 = 90, reaction: String? = nil,
                             isChat: Bool = false) -> [String: Any] {
        var type: [String: Any] = ["@type": "storyInteractionTypeView"]
        if let reaction { type["chosen_reaction_type"] = ["@type": "reactionTypeEmoji", "emoji": reaction] }
        if kind == "forward" { type = ["@type": "storyInteractionTypeForward", "message": ["chat_id": 20, "id": target]] }
        if kind == "repost" { type = ["@type": "storyInteractionTypeRepost", "story": ["poster_chat_id": actor, "id": target]] }
        return ["actor_id": ["@type": isChat ? "messageSenderChat" : "messageSenderUser", isChat ? "chat_id" : "user_id": actor],
                "interaction_date": 1_700_000_001, "type": type]
    }
    private func page(_ items: [[String: Any]], next: String = "") -> [String: Any] {
        ["@type": "storyInteractions", "interactions": items, "total_count": 10,
         "total_reaction_count": 3, "total_forward_count": 2, "next_offset": next]
    }
    private func load(_ store: TelegramStore, items: [[String: Any]], next: String = "") throws {
        store.loadStoryInteractions(own)
        answer(try last("getStoryInteractions"), page(items, next: next), in: store)
    }

    func testPrivacyRoundTripsAllFourWireTypesAndLargeIDs() throws {
        for audience in StoryPrivacy.Audience.allCases {
            let original = StoryPrivacy(audience, userIDs: [other, me])
            let wire = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: original.tdlib)) as! [String: Any]
            XCTAssertEqual(StoryPrivacy.parse(wire), original)
            XCTAssertEqual(wire.string("@type"), audience.type)
            XCTAssertNil(wire["chat_id"])
        }
        XCTAssertNil(StoryPrivacy.parse(["@type": "unknown"]))
    }
    func testPrivacyCanonicalizesIDsAndKeepsInclusionsSeparateFromExclusions() {
        let selected = StoryPrivacy(.selectedUsers, userIDs: [other, other, -1, 0, me])
        XCTAssertEqual(selected.userIDs, [me, other]); XCTAssertNotNil(selected.tdlib["user_ids"])
        XCTAssertNil(selected.tdlib["except_user_ids"])
        XCTAssertFalse(StoryPrivacy(.selectedUsers).isValid)
        let friends = StoryPrivacy(.closeFriends, userIDs: [other])
        XCTAssertTrue(friends.userIDs.isEmpty); XCTAssertEqual(friends.tdlib.count, 1)
        XCTAssertEqual(StoryPrivacy(.everyone, userIDs: [other]).tdlib.array("except_user_ids").count, 1)
    }
    func testStoryAuthorNameBeforePrivateChatHasLoaded() {
        let store = makeStore()
        store.userNames[other] = "Alice"
        XCTAssertEqual(store.storyAuthorName(for: other), "Alice")
        store.userNames[me] = "我"
        store.handle(["@type": "chat", "id": me, "title": "我的收藏", "type": ["@type": "chatTypePrivate", "user_id": me]])
        XCTAssertEqual(store.title(for: me), "我的收藏")
        XCTAssertEqual(store.storyAuthorName(for: me), "我")
        store.handle(["@type": "chat", "id": -900, "title": "频道", "type": ["@type": "chatTypeSupergroup", "supergroup_id": 900, "is_channel": true]])
        XCTAssertEqual(store.storyAuthorName(for: -900), "频道")
        XCTAssertEqual(store.storyAuthorName(for: -901), "聊天")
    }
    func testStoryParsesPrivacyAndServerCapabilities() throws {
        let item = try XCTUnwrap(StoryItem.parse(story()))
        XCTAssertTrue(item.canSetPrivacySettings); XCTAssertTrue(item.canGetInteractions); XCTAssertTrue(item.hasExpiredViewers)
        XCTAssertEqual(item.privacySettings, StoryPrivacy(.contacts, userIDs: [other]))
        XCTAssertEqual(item.viewCount, 12)
        var raw = story(); raw["privacy_settings"] = StoryPrivacy(.closeFriends).tdlib
        XCTAssertTrue(try XCTUnwrap(StoryItem.parse(raw)).isCloseFriends)
    }
    func testPrivacyMutationUsesOwnStoryOnlyAndExactSchema() throws {
        let store = makeStore(); var result: String? = "pending"
        let value = StoryPrivacy(.everyone, userIDs: [other])
        store.setStoryPrivacy(own, privacy: value) { result = $0 }
        let request = try last("setStoryPrivacySettings")
        XCTAssertEqual(request.int("story_id"), 5)
        XCTAssertNil(request["story_poster_chat_id"]); XCTAssertNil(request["chat_id"])
        XCTAssertEqual(StoryPrivacy.parse(request.object("privacy_settings")), value)
        XCTAssertEqual(store.storyItems[own]?.privacySettings?.audience, .contacts)
        XCTAssertTrue(store.storyPrivacySaving.contains(own))
        answer(request, ["@type": "ok"], in: store)
        XCTAssertNil(result); XCTAssertEqual(store.storyItems[own]?.privacySettings, value)
        XCTAssertTrue(store.storyPrivacySaving.isEmpty)
    }
    func testPrivacyRejectsOtherUsersMissingPermissionsAndEmptySelectedUsers() {
        let store = makeStore()
        let foreign = StoryFullID(posterChatID: other, storyID: 5)
        store.handle(["@type": "updateStory", "story": story(poster: other)])
        var errors: [String] = []
        store.setStoryPrivacy(foreign, privacy: StoryPrivacy(.everyone)) { if let error = $0 { errors.append(error) } }
        store.setStoryPrivacy(own, privacy: StoryPrivacy(.selectedUsers)) { if let error = $0 { errors.append(error) } }
        store.handle(["@type": "updateStory", "story": story(permissions: false)])
        store.setStoryPrivacy(own, privacy: StoryPrivacy(.everyone)) { if let error = $0 { errors.append(error) } }
        XCTAssertEqual(errors.count, 3); XCTAssertFalse(requests.contains { $0.string("@type") == "setStoryPrivacySettings" })
    }
    func testPrivacySerializesRequestsAndErrorAllowsRetryWithoutChangingCache() throws {
        let store = makeStore(); var failure: String?
        store.setStoryPrivacy(own, privacy: StoryPrivacy(.everyone)) { failure = $0 }
        let first = try last("setStoryPrivacySettings")
        store.setStoryPrivacy(own, privacy: StoryPrivacy(.closeFriends)) { XCTAssertNotNil($0) }
        XCTAssertEqual(requests.filter { $0.string("@type") == "setStoryPrivacySettings" }.count, 1)
        answer(first, ["@type": "error", "message": "DENIED"], in: store)
        XCTAssertEqual(failure, "DENIED"); XCTAssertEqual(store.storyItems[own]?.privacySettings?.audience, .contacts)
        store.setStoryPrivacy(own, privacy: StoryPrivacy(.closeFriends)) { XCTAssertNil($0) }
        let retry = try last("setStoryPrivacySettings")
        XCTAssertNotEqual(first.string("@extra"), retry.string("@extra"))
        answer(retry, ["@type": "ok"], in: store)
        XCTAssertTrue(store.storyItems[own]?.isCloseFriends == true)
    }
    func testDeletedStoryCannotBeResurrectedByPrivacySave() throws {
        let store = makeStore(); var failure: String?
        store.setStoryPrivacy(own, privacy: StoryPrivacy(.everyone)) { failure = $0 }
        let request = try last("setStoryPrivacySettings")
        store.handle(["@type": "updateStoryDeleted", "story_poster_chat_id": me, "story_id": 5])
        answer(request, ["@type": "ok"], in: store)
        XCTAssertNotNil(failure); XCTAssertNil(store.storyItems[own])
    }
    func testClosedSessionDiscardsPrivacyCallbackAndLateErrors() throws {
        let store = makeStore(); var calls = 0
        store.setStoryPrivacy(own, privacy: StoryPrivacy(.everyone)) { error in XCTAssertNotNil(error); calls += 1 }
        let request = try last("setStoryPrivacySettings")
        close(store)
        XCTAssertEqual(calls, 1)
        answer(request, ["@type": "error", "message": "OLD SESSION"], in: store)
        XCTAssertEqual(calls, 1); XCTAssertTrue(store.storyPrivacySaving.isEmpty); XCTAssertTrue(store.errorMessage.isEmpty)
    }
    func testInteractionPermissionsRejectForeignStoriesAndUnknownOwnStories() {
        let store = makeStore()
        store.handle(["@type": "updateStory", "story": story(poster: other)])
        store.loadStoryInteractions(StoryFullID(posterChatID: other, storyID: 5))
        store.loadStoryInteractions(StoryFullID(posterChatID: me, storyID: 6))
        store.handle(["@type": "updateStory", "story": story(permissions: false)])
        store.loadStoryInteractions(own)
        XCTAssertFalse(requests.contains { $0.string("@type") == "getStoryInteractions" })
    }
    func testInteractionFiltersMapToExactAPIFields() throws {
        let store = makeStore()
        let filter = StoryInteractionFilter(query: " Alice ", onlyContacts: true, sort: .forwards)
        store.loadStoryInteractions(own, filter: filter)
        let request = try last("getStoryInteractions")
        XCTAssertEqual(request.string("query"), "Alice"); XCTAssertTrue(request.bool("only_contacts"))
        XCTAssertTrue(request.bool("prefer_forwards")); XCTAssertFalse(request.bool("prefer_with_reaction"))
        XCTAssertEqual(request.int("limit"), 50); XCTAssertEqual(request.string("offset"), "")
        XCTAssertNil(request["story_poster_chat_id"]); XCTAssertEqual(request.int("story_id"), 5)
        store.loadStoryInteractions(own, filter: StoryInteractionFilter(sort: .reactions))
        XCTAssertTrue(try last("getStoryInteractions").bool("prefer_with_reaction"))
    }
    func testInteractionPageUsesOpaqueCursorCoalescesAndPreservesDistinctActions() throws {
        let store = makeStore()
        store.loadStoryInteractions(own); store.loadStoryInteractions(own)
        XCTAssertEqual(requests.filter { $0.string("@type") == "getStoryInteractions" }.count, 1)
        answer(try last("getStoryInteractions"), page([interaction(), interaction(), interaction(kind: "forward"), interaction(kind: "repost")], next: "opaque:abc"), in: store)
        XCTAssertEqual(store.storyInteractionPages[own]?.items.count, 3)
        store.loadStoryInteractions(own)
        let second = try last("getStoryInteractions")
        XCTAssertEqual(second.string("offset"), "opaque:abc")
        answer(second, page([interaction(reaction: "❤"), interaction(kind: "forward", target: 91)]), in: store)
        let page = try XCTUnwrap(store.storyInteractionPages[own])
        XCTAssertEqual(page.items.count, 4); XCTAssertEqual(page.items[0].reaction?.fallback, "❤")
        XCTAssertEqual(page.reactionCount, 3); XCTAssertEqual(page.forwardCount, 2); XCTAssertFalse(page.hasMore)
    }
    func testPageFailureRetainsRowsAndRetriesTheSameCursor() throws {
        let store = makeStore(); try load(store, items: [interaction()], next: "cursor")
        store.loadStoryInteractions(own)
        answer(try last("getStoryInteractions"), ["@type": "error", "message": "NETWORK"], in: store)
        XCTAssertEqual(store.storyInteractionPages[own]?.items.count, 1)
        XCTAssertEqual(store.storyInteractionPages[own]?.error, "NETWORK")
        XCTAssertFalse(store.storyInteractionPages[own]?.isLoading ?? true)
        store.loadStoryInteractions(own)
        XCTAssertEqual(try last("getStoryInteractions").string("offset"), "cursor")
        answer(try last("getStoryInteractions"), page([]), in: store)
        XCTAssertNil(store.storyInteractionPages[own]?.error); XCTAssertFalse(store.storyInteractionPages[own]?.hasMore ?? true)
    }
    func testInitialFailureRetriesAndEmptySuccessIsNotAnError() throws {
        let store = makeStore(); store.loadStoryInteractions(own)
        answer(try last("getStoryInteractions"), ["@type": "error", "message": "NETWORK"], in: store)
        XCTAssertFalse(store.storyInteractionPages[own]?.loaded ?? true)
        try load(store, items: [])
        XCTAssertTrue(store.storyInteractionPages[own]?.loaded == true)
        XCTAssertTrue(store.storyInteractionPages[own]?.items.isEmpty == true)
    }
    func testFilterChangeAndRefreshDiscardOutOfOrderReplies() throws {
        let store = makeStore(); store.loadStoryInteractions(own)
        let old = try last("getStoryInteractions")
        let contacts = StoryInteractionFilter(onlyContacts: true)
        store.loadStoryInteractions(own, filter: contacts)
        let fresh = try last("getStoryInteractions")
        answer(old, page([interaction(99)]), in: store)
        XCTAssertTrue(store.storyInteractionPages[own]?.isLoading == true)
        answer(fresh, page([interaction(42)]), in: store)
        XCTAssertEqual(store.storyInteractionPages[own]?.items.map(\.actorID), [42])
        store.loadStoryInteractions(own, filter: contacts, refresh: true)
        XCTAssertTrue(store.storyInteractionPages[own]?.isLoading == true)
        XCTAssertTrue(store.storyInteractionPages[own]?.items.isEmpty == true)
    }
    func testRepeatedCursorStopsAndEmptyPagesWithNewCursorCanContinue() throws {
        let store = makeStore(); try load(store, items: [], next: "A")
        XCTAssertTrue(store.storyInteractionPages[own]?.hasMore == true)
        try load(store, items: [], next: "B")
        try load(store, items: [], next: "A")
        XCTAssertFalse(store.storyInteractionPages[own]?.hasMore ?? true)
        let count = requests.count; store.loadStoryInteractions(own); XCTAssertEqual(requests.count, count)
    }
    func testInteractionActorNamespaceAndTargetIdentityAreDistinct() throws {
        let user = try XCTUnwrap(StoryInteractionItem.parse(interaction(42)))
        let chat = try XCTUnwrap(StoryInteractionItem.parse(interaction(42, isChat: true)))
        XCTAssertNotEqual(user.id, chat.id)
        XCTAssertNil(StoryInteractionItem.parse(["actor_id": ["@type": "messageSenderUnknown"]]))
        XCTAssertNil(StoryInteractionItem.parse(interaction(0)))
        XCTAssertNil(StoryInteractionItem.parse(interaction(kind: "forward", target: 0)))
    }
    func testDeletedStoryAndClosedSessionIgnorePendingInteractionReplies() throws {
        let store = makeStore(); store.loadStoryInteractions(own)
        let old = try last("getStoryInteractions")
        store.handle(["@type": "updateStoryDeleted", "story_poster_chat_id": me, "story_id": 5])
        answer(old, page([interaction()]), in: store)
        XCTAssertNil(store.storyInteractionPages[own])
        store.handle(["@type": "updateStory", "story": story()]); store.loadStoryInteractions(own)
        let next = try last("getStoryInteractions"); close(store)
        answer(next, ["@type": "error", "message": "OLD"], in: store)
        XCTAssertTrue(store.storyInteractionPages.isEmpty); XCTAssertTrue(store.errorMessage.isEmpty)
    }
    func testIndependentStoriesHaveIndependentPages() throws {
        let store = makeStore()
        let second = StoryFullID(posterChatID: me, storyID: 6)
        store.handle(["@type": "updateStory", "story": story(id: 6)])
        store.loadStoryInteractions(own); let firstRequest = try last("getStoryInteractions")
        store.loadStoryInteractions(second); let secondRequest = try last("getStoryInteractions")
        answer(secondRequest, page([interaction(22)]), in: store)
        answer(firstRequest, page([interaction(11)]), in: store)
        XCTAssertEqual(store.storyInteractionPages[own]?.items.first?.actorID, 11)
        XCTAssertEqual(store.storyInteractionPages[second]?.items.first?.actorID, 22)
    }
    func testPhotoEncoderMakesOpaqueJPEGAtRequiredStorySizeAndRejectsBadData() throws {
        let data = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 40)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
        }.pngData()!
        let output = try StoryPhotoEncoder.encode(data)
        XCTAssertEqual(Array(output.prefix(2)), [0xff, 0xd8]); XCTAssertLessThan(output.count, 10 * 1024 * 1024)
        let image = try XCTUnwrap(UIImage(data: output)?.cgImage)
        XCTAssertEqual(image.width, 1080); XCTAssertEqual(image.height, 1920)
        XCTAssertEqual(image.alphaInfo, .noneSkipLast)
        XCTAssertThrowsError(try StoryPhotoEncoder.encode(Data("bad".utf8)))
    }
    private func imageURL() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        try XCTUnwrap(image.pngData()).write(to: url); return url
    }
    private func waitRequest(_ type: String) async throws -> [String: Any] {
        for _ in 0..<300 {
            if let request = requests.last(where: { $0.string("@type") == type }) { return request }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for \(type)"); return [:]
    }
    func testPostSerializesAudienceNormalizesImageAndWaitsForAcknowledgement() async throws {
        let store = makeStore(); let url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        var calls = 0; var failure: String?
        let privacy = StoryPrivacy(.selectedUsers, userIDs: [other])
        store.postPhotoStory(chatID: me, url: url, caption: "Hello", privacy: privacy) { calls += 1; failure = $0 }
        XCTAssertTrue(store.storyPhotoPosting); XCTAssertEqual(calls, 0)
        store.postPhotoStory(chatID: me, url: url) { XCTAssertNotNil($0) }
        let request = try await waitRequest("postStory")
        XCTAssertEqual(request.int64("chat_id"), me)
        XCTAssertEqual(StoryPrivacy.parse(request.object("privacy_settings")), privacy)
        XCTAssertEqual(request.object("caption").string("text"), "Hello")
        XCTAssertTrue(request["from_story_full_id"] is NSNull)
        let path = request.object("content").object("photo").string("path")
        defer { try? FileManager.default.removeItem(atPath: path) }
        XCTAssertTrue(path.hasSuffix(".jpg")); XCTAssertEqual(UIImage(contentsOfFile: path)?.size, CGSize(width: 1080, height: 1920))
        answer(request, story(id: -20), in: store)
        XCTAssertNil(failure); XCTAssertEqual(calls, 1); XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertEqual(store.toastMessage, "动态已提交，正在上传")
        store.handle(["@type": "updateStoryPostSucceeded", "story": story(id: 6), "old_story_id": -20])
        XCTAssertEqual(store.toastMessage, "动态已发布")
        XCTAssertNil(store.storyItems[StoryFullID(posterChatID: me, storyID: -20)])
        XCTAssertNotNil(store.storyItems[StoryFullID(posterChatID: me, storyID: 6)])
    }
    func testPostErrorRemovesOutgoingCopyAndLetsDraftRetry() async throws {
        let store = makeStore(); let url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        var failure: String?
        store.postPhotoStory(chatID: me, url: url) { failure = $0 }
        let request = try await waitRequest("postStory")
        let path = request.object("content").object("photo").string("path")
        answer(request, ["@type": "error", "message": "UPLOAD_DENIED"], in: store)
        XCTAssertEqual(failure, "UPLOAD_DENIED"); XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path)); XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }
    func testPostValidationRejectsForeignChatEmptyAudienceAndMissingFile() throws {
        let store = makeStore(); var errors: [String] = []
        let missing = URL(fileURLWithPath: "/missing-story-image")
        store.postPhotoStory(chatID: other, url: missing) { if let error = $0 { errors.append(error) } }
        store.postPhotoStory(chatID: me, url: missing, privacy: StoryPrivacy(.selectedUsers)) { if let error = $0 { errors.append(error) } }
        store.postPhotoStory(chatID: me, url: missing) { if let error = $0 { errors.append(error) } }
        XCTAssertEqual(errors.count, 3); XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertFalse(requests.contains { $0.string("@type") == "postStory" })
    }
    func testClosedSessionCancelsPreparingPhotoWithoutSendingIt() async throws {
        let store = makeStore(); let url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        var called = false
        store.postPhotoStory(chatID: me, url: url) { _ in called = true }; close(store)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(called); XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertFalse(requests.contains { $0.string("@type") == "postStory" })
    }
    func testClosedSessionDiscardsSubmittedPostAndRemovesUnacceptedCopy() async throws {
        let store = makeStore(); let url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        var called = false
        store.postPhotoStory(chatID: me, url: url) { _ in called = true }
        let request = try await waitRequest("postStory")
        let path = request.object("content").object("photo").string("path")
        close(store)
        answer(request, story(id: -20), in: store)
        XCTAssertFalse(called); XCTAssertTrue(store.storyItems.isEmpty); XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }
    func testInvalidPhotoClearsBusyAndReturnsReadableFailure() async throws {
        let store = makeStore()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let done = expectation(description: "invalid image failed")
        store.postPhotoStory(chatID: me, url: url) { error in XCTAssertNotNil(error); done.fulfill() }
        await fulfillment(of: [done], timeout: 3)
        XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertFalse(requests.contains { $0.string("@type") == "postStory" })
    }
    func testFinalUploadFailureDoesNotClaimPublished() {
        let store = makeStore()
        store.handle(["@type": "updateStoryPostFailed", "story": story(id: -20), "error": ["message": "NETWORK"]])
        XCTAssertEqual(store.errorMessage, "动态上传失败：NETWORK"); XCTAssertNotEqual(store.toastMessage, "动态已发布")
    }
}
