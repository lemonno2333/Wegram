import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// Forum (话题) support for supergroups with chat.view_as_topics.
// Mirrors Telegram's ForumTopicListController / ForumTopicController: the topic list
// is a WeChat-styled list, and a single topic opens a chat history scoped to its
// forum_topic_id (getForumTopicHistory / sendMessage with topic_id).

/// Identifies the messages of one forum topic inside a supergroup.
struct ForumTopicKey: Hashable {
    let chatID: Int64
    let topicID: Int32
}

/// A forum topic as returned by getForumTopics (forumTopic).
struct ForumTopicItem: Identifiable, Hashable {
    let id: Int32
    var name: String
    var iconColor: Int
    var iconCustomEmojiID: Int64
    var isGeneral: Bool
    var isClosed: Bool
    var isHidden = false
    var isPinned: Bool
    var isOutgoing: Bool
    var unreadCount: Int
    var unreadMentionCount: Int
    var lastMessageText: String
    var lastMessageDate: Date?
    var lastMessageID: Int64
    var lastMessageOutgoing: Bool
    var lastMessageFailed: Bool
    var order: Int64
    var isMuted: Bool

    static func parse(_ raw: [String: Any]) -> ForumTopicItem? {
        let info = raw.object("info")
        let topicID = info.int("forum_topic_id")
        guard topicID != 0 else { return nil }
        let icon = info.object("icon")
        let last = raw.object("last_message")
        var item = ForumTopicItem(
            id: Int32(topicID),
            name: info.string("name"),
            iconColor: icon.int("color"),
            iconCustomEmojiID: icon.int64("custom_emoji_id"),
            isGeneral: info.bool("is_general"),
            isClosed: info.bool("is_closed"),
            isHidden: info.bool("is_hidden"),
            isPinned: raw.bool("is_pinned"),
            isOutgoing: info.bool("is_outgoing"),
            unreadCount: raw.int("unread_count"),
            unreadMentionCount: raw.int("unread_mention_count"),
            lastMessageText: "",
            lastMessageDate: nil,
            lastMessageID: last.int64("id"),
            lastMessageOutgoing: last.bool("is_outgoing"),
            lastMessageFailed: last.object("sending_state").string("@type") == "messageSendingStateFailed",
            order: raw.int64("order"),
            isMuted: raw.object("notification_settings").int("mute_for") > 0)
        if let message = MessageItem.parse(last) {
            item.lastMessageText = message.previewText
            item.lastMessageDate = message.date
        }
        return item
    }

    var isUnread: Bool { unreadCount > 0 }
}

extension ForumTopicItem {
    /// Telegram's default forum topic icon palette (getForumTopicDefaultIcons colors).
    static let iconColors: [Int] = [0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98, 0xFF93B2, 0xFB6F5F]

    static func color(for raw: Int) -> Color {
        let hex = raw == 0 ? 0x6FB9F0 : raw
        return Color(red: Double((hex >> 16) & 0xFF) / 255,
                     green: Double((hex >> 8) & 0xFF) / 255,
                     blue: Double(hex & 0xFF) / 255)
    }
}

