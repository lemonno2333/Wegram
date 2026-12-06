// Shared by the app and the WegramNotificationService extension. The app exports
// small chat avatars into the App Group; the extension, which has no TDLib, reads
// them by chat id and turns a push into a communication notification (avatar on the
// leading edge), as Telegram's NotificationService does with INSendMessageIntent.
import Foundation
import ImageIO
import Intents
import UIKit
import UniformTypeIdentifiers
import UserNotifications

enum NotificationAvatarStore {
    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "WegramAppGroup") as? String ?? "group.org.example.wegram"
    /// Telegram's small chat photo is 160 px; keep that size.
    static let pixelSize = 160

    static var rootURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("NotificationAvatars", isDirectory: true)
    }

    static func directory(accountID: String, root: URL? = rootURL) -> URL? {
        let safe = accountID.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        guard !safe.isEmpty else { return nil }
        return root?.appendingPathComponent(safe, isDirectory: true)
    }

    static func fileURL(chatID: Int64, accountID: String, root: URL? = rootURL) -> URL? {
        directory(accountID: accountID, root: root)?.appendingPathComponent("\(chatID).jpg")
    }

    /// Writes a downsampled JPEG unless the copy is already newer than the source.
    /// Returns true when the destination holds a usable avatar.
    @discardableResult
    static func export(sourcePath: String, chatID: Int64, accountID: String, root: URL? = rootURL) -> Bool {
        guard let destination = fileURL(chatID: chatID, accountID: accountID, root: root) else { return false }
        let manager = FileManager.default
        let sourceDate = (try? manager.attributesOfItem(atPath: sourcePath)[.modificationDate]) as? Date
        guard let sourceDate else { return false }
        if let existing = (try? manager.attributesOfItem(atPath: destination.path)[.modificationDate]) as? Date,
           existing >= sourceDate {
            // Migrate existing copies too: the extension needs them while locked.
            try? manager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                       ofItemAtPath: destination.path)
            return true
        }
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: sourcePath) as CFURL, options as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: pixelSize,
              ] as CFDictionary) else { return false }
        try? manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(output) else { return false }
        // Atomic replacement keeps a usable old image visible to a concurrent extension.
        do { try (data as Data).write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        catch { return false }
        return true
    }

    /// A missing local path can mean a download is pending, not that the photo was removed.
    @discardableResult
    static func sync(sourcePath: String?, hasPhoto: Bool, isSecret: Bool, chatID: Int64,
                     accountID: String, title: String? = nil, root: URL? = rootURL) -> Bool {
        if isSecret {
            remove(chatID: chatID, accountID: accountID, root: root)
            if let url = titleURL(chatID: chatID, accountID: accountID, root: root) {
                try? FileManager.default.removeItem(at: url)
            }
            return true
        }
        // The name must be available to the extension even before a photo downloads.
        if let title, !title.isEmpty,
           let url = titleURL(chatID: chatID, accountID: accountID, root: root) {
            let data = Data(title.utf8)
            if (try? Data(contentsOf: url)) != data {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
        if !hasPhoto {
            remove(chatID: chatID, accountID: accountID, root: root)
            return true
        }
        guard let sourcePath, !sourcePath.isEmpty else { return false }
        return export(sourcePath: sourcePath, chatID: chatID, accountID: accountID, root: root)
    }

    private static func titleURL(chatID: Int64, accountID: String, root: URL?) -> URL? {
        directory(accountID: accountID, root: root)?.appendingPathComponent("\(chatID).title")
    }

    /// Local notifications can reuse the same account-scoped cache as remote pushes.
    static func avatarData(sourcePath: String?, fallbackPath: String? = nil, chatID: Int64,
                           accountID: String, root: URL? = rootURL) -> Data? {
        // A chat can still carry an empty/stale path while its notification already
        // has the downloaded photo. Try that photo before falling back to the cache.
        for path in [sourcePath, fallbackPath] {
            if let path, !path.isEmpty,
               let data = try? Data(contentsOf: URL(fileURLWithPath: path)), !data.isEmpty { return data }
        }
        guard let url = fileURL(chatID: chatID, accountID: accountID, root: root) else { return nil }
        return try? Data(contentsOf: url)
    }

    static func remove(chatID: Int64, accountID: String, root: URL? = rootURL) {
        guard let url = fileURL(chatID: chatID, accountID: accountID, root: root) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func removeAll(accountID: String, root: URL? = rootURL) {
        guard let url = directory(accountID: accountID, root: root) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Store the server identity independently of which chat avatars happen to be cached.
    static func recordIdentity(userID: Int64, accountID: String, root: URL? = rootURL) {
        guard userID > 0, let directory = directory(accountID: accountID, root: root) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Data(String(userID).utf8).write(to: directory.appendingPathComponent("user-id"),
                                               options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func lookup(chatID: Int64, userID: Int64? = nil, requireAvatar: Bool = true,
                       root: URL? = rootURL) -> (accountID: String, url: URL)? {
        guard let root, let accounts = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return nil }
        for account in accounts.sorted() {
            let directory = root.appendingPathComponent(account, isDirectory: true)
            if let userID {
                guard userID > 0,
                      let data = try? Data(contentsOf: directory.appendingPathComponent("user-id")),
                      String(data: data, encoding: .utf8) == String(userID) else { continue }
            }
            let url = directory.appendingPathComponent("\(chatID).jpg")
            // A verified receiver can use a generated avatar without a cached JPEG.
            if FileManager.default.fileExists(atPath: url.path) || (!requireAvatar && userID != nil) {
                return (account, url)
            }
        }
        return nil
    }

    /// TDLib chat id for a Telegram APNs payload (`from_id` user, `chat_id` basic group,
    /// `channel_id` supergroup/channel). Conversations take precedence over the sender.
    /// Secret chats (`encryption_id`) are never decorated.
    static func chatID(fromPushPayload payload: [AnyHashable: Any]) -> Int64? {
        func value(_ key: String) -> Int64? {
            guard let id = SystemNotifications.integer(SystemNotifications.pushField(key, in: payload)), id > 0 else { return nil }
            return id
        }
        if value("encryption_id") != nil { return nil }
        // Match TDLib: the conversation overrides the sender on group/channel pushes.
        if let channel = value("channel_id") { return -1_000_000_000_000 - channel }
        if let group = value("chat_id") { return -group }
        if let user = value("from_id") { return user }
        return nil
    }

    /// The notification service extension's whole job: find the chat in the push, attach
    /// the exported avatar and the account/chat ids used for tap routing. A missing
    /// photo falls back to initials, without borrowing another account's cache.
    static func decoratePush(_ original: UNNotificationContent, root: URL? = rootURL) -> UNNotificationContent {
        guard let chatID = chatID(fromPushPayload: original.userInfo),
              let userID = SystemNotifications.integer(SystemNotifications.pushField("user_id", in: original.userInfo)),
              let match = lookup(chatID: chatID, userID: userID, requireAvatar: false, root: root),
              let content = original.mutableCopy() as? UNMutableNotificationContent else { return original }
        content.userInfo["wegram_account_id"] = match.accountID
        content.userInfo["wegram_chat_id"] = NSNumber(value: chatID)
        if content.threadIdentifier.isEmpty { content.threadIdentifier = "\(match.accountID):\(chatID)" }
        if content.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let url = titleURL(chatID: chatID, accountID: match.accountID, root: root),
               let title = try? String(contentsOf: url, encoding: .utf8), !title.isEmpty {
                content.title = title
            } else {
                // Telegram's localization arguments put the conversation name first
                // for private/channel messages, and second for basic/supergroups.
                let rawKey = SystemNotifications.pushField("loc_key", in: original.userInfo) as? String ?? ""
                let key = rawKey.hasPrefix("PUSH_") ? String(rawKey.dropFirst(5)) : rawKey
                let arguments = SystemNotifications.pushField("loc_args", in: original.userInfo) as? [String] ?? []
                let index = key.hasPrefix("CHAT_") ? 1 : 0
                if arguments.indices.contains(index) { content.title = arguments[index] }
            }
        }
        return decorate(content, chatID: chatID, avatarData: try? Data(contentsOf: match.url))
    }

    /// Turns the notification into a communication notification carrying the chat avatar.
    /// Missing photos use initials, as Telegram does. Existing text is preserved.
    static func decorate(_ content: UNNotificationContent, chatID: Int64, avatarData: Data?) -> UNNotificationContent {
        guard let prepared = content.mutableCopy() as? UNMutableNotificationContent else { return content }
        if prepared.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prepared.title = chatID < 0 ? "群聊" : "联系人"
        }
        let imageData: Data?
        if let avatarData, UIImage(data: avatarData) != nil {
            imageData = avatarData
        } else {
            imageData = initialsAvatar(name: prepared.title, chatID: chatID)
        }
        guard let imageData else { return content }
        let intent = messageIntent(for: prepared, chatID: chatID, avatarData: imageData)
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        interaction.donate { error in
            if let error { NSLog("Wegram: 通知互动捐赠失败: %@", error.localizedDescription) }
        }
        do {
            let updated = try prepared.updating(from: intent)
            guard let result = updated.mutableCopy() as? UNMutableNotificationContent else { return content }
            result.attachments = content.attachments
            return result
        } catch {
            NSLog("Wegram: 通知头像装饰失败: %@", error.localizedDescription)
            return content
        }
    }

    private static func initialsAvatar(name: String, chatID: Int64) -> Data? {
        let size = CGSize(width: CGFloat(pixelSize), height: CGFloat(pixelSize))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let colors: [UIColor] = [.systemBlue, .systemTeal, .systemGreen, .systemOrange, .systemPurple, .systemIndigo]
        let color = colors[Int(UInt64(bitPattern: chatID) % UInt64(colors.count))]
        let initials = name.split(whereSeparator: { $0.isWhitespace }).prefix(2)
            .compactMap { $0.first.map(String.init) }.joined().uppercased()
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 64, weight: .medium), .foregroundColor: UIColor.white,
            ]
            let text = initials as NSString
            let bounds = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2),
                      withAttributes: attributes)
        }.pngData()
    }

    static func messageIntent(for content: UNNotificationContent, chatID: Int64, avatarData: Data) -> INSendMessageIntent {
        let image = INImage(imageData: avatarData)
        var name = PersonNameComponents()
        name.nickname = content.title
        let sender = INPerson(personHandle: INPersonHandle(value: "\(chatID)", type: .unknown),
                              nameComponents: name, displayName: content.title, image: image,
                              contactIdentifier: nil, customIdentifier: "\(chatID)", isMe: false,
                              suggestionType: .none)
        // Incoming messages infer the current user; a synthetic recipient can select
        // the wrong presentation. Only groups/channels have a group name and image.
        let groupName = chatID < 0 ? INSpeakableString(spokenPhrase: content.title) : nil
        let accountID = content.userInfo["wegram_account_id"] as? String
        let conversationID = accountID.map { "\($0):\(chatID)" } ?? "\(chatID)"
        let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText,
                                         content: content.body,
                                         speakableGroupName: groupName,
                                         conversationIdentifier: conversationID, serviceName: nil,
                                         sender: sender, attachments: nil)
        intent.setImage(image, forParameterNamed: \.sender)
        if groupName != nil { intent.setImage(image, forParameterNamed: \.speakableGroupName) }
        return intent
    }
}
