import SwiftUI

struct StoryInteractionFilter: Hashable {
    enum Sort: String, CaseIterable, Identifiable {
        case recent, reactions, forwards
        var id: String { rawValue }
        var title: String {
            switch self { case .recent: return "最近观看"; case .reactions: return "回应优先"; case .forwards: return "转发优先" }
        }
    }
    var query = ""
    var onlyContacts = false
    var sort: Sort = .recent
    var reaction: MessageReaction?

    func normalized(personalStory: Bool) -> StoryInteractionFilter {
        var result = self
        result.query = personalStory ? query.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if personalStory { result.reaction = nil }
        else {
            result.onlyContacts = false
            if result.sort == .reactions { result.sort = .recent }
        }
        return result
    }
}

enum ForwardedContentTarget: Hashable, Identifiable {
    case message(chatID: Int64, messageID: Int64)
    case story(StoryFullID)

    enum Content {
        case message(MessageItem)
        case forumMessage(MessageItem, ForumTopicItem)
        case story(StoryItem)
    }

    var id: String {
        switch self {
        case let .message(chatID, messageID): return "message:\(chatID):\(messageID)"
        case let .story(key): return "story:\(key.posterChatID):\(key.storyID)"
        }
    }
}

struct StoryInteractionItem: Identifiable, Equatable {
    let id: String
    let actorID: Int64
    let actorIsChat: Bool
    let date: Date
    let kind: String
    let reaction: MessageReaction?
    let destination: ForwardedContentTarget?
    var detail: String {
        switch kind {
        case "storyInteractionTypeForward": return "转发了动态"
        case "storyInteractionTypeRepost": return "转发为新动态"
        default: return reaction == nil ? "看过" : "回应了动态"
        }
    }
    static func parse(_ raw: [String: Any]) -> StoryInteractionItem? {
        let actor = raw.object("actor_id")
        let actorIsChat = actor.string("@type") == "messageSenderChat"
        guard actorIsChat || actor.string("@type") == "messageSenderUser" else { return nil }
        let actorID = actor.int64(actorIsChat ? "chat_id" : "user_id")
        guard actorID != 0 else { return nil }
        let type = raw.object("type"), kind = type.string("@type")
        let destination: ForwardedContentTarget?
        switch kind {
        case "storyInteractionTypeView": destination = nil
        case "storyInteractionTypeForward":
            let message = type.object("message")
            let chatID = message.int64("chat_id"), messageID = message.int64("id")
            guard chatID != 0, messageID != 0 else { return nil }
            destination = .message(chatID: chatID, messageID: messageID)
        case "storyInteractionTypeRepost":
            let story = type.object("story")
            let chatID = story.int64("poster_chat_id"), storyID = story.int("id")
            guard chatID != 0, let id = Int32(exactly: storyID), id > 0 else { return nil }
            destination = .story(StoryFullID(posterChatID: chatID, storyID: id))
        default: return nil
        }
        let target = destination?.id ?? "view"
        return StoryInteractionItem(id: "\(actorIsChat ? "chat" : "user"):\(actorID):\(target)",
                                    actorID: actorID, actorIsChat: actorIsChat,
                                    date: Date(timeIntervalSince1970: TimeInterval(raw.int("interaction_date"))),
                                    kind: kind, reaction: MessageReaction(tdlib: type.object("chosen_reaction_type")),
                                    destination: destination)
    }
}

struct StoryInteractionPage {
    var filter = StoryInteractionFilter()
    var items: [StoryInteractionItem] = []
    var totalCount = 0
    var reactionCount = 0
    var forwardCount = 0
    var nextOffset = ""
    var visitedOffsets: Set<String> = []
    var loaded = false
    var isLoading = false
    var error: String?
    var requestID = UUID()
    var hasMore: Bool { loaded && !nextOffset.isEmpty }
}

struct StoryInteractionsView: View {
    @Bindable var store: TelegramStore
    let storyID: StoryFullID
    @Environment(\.dismiss) private var dismiss
    @State private var filter = StoryInteractionFilter()
    @State private var selectedDestination: ForwardedContentTarget?

    init(store: TelegramStore, storyID: StoryFullID) {
        self.store = store
        self.storyID = storyID
        _filter = State(initialValue: StoryInteractionFilter(sort: storyID.posterChatID == store.myUserID ? .recent : .forwards))
    }

