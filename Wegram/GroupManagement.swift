// Group / channel management, adapted from Telegram-iOS's group/channel info and
// edit controllers: title & description editing, invite links, administrators and
// the paginated member list. Wegram renders it with the WeUI cell vocabulary.

import SwiftUI
import UIKit

/// Group / channel management page, opened from the chat details for groups and channels.
struct GroupManagementView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let chat: ChatItem?
    @Environment(\.dismiss) private var dismiss
    @State private var editingTitle = false
    @State private var editingDescription = false
    @State private var creatingLink = false
    @State private var titleDraft = ""
    @State private var descriptionDraft = ""
    @State private var linkName = ""
    @State private var linkLimit = ""
    @State private var linkApproval = false
    @State private var confirmLeave = false
    @State private var showJoinRequests = false
    @State private var showInviteMembers = false
    @State private var showPermissions = false
    @State private var showChannelAccess = false

    private var currentChat: ChatItem? { store.chat(by: chatID) ?? chat }
    private var canRestrictMembers: Bool {
        currentChat?.rights.isOwner == true || currentChat?.rights.canRestrictMembers == true
    }

    private var isChannel: Bool { currentChat?.isChannel == true }
    private var fullInfo: [String: Any] { store.supergroupFullInfo[chatID] ?? [:] }
    private var description: String { fullInfo.string("description") }
    private var primaryLink: String { fullInfo.object("invite_link").string("invite_link") }
    private var memberCount: Int { store.groupMemberTotal[chatID] ?? fullInfo.int("member_count") }
    private var links: [ChatInviteLinkItem] { store.chatInviteLinks[chatID] ?? [] }
    private var canViewStatistics: Bool { fullInfo.bool("can_get_statistics") }
    private var canChangeInfo: Bool { currentChat?.canChangeInfo ?? false }
    private var canInviteUsers: Bool { currentChat?.canInviteUsers ?? false }
    private var canReviewJoinRequests: Bool {
        guard let rights = chat?.rights else { return false }
        return (rights.isAdmin || rights.isOwner) && rights.canInviteUsers
    }
    private var pendingJoinRequestCount: Int {
        store.chat(by: chatID)?.pendingJoinRequestCount ?? chat?.pendingJoinRequestCount ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: isChannel ? "频道管理" : "群组管理")
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatSectionHeader(title: isChannel ? "频道信息" : "群组信息")
                    if canChangeInfo {
                        Button {
                            titleDraft = chat?.title ?? ""
                            editingTitle = true
                        } label: {
                            detailRow("名称", value: chat?.title ?? "")
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        Button {
                            descriptionDraft = description
                            editingDescription = true
                        } label: {
                            detailRow("简介", value: description.isEmpty ? "未设置" : description)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    if isChannel && currentChat?.rights.isOwner == true {
                        Button { showChannelAccess = true } label: {
                            detailRow("频道类型", value: currentChat?.isPublicChat == true ? "公开频道" : "私人频道")
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if isChannel && currentChat?.rights.isOwner == true {
                        NavigationLink(destination: ChannelDirectSettingsView(store: store, chatID: chatID)) {
                            detailRow("频道私信", value: store.directInfo(in: chatID)?.hasDirect == true ? "已开启" : "未开启")
                        }.buttonStyle(WeUICellButtonStyle())
                    }
                    if !isChannel && canRestrictMembers {
                        Button { showPermissions = true } label: {
                            detailRow("群成员权限", value: "")
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    if currentChat?.supergroupID != nil && (store.canManageDiscussion(in: chatID) || fullInfo.int64("linked_chat_id") != 0) {
                        NavigationLink(destination: DiscussionGroupView(store: store, chatID: chatID)) {
                            detailRow(isChannel ? "讨论组" : "关联频道", value: fullInfo.int64("linked_chat_id") == 0 ? "未关联" : "已关联")
                        }.buttonStyle(WeUICellButtonStyle())
                    }

                    if store.canViewAdminLog(in: chatID) {
                        WeChatSectionHeader(title: "管理记录")
                        NavigationLink(destination: AdminEventLogView(store: store, chatID: chatID)) {
                            HStack(spacing: 12) {
                                Image(systemName: "clock.arrow.circlepath").font(.system(size: 20))
                                    .foregroundStyle(WeColors.green).frame(width: 24)
                                Text("最近操作").font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }.padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                        }.buttonStyle(WeUICellButtonStyle())
                    }

                    if canInviteUsers {
                        WeChatSectionHeader(title: "邀请链接")
                        if !primaryLink.isEmpty {
                            Button {
                                UIPasteboard.general.string = primaryLink
                                store.errorMessage = "已复制邀请链接"
                            } label: {
                                detailRow("主链接", value: primaryLink)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            ShareLink(item: primaryLink) {
                                HStack(spacing: 12) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 20)).foregroundStyle(WeColors.green).frame(width: 24)
                                    Text("分享邀请链接")
                                        .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                            }
                        }
                        Button {
                            linkName = ""; linkLimit = ""; linkApproval = false
                            creatingLink = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "link.badge.plus")
                                    .font(.system(size: 20)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text("创建新链接")
                                    .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        ForEach(links.filter { $0.link != primaryLink }) { link in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(link.name.isEmpty ? link.link : link.name)
                                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                                Text(linkSubtitle(link))
                                    .font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16).padding(.vertical, 10).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                            .contextMenu {
                                Button("复制链接", systemImage: "doc.on.doc") { UIPasteboard.general.string = link.link }
                                Button("撤销链接", systemImage: "trash", role: .destructive) {
                                    store.revokeChatInviteLink(in: chatID, link: link.link)
                                }
                            }
                        }
                    }

                    WeChatSectionHeader(title: "管理员")
                    ForEach(store.chatAdministrators[chatID] ?? []) { admin in
                        HStack(spacing: 12) {
                            Avatar(name: store.userNames[admin.userID] ?? "管理员", group: false, size: 40,
                                   photoPath: store.userAvatarPaths[admin.userID])
                            Text(store.userNames[admin.userID] ?? "管理员")
                                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                .lineLimit(1)
                            if !admin.customTitle.isEmpty {
                                WeUITagLabel(text: admin.customTitle, tone: .orange)
                            }
                            Spacer(minLength: 0)
                            if admin.isOwner {
                                WeUITagLabel(text: "群主", tone: .orange)
                            }
                        }
                        .padding(.horizontal, 16).frame(minHeight: 60).background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                    }
                    if (store.chatAdministrators[chatID] ?? []).isEmpty {
                        Text("暂无管理员信息")
                            .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16).background(WeUIStyle.surface)
                    }

                    WeChatSectionHeader(title: "成员")
                    if canInviteUsers {
                        Button { showInviteMembers = true } label: { detailRow("邀请成员", value: "") }
                            .buttonStyle(WeUICellButtonStyle())
                    }
                    if canRestrictMembers && currentChat?.supergroupID != nil {
                        NavigationLink(destination: BannedMembersView(store: store, chatID: chatID)) {
                            detailRow("已移除的成员", value: fullInfo.int("banned_count") > 0 ? "\(fullInfo.int("banned_count"))" : "")
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    NavigationLink(destination: MemberListView(store: store, chatID: chatID)) {
                        HStack(spacing: 12) {
                            Image(systemName: "person.2")
                                .font(.system(size: 20)).foregroundStyle(WeColors.green).frame(width: 24)
                            Text("查看全部成员")
                                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            Text(memberCount > 0 ? "\(memberCount)" : "")
                                .font(.system(size: 15)).foregroundStyle(WeUIStyle.secondaryText)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    if canReviewJoinRequests {
                        Button {
                            showJoinRequests = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.badge.plus")
                                    .font(.system(size: 20)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text("入群申请")
                                    .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                if pendingJoinRequestCount > 0 {
                                    Text("\(pendingJoinRequestCount)")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .frame(minHeight: 18)
                                        .background(WeUIStyle.warning, in: Capsule())
                                }
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    if canViewStatistics {
                        WeChatSectionHeader(title: "统计")
                        NavigationLink(destination: ChatStatisticsView(store: store, chatID: chatID, chat: chat)) {
                            HStack(spacing: 12) {
                                Image(systemName: "chart.bar.xaxis")
                                    .font(.system(size: 20)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text("查看统计")
                                    .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    // 社区（Telegram Communities）依赖 TDLib 尚未暴露的 messageCommunity 相关能力，保留入口指向官方客户端。
                    WeChatSectionHeader(title: "社区")
                    Button { store.showOfficialClientHint("创建或管理社区") } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.3.sequence")
                                .font(.system(size: 20)).foregroundStyle(WeColors.green).frame(width: 24)
                            Text("社区").font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    // Stars 收益只属于聊天所有者；TDLib 对其他管理员返回错误，这里直接隐藏。
                    if currentChat?.rights.isOwner == true,
                       currentChat?.isChannel == true || currentChat?.supergroupID != nil {
                        WeChatSectionHeader(title: "收益")
                        NavigationLink(destination: StarRevenueView(store: store, chatID: chatID,
                                                                    chatTitle: currentChat?.title ?? "")) {
                            HStack(spacing: 12) {
                                Image(systemName: "star.circle")
                                    .font(.system(size: 20)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text("Stars 收益")
                                    .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    Button(role: .destructive) {
                        confirmLeave = true
                    } label: {
                        Text(isChannel ? "退出频道" : "退出群组")
                            .font(.system(size: 17)).foregroundStyle(WeUIStyle.warning)
                            .frame(maxWidth: .infinity).frame(minHeight: 56).background(WeUIStyle.surface)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    .padding(.top, 20)
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.loadChatAdministrators(in: chatID)
            store.loadSupergroupFullInfo(in: chatID)
            store.loadSupergroupInfo(in: chatID)
            store.loadChatInviteLinks(in: chatID)
            store.requestGroupMembers(in: chatID)
        }
        .confirmationDialog(isChannel ? "退出该频道？" : "退出该群组？", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("退出", role: .destructive) { store.leaveChat(chatID); dismiss() }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $showJoinRequests) {
            NavigationStack {
                JoinRequestsView(store: store, chatID: chatID)
            }
        }
        .sheet(isPresented: $showInviteMembers) { InviteChatMemberSheet(store: store, chatID: chatID) }
        .sheet(isPresented: $showPermissions) { GroupPermissionsSheet(store: store, chatID: chatID) }
        .sheet(isPresented: $showChannelAccess) { ChannelAccessSheet(store: store, chatID: chatID) }
        .sheet(isPresented: $editingTitle) {
            EditTextSheet(title: "修改名称", placeholder: "输入名称", text: $titleDraft,
                          actionTitle: "保存", enabled: !titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                store.setChatTitle(titleDraft, in: chatID)
            }
        }
        .sheet(isPresented: $editingDescription) {
            EditTextSheet(title: "修改简介", placeholder: "输入简介", text: $descriptionDraft, multiline: true,
                          actionTitle: "保存", enabled: true) {
                store.setChatDescription(descriptionDraft, in: chatID)
            }
        }
        .sheet(isPresented: $creatingLink) {
            VStack(spacing: 0) {
                WeChatSheetHeader(title: "创建邀请链接", actionTitle: "创建") {
                    store.createChatInviteLink(in: chatID, name: linkName,
                                               memberLimit: Int(linkLimit) ?? 0, createsJoinRequest: linkApproval)
                    creatingLink = false
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        WeChatFormField(title: "名称", prompt: "链接名称（可选）", text: $linkName)
                        WeChatFormField(title: "人数上限", prompt: "0 表示不限", text: $linkLimit, identifier: true)
                        Toggle("需要管理员批准", isOn: $linkApproval)
                            .tint(WeColors.green)
                            .font(.system(size: 17))
                            .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(WeUIStyle.background)
        }
    }

    private func linkSubtitle(_ link: ChatInviteLinkItem) -> String {
        var parts: [String] = []
        parts.append("\(link.memberCount) 人加入")
        if link.memberLimit > 0 { parts.append("上限 \(link.memberLimit)") }
        if link.createsJoinRequest { parts.append("需批准") }
        if link.isPrimary { parts.append("主链接") }
        return parts.joined(separator: " · ")
    }

    private func detailRow(_ title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 15)).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }
}

/// Paginated supergroup / group member list.
struct MemberListView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var selectedMember: Int64?

    private var members: [Int64] { store.groupMemberIDs[chatID] ?? [] }
    private var total: Int { store.groupMemberTotal[chatID] ?? members.count }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "成员")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(members, id: \.self) { userID in
                        Button {
                            store.loadChatMemberStatus(chatID: chatID, userID: userID)
                            selectedMember = userID
                        } label: {
                            memberRow(userID)
                        }
                    }
                    if members.count < total {
                        Button("加载更多成员") { store.loadMoreGroupMembers(in: chatID) }
                            .font(.system(size: 15)).foregroundStyle(WeColors.green)
                            .frame(maxWidth: .infinity).padding(.vertical, 16)
                    }
                    if members.isEmpty { EmptyState(text: "暂无群成员") }
                }
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.requestGroupMembers(in: chatID) }
        .sheet(isPresented: Binding(get: { selectedMember != nil },
                                    set: { if !$0 { selectedMember = nil } })) {
            if let userID = selectedMember {
                MemberActionSheet(store: store, chatID: chatID, userID: userID,
                                  chat: store.chats.first { $0.id == chatID })
            }
        }
    }

    private func memberRow(_ userID: Int64) -> some View {
        HStack(spacing: 12) {
            Avatar(name: store.userNames[userID] ?? "用户", group: false, size: 40,
                   photoPath: store.userAvatarPaths[userID])
            Text(store.userNames[userID] ?? "用户 \(userID)")
                .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
            Spacer(minLength: 0)
            if let rank = store.memberRank(for: chatID, userID: userID), !rank.title.isEmpty {
                WeUITagLabel(text: rank.title, tone: rank.isAdmin ? .orange : .black)
            }
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 60).background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
    }
}

/// A member's action sheet: promote/demote, mute/restore, remove/unban, message.
/// Mirrors Telegram-iOS's member context actions with WeUI cells.
struct MemberActionSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let userID: Int64
    let chat: ChatItem?
    @Environment(\.dismiss) private var dismiss
    @State private var editingRights = false
    @State private var confirmRemove = false
    @State private var confirmBan = false
    @State private var rightsDraft = ChatRights.promotedDefault
    @State private var customTitle = ""
    @State private var editingTag = false

    private var status: ChatMemberStatusItem? { store.chatMemberStatus(chatID: chatID, userID: userID) }
    private var myRights: ChatRights { chat?.rights ?? ChatRights() }
    private var isMe: Bool { userID == store.myUserID }
    private var isOwner: Bool { status?.isOwner == true }
    private var isAdmin: Bool { status?.isAdmin == true }
    private var isBanned: Bool { status?.isBanned == true }
    private var isRestricted: Bool { status?.isRestricted == true }
    private var canManage: Bool { myRights.canPromoteMembers || myRights.canRestrictMembers }
    /// Current tag: chatMember.tag (administrator custom title) with the rank cache as fallback.
    private var currentTag: String { store.memberTag(chatID: chatID, userID: userID) }
    /// Members may change their own tag when chat.permissions.can_edit_tag allows it;
    /// changing somebody else's tag needs the can_manage_tags administrator right.
    private var canEditTag: Bool { chat?.canEditTag(of: userID, myUserID: store.myUserID) == true }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "成员")
            ScrollView {
                LazyVStack(spacing: 0) {
                    header
                    if !isMe {
                        Button {
                            dismiss()
                            store.createChat(with: userID)
                        } label: { WeChatMenuRow(symbol: "message", title: "发消息") }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if canEditTag {
                        WeChatSectionHeader(title: "头衔")
                        Button { editingTag = true } label: {
                            WeChatMenuRow(symbol: "tag",
                                          title: isMe ? (currentTag.isEmpty ? "设置我的头衔" : "修改我的头衔")
                                                      : (currentTag.isEmpty ? "设置头衔" : "修改头衔"))
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if canManage && !isOwner && !isMe {
                        WeChatSectionHeader(title: "管理")
                        if myRights.canPromoteMembers {
                            Button {
                                rightsDraft = status?.rights ?? .promotedDefault
                                customTitle = status?.customTitle ?? ""
                                editingRights = true
                            } label: {
                                WeChatMenuRow(symbol: isAdmin ? "person.badge.minus" : "person.badge.plus",
                                              title: isAdmin ? "编辑管理员权限" : "设为管理员")
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            if isAdmin {
                                Button { store.demoteMember(chatID: chatID, userID: userID) } label: {
                                    WeChatMenuRow(symbol: "arrow.down.circle", title: "撤销管理员")
                                }
                                .buttonStyle(WeUICellButtonStyle())
                            }
                        }
                        if myRights.canRestrictMembers && !isAdmin {
                            Button {
                                store.setMemberRestricted(chatID: chatID, userID: userID, restricted: !isRestricted)
                            } label: {
                                WeChatMenuRow(symbol: isRestricted ? "mic" : "mic.slash",
                                              title: isRestricted ? "解除禁言" : "禁言")
                            }
                            .buttonStyle(WeUICellButtonStyle())
                        }
                        if myRights.canRestrictMembers {
                            Button(role: .destructive) {
                                if isBanned { store.setMemberBanned(chatID: chatID, userID: userID, banned: false) }
                                else { confirmRemove = true }
                            } label: {
                                WeChatMenuRow(symbol: isBanned ? "arrow.uturn.backward" : "person.badge.minus",
                                              title: isBanned ? "解除封禁" : "移出群组")
                            }
                            .buttonStyle(WeUICellButtonStyle())
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .onAppear { store.loadChatMemberStatus(chatID: chatID, userID: userID) }
        .confirmationDialog("将该成员移出群组？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("移出群组", role: .destructive) { store.setMemberBanned(chatID: chatID, userID: userID, banned: true); dismiss() }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $editingRights) {
            AdminRightsSheet(store: store, chatID: chatID, userID: userID, isChannel: chat?.isChannel == true,
                             rights: $rightsDraft, customTitle: $customTitle)
        }
        .sheet(isPresented: $editingTag) {
            MemberTagSheet(store: store, chatID: chatID, userID: userID, initialTag: currentTag)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Avatar(name: store.userNames[userID] ?? "用户", group: false, size: 52,
                   photoPath: store.userAvatarPaths[userID])
            VStack(alignment: .leading, spacing: 3) {
                Text(store.userNames[userID] ?? "用户 \(userID)")
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                if isOwner || isAdmin {
                    WeUITagLabel(text: rankLabel, tone: .orange)
                } else if !currentTag.isEmpty {
                    WeUITagLabel(text: currentTag, tone: .black)
                } else {
                    Text(rankLabel)
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).frame(minHeight: 76).background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
    }

    private var rankLabel: String {
        if isOwner { return currentTag.isEmpty ? "群主" : currentTag }
        if isAdmin { return currentTag.isEmpty ? "管理员" : currentTag }
        if isBanned { return "已移出" }
        if isRestricted { return "已禁言" }
        return currentTag.isEmpty ? "成员" : currentTag
    }
}

/// Administrator-rights editor (setChatMemberStatus → chatMemberStatusAdministrator).
struct AdminRightsSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let userID: Int64
    let isChannel: Bool
    @Binding var rights: ChatRights
    @Binding var customTitle: String
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var saveError: String?

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "管理员权限", actionTitle: saving ? "保存中…" : "保存", actionEnabled: !saving) {
                saving = true
                saveError = nil
                store.promoteMember(chatID: chatID, userID: userID, rights: rights, customTitle: customTitle) { error in
                    saving = false
                    saveError = error
                    if error == nil { dismiss() }
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let saveError { Text(saveError).foregroundStyle(WeUIStyle.warning).padding() }
                    WeChatSectionHeader(title: "头衔")
                    WeChatFormField(title: "自定义头衔", prompt: "留空则显示「管理员」", text: $customTitle)
                    WeChatSectionHeader(title: "权限")
                    toggle("管理聊天", "canManageChat")
                    toggle("修改群信息", "canChangeInfo")
                    if isChannel {
                        toggle("发布消息", "canPostMessages")
                        toggle("编辑消息", "canEditMessages")
                        toggle("管理频道私信", "canManageDirectMessages")
                    }
                    toggle("删除消息", "canDeleteMessages")
                    toggle("邀请用户", "canInviteUsers")
                    toggle("封禁成员", "canRestrictMembers")
                    toggle("置顶消息", "canPinMessages")
                    if !isChannel { toggle("管理话题", "canManageTopics") }
                    if !isChannel { toggle("管理头衔", "canManageTags") }
                    toggle("添加管理员", "canPromoteMembers")
                    toggle("管理视频聊天", "canManageVideoChats")
                    toggle("匿名", "isAnonymous")
                }
                .padding(.bottom, 24)
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .background(WeUIStyle.background)
        }
    }

    private func toggle(_ title: String, _ key: String) -> some View {
        Toggle(title, isOn: binding(key))
            .tint(WeColors.green)
            .font(.system(size: 17))
            .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    private func binding(_ key: String) -> Binding<Bool> {
        Binding(
            get: {
                switch key {
                case "canManageChat": return rights.canManageChat
                case "canChangeInfo": return rights.canChangeInfo
                case "canPostMessages": return rights.canPostMessages
                case "canEditMessages": return rights.canEditMessages
                case "canDeleteMessages": return rights.canDeleteMessages
                case "canInviteUsers": return rights.canInviteUsers
                case "canRestrictMembers": return rights.canRestrictMembers
                case "canPinMessages": return rights.canPinMessages
                case "canManageTopics": return rights.canManageTopics
                case "canManageTags": return rights.canManageTags
                case "canManageDirectMessages": return rights.canManageDirectMessages
                case "canPromoteMembers": return rights.canPromoteMembers
                case "canManageVideoChats": return rights.canManageVideoChats
                case "isAnonymous": return rights.isAnonymous
                default: return false
                }
            },
            set: { value in
                switch key {
                case "canManageChat": rights.canManageChat = value
                case "canChangeInfo": rights.canChangeInfo = value
                case "canPostMessages": rights.canPostMessages = value
                case "canEditMessages": rights.canEditMessages = value
                case "canDeleteMessages": rights.canDeleteMessages = value
                case "canInviteUsers": rights.canInviteUsers = value
                case "canRestrictMembers": rights.canRestrictMembers = value
                case "canPinMessages": rights.canPinMessages = value
                case "canManageTopics": rights.canManageTopics = value
                case "canManageTags": rights.canManageTags = value
                case "canManageDirectMessages": rights.canManageDirectMessages = value
                case "canPromoteMembers": rights.canPromoteMembers = value
                case "canManageVideoChats": rights.canManageVideoChats = value
                case "isAnonymous": rights.isAnonymous = value
                default: break
                }
            })
    }
}

/// Edits one member's tag (setChatMemberTag). Telegram lets members change their own
/// tag when chat.permissions.can_edit_tag is set, and administrators with the
/// can_manage_tags right change anybody's tag; tags are 0-16 characters without emoji.
struct MemberTagSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let userID: Int64
    @State private var tag: String
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var saveError: String?

    init(store: TelegramStore, chatID: Int64, userID: Int64, initialTag: String) {
        self.store = store
        self.chatID = chatID
        self.userID = userID
        _tag = State(initialValue: initialTag)
    }

    private var trimmedTag: String { tag.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// TDLib rejects emoji in tags with TAG_INVALID; digits/letters stay valid (ASCII).
    private var containsEmoji: Bool {
        tag.unicodeScalars.contains(where: { scalar in
            scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && !scalar.isASCII)
        })
    }
    private var isValid: Bool { trimmedTag.count <= 16 && !containsEmoji }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: userID == store.myUserID ? "我的头衔" : "设置头衔",
                              actionTitle: saving ? "保存中…" : "保存", actionEnabled: isValid && !saving) {
                saving = true
                saveError = nil
                store.setChatMemberTag(chatID: chatID, userID: userID, tag: trimmedTag) { error in
                    saving = false
                    saveError = error
                    if error == nil { dismiss() }
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let saveError { Text(saveError).foregroundStyle(WeUIStyle.warning).padding() }
                    WeChatSectionHeader(title: "头衔")
                    WeChatFormField(title: "头衔", prompt: "最多 16 个字符", text: $tag)
                    VStack(alignment: .leading, spacing: 6) {
                        if containsEmoji {
                            Text("头衔不支持表情符号").foregroundStyle(WeUIStyle.warning)
                        } else if trimmedTag.count > 16 {
                            Text("头衔最多 16 个字符").foregroundStyle(WeUIStyle.warning)
                        } else {
                            Text(userID == store.myUserID
                                 ? "头衔会显示在群聊昵称旁，管理员头衔会着色显示；留空则清除头衔。"
                                 : "头衔会显示在群聊昵称旁，管理员头衔会着色显示；留空则清除该成员的头衔。")
                        }
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(WeUIStyle.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
                .padding(.bottom, 24)
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(WeUIStyle.background)
    }
}

/// A small reusable sheet for editing a single line (or paragraph) of text.
struct EditTextSheet: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var multiline = false
    let actionTitle: String
    let enabled: Bool
    let onSave: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: title, actionTitle: actionTitle, actionEnabled: enabled) {
                onSave()
                dismiss()
            }
            ScrollView {
                WeChatFormField(title: "", prompt: placeholder, text: $text, multiline: multiline)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(WeUIStyle.background)
    }
}
