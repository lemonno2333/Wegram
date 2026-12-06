import SwiftUI

// Telegram: CreateChannelController / ChannelPermissionsController / ChannelBannedMemberController.
// WeChat: grouped form rows, selection checkmarks and switches (WeUI + SwiftUI-WeChat).
struct BannedMemberItem: Identifiable, Equatable {
    let peerID: Int64
    let isChat: Bool
    var id: String { "\(isChat ? "chat" : "user"):\(peerID)" }
    var sender: [String: Any] {
        isChat ? ["@type": "messageSenderChat", "chat_id": peerID]
            : ["@type": "messageSenderUser", "user_id": peerID]
    }
}

struct BannedMembersPage {
    var items: [BannedMemberItem] = []
    var nextOffset = 0
    var hasMore = true
    var isLoading = false
    var error: String?
    var generation = UUID()
}

enum SlowModeOptions {
    static let values = [0, 5, 10, 30, 60, 300, 900, 3600]
    static func title(_ seconds: Int) -> String {
        switch seconds {
        case 0: return "关闭"
        case 1..<60: return "\(seconds) 秒"
        case 60..<3600: return "\(seconds / 60) 分钟"
        default: return "\(seconds / 3600) 小时"
        }
    }
}

struct NewChannelSheet: View {
    @Bindable var store: TelegramStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var description = ""
    @State private var isCreating = false
    @State private var error: String?
    @State private var createdChatID: Int64?

    var body: some View {
        Group {
            if let chatID = createdChatID {
                ChannelAccessSheet(store: store, chatID: chatID, isNewChannel: true) {
                    store.requestedChatID = chatID
                    dismiss()
                }
            } else {
                VStack(spacing: 0) {
                    WeChatSheetHeader(title: "创建频道", cancelEnabled: !isCreating, actionTitle: isCreating ? "创建中…" : "下一步",
                                      actionEnabled: !isCreating && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      && title.count <= 128 && description.count <= 255) {
                        isCreating = true
                        error = nil
                        store.createChannel(title: title, description: description) { chatID, message in
                            isCreating = false
                            if let chatID { createdChatID = chatID }
                            else { error = message }
                        }
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            WeChatSectionHeader(title: "频道信息")
                            WeChatFormField(title: "名称", prompt: "输入频道名称", text: $title)
                            WeChatFormField(title: "简介", prompt: "介绍频道内容（可选）", text: $description, multiline: true)
                            Text("频道用于向订阅者发布消息。下一步可设置公开用户名或使用私人邀请链接。")
                                .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                            if title.count > 128 || description.count > 255 {
                                Text("名称最多 128 字，简介最多 255 字。")
                                    .font(.footnote).foregroundStyle(WeUIStyle.warning).padding(.horizontal, 16)
                            }
                            if let error { GroupSettingsError(text: error) }
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .disabled(isCreating)
                }
            }
        }
        .background(WeUIStyle.background)
        .interactiveDismissDisabled(isCreating)
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct ChannelAccessSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    var isNewChannel = false
    var onComplete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var isPublic = false
    @State private var username = ""
    @State private var isSaving = false
    @State private var error: String?
    @State private var initialized = false
    @State private var isLoading = false

    private var currentUsername: String {
        guard let groupID = store.chat(by: chatID)?.supergroupID else { return "" }
        guard let info = store.supergroupInfos[groupID] else { return "" }
        return info.editableUsername.isEmpty ? (info.usernames.first ?? "") : info.editableUsername
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "频道类型", leadingTitle: isNewChannel ? "稍后设置" : "取消",
                              cancelEnabled: !isSaving,
                              actionTitle: isLoading ? "加载中…" : (!initialized ? "重试" : (isSaving ? "保存中…" : "完成")),
                              actionEnabled: !isLoading && !isSaving && (!initialized || !isPublic || !username.isEmpty)) {
                if initialized { save() } else { load() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    WeChatSectionHeader(title: isNewChannel ? "频道已创建，选择加入方式" : "加入方式")
                    accessRow("公开频道", detail: "任何人都可以搜索并加入", selected: isPublic) { isPublic = true }
                    accessRow("私人频道", detail: "只能通过邀请链接加入", selected: !isPublic) { isPublic = false }
                    if isPublic {
                        WeChatSectionHeader(title: "公开链接")
                        WeChatFormField(title: "t.me/", prompt: "至少 5 位字母、数字或下划线", text: $username, identifier: true)
                        Text("用户名需以字母开头，长度为 5–32 位。保存时会向 Telegram 检查是否可用。")
                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                    } else {
                        WeChatSectionHeader(title: "邀请链接")
                        let link = store.supergroupFullInfo[chatID]?.object("invite_link").string("invite_link") ?? ""
                        if link.isEmpty {
                            Text("保存后可在频道管理的“邀请链接”中创建或分享链接。")
                                .font(.subheadline).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                        } else {
                            ShareLink(item: link) {
                                HStack {
                                    Text(link).lineLimit(2)
                                    Spacer(minLength: 8)
                                    Image(systemName: "square.and.arrow.up")
                                }
                                .foregroundStyle(WeUIStyle.link).padding(16)
                                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                                .background(WeUIStyle.surface)
                            }
                            .accessibilityLabel("分享频道邀请链接")
                        }
                    }
                    if let error { GroupSettingsError(text: error) }
                }
            }
            .disabled(isSaving || !initialized)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(WeUIStyle.background)
        .interactiveDismissDisabled(isSaving)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if !initialized { load() }
        }
        .onChange(of: currentUsername) { old, new in
            if username == old { username = new }
        }
    }