    private var personalStory: Bool { storyID.posterChatID == store.myUserID }
    private var effectiveFilter: StoryInteractionFilter { filter.normalized(personalStory: personalStory) }
    private var canRead: Bool { store.canReadStoryInteractions(storyID) }
    private var title: String { personalStory ? "观看与回应" : "回应与转发" }
    private var primaryText: Color { personalStory ? WeUIStyle.primaryText : .white }
    private var secondaryText: Color { personalStory ? WeUIStyle.secondaryText : Color(white: 0.65) }
    private var accent: Color { personalStory ? WeColors.green : TelegramMediaStyle.accent }
    private var panel: Color { personalStory ? WeUIStyle.surface : TelegramMediaStyle.panel }
    private var background: Color { personalStory ? WeColors.canvas : TelegramMediaStyle.background }
    private var page: StoryInteractionPage? {
        guard let page = store.storyInteractionPages[storyID], page.filter == effectiveFilter else { return nil }
        return page
    }
    private var channelReactions: [MessageReaction] {
        var seen = Set<MessageReaction>()
        return ([.emoji("❤")] + (store.storyItems[storyID]?.suggestedReactions ?? []))
            .filter { seen.insert($0).inserted }
    }

    var body: some View {
        VStack(spacing: 0) {
            if personalStory { WeChatSheetHeader(title: title, leadingTitle: "关闭") }
            List {
                if !canRead {
                    Text("当前动态不可读取互动列表，或你已没有查看权限。")
                        .foregroundStyle(secondaryText).listRowBackground(panel)
                } else {
                    filters
                    if personalStory, store.storyItems[storyID]?.hasExpiredViewers == true {
                        Section {
                            Text("部分观看记录已过期，仍可查看服务器保留的回应和转发。")
                                .font(.footnote).foregroundStyle(secondaryText)
                        }.listRowBackground(panel)
                    }
                    results
                }
            }
            .listStyle(.insetGrouped).scrollContentBackground(.hidden)
        }
        .foregroundStyle(primaryText).background(background).tint(accent)
        .preferredColorScheme(personalStory ? .light : .dark)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar(personalStory ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if !personalStory {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
        .fullScreenCover(item: $selectedDestination) { destination in
            NavigationStack {
                ForwardedContentView(store: store, destination: destination)
            }
        }
        .task(id: canRead ? effectiveFilter : nil) {
            guard canRead else { return }
            if !effectiveFilter.query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            store.loadStoryInteractions(storyID, filter: effectiveFilter, refresh: true)
        }
    }

    @ViewBuilder private var filters: some View {
        if personalStory {
            Section {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(secondaryText).accessibilityHidden(true)
                    TextField("搜索观看者", text: $filter.query).submitLabel(.search)
                        .accessibilityLabel("搜索观看者的姓名或用户名")
                }.frame(minHeight: 44)
                Toggle("仅联系人", isOn: $filter.onlyContacts)
                Picker("排序", selection: $filter.sort) {
                    ForEach(StoryInteractionFilter.Sort.allCases) { Text($0.title).tag($0) }
                }
            }.listRowBackground(panel)
        } else {
            Section {
                Picker("回应类型", selection: $filter.reaction) {
                    Text("全部回应与转发").tag(nil as MessageReaction?)
                    ForEach(channelReactions, id: \.self) { reaction in
                        Text(reactionTitle(reaction)).tag(Optional(reaction))
                    }
                }.frame(minHeight: 44)
                Picker("排序", selection: $filter.sort) {
                    Text("最近互动").tag(StoryInteractionFilter.Sort.recent)
                    Text("转发优先").tag(StoryInteractionFilter.Sort.forwards)
                }.frame(minHeight: 44)
            } footer: {
                Text("频道与群组的观看者身份不显示。这里只列出 Telegram 返回的回应、公开转发和转发动态，并非完整观看名单。")
                    .foregroundStyle(secondaryText)
            }.listRowBackground(panel)
        }
    }

    @ViewBuilder private var results: some View {
        if let page {
            if page.loaded {
                Section {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("约 \(page.totalCount) 条记录")
                        Text("回应 \(page.reactionCount) · 转发 \(page.forwardCount)")
                    }.font(.footnote).foregroundStyle(secondaryText)
                }.listRowBackground(panel)
            }
            Section {
                ForEach(page.items) { item in interactionRow(item) }
                if page.loaded && page.items.isEmpty && page.error == nil {
                    Text(personalStory ? (effectiveFilter.query.isEmpty ? "暂无观看与回应记录" : "没有匹配的记录") : "暂无符合筛选的回应或公开转发")
                        .foregroundStyle(secondaryText).frame(maxWidth: .infinity, minHeight: 100)
                }
                if page.isLoading {
                    HStack { Spacer(); ProgressView("正在加载…"); Spacer() }.frame(minHeight: 50)
                }
                if let error = page.error {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).font(.system(size: 14)).foregroundStyle(.red)
                        Button("重试") { load() }.frame(minHeight: 44)
                    }.padding(.vertical, 8)
                } else if page.hasMore && !page.isLoading {
                    Button("加载更多") { load() }.frame(maxWidth: .infinity, minHeight: 44)
                } else if page.loaded && !page.items.isEmpty && !page.isLoading {
                    Text("已显示服务器返回的全部记录").font(.footnote).foregroundStyle(secondaryText)
                }
            }.listRowBackground(panel)
        } else { ProgressView("正在加载…").frame(maxWidth: .infinity, minHeight: 100).listRowBackground(panel) }
    }

    private func load() { store.loadStoryInteractions(storyID, filter: effectiveFilter) }
    private func reactionTitle(_ reaction: MessageReaction) -> String {
        switch reaction {
        case let .emoji(value): return value == "❤" ? "❤ 爱心" : value
        case .customEmoji: return "自定义回应 \((channelReactions.firstIndex(of: reaction) ?? 0) + 1)"
        }
    }
    private func name(_ item: StoryInteractionItem) -> String {
        item.actorIsChat ? store.title(for: item.actorID) : (store.userNames[item.actorID] ?? "用户 \(item.actorID)")
    }
    @ViewBuilder private func interactionRow(_ item: StoryInteractionItem) -> some View {
        if let destination = item.destination {
            Button { selectedDestination = destination } label: {
                interactionRowContent(item)
            }
            .buttonStyle(WeUICellButtonStyle())
            .accessibilityHint(item.kind == "storyInteractionTypeRepost" ? "打开转发后的动态" : "定位转发后的消息")
        } else {
            interactionRowContent(item)
        }
    }

    private func interactionRowContent(_ item: StoryInteractionItem) -> some View {
        HStack(spacing: 12) {
            Avatar(name: name(item), group: item.actorIsChat, size: 42, photoPath: store.avatarPath(for: item.actorID))
            VStack(alignment: .leading, spacing: 5) {
                Text(name(item)).font(.system(size: 16)).foregroundStyle(primaryText)
                Text("\(item.detail) · \(item.date.weChatTime)").font(.footnote).foregroundStyle(secondaryText)
            }
            Spacer(minLength: 0)
            if let reaction = item.reaction {
                MessageReactionImage(store: store, reaction: reaction, size: 23)
                    .accessibilityLabel("回应：\(reactionTitle(reaction))")
            } else if item.kind != "storyInteractionTypeView" {
                Image(systemName: item.kind == "storyInteractionTypeRepost" ? "arrow.2.squarepath" : "arrowshape.turn.up.right")
                    .foregroundStyle(secondaryText).accessibilityHidden(true)
            }
            if item.destination != nil {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(secondaryText).accessibilityHidden(true)
            }
        }.padding(.vertical, 5).frame(minHeight: 44).contentShape(Rectangle())
    }
}

