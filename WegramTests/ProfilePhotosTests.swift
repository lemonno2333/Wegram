import XCTest
import UIKit
@testable import Wegram

@MainActor
final class ProfilePhotosTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private let me: Int64 = 5_000_000_001
    private let other: Int64 = 5_000_000_002

    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
            sessionDefaults: UserDefaults(suiteName: "ProfilePhotosTests.\(UUID().uuidString)")!)
        store.stage = .ready
        store.myUserID = me
        return store
    }
    private func last(_ type: String) throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@type") == type })
    }
    private func answer(_ request: [String: Any], _ body: [String: Any], in store: TelegramStore) {
        var response = body
        response["@extra"] = request["@extra"]
        store.handle(response)
    }
    private func photo(_ id: Int64, fileID: Int64 = 80, animation: Int64 = 0,
                       path: String? = nil) -> [String: Any] {
        func file(_ id: Int64) -> [String: Any] {
            ["@type": "file", "id": id, "local": ["path": path ?? "", "is_downloading_completed": path != nil]]
        }
        var result: [String: Any] = ["@type": "chatPhoto", "id": id, "added_date": 1_700_000_000,
            "sizes": [["width": 64, "height": 64, "photo": file(fileID)]]]
        if animation > 0 {
            result["animation"] = ["file": file(animation)]
            result["small_animation"] = ["file": file(animation + 1)]
        }
        return result
    }
    private func page(_ photos: [[String: Any]], total: Int? = nil) -> [String: Any] {
        ["@type": "chatPhotos", "total_count": total ?? photos.count, "photos": photos]
    }
    private func load(_ store: TelegramStore, userID: Int64? = nil, photos: [[String: Any]], total: Int? = nil) throws {
        store.loadUserProfilePhotos(userID ?? me)
        answer(try last("getUserProfilePhotos"), page(photos, total: total), in: store)
    }
    private func current(_ id: Int64, userID: Int64? = nil, animated: Bool = false, in store: TelegramStore) {
        store.handle(["@type": "user", "id": userID ?? me, "first_name": "用户",
            "type": ["@type": "userTypeRegular"],
            "profile_photo": ["@type": "profilePhoto", "id": id, "has_animation": animated]])
    }
    private func close(_ store: TelegramStore) {
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
    }

    func testSuccessfulResponseClearsLoadingAndPreservesInt64PhotoID() throws {
        let store = makeStore()
        try load(store, photos: [photo(9_000_000_000_001)])
        XCTAssertEqual(store.userProfilePhotos[me]?.first?.id, 9_000_000_000_001)
        XCTAssertFalse(store.userProfilePhotosLoading.contains(me))
        XCTAssertTrue(store.userProfilePhotosReachedEnd.contains(me))
        XCTAssertEqual(store.userProfilePhotoCounts[me], 1)
    }

    func testConcurrentCallsAreCoalescedAndUsersHaveIndependentRequests() throws {
        let store = makeStore()
        store.loadUserProfilePhotos(me); store.loadUserProfilePhotos(me)
        let ownRequest = try last("getUserProfilePhotos")
        store.loadUserProfilePhotos(other)
        XCTAssertEqual(requests.filter { $0.string("@type") == "getUserProfilePhotos" }.count, 2)
        answer(try last("getUserProfilePhotos"), page([photo(20)]), in: store)
        XCTAssertTrue(store.userProfilePhotosLoading.contains(me))
        answer(ownRequest, page([photo(10)]), in: store)
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [10])
        XCTAssertEqual(store.userProfilePhotos[other]?.map(\.id), [20])
    }

    func testPaginationUsesServerOffsetAndDeduplicatesWithinAndAcrossPages() throws {
        let store = makeStore()
        try load(store, photos: [photo(10), photo(10), ["id": 0]], total: 6)
        XCTAssertEqual(store.userProfilePhotos[me]?.count, 1)
        XCTAssertFalse(store.userProfilePhotosReachedEnd.contains(me))
        store.loadUserProfilePhotos(me)
        XCTAssertEqual(try last("getUserProfilePhotos").int("offset"), 3)
        answer(try last("getUserProfilePhotos"), page([photo(10), photo(20), photo(20)], total: 6), in: store)
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [10, 20])
        XCTAssertTrue(store.userProfilePhotosReachedEnd.contains(me))
    }

    func testShortPageWithRemainingTotalCanContinueAndEmptyPageStops() throws {
        let store = makeStore()
        try load(store, photos: [photo(10)], total: 8)
        XCTAssertFalse(store.userProfilePhotosReachedEnd.contains(me))
        store.loadUserProfilePhotos(me)
        answer(try last("getUserProfilePhotos"), page([], total: 8), in: store)
        XCTAssertTrue(store.userProfilePhotosReachedEnd.contains(me))
    }

    func testPageErrorRetainsPhotosAndRetriesSameOffset() throws {
        let store = makeStore()
        try load(store, photos: [photo(10)], total: 3)
        store.loadUserProfilePhotos(me)
        answer(try last("getUserProfilePhotos"), ["@type": "error", "message": "NETWORK_ERROR"], in: store)
        XCTAssertEqual(store.userProfilePhotosErrors[me], "NETWORK_ERROR")
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [10])
        XCTAssertFalse(store.userProfilePhotosReachedEnd.contains(me))
        store.loadUserProfilePhotos(me)
        XCTAssertEqual(try last("getUserProfilePhotos").int("offset"), 1)
        answer(try last("getUserProfilePhotos"), page([photo(20)], total: 2), in: store)
        XCTAssertNil(store.userProfilePhotosErrors[me])
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [10, 20])
    }

    func testFailedRefreshRetainsListAndRetryRestartsAtZero() throws {
        let store = makeStore()
        try load(store, photos: [photo(10)], total: 4)
        store.loadUserProfilePhotos(me, refresh: true)
        answer(try last("getUserProfilePhotos"), ["@type": "error"], in: store)
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [10])
        store.loadUserProfilePhotos(me)
        XCTAssertEqual(try last("getUserProfilePhotos").int("offset"), 0)
        answer(try last("getUserProfilePhotos"), page([photo(20)]), in: store)
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [20])
    }

    func testRefreshSupersedesPendingPageAndLateErrorCannotClearNewLoading() throws {
        let store = makeStore()
        store.loadUserProfilePhotos(me)
        let old = try last("getUserProfilePhotos")
        store.loadUserProfilePhotos(me, refresh: true)
        let fresh = try last("getUserProfilePhotos")
        XCTAssertNotEqual(old.string("@extra"), fresh.string("@extra"))
        answer(old, ["@type": "error", "message": "OLD"], in: store)
        XCTAssertTrue(store.userProfilePhotosLoading.contains(me))
        XCTAssertNil(store.userProfilePhotosErrors[me]); XCTAssertTrue(store.errorMessage.isEmpty)
        answer(fresh, page([photo(20)]), in: store)
        answer(old, page([photo(10)]), in: store)
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [20])
    }

    func testLogoutDiscardsPendingHistoryAndMutationResponses() throws {
        let store = makeStore()
        try load(store, photos: [photo(10)], total: 5)
        store.loadUserProfilePhotos(me)
        let history = try last("getUserProfilePhotos")
        var completed = false
        store.deleteProfilePhoto(10) { _ in completed = true }
        let deletion = try last("deleteProfilePhoto")
        close(store)
        answer(history, page([photo(20)]), in: store)
        answer(deletion, ["@type": "ok"], in: store)
        XCTAssertFalse(completed)
        XCTAssertTrue(store.userProfilePhotos.isEmpty)
        XCTAssertTrue(store.userProfilePhotosLoading.isEmpty)
        XCTAssertTrue(store.userProfilePhotosErrors.isEmpty)
        XCTAssertTrue(store.userCurrentProfilePhotoIDs.isEmpty)
        XCTAssertNil(store.profilePhotoMutationID)
    }

    func testDeleteFailureNeverRemovesLocalPhotoOrCount() throws {
        let store = makeStore()
        try load(store, photos: [photo(10), photo(20)])
        var error: String?
        store.deleteProfilePhoto(10) { error = $0 }
        XCTAssertEqual(store.userProfilePhotos[me]?.count, 2)
        XCTAssertEqual(store.profilePhotoMutationID, 10)
        answer(try last("deleteProfilePhoto"), ["@type": "error", "message": "PHOTO_DELETE_FAILED"], in: store)
        XCTAssertEqual(error, "PHOTO_DELETE_FAILED")
        XCTAssertEqual(store.userProfilePhotos[me]?.count, 2)
        XCTAssertEqual(store.userProfilePhotoCounts[me], 2)
        XCTAssertNil(store.profilePhotoMutationID)
    }

    func testSuccessfulDeleteRefreshesAndOldPageCannotRestoreDeletedPhoto() throws {
        let store = makeStore()
        try load(store, photos: [photo(10), photo(20)], total: 5)
        store.loadUserProfilePhotos(me)
        let old = try last("getUserProfilePhotos")
        var completed = false
        store.deleteProfilePhoto(10) { completed = $0 == nil }
        answer(try last("deleteProfilePhoto"), ["@type": "ok"], in: store)
        XCTAssertTrue(completed)
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [20])
        let refreshed = try last("getUserProfilePhotos")
        XCTAssertEqual(refreshed.int("offset"), 0)
        answer(refreshed, page([photo(20)]), in: store)
        answer(old, page([photo(10), photo(30)]), in: store)
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [20])
        XCTAssertEqual(store.userProfilePhotoCounts[me], 1)
    }

    func testRestoreUsesMainPhotoAndBlocksCurrentOrUnownedPhotos() throws {
        let store = makeStore()
        current(10, in: store)
        try load(store, photos: [photo(10), photo(20)])
        var rejection: String?
        store.restoreProfilePhoto(10) { rejection = $0 }
        XCTAssertNotNil(rejection)
        store.restoreProfilePhoto(30)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setProfilePhoto" })
        store.restoreProfilePhoto(20)
        let request = try last("setProfilePhoto")
        XCTAssertFalse(request.bool("is_public"))
        XCTAssertEqual(request.object("photo").string("@type"), "inputChatPhotoPrevious")
        XCTAssertEqual(request.object("photo").int64("chat_photo_id"), 20)
    }

    func testMutationSerializesAndFailureCanRetry() throws {
        let store = makeStore()
        try load(store, photos: [photo(10), photo(20)])
        store.restoreProfilePhoto(20)
        let request = try last("setProfilePhoto")
        store.deleteProfilePhoto(10)
        XCTAssertFalse(requests.contains { $0.string("@type") == "deleteProfilePhoto" })
        answer(request, ["@type": "error", "message": "RETRY"], in: store)
        store.restoreProfilePhoto(20)
        XCTAssertEqual(requests.filter { $0.string("@type") == "setProfilePhoto" }.count, 2)
    }

    func testHistoricalAnimationNeverReplacesDifferentCurrentAvatar() throws {
        let store = makeStore()
        current(50, in: store)
        try load(store, photos: [photo(10, animation: 100, path: "/old.mp4")])
        store.requestProfilePhotoMedia(userID: me, photoID: 10)
        XCTAssertNil(store.animatedAvatarPath(for: me))
        XCTAssertEqual(store.userProfilePhotos[me]?.first?.animationPath, "/old.mp4")
    }

    func testCurrentAnimatedFileUpdatesLiveAndStaticChangeClearsIt() throws {
        let store = makeStore()
        current(10, animated: true, in: store)
        answer(try last("getUserProfilePhotos"), page([photo(10, animation: 100)]), in: store)
        store.handle(["@type": "updateFile", "file": ["@type": "file", "id": 101,
            "local": ["path": "/new.mp4", "is_downloading_completed": true]]])
        XCTAssertEqual(store.userProfilePhotos[me]?.first?.smallAnimationPath, "/new.mp4")
        XCTAssertEqual(store.animatedAvatarPath(for: me), "/new.mp4")
        current(20, in: store)
        XCTAssertNil(store.animatedAvatarPath(for: me))
    }

    func testRemoteCurrentPhotoChangeInvalidatesInitialPendingHistory() throws {
        let store = makeStore()
        current(10, in: store)
        store.loadUserProfilePhotos(me)
        let old = try last("getUserProfilePhotos")
        current(20, in: store)
        let new = try last("getUserProfilePhotos")
        XCTAssertNotEqual(old.string("@extra"), new.string("@extra"))
        answer(new, page([photo(20)]), in: store)
        answer(old, page([photo(10)]), in: store)
        XCTAssertEqual(store.userProfilePhotos[me]?.map(\.id), [20])
        XCTAssertEqual(store.userCurrentProfilePhotoIDs[me], 20)
    }

    func testHistoryOnlyDownloadsCurrentAnimationUntilViewerRequestsOldPhoto() throws {
        let store = makeStore()
        current(10, animated: true, in: store)
        answer(try last("getUserProfilePhotos"), page([photo(10, animation: 100), photo(20, animation: 200)]), in: store)
        let downloads = requests.filter { $0.string("@type") == "downloadFile" }.map { $0.int64("file_id") }
        XCTAssertTrue(downloads.contains(100)); XCTAssertFalse(downloads.contains(200))
        store.requestProfilePhotoMedia(userID: me, photoID: 20)
        XCTAssertEqual(requests.filter { $0.string("@type") == "downloadFile" && $0.int64("file_id") == 200 }.count, 1)
        store.requestProfilePhotoMedia(userID: me, photoID: 20)
        XCTAssertEqual(requests.filter { $0.string("@type") == "downloadFile" && $0.int64("file_id") == 200 }.count, 1)
    }

    func testSharedFileUpdatesBothUsersAndLateRemovedFileDoesNotReappear() throws {
        let store = makeStore()
        try load(store, photos: [photo(10, fileID: 80)])
        try load(store, userID: other, photos: [photo(20, fileID: 80)])
        store.handle(["@type": "updateFile", "file": ["@type": "file", "id": 80,
            "local": ["path": "/shared.jpg", "is_downloading_completed": true]]])
        XCTAssertEqual(store.userProfilePhotos[me]?.first?.path, "/shared.jpg")
        XCTAssertEqual(store.userProfilePhotos[other]?.first?.path, "/shared.jpg")
        store.loadUserProfilePhotos(me, refresh: true)
        answer(try last("getUserProfilePhotos"), page([]), in: store)
        store.handle(["@type": "updateFile", "file": ["@type": "file", "id": 80,
            "local": ["path": "/late.jpg", "is_downloading_completed": true]]])
        XCTAssertTrue(store.userProfilePhotos[me]?.isEmpty == true)
        XCTAssertEqual(store.userProfilePhotos[other]?.first?.path, "/late.jpg")
    }

    func testStaticUploadUsesMainProfilePhotoAndServerConfirmation() async throws {
        let store = makeStore()
        let completed = expectation(description: "upload callback")
        var outcome: String?
        store.setProfilePhoto(data: try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }.pngData()), fileExtension: "png") { outcome = $0; completed.fulfill() }
        // The file is staged off the main actor before the TDLib request is emitted.
        for _ in 0..<100 where !requests.contains(where: { $0.string("@type") == "setProfilePhoto" }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let request = try last("setProfilePhoto")
        XCTAssertFalse(request.bool("is_public"))
        XCTAssertEqual(request.object("photo").string("@type"), "inputChatPhotoStatic")
        let stagedPath = request.object("photo").object("photo").string("path")
        XCTAssertTrue(stagedPath.hasSuffix(".jpg"))
        let bytes = try Data(contentsOf: URL(fileURLWithPath: stagedPath))
        XCTAssertEqual(Array(bytes.prefix(2)), [0xff, 0xd8])
        answer(request, ["@type": "error", "message": "UPLOAD_FAILED"], in: store)
        await fulfillment(of: [completed], timeout: 1)
        XCTAssertEqual(outcome, "UPLOAD_FAILED")
        let path = request.object("photo").object("photo").string("path")
        try? FileManager.default.removeItem(atPath: path)
    }

    func testInvalidImageIsRejectedBeforeTelegramRequest() async {
        let store = makeStore()
        let done = expectation(description: "invalid image")
        store.setProfilePhoto(data: Data([1, 2, 3]), fileExtension: "heic") { error in
            XCTAssertNotNil(error); done.fulfill()
        }
        await fulfillment(of: [done], timeout: 2)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setProfilePhoto" })
    }

    func testUnsupportedVideoFormatIsRejectedBeforeTelegramRequest() async {
        let store = makeStore()
        let done = expectation(description: "unsupported video")
        store.setProfilePhoto(data: Data([1, 2, 3]), fileExtension: "mov") { error in
            XCTAssertTrue(error?.contains("MP4") == true); done.fulfill()
        }
        await fulfillment(of: [done], timeout: 2)
        XCTAssertFalse(requests.contains { $0.string("@type") == "setProfilePhoto" })
    }

    func testSignedPhotoIDAndLargestSizeAreRetained() throws {
        var raw = photo(-8_000_000_001)
        raw["sizes"] = [["width": 10, "height": 20, "photo": ["id": 1]],
                        ["width": 400, "height": 400, "photo": ["id": 2]]]
        let parsed = try XCTUnwrap(UserAvatarPhoto.parse(raw))
        XCTAssertEqual(parsed.id, -8_000_000_001)
        XCTAssertEqual(parsed.photoFileID, 2)
        XCTAssertNotNil(parsed.date)
    }
}