/// The topic list for a forum supergroup (Telegram's ForumTopicListController).
/// Wegram keeps WeChat's header and list styling.
struct ForumChatView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var showCreate = false
    @State private var showDetails = false
    @State private var topicToOpen: ForumTopicItem?
    @State private var topicToEdit: ForumTopicItem?
    @State private var topicToDelete: ForumTopicItem?

    private var topics: [ForumTopicItem] {
        let all = store.forumTopics[chatID] ?? []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }
    private var isLoading: Bool { store.forumTopicsLoading.contains(chatID) }
    private var reachedEnd: Bool { store.forumTopicsReachedEnd.contains(chatID) }
    private var title: String { store.title(for: chatID) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: []) {
                    if !topics.isEmpty {
                        SearchBox(text: $query, prompt: "搜索话题")
                            .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                    ForEach(topics) { topic in
                        Button { topicToOpen = topic } label: { topicRow(topic) }
                            .buttonStyle(WeUICellButtonStyle())
                            .contextMenu {
                                ForumTopicMenuItems(store: store, topic: topic, chatID: chatID,
                                                    onEdit: { topicToEdit = topic },
                                                    onDelete: { topicToDelete = topic })
                            }
                    }
                    if let error = store.forumTopicsErrors[chatID] {
                        Text("\(error)；下拉可重新加载")
                            .font(.callout).foregroundStyle(.red).padding(16)
                    }
                    if topics.isEmpty && isLoading {
                        ProgressView("正在加载话题…").padding(.vertical, 40)
                    } else if topics.isEmpty && store.forumTopicsErrors[chatID] == nil {
                        EmptyState(text: query.isEmpty ? "暂无话题" : "没有找到话题")
                    }
                    if !reachedEnd && !topics.isEmpty && query.isEmpty && store.forumTopicsErrors[chatID] == nil {
                        Button {
                            store.loadMoreForumTopics(in: chatID)
                        } label: {
                            Text(isLoading ? "正在加载…" : "加载更多话题")
                                .font(.system(size: 14)).foregroundStyle(WeColors.green)
                                .frame(maxWidth: .infinity).frame(height: 48)
                        }
                        .disabled(isLoading)
                    }
                }
            }
            .background(WeColors.canvas)
            .refreshable { store.loadForumTopics(in: chatID, reset: true) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            if store.chat(by: chatID)?.canManageTopics == true {
                    Button { showCreate = true } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill").font(.system(size: 18))
                            Text("新建话题").font(.system(size: 16, weight: .medium))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(WeColors.green, in: RoundedRectangle(cornerRadius: 8))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                    }
                .background(WeColors.canvas)
            }
        }
        .onAppear {
            store.loadForumTopics(in: chatID)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-WegramPreviewForumTopic") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    if topicToOpen == nil, let first = store.forumTopics[chatID]?.first { topicToOpen = first }
                }
            }
            #endif
        }
        .sheet(isPresented: $showCreate) {
            ForumTopicEditorView(store: store, chatID: chatID, topic: nil)
        }
        .sheet(item: $topicToEdit) { topic in
            ForumTopicEditorView(store: store, chatID: chatID, topic: topic)
        }
        .confirmationDialog(topicToDelete.map { "删除“\($0.name)”话题？" } ?? "",
                            isPresented: Binding(get: { topicToDelete != nil },
                                                 set: { if !$0 { topicToDelete = nil } }),
                            titleVisibility: .visible) {
            if let topic = topicToDelete {
                Button("删除话题", role: .destructive) {
                    store.deleteForumTopic(chatID: chatID, topicID: topic.id)
                    topicToDelete = nil
                }
            }
            Button("取消", role: .cancel) { topicToDelete = nil }
        }
        // 聊天信息 is pushed as a full page, matching the chat header entry.
        .navigationDestination(isPresented: $showDetails) {
            ChatDetailsView(store: store, chatID: chatID,
                            chat: store.chats.first { $0.id == chatID },
                            title: title) { _ in }
        }
        .navigationDestination(item: $topicToOpen) { topic in
            ForumTopicView(store: store, chatID: chatID, topic: topic)
        }
    }

    private var header: some View {
        ZStack {
            VStack(spacing: 1) {
                Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                if let count = store.memberCount(for: chatID) {
                    Text("\(count)位成员").font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                }
            }
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 19, weight: .medium))
                        .foregroundStyle(WeUIStyle.primaryText).frame(width: 40, height: 44)
                }
                .accessibilityLabel("返回")
                Spacer()
                Button { showDetails = true } label: {
                    Image(systemName: "ellipsis").font(.system(size: 25, weight: .medium))
                        .foregroundStyle(WeUIStyle.primaryText).frame(width: 40, height: 44)
                }
                .accessibilityLabel("聊天信息")
            }
        }
        .frame(height: 48)
        .background(WeColors.bar)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
    }

    private func topicRow(_ topic: ForumTopicItem) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(ForumTopicItem.color(for: topic.iconColor))
                    .frame(width: 46, height: 46)
                Image(systemName: topic.isGeneral ? "bubble.left.and.bubble.right.fill" : "number")
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(topic.name).font(.system(size: 16, weight: .medium))
                        .foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                    if topic.isPinned {
                        Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                    }
                    if topic.isClosed {
                        Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                    }
                }
                Text(topic.lastMessageText.isEmpty ? "暂无消息" : topic.lastMessageText)
                    .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 6) {
                if let date = topic.lastMessageDate {
                    Text(date.weChatTime).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
                if topic.isUnread {
                    WeUIBadge(text: topic.unreadCount > 99 ? "99+" : "\(topic.unreadCount)")
                }
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 68)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 74) }
    }
}

