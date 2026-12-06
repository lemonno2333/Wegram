import SwiftUI

// Telegram's recent-actions protocol, presented with the app's existing WeUI cells.
enum AdminLogCategory: String, CaseIterable, Identifiable {
    case messageEdits = "message_edits", messageDeletions = "message_deletions", messagePins = "message_pins"
    case memberJoins = "member_joins", memberLeaves = "member_leaves", memberInvites = "member_invites"
    case memberPromotions = "member_promotions", memberRestrictions = "member_restrictions", memberTags = "member_tag_changes"
    case info = "info_changes", settings = "setting_changes", inviteLinks = "invite_link_changes"
    case videoChats = "video_chat_changes", forums = "forum_changes", subscriptions = "subscription_extensions"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .messageEdits: return "编辑消息"
        case .messageDeletions: return "删除消息"
        case .messagePins: return "置顶消息"
        case .memberJoins: return "成员加入"
        case .memberLeaves: return "成员退出"
        case .memberInvites: return "邀请成员"
        case .memberPromotions: return "管理员变更"
        case .memberRestrictions: return "成员限制"
        case .memberTags: return "成员标签与头衔"
        case .info: return "群组／频道信息"
        case .settings: return "设置变更"
        case .inviteLinks: return "邀请链接"
        case .videoChats: return "语音与视频聊天"
        case .forums: return "话题变更"
        case .subscriptions: return "订阅延期"
        }
    }
}

struct AdminLogFilter: Equatable {
    var categories = Set(AdminLogCategory.allCases)
    // An empty vector means all actors, including anonymous chat actors, per TDLib.
    var userIDs: Set<Int64> = []
    var isDefault: Bool { categories.count == AdminLogCategory.allCases.count && userIDs.isEmpty }
    var request: [String: Any] {
        var result: [String: Any] = ["@type": "chatEventLogFilters"]
        for category in AdminLogCategory.allCases { result[category.rawValue] = categories.contains(category) }
        return result
    }
}

enum AdminLogActor: Hashable {
    case user(Int64), chat(Int64), unknown
    init(_ raw: [String: Any]) {
        switch raw.string("@type") {
        case "messageSenderUser" where raw.int64("user_id") != 0: self = .user(raw.int64("user_id"))
        case "messageSenderChat" where raw.int64("chat_id") != 0: self = .chat(raw.int64("chat_id"))
        default: self = .unknown
        }
    }
}

struct AdminLogDetail: Equatable {
    let label: String
    let value: String
}

struct AdminLogEvent: Identifiable {
    let id: Int64
    let date: Date
    let actor: AdminLogActor
    let action: [String: Any]
    var type: String { action.string("@type") }

    init?(_ raw: [String: Any]) {
        guard raw.int64("id") != 0, !raw.object("action").string("@type").isEmpty else { return nil }
        id = raw.int64("id")
        date = Date(timeIntervalSince1970: TimeInterval(raw.int64("date")))
        actor = AdminLogActor(raw.object("member_id"))
        action = raw.object("action")
    }

