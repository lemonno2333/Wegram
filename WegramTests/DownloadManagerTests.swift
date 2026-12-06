import XCTest
import UIKit
@testable import Wegram

@MainActor
final class DownloadManagerTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
            sessionDefaults: UserDefaults(suiteName: "DownloadManagerTests.\(UUID().uuidString)")!)
        store.stage = .ready
        return store
    }
    private func last(_ type: String) throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@type") == type })
    }
    private func count(_ type: String) -> Int { requests.filter { $0.string("@type") == type }.count }
    private func answer(_ request: [String: Any], _ raw: [String: Any], in store: TelegramStore) {
        var raw = raw; raw["@extra"] = request["@extra"]; store.handle(raw)
    }
    private func file(_ id: Int64, received: Int64 = 25, active: Bool = true) -> [String: Any] {
        ["@type": "file", "id": id, "size": 100,
         "local": ["path": "", "downloaded_size": received, "is_downloading_active": active, "is_downloading_completed": false]]
    }
    private func entry(_ id: Int64, paused: Bool = false, completed: Bool = false) -> [String: Any] {
        ["@type": "fileDownload", "file_id": id, "add_date": 100, "complete_date": completed ? 200 : 0,
         "is_paused": paused,
         "message": ["@type": "message", "id": id << 20, "chat_id": 44, "date": 100,
            "sender_id": ["@type": "messageSenderUser", "user_id": 8],
            "content": ["@type": "messageDocument", "document": ["file_name": "报告\(id).pdf",
                        "mime_type": "application/pdf", "document": file(id, active: !paused && !completed)]]]]
    }
    private func found(_ entries: [[String: Any]], next: String = "", active: Int = 2, completed: Int = 1) -> [String: Any] {
        ["@type": "foundFileDownloads", "files": entries, "next_offset": next,
         "total_counts": ["active_count": active, "paused_count": 1, "completed_count": completed]]
    }
    private func load(_ store: TelegramStore, _ entries: [[String: Any]]) throws {
        store.loadFileDownloads()
        answer(try last("searchFileDownloads"), found(entries), in: store)
    }
    private func message(_ id: Int64 = 7) -> MessageItem {
        MessageItem(id: 1024, chatID: 44, senderID: 8, text: "", date: Date(), outgoing: false,
                    kind: .document, fileID: id, fileName: "报告.pdf", fileSize: 100)
    }

    func testOfficialFileArtworkCoversAllTypesAndTransferStates() throws {
        let extensions = ["DOCX", "XLSX", "PPTX", "PDF", "ZIP", "TXT", "EPUB", "PAGES", "NUMBERS",
                          "KEYNOTE", "OFD", "unknown", "HTML", "MD", "JPG", "MP4", "MP3", "OPUS"]
        for ext in extensions {
            for (downloading, downloaded, suffix) in [(false, false, "Pending"), (true, false, "Downloading"),
                                                       (false, true, "Complete"), (true, true, "Complete")] {
                let asset = FileDocumentGlyph.assetName(extensionName: ext, downloading: downloading, downloaded: downloaded)
                XCTAssertTrue(asset.hasSuffix(suffix), "\(ext) must reflect transfer state")
                let image = try XCTUnwrap(UIImage(named: asset), "Missing official artwork: \(asset)")
                XCTAssertGreaterThan(image.size.width, 0)
                XCTAssertGreaterThan(image.size.height, 0)
            }
        }
        XCTAssertEqual(FileDocumentGlyph.assetName(extensionName: "pdf", downloading: false, downloaded: true),
                       "WeChatFilePdfComplete")
        XCTAssertEqual(FileDocumentGlyph.assetName(extensionName: "CSV", downloading: false, downloaded: false),
                       "WeChatFileUnknownPending", "CSV must not impersonate an Excel workbook")
    }

    func testPaginationDeduplicatesAndOldSearchCannotReplaceQueryOrCounts() throws {
        let store = makeStore()
        store.loadFileDownloads()
        let first = try last("searchFileDownloads")
        XCTAssertFalse(first.bool("only_active")); XCTAssertFalse(first.bool("only_completed"))
        answer(first, found([entry(1)], next: "page2"), in: store)
        store.loadFileDownloads(more: true)
        XCTAssertEqual(try last("searchFileDownloads").string("offset"), "page2")
        answer(try last("searchFileDownloads"), found([entry(1), entry(2)], next: ""), in: store)
        XCTAssertEqual(store.fileDownloads.map(\.id), [1, 2]); XCTAssertFalse(store.fileDownloadsHasMore)
        store.loadFileDownloads(query: "旧")
        let old = try last("searchFileDownloads")
        store.loadFileDownloads(query: "新", filter: .completed)
        let current = try last("searchFileDownloads")
        XCTAssertTrue(current.bool("only_completed"))
        answer(old, ["@type": "error", "message": "过期错误"], in: store)
        XCTAssertTrue(store.fileDownloadsLoading); XCTAssertNil(store.fileDownloadsError)
        answer(current, found([entry(3, completed: true)], active: 0, completed: 1), in: store)
        XCTAssertEqual(store.fileDownloads.map(\.id), [3])
        XCTAssertEqual(store.fileDownloadCounts.active, 2, "Filtered search must not replace global bulk counts")
    }

    func testRemovalDuringPendingSearchCannotResurrectRecord() throws {
        let store = makeStore()
        store.loadFileDownloads()
        let pending = try last("searchFileDownloads")
        store.handle(["@type": "updateFileRemovedFromDownloads", "file_id": 1,
                      "counts": ["active_count": 0, "paused_count": 0, "completed_count": 0]])
        answer(pending, found([entry(1)]), in: store)
        XCTAssertTrue(store.fileDownloads.isEmpty)
        XCTAssertTrue(store.fileDownloadsLoading)
        XCTAssertEqual(count("searchFileDownloads"), 2)
        answer(try last("searchFileDownloads"), found([], active: 0, completed: 0), in: store)
        XCTAssertTrue(store.fileDownloads.isEmpty); XCTAssertFalse(store.fileDownloadsLoading)
    }

    func testPauseUpdateWinsOverPendingSnapshotAndProgressDoesNotRewind() throws {
        let store = makeStore(); try load(store, [entry(1)])
        store.loadFileDownloads(); let pending = try last("searchFileDownloads")
        store.handle(["@type": "updateFileDownload", "file_id": 1, "complete_date": 0, "is_paused": true,
                      "counts": ["active_count": 1, "paused_count": 1, "completed_count": 0]])
        answer(pending, found([entry(1)]), in: store)
        answer(try last("searchFileDownloads"), found([entry(1, paused: true)]), in: store)
        XCTAssertTrue(try XCTUnwrap(store.fileDownloads.first).isPaused)
        store.loadFileDownloads(); let progressSearch = try last("searchFileDownloads")
        store.handle(["@type": "updateFile", "file": file(1, received: 80, active: false)])
        answer(progressSearch, found([entry(1, paused: true)]), in: store)
        XCTAssertEqual(store.fileProgress[1]?.downloaded, 80)
    }

    func testMessageDownloadMigratesDirectTaskDeduplicatesAndReportsFailure() throws {
        let store = makeStore(), item = message()
        store.downloadFile(7)
        store.downloadMessageFile(item, priority: 100)
        let request = try last("addFileToDownloads")
        XCTAssertEqual(request.int64("file_id"), 7); XCTAssertEqual(request.int64("message_id"), 1024)
        XCTAssertEqual(request.int64("chat_id"), 44); XCTAssertEqual(request.int("priority"), 32)
        XCTAssertEqual(try last("cancelDownloadFile").int64("file_id"), 7)
        store.downloadMessageFile(item); XCTAssertEqual(count("addFileToDownloads"), 1)
        answer(request, ["@type": "error", "message": "下载不可用"], in: store)
        XCTAssertFalse(store.fileDownloadOperations.contains(7)); XCTAssertEqual(store.fileDownloadsError, "下载不可用")
        store.downloadMessageFile(item)
        answer(try last("addFileToDownloads"), file(7, received: 60), in: store)
        XCTAssertEqual(store.fileProgress[7]?.downloaded, 60)
        store.cancelDownload(7)
        XCTAssertEqual(try last("toggleDownloadIsPaused").int64("file_id"), 7)
    }

    func testPauseFailureRetainsStateAndBackgroundPreloadHonorsSuccessfulPause() throws {
        let store = makeStore(); try load(store, [entry(1)])
        store.cancelDownload(1)
        let failed = try last("toggleDownloadIsPaused")
        XCTAssertTrue(failed.bool("is_paused"))
        answer(failed, ["@type": "error", "message": "稍后重试"], in: store)
        XCTAssertFalse(try XCTUnwrap(store.fileDownloads.first).isPaused)
        store.cancelDownload(1)
        answer(try last("toggleDownloadIsPaused"), ["@type": "ok"], in: store)
        let directCount = count("downloadFile")
        store.downloadFile(1, priority: 4)
        XCTAssertEqual(count("downloadFile"), directCount)
        XCTAssertFalse(store.fileProgress[1]?.isActive ?? true)
        store.downloadMessageFile(message(1))
        XCTAssertFalse(try last("toggleDownloadIsPaused").bool("is_paused"))
        XCTAssertEqual(count("addFileToDownloads"), 0)
    }

    func testClearCompletedAndRemoveRetainCacheAndPreserveActiveTasks() throws {
        let store = makeStore(); try load(store, [entry(1), entry(2, paused: true), entry(3, completed: true)])
        store.clearCompletedDownloads()
        let clear = try last("removeAllFilesFromDownloads")
        XCTAssertTrue(clear.bool("only_completed")); XCTAssertFalse(clear.bool("only_active")); XCTAssertFalse(clear.bool("delete_from_cache"))
        answer(clear, ["@type": "ok"], in: store)
        XCTAssertEqual(store.fileDownloads.map(\.id), [1, 2])
        store.removeFileDownload(1)
        let remove = try last("removeFileFromDownloads")
        XCTAssertFalse(remove.bool("delete_from_cache"))
        answer(remove, ["@type": "error", "message": "未移除"], in: store)
        XCTAssertEqual(store.fileDownloads.map(\.id), [1, 2])
        store.removeFileDownload(1)
        answer(try last("removeFileFromDownloads"), ["@type": "ok"], in: store)
        XCTAssertEqual(store.fileDownloads.map(\.id), [2])
        XCTAssertEqual(count("deleteFile"), 0)
    }

    func testClearResponseDoesNotEraseTaskCompletedAfterLiveRemoval() throws {
        let store = makeStore(); try load(store, [entry(1), entry(3, completed: true)])
        store.clearCompletedDownloads(); let pending = try last("removeAllFilesFromDownloads")
        store.handle(["@type": "updateFileRemovedFromDownloads", "file_id": 3,
                      "counts": ["active_count": 1, "paused_count": 0, "completed_count": 0]])
        store.handle(["@type": "updateFileDownload", "file_id": 1, "complete_date": 500, "is_paused": false,
                      "counts": ["active_count": 0, "paused_count": 0, "completed_count": 1]])
        answer(pending, ["@type": "ok"], in: store)
        XCTAssertEqual(store.fileDownloads.map(\.id), [1])
        XCTAssertTrue(try XCTUnwrap(store.fileDownloads.first).isComplete)
        XCTAssertEqual(store.fileDownloadCounts.completed, 1)
    }

    func testGlobalPauseUsesManagerAPIAndLeavesCompletedEntriesAlone() throws {
        let store = makeStore(); try load(store, [entry(1), entry(2, completed: true)])
        store.setAllDownloadsPaused(true)
        XCTAssertTrue(try last("toggleAllDownloadsArePaused").bool("are_paused"))
        answer(try last("toggleAllDownloadsArePaused"), ["@type": "ok"], in: store)
        XCTAssertTrue(store.fileDownloads[0].isPaused); XCTAssertFalse(store.fileDownloads[1].isPaused)
        XCTAssertTrue(store.fileDownloadCounts.allPaused)
        store.setAllDownloadsPaused(false)
        answer(try last("toggleAllDownloadsArePaused"), ["@type": "error", "message": "不能继续"], in: store)
        XCTAssertTrue(store.fileDownloads[0].isPaused); XCTAssertFalse(store.fileDownloadsBulkBusy)
    }

    func testRestrictedAndEphemeralMediaUseDirectDownloadsAndRejectUnsentMedia() throws {
        let store = makeStore()
        var restricted = message(); restricted.canBeSaved = false
        store.downloadMessageFile(restricted)
        var ephemeral = message(8); ephemeral.autoDeleteIn = 5
        store.downloadMessageFile(ephemeral)
        store.handle(["@type": "chat", "id": 44, "title": "秘密聊天",
                      "type": ["@type": "chatTypeSecret", "secret_chat_id": 10, "user_id": 8]])
        store.downloadMessageFile(message(9))
        var unsent = message(10); unsent.isSending = true
        store.downloadMessageFile(unsent)
        XCTAssertEqual(count("addFileToDownloads"), 0); XCTAssertEqual(count("downloadFile"), 3)
    }

    func testUpdatesCarryProgressAndSourceMessageNavigation() throws {
        let store = makeStore()
        store.handle(["@type": "updateFileAddedToDownloads", "file_download": entry(5),
                      "counts": ["active_count": 1, "paused_count": 0, "completed_count": 0]])
        let item = try XCTUnwrap(store.fileDownloads.first)
        XCTAssertEqual(item.title, "报告5.pdf"); XCTAssertEqual(store.fileProgress[5]?.fraction, 0.25)
        store.showFileDownloadMessage(item)
        XCTAssertEqual(store.requestedChatID, 44); XCTAssertEqual(store.requestedMessageJump[44], 5 << 20)
        XCTAssertEqual(try last("getChat").int64("chat_id"), 44)
        store.handle(["@type": "updateFileDownloads", "total_size": 100, "downloaded_size": 70, "total_count": 1])
        XCTAssertEqual(store.fileDownloadReceivedBytes, 70); XCTAssertEqual(store.fileDownloadTotalFiles, 1)
        store.handle(["@type": "updateFileDownload", "file_id": 5, "complete_date": 200, "is_paused": false,
                      "counts": ["active_count": 0, "paused_count": 0, "completed_count": 1]])
        XCTAssertTrue(try XCTUnwrap(store.fileDownloads.first).isComplete)
        store.handle(["@type": "updateFileRemovedFromDownloads", "file_id": 5,
                      "counts": ["active_count": 0, "paused_count": 0, "completed_count": 0]])
        XCTAssertTrue(store.fileDownloads.isEmpty)
    }

    func testLaunchRestoresPausedTasksAcrossPagesBeforeAutomaticDownloads() throws {
        let store = makeStore(); store.stage = .loading
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateReady"]])
        let first = try last("searchFileDownloads")
        XCTAssertTrue(first.bool("only_active"))
        answer(first, found([entry(1, paused: true)], next: "restore2"), in: store)
        let second = try last("searchFileDownloads")
        XCTAssertEqual(second.string("offset"), "restore2")
        answer(second, found([entry(2, paused: true)]), in: store)
        let previousCount = count("downloadFile")
        store.downloadFile(1, priority: 4); store.downloadFile(2, priority: 4)
        XCTAssertEqual(count("downloadFile"), previousCount)
        store.cancelDownload(2)
        XCTAssertEqual(try last("toggleDownloadIsPaused").int64("file_id"), 2)
    }

    func testLogoutClearsDownloadRequestsAndIgnoresLateReplies() throws {
        let store = makeStore(); try load(store, [entry(1)])
        store.setFileDownloadPaused(1, paused: true)
        let pending = try last("toggleDownloadIsPaused")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosed"]])
        answer(pending, ["@type": "ok"], in: store)
        XCTAssertTrue(store.fileDownloads.isEmpty); XCTAssertTrue(store.fileDownloadOperations.isEmpty)
        XCTAssertTrue(store.fileProgress.isEmpty); XCTAssertEqual(store.fileDownloadCounts.active, 0)
    }
}

