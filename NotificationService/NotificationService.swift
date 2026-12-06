// Adds the chat avatar to Telegram APNs alerts while Wegram is not running. TDLib is
// not loaded here. Read-history pushes retract matching alerts; message pushes get
// the exported App Group avatar and Telegram's inline photo/sticker thumbnail.
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        self.contentHandler = contentHandler
        original = request.content
        let info = request.content.userInfo
        if SystemNotifications.pushField("loc_key", in: info) as? String == "READ_HISTORY" {
            if !SystemNotifications.processReadPush(info, completion: { [weak self] in self?.finishReadPush() }) {
                // Even an incomplete control push must never become a message banner.
                finishReadPush()
            }
            return
        }
        if let userID = SystemNotifications.integer(SystemNotifications.pushField("user_id", in: info)),
           let chatID = NotificationAvatarStore.chatID(fromPushPayload: info),
           let messageID = SystemNotifications.integer(SystemNotifications.pushField("msg_id", in: info)),
           messageID > 0, messageID <= Int64(Int32.max),
           SystemNotifications.wasRead(userID: userID, chatID: chatID, messageID: messageID << 20) {
            finishReadPush()
            return
        }
        let decorated = NotificationAvatarStore.decoratePush(request.content)
        if let content = decorated.mutableCopy() as? UNMutableNotificationContent,
           let image = NotificationMedia.pushThumbnail(info),
           let attachment = NotificationMedia.attachment(data: image) {
            content.attachments = [attachment]
            contentHandler(content)
        } else {
            contentHandler(decorated)
        }
        self.contentHandler = nil
    }

    override func serviceExtensionTimeWillExpire() {
        if let original, SystemNotifications.pushField("loc_key", in: original.userInfo) as? String == "READ_HISTORY" {
            finishReadPush()
            return
        }
        if let contentHandler, let original { contentHandler(original) }
        contentHandler = nil
    }

    private func finishReadPush() {
        // A read receipt is a control push; it must not show a new message banner.
        let content = UNMutableNotificationContent()
        content.badge = original?.badge
        contentHandler?(content)
        contentHandler = nil
    }
}