    var title: String {
        switch type {
        case "chatEventMessageEdited": return "编辑了消息"
        case "chatEventMessageDeleted": return "删除了消息"
        case "chatEventMessagePinned": return "置顶了消息"
        case "chatEventMessageUnpinned": return "取消了消息置顶"
        case "chatEventPollStopped": return "停止了投票"
        case "chatEventMemberJoined": return "加入了群组"
        case "chatEventMemberJoinedByInviteLink": return "通过邀请链接加入"
        case "chatEventMemberJoinedByRequest": return "入群申请获批"
        case "chatEventMemberInvited": return "邀请了成员"
        case "chatEventMemberLeft": return "退出了群组"
        case "chatEventMemberPromoted": return "变更了管理员身份"
        case "chatEventMemberRestricted": return "变更了成员限制"
        case "chatEventMemberTagChanged": return "修改了成员标签／头衔"
        case "chatEventMemberSubscriptionExtended": return "延长了成员订阅"
        case "chatEventAvailableReactionsChanged": return "修改了可用回应"
        case "chatEventBackgroundChanged": return "修改了聊天背景"
        case "chatEventDescriptionChanged": return "修改了简介"
        case "chatEventEmojiStatusChanged": return "修改了表情状态"
        case "chatEventLinkedChatChanged": return "修改了关联聊天"
        case "chatEventLocationChanged": return "修改了位置"
        case "chatEventMessageAutoDeleteTimeChanged": return "修改了消息自动删除时间"
        case "chatEventPermissionsChanged": return "修改了成员权限"
        case "chatEventPhotoChanged": return "修改了头像"
        case "chatEventSlowModeDelayChanged": return "修改了慢速模式"
        case "chatEventStickerSetChanged": return "修改了群组贴纸包"
        case "chatEventCustomEmojiStickerSetChanged": return "修改了自定义表情包"
        case "chatEventTitleChanged": return "修改了名称"
        case "chatEventUsernameChanged": return "修改了公开用户名"
        case "chatEventActiveUsernamesChanged": return "修改了可用用户名"
        case "chatEventAccentColorChanged": return "修改了名称颜色"
        case "chatEventProfileAccentColorChanged": return "修改了资料颜色"
        case "chatEventHasProtectedContentToggled": return "修改了内容保护"
        case "chatEventInvitesToggled": return "修改了成员邀请权限"
        case "chatEventIsAllHistoryAvailableToggled": return "修改了历史消息可见性"
        case "chatEventHasAggressiveAntiSpamEnabledToggled": return "修改了强化反垃圾设置"
        case "chatEventSignMessagesToggled": return "修改了消息签名"
        case "chatEventShowMessageSenderToggled": return "修改了发送者显示设置"
        case "chatEventAutomaticTranslationToggled": return "修改了自动翻译"
        case "chatEventInviteLinkEdited": return "编辑了邀请链接"
        case "chatEventInviteLinkRevoked": return "撤销了邀请链接"
        case "chatEventInviteLinkDeleted": return "删除了邀请链接"
        case "chatEventVideoChatCreated": return "开启了语音／视频聊天"
        case "chatEventVideoChatEnded": return "结束了语音／视频聊天"
        case "chatEventVideoChatMuteNewParticipantsToggled": return "修改了新参与者静音设置"
        case "chatEventVideoChatParticipantIsMutedToggled": return "修改了参与者静音状态"
        case "chatEventVideoChatParticipantVolumeLevelChanged": return "调整了参与者音量"
        case "chatEventIsForumToggled": return "修改了话题模式"
        case "chatEventForumTopicCreated": return "创建了话题"
        case "chatEventForumTopicEdited": return "编辑了话题"
        case "chatEventForumTopicToggleIsClosed": return action.object("topic_info").bool("is_closed") ? "关闭了话题" : "重新开放了话题"
        case "chatEventForumTopicToggleIsHidden": return action.object("topic_info").bool("is_hidden") ? "隐藏了默认话题" : "显示了默认话题"
        case "chatEventForumTopicDeleted": return "删除了话题"
        case "chatEventForumTopicPinned": return "修改了置顶话题"
        default: return "执行了管理操作"
        }
    }

    // Only non-deletion actions offer navigation, and even these are revalidated with getMessage.
    var messageReference: MessageReference? {
        let key: String
        switch type {
        case "chatEventMessageEdited": key = "new_message"
        case "chatEventMessagePinned", "chatEventMessageUnpinned", "chatEventPollStopped": key = "message"
        default: return nil
        }
        let message = action.object(key)
        guard message.int64("id") != 0, message.int64("chat_id") != 0 else { return nil }
        return MessageReference(chatID: message.int64("chat_id"), messageID: message.int64("id"))
    }

    var referencedActors: Set<AdminLogActor> {
        var actors: Set<AdminLogActor> = [actor]
        for key in ["user_id", "approver_user_id"] where action.int64(key) != 0 { actors.insert(.user(action.int64(key))) }
        for key in ["member_id", "participant_id"] { actors.insert(AdminLogActor(action.object(key))) }
        for key in ["message", "old_message", "new_message"] { actors.insert(AdminLogActor(action.object(key).object("sender_id"))) }
        for key in ["old_linked_chat_id", "new_linked_chat_id"] where action.int64(key) != 0 { actors.insert(.chat(action.int64(key))) }
        actors.remove(.unknown)
        return actors
    }

