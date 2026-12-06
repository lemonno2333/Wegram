import XCTest
import UIKit
import UserNotifications
@testable import Wegram

@MainActor
final class NotificationTapTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for name in suites { UserDefaults.standard.removePersistentDomain(forName: name) }
        suites = []
    }

    /// Two accounts; the second has registered for pushes with receiver id 77.
    private func manager(accounts: Int = 2) -> (AccountManager, [String]) {
        let name = "NotificationTapTests.\(UUID().uuidString)"
        suites.append(name)
        let defaults = UserDefaults(suiteName: name)!
        let ids = (0..<accounts).map { _ in UUID().uuidString }
        let records = ids.map { AccountRecord(id: $0, authorized: true) }
        defaults.set(try! JSONEncoder().encode(records), forKey: "wegram-accounts-v1")
        defaults.set(ids[0], forKey: "wegram-selected-account")
        for id in ids { suites.append("com.leo.wegram.account.\(id)") }
        let manager = AccountManager(defaults: defaults) { id, preferences in
            TelegramStore(accountID: id, requestSender: { _ in }, sessionDefaults: preferences)
        }
        if accounts > 1 {
            UserDefaults(suiteName: "com.leo.wegram.account.\(ids[1])")!.set("77", forKey: "wegram-push-receiver-id")
        }
        return (manager, ids)
    }

    func testRawTelegramPushOpensTheSenderChatOnTheReceivingAccount() throws {
        let (manager, ids) = manager()
        let push: [AnyHashable: Any] = ["aps": ["alert": ["title": "Alice", "body": "你好"]], "from_id": "1001", "msg_id": "9"]
        let target = try XCTUnwrap(manager.notificationTarget(push, receiverID: { _ in 77 }))
        XCTAssertEqual(target.0, ids[1])
        XCTAssertEqual(target.1, 1001)
        XCTAssertNil(manager.notificationTarget(["chat_id": "4321"], receiverID: { _ in nil }), "Do not guess the account for an unidentified raw push")
    }

    func testWegramPostedNotificationKeepsItsAccountAndChat() throws {
        let (manager, ids) = manager()
        let info: [AnyHashable: Any] = ["wegram_account_id": ids[1], "wegram_chat_id": NSNumber(value: Int64(-100_123))]
        let target = try XCTUnwrap(manager.notificationTarget(info, receiverID: { _ in XCTFail("not needed"); return nil }))
        XCTAssertEqual(target.0, ids[1])
        XCTAssertEqual(target.1, -100_123)
        XCTAssertNil(manager.notificationTarget(["aps": ["alert": "登录代码"]], receiverID: { _ in 77 }))
        XCTAssertNil(manager.notificationTarget(["encryption_id": "5"], receiverID: { _ in 77 }))
    }

    func testTapBeforeTheSessionIsReadyOpensTheChatOnceReady() {
        let store = TelegramStore(requestSender: { _ in }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        XCTAssertNotEqual(store.stage, .ready)
        store.openChatFromNotification(1001)
        XCTAssertNil(store.requestedChatID, "TDLib drops requests sent before it is ready")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateReady"]])
        XCTAssertEqual(store.requestedChatID, 1001)
    }
    func testPassiveAlbumUpdatesNeverRequestAnotherForegroundBanner() {
        let content = UNMutableNotificationContent()
        content.userInfo = ["wegram_account_id": "other"]
        var request = UNNotificationRequest(identifier: "other:3:album-77", content: content, trigger: nil)
        XCTAssertEqual(WegramAppDelegate.foregroundPresentationOptions(for: request, selectedAccountID: "current"),
                       [.banner, .list, .sound])
        XCTAssertEqual(WegramAppDelegate.foregroundPresentationOptions(for: request, selectedAccountID: "other"), [])
        content.interruptionLevel = .passive
        request = UNNotificationRequest(identifier: request.identifier, content: content, trigger: nil)
        XCTAssertEqual(WegramAppDelegate.foregroundPresentationOptions(for: request, selectedAccountID: "current"), [.list])
        content.userInfo = [:]
        request = UNNotificationRequest(identifier: request.identifier, content: content, trigger: nil)
        XCTAssertEqual(WegramAppDelegate.foregroundPresentationOptions(for: request, selectedAccountID: "current"), [])
    }

    func testRawPushServerIdentityOverridesOldExtensionHints() throws {
        let (manager, ids) = manager()
        let second = try XCTUnwrap(manager.stores[ids[1]])
        second.handle(["@type": "user", "@extra": "me", "id": Int64(222), "first_name": "第二账号"])
        let target = try XCTUnwrap(manager.notificationTarget(
            ["from_id": "1001", "user_id": "222", "wegram_account_id": ids[0], "wegram_chat_id": 999],
            receiverID: { _ in XCTFail("Server user id is sufficient"); return nil }))
        XCTAssertEqual(target.0, ids[1]); XCTAssertEqual(target.1, 1001)
        XCTAssertNil(manager.notificationTarget(["from_id": "1001", "user_id": "333"], receiverID: { _ in 77 }))
        XCTAssertNil(manager.notificationTarget(["from_id": "1001"], receiverID: { _ in 888 }))
    }

    func testForegroundEntryClearsAllAccountsAndKeepsTheSelection() throws {
        let (manager, ids) = manager()
        var clears = 0
        for id in ids {
            let store = try XCTUnwrap(manager.stores[id])
            store.systemNotificationPoster = { _ in XCTFail("Opening the app must not post an alert") }
        }
        manager.applicationDidBecomeActive { clears += 1 }
        manager.applicationDidBecomeActive { clears += 1 }
        XCTAssertEqual(clears, 2, "Both cold entry and a later foreground entry must clear Notification Center")
        XCTAssertEqual(manager.selectedID, ids[0])
    }

    func testBuiltAppRegistersWeChatAlternateIconForPhoneAndPad() throws {
        // NSBundle resolves device-qualified keys, so inspect the unfiltered built plist.
        let url = Bundle.main.bundleURL.appendingPathComponent("Info.plist")
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let icons = try XCTUnwrap(info[key] as? [String: Any], key)
            let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
            let wechat = try XCTUnwrap(alternates["WeChatAppIcon"] as? [String: Any])
            XCTAssertEqual(wechat["CFBundleIconName"] as? String, "WeChatAppIcon")
        }
        XCTAssertTrue(UIApplication.shared.supportsAlternateIcons)
    }

}
