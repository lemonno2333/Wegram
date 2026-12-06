import XCTest
@testable import Wegram

@MainActor
final class StoryManagementTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private let me: Int64 = 5_000_000_001
    private let alice: Int64 = 5_000_000_002
    private let bob: Int64 = 5_000_000_003
    private var key: StoryFullID { StoryFullID(posterChatID: me, storyID: 5) }
    private func story(poster: Int64? = nil, id: Int32 = 5, canDelete: Bool = true) -> [String: Any] {
        ["@type": "story", "id": id, "poster_chat_id": poster ?? me, "date": 1_700_000_000,
         "can_be_deleted": canDelete, "can_get_interactions": true]
    }
    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: "StoryManagementTests.\(UUID().uuidString)")!)
        store.stage = .ready; store.myUserID = me
        store.handle(["@type": "updateStory", "story": story()])
        store.handle(["@type": "updateChatActiveStories", "active_stories": activeStories()])
        return store
    }
    private func activeStories() -> [String: Any] {
        ["chat_id": me, "order": 42, "stories": [["story_id": 5, "date": 1_700_000_000]]]
    }
    private func last(_ type: String) throws -> [String: Any] { try XCTUnwrap(requests.last { $0.string("@type") == type }) }
    private func answer(_ request: [String: Any], _ body: [String: Any], in store: TelegramStore) {
        var body = body; body["@extra"] = request["@extra"]; store.handle(body)
    }
    private func load(_ store: TelegramStore, friends: [Int64]? = nil, contacts: [Int64]? = nil) throws {
        store.loadCloseFriends(refresh: true)
        answer(try last("getCloseFriends"), ["@type": "users", "user_ids": friends ?? [alice]], in: store)
        answer(try last("getContacts"), ["@type": "users", "user_ids": contacts ?? [alice, bob]], in: store)
    }
    private func delete(_ store: TelegramStore, _ completion: @escaping (String?) -> Void = { _ in }) {
        store.deleteStory(posterChatID: me, storyID: 5, completion: completion)
    }
    private func remoteDelete(_ store: TelegramStore) {
        store.handle(["@type": "updateStoryDeleted", "story_poster_chat_id": me, "story_id": 5])
    }
    private func close(_ store: TelegramStore) {
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
    }
    func testDeleteUsesFullIdentityAndSerializesRequests() throws {
        let store = makeStore()
        delete(store)
        let request = try last("deleteStory")
        XCTAssertEqual(request.int64("story_poster_chat_id"), me)
        XCTAssertEqual(request.int("story_id"), 5)
        XCTAssertTrue(store.storyDeleting.contains(key))
        var error: String?
        delete(store) { error = $0 }
        XCTAssertNotNil(error)
        XCTAssertEqual(requests.filter { $0.string("@type") == "deleteStory" }.count, 1)
    }
    func testDeleteRequiresServerCapabilityAndPositiveID() {
        let store = makeStore()
        store.handle(["@type": "updateStory", "story": story(canDelete: false)])
        var failures = 0
        delete(store) { if $0 != nil { failures += 1 } }
        store.handle(["@type": "updateStory", "story": story(id: -1)])
        store.deleteStory(posterChatID: me, storyID: -1) { if $0 != nil { failures += 1 } }
        store.deleteStory(posterChatID: me, storyID: 99) { if $0 != nil { failures += 1 } }
        XCTAssertEqual(failures, 3)
        XCTAssertFalse(requests.contains { $0.string("@type") == "deleteStory" })
    }
    func testChannelAdministratorCanDeleteUsingServerCapability() throws {
        let store = makeStore(), channel: Int64 = -1_000_000_000_111
        store.handle(["@type": "updateStory", "story": story(poster: channel)])
        store.deleteStory(posterChatID: channel, storyID: 5) { XCTAssertNil($0) }
        let request = try last("deleteStory")
        XCTAssertEqual(request.int64("story_poster_chat_id"), channel)
        answer(request, ["@type": "ok"], in: store)
        XCTAssertTrue(store.deletedStoryIDs.contains(StoryFullID(posterChatID: channel, storyID: 5)))
        XCTAssertNotNil(store.storyItems[key])
    }
    func testDeleteFailureRetainsContentAndRetryClearsAllRelatedState() throws {
        let store = makeStore()
        store.loadStoryInteractions(key)
        let interactions = try last("getStoryInteractions")
        store.storyLoading.insert(key)
        var error: String?
        delete(store) { error = $0 }
        answer(try last("deleteStory"), ["@type": "error", "message": "offline"], in: store)
        XCTAssertEqual(error, "offline")
        XCTAssertNotNil(store.storyItems[key]); XCTAssertFalse(store.storyPosters.isEmpty)
        XCTAssertFalse(store.storyDeleting.contains(key)); XCTAssertTrue(store.deletedStoryIDs.isEmpty)
        delete(store) { XCTAssertNil($0) }
        answer(try last("deleteStory"), ["@type": "ok"], in: store)
        XCTAssertNil(store.storyItems[key]); XCTAssertTrue(store.storyPosters.isEmpty)
        XCTAssertNil(store.storyInteractionPages[key]); XCTAssertFalse(store.storyLoading.contains(key))
        answer(interactions, ["@type": "storyInteractions", "interactions": [], "next_offset": ""], in: store)
        XCTAssertNil(store.storyInteractionPages[key])
    }
    func testRemoteDeletionBeforeErrorResponseStillCompletesSuccessfully() throws {
        let store = makeStore()
        var calls = 0
        delete(store) { XCTAssertNil($0); calls += 1 }
        let request = try last("deleteStory")
        remoteDelete(store)
        answer(request, ["@type": "error", "message": "STORY_NOT_FOUND"], in: store)
        XCTAssertEqual(calls, 1); XCTAssertTrue(store.storyDeleting.isEmpty)
        XCTAssertNil(store.storyItems[key])
    }
    func testLateStoryAndPosterUpdatesCannotResurrectDeletedContent() {
        let store = makeStore()
        remoteDelete(store)
        var late = story(); late["@extra"] = "story:\(me):5"
        store.handle(late)
        store.handle(["@type": "updateStory", "story": story()])
        store.handle(["@type": "updateChatActiveStories", "active_stories": activeStories()])
        store.loadStory(posterChatID: me, storyID: 5)
        XCTAssertNil(store.storyItems[key]); XCTAssertTrue(store.storyPosters.isEmpty)
        XCTAssertFalse(requests.contains { $0.string("@type") == "getStory" })
    }
    func testDeleteLogoutInvalidatesResponseAndResetsState() throws {
        let store = makeStore()
        var calls = 0
        delete(store) { error in XCTAssertNil(error); calls += 1 }
        let request = try last("deleteStory")
        // The remote deletion already confirms success before cancellation settles the callback.
        remoteDelete(store); close(store)
        XCTAssertEqual(calls, 1)
        answer(request, ["@type": "ok"], in: store)
        XCTAssertEqual(calls, 1); XCTAssertTrue(store.deletedStoryIDs.isEmpty); XCTAssertTrue(store.storyDeleting.isEmpty)
    }
    func testCloseFriendsLoadsBothCompleteListsAndPreservesLargeIDs() throws {
        let store = makeStore()
        store.loadCloseFriends()
        XCTAssertTrue(store.closeFriends.loading); XCTAssertFalse(store.closeFriends.loaded)
        answer(try last("getCloseFriends"), ["@type": "users", "user_ids": [alice, alice, me, 0, -1]], in: store)
        XCTAssertFalse(store.closeFriends.loaded)
        answer(try last("getContacts"), ["@type": "users", "user_ids": [alice, bob, me]], in: store)
        XCTAssertTrue(store.closeFriends.loaded); XCTAssertFalse(store.closeFriends.loading)
        XCTAssertEqual(store.closeFriends.userIDs, [alice]); XCTAssertEqual(store.closeFriends.contactIDs, [alice, bob])
    }
    func testReadFailureCanRetryWithoutSavingAnIncompleteList() throws {
        let store = makeStore()
        store.loadCloseFriends()
        answer(try last("getCloseFriends"), ["@type": "error", "message": "offline"], in: store)
        XCTAssertEqual(store.closeFriends.error, "offline"); XCTAssertFalse(store.closeFriends.loaded)
        var error: String?
        store.setCloseFriends([]) { error = $0 }
        XCTAssertNotNil(error)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setCloseFriends" })
        try load(store)
        XCTAssertTrue(store.closeFriends.loaded); XCTAssertNil(store.closeFriends.error)
    }
    func testContactLoadFailureRetainsKnownListButPreventsOverwriting() throws {
        let store = makeStore()
        try load(store)
        store.loadCloseFriends(refresh: true)
        answer(try last("getCloseFriends"), ["@type": "users", "user_ids": [bob]], in: store)
        answer(try last("getContacts"), ["@type": "error", "message": "contacts unavailable"], in: store)
        XCTAssertEqual(store.closeFriends.userIDs, [alice]); XCTAssertFalse(store.closeFriends.loaded)
        store.setCloseFriends([]) { XCTAssertNotNil($0) }
        XCTAssertFalse(requests.contains { $0.string("@type") == "setCloseFriends" })
    }
    func testRefreshIgnoresPreviousLoadResponses() throws {
        let store = makeStore()
        store.loadCloseFriends()
        let old = try last("getCloseFriends")
        store.loadCloseFriends(refresh: true)
        let current = try last("getCloseFriends")
        answer(old, ["@type": "users", "user_ids": [bob]], in: store)
        XCTAssertFalse(requests.contains { $0.string("@type") == "getContacts" })
        answer(current, ["@type": "users", "user_ids": [alice]], in: store)
        let contacts = try last("getContacts")
        store.loadCloseFriends(refresh: true)
        answer(contacts, ["@type": "users", "user_ids": [alice, bob]], in: store)
        XCTAssertFalse(store.closeFriends.loaded)
    }
    func testSaveSortsIDsAndCommitsOnlyOnSuccess() throws {
        let store = makeStore()
        try load(store)
        store.setCloseFriends([bob, alice]) { XCTAssertNil($0) }
        let request = try last("setCloseFriends")
        XCTAssertEqual(request["user_ids"] as? [Int64], [alice, bob])
        XCTAssertEqual(store.closeFriends.userIDs, [alice]); XCTAssertTrue(store.closeFriends.saving)
        answer(request, ["@type": "ok"], in: store)
        XCTAssertEqual(store.closeFriends.userIDs, [alice, bob]); XCTAssertFalse(store.closeFriends.saving)
    }
    func testSaveErrorPreservesListAndAllowsRetryWithEmptyList() throws {
        let store = makeStore()
        try load(store)
        store.setCloseFriends([]) { XCTAssertEqual($0, "offline") }
        answer(try last("setCloseFriends"), ["@type": "error", "message": "offline"], in: store)
        XCTAssertEqual(store.closeFriends.userIDs, [alice]); XCTAssertFalse(store.closeFriends.saving)
        store.setCloseFriends([]) { XCTAssertNil($0) }
        let request = try last("setCloseFriends")
        XCTAssertEqual(request["user_ids"] as? [Int64], [])
        answer(request, ["@type": "ok"], in: store)
        XCTAssertTrue(store.closeFriends.userIDs.isEmpty); XCTAssertNil(store.closeFriends.error)
    }
    func testSaveRejectsNoncontactsSelfAndInvalidIDs() throws {
        let store = makeStore()
        try load(store)
        for ids: Set<Int64> in [[me], [0], [-1], [99]] { store.setCloseFriends(ids) { XCTAssertNotNil($0) } }
        XCTAssertFalse(requests.contains { $0.string("@type") == "setCloseFriends" })
    }
    func testSaveSerializesAndCannotBeReplacedByRefresh() throws {
        let store = makeStore()
        try load(store)
        store.setCloseFriends([bob]) { XCTAssertNil($0) }
        let request = try last("setCloseFriends"), count = requests.count
        store.setCloseFriends([]) { XCTAssertNotNil($0) }
        store.loadCloseFriends(refresh: true)
        XCTAssertEqual(requests.count, count)
        answer(request, ["@type": "ok"], in: store)
        XCTAssertEqual(store.closeFriends.userIDs, [bob])
    }
    func testExistingMemberOutsideContactsCanBeRemovedWithoutDroppingOtherMembers() throws {
        let store = makeStore()
        try load(store, friends: [alice, bob], contacts: [bob])
        store.setCloseFriends([bob]) { XCTAssertNil($0) }
        answer(try last("setCloseFriends"), ["@type": "ok"], in: store)
        XCTAssertEqual(store.closeFriends.userIDs, [bob])
        store.setCloseFriends([alice, bob]) { XCTAssertNotNil($0) }
    }
    func testUserUpdatesKeepMembershipCurrentWithoutApplyingPartialUserObjects() throws {
        let store = makeStore()
        try load(store)
        store.handle(["@type": "updateUser", "user": ["@type": "user", "id": bob, "first_name": "Bob", "is_close_friend": true]])
        XCTAssertEqual(store.closeFriends.userIDs, [alice, bob])
        store.handle(["@type": "user", "id": alice, "first_name": "Alice"])
        XCTAssertTrue(store.closeFriends.userIDs.contains(alice))
        store.handle(["@type": "updateUser", "user": ["@type": "user", "id": alice, "is_close_friend": false]])
        XCTAssertEqual(store.closeFriends.userIDs, [bob])
    }
    func testLogoutInvalidatesCloseFriendsLoadAndSaveCallbacks() throws {
        let store = makeStore()
        store.loadCloseFriends()
        let loading = try last("getCloseFriends")
        close(store)
        answer(loading, ["@type": "users", "user_ids": [alice]], in: store)
        XCTAssertFalse(store.closeFriends.loaded); XCTAssertFalse(store.closeFriends.loading)
        store.stage = .ready; store.myUserID = me
        try load(store)
        var calls = 0
        store.setCloseFriends([bob]) { error in XCTAssertNotNil(error); calls += 1 }
        let saving = try last("setCloseFriends")
        close(store)
        XCTAssertEqual(calls, 1)
        answer(saving, ["@type": "ok"], in: store)
        XCTAssertEqual(calls, 1); XCTAssertTrue(store.closeFriends.userIDs.isEmpty)
        XCTAssertFalse(store.closeFriends.saving)
    }
    func testDeletedPlaybackSelectionHandlesFirstMiddleLastAndSoleStory() {
        let a = key, b = StoryFullID(posterChatID: me, storyID: 6), c = StoryFullID(posterChatID: bob, storyID: 1)
        let order = [a, b, c]
        XCTAssertEqual(StoryPlaybackOrder.replacement(for: a, order: order, deleted: [a]), b)
        XCTAssertEqual(StoryPlaybackOrder.replacement(for: b, order: order, deleted: [b]), c)
        XCTAssertEqual(StoryPlaybackOrder.replacement(for: c, order: order, deleted: [c]), b)
        XCTAssertEqual(StoryPlaybackOrder.replacement(for: a, order: order, deleted: [a, b]), c)
        XCTAssertEqual(StoryPlaybackOrder.replacement(for: b, order: order, deleted: [a]), b)
        XCTAssertNil(StoryPlaybackOrder.replacement(for: a, order: [a], deleted: [a]))
        XCTAssertNil(StoryPlaybackOrder.replacement(for: b, order: order, deleted: Set(order)))
    }
}
