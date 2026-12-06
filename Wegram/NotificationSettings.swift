// Notification settings adapted from Telegram-iOS: per-chat overrides, per-scope defaults,
// and global reaction notification rules, rendered with WeUI cell vocabulary.
// Wegram renders them with the WeUI cell vocabulary used across the app.

import SwiftUI

/// Telegram's mute-duration presets (chatNotificationSettings.mute_for, seconds).
private let muteDurationPresets: [(title: String, seconds: Int)] = [
    ("1 小时", 3_600),
    ("8 小时", 28_800),
    ("1 天", 86_400),
    ("1 周", 604_800),
    ("永久", Int(Int32.max)),
]

private func boolValue(_ dict: [String: Any], _ key: String, default def: Bool) -> Bool {
    if let value = dict[key] as? Bool { return value }
    return def
}

private func muteDurationTitle(_ seconds: Int) -> String {
    if seconds <= 0 { return "关闭" }
    if let preset = muteDurationPresets.first(where: { $0.seconds == seconds }) { return preset.title }
    if seconds >= Int(Int32.max) { return "永久" }
    return "自定义"
}

private func reactionNotificationSourceValue(_ raw: Any?) -> Int {
    switch (raw as? [String: Any])?.string("@type") {
    case "reactionNotificationSourceNone": return 0
    case "reactionNotificationSourceContacts": return 1
    case "reactionNotificationSourceAll": return 2
    default: return -1
    }
}

private func reactionNotificationSourceTitle(_ raw: Any?) -> String {
    switch reactionNotificationSourceValue(raw) {
    case 0: return "关闭"
    case 1: return "来自联系人"
    case 2: return "所有人"
    default: return "同步中"
    }
}

private func reactionNotificationSourceType(_ value: Int) -> String? {
    switch value {
    case 0: return "reactionNotificationSourceNone"
    case 1: return "reactionNotificationSourceContacts"
    case 2: return "reactionNotificationSourceAll"
    default: return nil
    }
}

private let reactionNotificationSourceOptions: [(title: String, value: Int)] = [
    ("关闭", 0), ("来自联系人", 1), ("所有人", 2)
]

/// The scope (private/group/channel) a chat's notification settings fall back to.
func notificationScope(for chat: ChatItem?) -> String {
    if chat?.isChannel == true { return "notificationSettingsScopeChannelChats" }
    if chat?.isGroup == true { return "notificationSettingsScopeGroupChats" }
    return "notificationSettingsScopePrivateChats"
}

