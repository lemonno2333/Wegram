import XCTest
import UIKit
@testable import Wegram

@MainActor
final class StoryRecoveryTests: XCTestCase {
    private let me: Int64 = 5_000_000_001
    private var requests: [[String: Any]] = []
    private var sources: [URL] = []

    private func store() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
            sessionDefaults: UserDefaults(suiteName: "StoryRecoveryTests.\(UUID().uuidString)")!)
        store.stage = .ready; store.myUserID = me
        store.handle(["@type": "user", "id": me, "is_premium": true])
        return store
    }
    private func close(_ store: TelegramStore) {
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        sources.forEach { try? FileManager.default.removeItem(at: $0) }; sources = []
    }
    private func photo() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        try XCTUnwrap(image.pngData()).write(to: url); sources.append(url); return url
    }
    private func request() async throws -> [String: Any] {
        for _ in 0..<2_400 {
            if let request = requests.last(where: { $0.string("@type") == "postStory" }) { return request }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw NSError(domain: "StoryRecoveryTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "postStory not sent"])
    }
    private func story(_ id: Int32, owner: Int64? = nil) -> [String: Any] {
        ["@type": "story", "id": id, "poster_chat_id": owner ?? me, "date": 1_700_000_000]
    }
    private func answer(_ request: [String: Any], _ response: [String: Any], in store: TelegramStore) {
        var value = response; value["@extra"] = request["@extra"]; store.handle(value)
    }
    private func fail(_ store: TelegramStore, id: Int32 = -20) {
        store.handle(["@type": "updateStoryPostFailed", "story": story(id),
                      "error": ["@type": "error", "code": 400, "message": "UPLOAD_FAILED"]])
    }
    private func succeed(_ store: TelegramStore, old: Int32 = -20) {
        store.handle(["@type": "updateStoryPostSucceeded", "old_story_id": old, "story": story(60)])
    }
    private func failed(_ store: TelegramStore) async throws -> FailedStoryDraft {
        let url = try photo()
        var media = TelegramMediaDraft(url: url, isVideo: false)
        media.photo.crop = .portrait; media.photo.brightness = 0.2; media.caption = "未压平的原稿"
        store.postPhotoStory(chatID: me, url: url, caption: media.caption,
            privacy: StoryPrivacy(.selectedUsers, userIDs: [me]),
            options: .init(activePeriod: 21_600, protectContent: true, keepOnProfile: true), sourceDraft: media)
        let sent = try await request()
        answer(sent, story(-20), in: store)
        fail(store)
        return try XCTUnwrap(store.failedStoryDrafts.first)
    }

    func testFailureRetainsOriginalMediaEditsCaptionAudienceAndOptions() async throws {
        let store = store(); defer { close(store) }
        let item = try await failed(store), media = item.draft.media
        XCTAssertEqual(store.failedStoryDrafts.count, 1)
        XCTAssertEqual(media.caption, "未压平的原稿")
        XCTAssertEqual(media.photo.crop, .portrait); XCTAssertEqual(media.photo.brightness, 0.2)
        XCTAssertEqual(item.draft.privacy, StoryPrivacy(.selectedUsers, userIDs: [me]))
        XCTAssertEqual(item.draft.options, .init(activePeriod: 21_600, protectContent: true, keepOnProfile: true))
        XCTAssertNotEqual(media.url, sources[0])
        XCTAssertEqual(try Data(contentsOf: media.url), try Data(contentsOf: sources[0]))
        try FileManager.default.removeItem(at: sources[0])
        XCTAssertTrue(FileManager.default.fileExists(atPath: media.url.path))
        XCTAssertNil(store.storyItems[item.id]); XCTAssertTrue(item.message.contains("UPLOAD_FAILED"))
        fail(store); XCTAssertEqual(store.failedStoryDrafts.count, 1)
    }
    func testRetryReplacesRecordOnlyAfterAcceptanceAndRetainsNewEdits() async throws {
        let store = store(); defer { close(store) }
        let old = try await failed(store); requests = []
        var revised = old.draft.media; revised.caption = "修改后"; revised.photo.brightness = -0.1
        store.postPhotoStory(chatID: me, url: revised.url, caption: revised.caption, privacy: StoryPrivacy(.contacts),
            sourceDraft: revised, replacingFailedStory: old.id)
        XCTAssertEqual(store.failedStoryDrafts.count, 1)
        let retry = try await request()
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.draft.media.url.path))
        answer(retry, story(-21), in: store)
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.draft.media.url.path))
        fail(store, id: -21)
        let new = try XCTUnwrap(store.failedStoryDrafts.first)
        XCTAssertEqual(new.id.storyID, -21); XCTAssertEqual(new.draft.media.caption, "修改后")
        XCTAssertEqual(new.draft.media.photo.brightness, -0.1); XCTAssertEqual(new.draft.privacy, StoryPrivacy(.contacts))
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.draft.media.url.path))
    }
    func testRejectedRetryKeepsFailedOriginalAndReportsError() async throws {
        let store = store(); defer { close(store) }
        let old = try await failed(store); requests = []; var message: String?
        store.postPhotoStory(chatID: me, url: old.draft.media.url, replacingFailedStory: old.id) { message = $0 }
        let retry = try await request()
        answer(retry, ["@type": "error", "message": "RATE_LIMIT"], in: store)
        XCTAssertEqual(message, "RATE_LIMIT"); XCTAssertFalse(store.storyPhotoPosting)
        XCTAssertEqual(store.failedStoryDrafts.map(\.id), [old.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.draft.media.url.path))
    }
    func testInFlightRetryCannotBeDuplicatedOrDiscarded() async throws {
        let store = store(); defer { close(store) }
        let old = try await failed(store); requests = []
        store.postPhotoStory(chatID: me, url: old.draft.media.url, replacingFailedStory: old.id)
        var duplicate: String?
        store.postPhotoStory(chatID: me, url: old.draft.media.url, replacingFailedStory: old.id) { duplicate = $0 }
        store.discardFailedStory(old.id)
        XCTAssertNotNil(duplicate); XCTAssertEqual(store.failedStoryDrafts.count, 1)
        let retry = try await request()
        XCTAssertEqual(requests.filter { $0.string("@type") == "postStory" }.count, 1)
        answer(retry, ["@type": "error", "message": "CLEANUP"], in: store)
    }
    func testDiscardDeletesOnlyLocalRecoveryMedia() async throws {
        let store = store(); defer { close(store) }
        let item = try await failed(store); requests = []
        store.discardFailedStory(item.id)
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.draft.media.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sources[0].path)); XCTAssertTrue(requests.isEmpty)
    }
    func testMissingRecoveryFileDoesNotSubmitOrLoseRecord() async throws {
        let store = store(); defer { close(store) }
        let item = try await failed(store); requests = []
        try FileManager.default.removeItem(at: item.draft.media.url)
        var message: String?
        store.postPhotoStory(chatID: me, url: item.draft.media.url, replacingFailedStory: item.id) { message = $0 }
        XCTAssertNotNil(message); XCTAssertTrue(requests.isEmpty); XCTAssertEqual(store.failedStoryDrafts.count, 1)
    }
    func testRemovedDraftCannotBeSubmittedAgain() async throws {
        let store = store(); defer { close(store) }
        let item = try await failed(store); store.discardFailedStory(item.id); requests = []
        var message: String?
        store.postPhotoStory(chatID: me, url: try photo(), replacingFailedStory: item.id) { message = $0 }
        XCTAssertNotNil(message); XCTAssertTrue(requests.isEmpty); XCTAssertFalse(store.storyPhotoPosting)
    }
    func testFinalSuccessCleansFailedSnapshot() async throws {
        let store = store(); defer { close(store) }
        let item = try await failed(store)
        succeed(store)
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.draft.media.url.path))
        XCTAssertNotNil(store.storyItems[StoryFullID(posterChatID: me, storyID: 60)])
    }
    func testFailureBeforeResponseIsRecoveredExactlyOnce() async throws {
        let store = store(); defer { close(store) }
        store.postPhotoStory(chatID: me, url: try photo())
        let sent = try await request(), path = sent.object("content").object("photo").string("path"); fail(store)
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
        answer(sent, story(-20), in: store)
        XCTAssertFalse(path.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertEqual(store.failedStoryDrafts.count, 1); XCTAssertNil(store.storyItems[StoryFullID(posterChatID: me, storyID: -20)])
    }
    func testSuccessBeforeResponseDoesNotRestoreTemporaryStory() async throws {
        let store = store(); defer { close(store) }
        store.postPhotoStory(chatID: me, url: try photo())
        let sent = try await request(), path = sent.object("content").object("photo").string("path"); succeed(store)
        answer(sent, story(-20), in: store)
        XCTAssertFalse(path.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
        XCTAssertNil(store.storyItems[StoryFullID(posterChatID: me, storyID: -20)])
        XCTAssertNotNil(store.storyItems[StoryFullID(posterChatID: me, storyID: 60)])
    }
    func testDeleteUpdateCleansRecoveryAndPreventsLateAcceptance() async throws {
        let store = store(); defer { close(store) }
        let item = try await failed(store)
        store.handle(["@type": "updateStoryDeleted", "story_poster_chat_id": me, "story_id": -20])
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.draft.media.url.path))
        requests = []; store.postPhotoStory(chatID: me, url: try photo())
        let sent = try await request(), path = sent.object("content").object("photo").string("path")
        store.handle(["@type": "updateStoryDeleted", "story_poster_chat_id": me, "story_id": -21])
        answer(sent, story(-21), in: store); fail(store, id: -21)
        XCTAssertFalse(path.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
    }
    func testLogoutClearsMediaAndLateFailureCannotReviveRecord() async throws {
        let store = store(); let item = try await failed(store)
        close(store); store.errorMessage = ""; fail(store)
        XCTAssertTrue(store.errorMessage.isEmpty)
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.draft.media.url.path))
    }
    func testLogoutIgnoresLateRequestAcceptance() async throws {
        let store = store()
        store.postPhotoStory(chatID: me, url: try photo())
        let sent = try await request(); close(store)
        answer(sent, story(-20), in: store); fail(store)
        XCTAssertTrue(store.failedStoryDrafts.isEmpty); XCTAssertFalse(store.storyPhotoPosting)
    }
    func testUnrelatedAccountFailureDoesNotCreateRecoveryRecord() {
        let store = store(); defer { close(store) }
        store.handle(["@type": "updateStoryPostFailed", "story": story(-20, owner: me + 1), "error": ["message": "OTHER"]])
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
    }
    func testSnapshotPreservesVideoTrimMuteAndAnnotations() throws {
        let source = try photo(); defer { sources.forEach { try? FileManager.default.removeItem(at: $0) }; sources = [] }
        var media = TelegramMediaDraft(url: source, isVideo: true)
        media.video = .init(start: 3, duration: 8); media.muted = true; media.caption = "裁剪说明"; media.photo.brightness = 0.1
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = try StoryUploadDraft(media: media, privacy: StoryPrivacy(.contacts), options: .init()).retained(in: directory)
        XCTAssertEqual(copy.media.video, media.video); XCTAssertEqual(copy.media.muted, true)
        XCTAssertEqual(copy.media.photo, media.photo); XCTAssertEqual(copy.media.caption, media.caption)
        XCTAssertNotEqual(copy.media.url, source)
    }
    func testMissingOriginalDoesNotSubmitFlattenedExportAsRecoverableDraft() async throws {
        let store = store(); defer { close(store) }
        let exported = try photo(), missing = try photo()
        try FileManager.default.removeItem(at: missing)
        let done = expectation(description: "missing original reported")
        store.postPhotoStory(chatID: me, url: exported, sourceDraft: TelegramMediaDraft(url: missing, isVideo: false)) { message in
            XCTAssertNotNil(message); done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertFalse(store.storyPhotoPosting); XCTAssertTrue(store.failedStoryDrafts.isEmpty)
        XCTAssertFalse(requests.contains { $0.string("@type") == "postStory" })
    }
    func testAcceptedExportIsRetainedUntilFinalSuccess() async throws {
        let store = store(); defer { close(store) }
        let original = try photo()
        store.postPhotoStory(chatID: me, url: original)
        let sent = try await request(), path = sent.object("content").object("photo").string("path")
        XCTAssertFalse(path.isEmpty)
        answer(sent, story(-20), in: store)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        succeed(store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
    }
    func testFailedExportIsRemovedButRecoveryOriginalRemains() async throws {
        let store = store(); defer { close(store) }
        let item = try await failed(store)
        let sent = try await request(), path = sent.object("content").object("photo").string("path")
        XCTAssertFalse(path.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.draft.media.url.path))
    }
    func testDeleteRemovesAcceptedExport() async throws {
        let store = store(); defer { close(store) }
        store.postPhotoStory(chatID: me, url: try photo())
        let sent = try await request(), path = sent.object("content").object("photo").string("path")
        answer(sent, story(-20), in: store)
        store.handle(["@type": "updateStoryDeleted", "story_poster_chat_id": me, "story_id": -20])
        XCTAssertFalse(path.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
    }
    func testDeletedFinalStoryStillCleansPendingExportWithoutRevivingStory() async throws {
        let store = store(); defer { close(store) }
        store.postPhotoStory(chatID: me, url: try photo())
        let sent = try await request(), path = sent.object("content").object("photo").string("path")
        answer(sent, story(-20), in: store)
        store.handle(["@type": "updateStoryDeleted", "story_poster_chat_id": me, "story_id": 60])
        succeed(store)
        XCTAssertFalse(path.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertNil(store.storyItems[StoryFullID(posterChatID: me, storyID: -20)])
        XCTAssertNil(store.storyItems[StoryFullID(posterChatID: me, storyID: 60)])
        XCTAssertTrue(store.failedStoryDrafts.isEmpty)
    }
    func testLogoutRemovesAcceptedExport() async throws {
        let store = store()
        store.postPhotoStory(chatID: me, url: try photo())
        let sent = try await request(), path = sent.object("content").object("photo").string("path")
        answer(sent, story(-20), in: store)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        close(store)
        XCTAssertFalse(path.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }
    func testVideoUploadFailureKeepsOriginalTrimAndMuteForReediting() async throws {
        let store = store(); defer { close(store) }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "story-video", withExtension: "mp4"))
        var media = TelegramMediaDraft(url: url, isVideo: true)
        media.video = .init(start: 1, duration: 1); media.muted = true; media.caption = "视频恢复"
        store.postVideoStory(chatID: me, url: url, selection: .init(start: 1, duration: 1), muted: true,
            caption: media.caption, sourceDraft: media)
        let sent = try await request()
        answer(sent, story(-20), in: store); fail(store)
        let item = try XCTUnwrap(store.failedStoryDrafts.first)
        XCTAssertEqual(item.draft.media.video, media.video); XCTAssertEqual(item.draft.media.muted, true)
        XCTAssertEqual(item.draft.media.caption, "视频恢复"); XCTAssertTrue(item.draft.media.isVideo)
        XCTAssertNotEqual(item.draft.media.url, url)
        XCTAssertEqual(try Data(contentsOf: item.draft.media.url), try Data(contentsOf: url))
    }

}
