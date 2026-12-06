import XCTest
import UIKit
import Intents
import UserNotifications
@testable import Wegram

final class NotificationAvatarTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("NotificationAvatars-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func writeSourceImage(side: CGFloat = 640) throws -> URL {
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            UIColor.systemTeal.setFill(); context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("avatar-\(UUID().uuidString).jpg")
        try XCTUnwrap(image.jpegData(compressionQuality: 0.9)).write(to: url)
        return url
    }

    func testPushPayloadMapsToTDLibChatIDs() {
        XCTAssertEqual(NotificationAvatarStore.chatID(fromPushPayload: ["from_id": "1001", "msg_id": "5"]), 1001)
        XCTAssertEqual(NotificationAvatarStore.chatID(fromPushPayload: ["chat_id": "4321"]), -4321)
        XCTAssertEqual(NotificationAvatarStore.chatID(fromPushPayload: ["channel_id": "1234567"]), -1_000_001_234_567)
        // Nested custom dictionaries and numeric values are accepted.
        XCTAssertEqual(NotificationAvatarStore.chatID(fromPushPayload: ["custom": ["from_id": NSNumber(value: 77)]]), 77)
        XCTAssertEqual(NotificationAvatarStore.chatID(fromPushPayload: ["data": ["custom": ["channel_id": "9"]]]),
                       -1_000_000_000_009)
        // Group messages carry the group, not the sender, as the conversation.
        XCTAssertEqual(NotificationAvatarStore.chatID(fromPushPayload: ["chat_id": "8", "chat_from_id": "1001"]), -8)
        XCTAssertNil(NotificationAvatarStore.chatID(fromPushPayload: ["encryption_id": "3", "from_id": "1001"]))
        XCTAssertNil(NotificationAvatarStore.chatID(fromPushPayload: ["aps": ["alert": "hi"]]))
    }

    func testExportDownsamplesSkipsFreshCopiesAndCleansUp() throws {
        let source = try writeSourceImage()
        defer { try? FileManager.default.removeItem(at: source) }
        XCTAssertTrue(NotificationAvatarStore.export(sourcePath: source.path, chatID: -100_123, accountID: "legacy", root: root))
        let exported = try XCTUnwrap(NotificationAvatarStore.fileURL(chatID: -100_123, accountID: "legacy", root: root))
        let image = try XCTUnwrap(UIImage(contentsOfFile: exported.path))
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height) * image.scale,
                                 CGFloat(NotificationAvatarStore.pixelSize))

        let firstDate = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: exported.path)[.modificationDate] as? Date)
        XCTAssertTrue(NotificationAvatarStore.export(sourcePath: source.path, chatID: -100_123, accountID: "legacy", root: root))
        let secondDate = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: exported.path)[.modificationDate] as? Date)
        XCTAssertEqual(firstDate, secondDate, "An up-to-date copy must not be rewritten")

        let match = try XCTUnwrap(NotificationAvatarStore.lookup(chatID: -100_123, root: root))
        XCTAssertEqual(match.accountID, "legacy")
        XCTAssertNil(NotificationAvatarStore.lookup(chatID: 42, root: root))

        NotificationAvatarStore.remove(chatID: -100_123, accountID: "legacy", root: root)
        XCTAssertNil(NotificationAvatarStore.lookup(chatID: -100_123, root: root))
        XCTAssertTrue(NotificationAvatarStore.export(sourcePath: source.path, chatID: 7, accountID: "legacy", root: root))
        NotificationAvatarStore.removeAll(accountID: "legacy", root: root)
        XCTAssertNil(NotificationAvatarStore.lookup(chatID: 7, root: root))
    }

    func testMissingSourceOrUnsafeAccountDoesNotExport() {
        XCTAssertFalse(NotificationAvatarStore.export(sourcePath: "/nonexistent/a.jpg", chatID: 1, accountID: "legacy", root: root))
        // Account ids become directory names; path characters are dropped.
        XCTAssertNil(NotificationAvatarStore.directory(accountID: "../..", root: root))
        XCTAssertNil(NotificationAvatarStore.directory(accountID: "/", root: root))
        XCTAssertEqual(NotificationAvatarStore.directory(accountID: "a/../b", root: root)?.lastPathComponent, "ab")
    }

    func testServiceExtensionDecoratesKnownChatsOnly() throws {
        let source = try writeSourceImage()
        defer { try? FileManager.default.removeItem(at: source) }
        XCTAssertTrue(NotificationAvatarStore.export(sourcePath: source.path, chatID: 1001, accountID: "ACCOUNT-1", root: root))

        NotificationAvatarStore.recordIdentity(userID: 99, accountID: "ACCOUNT-1", root: root)
        let push = UNMutableNotificationContent()
        push.title = "Alice"; push.body = "明天见"
        push.userInfo = ["aps": ["alert": ["title": "Alice", "body": "明天见"], "mutable-content": 1],
                         "from_id": "1001", "msg_id": "42", "user_id": "99"]
        let decorated = NotificationAvatarStore.decoratePush(push, root: root)
        XCTAssertEqual(decorated.title, "Alice")
        XCTAssertEqual(decorated.body, "明天见")
        XCTAssertEqual(decorated.userInfo["wegram_account_id"] as? String, "ACCOUNT-1")
        XCTAssertEqual((decorated.userInfo["wegram_chat_id"] as? NSNumber)?.int64Value, 1001)
        XCTAssertEqual(decorated.threadIdentifier, "ACCOUNT-1:1001")
        XCTAssertEqual(decorated.userInfo["msg_id"] as? String, "42", "Server fields stay for TDLib")

        let unknown = UNMutableNotificationContent()
        unknown.title = "Bob"; unknown.userInfo = ["from_id": "2002"]
        XCTAssertTrue(NotificationAvatarStore.decoratePush(unknown, root: root) === unknown)
        let secret = UNMutableNotificationContent()
        secret.title = "Alice"; secret.userInfo = ["encryption_id": "5", "from_id": "1001"]
        XCTAssertTrue(NotificationAvatarStore.decoratePush(secret, root: root) === secret)
    }

    func testDecorationKeepsTextAndGeneratesInitialsWithoutAvatar() {
        let content = UNMutableNotificationContent()
        content.title = "Wegram 测试群"
        content.body = "Alice: 晚上好"
        content.userInfo = ["wegram_chat_id": -100_123]
        let plain = NotificationAvatarStore.decorate(content, chatID: -100_123, avatarData: nil)
        XCTAssertFalse(plain === content, "A missing photo must use the existing initials-avatar fallback")
        XCTAssertEqual(plain.title, content.title)
        XCTAssertEqual(plain.body, content.body)
        XCTAssertEqual(plain.userInfo["wegram_chat_id"] as? Int, -100_123)

        let avatar = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
            UIColor.systemGreen.setFill(); context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }.jpegData(compressionQuality: 0.9)
        let decorated = NotificationAvatarStore.decorate(content, chatID: -100_123, avatarData: avatar)
        XCTAssertFalse(decorated === content, "A valid image must produce communication content, not silently fall back")
        XCTAssertEqual(decorated.title, "Wegram 测试群")
        XCTAssertEqual(decorated.body, "Alice: 晚上好")
        XCTAssertEqual(decorated.userInfo["wegram_chat_id"] as? Int, -100_123)
    }
    func testDirectMessageIntentUsesSenderAvatarWithoutInventingAGroup() throws {
        let content = UNMutableNotificationContent()
        content.title = "Alice"
        content.body = "明天见"
        content.userInfo = ["wegram_account_id": "A"]
        let source = try writeSourceImage(side: 32)
        defer { try? FileManager.default.removeItem(at: source) }
        let intent = NotificationAvatarStore.messageIntent(for: content, chatID: 1001,
                                                           avatarData: try Data(contentsOf: source))
        XCTAssertNotNil(intent.sender?.image)
        XCTAssertNotNil(intent.image(forParameterNamed: \.sender))
        XCTAssertNil(intent.speakableGroupName, "A direct message must not select the group-avatar presentation")
        XCTAssertTrue(intent.recipients?.isEmpty ?? true, "Incoming donations infer the current user; do not add a fake recipient")
        XCTAssertEqual(intent.conversationIdentifier, "A:1001")
    }

    func testGroupMessageIntentProvidesTheGroupAvatar() throws {
        let content = UNMutableNotificationContent()
        content.title = "Wegram 测试群"
        content.body = "Alice: 晚上好"
        content.userInfo = ["wegram_account_id": "B"]
        let source = try writeSourceImage(side: 32)
        defer { try? FileManager.default.removeItem(at: source) }
        let intent = NotificationAvatarStore.messageIntent(for: content, chatID: -100_123,
                                                           avatarData: try Data(contentsOf: source))
        XCTAssertEqual(intent.speakableGroupName?.spokenPhrase, content.title)
        XCTAssertNotNil(intent.image(forParameterNamed: \.speakableGroupName), "iOS reads a named group's avatar from this parameter, not sender")
        XCTAssertTrue(intent.recipients?.isEmpty ?? true)
        XCTAssertEqual(intent.conversationIdentifier, "B:-100123")
    }

    func testSameChatInTwoAccountsUsesServerRecipientNotDirectoryOrder() throws {
        let source = try writeSourceImage()
        defer { try? FileManager.default.removeItem(at: source) }
        for (account, userID) in [("A", Int64(11)), ("B", Int64(22))] {
            XCTAssertTrue(NotificationAvatarStore.export(sourcePath: source.path, chatID: 1001, accountID: account, root: root))
            NotificationAvatarStore.recordIdentity(userID: userID, accountID: account, root: root)
        }
        let content = UNMutableNotificationContent()
        content.userInfo = ["from_id": "1001", "user_id": "22"]
        XCTAssertEqual(NotificationAvatarStore.decoratePush(content, root: root).userInfo["wegram_account_id"] as? String, "B")
        content.userInfo = ["from_id": "1001"]
        XCTAssertTrue(NotificationAvatarStore.decoratePush(content, root: root) === content)
        content.userInfo = ["from_id": "1001", "user_id": "33"]
        XCTAssertTrue(NotificationAvatarStore.decoratePush(content, root: root) === content)
    }

    func testPendingOrFailedAvatarDownloadPreservesCacheUntilPhotoIsRemoved() throws {
        let source = try writeSourceImage()
        defer { try? FileManager.default.removeItem(at: source) }
        XCTAssertTrue(NotificationAvatarStore.sync(sourcePath: source.path, hasPhoto: true, isSecret: false,
                                                   chatID: 44, accountID: "A", root: root))
        let cached = try XCTUnwrap(NotificationAvatarStore.avatarData(sourcePath: nil, chatID: 44, accountID: "A", root: root))
        for path: String? in [nil, "", "/missing/avatar.jpg"] {
            XCTAssertFalse(NotificationAvatarStore.sync(sourcePath: path, hasPhoto: true, isSecret: false,
                                                        chatID: 44, accountID: "A", root: root))
            XCTAssertEqual(NotificationAvatarStore.avatarData(sourcePath: path, chatID: 44, accountID: "A", root: root), cached)
        }
        XCTAssertNil(NotificationAvatarStore.avatarData(sourcePath: nil, chatID: 44, accountID: "B", root: root),
                     "Fallback must never borrow another account's avatar")
        XCTAssertTrue(NotificationAvatarStore.sync(sourcePath: nil, hasPhoto: false, isSecret: false,
                                                   chatID: 44, accountID: "A", root: root))
        XCTAssertNil(NotificationAvatarStore.lookup(chatID: 44, root: root))
    }

    func testNotificationPhotoIsUsedWhenChatPathIsEmptyOrStale() throws {
        let source = try writeSourceImage(side: 32)
        defer { try? FileManager.default.removeItem(at: source) }
        let expected = try Data(contentsOf: source)
        for path: String? in [nil, "", "/missing/avatar.jpg"] {
            XCTAssertEqual(NotificationAvatarStore.avatarData(sourcePath: path, fallbackPath: source.path,
                                                              chatID: 44, accountID: "A", root: root), expected)
        }
        // A valid chat photo still wins over the notification's earlier snapshot.
        let newer = try writeSourceImage(side: 64)
        defer { try? FileManager.default.removeItem(at: newer) }
        XCTAssertEqual(NotificationAvatarStore.avatarData(sourcePath: newer.path, fallbackPath: source.path,
                                                          chatID: 44, accountID: "A", root: root),
                       try Data(contentsOf: newer))
    }

    func testSecretChatRemovesEvenAnExistingAvatar() throws {
        let source = try writeSourceImage()
        defer { try? FileManager.default.removeItem(at: source) }
        XCTAssertTrue(NotificationAvatarStore.export(sourcePath: source.path, chatID: 44, accountID: "A", root: root))
        XCTAssertTrue(NotificationAvatarStore.sync(sourcePath: source.path, hasPhoto: true, isSecret: true,
                                                   chatID: 44, accountID: "A", root: root))
        XCTAssertNil(NotificationAvatarStore.lookup(chatID: 44, root: root))
    }

    func testAvatarExportAndIdentityAreReadableAfterFirstUnlock() throws {
        let source = try writeSourceImage()
        defer { try? FileManager.default.removeItem(at: source) }
        XCTAssertTrue(NotificationAvatarStore.export(sourcePath: source.path, chatID: 44, accountID: "A", root: root))
        NotificationAvatarStore.recordIdentity(userID: 99, accountID: "A", root: root)
        let directory = try XCTUnwrap(NotificationAvatarStore.directory(accountID: "A", root: root))
        for file in ["44.jpg", "user-id"] {
            let attributes = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(file).path)
            #if targetEnvironment(simulator)
            if attributes[.protectionKey] == nil {
                throw XCTSkip("File protection attributes require a physical iOS device")
            }
            #endif
            let protection = (attributes[.protectionKey] as? FileProtectionType)?.rawValue
                ?? attributes[.protectionKey] as? String
            XCTAssertEqual(protection, FileProtectionType.completeUntilFirstUserAuthentication.rawValue)
        }
        let avatar = directory.appendingPathComponent("44.jpg")
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: avatar.path)
        XCTAssertTrue(NotificationAvatarStore.export(sourcePath: source.path, chatID: 44, accountID: "A", root: root))
        let updated = try FileManager.default.attributesOfItem(atPath: avatar.path)[.protectionKey]
        XCTAssertEqual((updated as? FileProtectionType)?.rawValue ?? updated as? String,
                       FileProtectionType.completeUntilFirstUserAuthentication.rawValue,
                       "Fresh legacy copies also need lock-screen access")
    }

}
