import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// TDLib's direct-messages topics use int53 ids, unlike forum topics (int32).
struct DirectMessageKey: Hashable {
    let chatID: Int64
    let topicID: Int64 // Zero is the subscriber's own conversation, never an admin inbox.
}

struct ChannelDirectMessageInfo: Equatable {
    var isDirect = false
    var isAdministered = false
    var hasDirect = false
    var starCount: Int64 = 0
    init(_ raw: [String: Any]) {
        isDirect = raw.bool("is_direct_messages_group")
        isAdministered = raw.bool("is_administered_direct_messages_group")
        hasDirect = raw.bool("has_direct_messages_group")
        starCount = raw.int64("paid_message_star_count")
    }
}

struct DirectMessageTopic: Identifiable, Hashable {
    let id: Int64
    let senderID: Int64
    let senderIsChat: Bool
    let order: Int64
    let unread: Int
    let markedUnread: Bool
    let canSendUnpaid: Bool
    let preview: String
    let date: Date?
    init?(_ raw: [String: Any]) {
        id = raw.int64("id")
        guard id > 0 else { return nil }
        let sender = raw.object("sender_id")
        senderIsChat = sender.string("@type") == "messageSenderChat"
        senderID = sender.int64(senderIsChat ? "chat_id" : "user_id")
        order = raw.int64("order"); unread = raw.int("unread_count")
        markedUnread = raw.bool("is_marked_as_unread")
        canSendUnpaid = raw.bool("can_send_unpaid_messages")
        let last = MessageItem.parse(raw.object("last_message"))
        preview = last?.previewText ?? "暂无消息"
        date = last?.date
    }
}

struct DirectInboxPage {
    var topics: [Int64: DirectMessageTopic] = [:]
    var loading = false
    var reachedEnd = false
    var error: String?
}

struct DirectConversationPage {
    var messageIDs: Set<Int64> = []
    var loading = false
    var reachedEnd = false
    var ready = false
    var starCount: Int64 = 0
    var sending = false
    var error: String?
}

struct ChannelDirectSettings {
    var loaded = false
    var loading = false
    var saving = false
    var enabled = false
    var starCount: Int64 = 0
    var canCharge = false
    var maxStars: Int64? = nil
    var error: String?
}

struct DirectMessageDraft {
    var text = ""
    var replyID: Int64?
}

/// One pending message = one explicit Stars consent, including attachments.
struct DirectMessageContent {
    let payload: [String: Any]
    let summary: String
    static func text(_ text: String) -> DirectMessageContent? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return DirectMessageContent(payload: ["@type": "inputMessageText", "text": TelegramFormattedText.parse(clean), "clear_draft": false], summary: "这条消息")
    }
    static func file(_ url: URL, kind: MessageKind, caption: String = "", hasSpoiler: Bool = false) -> DirectMessageContent {
        let file: [String: Any] = ["@type": "inputFileLocal", "path": url.path]
        let content: [String: Any]
        switch kind {
        case .photo: content = ["@type": "inputMessagePhoto", "photo": ["@type": "inputPhoto", "photo": file]]
        case .video: content = ["@type": "inputMessageVideo", "video": ["@type": "inputVideo", "video": file, "supports_streaming": true]]
        default: content = ["@type": "inputMessageDocument", "document": ["@type": "inputDocument", "document": file, "disable_content_type_detection": false]]
        }
        var payload = content
        if kind == .photo || kind == .video {
            payload["caption"] = TelegramFormattedText.parse(caption)
            payload["has_spoiler"] = hasSpoiler
        }
        return DirectMessageContent(payload: payload, summary: kind == .photo ? "这张照片" : kind == .video ? "这个视频" : "这个文件")
    }
    static func sticker(_ sticker: StickerItem) -> DirectMessageContent {
        DirectMessageContent(payload: [
            "@type": "inputMessageSticker",
            "sticker": ["@type": "inputSticker", "sticker": ["@type": "inputFileId", "id": sticker.id],
                        "width": 0, "height": 0],
            "emoji": sticker.emoji
        ], summary: "这个贴纸")
    }
    static func voice(_ recording: VoiceRecording) throws -> DirectMessageContent {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Outgoing", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString + ".ogg")
        try recording.data.write(to: url, options: .atomic)
        return DirectMessageContent(payload: [
            "@type": "inputMessageVoiceNote",
            "voice_note": ["@type": "inputVoiceNote", "voice_note": ["@type": "inputFileLocal", "path": url.path],
                           "duration": max(1, Int(recording.duration.rounded())),
                           "waveform": recording.waveform.base64EncodedString()],
            "caption": ["@type": "formattedText", "text": "", "entities": []]
        ], summary: "这条语音")
    }
}