    func details(name: (AdminLogActor) -> String) -> [AdminLogDetail] {
        let a = action
        var result: [AdminLogDetail] = []
        func add(_ label: String, _ value: String) { result.append(AdminLogDetail(label: label, value: value.isEmpty ? "未设置" : value)) }
        func change(_ old: String, _ new: String, _ render: (Any?) -> String = AdminLogEvent.text) {
            add("修改前", render(a[old])); add("修改后", render(a[new]))
        }
        func sender(_ key: String) { add("相关成员", name(AdminLogActor(a.object(key)))) }
        func message(_ key: String) -> String {
            let raw = a.object(key)
            guard let item = MessageItem.parse(raw) else { return "消息内容不可用" }
            let content = item.previewText.isEmpty ? "[消息]" : item.previewText
            return "\(name(AdminLogActor(raw.object("sender_id")))) · \(Self.dateText(raw.int64("date")))\n\(content)"
        }
        switch type {
        case "chatEventMessageEdited":
            add("编辑前", message("old_message")); add("编辑后", message("new_message"))
        case "chatEventMessageDeleted", "chatEventMessagePinned", "chatEventMessageUnpinned", "chatEventPollStopped":
            add(type == "chatEventMessageDeleted" ? "已删除的消息" : "消息记录", message("message"))
        case "chatEventMemberJoined": add("加入方式", "直接加入")
        case "chatEventMemberLeft": add("成员", name(actor))
        case "chatEventMemberJoinedByInviteLink", "chatEventMemberJoinedByRequest":
            add("邀请链接", Self.invite(a["invite_link"]))
            if type == "chatEventMemberJoinedByRequest" { add("批准人", name(.user(a.int64("approver_user_id")))) }
            if a.bool("via_chat_folder_invite_link") { add("加入方式", "聊天文件夹邀请链接") }
        case "chatEventMemberInvited":
            add("受邀成员", name(.user(a.int64("user_id")))); add("成员状态", Self.status(a["status"]))
        case "chatEventMemberPromoted", "chatEventMemberRestricted", "chatEventMemberSubscriptionExtended":
            if type == "chatEventMemberRestricted" { sender("member_id") }
            else { add("相关成员", name(.user(a.int64("user_id")))) }
            change("old_status", "new_status", Self.status)
        case "chatEventMemberTagChanged":
            add("相关成员", name(.user(a.int64("user_id")))); change("old_tag", "new_tag")
        case "chatEventDescriptionChanged": change("old_description", "new_description")
        case "chatEventTitleChanged": change("old_title", "new_title")
        case "chatEventUsernameChanged": change("old_username", "new_username")
        case "chatEventActiveUsernamesChanged": change("old_usernames", "new_usernames")
        case "chatEventPermissionsChanged": change("old_permissions", "new_permissions", Self.permissions)
        case "chatEventMessageAutoDeleteTimeChanged": change("old_message_auto_delete_time", "new_message_auto_delete_time", Self.interval)
        case "chatEventSlowModeDelayChanged": change("old_slow_mode_delay", "new_slow_mode_delay", Self.interval)
        case "chatEventLinkedChatChanged":
            for (label, key) in [("修改前", "old_linked_chat_id"), ("修改后", "new_linked_chat_id")] {
                add(label, a.int64(key) == 0 ? "未关联" : name(.chat(a.int64(key))))
            }
        case "chatEventAvailableReactionsChanged": change("old_available_reactions", "new_available_reactions", Self.reactions)
        case "chatEventBackgroundChanged": change("old_background", "new_background", Self.background)
        case "chatEventLocationChanged": change("old_location", "new_location", Self.location)
        case "chatEventPhotoChanged": change("old_photo", "new_photo", Self.photo)
        case "chatEventEmojiStatusChanged": change("old_emoji_status", "new_emoji_status", Self.emojiStatus)
        case "chatEventStickerSetChanged", "chatEventCustomEmojiStickerSetChanged":
            change("old_sticker_set_id", "new_sticker_set_id", Self.identifier)
        case "chatEventAccentColorChanged", "chatEventProfileAccentColorChanged":
            let prefix = type == "chatEventProfileAccentColorChanged" ? "profile_" : ""
            for (label, key) in [("修改前", "old_"), ("修改后", "new_")] {
                let color = a.int("\(key)\(prefix)accent_color_id")
                add(label, "颜色：\(color < 0 ? "默认" : String(color))\n背景表情：\(Self.identifier(a["\(key)\(prefix)background_custom_emoji_id"]))")
            }
        case "chatEventInviteLinkEdited": change("old_invite_link", "new_invite_link", Self.invite)
        case "chatEventInviteLinkRevoked", "chatEventInviteLinkDeleted": add("邀请链接", Self.invite(a["invite_link"]))
        case "chatEventVideoChatCreated", "chatEventVideoChatEnded": add("通话编号", Self.identifier(a["group_call_id"]))
        case "chatEventVideoChatParticipantIsMutedToggled":
            sender("participant_id"); add("静音", a.bool("is_muted") ? "已开启" : "已关闭")
        case "chatEventVideoChatParticipantVolumeLevelChanged":
            sender("participant_id"); add("音量", String(format: "%.2f%%", Double(a.int("volume_level")) / 100))
        case "chatEventForumTopicEdited", "chatEventForumTopicPinned": change("old_topic_info", "new_topic_info", Self.topic)
        case "chatEventForumTopicCreated", "chatEventForumTopicDeleted", "chatEventForumTopicToggleIsClosed", "chatEventForumTopicToggleIsHidden":
            add("话题", Self.topic(a["topic_info"]))
        default:
            let switches: [String: (String, String)] = [
                "chatEventHasProtectedContentToggled": ("内容保护", "has_protected_content"),
                "chatEventInvitesToggled": ("允许成员邀请", "can_invite_users"),
                "chatEventIsAllHistoryAvailableToggled": ("新成员可见历史消息", "is_all_history_available"),
                "chatEventHasAggressiveAntiSpamEnabledToggled": ("强化反垃圾", "has_aggressive_anti_spam_enabled"),
                "chatEventSignMessagesToggled": ("消息签名", "sign_messages"),
                "chatEventShowMessageSenderToggled": ("显示发送者", "show_message_sender"),
                "chatEventAutomaticTranslationToggled": ("自动翻译", "has_automatic_translation"),
                "chatEventVideoChatMuteNewParticipantsToggled": ("新参与者默认静音", "mute_new_participants"),
                "chatEventIsForumToggled": ("话题模式", "is_forum")]
            if let (label, key) = switches[type] { add(label, a.bool(key) ? "已开启" : "已关闭") }
            else { add("事件类型", type); add("详情", "此操作暂不支持详细显示，请使用 Telegram 官方客户端查看。") }
        }
        return result
    }