    private func load() {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        store.loadSupergroupInfo(in: chatID) { message in
            isLoading = false
            if let message { error = message; return }
            isPublic = store.chat(by: chatID)?.isPublicChat ?? false
            username = currentUsername
            initialized = true
            store.loadSupergroupFullInfo(in: chatID)
        }
    }

    private func accessRow(_ title: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.body).foregroundStyle(WeUIStyle.primaryText)
                    Text(detail).font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                }
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").foregroundStyle(WeUIStyle.brand).accessibilityHidden(true) }
            }
            .padding(16).frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
        }
        .buttonStyle(WeUICellButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        store.setChannelUsername(isPublic ? username : "", in: chatID) { message in
            isSaving = false
            if let message { error = message }
            else { onComplete?(); dismiss() }
        }
    }
}

struct GroupPermissionsSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @Environment(\.dismiss) private var dismiss
    @State private var permissions = ChatPermissions.all
    @State private var slowModeDelay = 0
    @State private var isSaving = false
    @State private var initialized = false
    @State private var error: String?
    @State private var isLoading = false

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "群成员权限", cancelEnabled: !isSaving,
                              actionTitle: isLoading ? "加载中…" : (!initialized ? "重试" : (isSaving ? "保存中…" : "保存")),
                              actionEnabled: !isLoading && !isSaving) {
                if initialized { save() } else { load() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    WeChatSectionHeader(title: "允许普通成员")
                    permission("发送文字消息", $permissions.canSendBasicMessages)
                    permission("发送照片", $permissions.canSendPhotos)
                    permission("发送视频", $permissions.canSendVideos)
                    permission("发送文件", $permissions.canSendDocuments)
                    permission("发送音乐", $permissions.canSendAudios)
                    permission("发送语音消息", $permissions.canSendVoiceNotes)
                    permission("发送圆形视频", $permissions.canSendVideoNotes)
                    permission("发送贴纸和 GIF", $permissions.canSendOtherMessages)
                    permission("发起投票", $permissions.canSendPolls)
                    permission("添加链接预览", $permissions.canAddLinkPreviews)
                    permission("添加表情回应", $permissions.canReactToMessages)
                    WeChatSectionHeader(title: "群组操作")
                    permission("邀请用户", $permissions.canInviteUsers)
                    permission("置顶消息", $permissions.canPinMessages)
                    permission("修改群信息", $permissions.canChangeInfo)
                    permission("编辑自己的成员标签", $permissions.canEditTag)
                    if store.chat(by: chatID)?.isForum == true {
                        permission("创建话题", $permissions.canCreateTopics)
                    }
                    if store.chat(by: chatID)?.supergroupID != nil {
                        WeChatSectionHeader(title: "慢速模式")
                        Picker("发言间隔", selection: $slowModeDelay) {
                            ForEach(SlowModeOptions.values, id: \.self) { seconds in
                                Text(SlowModeOptions.title(seconds)).tag(seconds)
                            }
                        }
                        .tint(WeUIStyle.link).padding(.horizontal, 16)
                        .frame(minHeight: 54).background(WeUIStyle.surface)
                        Text("普通成员每发送一条消息后，需要等待所设间隔才能再次发送。管理员不受限制。")
                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                    }
                    if let error { GroupSettingsError(text: error) }
                }
            }
            .disabled(isSaving || !initialized)
        }
        .background(WeUIStyle.background)
        .interactiveDismissDisabled(isSaving)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if !initialized { load() }
        }
    }

    private func load() {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        store.loadGroupPermissionSettings(in: chatID) { message in
            isLoading = false
            if let message { error = message; return }
            permissions = store.chat(by: chatID)?.defaultPermissions ?? .all
            slowModeDelay = store.supergroupFullInfo[chatID]?.int("slow_mode_delay") ?? 0
            initialized = true
        }
    }

    private func permission(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value)
            .tint(WeUIStyle.brand).font(.body).foregroundStyle(WeUIStyle.primaryText)
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 54)
            .background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        store.saveGroupPermissions(permissions, slowModeDelay: slowModeDelay, in: chatID) { message in
            isSaving = false
            if let message { error = message }
            else { dismiss() }
        }
    }
}

