import XCTest
import UserNotifications
import UIKit
@testable import Wegram

@MainActor
final class NotificationUpdatesTests: XCTestCase {
    private var requests: [[String: Any]] = []

    private func store(accountID: String = "legacy") -> TelegramStore {
        requests = []
        let defaults = UserDefaults(suiteName: "WegramNotificationTests.\(UUID().uuidString)")!
        let store = TelegramStore(accountID: accountID, requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: defaults)
        store.stage = .ready
        store.systemNotificationRemover = { _ in }
        return store
    }

    private func lastRequest(_ type: String) throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@type") == type })
    }

    private func addChat(_ store: TelegramStore, id: Int64, title: String,
                         isGroup: Bool = false, settings: [String: Any] = [:]) {
        var notificationSettings: [String: Any] = [
            "@type": "chatNotificationSettings",
            "use_default_mute_for": false,
            "mute_for": 0,
            "use_default_show_preview": false,
            "show_preview": true
        ]
        notificationSettings.merge(settings) { _, new in new }
        let type: [String: Any] = isGroup
            ? ["@type": "chatTypeSupergroup", "supergroup_id": abs(id), "is_channel": false]
            : ["@type": "chatTypePrivate", "user_id": id]

        store.handle(["@type": "chat", "id": id, "title": title, "type": type,
                      "positions": [], "notification_settings": notificationSettings])
    }

    private func message(_ id: Int64, chatID: Int64, text: String = "新消息",
                         senderID: Int64 = 7) -> [String: Any] {
        ["@type": "message", "id": id, "chat_id": chatID, "date": 1_800_000_000,
         "sender_id": ["@type": "messageSenderUser", "user_id": senderID],
         "content": ["@type": "messageText",
                     "text": ["@type": "formattedText", "text": text, "entities": []]]]
    }

    private func notification(_ id: Int, chatID: Int64, text: String = "新消息",
                              showPreview: Bool = true) -> [String: Any] {
        ["@type": "notification", "id": id, "date": 1_800_000_000, "is_silent": false,
         "type": ["@type": "notificationTypeNewMessage",
                  "message": message(Int64(id), chatID: chatID, text: text),
                  "show_preview": showPreview]]
    }

    private func groupUpdate(groupID: Int, chatID: Int64, settingsChatID: Int64? = nil,
                             totalCount: Int, added: [[String: Any]] = [],
                             removed: [Int] = [], type: String = "notificationGroupTypeMessages") -> [String: Any] {
        ["@type": "updateNotificationGroup", "notification_group_id": groupID,
         "type": ["@type": type], "chat_id": chatID,
         "notification_settings_chat_id": settingsChatID ?? chatID,
         "notification_sound_id": 0, "total_count": totalCount,
         "added_notifications": added, "removed_notification_ids": removed]
    }

    private func systemRequest(_ id: String, _ info: [AnyHashable: Any] = [:]) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.userInfo = info
        return UNNotificationRequest(identifier: id, content: content, trigger: nil)
    }

    func testInitializationEnablesNotificationGroupsForEveryAccountBeforeAuthorization() throws {
        for selected in [true, false] {
            let store = store(accountID: "notification-fixture-\(UUID().uuidString)")
            store.isSelectedAccount = selected
            store.stage = .loading
            store.handle(["@type": "updateAuthorizationState", "authorization_state": [
                "@type": "authorizationStateWaitTdlibParameters"]])

            let request = try lastRequest("setOption")
            XCTAssertEqual(request.string("name"), "notification_group_count_max")
            XCTAssertEqual(request.object("value").string("@type"), "optionValueInteger")
            XCTAssertEqual(request.object("value").int("value"), 25)
            XCTAssertTrue(JSONSerialization.isValidJSONObject(request))
            XCTAssertEqual(requests.first?.string("@type"), "setOption",
                           "Enable notifications before TDLib parameters/managers initialize, not after authorization")
            store.handle(["@type": "ok", "@extra": request.string("@extra")])
            XCTAssertTrue(store.errorMessage.isEmpty)
        }
    }

    func testRestartReenablesNotificationsAndIgnoresOldSetupFailure() throws {
        let store = store()
        let waiting: [String: Any] = ["@type": "updateAuthorizationState", "authorization_state": [
            "@type": "authorizationStateWaitTdlibParameters"]]
        store.handle(waiting)
        let old = try lastRequest("setOption")
        store.handle(["@type": "updateAuthorizationState", "authorization_state": [
            "@type": "authorizationStateClosed"]])
        XCTAssertTrue(store.errorMessage.isEmpty, "Session cancellation is not a notification setup error")
        store.handle(waiting)
        let new = try lastRequest("setOption")
        XCTAssertEqual(requests.filter { $0.string("@type") == "setOption" }.count, 2)
        XCTAssertNotEqual(old.string("@extra"), new.string("@extra"))
        store.handle(["@type": "error", "code": 400, "message": "stale fixture error",
                      "@extra": old.string("@extra")])
        XCTAssertTrue(store.errorMessage.isEmpty)
        store.handle(["@type": "ok", "@extra": new.string("@extra")])
        XCTAssertTrue(store.errorMessage.isEmpty)
    }

    func testNotificationSetupFailureIsVisible() throws {
        let store = store()
        store.handle(["@type": "updateAuthorizationState", "authorization_state": [
            "@type": "authorizationStateWaitTdlibParameters"]])
        let request = try lastRequest("setOption")
        store.handle(["@type": "error", "code": 400, "message": "fixture setup error",
                      "@extra": request.string("@extra")])
        XCTAssertEqual(store.errorMessage, "无法启用消息通知，请重启应用后重试")
    }

    func testStartupSnapshotDoesNotReplayOldNotifications() {
        let store = store()
        addChat(store, id: 44, title: "通知测试")
        store.systemNotificationPoster = { _ in XCTFail("Startup snapshots must not repost notifications") }
        store.handle(["@type": "updateActiveNotifications", "groups": [
            ["@type": "notificationGroup", "id": 3, "chat_id": 44, "total_count": 1,
             "type": ["@type": "notificationGroupTypeMessages"],
             "notifications": [notification(10, chatID: 44)]]
        ]])
        XCTAssertEqual(store.activeNotificationCount, 1)
        XCTAssertNil(store.inAppNotification)
    }

    func testForegroundGroupUpdateShowsBannerAndFiltersIneligibleMessages() async throws {
        // Let the synthetic preview test host finish becoming active; never use a real account.
        for _ in 0..<100 where UIApplication.shared.applicationState != .active {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(UIApplication.shared.applicationState, .active)
        let store = store()
        defer { store.dismissInAppNotification() }
        store.systemNotificationPoster = { _ in XCTFail("The selected foreground account uses the in-app banner") }
        addChat(store, id: 44, title: "通知测试")
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
                                 added: [notification(10, chatID: 44, text: "横幅内容")]))
        XCTAssertEqual(store.inAppNotification?.title, "通知测试")
        XCTAssertEqual(store.inAppNotification?.preview, "横幅内容")
        store.dismissInAppNotification()

        addChat(store, id: 45, title: "静音测试", settings: ["mute_for": 3600])
        store.handle(groupUpdate(groupID: 4, chatID: 45, totalCount: 1,
                                 added: [notification(11, chatID: 45)]))
        XCTAssertNil(store.inAppNotification)

        store.openChat(44)
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 2,
                                 added: [notification(20, chatID: 44)]))
        XCTAssertNil(store.inAppNotification)
        store.closeChat(44)

        store.handle(["@type": "updateChatReadInbox", "chat_id": 44,
                      "last_read_inbox_message_id": 30, "unread_count": 0])
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
                                 added: [notification(30, chatID: 44)]))
        XCTAssertNil(store.inAppNotification)

        var outgoing = message(31, chatID: 44)
        outgoing["is_outgoing"] = true
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, added: [
            ["@type": "notification", "id": 31, "type": ["@type": "notificationTypeNewMessage",
             "message": outgoing, "show_preview": true]]
        ]))
        XCTAssertNil(store.inAppNotification)

        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
                                 added: [notification(32, chatID: 44)]))
        XCTAssertEqual(store.inAppNotification?.notificationID, 32,
                       "New unread messages should still appear after leaving the chat")
    }

    func testRemovedNotificationsRetractOnlyTheMatchingAccountGroupAndIDs() {
        let store = store()
        var alerts = [systemRequest("legacy:3:10"), systemRequest("legacy:3:11"),
                      systemRequest("legacy:4:10"), systemRequest("other:3:10")]
        store.systemNotificationRemover = { matches in alerts.removeAll(where: matches) }

        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, removed: [10]))
        XCTAssertEqual(alerts.map(\.identifier), ["legacy:3:11", "legacy:4:10", "other:3:10"])
        // A zero count clears the entire group even when TDLib omits removed ids.
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 0))
        XCTAssertEqual(alerts.map(\.identifier), ["legacy:4:10", "other:3:10"])
    }

    func testRemoteReadRetractsLocalAndRawPushAlertsOnlyThroughReadMessage() async {
        let store = store()
        store.myUserID = 100
        addChat(store, id: 44, title: "小明")
        let cutoff: Int64 = 42 << 20
        var alerts = [
            systemRequest("local-read", ["wegram_account_id": "legacy", "wegram_chat_id": 44,
                                        "wegram_message_id": cutoff]),
            systemRequest("push-read", ["user_id": "100", "from_id": "44", "msg_id": "41"]),
            systemRequest("push-new", ["user_id": "100", "from_id": "44", "msg_id": "43"]),
            systemRequest("other-account", ["user_id": "200", "from_id": "44", "msg_id": "41",
                                           "wegram_account_id": "legacy"]),
            systemRequest("other-chat", ["user_id": "100", "from_id": "55", "msg_id": "41"]),
            systemRequest("unknown", ["from_id": "44", "msg_id": "41"])
        ]
        let removed = expectation(description: "read batch reconciled")
        store.systemNotificationRemover = { matches in
            alerts.removeAll(where: matches)
            removed.fulfill()
        }
        store.inAppNotification = InAppNotificationItem(
            notificationGroupID: 3, notificationID: 10, chatID: 44,
            title: "小明", preview: "已在其他设备阅读", isGroup: false,
            avatarPath: nil, avatarAssetName: nil, messageID: cutoff)

        store.handle(["@type": "updateChatReadInbox", "chat_id": 44,
                      "last_read_inbox_message_id": cutoff, "unread_count": 1])
        await fulfillment(of: [removed], timeout: 2)

        XCTAssertEqual(alerts.map(\.identifier), ["push-new", "other-account", "other-chat", "unknown"])
        XCTAssertNil(store.inAppNotification)
    }

    func testActiveSnapshotClearsStaleLocalGroupsButKeepsLaterArrivals() {
        let store = store()
        var matcher: ((UNNotificationRequest) -> Bool)?
        store.systemNotificationRemover = { matcher = $0 }
        store.handle(["@type": "updateActiveNotifications", "groups": [
            ["id": 3, "chat_id": 44, "total_count": 1, "type": ["@type": "notificationGroupTypeMessages"]]
        ]])
        XCTAssertEqual(matcher?(systemRequest("legacy:2:10")), true)
        XCTAssertEqual(matcher?(systemRequest("legacy:3:10")), false)
        XCTAssertEqual(matcher?(systemRequest("other:2:10")), false)
        XCTAssertEqual(matcher?(systemRequest("legacy:4:11", ["wegram_created_at": Date().timeIntervalSince1970 + 1])), false)
    }

    func testBackgroundReadPushMatchesLocalAndAPNsMessagesAndCompletesAfterRemoval() {
        let push: [AnyHashable: Any] = ["data": ["loc_key": "READ_HISTORY", "user_id": "100",
                                               "custom": ["channel_id": "9", "max_id": "42"]]]
        var completed = false
        let handled = SystemNotifications.processReadPush(push, completion: { completed = true }) { matches, completion in
            XCTAssertTrue(matches(self.systemRequest("raw", ["user_id": "100", "channel_id": "9", "msg_id": "42"])))
            XCTAssertTrue(matches(self.systemRequest("local", ["wegram_user_id": 100,
                "wegram_chat_id": Int64(-1_000_000_000_009), "wegram_message_id": Int64(41 << 20)])))
            XCTAssertFalse(matches(self.systemRequest("new", ["user_id": "100", "channel_id": "9", "msg_id": "43"])))
            XCTAssertFalse(matches(self.systemRequest("other", ["user_id": "200", "channel_id": "9", "msg_id": "42"])))
            XCTAssertFalse(completed)
            completion()
        }
        XCTAssertTrue(handled)
        XCTAssertTrue(completed)
        XCTAssertFalse(SystemNotifications.processReadPush(["loc_key": "MESSAGE_TEXT"], completion: { XCTFail() }))
        XCTAssertFalse(SystemNotifications.processReadPush(["loc_key": "READ_HISTORY", "user_id": "100",
            "from_id": "44", "max_id": "9223372036854775807"], completion: { XCTFail() }))
    }

    func testActiveNotificationSnapshotReplacesGroupCounts() {
        let store = store()
        store.handle(["@type": "updateActiveNotifications", "groups": [
            ["@type": "notificationGroup", "id": 1, "type": ["@type": "notificationGroupTypeMessages"],
             "chat_id": 11, "total_count": 2, "notifications": []],
            ["@type": "notificationGroup", "id": 2, "type": ["@type": "notificationGroupTypeCalls"],
             "chat_id": 22, "total_count": 3, "notifications": []]
        ]])
        XCTAssertEqual(store.activeNotificationCount, 5)

        store.handle(["@type": "updateActiveNotifications", "groups": [
            ["@type": "notificationGroup", "id": 1, "type": ["@type": "notificationGroupTypeMessages"],
             "chat_id": 11, "total_count": 1, "notifications": []]
        ]])
        XCTAssertEqual(store.activeNotificationCount, 1)
    }

    func testGroupUpdateAddsAndRemovesFromTheActiveCount() {
        let store = store()
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 2,
                                 added: [notification(10, chatID: 44), notification(11, chatID: 44)]))
        XCTAssertEqual(store.activeNotificationCount, 2)

        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, removed: [10]))
        XCTAssertEqual(store.activeNotificationCount, 1)

        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 0, removed: [11]))
        XCTAssertEqual(store.activeNotificationCount, 0)
    }

    func testNotificationUpdateRefreshesCurrentBannerWithoutChangingItsIdentity() {
        let store = store()
        addChat(store, id: 44, title: "小明")
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1))
        let originalID = UUID()
        store.inAppNotification = InAppNotificationItem(
            id: originalID, notificationGroupID: 3, notificationID: 10, chatID: 44,
            title: "小明", preview: "旧内容", isGroup: false,
            avatarPath: nil, avatarAssetName: nil)

        store.handle(["@type": "updateNotification", "notification_group_id": 3,
                      "notification": notification(10, chatID: 44, text: "编辑后的内容")])

        XCTAssertEqual(store.inAppNotification?.id, originalID)
        XCTAssertEqual(store.inAppNotification?.preview, "编辑后的内容")
    }

    func testRemovedNotificationDismissesCurrentBannerButKeepsRemainingCount() {
        let store = store()
        addChat(store, id: 44, title: "小明")
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 2))
        store.inAppNotification = InAppNotificationItem(
            notificationGroupID: 3, notificationID: 10, chatID: 44,
            title: "小明", preview: "旧内容", isGroup: false,
            avatarPath: nil, avatarAssetName: nil)

        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, removed: [10]))

        XCTAssertNil(store.inAppNotification)
        XCTAssertEqual(store.activeNotificationCount, 1)
    }

    func testNotificationPreviewHonorsScopeAndPerChatPrivacySettings() throws {
        let store = store()
        let chatID: Int64 = -10044
        addChat(store, id: chatID, title: "测试群", isGroup: true,
                settings: ["use_default_show_preview": true])
        store.userNames[7] = "小明"
        store.handle(["@type": "updateScopeNotificationSettings",
                      "scope": ["@type": "notificationSettingsScopeGroupChats"],
                      "notification_settings": ["@type": "scopeNotificationSettings",
                                                 "show_preview": false]])

        let hidden = try XCTUnwrap(store.notificationItem(
            for: notification(20, chatID: chatID, text: "私密内容"), groupID: 5,
            chatID: chatID, settingsChatID: chatID, groupType: "notificationGroupTypeMessages"))
        XCTAssertEqual(hidden.preview, "新消息")

        store.updateChatNotificationSettings(chatID) { settings in
            settings["use_default_show_preview"] = false
            settings["show_preview"] = true
        }
        let visible = try XCTUnwrap(store.notificationItem(
            for: notification(21, chatID: chatID, text: "群内内容"), groupID: 5,
            chatID: chatID, settingsChatID: chatID, groupType: "notificationGroupTypeMessages"))
        XCTAssertEqual(visible.preview, "小明: 群内内容")
    }

    func testNegativeNotificationSettingsChatIDIsUsedForUpdatedPreview() {
        let store = store()
        let chatID: Int64 = -10044
        let settingsChatID: Int64 = -10055
        addChat(store, id: chatID, title: "测试群", isGroup: true)
        addChat(store, id: settingsChatID, title: "设置来源", isGroup: true,
                settings: ["show_preview": false])
        store.handle(groupUpdate(groupID: 3, chatID: chatID, settingsChatID: settingsChatID,
                                 totalCount: 1, added: [notification(10, chatID: chatID, text: "机密内容")]))
        store.inAppNotification = InAppNotificationItem(
            notificationGroupID: 3, notificationID: 10, chatID: chatID,
            title: "测试群", preview: "旧内容", isGroup: true,
            avatarPath: nil, avatarAssetName: nil)

        store.handle(["@type": "updateNotification", "notification_group_id": 3,
                      "notification": notification(10, chatID: chatID, text: "机密内容")])

        XCTAssertEqual(store.inAppNotification?.preview, "新消息")
    }

    func testNewMessageUpdateDoesNotCreateAnInAppNotification() {
        let store = store()
        addChat(store, id: 44, title: "小明")

        store.handle(["@type": "updateNewMessage", "message": message(50, chatID: 44)])

        XCTAssertNil(store.inAppNotification)
    }

    func testScopeStoryNotificationModesUseTDLibDefaultAndMuteFields() throws {
        let store = store()
        let scope = "notificationSettingsScopePrivateChats"

        store.updateScopeNotificationSettings(scope) { settings in
            settings["use_default_mute_stories"] = true
            settings["mute_stories"] = false
        }
        var request = try lastRequest("setScopeNotificationSettings")
        XCTAssertEqual(request.object("scope").string("@type"), scope)
        XCTAssertTrue(request.object("notification_settings").bool("use_default_mute_stories"))
        XCTAssertFalse(request.object("notification_settings").bool("mute_stories"))

        store.updateScopeNotificationSettings(scope) { settings in
            settings["use_default_mute_stories"] = false
            settings["mute_stories"] = false
        }
        request = try lastRequest("setScopeNotificationSettings")
        XCTAssertFalse(request.object("notification_settings").bool("use_default_mute_stories"))
        XCTAssertFalse(request.object("notification_settings").bool("mute_stories"))

        store.updateScopeNotificationSettings(scope) { settings in
            settings["use_default_mute_stories"] = false
            settings["mute_stories"] = true
        }
        request = try lastRequest("setScopeNotificationSettings")
        XCTAssertFalse(request.object("notification_settings").bool("use_default_mute_stories"))
        XCTAssertTrue(request.object("notification_settings").bool("mute_stories"))
    }

    func testChatStoryOverridesPreserveInt64SoundIDAndResetToScopeDefaults() throws {
        let store = store()
        let chatID: Int64 = -10_044
        let soundID: Int64 = 5_000_000_123
        addChat(store, id: chatID, title: "测试群", isGroup: true)

        store.updateChatNotificationSettings(chatID) { settings in
            settings["use_default_mute_stories"] = false
            settings["mute_stories"] = true
            settings["use_default_story_sound"] = false
            settings["story_sound_id"] = soundID
            settings["use_default_show_story_poster"] = false
            settings["show_story_poster"] = false
        }

        let customized = try lastRequest("setChatNotificationSettings")
        XCTAssertEqual(customized.int64("chat_id"), chatID)
        let customSettings = customized.object("notification_settings")
        XCTAssertFalse(customSettings.bool("use_default_mute_stories"))
        XCTAssertTrue(customSettings.bool("mute_stories"))
        XCTAssertFalse(customSettings.bool("use_default_story_sound"))
        XCTAssertEqual(customSettings.int64("story_sound_id"), soundID)
        XCTAssertFalse(customSettings.bool("use_default_show_story_poster"))
        XCTAssertFalse(customSettings.bool("show_story_poster"))

        store.resetChatNotificationSettings(chatID)
        let reset = try lastRequest("setChatNotificationSettings").object("notification_settings")
        XCTAssertTrue(reset.bool("use_default_mute_stories"))
        XCTAssertTrue(reset.bool("use_default_story_sound"))
        XCTAssertTrue(reset.bool("use_default_show_story_poster"))
    }

    func testNotificationExceptionsRequestIncludesSoundOverridesAndAllScopes() throws {
        let store = store()

        store.loadNotificationExceptions()

        let request = try lastRequest("getChatNotificationSettingsExceptions")
        XCTAssertTrue(request["scope"] is NSNull)
        XCTAssertTrue(request.bool("compare_sound"))
        XCTAssertTrue(request.string("@extra").hasPrefix("notification-exceptions:"))
        XCTAssertTrue(store.notificationExceptionsLoading)
        XCTAssertNil(store.notificationExceptionsError)
    }

    func testNotificationExceptionsResponseDeduplicatesIDsAndLoadsChats() throws {
        let store = store()
        store.loadNotificationExceptions()
        let request = try lastRequest("getChatNotificationSettingsExceptions")

        store.handle(["@type": "chats", "chat_ids": [Int64(11), Int64(22), Int64(11)],
                      "@extra": request.string("@extra")])

        XCTAssertEqual(store.notificationExceptionChatIDs, [11, 22])
        XCTAssertFalse(store.notificationExceptionsLoading)
        XCTAssertNil(store.notificationExceptionsError)
        XCTAssertEqual(requests.filter { $0.string("@type") == "getChat" }.map { $0.int64("chat_id") }, [11, 22])
    }

    func testNotificationExceptionsFailureCanRetryAndIgnoresLateResponse() throws {
        let store = store()
        store.loadNotificationExceptions()
        let first = try lastRequest("getChatNotificationSettingsExceptions")
        store.handle(["@type": "error", "message": "NETWORK_ERROR", "@extra": first.string("@extra")])
        XCTAssertFalse(store.notificationExceptionsLoading)
        XCTAssertNotNil(store.notificationExceptionsError)

        store.loadNotificationExceptions()
        let retry = try lastRequest("getChatNotificationSettingsExceptions")
        XCTAssertNotEqual(first.string("@extra"), retry.string("@extra"))
        XCTAssertNil(store.notificationExceptionsError)
        XCTAssertTrue(store.notificationExceptionsLoading)

        store.handle(["@type": "chats", "chat_ids": [Int64(33)], "@extra": first.string("@extra")])
        XCTAssertTrue(store.notificationExceptionChatIDs.isEmpty)
        XCTAssertTrue(store.notificationExceptionsLoading)

        store.handle(["@type": "chats", "chat_ids": [Int64(44)], "@extra": retry.string("@extra")])
        XCTAssertEqual(store.notificationExceptionChatIDs, [44])
        XCTAssertFalse(store.notificationExceptionsLoading)
    }

    func testLogoutInvalidatesPendingNotificationExceptionResponse() throws {
        let store = store()
        store.loadNotificationExceptions()
        let request = try lastRequest("getChatNotificationSettingsExceptions")

        store.logOut()
        store.handle(["@type": "chats", "chat_ids": [Int64(55)], "@extra": request.string("@extra")])

        XCTAssertTrue(store.notificationExceptionChatIDs.isEmpty)
        XCTAssertFalse(store.notificationExceptionsLoading)
        XCTAssertNil(store.notificationExceptionsError)
    }

    func testReactionNotificationUpdateParsesAllFieldsAndPreservesInt64SoundID() throws {
        let store = store()
        let soundID: Int64 = 5_000_000_123
        store.handle(["@type": "updateReactionNotificationSettings",
                      "notification_settings": [
                        "@type": "reactionNotificationSettings",
                        "message_reaction_source": ["@type": "reactionNotificationSourceContacts"],
                        "story_reaction_source": ["@type": "reactionNotificationSourceAll"],
                        "poll_vote_source": ["@type": "reactionNotificationSourceNone"],
                        "sound_id": soundID,
                        "show_preview": false
                      ]])

        let settings = try XCTUnwrap(store.reactionNotificationSettings)
        XCTAssertEqual(settings.object("message_reaction_source").string("@type"), "reactionNotificationSourceContacts")
        XCTAssertEqual(settings.object("story_reaction_source").string("@type"), "reactionNotificationSourceAll")
        XCTAssertEqual(settings.object("poll_vote_source").string("@type"), "reactionNotificationSourceNone")
        XCTAssertEqual(settings.int64("sound_id"), soundID)
        XCTAssertFalse(settings.bool("show_preview"))
    }

    func testReactionNotificationMutationSendsCompleteSettings() throws {
        let store = store()
        let soundID: Int64 = 5_000_000_123
        store.handle(["@type": "updateReactionNotificationSettings",
                      "notification_settings": [
                        "@type": "reactionNotificationSettings",
                        "message_reaction_source": ["@type": "reactionNotificationSourceContacts"],
                        "story_reaction_source": ["@type": "reactionNotificationSourceAll"],
                        "poll_vote_source": ["@type": "reactionNotificationSourceContacts"],
                        "sound_id": soundID,
                        "show_preview": true
                      ]])

        store.updateReactionNotificationSettings {
            $0["story_reaction_source"] = ["@type": "reactionNotificationSourceNone"]
            $0["show_preview"] = false
        }

        let request = try lastRequest("setReactionNotificationSettings")
        let settings = request.object("notification_settings")
        XCTAssertEqual(settings.string("@type"), "reactionNotificationSettings")
        XCTAssertEqual(settings.object("message_reaction_source").string("@type"), "reactionNotificationSourceContacts")
        XCTAssertEqual(settings.object("story_reaction_source").string("@type"), "reactionNotificationSourceNone")
        XCTAssertEqual(settings.object("poll_vote_source").string("@type"), "reactionNotificationSourceContacts")
        XCTAssertEqual(settings.int64("sound_id"), soundID)
        XCTAssertFalse(settings.bool("show_preview"))
    }

    func testLogoutClearsReactionNotificationSettingsAndIgnoresLateUpdates() {
        let store = store()
        let update: [String: Any] = ["@type": "updateReactionNotificationSettings",
                                     "notification_settings": [
                                        "@type": "reactionNotificationSettings",
                                        "message_reaction_source": ["@type": "reactionNotificationSourceAll"],
                                        "story_reaction_source": ["@type": "reactionNotificationSourceAll"],
                                        "poll_vote_source": ["@type": "reactionNotificationSourceNone"],
                                        "sound_id": Int64(-1),
                                        "show_preview": true
                                     ]]
        store.handle(update)
        XCTAssertNotNil(store.reactionNotificationSettings)

        store.logOut()
        XCTAssertNil(store.reactionNotificationSettings)
        store.handle(update)
        XCTAssertNil(store.reactionNotificationSettings)
    }
    private func photoNotification(_ id: Int, albumID: Int64 = 0, originID: Int64? = nil,
                                   file: [String: Any] = [:], showPreview: Bool = true) -> [String: Any] {
        var raw = message(Int64(id) << 20, chatID: 44)
        raw["media_album_id"] = albumID
        raw["content"] = ["@type": "messagePhoto", "photo": ["sizes": [["width": 640, "height": 480, "photo": file]]],
                          "caption": ["text": "图片说明"]]
        if let originID {
            raw["forward_info"] = ["origin": ["@type": "messageOriginChannel", "chat_id": Int64(-1_000_000_000_009),
                                               "message_id": originID]]
        }
        return ["@type": "notification", "id": id,
                "type": ["@type": "notificationTypeNewMessage", "message": raw, "show_preview": showPreview]]
    }

    func testPhotoAndAnimatedStickerNotificationsAttachRasterThumbnails() async throws {
        let store = store()
        addChat(store, id: 44, title: "图片聊天")
        store.isSelectedAccount = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try XCTUnwrap(image.pngData()).write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let file: [String: Any] = ["id": 123, "local": ["is_downloading_completed": true, "path": path.path]]
        var posted: [UNNotificationRequest] = []
        let delivered = expectation(description: "photo and sticker delivered")
        delivered.expectedFulfillmentCount = 2
        store.systemNotificationPoster = { posted.append($0); delivered.fulfill() }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, added: [photoNotification(10, file: file)]))
        var sticker = notification(11, chatID: 44)
        var type = sticker.object("type")
        var raw = type.object("message")
        raw["content"] = ["@type": "messageSticker", "sticker": ["format": ["@type": "stickerFormatTgs"],
            "emoji": "🐱", "sticker": ["id": 999], "thumbnail": ["format": ["@type": "thumbnailFormatPng"], "file": file]]]
        type["message"] = raw; sticker["type"] = type
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 2, added: [sticker]))
        await fulfillment(of: [delivered], timeout: 3)
        XCTAssertEqual(posted.count, 2)
        XCTAssertTrue(posted.allSatisfy { $0.content.attachments.count == 1 })
        XCTAssertTrue(posted.contains { $0.content.body.contains("图片说明") })
        XCTAssertFalse(requests.contains { $0.string("@type") == "downloadFile" && $0.int64("file_id") == 999 },
                       "Animated sticker notification must fetch the raster thumbnail, not the TGS")
    }

    func testHiddenPreviewsNeverDownloadOrAttachMedia() async {
        let store = store()
        addChat(store, id: 44, title: "隐私聊天")
        store.isSelectedAccount = false
        let delivered = expectation(description: "text fallback delivered")
        store.systemNotificationPoster = {
            XCTAssertEqual($0.content.body, "新消息")
            XCTAssertTrue($0.content.attachments.isEmpty)
            delivered.fulfill()
        }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
            added: [photoNotification(10, file: ["id": 123], showPreview: false)]))
        await fulfillment(of: [delivered], timeout: 2)
        XCTAssertFalse(requests.contains { $0.string("@type") == "downloadFile" })
    }

    func testMediaDownloadCompletesBeforePostingAndReadCancelsPendingNotice() async throws {
        let store = store()
        addChat(store, id: 44, title: "图片聊天")
        store.isSelectedAccount = false
        var posted: [UNNotificationRequest] = []
        store.systemNotificationPoster = { posted.append($0) }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
                                added: [photoNotification(10, file: ["id": 123])]))
        await Task.yield()
        XCTAssertTrue(requests.contains { $0.string("@type") == "downloadFile" && $0.int64("file_id") == 123 })
        XCTAssertTrue(posted.isEmpty)
        store.handle(["@type": "updateChatReadInbox", "chat_id": 44,
                      "last_read_inbox_message_id": Int64(10 << 20), "unread_count": 0])
        store.handle(["@type": "updateFile", "file": ["id": 123,
            "local": ["is_downloading_completed": true, "path": "/tmp/unused.png"]]])
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(posted.isEmpty, "A late thumbnail must not resurrect an already-read notification")
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, added: [photoNotification(10)]))
        await Task.yield()
        XCTAssertTrue(posted.isEmpty, "A read-before-notification update must stay suppressed")
    }

    func testLinkedChannelPhotosResolveToOneAlbumNotificationAcrossUpdates() async throws {
        let store = store()
        addChat(store, id: 44, title: "关联群组", isGroup: true)
        store.isSelectedAccount = false
        var posted: [UNNotificationRequest] = []
        let delivered = expectation(description: "one linked album delivered")
        store.systemNotificationPoster = { posted.append($0); delivered.fulfill() }
        for id in [10, 11] {
            store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: id - 9,
                added: [photoNotification(id, originID: Int64(id + 40) << 20)]))
            let request = try lastRequest("getMessage")
            store.handle(["@type": "message", "@extra": request.string("@extra"), "id": Int64(id + 40) << 20,
                "chat_id": Int64(-1_000_000_000_009), "media_album_id": Int64(77)])
        }
        await fulfillment(of: [delivered], timeout: 2)
        XCTAssertEqual(posted.count, 1)
        let notice = try XCTUnwrap(posted.first)
        XCTAssertTrue(notice.identifier.contains(":album-"))
        XCTAssertEqual(notice.content.userInfo["wegram_message_id"] as? Int64, Int64(11 << 20))
        XCTAssertTrue(notice.content.body.contains("相册"))
        XCTAssertFalse(SystemNotifications.isRead(notice, chatID: 44, through: Int64(10 << 20)))
        XCTAssertTrue(SystemNotifications.isRead(notice, chatID: 44, through: Int64(11 << 20)))
        var matcher: ((UNNotificationRequest) -> Bool)?
        store.systemNotificationRemover = { matcher = $0 }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, removed: [10]))
        XCTAssertFalse(try XCTUnwrap(matcher)(notice), "Reading an older album member must retain its unread newest member")
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 0, removed: [11]))
        XCTAssertTrue(try XCTUnwrap(matcher)(notice))
    }

    func testLateAlbumMemberReplacesSameRequestSilentlyWithoutLosingReadCutoff() async throws {
        let store = store()
        addChat(store, id: 44, title: "相册聊天")
        store.isSelectedAccount = false
        var posted: [UNNotificationRequest] = []
        let first = expectation(description: "first album")
        store.systemNotificationPoster = { posted.append($0); first.fulfill() }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, added: [photoNotification(11, albumID: 77)]))
        await fulfillment(of: [first], timeout: 2)
        let second = expectation(description: "late member")
        store.systemNotificationPoster = { posted.append($0); second.fulfill() }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 2, added: [photoNotification(10, albumID: 77)]))
        await fulfillment(of: [second], timeout: 2)
        XCTAssertEqual(posted.count, 2)
        XCTAssertEqual(posted[0].identifier, posted[1].identifier)
        XCTAssertNotNil(posted[0].content.sound)
        XCTAssertNil(posted[1].content.sound)
        XCTAssertEqual(posted[0].content.interruptionLevel, .active)
        XCTAssertEqual(posted[1].content.interruptionLevel, .passive)
        XCTAssertEqual(posted[1].content.userInfo["wegram_message_id"] as? Int64, Int64(11 << 20))
    }

    func testRemovedNotificationCancelsPendingAlbumLookup() async throws {
        let store = store()
        addChat(store, id: 44, title: "关联群组", isGroup: true)
        store.isSelectedAccount = false
        var posted: [UNNotificationRequest] = []
        store.systemNotificationPoster = { posted.append($0) }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
            added: [photoNotification(10, originID: Int64(50 << 20))]))
        let request = try lastRequest("getMessage")
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 0, removed: [10]))
        store.handle(["@type": "message", "@extra": request.string("@extra"), "media_album_id": 77])
        try await Task.sleep(nanoseconds: 650_000_000)
        XCTAssertTrue(posted.isEmpty)
    }

    func testAppleReadPushUsesLocalizedAlertKeyAndConversationRatherThanSender() {
        let push: [AnyHashable: Any] = ["aps": ["alert": ["loc-key": "READ_HISTORY"]],
            "custom": ["user_id": "987654321", "from_id": "123", "channel_id": "9", "max_id": "42"]]
        XCTAssertTrue(SystemNotifications.processReadPush(push, completion: {}) { matches, finish in
            XCTAssertTrue(matches(self.systemRequest("group", ["user_id": "987654321", "channel_id": "9", "msg_id": "42"])))
            XCTAssertFalse(matches(self.systemRequest("sender", ["user_id": "987654321", "from_id": "123", "msg_id": "42"])))
            finish()
        })
    }

    func testBackgroundPushCompletionWaitsForTDLibProcessing() async throws {
        let store = store()
        var completed = false
        let finished = expectation(description: "background completed")
        store.processPushPayload(["loc_key": "MESSAGE_TEXT"]) { completed = true; finished.fulfill() }
        XCTAssertFalse(completed)
        let request = try lastRequest("processPushNotification")
        store.handle(["@type": "ok", "@extra": request.string("@extra")])
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertTrue(completed)
    }

    func testDownloadedPhotoBecomesAnAttachment() async throws {
        let store = store()
        addChat(store, id: 44, title: "下载图片")
        store.isSelectedAccount = false
        let delivered = expectation(description: "downloaded photo delivered")
        store.systemNotificationPoster = {
            XCTAssertEqual($0.content.attachments.count, 1)
            XCTAssertNotNil(UIImage(contentsOfFile: $0.content.attachments.first?.url.path ?? ""))
            delivered.fulfill()
        }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
            added: [photoNotification(10, file: ["id": 123])]))
        await Task.yield()
        let png = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image {
            UIColor.blue.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }.pngData()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try XCTUnwrap(png).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        store.handle(["@type": "updateFile", "file": ["id": 123,
            "local": ["is_downloading_completed": true, "path": url.path]]])
        await fulfillment(of: [delivered], timeout: 2)
    }

    func testPushPhotosFetchDiscussionCopyThenRecoverChannelAlbum() async throws {
        let store = store()
        addChat(store, id: 44, title: "关联群组", isGroup: true)
        store.isSelectedAccount = false
        var posted: [UNNotificationRequest] = []
        let delivered = expectation(description: "push copies consolidated")
        store.systemNotificationPoster = { posted.append($0); delivered.fulfill() }
        for id in [10, 11] {
            let notice: [String: Any] = ["id": id, "type": ["@type": "notificationTypeNewPushMessage",
                "message_id": Int64(id) << 20, "sender_name": "频道", "content": ["@type": "pushMessageContentPhoto"]]]
            store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: id - 9, added: [notice]))
            let copyRequest = try lastRequest("getMessage")
            XCTAssertEqual(copyRequest.int64("chat_id"), 44)
            var copy = photoNotification(id, originID: Int64(id + 40) << 20).object("type").object("message")
            copy["@extra"] = copyRequest.string("@extra")
            store.handle(copy)
            let originRequest = try lastRequest("getMessage")
            XCTAssertEqual(originRequest.int64("chat_id"), Int64(-1_000_000_000_009))
            store.handle(["@type": "message", "@extra": originRequest.string("@extra"), "media_album_id": Int64(77)])
        }
        await fulfillment(of: [delivered], timeout: 2)
        XCTAssertEqual(posted.count, 1)
        XCTAssertTrue(try XCTUnwrap(posted.first).identifier.contains("album-"))
    }

    func testPendingTDLibUpdatesKeepBackgroundWorkAlive() async throws {
        let store = store()
        let finished = expectation(description: "pending TDLib notifications flushed")
        var completed = false
        store.processPushPayload(["loc_key": "MESSAGE_TEXT"]) { completed = true; finished.fulfill() }
        let request = try lastRequest("processPushNotification")
        store.handle(["@type": "updateHavePendingNotifications", "have_delayed_notifications": true])
        store.handle(["@type": "ok", "@extra": request.string("@extra")])
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(completed)
        store.handle(["@type": "updateHavePendingNotifications", "have_delayed_notifications": false,
                      "have_unreceived_notifications": false])
        await fulfillment(of: [finished], timeout: 2)
    }

    func testBatchedAlbumRetainsOlderUnreadMemberWhenNewestIsRemoved() async throws {
        let store = store()
        addChat(store, id: 44, title: "相册聊天")
        store.isSelectedAccount = false
        let delivered = expectation(description: "remaining album member delivered")
        var posted: [UNNotificationRequest] = []
        store.systemNotificationPoster = { posted.append($0); delivered.fulfill() }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 2,
            added: [photoNotification(10, albumID: 77), photoNotification(11, albumID: 77)]))
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, removed: [11]))
        await fulfillment(of: [delivered], timeout: 2)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted.first?.content.userInfo["wegram_message_id"] as? Int64, Int64(10 << 20))
        XCTAssertEqual(posted.first?.content.userInfo["wegram_notification_ids"] as? [Int32], [10])
    }

    func testPendingPushReplacementAttachesFullMessagePhoto() async throws {
        let store = store()
        addChat(store, id: 44, title: "图片聊天")
        store.isSelectedAccount = false
        let delivered = expectation(description: "full photo replaces pending push")
        var posted: [UNNotificationRequest] = []
        store.systemNotificationPoster = { posted.append($0); delivered.fulfill() }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, added: [["id": 10, "type": [
            "@type": "notificationTypeNewPushMessage", "message_id": Int64(10 << 20),
            "content": ["@type": "pushMessageContentPhoto"]]]]))
        let originRequest = try lastRequest("getMessage")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let data = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image {
            UIColor.blue.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }.pngData()
        try XCTUnwrap(data).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let full = photoNotification(10, file: ["id": 123,
            "local": ["is_downloading_completed": true, "path": url.path]])
        store.handle(["@type": "updateNotification", "notification_group_id": 3, "notification": full])
        // A stale lookup after replacement must not post another text-only request.
        store.handle(["@type": "message", "@extra": originRequest.string("@extra"), "media_album_id": 88])
        await fulfillment(of: [delivered], timeout: 2)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted.first?.content.attachments.count, 1)
        XCTAssertFalse(posted.first?.identifier.contains("album-") ?? true)
    }

    func testPostedPhotoMovesToAlbumRequestWithoutDuplicateOrSecondSound() async throws {
        let store = store()
        addChat(store, id: 44, title: "相册聊天")
        store.isSelectedAccount = false
        var visible: [String: UNNotificationRequest] = [:]
        var posted: [UNNotificationRequest] = []
        store.systemNotificationRemover = { matches in visible = visible.filter { !matches($0.value) } }
        let first = expectation(description: "provisional message")
        store.systemNotificationPoster = { visible[$0.identifier] = $0; posted.append($0); first.fulfill() }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, added: [photoNotification(10)]))
        await fulfillment(of: [first], timeout: 2)
        let album = expectation(description: "one consolidated album")
        store.systemNotificationPoster = { visible[$0.identifier] = $0; posted.append($0); album.fulfill() }
        store.handle(["@type": "updateNotification", "notification_group_id": 3,
                      "notification": photoNotification(10, albumID: 77)])
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 2,
            added: [photoNotification(11, albumID: 77)]))
        await fulfillment(of: [album], timeout: 2)
        XCTAssertEqual(visible.count, 1)
        XCTAssertTrue(try XCTUnwrap(visible.values.first).identifier.contains("album-"))
        XCTAssertNil(posted.last?.content.sound)
        XCTAssertEqual(posted.last?.content.userInfo["wegram_notification_ids"] as? [Int32], [10, 11])
    }

    func testPushStickerWithoutInlineFileResolvesStaticThumbnail() async throws {
        let store = store()
        addChat(store, id: 44, title: "贴纸聊天")
        store.isSelectedAccount = false
        let delivered = expectation(description: "sticker preview delivered")
        store.systemNotificationPoster = { XCTAssertEqual($0.content.attachments.count, 1); delivered.fulfill() }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, added: [["id": 10, "type": [
            "@type": "notificationTypeNewPushMessage", "message_id": Int64(10 << 20),
            "content": ["@type": "pushMessageContentSticker", "emoji": "🐱"]]]]))
        let request = try lastRequest("getMessage")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image {
            UIColor.green.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        try XCTUnwrap(image.pngData()).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var raw = message(Int64(10 << 20), chatID: 44)
        raw["@extra"] = request.string("@extra")
        raw["content"] = ["@type": "messageSticker", "sticker": ["format": ["@type": "stickerFormatTgs"],
            "sticker": ["id": 999], "thumbnail": ["format": ["@type": "thumbnailFormatPng"], "file": [
                "id": 123, "local": ["is_downloading_completed": true, "path": url.path]]]]]
        store.handle(raw)
        await fulfillment(of: [delivered], timeout: 2)
        XCTAssertFalse(requests.contains { $0.string("@type") == "downloadFile" && $0.int64("file_id") == 999 })
    }

    func testReadDuringOriginLookupCancelsLateResolvedAlbum() async throws {
        let store = store()
        addChat(store, id: 44, title: "关联群组", isGroup: true)
        store.isSelectedAccount = false
        var posted: [UNNotificationRequest] = []
        store.systemNotificationPoster = { posted.append($0) }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
            added: [photoNotification(10, originID: Int64(50 << 20))]))
        let request = try lastRequest("getMessage")
        store.handle(["@type": "updateChatReadInbox", "chat_id": 44,
                      "last_read_inbox_message_id": Int64(10 << 20), "unread_count": 0])
        store.handle(["@type": "message", "@extra": request.string("@extra"), "media_album_id": 77])
        try await Task.sleep(nanoseconds: 650_000_000)
        XCTAssertTrue(posted.isEmpty)
    }

    func testStaleChatSnapshotDoesNotResurrectReadPhoto() async {
        let store = store()
        addChat(store, id: 44, title: "已读聊天")
        store.isSelectedAccount = false
        store.systemNotificationPoster = { _ in XCTFail("A stale read position must not resurrect a notification") }
        store.handle(["@type": "updateChatReadInbox", "chat_id": 44,
                      "last_read_inbox_message_id": Int64(10 << 20), "unread_count": 0])
        // A delayed getChat response can arrive after the read update.
        addChat(store, id: 44, title: "已读聊天")
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1, added: [photoNotification(10)]))
        await Task.yield()
        XCTAssertFalse(requests.contains { $0.string("@type") == "downloadFile" })
    }

    func testPostedMessageResolvesChannelOriginAndMigratesToAlbum() async throws {
        let store = store()
        addChat(store, id: 44, title: "关联群组", isGroup: true)
        store.isSelectedAccount = false
        var visible: [String: UNNotificationRequest] = [:]
        store.systemNotificationRemover = { matches in visible = visible.filter { !matches($0.value) } }
        let first = expectation(description: "provisional alert")
        store.systemNotificationPoster = { visible[$0.identifier] = $0; first.fulfill() }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
            added: [notification(10, chatID: 44)]))
        await fulfillment(of: [first], timeout: 2)
        let album = expectation(description: "resolved album replaces provisional alert")
        store.systemNotificationPoster = {
            visible[$0.identifier] = $0
            XCTAssertNil($0.content.sound)
            album.fulfill()
        }
        store.handle(["@type": "updateNotification", "notification_group_id": 3,
                      "notification": photoNotification(10, originID: Int64(50 << 20))])
        let request = try lastRequest("getMessage")
        store.handle(["@type": "message", "@extra": request.string("@extra"), "media_album_id": 77])
        await fulfillment(of: [album], timeout: 2)
        XCTAssertEqual(visible.count, 1)
        XCTAssertTrue(try XCTUnwrap(visible.values.first).identifier.contains("album-"))
    }

    func testForegroundDismissalCancelsDelayedAlertsWithoutReadingMessages() async throws {
        let store = store()
        addChat(store, id: 44, title: "图片聊天")
        store.isSelectedAccount = false
        var posted: [UNNotificationRequest] = []
        store.systemNotificationPoster = { posted.append($0) }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
                                added: [photoNotification(10, file: ["id": 123])]))
        await Task.yield()
        XCTAssertTrue(requests.contains { $0.string("@type") == "downloadFile" })
        let before = store.activeNotificationCount
        requests.removeAll()
        store.dismissSystemNotifications()
        store.handle(["@type": "updateFile", "file": ["id": 123,
            "local": ["is_downloading_completed": true, "path": "/tmp/unused.png"]]])
        store.handle(["@type": "updateNotification", "notification_group_id": 3,
                      "notification": photoNotification(10)])
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(posted.isEmpty, "Late media/update callbacks must not resurrect dismissed alerts")
        XCTAssertEqual(store.activeNotificationCount, before, "Dismissing banners is not reading messages")
        XCTAssertFalse(requests.contains { ["viewMessages", "readAllChatMentions", "readAllChatReactions"].contains($0.string("@type")) })

        let delivered = expectation(description: "new notification after foreground dismissal")
        store.systemNotificationPoster = { posted.append($0); delivered.fulfill() }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 2, added: [notification(11, chatID: 44)]))
        await fulfillment(of: [delivered], timeout: 2)
        XCTAssertEqual(posted.count, 1, "New messages must still notify normally")
    }

    func testForegroundDismissalCancelsPendingAlbums() async throws {
        let store = store()
        addChat(store, id: 44, title: "相册聊天")
        store.isSelectedAccount = false
        store.systemNotificationPoster = { _ in XCTFail("A dismissed album must not reappear") }
        store.handle(groupUpdate(groupID: 3, chatID: 44, totalCount: 1,
                                added: [photoNotification(10, albumID: 77)]))
        store.dismissSystemNotifications()
        try await Task.sleep(nanoseconds: 650_000_000)
    }

}