/// WeUI's switch/form rows: one save action and no duplicate entry to the inbox.
struct ChannelDirectSettingsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var enabled = false
    @State private var stars = "0"
    private var state: ChannelDirectSettings { store.directSettings[chatID] ?? ChannelDirectSettings() }
    private var owner: Bool { store.chat(by: chatID)?.rights.isOwner == true }
    private var amount: Int64? { Int64(stars.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var valid: Bool {
        if !enabled { return true }
        guard let amount, amount >= 0 else { return false }
        return amount == 0 || state.canCharge && state.maxStars.map { amount <= $0 } == true
    }
    private var changed: Bool { enabled != state.enabled || (enabled && amount != state.starCount) }
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "频道私信", leadingTitle: "返回", actionTitle: "保存",
                actionEnabled: owner && state.loaded && !state.loading && !state.saving && valid && changed) {
                store.saveChannelDirectSettings(in: chatID, enabled: enabled, stars: enabled ? amount ?? 0 : 0)
            }
            ScrollView {
                VStack(spacing: 0) {
                    if state.loading || state.saving { ProgressView(state.saving ? "正在保存…" : "正在加载…").padding(24) }
                    if let error = state.error {
                        GroupSettingsError(text: error)
                        if !state.loaded || state.maxStars == nil { Button("重新加载") { store.loadChannelDirectSettings(in: chatID) }.padding(16) }
                    }
                    if !owner && state.loaded { GroupSettingsError(text: "只有频道所有者可以修改私信设置") }
                    WeChatSectionHeader(title: "与订阅者交流")
                    Toggle("允许频道私信", isOn: $enabled).tint(WeColors.green)
                        .padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                        .disabled(!owner || !state.loaded || state.loading || state.saving)
                    note("开启后，订阅者可以私信频道。拥有管理私信权限的管理员会在按用户分开的收件箱中回复。")
                    if enabled {
                        WeChatSectionHeader(title: "每条私信费用")
                        HStack(spacing: 12) {
                            Image(systemName: "star.fill").foregroundStyle(.orange)
                            TextField("0", text: $stars).keyboardType(.numberPad).accessibilityLabel("每条私信的 Stars 数量")
                            Text("Stars").foregroundStyle(WeUIStyle.secondaryText)
                        }.font(.system(size: 17)).padding(16).frame(minHeight: 56).background(WeUIStyle.surface)
                            .disabled(!owner || !state.loaded || state.loading || state.saving )
                        note(state.canCharge ? "设为 0 即可免费私信。\(state.maxStars.map { "允许范围为 0–\($0) Stars。" } ?? (state.error == nil ? "正在读取收费额度；加载完成前仍可设为免费。" : "收费额度暂不可用，可以重新加载或设为免费。"))管理员回复免费。" : "此频道目前不支持开启收费私信，可以开启免费私信。")
                        if !valid { GroupSettingsError(text: "请输入允许范围内的整数 Stars 数量") }
                    }
                }.padding(.bottom, 24)
            }.scrollDismissesKeyboard(.interactively)
        }.background(WeUIStyle.background).toolbar(.hidden, for: .navigationBar)
            .task { store.loadChannelDirectSettings(in: chatID) }
            .onChange(of: state.loading) { _, loading in
                if !loading && state.loaded && state.error == nil { enabled = state.enabled; stars = String(state.starCount) }
            }
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
    }
}

struct ChannelDirectEntry: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var opening = false
    @State private var error: String?
    @State private var destination: Int64?
    var body: some View {
        VStack(spacing: 0) {
            Button {
                opening = true; error = nil
                store.openChannelDirectMessages(in: chatID) { id, failure in
                    opening = false; destination = id; error = failure
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "envelope").font(.system(size: 20)).foregroundStyle(WeColors.green).frame(width: 24)
                    Text("频道私信").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                    Spacer(minLength: 0)
                    if opening { ProgressView() } else { WeUIAccessory() }
                }.padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 52) }
            }.buttonStyle(WeUICellButtonStyle()).disabled(opening)
            if let error { GroupSettingsError(text: error) }
        }.navigationDestination(item: $destination) { id in ChatView(store: store, chatID: id) }
    }
}