    private static func text(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let texts = value as? [String] { return texts.joined(separator: "\n") }
        return (value as? NSNumber)?.stringValue ?? "未设置"
    }
    private static func identifier(_ value: Any?) -> String { let value = text(value); return value == "0" ? "未设置" : value }
    private static func interval(_ value: Any?) -> String {
        let seconds = (value as? NSNumber)?.intValue ?? 0
        if seconds == 0 { return "已关闭" }
        if seconds % 86400 == 0 { return "\(seconds / 86400) 天" }
        if seconds % 3600 == 0 { return "\(seconds / 3600) 小时" }
        if seconds % 60 == 0 { return "\(seconds / 60) 分钟" }
        return "\(seconds) 秒"
    }
    private static func dateText(_ seconds: Int64) -> String {
        seconds > 0 ? Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(date: .abbreviated, time: .shortened) : "不限期"
    }
    private static let permissionLabels: [(String, String)] = [
        ("can_send_basic_messages", "发送消息"), ("can_send_audios", "发送音乐"), ("can_send_documents", "发送文件"),
        ("can_send_photos", "发送图片"), ("can_send_videos", "发送视频"), ("can_send_video_notes", "发送视频消息"),
        ("can_send_voice_notes", "发送语音"), ("can_send_polls", "发送投票"), ("can_send_other_messages", "发送贴纸与 GIF"),
        ("can_add_link_previews", "链接预览"), ("can_react_to_messages", "回应消息"), ("can_edit_tag", "编辑成员标签"),
        ("can_change_info", "修改信息"), ("can_invite_users", "邀请成员"), ("can_pin_messages", "置顶消息"),
        ("can_create_topics", "创建话题"), ("can_manage_chat", "管理聊天"), ("can_post_messages", "发布消息"),
        ("can_edit_messages", "编辑消息"), ("can_delete_messages", "删除消息"), ("can_restrict_members", "限制成员"),
        ("can_manage_topics", "管理话题"), ("can_promote_members", "添加管理员"), ("can_manage_video_chats", "管理通话"),
        ("can_post_stories", "发布动态"), ("can_edit_stories", "编辑动态"), ("can_delete_stories", "删除动态"),
        ("can_manage_direct_messages", "管理频道私信"), ("can_manage_tags", "管理成员标签"),
        ("can_send_welcome_messages", "发送欢迎消息"), ("is_anonymous", "匿名身份")]
    private static func permissions(_ value: Any?) -> String {
        let raw = value as? [String: Any] ?? [:]
        let lines = permissionLabels.compactMap { key, label -> String? in
            guard let flag = raw[key] as? Bool else { return nil }
            return "\(label)：\(flag ? "允许" : "不允许")"
        }
        return lines.isEmpty ? "权限信息不可用" : lines.joined(separator: "\n")
    }
    private static func status(_ value: Any?) -> String {
        let raw = value as? [String: Any] ?? [:]
        switch raw.string("@type") {
        case "chatMemberStatusCreator": return "群主／频道所有者\n匿名：\(raw.bool("is_anonymous") ? "是" : "否")\n仍在群内：\(raw.bool("is_member") ? "是" : "否")"
        case "chatMemberStatusAdministrator": return "管理员\n\(permissions(raw["rights"]))"
        case "chatMemberStatusMember": return "普通成员\n订阅到期：\(dateText(raw.int64("member_until_date")))"
        case "chatMemberStatusRestricted": return "受限成员\n仍在群内：\(raw.bool("is_member") ? "是" : "否")\n限制截止：\(dateText(raw.int64("restricted_until_date")))\n\(permissions(raw["permissions"]))"
        case "chatMemberStatusBanned": return "已封禁\n封禁截止：\(dateText(raw.int64("banned_until_date")))"
        case "chatMemberStatusLeft": return "已退出"
        default: return "成员状态不可用"
        }
    }
    private static func invite(_ value: Any?) -> String {
        let raw = value as? [String: Any] ?? [:]
        guard !raw.isEmpty else { return "无邀请链接" }
        var lines = [raw.string("name"), raw.string("invite_link")].filter { !$0.isEmpty }
        lines += ["到期：\(dateText(raw.int64("expiration_date")))", "人数上限：\(raw.int("member_limit") == 0 ? "不限" : String(raw.int("member_limit")))",
                  "需要批准：\(raw.bool("creates_join_request") ? "是" : "否")", "已撤销：\(raw.bool("is_revoked") ? "是" : "否")"]
        if let pricing = raw["subscription_pricing"] as? [String: Any] {
            lines.append("订阅：每 \(interval(pricing["period"])) \(pricing.int64("star_count")) Stars")
        }
        return lines.joined(separator: "\n")
    }
    private static func topic(_ value: Any?) -> String {
        let raw = value as? [String: Any] ?? [:]
        guard !raw.isEmpty else { return "无话题" }
        let icon = raw.object("icon")
        return "\(raw.string("name"))\n话题编号：\(raw.int64("forum_topic_id"))\n状态：\(raw.bool("is_closed") ? "已关闭" : "开放中")\(raw.bool("is_hidden") ? " · 已隐藏" : "")\n图标：\(identifier(icon["custom_emoji_id"])) · 颜色：\(icon.int("color"))"
    }
    private static func reactions(_ value: Any?) -> String {
        let raw = value as? [String: Any] ?? [:]
        if raw.string("@type") == "chatAvailableReactionsAll" { return "全部回应\n每条消息最多 \(raw.int("max_reaction_count")) 种" }
        let reactions = raw.array("reactions").compactMap { value -> String? in
            guard let value = value as? [String: Any] else { return nil }
            switch value.string("@type") {
            case "reactionTypeEmoji": return value.string("emoji")
            case "reactionTypeCustomEmoji": return "自定义表情 \(value.int64("custom_emoji_id"))"
            case "reactionTypePaid": return "付费回应"
            default: return "其他回应"
            }
        }
        return reactions.isEmpty ? "不允许回应" : reactions.joined(separator: "、") + "\n每条消息最多 \(raw.int("max_reaction_count")) 种"
    }
    private static func photo(_ value: Any?) -> String {
        let raw = value as? [String: Any] ?? [:]
        return raw.isEmpty ? "未设置头像" : "头像编号：\(raw.int64("id"))\n设置时间：\(dateText(raw.int64("added_date")))"
    }
    private static func location(_ value: Any?) -> String {
        let raw = value as? [String: Any] ?? [:]
        guard !raw.isEmpty else { return "未设置位置" }
        let location = raw.object("location")
        return "\(raw.string("address"))\n\(location["latitude"] as? Double ?? 0), \(location["longitude"] as? Double ?? 0)"
    }
    private static func emojiStatus(_ value: Any?) -> String {
        let raw = value as? [String: Any] ?? [:]
        guard !raw.isEmpty else { return "未设置" }
        let type = raw.object("type")
        if type.string("@type") == "emojiStatusTypeCustomEmoji" {
            return "自定义表情：\(identifier(type["custom_emoji_id"]))\n到期：\(dateText(raw.int64("expiration_date")))"
        }
        return "礼物表情：\(type.string("gift_title"))\n编号：\(identifier(type["upgraded_gift_id"]))\n到期：\(dateText(raw.int64("expiration_date")))"
    }
    private static func background(_ value: Any?) -> String {
        let raw = value as? [String: Any] ?? [:]
        guard !raw.isEmpty else { return "默认背景" }
        let background = raw.object("background"), type = background.object("type")
        let label: String
        switch type.string("@type") {
        case "backgroundTypeWallpaper": label = "壁纸"
        case "backgroundTypePattern": label = "图案"
        case "backgroundTypeFill": label = "纯色／渐变"
        case "backgroundTypeChatTheme": label = "聊天主题 \(type.string("theme_name"))"
        default: label = "聊天背景"
        }
        let fill = type.object("fill")
        let colors = ["color", "top_color", "bottom_color"].compactMap { key -> String? in
            (fill[key] as? NSNumber).map { String(format: "#%06X", $0.intValue) }
        } + (fill["colors"] as? [Int] ?? []).map { String(format: "#%06X", $0) }
        return [label, background.string("name"), "编号：\(background.int64("id"))", colors.joined(separator: "、"), "模糊：\(type.bool("is_blurred") ? "开启" : "关闭") · 动态：\(type.bool("is_moving") ? "开启" : "关闭")", "图案强度：\(type.int("intensity")) · 反色：\(type.bool("is_inverted") ? "是" : "否")", "深色模式调暗：\(raw.int("dark_theme_dimming"))%"].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct AdminLogPage {
    var events: [AdminLogEvent] = []
    var query = ""
    var filter = AdminLogFilter()
    var loading = false
    var loaded = false
    var hasMore = false
    var cursor: Int64 = 0
    var error: String?
}

struct AdminEventLogView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var query = ""
    @State private var showFilters = false
    private var page: AdminLogPage { store.adminLogPages[chatID] ?? AdminLogPage() }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "最近操作", trailingSymbol: store.canViewAdminLog(in: chatID) ? "line.3.horizontal.decrease" : nil, trailingLabel: "筛选操作") { showFilters = true }
            if store.canViewAdminLog(in: chatID) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(WeUIStyle.tertiaryText)
                    TextField("搜索操作记录", text: $query).submitLabel(.search).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(WeUIStyle.tertiaryText).accessibilityLabel("清空搜索")
                    }
                }.padding(.horizontal, 12).frame(minHeight: 40)
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 6))
                    .padding(.horizontal, 16).padding(.top, 10)
                HStack {
                    Text("最近 48 小时")
                    Spacer()
                    if !page.filter.isDefault { Text("已筛选").foregroundStyle(WeColors.green) }
                }.font(.system(size: 13)).foregroundStyle(WeUIStyle.tertiaryText)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(page.events) { event in
                            NavigationLink {
                                AdminEventDetailView(store: store, chatID: chatID, event: event)
                            } label: { eventRow(event) }.buttonStyle(WeUICellButtonStyle())
                        }
                        if page.loading {
                            ProgressView().padding(28).frame(maxWidth: .infinity)
                        } else if let error = page.error {
                            Text(error).font(.system(size: 14)).foregroundStyle(WeUIStyle.warning).padding(16)
                            Button("重试") { store.loadAdminLog(in: chatID, more: !page.events.isEmpty) }
                                .foregroundStyle(WeUIStyle.link).padding(16)
                        } else if page.events.isEmpty {
                            EmptyState(text: query.isEmpty && page.filter.isDefault ? "最近 48 小时内暂无操作" : "没有符合条件的操作记录")
                                .padding(.top, 48)
                        } else if page.hasMore {
                            Button("加载更多") { store.loadAdminLog(in: chatID, more: true) }
                                .foregroundStyle(WeUIStyle.link).frame(maxWidth: .infinity, minHeight: 52)
                        }
                    }
                }.scrollDismissesKeyboard(.interactively)
                    .refreshable { store.loadAdminLog(in: chatID) }
            } else {
                EmptyState(text: "仅群组／频道管理员可查看最近操作").padding(.top, 60)
                Spacer()
            }
        }.background(WeUIStyle.background).toolbar(.hidden, for: .navigationBar)
            .onAppear {
                query = page.query
                #if DEBUG
                if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-WegramPreviewAdminQuery"),
                   ProcessInfo.processInfo.arguments.indices.contains(index + 1) { query = ProcessInfo.processInfo.arguments[index + 1] }
                #endif
                if store.canViewAdminLog(in: chatID) { store.loadChatAdministrators(in: chatID) }
            }
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if normalized != page.query || (!page.loaded && !page.loading && page.error == nil) {
                    store.loadAdminLog(in: chatID, query: query)
                }
            }
            .sheet(isPresented: $showFilters) {
                AdminLogFilterSheet(store: store, chatID: chatID, initial: page.filter) { filter in
                    store.loadAdminLog(in: chatID, query: query, filter: filter)
                }
            }
    }

    private func eventRow(_ event: AdminLogEvent) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(name: store.adminLogActorName(event.actor), group: false, size: 40)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(store.adminLogActorName(event.actor)).font(.system(size: 16, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(event.date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()))
                        .font(.system(size: 12)).foregroundStyle(WeUIStyle.tertiaryText)
                }
                Text(event.title).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                if let detail = event.details(name: store.adminLogActorName).last {
                    Text(detail.value).font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText).lineLimit(2)
                }
            }
            WeUIAccessory().padding(.top, 16)
        }.foregroundStyle(WeUIStyle.primaryText).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(WeUIStyle.surface).overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
    }
}

