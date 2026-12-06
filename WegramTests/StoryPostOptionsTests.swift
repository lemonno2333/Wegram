import XCTest
import UIKit
@testable import Wegram

@MainActor
final class StoryPostOptionsTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private let me: Int64 = 5_000_000_001

    private func makeStore(premium: Bool = false) -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: "StoryPostOptionsTests.\(UUID().uuidString)")!)
        store.myUserID = me
        setPremium(premium, in: store)
        store.stage = .ready
        return store
    }
    private func setPremium(_ premium: Bool, in store: TelegramStore) {
        store.handle(["@type": "user", "id": me, "first_name": "Options", "is_premium": premium])
    }
    private func imageURL() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }
        try XCTUnwrap(image.pngData()).write(to: url); return url
    }
    private func waitRequest() async throws -> [String: Any] {
        for _ in 0..<500 {
            if let request = requests.last(where: { $0.string("@type") == "postStory" }) { return request }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "StoryPostOptionsTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "postStory not sent"])
    }
    private func reject(_ request: [String: Any], in store: TelegramStore) {
        store.handle(["@type": "error", "message": "SYNTHETIC_FAILURE", "@extra": request["@extra"]!])
    }
    private func assertOptions(_ options: StoryPostOptions, in request: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(request.int("active_period"), options.activePeriod, file: file, line: line)
        XCTAssertEqual(request["protect_content"] as? Bool, options.protectContent, file: file, line: line)
        XCTAssertEqual(request["is_posted_to_chat_page"] as? Bool, options.keepOnProfile, file: file, line: line)
    }
    func testDefaultPhotoOptionsPreserveExistingBehavior() async throws {
        let store = makeStore(), url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        store.postPhotoStory(chatID: me, url: url)
        let request = try await waitRequest()
        assertOptions(.init(), in: request)
        XCTAssertEqual(request.int64("chat_id"), me)
        reject(request, in: store)
    }
    func testPremiumCanPostAllFourPeriods() async throws {
        let store = makeStore(premium: true), url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        for period in StoryPostOptions.activePeriods {
            requests = []
            let options = StoryPostOptions(activePeriod: period, protectContent: true, keepOnProfile: true)
            store.postPhotoStory(chatID: me, url: url, options: options)
            let request = try await waitRequest()
            assertOptions(options, in: request)
            reject(request, in: store)
            XCTAssertFalse(store.storyPhotoPosting)
        }
    }
    func testNonPremiumCannotPreparePremiumPeriodsForEitherMediaType() throws {
        let store = makeStore(), url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        var errors: [String] = []
        for period in [21_600, 43_200, 172_800] {
            let options = StoryPostOptions(activePeriod: period)
            store.postPhotoStory(chatID: me, url: url, options: options) { if let error = $0 { errors.append(error) } }
            store.postVideoStory(chatID: me, url: url, selection: .init(start: 0, duration: 1), options: options) {
                if let error = $0 { errors.append(error) }
            }
        }
        XCTAssertEqual(errors.count, 6)
        XCTAssertTrue(errors.allSatisfy { $0.contains("24 小时") })
        XCTAssertFalse(store.storyPhotoPosting); XCTAssertTrue(requests.isEmpty)
    }
    func testInvalidPeriodsAreRejectedEvenForPremium() throws {
        let store = makeStore(premium: true), url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        var errors = 0
        for period in [0, -1, 1, 86_399, 86_401, Int.max] {
            store.postPhotoStory(chatID: me, url: url, options: .init(activePeriod: period)) { if $0 != nil { errors += 1 } }
        }
        XCTAssertEqual(errors, 6); XCTAssertFalse(store.storyPhotoPosting); XCTAssertTrue(requests.isEmpty)
    }
    func testProtectionAndProfileRetentionDoNotRequirePremium() async throws {
        let store = makeStore(), url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        // Each flag is independent of the other, and of the Premium-only periods.
        for flags in [(true, false), (false, true), (true, true)] {
            requests = []
            let options = StoryPostOptions(protectContent: flags.0, keepOnProfile: flags.1)
            store.postPhotoStory(chatID: me, url: url, options: options)
            let request = try await waitRequest(); assertOptions(options, in: request); reject(request, in: store)
        }
    }
    func testFailureRetryKeepsSettingsAndCleansBothPreparedCopies() async throws {
        let store = makeStore(premium: true), url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        let options = StoryPostOptions(activePeriod: 43_200, protectContent: true, keepOnProfile: true)
        var failure: String?
        var paths: [String] = []
        for _ in 0..<2 {
            requests = []; failure = nil
            store.postPhotoStory(chatID: me, url: url, caption: "保留说明", options: options) { failure = $0 }
            let request = try await waitRequest(); assertOptions(options, in: request)
            XCTAssertEqual(request.object("caption").string("text"), "保留说明")
            let path = request.object("content").object("photo").string("path"); paths.append(path)
            XCTAssertTrue(FileManager.default.fileExists(atPath: path))
            reject(request, in: store)
            XCTAssertEqual(failure, "SYNTHETIC_FAILURE"); XCTAssertFalse(store.storyPhotoPosting)
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
        XCTAssertNotEqual(paths[0], paths[1])
    }
    func testLosingPremiumDuringPreparationRejectsAndCleansOutputThenAllows24Hours() async throws {
        let store = makeStore(premium: true), url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Outgoing")
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        let done = expectation(description: "permission rechecked")
        store.postPhotoStory(chatID: me, url: url, options: .init(activePeriod: 21_600)) { error in
            XCTAssertTrue(error?.contains("24 小时") == true); done.fulfill()
        }
        XCTAssertTrue(store.storyPhotoPosting)
        // MainActor cannot begin the asynchronous preparation until this test yields.
        setPremium(false, in: store)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertFalse(store.storyPhotoPosting); XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []), before)
        store.postPhotoStory(chatID: me, url: url)
        let request = try await waitRequest(); assertOptions(.init(), in: request); reject(request, in: store)
    }
    func testSubmissionCapturesOptionsByValue() async throws {
        let store = makeStore(premium: true), url = try imageURL(); defer { try? FileManager.default.removeItem(at: url) }
        var options = StoryPostOptions(activePeriod: 172_800, protectContent: true, keepOnProfile: true)
        store.postPhotoStory(chatID: me, url: url, options: options)
        options = .init()
        let request = try await waitRequest()
        assertOptions(.init(activePeriod: 172_800, protectContent: true, keepOnProfile: true), in: request)
        XCTAssertNotEqual(request.int("active_period"), options.activePeriod)
        reject(request, in: store)
    }
}