struct DirectMessagesInboxView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var query = ""
    private var state: DirectInboxPage { store.directInboxes[chatID] ?? DirectInboxPage() }
    private var topics: [DirectMessageTopic] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.directTopics(in: chatID).filter { query.isEmpty || store.directTopicName($0).localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "私信收件箱")
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(WeUIStyle.secondaryText)
                TextField("搜索已加载的用户", text: $query).autocorrectionDisabled()
            }.font(.system(size: 16)).padding(10).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8)).padding(12)
            ScrollView {
                LazyVStack(spacing: 0) {
                    Text("\(store.chat(by: chatID)?.title ?? "频道") · 管理员回复")
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    ForEach(topics) { topic in
                        NavigationLink(destination: DirectConversationView(store: store,
                            key: DirectMessageKey(chatID: chatID, topicID: topic.id), isAdmin: true)) { topicRow(topic) }
                            .buttonStyle(WeUICellButtonStyle())
                            .contextMenu {
                                if topic.canSendUnpaid {
                                    Button("停用免费发消息", role: .destructive) {
                                        store.toggleDirectTopicUnpaid(
                                            DirectMessageKey(chatID: chatID, topicID: topic.id),
                                            allow: false, refund: false) { error in
                                                if let error { store.showToast(error) }
                                            }
                                    }
                                } else {
                                    Button("允许免费发消息") {
                                        store.toggleDirectTopicUnpaid(
                                            DirectMessageKey(chatID: chatID, topicID: topic.id),
                                            allow: true, refund: false) { error in
                                                if let error { store.showToast(error) }
                                            }
                                    }
                                    Button("允许并退还已付费用", role: .destructive) {
                                        store.toggleDirectTopicUnpaid(
                                            DirectMessageKey(chatID: chatID, topicID: topic.id),
                                            allow: true, refund: true) { error in
                                                if let error { store.showToast(error) }
                                            }
                                    }
                                }
                            }
                    }
                    if state.loading { ProgressView("正在加载私信…").padding(24) }
                    if let error = state.error { GroupSettingsError(text: error) }
                    if !state.loading && topics.isEmpty && state.error == nil {
                        EmptyState(text: query.isEmpty ? "还没有收到私信" : "未找到已加载的用户").padding(.vertical, 50)
                    }
                    if !state.reachedEnd && !state.loading {
                        Button(state.error == nil ? "加载更多私信" : "重新加载") { store.loadDirectInbox(in: chatID) }
                            .foregroundStyle(WeColors.green).frame(minHeight: 48).padding(12)
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
                .refreshable { store.loadDirectInbox(in: chatID, retry: true) }
        }.background(WeUIStyle.background).toolbar(.hidden, for: .navigationBar)
            .task { store.loadDirectInbox(in: chatID) }
    }
    private func topicRow(_ topic: DirectMessageTopic) -> some View {
        HStack(spacing: 12) {
            Avatar(name: store.directTopicName(topic), group: topic.senderIsChat, size: 48,
                photoPath: topic.senderIsChat ? store.chat(by: topic.senderID)?.avatarPath : store.userAvatarPaths[topic.senderID])
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(store.directTopicName(topic)).font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                    if topic.canSendUnpaid {
                        Text("免费")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(WeColors.green)
                            .padding(.horizontal, 5).frame(height: 16)
                            .background(WeColors.green.opacity(0.14), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if let date = topic.date { Text(date, style: .time).font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText) }
                }
                HStack(spacing: 8) {
                    Text(topic.preview).font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
                    Spacer(minLength: 0)
                    if topic.unread > 0 || topic.markedUnread {
                        Text(topic.unread > 99 ? "99+" : topic.unread > 0 ? String(topic.unread) : " ")
                            .font(.system(size: 12)).foregroundStyle(.white).padding(.horizontal, 6).frame(minHeight: 18)
                            .background(Color.red, in: Capsule())
                    }
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 14).background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 76) }
    }
}