struct AdminEventDetailView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let event: AdminLogEvent
    @State private var locating = false
    @State private var locateError: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "操作详情")
            if store.canViewAdminLog(in: chatID) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(event.title).font(.system(size: 22, weight: .medium))
                            Text(store.adminLogActorName(event.actor)).font(.system(size: 16)).foregroundStyle(WeUIStyle.link)
                            Text(event.date.formatted(date: .abbreviated, time: .standard))
                                .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
                        let details = event.details(name: store.adminLogActorName)
                        ForEach(details.indices, id: \.self) { index in
                            WeChatSectionHeader(title: details[index].label)
                            Text(details[index].value).font(.system(size: 16)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(16).background(WeUIStyle.surface)
                        }
                        Text("此处显示操作发生时的历史记录。")
                            .font(.system(size: 13)).foregroundStyle(WeUIStyle.tertiaryText).padding(16)
                        if event.messageReference != nil {
                            Button {
                                locating = true; locateError = nil
                                store.openAdminLogMessage(event, in: chatID) { error in locating = false; locateError = error }
                            } label: {
                                HStack {
                                    Text("查看当前消息")
                                    if locating { ProgressView() }
                                }.font(.system(size: 17)).frame(maxWidth: .infinity, minHeight: 56)
                            }.disabled(locating).foregroundStyle(WeUIStyle.link).background(WeUIStyle.surface)
                        }
                        if let locateError { Text(locateError).font(.system(size: 14)).foregroundStyle(WeUIStyle.warning).padding(16) }
                    }.padding(.bottom, 24)
                }
            } else {
                EmptyState(text: "已无权限查看最近操作").padding(.top, 60); Spacer()
            }
        }.background(WeUIStyle.background).toolbar(.hidden, for: .navigationBar)
    }
}

