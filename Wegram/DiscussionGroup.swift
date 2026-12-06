import SwiftUI

struct DiscussionGroupState {
    var candidateIDs: [Int64] = []
    var loading = false
    var loaded = false
    var error: String?
    var working = false
    var operationError: String?
}

/// Telegram's linked channel/discussion semantics, rendered using the existing WeChat cells.
struct DiscussionGroupView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var query = ""
    @State private var selection: ChatItem?
    @State private var confirmLink = false
    @State private var confirmUnlink = false
    @State private var showCreate = false
    @State private var opening = false
    @State private var openError: String?
    @State private var destination: Int64?

    private var state: DiscussionGroupState { store.discussionGroups[chatID] ?? DiscussionGroupState() }
    private var channel: Bool { store.chat(by: chatID)?.isChannel == true }
    private var linkedID: Int64 { store.supergroupFullInfo[chatID]?.int64("linked_chat_id") ?? 0 }
    private var manageable: Bool { store.canManageDiscussion(in: chatID) }
    private var busy: Bool { state.loading || state.working || opening }
    private var candidates: [ChatItem] {
        state.candidateIDs.compactMap { store.chat(by: $0) }.filter {
            query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                $0.title.localizedCaseInsensitiveContains(query.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: channel ? "讨论组" : "关联频道")
            ScrollView {
                LazyVStack(spacing: 0) {
                    if state.loading || state.working || opening {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(state.working ? "正在更新关联…" : opening ? "正在打开…" : "正在加载…")
                                .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                        }.frame(maxWidth: .infinity, minHeight: 60)
                    }
                    if let error = state.error {
                        GroupSettingsError(text: error)
                        Button("重试") { store.loadDiscussionGroup(in: chatID) }
                            .foregroundStyle(WeUIStyle.link).frame(maxWidth: .infinity, minHeight: 52).disabled(busy)
                    }
                    if let error = state.operationError ?? openError { GroupSettingsError(text: error) }
                    if linkedID != 0 {
                        WeChatSectionHeader(title: channel ? "已关联的讨论组" : "已关联的频道")
                        Button {
                            opening = true; openError = nil
                            store.resolveDiscussionPeer(in: chatID) { id, error in
                                opening = false; openError = error; destination = id
                            }
                        } label: { peerRow(store.chat(by: linkedID), fallback: "查看关联聊天") }
                            .buttonStyle(WeUICellButtonStyle()).disabled(busy)
                        explanation(channel ? "频道的新消息会自动转发到讨论组。订阅者可以在帖子下发表评论。" : "此群接收关联频道的新消息，群内回复也会显示在频道帖子的评论中。")
                        if manageable {
                            Button { confirmUnlink = true } label: {
                                Text(channel ? "解除讨论组关联" : "解除频道关联")
                                    .font(.system(size: 17)).foregroundStyle(WeUIStyle.warning)
                                    .frame(maxWidth: .infinity, minHeight: 56).background(WeUIStyle.surface)
                            }.buttonStyle(WeUICellButtonStyle()).disabled(busy || !state.loaded)
                        }
                    } else if channel && manageable && state.loaded && state.error == nil {
                        explanation("关联讨论组后，频道的新消息会自动转发到群组，订阅者可以发表评论。群成员将能够查看群内的历史消息。")
                        Button { showCreate = true } label: {
                            WeChatMenuRow(symbol: "person.2.badge.plus", title: "创建新的讨论组")
                        }.buttonStyle(WeUICellButtonStyle()).disabled(busy)
                        WeChatSectionHeader(title: "选择已有群组")
                        if !state.candidateIDs.isEmpty {
                            SearchBox(text: $query, prompt: "搜索群组").padding(.horizontal, 12).padding(.vertical, 8)
                        }
                        ForEach(candidates) { group in
                            Button { selection = group; confirmLink = true } label: { peerRow(group) }
                                .buttonStyle(WeUICellButtonStyle()).disabled(busy)
                        }
                        if candidates.isEmpty {
                            EmptyState(text: query.isEmpty ? "没有可关联的群组，可以创建新的讨论组" : "没有找到符合条件的群组")
                                .padding(.vertical, 40)
                        }
                    } else if state.loaded && state.error == nil {
                        EmptyState(text: channel ? "此频道尚未关联讨论组" : "此群尚未关联频道").padding(.vertical, 40)
                    }
                }.padding(.bottom, 24)
            }.scrollDismissesKeyboard(.interactively)
                .refreshable { store.loadDiscussionGroup(in: chatID) }
        }.background(WeUIStyle.background).toolbar(.hidden, for: .navigationBar)
            .task { store.loadDiscussionGroup(in: chatID) }
            .alert("关联讨论组", isPresented: $confirmLink, presenting: selection) { group in
                Button("关联") { store.setDiscussionGroup(in: chatID, groupID: group.id) }
                Button("取消", role: .cancel) {}
            } message: { group in
                Text("将“\(group.title)”关联到此频道。频道的新消息会自动转发到群内，订阅者可以加入并查看群内的历史消息。\(group.groupID != nil ? "此普通群将先升级为超级群，升级无法撤销。" : "若历史消息当前不可见，将先允许新成员查看。")")
            }
            .alert("解除关联？", isPresented: $confirmUnlink) {
                Button("解除关联", role: .destructive) { store.unlinkDiscussionGroup(in: chatID) }
                Button("取消", role: .cancel) {}
            } message: { Text("解除后，频道的新消息将不再自动转发到此群。已有消息和评论不会被删除。") }
            .sheet(isPresented: $showCreate) { NewDiscussionGroupSheet(store: store, channelID: chatID) }
            .navigationDestination(item: $destination) { id in
                if store.isForumChat(id) { ForumChatView(store: store, chatID: id) }
                else { ChatView(store: store, chatID: id) }
            }
    }

    private func peerRow(_ peer: ChatItem?, fallback: String = "群组") -> some View {
        HStack(spacing: 12) {
            Avatar(name: peer?.title ?? fallback, group: peer?.isGroup ?? true, size: 42,
                   photoPath: peer?.avatarPath, assetName: peer?.avatarAssetName)
            VStack(alignment: .leading, spacing: 5) {
                Text(peer?.title ?? fallback).font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText).lineLimit(2)
                if peer?.groupID != nil {
                    Text("关联时将升级为超级群").font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                }
            }
            Spacer(minLength: 0)
            WeUIAccessory()
        }.padding(16).frame(minHeight: 66).background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 70) }
    }
    private func explanation(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }
}