/// Per-chat notification settings sheet, opened from the chat details "消息免打扰" row.
struct ChatNotificationSettingsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let scope: String
    @State private var activeSheet: ActiveSheet?

    private enum ActiveSheet: String, Identifiable {
        case messageSound, muteDuration, storyNotifications, storySound
        var id: String { rawValue }
    }

    private var settings: [String: Any] { store.notificationSettings(for: chatID) }
    private var scopeSettings: [String: Any] { store.scopeNotificationSettings(for: scope) }

    private func isDefault(_ key: String) -> Bool { settings[key] as? Bool ?? true }

    private func effectiveBool(_ useDefaultKey: String, _ valueKey: String, fallback: Bool) -> Bool {
        if isDefault(useDefaultKey) { return scopeSettings[valueKey] as? Bool ?? fallback }
        return settings[valueKey] as? Bool ?? fallback
    }

    private func effectiveInt(_ useDefaultKey: String, _ valueKey: String, fallback: Int) -> Int {
        if isDefault(useDefaultKey) { return (scopeSettings[valueKey] as? NSNumber)?.intValue ?? fallback }
        return (settings[valueKey] as? NSNumber)?.intValue ?? fallback
    }

    private func effectiveInt64(_ useDefaultKey: String, _ valueKey: String, fallback: Int64) -> Int64 {
        if isDefault(useDefaultKey) {
            return (scopeSettings[valueKey] as? NSNumber)?.int64Value ?? fallback
        }
        return (settings[valueKey] as? NSNumber)?.int64Value ?? fallback
    }

    private var muteSeconds: Int { effectiveInt("use_default_mute_for", "mute_for", fallback: 0) }
    private var notificationsEnabled: Bool { muteSeconds <= 0 }
    private var soundID: Int64 { effectiveInt64("use_default_sound", "sound_id", fallback: 0) }
    private var storySoundID: Int64 { effectiveInt64("use_default_story_sound", "story_sound_id", fallback: -1) }

    private var storyNotificationChoice: Int {
        if isDefault("use_default_mute_stories") { return -1 }
        return settings.bool("mute_stories") ? 0 : 1
    }

    private var soundTitle: String {
        if isDefault("use_default_sound") { return "默认" }
        if soundID == 0 { return "无" }
        return store.notificationSounds.first { $0.id == soundID }?.title ?? "默认"
    }

    private var storySoundTitle: String {
        if isDefault("use_default_story_sound") { return "跟随默认" }
        if storySoundID == 0 { return "无" }
        return store.notificationSounds.first { $0.id == storySoundID }?.title ?? "默认"
    }

    private var storyNotificationTitle: String {
        switch storyNotificationChoice {
        case -1: return "跟随默认"
        case 0: return "关闭"
        default: return "开启"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "消息通知", leadingTitle: "完成")
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatSectionHeader(title: "通知")
                    toggleRow("消息通知", isOn: notificationsEnabled) { on in
                        store.updateChatNotificationSettings(chatID) { settings in
                            settings["use_default_mute_for"] = false
                            settings["mute_for"] = on ? 0 : Int(Int32.max)
                        }
                    }
                    if notificationsEnabled {
                        Button { activeSheet = .messageSound } label: {
                            detailRow("声音", value: soundTitle)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        toggleRow("显示消息内容", isOn: effectiveBool("use_default_show_preview", "show_preview", fallback: true)) { on in
                            store.updateChatNotificationSettings(chatID) { settings in
                                settings["use_default_show_preview"] = false
                                settings["show_preview"] = on
                            }
                        }
                    } else {
                        Button { activeSheet = .muteDuration } label: {
                            detailRow("静音时长", value: muteDurationTitle(muteSeconds))
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    WeChatSectionHeader(title: "动态通知")
                    Button { activeSheet = .storyNotifications } label: {
                        detailRow("动态通知", value: storyNotificationTitle)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    Button { activeSheet = .storySound } label: {
                        detailRow("动态提示音", value: storySoundTitle)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    toggleRow("显示动态发布者", isOn: effectiveBool("use_default_show_story_poster", "show_story_poster", fallback: true)) { on in
                        store.updateChatNotificationSettings(chatID) { settings in
                            settings["use_default_show_story_poster"] = false
                            settings["show_story_poster"] = on
                        }
                    }

                    WeChatSectionHeader(title: "例外")
                    toggleRow("@我 时仍通知",
                              isOn: !effectiveBool("use_default_disable_mention_notifications",
                                                   "disable_mention_notifications", fallback: false)) { on in
                        store.updateChatNotificationSettings(chatID) { settings in
                            settings["use_default_disable_mention_notifications"] = false
                            settings["disable_mention_notifications"] = !on
                        }
                    }
                    toggleRow("置顶消息仍通知",
                              isOn: !effectiveBool("use_default_disable_pinned_message_notifications",
                                                   "disable_pinned_message_notifications", fallback: false)) { on in
                        store.updateChatNotificationSettings(chatID) { settings in
                            settings["use_default_disable_pinned_message_notifications"] = false
                            settings["disable_pinned_message_notifications"] = !on
                        }
                    }

                    Button {
                        store.resetChatNotificationSettings(chatID)
                    } label: {
                        Text("重置为默认")
                            .font(.system(size: 17))
                            .foregroundStyle(WeUIStyle.brand)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 56)
                            .background(WeUIStyle.surface)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    .padding(.top, 20)
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
        .onAppear {
            store.loadScopeNotificationSettings()
            store.loadNotificationSounds()
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .messageSound:
                NotificationSoundPicker(store: store, selectedID: soundID,
                                         useDefault: isDefault("use_default_sound"), defaultID: 0) { id, useDefault in
                    store.updateChatNotificationSettings(chatID) { settings in
                        settings["use_default_sound"] = useDefault
                        settings["sound_id"] = id
                    }
                }
            case .muteDuration:
                MuteDurationPicker(current: muteSeconds) { seconds in
                    store.updateChatNotificationSettings(chatID) { settings in
                        settings["use_default_mute_for"] = false
                        settings["mute_for"] = seconds
                    }
                }
            case .storyNotifications:
                NotificationOptionPicker(title: "动态通知", selectedValue: storyNotificationChoice,
                                         options: [("跟随默认", -1), ("开启", 1), ("关闭", 0)]) { choice in
                    store.updateChatNotificationSettings(chatID) { settings in
                        settings["use_default_mute_stories"] = choice == -1
                        if choice != -1 { settings["mute_stories"] = choice == 0 }
                    }
                }
            case .storySound:
                NotificationSoundPicker(store: store, selectedID: storySoundID,
                                         useDefault: isDefault("use_default_story_sound"), defaultID: 0) { id, useDefault in
                    store.updateChatNotificationSettings(chatID) { settings in
                        settings["use_default_story_sound"] = useDefault
                        settings["story_sound_id"] = id
                    }
                }
            }
        }
    }

    private func toggleRow(_ title: String, isOn: Bool, onChange: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: onChange)) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(WeUIStyle.primaryText)
        }
        .tint(WeColors.green)
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 16))
                .foregroundStyle(WeUIStyle.secondaryText)
            WeUIAccessory()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }
}

