import SwiftUI
import UIKit

/// A parsed `tg://` or `https://t.me` deep link.
///
/// Telegram's own clients funnel every incoming link through a single resolver on the
/// server and then either open a chat, jump to a message, or confirm an invite. Keep the
/// entire URL for TDLib, including bot start, draft, topic and Mini App parameters.
enum DeepLink: Equatable {
    /// A Telegram URL of any kind; TDLib `getInternalLinkType` classifies it.
    case webLink(String)
    /// A private invite link (`t.me/+hash`, `t.me/joinchat/hash`, `tg://join?invite=`).
    case inviteLink(String)
    /// `tg://user?id=` — open a private chat with the user.
    case user(id: Int64)
    /// `tg://openmessage?chat_id=&message_id=` — jump to a message we already know.
    case message(chatID: Int64, messageID: Int64)

    static func parse(_ url: URL) -> DeepLink? {
        guard isTelegramURL(url), var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.fragment = nil
        switch url.scheme?.lowercased() {
        case "tg", "telegram", "wegram":
            components.scheme = "tg"
            guard let normalized = components.url else { return nil }
            return parseTelegramScheme(normalized)
        case "https", "http":
            // t.me/+<phone> and t.me/+<invite> share a prefix. TDLib distinguishes them.
            return components.url.map { .webLink($0.absoluteString) }
        default:
            return nil
        }
    }

    /// Shared by message taps and the browser, so aliases and username subdomains
    /// never bypass the Telegram resolver. The domain boundary rejects lookalikes.
    static func isTelegramURL(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "tg", "telegram", "wegram": return true
        case "http", "https":
            guard let host = url.host?.lowercased() else { return false }
            if ["t.me", "telegram.me", "telegram.dog", "www.t.me", "www.telegram.me", "www.telegram.dog"].contains(host) {
                return true
            }
            guard host.hasSuffix(".t.me") else { return false }
            let prefix = host.dropLast(".t.me".count)
            return !prefix.isEmpty && !prefix.contains(".")
        default: return false
        }
    }

    private static func parseTelegramScheme(_ url: URL) -> DeepLink? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String {
            items.first { $0.name == name }?.value ?? ""
        }
        // The URI form tg:user?id=… is valid too (without //).
        switch (url.host ?? url.path).lowercased() {
        case "user":
            guard let id = Int64(value("id")), id != 0 else { return nil }
            return .user(id: id)
        case "openmessage":
            guard let chatID = Int64(value("chat_id")), let messageID = Int64(value("message_id")),
                  chatID != 0, messageID != 0 else { return nil }
            return .message(chatID: chatID, messageID: messageID)
        default:
            return .webLink(url.absoluteString)
        }
    }
}

struct BotStartAction: Equatable {
    let botUserID: Int64
    let parameter: String
}

struct ChatBoostLinkRequest: Identifiable {
    let id = UUID()
    let url: String
    var chatID: Int64?
    var error: String?
}

/// Link resolution and manual navigation share the same boost screen and allocation flow.
struct ChatBoostLinkDestinationView: View {
    @Bindable var store: TelegramStore
    let requestID: UUID

    var body: some View {
        NavigationStack {
            if let request = store.chatBoostLinkRequest, request.id == requestID {
                if let chatID = request.chatID {
                    ChatBoostManagementView(store: store, chatID: chatID)
                } else {
                    VStack(spacing: 0) {
                        PageHeader(title: "助推")
                        VStack(spacing: 16) {
                            if let error = request.error {
                                Text(error).foregroundStyle(WeUIStyle.secondaryText).multilineTextAlignment(.center)
                                Button("重试") { store.resolveChatBoostLink(id: requestID) }
                                    .frame(minHeight: 44)
                            } else {
                                ProgressView("正在读取助推链接")
                            }
                        }
                        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(WeUIStyle.background)
                    }
                    .toolbar(.hidden, for: .navigationBar)
                }
            }
        }
        .onDisappear { store.dismissChatBoostLink(id: requestID) }
    }
}

/// The preview shown before joining a chat through an invite link.
struct InviteLinkPreview: Identifiable, Equatable {
    let id = UUID()
    let link: String
    let title: String
    let memberCount: Int
    let chatID: Int64
    let requiresApproval: Bool
}

/// The preview shown before adding a chat folder through an invite link.
struct ChatFolderInvitePreview: Identifiable, Equatable {
    let id = UUID()
    let link: String
    let title: String
    let iconName: String
    /// Non-zero when the account already owns this folder; the link then only adds chats.
    let folderID: Int32
    let missingChatIDs: [Int64]
    let addedChatIDs: [Int64]

    /// Every chat carried by the link, in TDLib order and without duplicates.
    var chatIDs: [Int64] {
        var seen = Set<Int64>()
        return (missingChatIDs + addedChatIDs).filter { seen.insert($0).inserted }
    }

    var chatCount: Int { chatIDs.count }
    var isExistingFolder: Bool { folderID != 0 }
}

/// A payload for the system share sheet (a message link, an invite link, …).
struct SharePayload: Identifiable {
    let id = UUID()
    let url: URL
}

/// Wraps `UIActivityViewController` so SwiftUI can present the system share sheet.
struct ActivityView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// WeChat-style confirmation sheet for a chat folder invite link.
struct ChatFolderInviteSheet: View {
    let preview: ChatFolderInvitePreview
    let onJoin: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "加入聊天文件夹",
                              actionTitle: preview.isExistingFolder ? "添加" : "加入",
                              action: onJoin)
            VStack(spacing: 10) {
                Image(systemName: FolderIcon.symbol(preview.iconName))
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(WeColors.green)
                    .frame(width: 72, height: 72)
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text(preview.title.isEmpty ? "聊天文件夹" : preview.title)
                    .font(.system(size: 18, weight: .semibold))
                    .multilineTextAlignment(.center)
                Text("\(preview.chatCount) 个聊天")
                    .font(.system(size: 14))
                    .foregroundStyle(WeUIStyle.secondaryText)
                Text(note)
                    .font(.system(size: 13))
                    .foregroundStyle(WeUIStyle.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            Spacer()
        }
        .background(WeUIStyle.background)
    }

    private var note: String {
        var lines = [preview.isExistingFolder
            ? "你已拥有该文件夹，确认后会将链接中的聊天添加到文件夹。"
            : "加入后，该文件夹会显示在聊天列表。"]
        if !preview.missingChatIDs.isEmpty {
            lines.append("链接中尚未加入的聊天会自动加入。")
        }
        return lines.joined(separator: "\n")
    }
}

/// WeChat-style confirmation sheet for an invite link (Telegram's "Join" dialog).
struct InviteLinkSheet: View {
    let preview: InviteLinkPreview
    let onJoin: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "加入群聊", actionTitle: "加入", action: onJoin)
            VStack(spacing: 10) {
                Image(systemName: "person.3.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(WeColors.green)
                    .frame(width: 72, height: 72)
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text(preview.title.isEmpty ? "Telegram 群组" : preview.title)
                    .font(.system(size: 18, weight: .semibold))
                    .multilineTextAlignment(.center)
                if preview.memberCount > 0 {
                    Text("\(preview.memberCount) 位成员")
                        .font(.system(size: 14))
                        .foregroundStyle(WeUIStyle.secondaryText)
                }
                if preview.requiresApproval {
                    Text("加入该群聊需要管理员批准")
                        .font(.system(size: 13))
                        .foregroundStyle(WeUIStyle.secondaryText)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            Spacer()
        }
        .background(WeUIStyle.background)
    }
}