struct NewDiscussionGroupSheet: View {
    @Bindable var store: TelegramStore
    let channelID: Int64
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    private var clean: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "新建讨论组", actionTitle: "创建并关联",
                actionEnabled: !clean.isEmpty && clean.count <= 128 && store.canManageDiscussion(in: channelID) && store.discussionGroups[channelID]?.loaded == true && store.discussionGroups[channelID]?.loading != true && store.discussionGroups[channelID]?.working != true) {
                store.createDiscussionGroup(in: channelID, title: clean); dismiss()
            }
            ScrollView {
                VStack(spacing: 0) {
                    WeChatSectionHeader(title: "群组名称")
                    TextField("输入讨论组名称", text: $title).font(.system(size: 17))
                        .accessibilityLabel("讨论组名称")
                        .padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                    Text("新群将作为此频道的讨论组。频道的新消息会自动转发到群内，订阅者可以加入并查看历史消息。")
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                    if clean.count > 128 { GroupSettingsError(text: "群名称不能超过 128 个字") }
                }
            }.scrollDismissesKeyboard(.interactively)
        }.background(WeUIStyle.background)
            .onAppear { if title.isEmpty { title = String(((store.chat(by: channelID)?.title ?? "频道") + " 讨论组").prefix(128)) } }
            .task { if store.discussionGroups[channelID]?.loaded != true { store.loadDiscussionGroup(in: channelID) } }
    }
}