/// Default notification rules page (设置 → 通知), one row per scope.
struct NotificationSettingsView: View {
    @Bindable var store: TelegramStore

    private let scopes: [(title: String, scope: String)] = [
        ("私聊消息", "notificationSettingsScopePrivateChats"),
        ("群组消息", "notificationSettingsScopeGroupChats"),
        ("频道消息", "notificationSettingsScopeChannelChats"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "通知")
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatSectionHeader(title: "默认通知规则")
                    ForEach(scopes, id: \.scope) { item in
                        NavigationLink(destination: ScopeNotificationSettingsView(store: store, scope: item.scope)) {
                            HStack(spacing: 12) {
                                Text(item.title)
                                    .font(.system(size: 17))
                                    .foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                Text(scopeSummary(item.scope))
                                    .font(.system(size: 15))
                                    .foregroundStyle(WeUIStyle.secondaryText)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 54)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    WeChatSectionHeader(title: "互动通知")
                    NavigationLink(destination: ReactionNotificationSettingsView(store: store)) {
                        HStack(spacing: 12) {
                            Text("回应通知")
                                .font(.system(size: 17))
                                .foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            Text(store.reactionNotificationSettings.map {
                                reactionNotificationSourceTitle($0["message_reaction_source"])
                            } ?? "同步中")
                            .font(.system(size: 15))
                            .foregroundStyle(WeUIStyle.secondaryText)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    WeChatSectionHeader(title: "通知例外")
                    NavigationLink(destination: NotificationExceptionsView(store: store)) {
                        HStack(spacing: 12) {
                            Text("管理通知例外")
                                .font(.system(size: 17))
                                .foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    WeChatSectionHeader(title: "系统")
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "bell.badge")
                                .font(.system(size: 20)).foregroundStyle(.orange).frame(width: 24)
                            Text("系统通知设置")
                                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .background(WeUIStyle.surface)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                }
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadScopeNotificationSettings() }
    }

    private func scopeSummary(_ scope: String) -> String {
        let settings = store.scopeNotificationSettings(for: scope)
        let mute = settings.int("mute_for")
        if mute > 0 { return muteDurationTitle(mute) }
        return boolValue(settings, "show_preview", default: true) ? "开启" : "不显示内容"
    }
}

/// Global reaction, story-reaction, and poll-vote notification rules.
struct ReactionNotificationSettingsView: View {
    @Bindable var store: TelegramStore
    @State private var activeSheet: ActiveSheet?

    private enum ActiveSheet: String, Identifiable {
        case messageSource, storySource, pollVoteSource, sound
        var id: String { rawValue }
    }

    private var settings: [String: Any]? { store.reactionNotificationSettings }
    private var soundID: Int64 { settings?.int64("sound_id") ?? -1 }
    private var hasNotifications: Bool {
        guard let settings else { return false }
        return ["message_reaction_source", "story_reaction_source", "poll_vote_source"]
            .contains { reactionNotificationSourceValue(settings[$0]) != 0 }
    }

    private var soundTitle: String {
        if soundID == -1 { return "默认" }
        if soundID == 0 { return "无" }
        return store.notificationSounds.first { $0.id == soundID }?.title ?? "默认"
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "回应通知")
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let settings {
                        WeChatSectionHeader(title: "通知来源")
                        sourceRow("消息回应", key: "message_reaction_source", sheet: .messageSource)
                        sourceRow("动态回应", key: "story_reaction_source", sheet: .storySource)
                        sourceRow("投票通知", key: "poll_vote_source", sheet: .pollVoteSource)

                        if hasNotifications {
                            WeChatSectionHeader(title: "通知选项")
                            toggleRow("显示回应者和表情", isOn: settings.bool("show_preview")) { on in
                                store.updateReactionNotificationSettings { $0["show_preview"] = on }
                            }
                            Button { activeSheet = .sound } label: {
                                detailRow("声音", value: soundTitle)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                        }
                    } else {
                        HStack(spacing: 10) {
                            ProgressView().tint(WeColors.green)
                            Text("正在同步回应通知设置")
                                .font(.system(size: 15))
                                .foregroundStyle(WeUIStyle.secondaryText)
                        }
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(WeUIStyle.surface)
                    }
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadNotificationSounds() }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .messageSource:
                sourcePicker(title: "消息回应", key: "message_reaction_source")
            case .storySource:
                sourcePicker(title: "动态回应", key: "story_reaction_source")
            case .pollVoteSource:
                sourcePicker(title: "投票通知", key: "poll_vote_source")
            case .sound:
                NotificationSoundPicker(store: store, selectedID: soundID,
                                         useDefault: soundID == -1, defaultID: -1) { id, _ in
                    store.updateReactionNotificationSettings { $0["sound_id"] = id }
                }
            }
        }
    }

