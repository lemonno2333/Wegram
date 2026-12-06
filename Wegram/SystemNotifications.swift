import Foundation
import UserNotifications

/// Shared with the notification service so read pushes can clear identified messages
/// without launching the app. Foreground entry explicitly dismisses all alerts.
enum SystemNotifications {
    /// On foreground entry, clear all accounts' alerts, including raw/unidentified APNs.
    /// Do not reset badges or advance any Telegram read position.
    static func dismissAll() {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
    }

    static func integer(_ value: Any?) -> Int64? {
        if let value = value as? String { return Int64(value) }
        return (value as? NSNumber)?.int64Value
    }

    static func pushField(_ key: String, in info: [AnyHashable: Any]) -> Any? {
        let data = info["data"] as? [AnyHashable: Any] ?? info
        let custom = data["custom"] as? [AnyHashable: Any] ?? [:]
        let aps = data["aps"] as? [AnyHashable: Any] ?? info["aps"] as? [AnyHashable: Any] ?? [:]
        let alert = aps["alert"] as? [AnyHashable: Any] ?? [:]
        // Apple localizes using aps.alert.loc-key; TDLib/Android use loc_key.
        let outerCustom = info["custom"] as? [AnyHashable: Any] ?? [:]
        return data[key] ?? custom[key] ?? info[key] ?? outerCustom[key]
            ?? alert[key] ?? alert[key.replacingOccurrences(of: "_", with: "-")]
    }

    static func belongs(_ request: UNNotificationRequest, accountID: String, userID: Int64) -> Bool {
        let info = request.content.userInfo
        // Server identity takes precedence over avatar lookup's account hint.
        if let receiver = integer(pushField("user_id", in: info)) {
            return userID > 0 && receiver == userID
        }
        return info["wegram_account_id"] as? String == accountID
    }

    static func isRead(_ request: UNNotificationRequest, chatID: Int64, through messageID: Int64) -> Bool {
        let info = request.content.userInfo
        let chat = integer(info["wegram_chat_id"]) ?? NotificationAvatarStore.chatID(fromPushPayload: info)
        guard chat == chatID, messageID > 0 else { return false }
        if let localID = integer(info["wegram_message_id"]) {
            return localID > 0 && localID <= messageID
        }
        // APNs uses Telegram server ids; TDLib shifts those left by 20 bits.
        guard let serverID = integer(pushField("msg_id", in: info)),
              serverID > 0, serverID <= Int64(Int32.max) else { return false }
        return serverID << 20 <= messageID
    }

    private static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: NotificationAvatarStore.appGroup)
    }

    static func recordRead(userID: Int64, chatID: Int64, through messageID: Int64,
                           defaults: UserDefaults? = sharedDefaults) {
        guard userID > 0, chatID != 0, messageID > 0, let defaults else { return }
        let key = "notification-read:\(userID):\(chatID)"
        let previous = integer(defaults.object(forKey: key)) ?? 0
        defaults.set(String(max(previous, messageID)), forKey: key)
    }

    static func wasRead(userID: Int64, chatID: Int64, messageID: Int64,
                        defaults: UserDefaults? = sharedDefaults) -> Bool {
        guard userID > 0, messageID > 0, let defaults else { return false }
        return messageID <= (integer(defaults.object(forKey: "notification-read:\(userID):\(chatID)")) ?? 0)
    }

    static func remove(where matches: @escaping (UNNotificationRequest) -> Bool,
                       completion: @escaping () -> Void = {}) {
        let center = UNUserNotificationCenter.current()
        let group = DispatchGroup()
        group.enter()
        center.getDeliveredNotifications { notifications in
            let ids = notifications.map(\.request).filter(matches).map(\.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
            group.leave()
        }
        group.enter()
        center.getPendingNotificationRequests { requests in
            let ids = requests.filter(matches).map(\.identifier)
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
            group.leave()
        }
        group.notify(queue: .main, execute: completion)
    }

    @discardableResult
    static func processReadPush(_ info: [AnyHashable: Any], completion: @escaping () -> Void,
                                remover: (@escaping (UNNotificationRequest) -> Bool, @escaping () -> Void) -> Void = {
                                    remove(where: $0, completion: $1)
                                }) -> Bool {
        guard pushField("loc_key", in: info) as? String == "READ_HISTORY",
              let userID = integer(pushField("user_id", in: info)), userID > 0,
              let chatID = NotificationAvatarStore.chatID(fromPushPayload: info),
              let maxID = integer(pushField("max_id", in: info)),
              maxID > 0, maxID <= Int64(Int32.max) else { return false }
        recordRead(userID: userID, chatID: chatID, through: maxID << 20)
        remover({ request in
            let candidate = request.content.userInfo
            let receiver = integer(pushField("user_id", in: candidate)) ?? integer(candidate["wegram_user_id"])
            return receiver == userID && isRead(request, chatID: chatID, through: maxID << 20)
        }, completion)
        return true
    }
}
