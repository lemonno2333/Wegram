import XCTest
@testable import Wegram

@MainActor
final class StoryPinTests: XCTestCase {
    private let me: Int64 = 5_000_000_001
    private var requests: [[String: Any]] = []
    private var profile: StoryLibraryKey { StoryLibraryKey(chatID: me, kind: .profile) }
    private func store() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) }, sessionDefaults: UserDefaults(suiteName: "StoryPinTests.\(UUID())")!)
        store.stage = .ready; store.myUserID = me
        store.handle(["@type": "chat", "id": me, "title": "测试", "type": ["@type": "chatTypePrivate", "user_id": me]])
        update(store, id: 5); update(store, id: 9)
        return store
    }
    private func story(_ id: Int32, posted: Bool = true) -> [String: Any] {
        ["@type": "story", "id": id, "poster_chat_id": me, "date": 1_700_000_000,
         "is_posted_to_chat_page": posted, "can_toggle_is_posted_to_chat_page": true, "can_be_deleted": true]
    }
    private func update(_ store: TelegramStore, id: Int32, posted: Bool = true) {
        store.handle(["@type": "updateStory", "story": story(id, posted: posted)])
    }
    private func last(_ type: String) throws -> [String: Any] { try XCTUnwrap(requests.last { $0.string("@type") == type }) }
    private func answer(_ request: [String: Any], _ body: [String: Any], _ store: TelegramStore) {
        var body = body; body["@extra"] = request["@extra"]; store.handle(body)
    }
    private func snapshot(_ store: TelegramStore, pins: [Int32], stories: [Int32] = [5]) throws {
        answer(try last("getChatPostedToChatPageStories"), ["@type": "stories", "total_count": 20,
                  "stories": stories.map { story($0) }, "pinned_story_ids": pins], store)
    }
    private func option(_ store: TelegramStore, limit: Int = 3) throws {
        let request = try last("getOption"); XCTAssertEqual(request.string("name"), "pinned_story_count_max")
        answer(request, ["@type": "optionValueInteger", "value": limit], store)
        hydrate(store)
    }
    private func hydrate(_ store: TelegramStore) {
        let pending = requests.filter { $0.string("@type") == "getStory" }
        for request in pending { answer(request, story(Int32(request.int("story_id"))), store) }
    }
    private func ids(_ request: [String: Any]) -> [Int32] { request.array("story_ids").compactMap { ($0 as? NSNumber)?.int32Value } }
    private func pin(_ store: TelegramStore, _ pinned: Bool = true, done: @escaping (String?) -> Void = { _ in }) {
        store.changeStoryPins(chatID: me, change: .toggle(5, pinned: pinned), completion: done)
    }
    func testFirstPageKeepsCompleteOrderedPinsAcrossPagination() throws {
        let store = store(); store.loadStoryLibrary(profile)
        try snapshot(store, pins: [9, 7, 5, 9], stories: [5, 11])
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [9, 7, 5])
        XCTAssertEqual(store.storyLibraryPages[profile]?.ids, [5, 11])
        store.loadStoryLibrary(profile)
        try snapshot(store, pins: [], stories: [9, 7, 10])
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [9, 7, 5])
        XCTAssertEqual(store.storyLibraryPages[profile]?.ids, [9, 7, 5, 11, 10])
    }
    func testPinFetchesFreshFullSetAndKeepsUnloadedPins() throws {
        let store = store(); pin(store)
        XCTAssertEqual(try last("getChatPostedToChatPageStories").int("from_story_id"), 0)
        try snapshot(store, pins: [9, 7]); try option(store)
        let request = try last("setChatPinnedStories")
        XCTAssertEqual(request.int64("chat_id"), me); XCTAssertEqual(ids(request), [5, 9, 7])
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [9, 7])
        answer(request, ["@type": "ok"], store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [5, 9, 7]); XCTAssertTrue(store.storyPinSaving.isEmpty)
    }
    func testLiveServerLimitRejectsPinWithoutReplacingOthers() throws {
        let store = store(); var error: String?
        pin(store) { error = $0 }; try snapshot(store, pins: [9, 7]); try option(store, limit: 2)
        XCTAssertNotNil(error); XCTAssertFalse(requests.contains { $0.string("@type") == "setChatPinnedStories" })
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [9, 7]); XCTAssertTrue(store.storyPinSaving.isEmpty)
    }
    func testUnpinDoesNotDependOnOptionAndPreservesServerOrder() throws {
        let store = store(); pin(store, false); try snapshot(store, pins: [9, 5, 7]); hydrate(store)
        XCTAssertEqual(ids(try last("setChatPinnedStories")), [9, 7])
        XCTAssertFalse(requests.contains { $0.string("@type") == "getOption" })
    }
    func testFailureKeepsPinsAndRetryRefreshesServerSet() throws {
        let store = store(); var error: String?
        pin(store) { error = $0 }; try snapshot(store, pins: [9]); try option(store)
        answer(try last("setChatPinnedStories"), ["@type": "error", "message": "offline"], store)
        XCTAssertEqual(error, "offline"); XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [9])
        pin(store) { error = $0 }; try snapshot(store, pins: [7]); try option(store)
        let request = try last("setChatPinnedStories"); XCTAssertEqual(ids(request), [5, 7])
        answer(request, ["@type": "ok"], store); XCTAssertNil(error)
    }
    func testFetchAndOptionFailuresReleaseLockWithoutSubmission() throws {
        let store = store(); var error: String?
        pin(store) { error = $0 }
        answer(try last("getChatPostedToChatPageStories"), ["@type": "error", "message": "read failed"], store)
        XCTAssertEqual(error, "read failed"); XCTAssertTrue(store.storyPinSaving.isEmpty)
        pin(store) { error = $0 }; try snapshot(store, pins: [9])
        answer(try last("getOption"), ["@type": "optionValueEmpty"], store)
        XCTAssertNotNil(error); XCTAssertTrue(store.storyPinSaving.isEmpty)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatPinnedStories" })
    }
    func testOwnerAndPostedStateRequired() {
        let store = store(); let count = requests.count; var errors = 0
        store.changeStoryPins(chatID: me + 1, change: .toggle(5, pinned: true)) { if $0 != nil { errors += 1 } }
        update(store, id: 5, posted: false)
        pin(store) { if $0 != nil { errors += 1 } }
        store.changeStoryPins(chatID: me, change: .toggle(-1, pinned: true)) { if $0 != nil { errors += 1 } }
        XCTAssertEqual(errors, 3); XCTAssertEqual(requests.count, count)
    }
    func testPinSerializesWithDeleteAndProfileMutation() throws {
        let store = store(); pin(store); let count = requests.count; var errors = 0
        pin(store) { if $0 != nil { errors += 1 } }
        store.deleteStory(posterChatID: me, storyID: 9) { if $0 != nil { errors += 1 } }
        store.setStoryPostedToProfile(StoryFullID(posterChatID: me, storyID: 9), posted: false) { if $0 != nil { errors += 1 } }
        XCTAssertEqual(errors, 3); XCTAssertEqual(requests.count, count)
    }
    func testDeletionInProgressPreventsPin() {
        let store = store(); store.deleteStory(posterChatID: me, storyID: 9) { _ in }
        let count = requests.count; var error: String?; pin(store) { error = $0 }
        XCTAssertNotNil(error); XCTAssertEqual(requests.count, count)
    }
    func testReorderSubmitsFullPermutationWithoutOption() throws {
        let store = store(); store.changeStoryPins(chatID: me, change: .reorder([7, 5, 9])) { XCTAssertNil($0) }
        try snapshot(store, pins: [9, 5, 7]); hydrate(store); XCTAssertEqual(ids(try last("setChatPinnedStories")), [7, 5, 9])
        answer(try last("setChatPinnedStories"), ["@type": "ok"], store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [7, 5, 9])
    }
    func testReorderRejectsDuplicatesAndChangedRemoteMembership() throws {
        let store = store(); var error: String?
        let count = requests.count
        store.changeStoryPins(chatID: me, change: .reorder([5, 5])) { error = $0 }
        XCTAssertNotNil(error); XCTAssertEqual(requests.count, count)
        store.changeStoryPins(chatID: me, change: .reorder([5, 9])) { error = $0 }
        try snapshot(store, pins: [5, 9, 7]); XCTAssertNotNil(error)
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [5, 9, 7])
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatPinnedStories" })
    }
    func testOldListResponseCannotOverwriteSuccessfulPin() throws {
        let store = store(); store.loadStoryLibrary(profile)
        let oldList = try last("getChatPostedToChatPageStories")
        pin(store); try snapshot(store, pins: [9]); try option(store)
        answer(try last("setChatPinnedStories"), ["@type": "ok"], store)
        answer(oldList, ["@type": "stories", "total_count": 1, "stories": [story(9)], "pinned_story_ids": [9]], store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [5, 9])
    }
    func testLiveRemovalDuringOptionPreventsSubmission() throws {
        let store = store(); var error: String?; pin(store) { error = $0 }; try snapshot(store, pins: [9])
        update(store, id: 5, posted: false); try option(store)
        XCTAssertNotNil(error); XCTAssertFalse(requests.contains { $0.string("@type") == "setChatPinnedStories" })
    }
    func testLiveDeletionDuringSubmissionDoesNotResurrectPin() throws {
        let store = store(); pin(store); try snapshot(store, pins: [9]); try option(store)
        let request = try last("setChatPinnedStories")
        store.handle(["@type": "updateStoryDeleted", "story_poster_chat_id": me, "story_id": 5])
        answer(request, ["@type": "ok"], store)
        XCTAssertFalse(store.storyLibraryPages[profile]?.pinnedIDs.contains(5) ?? false)
    }
    func testListResponseWhileSavingCannotReplaceFreshPinSnapshot() throws {
        let store = store(); store.loadStoryLibrary(profile)
        let oldList = try last("getChatPostedToChatPageStories")
        pin(store); try snapshot(store, pins: [9, 7])
        answer(oldList, ["@type": "stories", "total_count": 1, "stories": [story(9)], "pinned_story_ids": [9]], store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [9, 7])
        try option(store); XCTAssertEqual(ids(try last("setChatPinnedStories")), [5, 9, 7])
    }
    func testRemoteRemovalDuringFreshReadCancelsPinAndUnlocks() throws {
        let store = store(); var error: String?
        pin(store) { error = $0 }
        update(store, id: 5, posted: false)
        try snapshot(store, pins: [9])
        XCTAssertNotNil(error); XCTAssertTrue(store.storyPinSaving.isEmpty)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatPinnedStories" })
    }
    func testMissingPinnedStoriesAreReadBeforeSubmittingFullSet() throws {
        let store = store()
        store.changeStoryPins(chatID: me, change: .reorder([7, 5, 8])) { XCTAssertNil($0) }
        try snapshot(store, pins: [5, 8, 7])
        let reads = requests.filter { $0.string("@type") == "getStory" }
        XCTAssertEqual(reads.count, 2)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatPinnedStories" })
        answer(reads[1], story(Int32(reads[1].int("story_id"))), store)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatPinnedStories" })
        answer(reads[0], story(Int32(reads[0].int("story_id"))), store)
        XCTAssertEqual(ids(try last("setChatPinnedStories")), [7, 5, 8])
    }
    func testMissingStoryFailureDoesNotSubmitPartialPins() throws {
        let store = store(); var error: String?
        store.changeStoryPins(chatID: me, change: .reorder([7, 5])) { error = $0 }
        try snapshot(store, pins: [5, 7])
        answer(try last("getStory"), ["@type": "error", "message": "not available"], store)
        XCTAssertEqual(error, "not available"); XCTAssertTrue(store.storyPinSaving.isEmpty)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setChatPinnedStories" })
        XCTAssertEqual(store.storyLibraryPages[profile]?.pinnedOrder, [5, 7])
    }
    func testLogoutClearsSavingAndIgnoresPendingPin() throws {
        let store = store(); pin(store); try snapshot(store, pins: [9]); try option(store)
        let request = try last("setChatPinnedStories")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        answer(request, ["@type": "ok"], store)
        XCTAssertTrue(store.storyLibraryPages.isEmpty); XCTAssertTrue(store.storyPinSaving.isEmpty)
    }
}
