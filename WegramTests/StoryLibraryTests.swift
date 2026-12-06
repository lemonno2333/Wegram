import XCTest
@testable import Wegram

@MainActor
final class StoryLibraryTests: XCTestCase {
    private let me: Int64 = 5_000_000_001
    private let other: Int64 = 5_000_000_002
    private var requests: [[String: Any]] = []
    private var profile: StoryLibraryKey { StoryLibraryKey(chatID: me, kind: .profile) }
    private var archive: StoryLibraryKey { StoryLibraryKey(chatID: me, kind: .archive) }
    private func key(_ id: Int32 = 5) -> StoryFullID { StoryFullID(posterChatID: me, storyID: id) }
    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) }, sessionDefaults: UserDefaults(suiteName: "StoryLibraryTests.\(UUID())")!)
        store.stage = .ready; store.myUserID = me
        for id in [me, other] {
            store.handle(["@type": "chat", "id": id, "title": "测试", "type": ["@type": "chatTypePrivate", "user_id": id]])
        }
        return store
    }
    private func story(_ id: Int32 = 5, posted: Bool = true, allowed: Bool = true, poster: Int64? = nil,
                       canBeAddedToAlbum: Bool = false, albumIDs: [Int32] = []) -> [String: Any] {
        ["@type": "story", "id": id, "poster_chat_id": poster ?? me, "date": 1_700_000_000,
         "is_posted_to_chat_page": posted, "can_toggle_is_posted_to_chat_page": allowed,
         "can_be_deleted": true, "can_be_added_to_album": canBeAddedToAlbum, "album_ids": albumIDs]
    }
    private func page(_ ids: [Int32], total: Int, pinned: [Int32] = [], posted: Bool = true) -> [String: Any] {
        ["@type": "stories", "total_count": total, "stories": ids.map { story($0, posted: posted) }, "pinned_story_ids": pinned]
    }
    private func last(_ type: String) throws -> [String: Any] { try XCTUnwrap(requests.last { $0.string("@type") == type }) }
    private func answer(_ request: [String: Any], _ body: [String: Any], _ store: TelegramStore) {
        var body = body; body["@extra"] = request["@extra"]; store.handle(body)
    }
    private func update(_ body: [String: Any], _ store: TelegramStore) { store.handle(["@type": "updateStory", "story": body]) }
    private func toggle(_ store: TelegramStore, posted: Bool = false, done: @escaping (String?) -> Void = { _ in }) {
        store.setStoryPostedToProfile(key(), posted: posted, completion: done)
    }
    private func albumStore(_ albumID: Int32 = 9) -> (TelegramStore, StoryAlbumKey) {
        let store = makeStore()
        store.storyAlbums[me] = StoryAlbumsPage(albums: [StoryAlbumItem(id: albumID, name: "相册")], loaded: true)
        return (store, StoryAlbumKey(chatID: me, albumID: albumID))
    }
    func testUnopenedContactChatIsCreatedBeforeLoadingStories() throws {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) }, sessionDefaults: UserDefaults(suiteName: "StoryLibraryTests.\(UUID())")!)
        store.stage = .ready; store.myUserID = me
        store.loadStoryLibrary(profile)
        XCTAssertFalse(requests.contains { $0.string("@type") == "getChatPostedToChatPageStories" })
        let create = try last("createPrivateChat")
        XCTAssertEqual(create.int64("user_id"), me)
        answer(create, ["@type": "error", "message": "unavailable"], store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.error, "unavailable")
        store.loadStoryLibrary(profile)
        answer(try last("createPrivateChat"), ["@type": "chat", "id": me], store)
        XCTAssertEqual(try last("getChatPostedToChatPageStories").int64("chat_id"), me)
        answer(try last("getChatPostedToChatPageStories"), page([5], total: 1), store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.ids, [5])
    }
    func testProfileAndArchiveHaveIndependentRequestsAndOwnerOnlyArchive() throws {
        let store = makeStore()
        store.loadStoryLibrary(profile); store.loadStoryLibrary(archive)
        XCTAssertEqual(try last("getChatPostedToChatPageStories").int64("chat_id"), me)
        XCTAssertEqual(try last("getChatArchivedStories").int("from_story_id"), 0)
        let count = requests.count
        store.loadStoryLibrary(profile)
        store.loadStoryLibrary(StoryLibraryKey(chatID: other, kind: .archive))
        XCTAssertEqual(requests.count, count)
        let contact = StoryLibraryKey(chatID: other, kind: .profile)
        store.loadStoryLibrary(contact)
        XCTAssertEqual(try last("getChatPostedToChatPageStories").int64("chat_id"), other)
    }
    func testShortPagesContinueAndPinnedDuplicateDoesNotChangeCursor() throws {
        let store = makeStore(); store.loadStoryLibrary(profile)
        answer(try last("getChatPostedToChatPageStories"), page([5, 11, 9], total: 4, pinned: [5]), store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.ids, [5, 11, 9])
        XCTAssertFalse(try XCTUnwrap(store.storyLibraryPages[profile]).reachedEnd)
        store.loadStoryLibrary(profile)
        let next = try last("getChatPostedToChatPageStories")
        XCTAssertEqual(next.int("from_story_id"), 9)
        answer(next, page([7, 5], total: 4, pinned: [5]), store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.ids, [5, 11, 9, 7])
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[profile]).reachedEnd)
        let count = requests.count; store.loadStoryLibrary(profile); XCTAssertEqual(requests.count, count)
    }
    func testPaginationFailureKeepsItemsAndRetriesSameCursor() throws {
        let store = makeStore(); store.loadStoryLibrary(archive)
        answer(try last("getChatArchivedStories"), page([10], total: 3, posted: false), store)
        store.loadStoryLibrary(archive)
        answer(try last("getChatArchivedStories"), ["@type": "error", "message": "offline"], store)
        XCTAssertEqual(store.storyLibraryPages[archive]?.ids, [10])
        XCTAssertEqual(store.storyLibraryPages[archive]?.error, "offline")
        store.loadStoryLibrary(archive)
        XCTAssertEqual(try last("getChatArchivedStories").int("from_story_id"), 10)
        answer(try last("getChatArchivedStories"), page([9], total: 3, posted: false), store)
        XCTAssertNil(store.storyLibraryPages[archive]?.error)
        XCTAssertEqual(store.storyLibraryPages[archive]?.ids, [10, 9])
    }
    func testEmptyAndRepeatedCursorStopPagination() throws {
        let store = makeStore(); store.loadStoryLibrary(archive)
        answer(try last("getChatArchivedStories"), page([10], total: 20), store)
        store.loadStoryLibrary(archive)
        answer(try last("getChatArchivedStories"), page([10], total: 20), store)
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[archive]).reachedEnd)
        store.loadStoryLibrary(profile)
        answer(try last("getChatPostedToChatPageStories"), page([], total: 0), store)
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[profile]).loaded)
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[profile]).reachedEnd)
    }
    func testRefreshInvalidatesEarlierResponseAndRetainsContentOnFailure() throws {
        let store = makeStore(); store.loadStoryLibrary(profile)
        answer(try last("getChatPostedToChatPageStories"), page([10], total: 3), store)
        store.loadStoryLibrary(profile)
        let old = try last("getChatPostedToChatPageStories")
        store.loadStoryLibrary(profile, refresh: true)
        let fresh = try last("getChatPostedToChatPageStories")
        answer(old, page([9], total: 3), store)
        XCTAssertNil(store.storyItems[key(9)])
        answer(fresh, ["@type": "error", "message": "offline"], store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.ids, [10])
        store.loadStoryLibrary(profile)
        XCTAssertEqual(try last("getChatPostedToChatPageStories").int("from_story_id"), 0)
        answer(try last("getChatPostedToChatPageStories"), page([12], total: 1), store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.ids, [12])
    }
    func testRemoteDeletionCannotBeResurrectedByListResponse() throws {
        let store = makeStore(); store.loadStoryLibrary(profile)
        store.handle(["@type": "updateStoryDeleted", "story_poster_chat_id": me, "story_id": 5])
        answer(try last("getChatPostedToChatPageStories"), page([5], total: 1), store)
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[profile]).ids.isEmpty)
        XCTAssertNil(store.storyItems[key()])
    }
    func testLiveRemovalWinsOverOldProfilePage() throws {
        let store = makeStore(); store.loadStoryLibrary(profile)
        update(story(posted: false), store)
        answer(try last("getChatPostedToChatPageStories"), page([5], total: 1), store)
        XCTAssertFalse(try XCTUnwrap(store.storyItems[key()]).isPostedToChatPage)
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[profile]).ids.isEmpty)
    }
    func testLiveNewStoryIsNotLostDuringRefresh() throws {
        let store = makeStore(); store.loadStoryLibrary(profile)
        answer(try last("getChatPostedToChatPageStories"), page([5], total: 1), store)
        store.loadStoryLibrary(profile, refresh: true)
        update(story(12), store)
        answer(try last("getChatPostedToChatPageStories"), page([5], total: 1), store)
        XCTAssertEqual(store.storyLibraryPages[profile]?.ids, [12, 5])
    }
    func testToggleUsesServerCapabilityAndSerializesWithDeletion() throws {
        let store = makeStore(); update(story(), store)
        toggle(store)
        let request = try last("toggleStoryIsPostedToChatPage")
        XCTAssertEqual(request.int64("story_poster_chat_id"), me); XCTAssertEqual(request.int("story_id"), 5)
        XCTAssertFalse(request.bool("is_posted_to_chat_page"))
        XCTAssertTrue(store.storyProfileSaving.contains(key()))
        var failure: String?
        toggle(store) { failure = $0 }; XCTAssertNotNil(failure)
        store.deleteStory(posterChatID: me, storyID: 5) { failure = $0 }; XCTAssertNotNil(failure)
        XCTAssertFalse(requests.contains { $0.string("@type") == "deleteStory" })
        answer(request, ["@type": "ok"], store)
        XCTAssertFalse(store.storyProfileSaving.contains(key()))
        XCTAssertFalse(try XCTUnwrap(store.storyItems[key()]).isPostedToChatPage)
    }
    func testToggleFailureRetainsItemAndCanRetry() throws {
        let store = makeStore(); update(story(), store)
        var error: String?
        toggle(store) { error = $0 }
        answer(try last("toggleStoryIsPostedToChatPage"), ["@type": "error", "message": "offline"], store)
        XCTAssertEqual(error, "offline"); XCTAssertTrue(try XCTUnwrap(store.storyItems[key()]).isPostedToChatPage)
        toggle(store) { error = $0 }
        answer(try last("toggleStoryIsPostedToChatPage"), ["@type": "ok"], store)
        XCTAssertNil(error); XCTAssertFalse(try XCTUnwrap(store.storyItems[key()]).isPostedToChatPage)
    }
    func testMissingCapabilityAndUnavailableStoryNeverSubmitToggle() {
        let store = makeStore()
        var errors = 0
        toggle(store) { if $0 != nil { errors += 1 } }
        update(story(allowed: false), store)
        toggle(store) { if $0 != nil { errors += 1 } }
        XCTAssertEqual(errors, 2)
        XCTAssertFalse(requests.contains { $0.string("@type") == "toggleStoryIsPostedToChatPage" })
    }
    func testSuccessfulToggleRemovesProfileTileKeepsArchiveAndRefreshesLists() throws {
        let store = makeStore(); store.loadStoryLibrary(profile); store.loadStoryLibrary(archive)
        answer(try last("getChatPostedToChatPageStories"), page([5], total: 1, pinned: [5]), store)
        answer(try last("getChatArchivedStories"), page([5], total: 1), store)
        toggle(store); answer(try last("toggleStoryIsPostedToChatPage"), ["@type": "ok"], store)
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[profile]).ids.isEmpty)
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[profile]).pinnedIDs.isEmpty)
        XCTAssertEqual(store.storyLibraryPages[archive]?.ids, [5])
        XCTAssertEqual(try last("getChatPostedToChatPageStories").int("from_story_id"), 0)
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[archive]).loading)
    }
    func testOtherPosterAndTemporaryIDAreExcludedFromResponse() throws {
        let store = makeStore(); store.loadStoryLibrary(archive)
        answer(try last("getChatArchivedStories"), ["@type": "stories", "total_count": 2, "stories": [story(poster: other), story(-1)]], store)
        XCTAssertTrue(try XCTUnwrap(store.storyLibraryPages[archive]).ids.isEmpty)
        XCTAssertNil(store.storyItems[key(-1)])
    }
    func testLiveVisibilityUpdateIsNotOverwrittenByToggleAcknowledgement() throws {
        let store = makeStore(); update(story(), store)
        toggle(store)
        update(story(posted: true), store)
        answer(try last("toggleStoryIsPostedToChatPage"), ["@type": "ok"], store)
        XCTAssertTrue(try XCTUnwrap(store.storyItems[key()]).isPostedToChatPage)
    }
    func testLogoutClearsListsAndIgnoresPendingResponses() throws {
        let store = makeStore(); update(story(), store); toggle(store)
        let change = try last("toggleStoryIsPostedToChatPage")
        store.storyAlbums[me] = StoryAlbumsPage(albums: [StoryAlbumItem(id: 9, name: "相册")], loaded: true)
        store.storyAlbumStories[StoryAlbumKey(chatID: me, albumID: 9)] = StoryAlbumStoriesPage(ids: [5], totalCount: 1, loaded: true)
        store.storyAlbumSaving.insert(me)
        store.loadStoryLibrary(profile); let list = try last("getChatPostedToChatPageStories")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        answer(list, page([5], total: 1), store); answer(change, ["@type": "ok"], store)
        XCTAssertTrue(store.storyLibraryPages.isEmpty); XCTAssertTrue(store.storyItems.isEmpty); XCTAssertTrue(store.storyProfileSaving.isEmpty)
        XCTAssertTrue(store.storyAlbums.isEmpty); XCTAssertTrue(store.storyAlbumStories.isEmpty); XCTAssertTrue(store.storyAlbumSaving.isEmpty)
    }
    func testStoryAlbumCapabilitiesAreParsed() throws {
        let item = try XCTUnwrap(StoryItem.parse(story(canBeAddedToAlbum: true, albumIDs: [9, 12])))
        XCTAssertTrue(item.canBeAddedToAlbum)
        XCTAssertEqual(item.albumIDs, [9, 12])
    }
    func testAlbumPaginationAdvancesByRawShortPageSizeUntilEmpty() throws {
        let (store, albumKey) = albumStore()
        store.loadStoryAlbumStories(albumKey)
        let first = try last("getStoryAlbumStories")
        XCTAssertEqual(first.int("offset"), 0)
        answer(first, ["@type": "stories", "total_count": 4,
                      "stories": [story(5, canBeAddedToAlbum: true), story(0)]], store)
        XCTAssertEqual(store.storyAlbumStories[albumKey]?.ids, [5])
        XCTAssertEqual(store.storyAlbumStories[albumKey]?.cursor, 2)
        XCTAssertFalse(try XCTUnwrap(store.storyAlbumStories[albumKey]).reachedEnd)
        XCTAssertEqual(store.storyAlbumStories[albumKey]?.totalCount, 4)

        store.loadStoryAlbumStories(albumKey)
        let second = try last("getStoryAlbumStories")
        XCTAssertEqual(second.int("offset"), 2)
        answer(second, ["@type": "stories", "total_count": 4,
                        "stories": [story(7), story(8)]], store)
        XCTAssertEqual(store.storyAlbumStories[albumKey]?.cursor, 4)
        XCTAssertFalse(try XCTUnwrap(store.storyAlbumStories[albumKey]).reachedEnd)

        store.loadStoryAlbumStories(albumKey)
        let end = try last("getStoryAlbumStories")
        XCTAssertEqual(end.int("offset"), 4)
        answer(end, ["@type": "stories", "total_count": 4, "stories": []], store)
        XCTAssertTrue(try XCTUnwrap(store.storyAlbumStories[albumKey]).reachedEnd)
    }
    func testAddingStoriesChecksAlbumCapacityBeforeMutation() throws {
        let (store, albumKey) = albumStore()
        update(story(11, canBeAddedToAlbum: true), store)
        update(story(12, canBeAddedToAlbum: true), store)
        var error: String?
        store.addStoryAlbumStories(chatID: me, albumID: albumKey.albumID, storyIDs: [11, 12]) { error = $0 }
        XCTAssertTrue(store.storyAlbumSaving.contains(me))
        let option = try last("getOption")
        XCTAssertEqual(option.string("name"), "story_album_size_max")
        answer(option, ["@type": "optionValueInteger", "value": 4], store)
        let first = try last("getStoryAlbumStories")
        XCTAssertEqual(first.int("offset"), 0)
        XCTAssertEqual(first.int("limit"), 100)
        answer(first, ["@type": "stories", "total_count": 1, "stories": [story(5)]], store)
        let second = try last("getStoryAlbumStories")
        XCTAssertEqual(second.int("offset"), 1)
        answer(second, ["@type": "stories", "total_count": 1, "stories": [story(6), story(7)]], store)
        let end = try last("getStoryAlbumStories")
        XCTAssertEqual(end.int("offset"), 3)
        answer(end, ["@type": "stories", "total_count": 1, "stories": []], store)
        XCTAssertEqual(error, "相册最多保存 4 条动态，请先移除部分动态")
        XCTAssertFalse(requests.contains { $0.string("@type") == "addStoryAlbumStories" })
        XCTAssertFalse(store.storyAlbumSaving.contains(me))
    }
    func testAddingStoriesPreservesInputOrderAndRefreshesOnSuccess() throws {
        let (store, albumKey) = albumStore()
        update(story(11, canBeAddedToAlbum: true), store)
        update(story(12, canBeAddedToAlbum: true), store)
        var error: String?
        store.addStoryAlbumStories(chatID: me, albumID: albumKey.albumID, storyIDs: [12, 11]) { error = $0 }
        let option = try last("getOption")
        answer(option, ["@type": "optionValueInteger", "value": 5], store)
        let current = try last("getStoryAlbumStories")
        answer(current, ["@type": "stories", "total_count": 1,
                         "stories": [story(5), story(6), story(7)]], store)
        let end = try last("getStoryAlbumStories")
        XCTAssertEqual(end.int("offset"), 3)
        answer(end, ["@type": "stories", "total_count": 1, "stories": []], store)
        let add = try last("addStoryAlbumStories")
        XCTAssertEqual(add.array("story_ids").compactMap { ($0 as? NSNumber)?.int32Value }, [12, 11])
        answer(add, ["@type": "storyAlbum", "id": 9, "name": "相册"], store)
        XCTAssertNil(error)
        XCTAssertFalse(store.storyAlbumSaving.contains(me))
        XCTAssertEqual(store.storyItems[key(12)]?.albumIDs, [9])
        XCTAssertEqual(store.storyItems[key(11)]?.albumIDs, [9])
        let refresh = try last("getStoryAlbumStories")
        XCTAssertEqual(refresh.int("offset"), 0)
    }
    func testAlbumMutationSerializesWithStoryMutations() throws {
        let (store, albumKey) = albumStore()
        update(story(canBeAddedToAlbum: true), store)
        store.addStoryAlbumStories(chatID: me, albumID: albumKey.albumID, storyIDs: [5]) { _ in }
        var errors: [String?] = []
        toggle(store) { errors.append($0) }
        store.changeStoryPins(chatID: me, change: .toggle(5, pinned: false)) { errors.append($0) }
        store.deleteStory(posterChatID: me, storyID: 5) { errors.append($0) }
        XCTAssertEqual(errors.count, 3)
        XCTAssertTrue(errors.allSatisfy { $0 != nil })
        XCTAssertFalse(requests.contains { ["toggleStoryIsPostedToChatPage", "getChatPostedToChatPageStories", "deleteStory"].contains($0.string("@type")) })
    }
    func testDeletingStoryRemovesItFromCachedAlbumPages() throws {
        let (store, albumKey) = albumStore()
        update(story(5, canBeAddedToAlbum: true, albumIDs: [albumKey.albumID]), store)
        update(story(6, canBeAddedToAlbum: true, albumIDs: [albumKey.albumID]), store)
        store.storyAlbumStories[albumKey] = StoryAlbumStoriesPage(ids: [5, 6], cursor: 2, totalCount: 2, loaded: true)
        store.deleteStory(posterChatID: me, storyID: 5) { XCTAssertNil($0) }
        let deletion = try last("deleteStory")
        answer(deletion, ["@type": "ok"], store)
        XCTAssertNil(store.storyItems[key(5)])
        XCTAssertEqual(store.storyAlbumStories[albumKey]?.ids, [6])
        XCTAssertEqual(store.storyAlbumStories[albumKey]?.totalCount, 1)
        let refresh = try last("getStoryAlbumStories")
        answer(refresh, ["@type": "stories", "total_count": 1, "stories": [story(6, canBeAddedToAlbum: true, albumIDs: [albumKey.albumID])]], store)
        XCTAssertEqual(store.storyAlbumStories[albumKey]?.ids, [6])
    }
    func testCreateRenameAndDeleteAlbumUpdateLocalMembership() throws {
        let store = makeStore()
        store.storyAlbums[me] = StoryAlbumsPage(loaded: true)
        update(story(5, canBeAddedToAlbum: true), store)
        store.createStoryAlbum(chatID: me, name: "相册", storyIDs: [5]) { XCTAssertNil($0) }
        let create = try last("createStoryAlbum")
        XCTAssertEqual(create.array("story_ids").compactMap { ($0 as? NSNumber)?.int32Value }, [5])
        answer(create, ["@type": "storyAlbum", "id": 9, "name": "相册"], store)
        XCTAssertEqual(store.storyAlbums[me]?.albums.map(\.id), [9])
        XCTAssertEqual(store.storyItems[key(5)]?.albumIDs, [9])

        store.renameStoryAlbum(chatID: me, albumID: 9, name: "收藏") { XCTAssertNil($0) }
        let rename = try last("setStoryAlbumName")
        answer(rename, ["@type": "storyAlbum", "id": 9, "name": "收藏"], store)
        XCTAssertEqual(store.storyAlbums[me]?.albums.first?.name, "收藏")

        store.storyAlbumStories[StoryAlbumKey(chatID: me, albumID: 9)] = StoryAlbumStoriesPage(ids: [5], totalCount: 1, loaded: true)
        store.deleteStoryAlbum(chatID: me, albumID: 9) { XCTAssertNil($0) }
        answer(try last("deleteStoryAlbum"), ["@type": "ok"], store)
        XCTAssertTrue(store.storyAlbums[me]?.albums.isEmpty == true)
        XCTAssertNil(store.storyAlbumStories[StoryAlbumKey(chatID: me, albumID: 9)])
        XCTAssertTrue(try XCTUnwrap(store.storyItems[key(5)]).albumIDs.isEmpty)
    }
    func testReorderingAlbumsSendsFullOrderAndAppliesOnlyAfterSuccess() throws {
        let (store, _) = albumStore()
        store.storyAlbums[me] = StoryAlbumsPage(albums: [
            StoryAlbumItem(id: 9, name: "相册一"),
            StoryAlbumItem(id: 10, name: "相册二"),
            StoryAlbumItem(id: 11, name: "相册三")
        ], loaded: true)
        var error: String?
        store.reorderStoryAlbums(chatID: me, albumIDs: [11, 9, 10]) { error = $0 }
        let reorder = try last("reorderStoryAlbums")
        XCTAssertEqual(reorder.int64("chat_id"), me)
        XCTAssertEqual(reorder.array("story_album_ids").compactMap { ($0 as? NSNumber)?.int32Value }, [11, 9, 10])
        XCTAssertEqual(store.storyAlbums[me]?.albums.map(\.id), [9, 10, 11])
        XCTAssertTrue(store.storyAlbumSaving.contains(me))

        answer(reorder, ["@type": "ok"], store)
        XCTAssertNil(error)
        XCTAssertEqual(store.storyAlbums[me]?.albums.map(\.id), [11, 9, 10])
        XCTAssertFalse(store.storyAlbumSaving.contains(me))
    }
    func testAlbumReorderRejectsIncompleteAndDuplicateOrders() throws {
        let (store, _) = albumStore()
        store.storyAlbums[me] = StoryAlbumsPage(albums: [
            StoryAlbumItem(id: 9, name: "相册一"), StoryAlbumItem(id: 10, name: "相册二")
        ], loaded: true)
        var errors: [String?] = []
        store.reorderStoryAlbums(chatID: me, albumIDs: [9]) { errors.append($0) }
        store.reorderStoryAlbums(chatID: me, albumIDs: [9, 9]) { errors.append($0) }
        XCTAssertEqual(errors.count, 2)
        XCTAssertTrue(errors.allSatisfy { $0 != nil })
        XCTAssertFalse(requests.contains { $0.string("@type") == "reorderStoryAlbums" })
        XCTAssertEqual(store.storyAlbums[me]?.albums.map(\.id), [9, 10])
    }
    func testAlbumReorderFailurePreservesOrderAndReleasesMutationLock() throws {
        let (store, _) = albumStore()
        store.storyAlbums[me] = StoryAlbumsPage(albums: [
            StoryAlbumItem(id: 9, name: "相册一"), StoryAlbumItem(id: 10, name: "相册二")
        ], loaded: true)
        var error: String?
        store.reorderStoryAlbums(chatID: me, albumIDs: [10, 9]) { error = $0 }
        answer(try last("reorderStoryAlbums"), ["@type": "error", "message": "offline"], store)
        XCTAssertEqual(error, "offline")
        XCTAssertEqual(store.storyAlbums[me]?.albums.map(\.id), [9, 10])
        XCTAssertFalse(store.storyAlbumSaving.contains(me))
    }
}