struct DirectConversationView: View {
    @Bindable var store: TelegramStore
    let key: DirectMessageKey
    var isAdmin: Bool = false
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var voiceInput = VoiceInputController()
    @State private var draft = ""
    @State private var voiceInputMode = false
    @State private var replyID: Int64?
    @State private var editedMedia: TelegramMediaOutput?
    @State private var showPhotos = false
    @State private var showStickerPicker = false
    @State private var selectedStickerToSend: StickerItem?
    @State private var stickerPreview: InputStickerPreview?
    @State private var showFile = false
    @State private var importing = false
    @State private var isVisible = false
    @State private var pending: DirectMessageContent?
    @State private var pendingRetry: MessageItem?
    @State private var approvedStars: Int64 = 0
    @State private var pendingEffectID: Int64 = 0
    @State private var confirmPayment = false
    @State private var selectedMessageEffect: MessageEffectItem?
    @State private var showMessageEffectPicker = false
    @State private var sendError: String?
    @State private var previewDocument: URL?
    @State private var deleting: MessageItem?
    @State private var messageToReveal: Int64?
    @State private var senderProfileRoute: MessageSenderRoute?
    @State private var focused = false
    private var state: DirectConversationPage { store.directConversations[key] ?? DirectConversationPage() }
    private var items: [MessageItem] { store.directItems(key) }
    private var accessible: Bool { store.canOpenDirectConversation(key) }
    private var canSendVoiceNotes: Bool { store.chat(by: key.chatID)?.canSendVoiceNotes == true }
    private var topic: DirectMessageTopic? { store.directInboxes[key.chatID]?.topics[key.topicID] }
    private var title: String { topic.map { store.directTopicName($0) } ?? "频道私信" }
    private var canSend: Bool { accessible && state.ready && !state.loading && !state.sending && !importing }
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: title)
            if isAdmin, key.topicID > 0, let revenue = store.directTopicRevenue[key] {
                Button {
                    store.loadDirectTopicRevenue(key)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(WeColors.green)
                        Text("该用户已带来 \(StarTransactionItem.grouped(revenue)) Stars 收入")
                            .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 16).padding(.vertical, 8).background(WeUIStyle.surface)
                }
                .buttonStyle(.plain)
            }
            if !accessible { EmptyState(text: "私信访问权限已变化，请返回收件箱"); Spacer() }
            else {
                Text(key.topicID > 0 ? "以频道身份回复 · 管理员回复免费" : state.ready ? (state.starCount > 0 ? "每条私信 \(state.starCount) Stars · 发送前需确认" : "与频道的私密对话 · 发送免费") : "正在确认私信费用…")
                    .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                    .frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.vertical, 10).background(WeUIStyle.surface)
                history
                if let error = sendError ?? state.error {
                    GroupSettingsError(text: error)
                }
                if !state.loading && !state.ready {
                    Button("重新加载对话") { store.loadDirectConversation(key) }.foregroundStyle(WeColors.green).padding(12)
                }
                if let replyID, let reply = items.first(where: { $0.id == replyID }) {
                    HStack {
                        Text("回复：\(reply.previewText)").font(.system(size: 13)).lineLimit(2)
                        Spacer()
                        Button { self.replyID = nil } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }.accessibilityLabel("取消回复")
                    }.padding(.leading, 16).foregroundStyle(WeUIStyle.secondaryText).background(WeUIStyle.surface)
                }
                composer
            }
        }.background(ChatBackgroundView(store: store, chatID: key.chatID)).toolbar(.hidden, for: .navigationBar)
            .overlay { VoiceRecordHUD(input: voiceInput, recorder: voiceInput.recorder) }
            .task {
                isVisible = true
                if isAdmin { store.loadDirectTopicRevenue(key) }
                voiceInput.onSend = { recording in
                    guard isVisible else { return }
                    guard accessible else {
                        sendError = "私信访问权限已变化，请返回收件箱"
                        return
                    }
                    guard canSendVoiceNotes else {
                        sendError = "当前私信不允许发送语音消息"
                        return
                    }
                    guard canSend else {
                        sendError = "私信当前不可发送，请稍后重试"
                        return
                    }
                    do { prepare(try DirectMessageContent.voice(recording)) }
                    catch { sendError = "无法保存语音：\(error.localizedDescription)" }
                }
                restoreDraft()
                store.loadDirectConversation(key)
                #if DEBUG
                await scheduleEffectPreview()
                #endif
            }
            .onChange(of: draft) { _, _ in saveDraft() }
            .onChange(of: replyID) { _, _ in saveDraft() }
            .onDisappear { voiceInput.cancel(); isVisible = false; pending = nil; pendingRetry = nil; saveDraft(); store.closeDirectConversation(key) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && accessible { store.loadDirectConversation(key) }
                else { voiceInput.cancel() }
            }
            .onChange(of: accessible) { _, value in if !value { voiceInput.cancel(); voiceInputMode = false } }
            .onChange(of: canSendVoiceNotes) { _, allowed in if !allowed { voiceInput.cancel(); voiceInputMode = false } }
            .navigationDestination(item: $senderProfileRoute) { route in
                MessageSenderDestinationView(store: store, route: route, sourceChatID: key.chatID)
            }
            .fullScreenCover(isPresented: $showPhotos, onDismiss: {
                if let item = editedMedia {
                    editedMedia = nil
                    prepare(.file(item.url, kind: item.isVideo ? .video : .photo, caption: item.caption, hasSpoiler: item.hasSpoiler))
                }
            }) {
                TelegramMediaComposer(editorStore: store, selectionLimit: 1) { outputs in
                    guard let item = outputs.first, accessible, canSend else { return "当前私信不可用，请稍后重试" }
                    editedMedia = item
                    return nil
                }
            }
            .fileImporter(isPresented: $showFile, allowedContentTypes: [.item]) { result in importFile(result) }
            .sheet(isPresented: $showStickerPicker, onDismiss: {
                guard let sticker = selectedStickerToSend else { return }
                selectedStickerToSend = nil
                prepare(.sticker(sticker))
            }) {
                NavigationStack {
                    ChatEmojiPanel(store: store, chatID: key.chatID, draft: $draft, preview: $stickerPreview,
                                   canSendStickers: canSend, stickerOnly: true) { sticker in
                        selectedStickerToSend = sticker
                        showStickerPicker = false
                    }
                    .overlay {
                        if let stickerPreview {
                            ChatStickerPreview(store: store, preview: stickerPreview) { self.stickerPreview = nil }
                        }
                    }
                    .navigationTitle("贴纸")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar(.visible, for: .navigationBar)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { showStickerPicker = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showMessageEffectPicker) {
                MessageEffectPicker(store: store, selection: $selectedMessageEffect)
            }
            .alert("确认发送私信", isPresented: $confirmPayment) {
                Button("支付 \(approvedStars) Stars 并发送") {
                    if let pending { send(pending, stars: approvedStars, effectID: pendingEffectID) }
                    else if let pendingRetry { retry(pendingRetry, stars: approvedStars) }
                }
                Button("取消", role: .cancel) { pending = nil; pendingRetry = nil; pendingEffectID = 0 }
            } message: {
                Text(pending.map { "发送\($0.summary)需要支付 \(approvedStars) Stars。费用变化时将停止发送，并要求重新确认。" }
                     ?? "重新发送这条消息需要支付 \(approvedStars) Stars。费用变化时将停止发送，并要求重新确认。")
            }
            .confirmationDialog("删除此消息？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                if let deleting { Button("仅为自己删除", role: .destructive) { store.deleteMessage(deleting.id, in: key.chatID, forEveryone: false); self.deleting = nil } }
            }
            .fullScreenCover(isPresented: Binding(get: { previewDocument != nil }, set: { if !$0 { previewDocument = nil } })) {
                if let url = previewDocument { DocumentPreviewSheet(url: url) }
            }
    }
    private var history: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if !state.reachedEnd && !items.isEmpty {
                            Button("查看更早的消息") { store.loadDirectConversation(key, older: true) }
                                .font(.system(size: 13)).foregroundStyle(WeColors.green).padding(10).disabled(state.loading)
                        }
                        if state.loading { ProgressView("正在加载消息…").padding(20) }
                        if state.ready && items.isEmpty { EmptyState(text: "发送第一条私信，开始交流").padding(.vertical, 40) }
                        ForEach(items) { message in
                            messageRow(message, width: max(200, geometry.size.width - 24)).id(message.id)
                                .onAppear { store.markDirectMessagesRead([message.id], key: key) }
                        }
                    }.padding(12)
                }.scrollDismissesKeyboard(.interactively)
                    .onChange(of: state.ready) { _, ready in
                        if ready, let last = items.last { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                    .onChange(of: messageToReveal) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .center); messageToReveal = nil }
                    }
                    .onChange(of: items.last?.id) { _, _ in
                        if let last = items.last, last.outgoing { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
            }
        }
    }
    private func messageRow(_ message: MessageItem, width: CGFloat) -> some View {
        let target = message.replyToMessageID.flatMap { id in items.first { $0.id == id } }
        return MessageRow(store: store, message: message, name: store.authorName(of: message),
            showName: false, showAvatar: true, avatarPath: message.senderID.flatMap { store.userAvatarPaths[$0] },
            rank: nil, replyTarget: target, replyAuthor: target.map { store.authorName(of: $0) } ?? "回复消息",
            onReplyTap: { messageToReveal = target?.id }, onReaction: { _ in }, columnWidth: width,
            onOpenMedia: { open($0) }, onTap: { open($0) }, onFailedTap: { prepareRetry($0) },
            contextActions: contextActions(message), canReact: false,
            onAvatarTap: {
                if let id = message.senderChatID { senderProfileRoute = .chat(id) }
                else if let id = message.senderID { senderProfileRoute = .user(id) }
            },
            failedMessageActionLabel: "发送失败，轻点重新发送")
    }
    private func contextActions(_ message: MessageItem) -> [MessageContextAction] {
        var actions: [MessageContextAction] = []
        if !message.text.isEmpty {
            actions.append(MessageContextAction(title: "复制", icon: "doc.on.doc", permission: "can_be_copied") {
                UIPasteboard.general.string = message.text
            })
        }
        if !message.sendFailed {
            actions.append(MessageContextAction(title: "回复", icon: "arrowshape.turn.up.left", permission: "can_be_replied") {
                replyID = message.id; focused = true
            })
        } else {
            actions.append(MessageContextAction(title: "删除失败的消息", icon: "trash", destructive: true) { deleting = message })
        }
        return actions
    }
    private var composer: some View {
        VStack(spacing: 6) {
            if let effect = selectedMessageEffect {
                MessageEffectSelectionStrip(effect: effect) { selectedMessageEffect = nil }
            }
            HStack(alignment: .bottom, spacing: 10) {
                if canSendVoiceNotes {
                    Button {
                        let enteringVoice = !voiceInputMode
                        focused = false
                        voiceInputMode = enteringVoice
                        if enteringVoice { Task { _ = await voiceInput.recorder.requestPermission() } }
                        else { focused = true }
                    } label: {
                        Image(voiceInputMode ? "ReferenceKeyboardOutlined" : "ReferenceVoiceOutlined")
                            .resizable().frame(width: 32, height: 32).frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(voiceInputMode ? "切换到文字输入" : "切换到语音输入")
                    .disabled(!canSend)
                }
                if voiceInputMode && canSendVoiceNotes {
                    holdToTalkButton
                } else {
                    Menu {
                        Button("照片或视频", systemImage: "photo.on.rectangle") { focused = false; showPhotos = true }
                        Button("贴纸", systemImage: "face.smiling") { focused = false; showStickerPicker = true }
                        Button("文件", systemImage: "folder") { focused = false; showFile = true }
                    } label: {
                        Image(systemName: "plus.circle").font(.system(size: 26, weight: .light)).frame(width: 44, height: 44)
                    }.accessibilityLabel("添加附件").disabled(!canSend)
                    if !store.availableMessageEffects.isEmpty {
                        Button {
                            focused = false
                            showMessageEffectPicker = true
                        } label: {
                            Image(systemName: selectedMessageEffect == nil ? "sparkles" : "sparkles.rectangle.stack.fill")
                                .font(.system(size: 22, weight: selectedMessageEffect == nil ? .regular : .semibold))
                                .foregroundStyle(selectedMessageEffect == nil ? WeUIStyle.primaryText : WeColors.green)
                                .frame(width: 36, height: 44)
                        }
                        .accessibilityLabel("消息特效")
                        .accessibilityValue(selectedMessageEffect.map { "已选择 \($0.emoji)" } ?? "未选择")
                        .disabled(!canSend)
                    }
                    MessageComposer(text: $draft, placeholder: "发送私信", focus: $focused,
                                    sendsOnReturn: !store.usesSeparateSendButton, onSend: sendDraft)
                        .padding(.horizontal, 10).padding(.vertical, 10)
                        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 5)).disabled(state.sending)
                    if store.usesSeparateSendButton || state.sending || importing {
                        Button(action: sendDraft) {
                            if state.sending || importing { ProgressView().frame(width: 48, height: 44) }
                            else { Text("发送").font(.system(size: 16, weight: .medium)).frame(minWidth: 48, minHeight: 44) }
                        }.foregroundStyle(WeColors.green).disabled(!canSend || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }.padding(.horizontal, 8).padding(.vertical, 6).background(WeColors.bar)
            .overlay(alignment: .top) { WeChatSeparator() }
    }
    private var holdToTalkButton: some View {
        let title = voiceInput.phase == .cancelling ? "松开 取消" : (voiceInput.isActive ? "松开 发送" : "按住 说话")
        return Text(title)
            .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(voiceInput.isActive ? WeUIStyle.dynamic(light: Color(white: 0.78), dark: Color(white: 0.3)) : WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(RoundedRectangle(cornerRadius: 4)).padding(.vertical, 4)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in voiceInput.begin(); voiceInput.update(dragOffset: value.translation.height) }
                .onEnded { _ in voiceInput.end() })
            .disabled(!canSend)
            .accessibilityLabel("按住说话")
            .accessibilityHint("按住录音，松开发送，上滑取消")
    }
    private func sendDraft() {
        guard canSend, let content = DirectMessageContent.text(draft) else { return }
        prepare(content)
    }

    private func prepare(_ content: DirectMessageContent) {
        guard isVisible, canSend else { return }
        sendError = nil
        let effectID = content.payload.string("@type") == "inputMessageText" ? selectedMessageEffect?.id ?? 0 : 0
        if state.starCount > 0 {
            pending = content; pendingEffectID = effectID
            approvedStars = state.starCount; confirmPayment = true
        } else {
            send(content, stars: 0, effectID: effectID)
        }
    }
    private func send(_ content: DirectMessageContent, stars: Int64, effectID: Int64) {
        let sentDraft = draft, sentReply = replyID
        store.sendDirectMessage(content, key: key, approvedStars: stars, replyID: replyID, effectID: effectID) { error in
            sendError = error
            if error == nil {
                let isText = content.payload.string("@type") == "inputMessageText"
                if isText, draft == sentDraft { draft = "" }
                if replyID == sentReply { replyID = nil }
                if isText, effectID > 0, selectedMessageEffect?.id == effectID { selectedMessageEffect = nil }
            }
            pending = nil
            pendingEffectID = 0
        }
    }
    private func prepareRetry(_ message: MessageItem) {
        guard isVisible, canSend, message.canRetry else { return }
        sendError = nil
        if state.starCount > 0 {
            pendingRetry = message
            approvedStars = state.starCount
            confirmPayment = true
        } else {
            retry(message, stars: 0)
        }
    }
    private func retry(_ message: MessageItem, stars: Int64) {
        store.retryDirectMessage(message.id, key: key, approvedStars: stars) { error in
            sendError = error
            pendingRetry = nil
        }
    }
    #if DEBUG
    /// Preview-only: selects an effect or opens the picker so screenshots use production UI.
    private func scheduleEffectPreview() async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-WegramPreviewEffects") else { return }
        let wantsPicker = args.contains("-WegramPreviewDirectEffectPicker")
        let wantsSelection = args.contains("-WegramPreviewDirectEffect")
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
    private func saveDraft() {
        guard accessible else { return }
        store.directDrafts[key] = DirectMessageDraft(text: draft, replyID: replyID)
    }
    private func restoreDraft() {
        draft = store.directDrafts[key]?.text ?? ""; replyID = store.directDrafts[key]?.replyID
    }
    private func importFile(_ result: Result<URL, Error>) {
        do {
            let source = try result.get()
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
            try FileManager.default.copyItem(at: source, to: copy)
            prepare(.file(copy, kind: .document))
        } catch { sendError = "无法读取所选文件：\(error.localizedDescription)" }
    }
    private func open(_ message: MessageItem) {
        store.openMessageContent(message)
        switch message.kind {
        case .photo, .video, .animation:
            MediaGalleryController.present(store: store, message: message, loaded: items,
                actions: GalleryActions(forward: { _ in store.showToast("请先保存媒体，再在目标对话中发送") },
                    delete: { deleting = $0 }, showInChat: { _ in }))
        case .document:
            if let path = store.localPath(for: message.fileID, fallback: message.filePath) { previewDocument = DocumentPreviewSheet.previewURL(path: path, name: message.fileName) }
            else { store.downloadMessageFile(message) }
        case .voice, .audio:
            if let path = store.localPath(for: message.fileID, fallback: message.filePath) { VoicePlayer.shared.toggle(message, path: path) }
            else { store.downloadMessageFile(message) }
        default: break
        }
    }
}