extension DownloadManagerTests {
    func testSecondaryRowsInActiveChatSharePrefetchUntilLastVisibleOwnerLeaves() throws {
        let store = makeStore(); store.openChat(44)
        var message = MessageItem(id: 700, chatID: 44, senderID: 8, text: "", date: Date(), outgoing: false)
        message.kind = .photo; message.thumbnailFileID = 1700
        requests.removeAll()
        store.setMessageMediaVisible(message, visible: true)
        store.setMessageMediaVisible(message, visible: true)
        XCTAssertEqual(count("downloadFile"), 1)
        store.setMessageMediaVisible(message, visible: false)
        XCTAssertEqual(count("cancelDownloadFile"), 0)
        store.setMessageMediaVisible(message, visible: false)
        XCTAssertEqual(try last("cancelDownloadFile").int64("file_id"), 1700)
    }
}

extension DownloadManagerTests {
    func testInputPanelTakesOwnershipOfAnExistingAutomaticDownload() throws {
        let store = makeStore()
        var message = MessageItem(id: 700, chatID: 44, senderID: 8, text: "", date: Date(), outgoing: false)
        message.kind = .photo; message.thumbnailFileID = 1700
        store.setMessageMediaVisible(message, visible: true)
        XCTAssertEqual(count("downloadFile"), 1)
        store.requestInputMedia(StickerItem(id: 1700, emoji: "👋"))
        store.setMessageMediaVisible(message, visible: false)
        XCTAssertEqual(count("cancelDownloadFile"), 0, "Closing a preview must not cancel an input-panel consumer")
    }
}