@MainActor
final class ContactRemarkTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: "ContactRemarkTests.\(UUID().uuidString)")!)
        store.stage = .ready
        store.handle(["@type": "user", "id": Int64(1001), "first_name": "Alice", "last_name": "", "is_contact": true,
                      "type": ["@type": "userTypeRegular"]])
        return store
    }

    func testRemarkChangesOnlyAfterServerConfirmsAndReordersContacts() throws {
        let store = makeStore()
        var completed = false
        store.renameContact(1001, name: "  好友备注  ") { error in
            XCTAssertNil(error); completed = true
        }
        XCTAssertFalse(completed)
        XCTAssertEqual(store.userNames[1001], "Alice")
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "addContact" })
        XCTAssertFalse(request.bool("share_phone_number"))
        store.handle(["@type": "ok", "@extra": try XCTUnwrap(request["@extra"])])
        XCTAssertTrue(completed)
        XCTAssertEqual(store.userNames[1001], "好友备注")
        XCTAssertEqual(store.userProfiles[1001]?.name, "好友备注")
        XCTAssertEqual(store.contacts.first { $0.id == 1001 }?.name, "好友备注")
    }

    func testFailedOrInvalidRemarkKeepsOriginalName() throws {
        let store = makeStore()
        var failure: String?
        store.renameContact(1001, name: "好友备注") { failure = $0 }
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "addContact" })
        store.handle(["@type": "error", "message": "保存失败", "code": 500,
                      "@extra": try XCTUnwrap(request["@extra"])])
        XCTAssertEqual(failure, "保存失败")
        XCTAssertEqual(store.userNames[1001], "Alice")
        let count = requests.count
        failure = nil
        store.renameContact(1001, name: "   ") { failure = $0 }
        XCTAssertNotNil(failure)
        XCTAssertEqual(requests.count, count)
    }
}