    private func sourceRow(_ title: String, key: String, sheet: ActiveSheet) -> some View {
        Button { activeSheet = sheet } label: {
            detailRow(title, value: reactionNotificationSourceTitle(settings?[key]))
        }
        .buttonStyle(WeUICellButtonStyle())
    }

    private func sourcePicker(title: String, key: String) -> some View {
        NotificationOptionPicker(title: title,
                                 selectedValue: reactionNotificationSourceValue(settings?[key]),
                                 options: reactionNotificationSourceOptions) { value in
            guard let source = reactionNotificationSourceType(value) else { return }
            store.updateReactionNotificationSettings { $0[key] = ["@type": source] }
        }
    }

    private func toggleRow(_ title: String, isOn: Bool, onChange: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: onChange)) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(WeUIStyle.primaryText)
        }
        .tint(WeColors.green)
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 16))
                .foregroundStyle(WeUIStyle.secondaryText)
            WeUIAccessory()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }
}

/// Central list of chats whose notification settings override their scope defaults.
struct NotificationExceptionsView: View {
    @Bindable var store: TelegramStore

    private var exceptionChats: [ChatItem] {
        store.notificationExceptionChatIDs.compactMap { store.chat(by: $0) }
    }

    private var groups: [(title: String, chats: [ChatItem])] {
        let chats = exceptionChats
        return [
            ("私聊", chats.filter { !$0.isGroup && !$0.isChannel }),
            ("群组", chats.filter { $0.isGroup }),
            ("频道", chats.filter(\.isChannel)),
        ].filter { !$0.chats.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "通知例外")
            ScrollView {
                LazyVStack(spacing: 0) {
                    if store.notificationExceptionsLoading {
                        statusRow {
                            ProgressView().tint(WeColors.green)
                            Text("正在加载通知例外")
                                .foregroundStyle(WeUIStyle.secondaryText)
                        }
                    }

                    if store.notificationExceptionsError != nil {
                        Button { store.loadNotificationExceptions() } label: {
                            statusRow {
                                Image(systemName: "arrow.clockwise")
                                    .foregroundStyle(WeColors.green)
                                Text("加载失败，点按重试")
                                    .foregroundStyle(WeUIStyle.secondaryText)
                            }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    ForEach(Array(groups.enumerated()), id: \.offset) { entry in
                        WeChatSectionHeader(title: entry.element.title)
                        ForEach(entry.element.chats) { chat in
                            NavigationLink(destination: ChatNotificationSettingsView(
                                store: store, chatID: chat.id, scope: notificationScope(for: chat))) {
                                HStack(spacing: 12) {
                                    Avatar(name: chat.title, group: chat.isGroup, size: 44,
                                           photoPath: chat.avatarPath, assetName: chat.avatarAssetName)
                                    Text(chat.title)
                                        .font(.system(size: 17))
                                        .foregroundStyle(WeUIStyle.primaryText)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16)
                                .frame(minHeight: 62)
                                .background(WeUIStyle.surface)
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 72) }
                            }
                            .buttonStyle(WeUICellButtonStyle())
                        }
                    }

                    if store.notificationExceptionChatIDs.isEmpty,
                       !store.notificationExceptionsLoading,
                       store.notificationExceptionsError == nil {
                        statusRow {
                            Text("暂无通知例外")
                                .foregroundStyle(WeUIStyle.secondaryText)
                        }
                    } else if !store.notificationExceptionChatIDs.isEmpty,
                              exceptionChats.count < store.notificationExceptionChatIDs.count {
                        statusRow {
                            ProgressView().tint(WeColors.green)
                            Text("正在加载会话信息")
                                .foregroundStyle(WeUIStyle.secondaryText)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadNotificationExceptions() }
    }

    private func statusRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10, content: content)
            .font(.system(size: 15))
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(WeUIStyle.surface)
    }
}

/// A single scope's default notification rules.
struct ScopeNotificationSettingsView: View {
    @Bindable var store: TelegramStore
    let scope: String
    @State private var activeSheet: ActiveSheet?