/// A single forum topic's history (Telegram's ForumTopicController).
struct ForumTopicView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let topic: ForumTopicItem
    var initialMessageID: Int64? = nil
    @State private var revealedInitialMessage = false
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var composerContext = ComposerContext()
    @State private var showEdit = false
    @State private var showDeleteConfirm = false
    @State private var showPhotoPicker = false
    @StateObject private var pendingMedia = PendingChatMedia()
    @State private var showFilePicker = false
    @State private var showLocationPicker = false
    @State private var showPollComposer = false
    @State private var viewedLocation: LocationItem?
    @State private var selectedMessageEffect: MessageEffectItem?
    @State private var showMessageEffectPicker = false
    @State private var composerFocused = false

    private var key: ForumTopicKey { ForumTopicKey(chatID: chatID, topicID: topic.id) }
    private var items: [MessageItem] { store.forumTopicItems(key) }
    private var isLoading: Bool { store.forumTopicLoading.contains(key) }
    private var reachedOldest: Bool { store.forumTopicReachedOldest.contains(key) }
    private var error: String? { store.forumTopicErrors[key] }
    @State private var columnWidth: CGFloat = 240

    var body: some View {
        VStack(spacing: 0) {
            topicHeader
            if let live = store.activeLiveLocation, live.chatID == chatID, live.topicID == topic.id {
                LiveLocationBanner(session: live, stopping: store.stoppingLiveLocation) {
                    store.stopLiveLocation()
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if !reachedOldest && !items.isEmpty {
                            Button {
                                store.loadOlderForumTopicMessages(key)
                            } label: {
                                Text(isLoading ? "正在加载…" : "查看更早的消息")
                                    .font(.system(size: 13)).foregroundStyle(WeColors.green)
                            }
                            .disabled(isLoading).padding(.vertical, 6)
                        }
                        ForEach(items) { message in
                            MessageRow(store: store, message: message,
                                       name: store.authorName(of: message),
                                       showName: !message.outgoing && !topic.isGeneral,
                                       showAvatar: !topic.isGeneral,
                                       avatarPath: avatarPath(for: message),
                                       animationPath: animatedAvatarPath(for: message),
                                       rank: store.memberRank(for: chatID, userID: message.senderID),
                                       replyTarget: message.replyToMessageID.flatMap { store.message($0, in: chatID) },
                                       replyAuthor: message.replyToMessageID.flatMap { store.message($0, in: chatID) }
                                           .map { store.authorName(of: $0) } ?? "回复消息",
                                       onReplyTap: {}, onReaction: { _ in }, columnWidth: columnWidth,
                                       onOpenMedia: { openTopicContent($0) },
                                       onTap: { openTopicContent($0) })
                                .id(message.id)
                        }
                        if isLoading && items.isEmpty {
                            ProgressView("正在加载消息…").padding(.vertical, 24)
                        }
                        if let error, items.isEmpty {
                            Text(error).font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                                .padding(.vertical, 24)
                        }
                        Color.clear.frame(height: 1).id("topic-bottom")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 12)
                }
                .background(ChatBackgroundView(store: store, chatID: chatID))
                .onChange(of: items.map(\.id), initial: true) { previous, _ in
                    if let initialMessageID, !revealedInitialMessage {
                        guard items.contains(where: { $0.id == initialMessageID }) else { return }
                        revealedInitialMessage = true
                        proxy.scrollTo(initialMessageID, anchor: .center)
                    } else if let last = items.last,
                              initialMessageID == nil || (last.outgoing && last.id != previous.last) {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            if let session = store.inlineQuerySession, session.chatID == chatID,
               session.topicID == topic.id {
                InlineResultsPanel(store: store, session: session,
                                   onSend: { item, hide in
                                       store.sendInlineQueryResult(item, hideViaBot: hide)
                                       draft = ""
                                       composerFocused = true
                                   },
                                   onClose: {
                                       store.clearInlineQuery()
                                       draft = ""
                                   })
                    .frame(height: 340)
                    .transition(.move(edge: .bottom))
            }
            if !topic.isClosed {
                ChatInputSuggestions(store: store, chatID: chatID, topicID: topic.id, context: composerContext,
                                     enabled: composerFocused && pendingMedia.items.isEmpty && store.chat(by: chatID)?.canSendText == true &&
                                         !(store.inlineQuerySession?.chatID == chatID && store.inlineQuerySession?.topicID == topic.id)) { command in
                    store.sendForumTopicText(command, key: key, effectID: selectedMessageEffect?.id ?? 0)
                    selectedMessageEffect = nil
                    draft = ""
                }
                composer
            }
        }
        .background(ChatBackgroundView(store: store, chatID: chatID))
        .background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size.width, initial: true) { _, width in
                    columnWidth = max(240, width - 24)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: draft) { _, value in
            store.sendChatAction(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : "chatActionTyping",
                                 in: chatID, topicID: topic.id)
            store.updateInlineQuery(chatID: chatID, topicID: topic.id, draft: value)
        }
        .modifier(MiniAppMenuPresenter(store: store, hostTopic: key))
        .onDisappear { store.clearInlineQuery() }
        .onAppear {
            store.openForumTopic(key)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-WegramPreviewInline") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { draft = "@gifbot " }
            }
            #endif
        }
        .onDisappear {
            store.sendChatAction(nil, in: chatID, topicID: topic.id)
            store.closeForumTopic(key)
        }
        .task {
            #if DEBUG
            await scheduleEffectPreview()
            #endif
        }
        .sheet(isPresented: $showEdit) {
            ForumTopicEditorView(store: store, chatID: chatID, topic: topic)
        }
        .sheet(isPresented: $showLocationPicker) {
            LocationPickerView(store: store, chatID: chatID, topicID: topic.id)
        }
        .sheet(item: $viewedLocation) { location in
            LocationMapView(location: location)
        }
        .sheet(isPresented: $showPollComposer) {
            PollComposerSheet(store: store, chatID: chatID, topicID: topic.id)
        }
        .sheet(isPresented: $showMessageEffectPicker) {
            MessageEffectPicker(store: store, selection: $selectedMessageEffect)
        }
        .confirmationDialog("删除“\(topic.name)”话题？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除话题", role: .destructive) {
                store.deleteForumTopic(chatID: chatID, topicID: topic.id)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showPhotoPicker) {
            TelegramMediaComposer(editorStore: store, allowPhotos: store.chat(by: chatID)?.canSendPhotos == true,
                                  allowVideos: store.chat(by: chatID)?.canSendVideos == true,
                                  selectionLimit: 10 - pendingMedia.items.count, prepareFromPicker: true) { outputs in
                pendingMedia.append(outputs)
            }
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                store.sendForumTopicFile(url, key: key, kind: .document)
            case .failure(let error):
                store.errorMessage = error.localizedDescription
            }
        }
    }

    private var topicHeader: some View {
        ZStack {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(ForumTopicItem.color(for: topic.iconColor))
                    .frame(width: 30, height: 30)
                    .overlay {
                        Image(systemName: topic.isGeneral ? "bubble.left.and.bubble.right.fill" : "number")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    }
                VStack(alignment: .leading, spacing: 0) {
                    Text(topic.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if let action = store.forumTopicActionText(for: key) {
                        Text(action).font(.system(size: 11)).foregroundStyle(WeColors.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: 220, alignment: .leading)
            }
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .medium))
                        .foregroundStyle(WeUIStyle.primaryText).frame(width: 44, height: 44)
                }
                .accessibilityLabel("返回")
                Spacer()
                Menu {
                    ForumTopicMenuItems(store: store, topic: topic, chatID: chatID,
                                        onEdit: { showEdit = true },
                                        onDelete: { showDeleteConfirm = true })
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 25, weight: .medium))
                        .foregroundStyle(WeUIStyle.primaryText).frame(width: 44, height: 44)
                }
                .accessibilityLabel("更多")
            }
        }
        .frame(height: 44)
        .background(WeColors.bar)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if !pendingMedia.items.isEmpty { PendingChatMediaStrip(media: pendingMedia) }
            if let effect = selectedMessageEffect {
                MessageEffectSelectionStrip(effect: effect) { selectedMessageEffect = nil }
            }
            HStack(spacing: 8) {
                Menu {
                    Button("图片或视频", systemImage: "photo") { showPhotoPicker = true }.disabled(pendingMedia.items.count >= 10)
                    Button("文件", systemImage: "doc") { showFilePicker = true }
                    Button("位置", systemImage: "location") { showLocationPicker = true }
                    Button("投票", systemImage: "chart.bar.doc.horizontal") { showPollComposer = true }
                    ForEach(store.menuApps(in: chatID)) { app in
                        Button(app.name, systemImage: "app.dashed") {
                            composerFocused = false
                            store.openMenuApp(app, chatID: chatID, topicID: topic.id)
                        }
                    }
                } label: {
                    Image(systemName: "plus.circle").font(.system(size: 22))
                        .foregroundStyle(WeUIStyle.primaryText).frame(width: 32, height: 36)
                }
                .accessibilityLabel("添加附件")
                if !store.availableMessageEffects.isEmpty {
                    Button {
                        composerFocused = false
                        showMessageEffectPicker = true
                    } label: {
                        Image(systemName: selectedMessageEffect == nil ? "sparkles" : "sparkles.rectangle.stack.fill")
                            .font(.system(size: 20, weight: selectedMessageEffect == nil ? .regular : .semibold))
                            .foregroundStyle(selectedMessageEffect == nil ? WeUIStyle.primaryText : WeColors.green)
                            .frame(width: 32, height: 36)
                    }
                    .accessibilityLabel("消息特效")
                    .accessibilityValue(selectedMessageEffect.map { "已选择 \($0.emoji)" } ?? "未选择")
                }
                MessageComposer(text: $draft, placeholder: "发消息…", focus: $composerFocused, maxLines: 4, inputContext: composerContext,
                                sendsOnReturn: !store.usesSeparateSendButton, onSend: sendDraft)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(WeColors.bar, in: RoundedRectangle(cornerRadius: 6))
                if store.usesSeparateSendButton || !pendingMedia.items.isEmpty {
                    Button(action: sendDraft) {
                        Text("发送").font(.system(size: 15, weight: .medium))
                            .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingMedia.items.isEmpty
                                             ? WeColors.secondary : WeColors.green)
                    }
                    .disabled(pendingMedia.isSending || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingMedia.items.isEmpty))
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(WeColors.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func sendDraft() {
        guard !pendingMedia.isSending,
              !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingMedia.items.isEmpty else { return }
        let text = draft
        if !pendingMedia.items.isEmpty {
            let effectID = selectedMessageEffect?.id
            var options = MessageSendOptions.immediate
            if let effectID { options.effectID = effectID }
            guard let media = pendingMedia.begin(caption: text) else { return }
            let error = store.sendEditedMedia(media, to: chatID, topicID: topic.id, options: options, onSubmission: { pendingMedia.markSubmitted() }) { sent in
                pendingMedia.complete(sent: sent)
                if sent && draft == text { draft = "" }
                if sent && selectedMessageEffect?.id == effectID { selectedMessageEffect = nil }
            }
            if let error { pendingMedia.complete(sent: false); store.errorMessage = error }
            return
        }
        let effectID = selectedMessageEffect?.id ?? 0
        draft = ""
        selectedMessageEffect = nil
        store.sendForumTopicText(text, key: key, effectID: effectID)
    }

    private func openTopicContent(_ message: MessageItem) {
        if message.kind == .location, let location = message.location {
            if let live = store.activeLiveLocation, live.chatID == message.chatID,
               live.messageID == message.id {
                viewedLocation = LocationItem(latitude: live.latitude, longitude: live.longitude,
                                              title: location.title, address: location.address,
                                              isLive: true, livePeriod: location.livePeriod,
                                              expiresIn: location.expiresIn, heading: location.heading)
            } else {
                viewedLocation = location
            }
        } else {
            store.openMessageContent(message)
        }
    }

    #if DEBUG
    /// Preview-only: selects an effect or opens the picker so screenshots use production UI.
    private func scheduleEffectPreview() async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-WegramPreviewEffects") else { return }
        let wantsPicker = args.contains("-WegramPreviewForumEffectPicker")
        let wantsSelection = args.contains("-WegramPreviewForumEffect")
        guard wantsPicker || wantsSelection else { return }
        try? await Task.sleep(for: .seconds(2))
        for _ in 0..<40 {
            guard !Task.isCancelled else { return }
            if let effect = store.availableMessageEffects.first(where: { !$0.needsPremium }) {
                if wantsSelection { selectedMessageEffect = effect }
                if wantsPicker { showMessageEffectPicker = true }
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }
    #endif

    private func avatarPath(for message: MessageItem) -> String? {
        if message.outgoing { return store.userAvatarPaths[store.myUserID] }
        if let id = message.senderID { return store.userAvatarPaths[id] }
        return nil
    }

    private func animatedAvatarPath(for message: MessageItem) -> String? {
        let id = message.outgoing ? store.myUserID : (message.senderID ?? 0)
        return id > 0 ? store.animatedAvatarPath(for: id) : nil
    }
}

/// Creates or edits a forum topic (createForumTopic / editForumTopic).
struct ForumTopicEditorView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let topic: ForumTopicItem?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selectedColor = ForumTopicItem.iconColors[0]

    private var isEditing: Bool { topic != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeChatSheetHeader(title: isEditing ? "编辑话题" : "新建话题", leadingTitle: "取消")
                ScrollView {
                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            Text("名称").font(.system(size: 16)).frame(width: 60, alignment: .leading)
                            TextField("话题名称", text: $name)
                                .font(.system(size: 16))
                        }
                        .padding(.horizontal, 16).frame(height: 54)
                        .background(WeUIStyle.surface)
                        .onAppear { if let topic { name = topic.name; selectedColor = topic.iconColor } }

                        if !isEditing {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("图标颜色").font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                            HStack(spacing: 14) {
                                ForEach(ForumTopicItem.iconColors, id: \.self) { color in
                                    Circle()
                                        .fill(ForumTopicItem.color(for: color))
                                        .frame(width: 36, height: 36)
                                        .overlay {
                                            if selectedColor == color {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                                            }
                                        }
                                        .onTapGesture { selectedColor = color }
                                }
                            }
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(WeUIStyle.surface)
                        }
                    }
                    .padding(.top, 12)
                }
                .background(WeColors.canvas)

                Button {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if let topic {
                        store.editForumTopic(chatID: chatID, topicID: topic.id, name: trimmed, color: selectedColor)
                    } else {
                        store.createForumTopic(chatID: chatID, name: trimmed, color: selectedColor)
                    }
                    dismiss()
                } label: {
                    Text(isEditing ? "保存" : "创建")
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? WeColors.secondary : WeColors.green,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .background(WeColors.canvas)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

/// The long-press / overflow menu for a forum topic (Telegram's ForumTopicListController context menu).
/// WeChat has no forum topics, so the action set follows Telegram's topic menu.
struct ForumTopicMenuItems: View {
    @Bindable var store: TelegramStore
    let topic: ForumTopicItem
    let chatID: Int64
    var onEdit: () -> Void
    var onDelete: () -> Void

    private var chat: ChatItem? { store.chat(by: chatID) }

    var body: some View {
        if chat?.canPinMessages == true {
            Button(topic.isPinned ? "取消置顶" : "置顶话题",
                   systemImage: topic.isPinned ? "pin.slash" : "pin") {
                store.toggleForumTopicPinned(chatID: chatID, topicID: topic.id, isPinned: !topic.isPinned)
            }
        }
        if chat?.canManageTopics == true {
            Button(topic.isClosed ? "重新打开话题" : "关闭话题",
                   systemImage: topic.isClosed ? "lock.open" : "lock") {
                store.toggleForumTopicClosed(chatID: chatID, topicID: topic.id, isClosed: !topic.isClosed)
            }
            Button("编辑话题", systemImage: "pencil") { onEdit() }
        }
        Button(topic.isMuted ? "允许通知" : "消息免打扰",
               systemImage: topic.isMuted ? "bell" : "bell.slash") {
            store.setForumTopicMuted(ForumTopicKey(chatID: chatID, topicID: topic.id), muted: !topic.isMuted)
        }
        if !topic.isGeneral && chat?.canManageTopics == true {
            Divider()
            Button("删除话题", systemImage: "trash", role: .destructive) { onDelete() }
        }
    }
}