struct BannedMembersView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var selectedMember: BannedMemberItem?

    private var page: BannedMembersPage { store.bannedMemberPages[chatID] ?? BannedMembersPage() }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "已移除的成员")
            ScrollView {
                LazyVStack(spacing: 0) {
                    Text("解除封禁后，对方可以再次加入，但不会自动回到群组。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                    ForEach(page.items) { item in
                        let name = memberName(item)
                        Button { selectedMember = item } label: {
                            HStack(spacing: 12) {
                                Avatar(name: name, group: item.isChat, size: 40,
                                       photoPath: item.isChat ? store.chat(by: item.peerID)?.avatarPath : store.userAvatarPaths[item.peerID])
                                    .accessibilityHidden(true)
                                Text(name).font(.body).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 8)
                                if store.unbanningMembers.contains("\(chatID):\(item.id)") { ProgressView() }
                                else { Text("解除封禁").font(.subheadline).foregroundStyle(WeUIStyle.link) }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 60)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                        }
                        .disabled(page.isLoading || store.unbanningMembers.contains("\(chatID):\(item.id)"))
                    }
                    if page.isLoading { ProgressView().frame(maxWidth: .infinity, minHeight: 56) }
                    else if let error = page.error {
                        GroupSettingsError(text: error)
                        Button("重试") { store.loadBannedMembers(in: chatID, reset: page.items.isEmpty) }
                            .frame(minWidth: 80, minHeight: 44).foregroundStyle(WeUIStyle.link)
                    } else if page.items.isEmpty {
                        EmptyState(text: "没有被封禁的成员")
                    } else if page.hasMore {
                        Button("加载更多") { store.loadBannedMembers(in: chatID) }
                            .frame(maxWidth: .infinity, minHeight: 54).foregroundStyle(WeUIStyle.link)
                    }
                }
            }
            .background(WeUIStyle.background)
            .buttonStyle(WeUICellButtonStyle())
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadBannedMembers(in: chatID, reset: true) }
        .refreshable { store.loadBannedMembers(in: chatID, reset: true) }
        .confirmationDialog(selectedMember.map { "解除对“\(memberName($0))”的封禁？" } ?? "",
                            isPresented: Binding(get: { selectedMember != nil }, set: { if !$0 { selectedMember = nil } }),
                            titleVisibility: .visible) {
            if let item = selectedMember {
                Button("解除封禁") { store.unbanMember(item, in: chatID); selectedMember = nil }
            }
            Button("取消", role: .cancel) { selectedMember = nil }
        }
    }

    private func memberName(_ item: BannedMemberItem) -> String {
        item.isChat ? (store.chat(by: item.peerID)?.title ?? "频道 \(item.peerID)")
            : (store.userNames[item.peerID] ?? "用户 \(item.peerID)")
    }
}

struct GroupSettingsError: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(WeUIStyle.warning)
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .accessibilityAddTraits(.updatesFrequently)
    }
}