/// A selected public forward opens in place, without losing the underlying interaction filters.
struct ForwardedContentView: View {
    @Bindable var store: TelegramStore
    let destination: ForwardedContentTarget
    @Environment(\.dismiss) private var dismiss
    @State private var content: ForwardedContentTarget.Content?
    @State private var error: String?
    @State private var requestToken: String?
    @State private var loading = false
    @State private var requestID = UUID()
    @State private var accountID: Int64?

    var body: some View {
        Group {
            if let content {
                switch content {
                case let .message(message):
                    ChatView(store: store, chatID: message.chatID)
                case let .forumMessage(message, topic):
                    ForumTopicView(store: store, chatID: message.chatID, topic: topic, initialMessageID: message.id)
                case let .story(story):
                    StoryViewer(store: store, posters: [StoryPosterItem(chatID: story.posterChatID, stories: [
                        StoryInfoItem(id: story.id, date: story.date, isForCloseFriends: story.isCloseFriends, isLive: false)
                    ], maxReadStoryID: 0, order: 0, canBeArchived: false)],
                                startChatID: story.posterChatID, startStoryID: story.id)
                }
            } else {
                VStack(spacing: 0) {
                    WeChatSheetHeader(title: "查看转发", leadingTitle: "返回")
                    Spacer()
                    if loading { ProgressView("正在读取转发内容…") }
                    if let error {
                        Text(error).font(.subheadline).foregroundStyle(WeUIStyle.secondaryText)
                            .multilineTextAlignment(.center).padding(.horizontal, 24)
                        Button("重试", action: load).frame(minHeight: 44).padding(.top, 12)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity).background(WeUIStyle.background).tint(WeColors.green)
                .preferredColorScheme(.light)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { if content == nil && !loading { load() } }
        .onDisappear { cancelRequest() }
        .onChange(of: store.myUserID) { _, userID in
            if let accountID, userID != accountID { dismiss() }
        }
        .onChange(of: store.stage) { _, stage in
            if stage != .ready { dismiss() }
        }
    }

    private func load() {
        guard !loading else { return }
        let id = UUID()
        requestID = id; accountID = store.myUserID; loading = true; error = nil
        requestToken = store.loadForwardedContent(destination) { result, failure in
            guard requestID == id, accountID == store.myUserID, store.stage == .ready else { return }
            loading = false; requestToken = nil; error = failure
            if let result, case let .message(message) = result {
                store.jumpToMessage(message.id, in: message.chatID)
            }
            content = result
        }
    }

    private func cancelRequest() {
        requestID = UUID()
        if let requestToken { store.cancelForwardedContentLoading(requestToken) }
        requestToken = nil; loading = false
    }
}