    private enum ActiveSheet: String, Identifiable {
        case messageSound, muteDuration, storyNotifications, storySound
        var id: String { rawValue }
    }

    private var settings: [String: Any] { store.scopeNotificationSettings(for: scope) }
    private var muteSeconds: Int { settings.int("mute_for") }
    private var notificationsEnabled: Bool { muteSeconds <= 0 }
    private var soundID: Int64 { settings.int64("sound_id") }

    private var soundTitle: String {
        if soundID == -1 { return "默认" }
        if soundID == 0 { return "无" }
        return store.notificationSounds.first { $0.id == soundID }?.title ?? "默认"
    }

    private var storySoundID: Int64 { settings.int64("story_sound_id") }
    private var storySoundTitle: String {
        if storySoundID == -1 { return "默认" }
        if storySoundID == 0 { return "无" }
        return store.notificationSounds.first { $0.id == storySoundID }?.title ?? "默认"
    }

    private var storyNotificationMode: Int {
        if boolValue(settings, "use_default_mute_stories", default: true) { return 2 }
        return boolValue(settings, "mute_stories", default: false) ? 0 : 1
    }

    private var storyNotificationTitle: String {
        switch storyNotificationMode {
        case 2: return "常看聊天"
        case 1: return "所有聊天"
        default: return "关闭"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "通知")
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatSectionHeader(title: "通知")
                    toggleRow("消息通知", isOn: notificationsEnabled) { on in
                        store.updateScopeNotificationSettings(scope) { settings in
                            settings["mute_for"] = on ? 0 : Int(Int32.max)
                        }
                    }
                    if notificationsEnabled {
                        Button { activeSheet = .messageSound } label: {
                            detailRow("声音", value: soundTitle)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        toggleRow("显示消息内容", isOn: boolValue(settings, "show_preview", default: true)) { on in
                            store.updateScopeNotificationSettings(scope) { settings in
                                settings["show_preview"] = on
                            }
                        }
                    } else {
                        Button { activeSheet = .muteDuration } label: {
                            detailRow("静音时长", value: muteDurationTitle(muteSeconds))
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    WeChatSectionHeader(title: "动态通知")
                    Button { activeSheet = .storyNotifications } label: {
                        detailRow("动态通知", value: storyNotificationTitle)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    Button { activeSheet = .storySound } label: {
                        detailRow("动态提示音", value: storySoundTitle)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    toggleRow("显示动态发布者", isOn: boolValue(settings, "show_story_poster", default: true)) { on in
                        store.updateScopeNotificationSettings(scope) { settings in
                            settings["show_story_poster"] = on
                        }
                    }

                    WeChatSectionHeader(title: "例外")
                    toggleRow("@我 时仍通知", isOn: !settings.bool("disable_mention_notifications")) { on in
                        store.updateScopeNotificationSettings(scope) { settings in
                            settings["disable_mention_notifications"] = !on
                        }
                    }
                    toggleRow("置顶消息仍通知", isOn: !settings.bool("disable_pinned_message_notifications")) { on in
                        store.updateScopeNotificationSettings(scope) { settings in
                            settings["disable_pinned_message_notifications"] = !on
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadNotificationSounds() }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .messageSound:
                NotificationSoundPicker(store: store, selectedID: soundID,
                                         useDefault: soundID == -1, defaultID: -1) { id, _ in
                    store.updateScopeNotificationSettings(scope) { settings in
                        settings["sound_id"] = id
                    }
                }
            case .muteDuration:
                MuteDurationPicker(current: muteSeconds) { seconds in
                    store.updateScopeNotificationSettings(scope) { settings in
                        settings["mute_for"] = seconds
                    }
                }
            case .storyNotifications:
                NotificationOptionPicker(title: "动态通知", selectedValue: storyNotificationMode,
                                         options: [("常看聊天", 2), ("所有聊天", 1), ("关闭", 0)]) { mode in
                    store.updateScopeNotificationSettings(scope) { settings in
                        settings["use_default_mute_stories"] = mode == 2
                        settings["mute_stories"] = mode == 0
                    }
                }
            case .storySound:
                NotificationSoundPicker(store: store, selectedID: storySoundID,
                                         useDefault: storySoundID == -1, defaultID: -1) { id, _ in
                    store.updateScopeNotificationSettings(scope) { settings in
                        settings["story_sound_id"] = id
                    }
                }
            }
        }
    }

    private func toggleRow(_ title: String, isOn: Bool, onChange: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: onChange)) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(WeUIStyle.primaryText)
        }
        .tint(WeColors.green)
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 16))
                .foregroundStyle(WeUIStyle.secondaryText)
            WeUIAccessory()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }
}