struct AdminLogFilterSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let apply: (AdminLogFilter) -> Void
    @State private var filter: AdminLogFilter
    @State private var allActors: Bool
    @Environment(\.dismiss) private var dismiss

    init(store: TelegramStore, chatID: Int64, initial: AdminLogFilter, apply: @escaping (AdminLogFilter) -> Void) {
        self.store = store; self.chatID = chatID; self.apply = apply
        _filter = State(initialValue: initial); _allActors = State(initialValue: initial.userIDs.isEmpty)
    }
    private var valid: Bool { !filter.categories.isEmpty && (allActors || !filter.userIDs.isEmpty) && store.canViewAdminLog(in: chatID) }
    private var actorIDs: [Int64] { Set((store.chatAdministrators[chatID] ?? []).map(\.userID)).union(filter.userIDs).sorted() }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "筛选操作", actionTitle: "完成", actionEnabled: valid) {
                var value = filter
                if allActors { value.userIDs = [] }
                apply(value); dismiss()
            }
            ScrollView {
                VStack(spacing: 0) {
                    WeChatSectionHeader(title: "操作类型")
                    toggle("全部操作", selected: filter.categories.count == AdminLogCategory.allCases.count) {
                        filter.categories = filter.categories.count == AdminLogCategory.allCases.count ? [] : Set(AdminLogCategory.allCases)
                    }
                    ForEach(AdminLogCategory.allCases) { category in
                        toggle(category.title, selected: filter.categories.contains(category)) {
                            if !filter.categories.insert(category).inserted { filter.categories.remove(category) }
                        }
                    }
                    WeChatSectionHeader(title: "操作人")
                    toggle("全部操作人", selected: allActors) { allActors.toggle() }
                    ForEach(actorIDs, id: \.self) { id in
                        toggle(store.adminLogActorName(.user(id)), selected: allActors || filter.userIDs.contains(id)) {
                            if allActors { allActors = false; filter.userIDs = Set(actorIDs).subtracting([id]) }
                            else if !filter.userIDs.insert(id).inserted { filter.userIDs.remove(id) }
                        }
                    }
                    Text("全部操作人包含普通成员及匿名身份。指定操作人时仅显示所选用户的记录。")
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.tertiaryText).padding(16)
                }
            }
        }.background(WeUIStyle.background)
    }
    private func toggle(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22)).foregroundStyle(selected ? WeColors.green : WeUIStyle.tertiaryText)
            }.padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
        }.buttonStyle(WeUICellButtonStyle()).accessibilityValue(selected ? "已选择" : "未选择")
    }
}