/// Sound chooser: Telegram's saved notification sounds plus a "默认" option.
private struct NotificationSoundPicker: View {
    @Bindable var store: TelegramStore
    let selectedID: Int64
    let useDefault: Bool
    let defaultID: Int64
    let onSelect: (Int64, Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "通知声音", leadingTitle: "完成")
            ScrollView {
                LazyVStack(spacing: 0) {
                    row(title: "默认", selected: useDefault) { onSelect(defaultID, true); dismiss() }
                    row(title: "无", selected: !useDefault && selectedID == 0) { onSelect(0, false); dismiss() }
                    ForEach(store.notificationSounds) { sound in
                        row(title: sound.title, selected: !useDefault && sound.id == selectedID) {
                            onSelect(sound.id, false); dismiss()
                        }
                    }
                    if store.notificationSounds.isEmpty {
                        EmptyState(text: "暂无已保存的通知声音")
                    }
                }
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
        .onAppear { store.loadNotificationSounds() }
    }

    private func row(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 17))
                    .foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(WeColors.green)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
        }
        .buttonStyle(WeUICellButtonStyle())
    }
}

private struct NotificationOptionPicker: View {
    let title: String
    let selectedValue: Int
    let options: [(title: String, value: Int)]
    let onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: title, leadingTitle: "完成")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.offset) { entry in
                        let option = entry.element
                        Button {
                            onSelect(option.value)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Text(option.title)
                                    .font(.system(size: 17))
                                    .foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                if option.value == selectedValue {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(WeColors.green)
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 54)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                }
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
    }
}

/// Mute-duration chooser shared by chat and scope notification settings.
private struct MuteDurationPicker: View {
    let current: Int
    let onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "静音时长", leadingTitle: "完成")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(muteDurationPresets, id: \.seconds) { preset in
                        Button {
                            onSelect(preset.seconds); dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Text(preset.title)
                                    .font(.system(size: 17))
                                    .foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                if preset.seconds == current {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(WeColors.green)
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 54)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                }
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
    }
}
