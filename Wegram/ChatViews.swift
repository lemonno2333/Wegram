import SwiftUI
import UIKit
import PhotosUI
import AVKit
import QuickLook
import UniformTypeIdentifiers
import CoreTransferable

// Classify supergroups before opening history: an administered channel DM group
// must only ever request one user's topic, never the unscoped chat history.
struct ChatView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var classificationError: String?
    @State private var classifying = false
    private var needsClassification: Bool {
        store.chat(by: chatID)?.supergroupID != nil && store.directInfo(in: chatID) == nil
    }
    var body: some View {
        Group {
            if needsClassification {
                VStack(spacing: 0) {
                    PageHeader(title: store.chat(by: chatID)?.title ?? "聊天")
                    Spacer()
                    if classifying { ProgressView("正在加载聊天…") }
                    if let classificationError {
                        GroupSettingsError(text: classificationError)
                        Button("重新加载", action: classify).padding(16)
                    }
                    Spacer()
                }.background(WeUIStyle.background).toolbar(.hidden, for: .navigationBar)
            } else if store.isDirectMessagesInbox(chatID) {
                DirectMessagesInboxView(store: store, chatID: chatID)
            } else if store.isDirectMessagesChat(chatID) {
                DirectConversationView(store: store, key: DirectMessageKey(chatID: chatID, topicID: 0))
            } else if store.isForumChat(chatID) { ForumChatView(store: store, chatID: chatID) }
            else { StandardChatView(store: store, chatID: chatID) }
        }.task(id: chatID) { if needsClassification { classify() } }
    }
    private func classify() {
        guard !classifying else { return }
        classifying = true; classificationError = nil
        store.loadSupergroupInfo(in: chatID) { error in classifying = false; classificationError = error }
    }
}

/// The latest viewport report. A reference box: mutating it does not invalidate the view.
private final class ChatViewportBox {
    var position: ChatReadingPosition?
    var visibleMessageIDs: [Int64] = []
}

private struct StandardChatView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var chatSession = UUID()
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var composerContext = ComposerContext()
    @State private var isSendingText = false
    @State private var draftReady = false
    @State private var voiceInputMode = false
    @State private var showDetails = false
    @State private var senderProfileRoute: MessageSenderRoute?
    @State private var showFilePicker = false
    @State private var showPhotoPicker = false
    @StateObject private var pendingMedia = PendingChatMedia()
    @StateObject private var pendingFile = PendingChatFile()
    @State private var importingFile = false
    @State private var showCamera = false
    @State private var showCallOptions = false
    @State private var stickerPreview: InputStickerPreview?
    @State private var inputPanel: ChatInputPanel?
    @State private var isDraftFocused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var headerTitleSize: CGFloat = 17
    @ScaledMetric(relativeTo: .caption2) private var headerSubtitleSize: CGFloat = 11
    @State private var keyboardPanelHeight: CGFloat = 268
    @State private var chatViewportSize: CGSize = .zero
    @State private var headerHeight: CGFloat = 44
    @State private var inputBarHeight: CGFloat = 56
    @State private var attachmentStripHeight: CGFloat = 0
    @State private var replyKeyboardContentHeight: CGFloat = 0
    @State private var pendingAttachment: AttachmentDraft?
    @State private var cameraAttachment: AttachmentDraft?
    @State private var replyingTo: MessageItem?
    @State private var editingMessage: MessageItem?
    @State private var stashedDraft = ""
    @State private var deletingMessage: MessageItem?
    @State private var deleteOptions: (forSelf: Bool, forAll: Bool) = (true, false)
    @State private var translatingMessage: MessageItem?
    @State private var reportingMessage: MessageItem?
    @State private var forwardingMessage: MessageItem?
    @State private var statisticsMessage: MessageItem?
    @State private var pollStatisticsMessage: MessageItem?
    @State private var transferMessage: MessageItem?
    @State private var previewDocument: URL?
    @State private var expandedAlbumIDs: Set<Int64> = []
    @State private var isAtLatest = false
    @State private var returnPositions: [ChatReadingPosition] = []
    /// Updated on every scroll report; kept out of SwiftUI state so scrolling does not
    /// re-run this body and rebuild the history rows each frame.
    @State private var viewport = ChatViewportBox()
    @StateObject private var voiceInput = VoiceInputController()
    @State private var voiceDragOffset: CGFloat = 0
    @State private var showScheduleSheet = false
    @State private var showScheduledList = false
    @State private var replyKeyboardHidden = false
    @State private var callbackPassword = ""
    @State private var showCallbackPassword = false
    @State private var showContactPicker = false
    @State private var showGiftPicker = false
    @State private var threadMessage: MessageItem?
    @State private var tagEditTarget: Int64?
    @State private var showLocationPicker = false
    @State private var viewedLocation: LocationItem?
    @State private var selectedMessageEffect: MessageEffectItem?
    @State private var showMessageEffectPicker = false
    @State private var showPollComposer = false
    @State private var showSavedPicker = false
    @State private var showQuickReplyPicker = false
    @State private var selectingMessages = false
    @State private var selectedMessageIDs: Set<Int64> = []
    @State private var selectionRevision = 0
    @State private var showForwardSelection = false
    @State private var confirmDeleteSelection = false
    @State private var showForwardPreview = false
    @State private var repickForwardRecipientAfterPreview = false
    @State private var repickingForwardRecipient = false

    @State private var messageColumnWidth: CGFloat = 240

    private var composerPlaceholder: String { store.replyMarkupPlaceholder(for: chatID) }

    private var chat: ChatItem? { store.chat(by: chatID) }
    /// messageSchedulingStateSendWhenOnline applies to private chats only.
    private var canScheduleWhenOnline: Bool {
        guard let chat, !chat.isGroup, !chat.isChannel, !chat.isSecret, !chat.isSavedMessages else { return false }
        return chat.userID != nil
    }
    private var items: [MessageItem] { store.historyMessages(in: chatID) }
    private var history: ChatHistoryWindow { store.chatHistories[chatID] ?? ChatHistoryWindow() }

    @ViewBuilder
    private var pinnedMessageIndicator: some View {
        let pinnedCount = store.pinnedMessageLists[chatID]?.count ?? 0
        let maxVisibleCount = 4
        let currentIndex = pinnedCount > 0
            ? store.pinnedMessageIndices[chatID, default: 0] % pinnedCount
            : 0
        let startIndex = pinnedCount > maxVisibleCount
            ? min(max(currentIndex - 1, 0), pinnedCount - maxVisibleCount)
            : 0
        let selectedIndex = currentIndex - startIndex

        if pinnedCount > 1 {
            VStack(spacing: 2) {
                if pinnedCount > maxVisibleCount {
                    pinnedMessageFadeSegment
                }
                ForEach(0..<min(pinnedCount, maxVisibleCount), id: \.self) { index in
                    Capsule()
                        .fill(index == selectedIndex ? WeColors.green : WeColors.secondary.opacity(0.25))
                        .frame(width: 3, height: 3)
                }
                if pinnedCount > maxVisibleCount {
                    pinnedMessageFadeSegment
                }
            }
        }
    }

    private var pinnedMessageFadeSegment: some View {
        Capsule()
            .fill(
                LinearGradient(
                    colors: [WeColors.secondary.opacity(0.05), WeColors.secondary.opacity(0.55), WeColors.secondary.opacity(0.05)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 3, height: 6)
    }
    private var displayGroups: [[MessageItem]] {
        var groups: [[MessageItem]] = []
        for message in items {
            if let albumID = message.mediaAlbumID, message.kind == .photo,
               let lastIndex = groups.indices.last,
               groups[lastIndex].first?.mediaAlbumID == albumID,
               groups[lastIndex].first?.chatID == message.chatID,
               groups[lastIndex].allSatisfy({ $0.kind == .photo }) {
                groups[lastIndex].append(message)
            } else {
                groups.append([message])
            }
        }
        return groups
    }
    /// WeChat inserts a time label when more than five minutes pass between messages.
    private var historyRows: [ChatHistoryRow] {
        var rows: [ChatHistoryRow] = []
        var previous: MessageItem?
        var didShowUnread = false
        for group in displayGroups {
            guard let first = group.first else { continue }
            let targetInAlbum = history.scrollRequest?.highlight == true &&
                group.contains { $0.id == history.scrollRequest?.messageID }
            let expanded = targetInAlbum || (first.mediaAlbumID.map { expandedAlbumIDs.contains($0) } ?? false)
            let pieces = expanded ? group.map { [$0] } : [group]
            for (index, piece) in pieces.enumerated() {
                let message = piece[0]
                let continues = previous.map {
                    !$0.outgoing && !message.outgoing && $0.senderID == message.senderID &&
                    $0.kind != .service && message.date.timeIntervalSince($0.date) < 300
                } ?? false
                let unread = !didShowUnread && history.unreadBoundary.map { boundary in
                    piece.contains { $0.id > boundary && !$0.outgoing }
                } == true
                if previous.map({ message.date.timeIntervalSince($0.date) > 300 ||
                                  !Calendar.current.isDate($0.date, inSameDayAs: message.date) }) ?? true {
                    rows.append(ChatHistoryRow(id: "date:\(message.id)", messages: [], heading: message.date.weChatMessageTime))
                }
                if unread {
                    didShowUnread = true
                    rows.append(ChatHistoryRow(id: "unread", messages: [], heading: "以下为新消息"))
                }
                let id = !expanded && group.count > 1
                    ? "album:\(first.mediaAlbumID ?? first.id)" : "message:\(message.id)"
                rows.append(ChatHistoryRow(id: id, messages: piece,
                                           album: group.count > 1 && index == 0 ? group : nil,
                                           expandedAlbum: expanded && index == 0 && group.count > 1,
                                           continuesSender: continues,
                                           showAvatar: true))
                previous = piece.last
            }
        }
        return rows
    }

    private func navigateToMessage(_ id: Int64, rememberOrigin: Bool = false) {
        if rememberOrigin, let position = viewport.position {
            returnPositions.append(position)
        }
        if let message = items.first(where: { $0.id == id }), let album = message.mediaAlbumID {
            expandedAlbumIDs.insert(album)
        }
        store.jumpToMessage(id, in: chatID)
    }

    private func updateViewport(_ report: ChatHistoryViewport) {
        viewport.position = report.position
        viewport.visibleMessageIDs = report.visibleMessageIDs
        store.updateHistoryViewport(report, in: chatID)
        if isAtLatest != report.atLatest {
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)) { isAtLatest = report.atLatest }
        }
        if report.nearOlder { store.loadOlderMessages(in: chatID) }
        if report.nearNewer { store.loadNewerMessages(in: chatID) }
        // Persisting the position and reporting reads once the list settles keeps the
        // UserDefaults writes and viewMessages requests off the scrolling frames.
        guard report.settled else { return }
        store.saveReadingPosition(report.position, atLatest: report.atLatest, in: chatID)
        store.markVisibleMessagesRead(report.visibleMessageIDs, in: chatID)
    }

    private func swipeReply(for row: ChatHistoryRow) -> ChatHistorySwipeReply? {
        guard row.heading == nil, let message = row.messages.first,
              let threshold = swipeReplyThreshold(for: message, albumMessages: row.album,
                                                  isExpandedAlbum: row.expandedAlbum) else { return nil }
        return ChatHistorySwipeReply(threshold: threshold) { beginReply(to: message) }
    }

    private func historyRow(_ row: ChatHistoryRow) -> AnyView {
        if let heading = row.heading {
            return AnyView(Text(heading).font(.system(size: 13))
                .foregroundStyle(store.chatBackgroundIsDark(for: chatID) ? Color.white.opacity(0.7) : WeColors.secondary)
                .padding(.vertical, 2).frame(maxWidth: .infinity))
        }
        let message = row.messages[0]
        return AnyView(messageRow(message, continuesSenderGroup: row.continuesSender,
                                  showAvatar: row.showAvatar, albumMessages: row.album,
                                  isExpandedAlbum: row.expandedAlbum,
                                  onExpandAlbum: {
                                      guard let albumID = message.mediaAlbumID else { return }
                                      if expandedAlbumIDs.contains(albumID) { expandedAlbumIDs.remove(albumID) }
                                      else { expandedAlbumIDs.insert(albumID) }
                                  }).environment(\.messageMediaUsesViewport, true))
    }

    /// WeChat titles groups "群名(人数)"; the typing indicator takes over the subtitle line.
    private var headerTitle: String {
        let title = store.title(for: chatID)
        if chat?.isGroup == true || chat?.isChannel == true {
            return store.memberCount(for: chatID).map { "\(title)(\($0))" } ?? title
        }
        return title
    }

    private var headerSubtitle: String? {
        if chat?.isSecret == true {
            return store.isSecretChatClosed(chat) ? "秘密聊天 · 已结束" : "秘密聊天"
        }
        if let action = store.chatActionText(for: chatID) { return action }
        if chat?.isGroup == true || chat?.isChannel == true { return nil }
        if let userID = chat?.userID, !(chat?.isSavedMessages ?? false) {
            return store.userStatusText(for: userID)
        }
        return nil
    }

    /// The chat scaffold (header, history, composer, panels). Extracted from `body`
    /// so the type checker does not have to solve one enormous expression.
    private var scaffold: some View {
        GeometryReader { outer in
            let safeTop = outer.safeAreaInsets.top
            WegramContentRegion {
                GeometryReader { geometry in
                    VStack(spacing: 0) {
                        ZStack(alignment: .top) {
                            historyArea(topObstruction: safeTop + headerHeight)
                            headerArea
                                .padding(.top, safeTop)
                                .background(ChatNavigationMaterial())
                        }
                        composerArea
                    }
                    .background {
                        WegramKeyboardObserver(enabled: isDraftFocused) { height in
                            if height > 0 { keyboardPanelHeight = height }
                        }
                    }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        chatViewportSize = CGSize(width: size.width, height: max(0, size.height - safeTop))
                        messageColumnWidth = max(1, size.width - 24)
                    }
                }
            }
            .ignoresSafeArea(.container, edges: .top)
        }
    }

    private var headerArea: some View {
        VStack(spacing: 0) {
            header
            ChatActionBarView(store: store, chatID: chatID)
            if chat?.isSavedMessages == true {
                if let topic = store.selectedSavedTopic { savedTopicHeader(topic) }
                else { savedMessagesTagBar }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
    }

    /// Panels share the space left by the measured header, attachments and composer.
    /// Reserve some visible history even in a short, partially folded viewport.
    private var panelCapacity: CGFloat {
        let remaining = max(0, chatViewportSize.height - headerHeight - inputBarHeight - attachmentStripHeight)
        return max(0, remaining - min(96, remaining * 0.25))
    }

    private var customPanelHeight: CGFloat { min(keyboardPanelHeight, panelCapacity) }
    private var inlineResultsHeight: CGFloat { min(340, panelCapacity) }
    private var showsInlineResults: Bool {
        !voiceInputMode && inputPanel == nil && store.inlineQuerySession?.chatID == chatID
    }

    /// The pinned/scheduled banners plus the message history and its error strip.
    /// Saved Messages swaps in the tag-filtered result list when a tag is selected.
    @ViewBuilder
    private func historyArea(topObstruction: CGFloat) -> some View {
        if chat?.isSavedMessages == true, let topic = store.selectedSavedTopic {
            savedTopicResultsArea(topic).padding(.top, topObstruction)
        } else if chat?.isSavedMessages == true, let tag = store.savedMessagesTagFilter {
            savedMessagesTagResultsArea(tag).padding(.top, topObstruction)
        } else if chat?.isSavedMessages == true, !store.savedMessageTopics.isEmpty {
            savedMessagesTopicsArea.padding(.top, topObstruction)
        } else {
            standardHistoryArea(topObstruction: topObstruction)
        }
    }

    private func standardHistoryArea(topObstruction: CGFloat) -> some View {
        let hasBanners = (store.activeLiveLocation?.chatID == chatID && store.activeLiveLocation?.topicID == nil)
            || store.pinnedMessage(for: chatID) != nil || chat?.hasScheduledMessages == true
            || !(store.scheduledMessages[chatID] ?? []).isEmpty
        let coveredTop = hasBanners ? 0 : topObstruction
        return VStack(spacing: 0) {
                if let live = store.activeLiveLocation, live.chatID == chatID, live.topicID == nil {
                    LiveLocationBanner(session: live, stopping: store.stoppingLiveLocation) {
                        store.stopLiveLocation()
                    }
                }
                if let pinned = store.pinnedMessage(for: chatID) {
                    pinnedBanner(pinned)
                }
                if chat?.hasScheduledMessages == true || !(store.scheduledMessages[chatID] ?? []).isEmpty {
                    scheduledBanner
                }
                ZStack(alignment: .bottomTrailing) {
                    // Media views read their own download state; only names, avatars, ranks
                    // and selection need visible rows reconfigured.
                    ChatHistoryList(rows: historyRows, reachedNewest: history.reachedNewest,
                                    topObstruction: coveredTop, appearanceRevision: store.messageAppearanceRevision &+ selectionRevision &* 31,
                                    ready: store.chatHistories[chatID] != nil && !history.loadingInitial,
                                    scrollRequest: history.scrollRequest,
                                    content: historyRow, swipeReply: swipeReply, onViewport: updateViewport)
                        .simultaneousGesture(TapGesture().onEnded { dismissInput() })
                    if history.loadingInitial {
                        ProgressView("正在加载消息…").padding(16)
                            .background(WeColors.bar, in: RoundedRectangle(cornerRadius: 12))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if items.isEmpty && history.error == nil {
                        EmptyState(text: "暂无消息").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if !items.isEmpty && (!isAtLatest || !history.reachedNewest || !returnPositions.isEmpty) {
                        Button {
                            if let origin = returnPositions.popLast() {
                                store.navigateHistory(in: chatID, to: .message(origin.messageID, offset: origin.offset, highlight: false))
                            } else {
                                store.navigateHistory(in: chatID, to: .latest)
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
                                .foregroundStyle(WeColors.green).background(WeUIStyle.surface, in: Capsule())
                                .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(returnPositions.isEmpty ? "回到最新消息" : "返回之前的阅读位置")
                        .padding(12)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if !selectingMessages && !items.isEmpty { unreadJumpPills.padding(.top, coveredTop) }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86),
                           value: [chat?.unreadMentionCount ?? 0, chat?.unreadReactionCount ?? 0])
                .background(ChatBackgroundView(store: store, chatID: chatID))
                if let error = history.error {
                    HStack {
                        Text(error).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        Spacer()
                        Button("重试") { store.retryHistory(in: chatID) }.font(.system(size: 13))
                    }.padding(10).background(WeColors.bar)
                }
            }
            .padding(.top, hasBanners ? topObstruction : 0)
    }

    /// WeChat's 「有人@我」 pill on the trailing edge (Telegram's @ and ❤ chat buttons):
    /// a tap opens the oldest unread one, a long press marks them all as read.
    @ViewBuilder private var unreadJumpPills: some View {
        let mentions = chat?.unreadMentionCount ?? 0, reactions = chat?.unreadReactionCount ?? 0
        VStack(alignment: .trailing, spacing: 8) {
            if mentions > 0 {
                unreadJumpPill(mentions > 1 ? "\(mentions)条消息@我" : "有人@我", kind: .mention,
                               accessibility: "跳到@我的消息，共\(mentions)条")
            }
            if reactions > 0 {
                unreadJumpPill("\(reactions)条新回应", kind: .reaction,
                               accessibility: "跳到新回应，共\(reactions)条")
            }
        }
        .padding(.top, 12)
    }

    private func unreadJumpPill(_ title: String, kind: UnreadJumpKind, accessibility: String) -> some View {
        Button { store.jumpToNextUnread(kind, in: chatID) } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold))
                Text(title).font(.system(size: 14))
            }
            .foregroundStyle(WeColors.green)
            .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 8)
            .background(WeUIStyle.surface, in: UnevenRoundedRectangle(topLeadingRadius: 17, bottomLeadingRadius: 17))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { store.readAllUnread(kind, in: chatID) } label: {
                Label(kind == .mention ? "全部@我标为已读" : "全部回应标为已读", systemImage: "checkmark.circle")
            }
        }
        .accessibilityLabel(accessibility)
        .accessibilityIdentifier(kind == .mention ? "chat.unreadMentions" : "chat.unreadReactions")
        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
    }

    /// Telegram's Saved Messages tag bar: reaction chips that filter the history.
    /// Rendered WeChat-style as a rounded, scrollable chip row under the title bar.
    @ViewBuilder
    private var savedMessagesTagBar: some View {
        if !store.savedMessageTags.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    savedMessagesTagChip(nil)
                    ForEach(store.savedMessageTags) { tag in
                        savedMessagesTagChip(tag)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .background(WeColors.bar)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
        }
    }

    private func savedMessagesTagChip(_ tag: SavedMessageTagItem?) -> some View {
        let selected = tag?.key == store.savedMessagesTagFilter?.key
        return Button {
            store.selectSavedMessageTag(selected ? nil : tag)
        } label: {
            HStack(spacing: 5) {
                if let tag {
                    if tag.customEmojiID != 0 {
                        if let path = store.savedMessageTagStickerPath(tag) {
                            StickerMedia(path: path, format: .webp, fallback: "🔖",
                                         displaySize: 18, playback: .still)
                                .frame(width: 18, height: 18)
                        } else {
                            Text("🔖").font(.system(size: 14))
                        }
                    } else {
                        Text(tag.emoji).font(.system(size: 15))
                    }
                } else {
                    Image(systemName: "square.grid.2x2").font(.system(size: 12, weight: .medium))
                }
                if tag == nil {
                    Text("全部").font(.system(size: 14))
                }
                if let tag, tag.count > 0 {
                    Text("\(tag.count)")
                        .font(.system(size: 12))
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : WeColors.secondary)
                }
            }
            .foregroundStyle(selected ? Color.white : WeUIStyle.primaryText)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(selected ? WeColors.green : WeUIStyle.surface, in: Capsule())
            .overlay {
                if !selected { Capsule().stroke(WeUIStyle.separator, lineWidth: 0.5) }
            }
            .accessibilityLabel(tag == nil ? "全部" : (tag!.emoji.isEmpty ? "标签" : tag!.emoji))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .buttonStyle(.plain)
    }

    /// The tag-filtered Saved Messages list (searchSavedMessages results).
    private func savedMessagesTagResultsArea(_ tag: SavedMessageTagItem) -> some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if store.savedMessagesTagResults.isEmpty && !store.savedMessagesTagLoading {
                    EmptyState(text: "没有带此标签的消息").padding(.top, 60)
                }
                ForEach(store.savedMessagesTagResults) { message in
                    messageRow(message, continuesSenderGroup: false, showAvatar: false)
                        .id(message.id)
                }
                if store.savedMessagesTagLoading {
                    ProgressView().padding(.vertical, 16)
                } else if !store.savedMessagesTagResults.isEmpty && !store.savedMessagesTagReachedEnd {
                    Button("加载更多") { store.loadMoreSavedMessageTagResults() }
                        .font(.system(size: 14)).foregroundStyle(WeColors.green)
                        .padding(.vertical, 12)
                } else if !store.savedMessagesTagResults.isEmpty {
                    Text("没有更多了").font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                        .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 12)
        }
        .background(ChatBackgroundView(store: store, chatID: chatID))
    }

    /// Header strip shown while a Saved Messages topic is open: a WeChat-style back row.
    private func savedTopicHeader(_ topic: SavedMessageTopicItem) -> some View {
        let display = store.savedTopicDisplay(topic)
        return HStack(spacing: 8) {
            Button {
                store.selectSavedTopic(nil)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                    Text("返回").font(.system(size: 15))
                }
                .foregroundStyle(WeColors.green)
            }
            .buttonStyle(.plain)
            Spacer()
            Text(display.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
            Spacer()
            Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).opacity(0)
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(WeColors.bar)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
    }

    /// The Saved Messages topic list (loadSavedMessagesTopics), rendered as WeChat chat rows.
    private var savedMessagesTopicsArea: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(store.savedMessageTopics) { topic in
                    savedTopicRow(topic)
                }
                if store.savedMessagesTopicsLoading {
                    ProgressView().padding(.vertical, 16)
                } else if !store.savedMessagesTopicsReachedEnd {
                    Button("加载更多") { store.loadSavedMessagesTopics(force: true) }
                        .font(.system(size: 14)).foregroundStyle(WeColors.green)
                        .padding(.vertical, 12)
                }
            }
            .background(WeUIStyle.surface)
        }
        .background(WeUIStyle.background)
    }

    private func savedTopicRow(_ topic: SavedMessageTopicItem) -> some View {
        let display = store.savedTopicDisplay(topic)
        return Button {
            store.selectSavedTopic(topic)
        } label: {
            HStack(spacing: 12) {
                savedTopicAvatar(display)
                    .overlay(alignment: .topTrailing) {
                        if topic.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(3)
                                .background(WeColors.green, in: Circle())
                                .offset(x: 4, y: -4)
                        }
                    }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(display.title).font(.system(size: 16, weight: .medium))
                            .foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                        Spacer(minLength: 5)
                        if let date = display.date {
                            Text(date.weChatTime).font(.system(size: 12))
                                .foregroundStyle(WeUIStyle.tertiaryText)
                        }
                    }
                    HStack(spacing: 4) {
                        Text(display.preview.isEmpty ? " " : display.preview)
                            .font(.system(size: 14)).foregroundStyle(WeUIStyle.tertiaryText).lineLimit(1)
                        Spacer(minLength: 5)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.leading, 16).padding(.trailing, 15)
            .frame(height: 72)
            .background(topic.isPinned ? WeUIStyle.dynamic(light: Color(red: 0.929, green: 0.929, blue: 0.929),
                                                           dark: Color(red: 30 / 255, green: 30 / 255, blue: 30 / 255)) : WeUIStyle.surface)
            .overlay(alignment: .bottomTrailing) {
                Rectangle().fill(WeUIStyle.subtleFill(0.102))
                    .frame(height: 0.5).padding(.leading, 76)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func savedTopicAvatar(_ display: SavedTopicDisplay) -> some View {
        if display.isMyNotes {
            RoundedRectangle(cornerRadius: 5).fill(WeColors.green)
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 20, weight: .medium)).foregroundStyle(.white)
                }
        } else if display.isAuthorHidden {
            RoundedRectangle(cornerRadius: 5).fill(Color(red: 0.62, green: 0.65, blue: 0.70))
                .frame(width: 48, height: 48)
                .overlay {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 19, weight: .medium)).foregroundStyle(.white)
                }
        } else {
            Avatar(name: display.title, group: display.isGroup, size: 48,
                   photoPath: display.avatarPath, assetName: display.avatarAssetName)
        }
    }

    /// The messages of the opened Saved Messages topic (getSavedMessagesTopicHistory).
    private func savedTopicResultsArea(_ topic: SavedMessageTopicItem) -> some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if store.savedTopicMessages.isEmpty && !store.savedTopicLoading {
                    EmptyState(text: "此话题暂无消息").padding(.top, 60)
                }
                ForEach(store.savedTopicMessages) { message in
                    messageRow(message, continuesSenderGroup: false, showAvatar: false)
                        .id(message.id)
                }
                if store.savedTopicLoading {
                    ProgressView().padding(.vertical, 16)
                } else if !store.savedTopicMessages.isEmpty && !store.savedTopicReachedEnd {
                    Button("加载更多") { store.loadMoreSavedTopicMessages() }
                        .font(.system(size: 14)).foregroundStyle(WeColors.green)
                        .padding(.vertical, 12)
                } else if !store.savedTopicMessages.isEmpty {
                    Text("没有更多了").font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                        .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 12)
        }
        .background(ChatBackgroundView(store: store, chatID: chatID))
    }

    /// The attachment progress strip, the input bar and the emoji/more panels.
    @ViewBuilder
    private var composerArea: some View {
        if selectingMessages {
            selectionActionBar
        } else if store.pendingBotStarts[chatID] != nil {
            Button { store.confirmBotStart(in: chatID) } label: {
                HStack(spacing: 8) {
                    if store.botStartsSending.contains(chatID) { ProgressView().controlSize(.small) }
                    Text("开始")
                }
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(WeUIStyle.brand)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(WeColors.bar)
            }
            .buttonStyle(WeUICellButtonStyle())
            .disabled(store.botStartsSending.contains(chatID))
            .accessibilityLabel("开始使用机器人")
        } else if let chat, chat.canJoinPublicChat {
            joinComposer(chat)
        } else if let blocked = chat?.sendBlockedNotice {
            blockedComposer(text: blocked)
        } else {
            availableComposer
        }
    }

    private var availableComposer: some View {
        VStack(spacing: 0) {
            composerAttachmentStrips
            if showsInlineResults, let session = store.inlineQuerySession {
                InlineResultsPanel(store: store, session: session,
                                   onSend: { item, hide in
                                       store.sendInlineQueryResult(item, hideViaBot: hide)
                                       draft = ""
                                       isDraftFocused = true
                                   },
                                   onClose: {
                                       store.clearInlineQuery()
                                       draft = ""
                                   })
                    .frame(height: inlineResultsHeight)
                    .clipped()
                    .transition(.move(edge: .bottom))
            }
            ChatInputSuggestions(store: store, chatID: chatID, context: composerContext,
                                 enabled: isDraftFocused && !isSendingText && pendingMedia.items.isEmpty && pendingFile.url == nil && !importingFile && store.pendingForward?.destinationChatID != chatID && editingMessage == nil && !voiceInputMode && inputPanel == nil && !showsInlineResults && chat?.canSendText == true,
                                 maxHeight: panelCapacity) { command in
                sendComposerText(command)
            }
            inputBar
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { inputBarHeight = $0 }
            if inputPanel == nil, !showsInlineResults, !replyKeyboardHidden, !isDraftFocused,
               let markupMessage = store.replyMarkupMessage(for: chatID),
               case let .showKeyboard(rows, _, _, _, _, _) = markupMessage.replyMarkup {
                // Keep short keyboards at their natural height; long ones scroll within the same budget.
                ScrollView {
                    ReplyKeyboardPanel(rows: rows) { store.tapReplyKeyboardButton($0, in: chatID) }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { replyKeyboardContentHeight = $0 }
                }
                .frame(height: min(panelCapacity, replyKeyboardContentHeight > 0
                                  ? replyKeyboardContentHeight : CGFloat(rows.count) * 50 + 6))
                .scrollBounceBehavior(.basedOnSize)
            }
            if let inputPanel {
                Group {
                    switch inputPanel {
                    case .emoji:
                        ChatEmojiPanel(store: store, chatID: chatID, draft: $draft, preview: $stickerPreview,
                                       canSendStickers: chat?.canSendOtherMessages == true)
                    case .more:
                        morePanel
                    }
                }
                .frame(height: customPanelHeight)
                .clipped()
                .transition(.move(edge: .bottom))
            }
        }
    }

    private var composerAttachmentStrips: some View {
        VStack(spacing: 0) {
            if let pending = store.pendingForward, pending.destinationChatID == chatID {
                PendingForwardStrip(pending: pending,
                                    onOpen: { showForwardPreview = true },
                                    onCancel: { store.cancelPendingForward() })
            }
            if !pendingMedia.items.isEmpty { PendingChatMediaStrip(media: pendingMedia) }
            PendingChatFileStrip(file: pendingFile)
            if importingFile || (store.preparingAttachments[chatID] ?? 0) > 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在准备附件…").font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(WeColors.bar)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { attachmentStripHeight = $0 }
    }

    private var morePanel: ChatMorePanel {
        let canPhotos = chat?.canSendPhotos == true
        let canVideos = chat?.canSendVideos == true
        let canDocuments = chat?.canSendDocuments == true
        let canOther = chat?.canSendOtherMessages == true
        let canPolls = chat?.canSendPolls == true
        return ChatMorePanel(
            apps: editingMessage == nil ? store.menuApps(in: chatID) : [],
            appAvatarPaths: store.userAvatarPaths,
            appIconPaths: store.attachmentMenuAnimatedIconPaths,
            onApp: { app in
                self.inputPanel = nil
                // TDLib forwards the openWebApp reply context to the message the bot sends.
                store.openMenuApp(app, chatID: chatID, replyToMessageID: replyingTo?.id)
            },
            onPhotos: (canPhotos || canVideos) && pendingMedia.items.count < 10 ? { showPhotoPicker = true } : nil,
            onCamera: (UIImagePickerController.isSourceTypeAvailable(.camera) && (canPhotos || canVideos))
                ? { showCamera = true } : nil,
            onFile: canDocuments ? { showFilePicker = true } : nil,
            onLocation: canOther ? { self.inputPanel = nil; showLocationPicker = true } : nil,
            onContact: canOther ? { showContactPicker = true } : nil,
            onPoll: canPolls ? { self.inputPanel = nil; showPollComposer = true } : nil,
            onSaved: canOther ? { self.inputPanel = nil; showSavedPicker = true } : nil,
            onQuickReply: store.isPremium && !store.quickReplyShortcuts.isEmpty && chat?.canUseQuickReplies == true
                ? { self.inputPanel = nil; showQuickReplyPicker = true } : nil,
            onGift: chat?.canSendStarGift(currentUserID: store.myUserID) == true
                ? { self.inputPanel = nil; showGiftPicker = true } : nil,
            onVideoCall: chat?.userID != nil && chat?.isBot == false && chat?.isSavedMessages == false
                ? { self.inputPanel = nil; isDraftFocused = false; showCallOptions = true } : nil
        )
    }

    /// Replaces the composer when Telegram reports no write permission, matching the
    /// official client's disabled input state without exposing an unusable text field.
    /// Public group/channel that the current user hasn't joined: WeChat's green
    /// primary action replaces the composer, so reading and joining share one screen.
    private func joinComposer(_ chat: ChatItem) -> some View {
        let joining = store.joiningChatIDs.contains(chat.id)
        let requested = store.joinRequestSentChatIDs.contains(chat.id)
        return HStack(spacing: 12) {
            Image(systemName: chat.isChannel ? "megaphone.fill" : "person.3.fill")
                .font(.system(size: 19))
                .foregroundStyle(WeColors.green)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(requested ? "已提交加入申请"
                     : (chat.joinByRequest ? "申请加入后可参与聊天" : "加入后可查看全部消息"))
                    .font(.system(size: 14))
                    .foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                Text(requested ? "等待管理员批准" : (chat.isChannel ? "公开频道" : "公开群聊"))
                    .font(.system(size: 12))
                    .foregroundStyle(WeUIStyle.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                store.joinChat(chat.id)
            } label: {
                Group {
                    if joining {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Text(requested ? "已申请" : (chat.isChannel ? "加入频道" : "加入群聊"))
                            .font(.system(size: 15, weight: .medium))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(requested ? WeUIStyle.tertiaryText : WeColors.green,
                            in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(joining || requested)
            .accessibilityLabel(requested ? "等待管理员批准" : (chat.isChannel ? "加入频道" : "加入群聊"))
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
        .background(WeColors.bar)
        .overlay(alignment: .top) { WeChatSeparator() }
    }

    private func blockedComposer(text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(WeColors.secondary)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(WeColors.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .background(WeColors.bar)
        .overlay(alignment: .top) { Rectangle().fill(WeUIStyle.subtleFill(0.08)).frame(height: 0.5) }
        .accessibilityElement(children: .combine)
    }

    /// WeChat's multi-select action bar: 转发 / 收藏 / 删除.
    private var selectionActionBar: some View {
        HStack(spacing: 0) {
            selectionAction(title: "转发", symbol: "arrowshape.turn.up.right") {
                showForwardSelection = true
            }
            selectionAction(title: "收藏", symbol: "cube.box") { saveSelectionToSavedMessages() }
            selectionAction(title: "删除", symbol: "trash") { confirmDeleteSelection = true }
        }
        .frame(height: 56)
        .background(WeColors.bar)
        .overlay(alignment: .top) { WeChatSeparator() }
    }

    private func selectionAction(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 20, weight: .regular))
                Text(title).font(.system(size: 11))
            }
            .foregroundStyle(WeUIStyle.primaryText)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(selectedMessageIDs.isEmpty)
        .opacity(selectedMessageIDs.isEmpty ? 0.4 : 1)
        .accessibilityLabel(title)
    }

    #if DEBUG
    private func runPreviewOnAppear() {
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewPendingFile"), pendingFile.url == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                let source = FileManager.default.temporaryDirectory.appendingPathComponent("文件发送测试.txt")
                do {
                    try Data("Wegram 文件草稿测试".utf8).write(to: source)
                    importFile(source)
                } catch { store.errorMessage = error.localizedDescription }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewAlbumCompose") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showPhotoPicker = true }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewAlbumPicker") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showPhotoPicker = true }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewForward"), !PreviewData.forwardStaged {
            PreviewData.forwardStaged = true
            Task { @MainActor in
                for _ in 0..<12 {
                    if let message = historyRows.compactMap({ $0.messages.first }).first(where: { $0.kind != .service }),
                       let destination = store.chats.first(where: { $0.id != chatID && $0.canSendMessages
                           && !$0.isSavedMessages && !$0.isChannel && !$0.isSecret && !$0.isForum }),
                       store.prepareForward([message.id], from: chatID, to: destination.id) {
                        return
                    }
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewForwardPreview"), !PreviewData.forwardPreviewOpened {
            Task { @MainActor in
                for _ in 0..<24 {
                    if store.pendingForward?.destinationChatID == chatID {
                        PreviewData.forwardPreviewOpened = true
                        showForwardPreview = true
                        return
                    }
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }
        if let id = PreviewData.galleryMessageID, let message = store.message(id, in: chatID) {
            PreviewData.galleryMessageID = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { openGallery(message) }
        }
        if let id = PreviewData.threadMessageID, let message = store.message(id, in: chatID) {
            PreviewData.threadMessageID = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { threadMessage = message }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewMore") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { inputPanel = .more }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewInline") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { draft = "@gifbot " }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewSavedTopic") {
            Task { @MainActor in
                for _ in 0..<12 {
                    if let first = store.savedMessageTopics.first(where: { !$0.isMyNotes }) ?? store.savedMessageTopics.first {
                        store.selectSavedTopic(first)
                        return
                    }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewSavedTag") {
            Task { @MainActor in
                for _ in 0..<12 {
                    if let first = store.savedMessageTags.first {
                        store.selectSavedMessageTag(first)
                        return
                    }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewSelect") {
            Task { @MainActor in
                for _ in 0..<12 {
                    let picked = historyRows.compactMap { $0.messages.first?.id }.prefix(2)
                    if !picked.isEmpty {
                        selectingMessages = true
                        selectedMessageIDs = Set(picked)
                        selectionRevision &+= 1
                        return
                    }
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }
    }
    #endif

    var body: some View {
        AnyView(chatAuthorization)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            store.markVisibleMessagesRead(viewport.visibleMessageIDs, in: chatID)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
            store.reportScreenshot(in: chatID, visibleIDs: viewport.visibleMessageIDs)
        }
        .onDisappear(perform: handleDisappear)
        .onChange(of: draft) { old, new in
            // Telegram's ChatController sends typing activity while composing (not while editing).
            guard draftReady, editingMessage == nil, old != new else { return }
            store.updateActiveDraftPreview(new, in: chatID)
            store.sendChatAction(new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : "chatActionTyping", in: chatID)
            store.updateInlineQuery(chatID: chatID, draft: new)
        }
        .task(id: draft) {
            guard draftReady, editingMessage == nil else { return }
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { store.saveDraft(draft, in: chatID, replyingTo: replyingTo?.id) }
        }
        .task {
            #if DEBUG
            await scheduleEffectPreview()
            #endif
        }
    }

    // Bound each modifier group independently, as with the presentation groups below.
    private var chatLayout: some View {
        chatPresentations
        .overlay {
            if let stickerPreview {
                ChatStickerPreview(store: store, preview: stickerPreview) { self.stickerPreview = nil }
            }
        }
        .overlay { VoiceRecordHUD(input: voiceInput, recorder: voiceInput.recorder) }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $senderProfileRoute) { route in
            MessageSenderDestinationView(store: store, route: route, sourceChatID: chatID)
        }
        .background(WeColors.bar.ignoresSafeArea(edges: .bottom))
        .background(InteractivePopGesture())
        .background(ChatBackgroundView(store: store, chatID: chatID))
        .ignoresSafeArea(.keyboard, edges: inputPanel == nil ? [] : .bottom)
    }

    private var chatLifecycle: some View {
        AnyView(chatLayout)
        .onChange(of: isDraftFocused) { _, focused in
            if focused { inputPanel = nil }
        }
        .onChange(of: store.pollComposerRequest) { _, requested in
            // A reply-keyboard button asked for a poll (replyKeyboardButtonTypeRequestPoll).
            guard requested == chatID else { return }
            store.pollComposerRequest = nil
            inputPanel = nil
            showPollComposer = true
        }
        .onAppear {
            // Reappearing after a pane transition or profile page must not overwrite local edits.
            if !draftReady {
                draft = chat?.draftText ?? ""
                draftReady = true
            }
            store.openChat(chatID, session: chatSession)
            store.requestBotCommands(for: chatID)
            if chat?.isSavedMessages == true {
                store.loadSavedMessagesTags()
                store.loadSavedMessagesTopics()
            }
            if chat?.hasScheduledMessages == true { store.loadScheduledMessages(in: chatID) }
            configureVoice()
            #if DEBUG
            runPreviewOnAppear()
            #endif
        }
    }

    private var chatCallbacks: some View {
        AnyView(chatLifecycle)
        .onChange(of: store.sentMessageRevision) { _, _ in
            if store.lastSentChatID == chatID { returnPositions.removeAll() }
        }
        .onChange(of: store.inlineQueryInsertion) { _, insertion in
            guard let insertion, insertion.chatID == chatID else { return }
            draft = insertion.query
            isDraftFocused = true
            store.inlineQueryInsertion = nil
        }
        .onChange(of: store.inlineQuerySession?.botUserID) { _, botUserID in
            if botUserID != nil { inputPanel = nil }
        }
        .onChange(of: store.replyMarkupMessage(for: chatID)?.id) { _, _ in
            replyKeyboardHidden = false
        }
        .onChange(of: store.pendingPasswordCallback) { _, pending in
            guard let pending, pending.chatID == chatID else { return }
            callbackPassword = ""
            showCallbackPassword = true
        }
    }

    private var chatAuthorization: some View {
        AnyView(chatCallbacks)
        .alert("需要两步验证密码", isPresented: $showCallbackPassword) {
            SecureField("密码", text: $callbackPassword)
            Button("确定") { store.submitCallbackPassword(callbackPassword) }
            Button("取消", role: .cancel) { store.pendingPasswordCallback = nil }
        } message: {
            Text("该按钮需要你的 Telegram 两步验证密码才能继续。")
        }
        .confirmationDialog("打开授权页面？", isPresented: loginURLConfirmationPresented,
                            titleVisibility: .visible) {
            if let pending = store.pendingLoginConfirm {
                Button("继续") { store.confirmLoginURL(pending) }
            }
            Button("取消", role: .cancel) { store.cancelLoginURL() }
        } message: {
            Text(loginURLConfirmationMessage)
        }
    }

    private var loginURLConfirmationPresented: Binding<Bool> {
        Binding<Bool>(
            get: { store.pendingLoginConfirm?.chatID == chatID },
            set: { presented in
                if !presented { store.cancelLoginURL() }
            }
        )
    }

    private var loginURLConfirmationMessage: String {
        guard let pending = store.pendingLoginConfirm else { return "" }
        let writeAccess = pending.requestWriteAccess ? "，并可以向你的账号发送消息" : ""
        return "\(pending.domain) 将获得你的 Telegram 账号授权\(writeAccess)。"
    }

    #if DEBUG
    /// Preview-only: opens the effect picker or shows the selected/playback states
    /// so simulator screenshots exercise the production views.
    private func scheduleEffectPreview() async {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-WegramPreviewEffects") else { return }
        let wantsPicker = args.contains("-WegramPreviewEffectPicker")
        let wantsSelection = args.contains("-WegramPreviewEffectSelected")
        let wantsPlayback = args.contains("-WegramPreviewEffectPlayback")
        guard wantsPicker || wantsSelection || wantsPlayback else { return }
        try? await Task.sleep(for: .seconds(2))
        for _ in 0..<40 {
            guard !Task.isCancelled else { return }
            if let effect = store.availableMessageEffects.first(where: { !$0.needsPremium }) {
                if wantsSelection { selectedMessageEffect = effect }
                if wantsPlayback { store.previewMessageEffect(effect, in: chatID) }
                if wantsPicker { showMessageEffectPicker = true }
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }
    #endif

    private func handleDisappear() {
        store.saveDraft(editingMessage == nil ? draft : stashedDraft, in: chatID, replyingTo: replyingTo?.id)
        // A sidebar replacement may already have opened another instance of this chat.
        // The outgoing view must not tear down that newer instance's state.
        guard store.isCurrentChatSession(chatID, session: chatSession) else { return }
        store.sendChatAction(nil, in: chatID)
        store.clearInlineQuery()
        // The peer page is pushed on top of the chat (not a modal), so the chat only
        // tears down when it leaves the stack itself; going into the info page
        // and back must not close and reload the conversation.
        guard !showDetails, transferMessage == nil else { return }
        if VoicePlayer.shared.currentChatID == chatID { VoicePlayer.shared.stop() }
        store.selectSavedMessageTag(nil)
        store.selectSavedTopic(nil)
        store.closeChat(chatID)
    }

    // Keep presentation groups type-erased: combining every sheet with the full
    // message scaffold overflowed Swift's runtime metadata stack on device.
    private var chatPresentations: some View {
        AnyView(attachmentPresentations)
        .confirmationDialog("", isPresented: Binding(
            get: { deletingMessage != nil }, set: { if !$0 { deletingMessage = nil } }
        ), titleVisibility: .hidden) {
            if let message = deletingMessage {
                if deleteOptions.forSelf || !deleteOptions.forAll {
                    Button(deleteOptions.forAll ? "仅为我删除" : "删除", role: .destructive) {
                        store.deleteMessage(message.id, in: chatID, forEveryone: false)
                        deletingMessage = nil
                    }
                }
                if deleteOptions.forAll {
                    Button(chat?.isGroup == true || chat?.isChannel == true ? "为所有人删除" : "同时为\(store.title(for: chatID))删除",
                           role: .destructive) {
                        store.deleteMessage(message.id, in: chatID, forEveryone: true)
                        deletingMessage = nil
                    }
                }
                Button("取消", role: .cancel) { deletingMessage = nil }
            }
        }
    }

    private var conversationPresentations: some View {
        AnyView(messagePresentations)
        .confirmationDialog("", isPresented: $showCallOptions, titleVisibility: .hidden) {
            if let userID = chat?.userID {
                Button("视频通话") { store.startCall(to: userID, video: true) }
                Button("语音通话") { store.startCall(to: userID, video: false) }
            }
            Button("取消", role: .cancel) {}
        }
        .navigationDestination(item: $transferMessage) { message in
            if let transfer = message.gramTransfer {
                GramTransferDetailView(store: store, message: message, initialTransfer: transfer)
            }
        }
        .navigationDestination(isPresented: $showDetails) {
            ChatDetailsView(store: store, chatID: chatID, chat: chat, title: store.title(for: chatID),
                            onSelectMessage: { id in
                                showDetails = false
                                navigateToMessage(id)
                            },
                            onOpenGallery: { message, source in
                                showDetails = false
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    openGallery(message, source: source)
                                }
                            })
        }
        .sheet(isPresented: $showScheduleSheet) {
            ScheduleMessageSheet(isPrivate: canScheduleWhenOnline) { options in sendDraft(options: options) }
        }
        .sheet(isPresented: $showScheduledList) {
            ScheduledMessagesSheet(store: store, chatID: chatID)
        }
        .sheet(isPresented: $showMessageEffectPicker) {
            MessageEffectPicker(store: store, selection: $selectedMessageEffect)
        }
        .sheet(item: $threadMessage) { message in
            MessageThreadView(store: store, chatID: chatID, messageID: message.id) { item in
                // 先关闭评论串，再复用父聊天页的跳转/资料页导航。
                threadMessage = nil
                openForwardOrigin(item)
            }
        }
        .sheet(isPresented: Binding(get: { tagEditTarget != nil },
                                    set: { if !$0 { tagEditTarget = nil } })) {
            if let userID = tagEditTarget {
                MemberTagSheet(store: store, chatID: chatID, userID: userID,
                               initialTag: store.memberTag(chatID: chatID, userID: userID))
            }
        }
    }

    private var sharingPresentations: some View {
        AnyView(conversationPresentations)
        .sheet(isPresented: $showContactPicker) {
            ContactPickerSheet(store: store) { userID in
                store.sendContact(userID, to: chatID)
                showContactPicker = false
            }
        }
        .sheet(isPresented: $showSavedPicker) {
            SavedMessagesPickerSheet(store: store, chatID: chatID) { messageID, sourceChatID in
                store.forwardMessage(messageID, from: sourceChatID, to: chatID)
            }
        }
        .sheet(isPresented: $showQuickReplyPicker) {
            QuickReplyPickerSheet(store: store, chatID: chatID)
        }
        .sheet(isPresented: $showGiftPicker) {
            if let recipientUserID = chat?.userID {
                StarGiftPickerSheet(store: store, recipientUserID: recipientUserID)
            }
        }
    }

    private var attachmentPresentations: some View {
        AnyView(sharingPresentations)
        .modifier(ChatSheets(store: store, chatID: chatID,
                             canSendStickers: chat?.canSendOtherMessages == true,
                             showLocationPicker: $showLocationPicker, viewedLocation: $viewedLocation,
                             showPollComposer: $showPollComposer))
        .fullScreenCover(isPresented: $showPhotoPicker) {
            TelegramMediaComposer(editorStore: store, allowPhotos: chat?.canSendPhotos == true, allowVideos: chat?.canSendVideos == true, allowsSpoilers: chat?.isSecret != true,
                                  selectionLimit: 10 - pendingMedia.items.count, prepareFromPicker: true) { outputs in
                if let error = pendingMedia.append(outputs) { return error }
                voiceInputMode = false; inputPanel = nil
                return nil
            }
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: {
            if let captured = cameraAttachment { cameraAttachment = nil; pendingAttachment = captured }
        }) {
            CameraPicker { url, kind in
                if let url { cameraAttachment = AttachmentDraft(url: url, kind: kind) }
                showCamera = false
            }
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url): importFile(url)
            case .failure(let error): store.errorMessage = error.localizedDescription
            }
        }
        .fullScreenCover(item: $pendingAttachment) { draft in
            if draft.kind == .photo || draft.kind == .video {
                TelegramMediaComposer(editorStore: store, initial: [TelegramMediaDraft(url: draft.url, isVideo: draft.kind == .video)],
                    allowPhotos: chat?.canSendPhotos == true, allowVideos: chat?.canSendVideos == true, allowsSpoilers: chat?.isSecret != true, actionTitle: "下一步") { outputs in
                    if let error = pendingMedia.append(outputs) { return error }
                    voiceInputMode = false; inputPanel = nil
                    return nil
                }
            }
        }
    }

    private var messagePresentations: some View {
        AnyView(scaffold)
        .overlay {
            if let active = store.activeMessageEffect, active.chatID == chatID {
                MessageEffectPlayback(store: store, effect: active.effect)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $translatingMessage) { message in
            MessageTranslationSheet(store: store, message: message)
        }
        .sheet(item: $reportingMessage) { message in
            MessageReportSheet(store: store, message: message)
        }
        .sheet(item: $forwardingMessage) { message in
            ForwardDestinationSheet(store: store, messageIDs: [message.id], sourceChatID: message.chatID)
        }
        .sheet(item: $statisticsMessage) { message in
            NavigationStack {
                MessageStatisticsView(store: store, chatID: message.chatID, messageID: message.id, message: message)
            }
        }
        .sheet(item: $pollStatisticsMessage) { message in
            NavigationStack {
                PollVoteStatisticsView(store: store, chatID: message.chatID, messageID: message.id,
                                       question: message.poll?.question)
            }
        }
        .sheet(isPresented: $showForwardSelection) {
            ForwardDestinationSheet(store: store, messageIDs: Array(selectedMessageIDs), sourceChatID: chatID) {
                endSelection()
            }
        }
        .sheet(isPresented: $showForwardPreview, onDismiss: {
            if repickForwardRecipientAfterPreview {
                repickForwardRecipientAfterPreview = false
                repickingForwardRecipient = true
            }
        }) {
            if let pending = store.pendingForward {
                ForwardPreviewScreen(store: store, pending: pending) {
                    repickForwardRecipientAfterPreview = true
                    showForwardPreview = false
                }
            }
        }
        .sheet(isPresented: $repickingForwardRecipient) {
            if let pending = store.pendingForward {
                ForwardDestinationSheet(store: store, messageIDs: pending.messageIDs,
                                        sourceChatID: pending.sourceChatID)
            }
        }
        .confirmationDialog("", isPresented: $confirmDeleteSelection, titleVisibility: .hidden) {
            Button("仅为我删除", role: .destructive) {
                store.deleteMessages(Array(selectedMessageIDs), in: chatID, forEveryone: false)
                endSelection()
            }
            if chat?.canDeleteForAll == true {
                Button("为所有人删除", role: .destructive) {
                    store.deleteMessages(Array(selectedMessageIDs), in: chatID, forEveryone: true)
                    endSelection()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("确定删除选中的 \(selectedMessageIDs.count) 条消息？")
        }
        .fullScreenCover(isPresented: Binding(get: { previewDocument != nil }, set: { if !$0 { previewDocument = nil } })) {
            if let url = previewDocument { DocumentPreviewSheet(url: url) }
        }
    }

    @ViewBuilder
    private var header: some View {
        if selectingMessages {
            selectionHeader
        } else {
            normalHeader
        }
    }

    /// WeChat's multi-select title bar: 「取消」 on the left and the count in the middle.
    private var selectionHeader: some View {
        HStack(spacing: 0) {
            Button("取消") { endSelection() }
                .font(.callout)
                .foregroundStyle(WeUIStyle.primaryText)
                .frame(minWidth: 60, minHeight: 44, alignment: .leading)
            Spacer(minLength: 0)
            Text("已选择 \(selectedMessageIDs.count) 条")
                .font(.headline)
                .foregroundStyle(WeUIStyle.primaryText)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 4)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Color.clear.frame(width: 60, height: 44)
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 49)
        .background(WeColors.canvas)
    }

    private var normalHeader: some View {
        ZStack {
            HStack {
                Button { dismiss() } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left").font(.system(size: 20, weight: .medium))
                        // WeChat shows the other chats' unread total beside the back arrow.
                        let others = max(0, store.totalUnreadCount - (chat.map { $0.isMuted ? 0 : $0.unread } ?? 0))
                        if others > 0 {
                            Text(others > 99 ? "99+" : "\(others)").font(.system(size: 15)).monospacedDigit()
                        }
                    }
                    .frame(minWidth: 32, minHeight: 44, alignment: .leading)
                }
                .accessibilityLabel("返回")
                Spacer()
                Button { showDetails = true } label: {
                    Group {
                        if chat?.isChannel == true {
                            Image("ChatInfoChannel")
                                .resizable().renderingMode(.template)
                                .scaledToFit().frame(width: 24, height: 24)
                        } else {
                            WeChatSymbol(name: "ellipsis", size: 25)
                        }
                    }
                    .frame(width: 44, height: 44)
                }
                .accessibilityLabel(chat?.isChannel == true ? "频道信息" : (chat?.isGroup == true ? "群聊信息" : "聊天详情"))
                .accessibilityIdentifier("chat.info")
            }

            VStack(spacing: 1) {
                HStack(spacing: 7) {
                    if chat?.isSecret == true {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(WeColors.green)
                            .accessibilityLabel("秘密聊天")
                    }
                    Text(headerTitle)
                        .font(.system(size: headerTitleSize, weight: .semibold))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    if let userID = chat?.userID, !(chat?.isSavedMessages ?? false),
                       let status = store.userEmojiStatuses[userID] {
                        EmojiStatusBadge(store: store, customEmojiID: status.customEmojiID, size: 17)
                    }
                    if chat?.isMuted == true {
                        Image(systemName: "bell.slash")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(WeColors.secondary)
                    }
                }
                if let subtitle = headerSubtitle {
                    Text(subtitle).font(.system(size: headerSubtitleSize)).foregroundStyle(WeColors.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 70)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
        .foregroundStyle(WeUIStyle.primaryText)
        .padding(.horizontal, 9)
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { WeChatSeparator() }
        .animation(.easeInOut(duration: 0.15), value: headerSubtitle)
    }

    private func pinnedBanner(_ pinned: MessageItem) -> some View {
        Button {
            navigateToMessage(pinned.id)
            store.advancePinnedMessage(in: chatID)
        } label: {
            HStack(spacing: 12) {
                HStack(spacing: 3) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(red: 1, green: 0.69, blue: 0))
                        .frame(width: 28, height: 34)
                    pinnedMessageIndicator
                }
                if pinned.opensInGallery {
                    MediaThumbnail(store: store, message: pinned)
                        .frame(width: 38, height: 34).clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Text(pinned.kind == .service ? store.serviceText(for: pinned) : pinned.previewText)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background(WeColors.canvas)
        .accessibilityLabel("置顶消息")
    }

    private var inputBar: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 4) {
                // Telegram keeps the bot reply-keyboard toggle at the far left of the composer.
                if editingMessage == nil, store.replyMarkupMessage(for: chatID) != nil {
                    Button { replyKeyboardHidden.toggle() } label: {
                        Image(systemName: replyKeyboardHidden ? "keyboard" : "keyboard.chevron.compact.down")
                            .font(.system(size: 20))
                            .frame(width: 40, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(replyKeyboardHidden ? "显示自定义键盘" : "隐藏自定义键盘")
                }
                if chat?.canSendVoiceNotes == true {
                    Button {
                        let enteringVoice = !voiceInputMode
                        dismissInput()
                        voiceInputMode = enteringVoice
                        if enteringVoice { Task { _ = await voiceInput.recorder.requestPermission() } }
                        else { isDraftFocused = true }
                    } label: {
                        Image(voiceInputMode ? "WeChatComposerKeyboard" : "WeChatComposerVoice")
                            .resizable()
                            .frame(width: 32, height: 32)
                            .frame(width: 44, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(voiceInputMode ? "切换到文字输入" : "切换到语音输入")
                    .disabled(editingMessage != nil)
                }

                if voiceInputMode && chat?.canSendVoiceNotes == true && editingMessage == nil {
                    holdToTalkButton
                } else {
                    VStack(spacing: 0) {
                        HStack(spacing: 5) {
                            MessageComposer(text: $draft, placeholder: composerPlaceholder, focus: $isDraftFocused, textStyle: .callout, inputContext: composerContext,
                                            sendsOnReturn: !store.usesSeparateSendButton && editingMessage == nil,
                                            onSend: { sendDraft() })
                                .accessibilityLabel(editingMessage == nil ? "消息" : "编辑消息")
                                .padding(.leading, 10)
                                .padding(.vertical, 8)
                            if store.isBotChat(chatID) && editingMessage == nil {
                                Button {
                                    draft = "/"
                                    inputPanel = nil
                                    isDraftFocused = true
                                } label: {
                                    Image("BotCommands")
                                        .resizable()
                                        .renderingMode(.template)
                                        .foregroundStyle(WeUIStyle.dynamic(light: .black.opacity(0.65), dark: .white.opacity(0.65)))
                                        .frame(width: 22, height: 22)
                                        .frame(width: 34, height: 38)
                                }
                                .accessibilityLabel("Bot 命令")
                                .onAppear { store.requestBotCommands(for: chatID) }
                            }
                        }
                        .frame(minHeight: 40)
                    }
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 4))
                    .padding(.vertical, 4)
                }

                if editingMessage == nil, !voiceInputMode, chat?.canSendText == true,
                   !store.availableMessageEffects.isEmpty {
                    Button { dismissInput(); showMessageEffectPicker = true } label: {
                        Image(systemName: selectedMessageEffect == nil ? "sparkles" : "sparkles.rectangle.stack.fill")
                            .font(.system(size: 20, weight: selectedMessageEffect == nil ? .regular : .semibold))
                            .foregroundStyle(selectedMessageEffect == nil ? WeUIStyle.primaryText : WeColors.green)
                            .frame(width: 36, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("消息特效")
                    .accessibilityValue(selectedMessageEffect.map { "已选择 \($0.emoji)" } ?? "未选择")
                }
                if editingMessage == nil {
                    Button { toggleInputPanel(.emoji) } label: {
                        Image(inputPanel == .emoji ? "WeChatComposerKeyboard" : "WeChatComposerEmoji")
                            .resizable().scaledToFit().frame(width: 30, height: 30)
                            .frame(width: 40, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(inputPanel == .emoji ? "切换到键盘" : "表情和贴纸")
                    .accessibilityValue(inputPanel == .emoji ? "已展开" : "已收起")
                }
                if editingMessage != nil || !pendingMedia.items.isEmpty || pendingFile.url != nil || store.pendingForward?.destinationChatID == chatID
                    || ((!voiceInputMode && (store.usesSeparateSendButton || inputPanel == .emoji)) && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    sendButton
                } else {
                    Button { toggleInputPanel(.more) } label: {
                        Image("WeChatComposerMore").resizable().scaledToFit()
                            .frame(width: 30, height: 30)
                            .frame(width: 40, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多功能")
                    .disabled(importingFile || pendingFile.isSending)
                    .accessibilityValue(inputPanel == .more ? "已展开" : "已收起")
                }
            }
            .foregroundStyle(WeUIStyle.primaryText)
            .padding(.horizontal, 6).padding(.vertical, 4)
            Group {
                if let editing = editingMessage {
                    accessoryPanel(title: "编辑消息", text: editing.kind == .text ? editing.text : editing.previewText) { cancelEditing() }
                } else {
                    if !voiceInputMode, let reply = replyingTo {
                        accessoryPanel(title: store.authorName(of: reply), text: reply.kind == .service ? store.serviceText(for: reply) : reply.previewText) {
                            replyingTo = nil
                        }
                    }
                    if !voiceInputMode, let effect = selectedMessageEffect {
                        accessoryPanel(title: "消息特效",
                                       text: effect.emoji + (effect.needsPremium ? " · Premium" : ""),
                                       closeLabel: "取消特效") {
                            selectedMessageEffect = nil
                        }
                    }
                }
            }
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
        .clipped()
        .background(WeColors.bar)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: replyingTo?.id)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: editingMessage?.id)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: selectedMessageEffect?.id)
        .overlay(alignment: .top) { Rectangle().fill(WeUIStyle.subtleFill(0.08)).frame(height: 0.5) }
    }

    /// WeChat shows the quote (or the message being edited) in a grey strip under the input field.
    private func accessoryPanel(title: String, text: String, closeLabel: String? = nil,
                                onClose: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text("\(title)：\(text.isEmpty ? "［媒体消息］" : text)")
                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText).lineLimit(2)
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(WeUIStyle.tertiaryText)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel(closeLabel ?? (editingMessage == nil ? "取消引用" : "取消编辑"))
        }
        .padding(.leading, 10)
        .background(WeUIStyle.subtleFill(0.05), in: RoundedRectangle(cornerRadius: 4))
        .padding(.leading, 54).padding(.trailing, 54).padding(.bottom, 8)
    }

    private var holdToTalkButton: some View {
        let phase = voiceInput.phase
        let title = phase == .cancelling ? "松开 取消" : (voiceInput.isActive ? "松开 发送" : "按住 说话")
        return Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(WeUIStyle.primaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(voiceInput.isActive ? WeUIStyle.dynamic(light: Color(white: 0.78), dark: Color(white: 0.3)) : WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(RoundedRectangle(cornerRadius: 4))
            .padding(.vertical, 4)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    voiceInput.begin()
                    voiceInput.update(dragOffset: value.translation.height)
                }
                .onEnded { _ in voiceInput.end() })
            .accessibilityLabel("按住说话")
            .accessibilityHint("按住录音，松开发送，上滑取消")
    }

    // MARK: Actions

    private func configureVoice() {
        voiceInput.onSend = { recording in
            guard chat?.canSendVoiceNotes == true else { return }
            store.sendVoiceNote(recording, to: chatID, replyingTo: replyingTo?.id)
            replyingTo = nil
            // WeChat plays sendmsg only when a voice message is released, not for text.
            SendSound.play()
        }
        voiceInput.onAction = { action in store.sendChatAction(action, in: chatID) }
        let player = VoicePlayer.shared
        // WeChat keeps playing the following unplayed incoming voice messages.
        player.nextMessage = { [store, chatID] finished in
            guard finished.chatID == chatID, !finished.outgoing else { return nil }
            return store.historyMessages(in: chatID).first {
                $0.id > finished.id && $0.kind == .voice && !$0.outgoing && !$0.isListened && $0.filePath != nil
            }
        }
        player.onStart = { [store] message in store.openMessageContent(message) }
    }

    private func beginSelection(with message: MessageItem) {
        dismissInput()
        selectingMessages = true
        selectedMessageIDs = [message.id]
        selectionRevision &+= 1
    }

    private func toggleSelection(_ id: Int64) {
        if selectedMessageIDs.contains(id) { selectedMessageIDs.remove(id) }
        else { selectedMessageIDs.insert(id) }
        selectionRevision &+= 1
    }

    private func endSelection() {
        selectingMessages = false
        selectedMessageIDs.removeAll()
        selectionRevision &+= 1
    }

    private func selectionBadge(selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(selected ? WeColors.green : WeUIStyle.tertiaryText)
            .background(Circle().fill(WeUIStyle.surface).padding(1))
            .accessibilityHidden(true)
    }

    /// WeChat 「收藏」: forward the selected messages into the Saved Messages chat.
    private func saveSelectionToSavedMessages() {
        guard let savedChat = store.chats.first(where: { $0.isSavedMessages }) else {
            store.errorMessage = "暂时无法收藏，请稍后重试"
            return
        }
        store.forwardMessages(Array(selectedMessageIDs), from: chatID, to: savedChat.id) { success in
            if success { store.showToast("已收藏") }
        }
        endSelection()
    }

    private func contextActions(for message: MessageItem) -> [MessageContextAction] {
        var actions: [MessageContextAction] = []
        if !message.text.isEmpty {
            actions.append(MessageContextAction(title: "复制", icon: "doc.on.doc", permission: "can_be_copied") {
                UIPasteboard.general.string = message.text
            })
        }
        if !message.text.isEmpty, message.id > 0, chat?.isSecret != true {
            actions.append(MessageContextAction(title: "翻译", icon: "character.bubble", permission: "can_be_copied") {
                translatingMessage = message
            })
        }
        actions.append(MessageContextAction(title: "转发", icon: "arrowshape.turn.up.right", permission: "can_be_forwarded") {
            forwardingMessage = message
        })
        actions.append(MessageContextAction(title: "多选", icon: "checkmark.circle") {
            beginSelection(with: message)
        })
        if chat?.canSendMessages == true {
            actions.append(MessageContextAction(title: "引用", icon: "text.quote", permission: "can_be_replied") {
                beginReply(to: message)
            })
        }
        actions.append(MessageContextAction(title: "分享", icon: "square.and.arrow.up", permission: "can_get_link") {
            store.shareMessageLink(message)
        })
        if message.kind == .voice || message.kind == .videoNote {
            actions.append(MessageContextAction(title: "转文字", icon: "text.bubble", permission: "can_recognize_speech") {
                store.recognizeSpeech(message)
            })
        }
        if message.kind == .voice || message.kind == .audio {
            let player = VoicePlayer.shared
            let next: Float = player.rate == 1 ? 1.5 : (player.rate == 1.5 ? 2 : 1)
            actions.append(MessageContextAction(title: "\(next == 1 ? "1" : String(format: "%g", next))× 倍速播放", icon: "gauge.with.dots.needle.67percent") {
                player.rate = next
            })
        }
        if message.outgoing || message.kind == .text {
            actions.append(MessageContextAction(title: "编辑", icon: "pencil", permission: "can_be_edited") {
                beginEditing(message)
            })
        }
        if chat?.canPinMessages == true {
            actions.append(MessageContextAction(title: message.isPinned ? "取消置顶" : "置顶",
                                                icon: message.isPinned ? "pin.slash" : "pin", permission: "can_be_pinned") {
                store.setMessagePinned(!message.isPinned, messageID: message.id, in: chatID)
            })
        }
        actions.append(MessageContextAction(title: "查看统计", icon: "chart.bar.xaxis",
                                            permission: "can_get_statistics") {
            statisticsMessage = message
        })
        actions.append(MessageContextAction(title: "投票统计", icon: "chart.pie",
                                            permission: "can_get_poll_vote_statistics") {
            pollStatisticsMessage = message
        })
        if chat?.actionBar.canReport != true {
            actions.append(MessageContextAction(title: "举报", icon: "exclamationmark.bubble", permission: "can_report_chat") {
                reportingMessage = message
            })
        }
        actions.append(MessageContextAction(title: "删除", icon: "trash", destructive: true,
                                            permission: "can_be_deleted_only_for_self|can_be_deleted_for_all_users") {
            confirmDelete(message)
        })
        return actions
    }

    /// Telegram's delete sheet: the options come from the message's own permissions.
    private func confirmDelete(_ message: MessageItem) {
        store.loadMessageProperties(message.id, in: chatID) { properties in
            deleteOptions = (properties["can_be_deleted_only_for_self"] as? Bool ?? true,
                             properties["can_be_deleted_for_all_users"] as? Bool ?? false)
            deletingMessage = message
        }
    }

    /// The composer reply bar, shared by the "引用" menu action and swipe-to-reply.
    private func beginReply(to message: MessageItem) {
        replyingTo = message
        voiceInputMode = false
        isDraftFocused = true
    }

    /// Telegram disables the swipe while selecting, on service rows and on
    /// collapsed albums, which page horizontally with their own drag.
    private func swipeReplyThreshold(for message: MessageItem,
                                     albumMessages: [MessageItem]?,
                                     isExpandedAlbum: Bool) -> CGFloat? {
        guard !selectingMessages, chat?.canSendMessages == true, message.kind != .service,
              albumMessages == nil || isExpandedAlbum else { return nil }
        return message.outgoing ? 60 : 45
    }

    private func beginEditing(_ message: MessageItem) {
        stashedDraft = draft
        editingMessage = message
        replyingTo = nil
        selectedMessageEffect = nil
        voiceInputMode = false
        inputPanel = nil
        draft = message.editableText
        isDraftFocused = true
    }

    private func cancelEditing() {
        editingMessage = nil
        draft = stashedDraft
        stashedDraft = ""
    }

    private func importFile(_ url: URL) {
        guard !importingFile, !pendingFile.isSending else { return }
        importingFile = true
        voiceInputMode = false
        inputPanel = nil
        let directory = store.outgoingDirectory.appendingPathComponent("DraftFiles", isDirectory: true)
        let session = chatSession
        Task {
            defer { importingFile = false }
            do {
                let local = try await Task.detached(priority: .userInitiated) {
                    try ChatAttachmentFile.copy(url, into: directory)
                }.value
                guard store.stage == .ready, store.isCurrentChatSession(chatID, session: session) else {
                    try? FileManager.default.removeItem(at: local.deletingLastPathComponent())
                    return
                }
                pendingFile.replace(with: local)
            } catch {
                if store.isCurrentChatSession(chatID, session: session) {
                    store.errorMessage = "无法读取所选文件：\(error.localizedDescription)"
                }
            }
        }
    }

    private func sendDraft(options: MessageSendOptions = .immediate) {
        guard !isSendingText, !pendingMedia.isSending, !pendingFile.isSending, !importingFile else { return }
        if store.pendingForward?.destinationChatID == chatID {
            // A staged forward replaces the composer's action: 发送 forwards it.
            store.sendPendingForward()
            return
        }
        if let editing = editingMessage {
            if editing.kind == .text { store.editText(draft, messageID: editing.id, in: chatID) }
            else { store.editCaption(draft, messageID: editing.id, in: chatID) }
            cancelEditing()
            return
        }
        if let file = pendingFile.begin() {
            guard chat?.canSendDocuments == true else {
                pendingFile.complete(sent: false)
                store.errorMessage = "当前会话不允许发送文件"
                return
            }
            let text = draft
            let replyID = replyingTo?.id
            let effectID = selectedMessageEffect?.id
            var fileOptions = options
            if let effectID { fileOptions.effectID = effectID }
            store.sendFile(file, to: chatID, kind: .document, caption: text, replyingTo: replyID, options: fileOptions) { sent in
                pendingFile.complete(sent: sent)
                guard sent else { return }
                if draft == text { draft = "" }
                if replyingTo?.id == replyID { replyingTo = nil }
                if selectedMessageEffect?.id == effectID { selectedMessageEffect = nil }
            }
            return
        }
        if !pendingMedia.items.isEmpty {
            let text = draft
            let replyID = replyingTo?.id
            let effectID = selectedMessageEffect?.id
            var mediaOptions = options
            if let effectID { mediaOptions.effectID = effectID }
            guard let media = pendingMedia.begin(caption: text) else { return }
            let error = store.sendEditedMedia(media, to: chatID, replyingTo: replyID, options: mediaOptions, onSubmission: { pendingMedia.markSubmitted() }) { sent in
                pendingMedia.complete(sent: sent)
                guard sent else { return }
                if draft == text { draft = "" }
                if replyingTo?.id == replyID { replyingTo = nil }
                if selectedMessageEffect?.id == effectID { selectedMessageEffect = nil }
            }
            if let error { pendingMedia.complete(sent: false); store.errorMessage = error }
            return
        }
        sendComposerText(draft, options: options)
    }

    private func sendComposerText(_ text: String, options: MessageSendOptions = .immediate) {
        guard !isSendingText, chat?.canSendText == true,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var sendOptions = options
        if let effect = selectedMessageEffect { sendOptions.effectID = effect.id }
        let submittedText = draft
        let submittedReplyID = replyingTo?.id
        let submittedEffectID = selectedMessageEffect?.id
        isSendingText = true
        store.sendText(text, to: chatID, replyingTo: submittedReplyID, options: sendOptions) { sent in
            isSendingText = false
            guard sent else { return }
            if draft == submittedText { draft = "" }
            if replyingTo?.id == submittedReplyID { replyingTo = nil }
            if selectedMessageEffect?.id == submittedEffectID { selectedMessageEffect = nil }
        }
    }

    /// WeChat's green 发送 button. Telegram's long-press menu (silent send / schedule)
    /// hangs off it because WeChat has no equivalent gesture.
    @ViewBuilder
    private var sendButton: some View {
        let button = Button { sendDraft() } label: {
            Text(editingMessage == nil ? "发送" : "完成").font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 34)
                .background(WeColors.green, in: RoundedRectangle(cornerRadius: 4))
                .frame(minHeight: 48)
        }
        .accessibilityIdentifier("chat.send")
        .disabled(isSendingText || pendingMedia.isSending || pendingFile.isSending || importingFile || (editingMessage != nil && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  && editingMessage?.kind == .text))
        if editingMessage == nil && store.pendingForward?.destinationChatID != chatID {
            button.contextMenu {
                Button { sendDraft(options: MessageSendOptions(disableNotification: true)) } label: {
                    Label("静默发送", systemImage: "bell.slash")
                }
                Button { showScheduleSheet = true } label: {
                    Label("定时发送", systemImage: "clock")
                }
            }
        } else {
            button
        }
    }

    /// Telegram's scheduled-message banner, shown above the composer.
    private var scheduledBanner: some View {
        let count = store.scheduledMessages[chatID]?.count ?? 0
        return Button { showScheduledList = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "clock").font(.system(size: 14)).foregroundStyle(WeColors.green)
                    .accessibilityHidden(true)
                Text(count > 0 ? "\(count) 条定时消息" : "定时消息")
                    .font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14).frame(height: 40)
            .background(WeColors.bar)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看定时消息")
        .overlay(alignment: .bottom) { Rectangle().fill(WeUIStyle.subtleFill(0.06)).frame(height: 0.5) }
    }

    private func toggleInputPanel(_ panel: ChatInputPanel) {
        let next = inputPanel == panel ? nil : panel
        isDraftFocused = false
        voiceInputMode = false
        if next != nil { store.clearInlineQuery() }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { inputPanel = next }
        if next == nil { isDraftFocused = true }
    }

    private func dismissInput() {
        isDraftFocused = false
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { inputPanel = nil }
    }

    private func openGallery(_ message: MessageItem, source: [MessageItem]? = nil) {
        dismissInput()
        let actions = GalleryActions(
            forward: { forwardingMessage = $0 },
            delete: { confirmDelete($0) },
            showInChat: { navigateToMessage($0.id) })
        MediaGalleryController.present(store: store, message: message, loaded: source ?? items, actions: actions)
    }

    private func tap(_ message: MessageItem) {
        let path = store.localPath(for: message.fileID, fallback: message.filePath)
        switch message.kind {
        case .voice, .audio:
            if let path { VoicePlayer.shared.toggle(message, path: path) }
            else if message.fileID != nil { store.downloadMessageFile(message) }
        case .document:
            if let path { previewDocument = DocumentPreviewSheet.previewURL(path: path, name: message.fileName) }
            else if let id = message.fileID {
                if store.isFileDownloadActive(id) { store.cancelDownload(id) } else { store.downloadMessageFile(message) }
            }
        case .photo, .video, .animation:
            openGallery(message)
        case .sticker:
            if let setID = message.stickerSetID, setID > 0 { store.openStickerPack(id: setID) }
            else { store.showToast("该贴纸没有对应的贴纸包") }
        case .location:
            if let location = message.location {
                if let live = store.activeLiveLocation, live.chatID == message.chatID,
                   live.messageID == message.id {
                    viewedLocation = LocationItem(latitude: live.latitude, longitude: live.longitude,
                                                  title: location.title, address: location.address,
                                                  isLive: true, livePeriod: location.livePeriod,
                                                  expiresIn: location.expiresIn, heading: location.heading)
                } else {
                    viewedLocation = location
                }
            }
        case .gramTransfer:
            transferMessage = message
        case .contact:
            if let id = message.contact?.userID, id > 0 { store.createChat(with: id) }
        case .service:
            if case let .pin(id) = message.service { navigateToMessage(id, rememberOrigin: true) }
        default:
            break
        }
    }

    private func avatarPath(for message: MessageItem) -> String? {
        if message.outgoing { return store.userAvatarPaths[store.myUserID] }
        if let id = message.senderID { return store.userAvatarPaths[id] }
        let chatID = message.senderChatID ?? message.chatID
        return store.chats.first { $0.id == chatID }?.avatarPath ?? chat?.avatarPath
    }

    private func animatedAvatarPath(for message: MessageItem) -> String? {
        let id = message.outgoing ? store.myUserID : (message.senderID ?? 0)
        return id > 0 ? store.animatedAvatarPath(for: id) : nil
    }

    /// Telegram opens the message sender's peer page from a chat avatar: a user profile
    /// for messageSenderUser, or chat/channel info for messageSenderChat.
    private func openSenderProfile(_ message: MessageItem) {
        if let chatID = message.senderChatID {
            senderProfileRoute = .chat(chatID)
        } else if let userID = message.senderID ?? (message.outgoing ? store.myUserID : nil) {
            senderProfileRoute = .user(userID)
        } else if chat?.isChannel == true {
            senderProfileRoute = .chat(chatID)
        }
    }

    /// Telegram's forward-header action: a channel source with a message id jumps to
    /// that message; otherwise it opens the source peer. Hidden origins and inaccessible
    /// private-channel sources show their tooltip directly over the forward header.
    private func openForwardOrigin(_ message: MessageItem) {
        guard let origin = message.forwardOrigin else { return }

        if let sourceChatID = origin.originPeerID,
           let sourceMessageID = origin.originMessageID, sourceMessageID > 0 {
            // The header already shows Telegram's private-channel bubble. Load the basic
            // supergroup info once so the next tap can distinguish public/private sources.
            if store.forwardSourcePrivacy(origin) == nil {
                store.loadSupergroupInfo(in: sourceChatID)
            }
            if sourceChatID == chatID {
                navigateToMessage(sourceMessageID, rememberOrigin: true)
            } else {
                store.requestedMessageJump[sourceChatID] = sourceMessageID
                store.requestedChatID = sourceChatID
            }
            return
        }

        guard let sourceChatID = origin.originPeerID else { return }
        if case .user = origin {
            senderProfileRoute = .user(sourceChatID)
        } else {
            senderProfileRoute = .chat(sourceChatID)
        }
    }

    /// Tapping a member tag opens the tag editor when Telegram's permissions allow it:
    /// members may change their own tag (chat.permissions.can_edit_tag), administrators
    /// with can_manage_tags may change anybody's tag.
    private func beginTagEdit(for userID: Int64) {
        guard userID > 0, let chat else { return }
        if userID == store.myUserID {
            guard chat.canEditTag(of: userID, myUserID: store.myUserID) else {
                store.showToast("当前群组不允许成员设置头衔")
                return
            }
        } else {
            guard chat.rights.canManageTags else {
                store.showToast("需要管理员权限才能修改他人头衔")
                return
            }
        }
        store.loadChatMemberStatus(chatID: chatID, userID: userID)
        tagEditTarget = userID
    }

    @ViewBuilder
    private func messageRow(_ message: MessageItem,
                            continuesSenderGroup: Bool,
                            showAvatar: Bool,
                            albumMessages: [MessageItem]? = nil,
                            isExpandedAlbum: Bool = false,
                            onExpandAlbum: @escaping () -> Void = {}) -> some View {
        let replyTarget = message.replyToMessageID.flatMap { store.message($0, in: chatID) }
        let swipeThreshold = swipeReplyThreshold(for: message, albumMessages: albumMessages,
                                                 isExpandedAlbum: isExpandedAlbum)
        VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
            MessageRow(store: store, message: message,
                       name: store.authorName(of: message),
                       // WeChat repeats the nickname (and avatar) on every incoming group message.
                       showName: chat?.isGroup == true,
                       showAvatar: showAvatar,
                       avatarPath: avatarPath(for: message),
                       avatarAssetName: store.disguiseAvatarAssetName(for: message),
                       animationPath: animatedAvatarPath(for: message),
                       rank: store.memberRank(for: chatID, userID: message.senderID),
                       replyTarget: replyTarget,
                       replyAuthor: replyTarget.map { store.authorName(of: $0) } ?? "回复消息",
                       onReplyTap: {
                           if let target = message.replyToMessageID { navigateToMessage(target, rememberOrigin: true) }
                       },
                       onReaction: { emoji in
                           guard chat?.canReact == true else { return }
                           store.toggleReaction(emoji, on: message.id, in: chatID)
                       },
                       columnWidth: messageColumnWidth,
                       albumMessages: albumMessages,
                       isExpandedAlbum: isExpandedAlbum,
                       onExpandAlbum: onExpandAlbum,
                       onOpenMedia: { openGallery($0) },
                       onTap: { tap($0) },
                       onFailedTap: { store.retryMessage($0.id, in: chatID) },
                       contextActions: contextActions(for: message),
                       canReact: chat?.canReact ?? false,
                       onContextOpen: { dismissInput() },
                       onAvatarTap: { openSenderProfile(message) },
                       onTagTap: { beginTagEdit(for: message.senderID ?? 0) },
                       onForwardTap: { openForwardOrigin(message) },
                       swipeToReplyThreshold: swipeThreshold,
                       onSwipeReply: { beginReply(to: message) })
            if let replyInfo = message.replyInfo, replyInfo.replyCount > 0 {
                Button { threadMessage = message } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bubble.left").font(.system(size: 11, weight: .medium))
                        Text("\(replyInfo.replyCount)条评论").font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(WeColors.green)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(WeColors.bar, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(message.outgoing ? .trailing : .leading, 52)
                .accessibilityLabel("查看\(replyInfo.replyCount)条评论")
            }
            if let speech = message.speechText {
                Text(speech + (message.speechPending ? "…" : ""))
                    .font(.system(size: 15)).foregroundStyle(WeColors.bubbleText)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(WeColors.incomingBubble, in: RoundedRectangle(cornerRadius: 4))
                    .frame(maxWidth: messageColumnWidth * 0.6, alignment: message.outgoing ? .trailing : .leading)
                    .padding(message.outgoing ? .trailing : .leading, 52)
                    .modifier(MessageTextSelection())
            }
        }
        .padding(.leading, selectingMessages ? 40 : 0)
        .frame(maxWidth: .infinity, alignment: message.outgoing ? .trailing : .leading)
        .id(message.id)
        .overlay(alignment: .leading) {
            if selectingMessages {
                selectionBadge(selected: selectedMessageIDs.contains(message.id))
                    .padding(.leading, 10)
            }
        }
        .overlay {
            // In selection mode the whole row toggles selection and swallows taps on media/links.
            if selectingMessages {
                Color.clear.contentShape(Rectangle()).onTapGesture { toggleSelection(message.id) }
            }
        }
    }
}

// Required Notice: PhotoStack by Wren036 (https://github.com/Wren036/PhotoStack)
// Interaction model adapted for SwiftUI under PolyForm Noncommercial 1.0.0:
// https://polyformproject.org/licenses/noncommercial/1.0.0
private struct StickerPackSheet: View {
    @Bindable var store: TelegramStore
    let pack: StickerPackDetail
    let chatID: Int64
    let canSendStickers: Bool
    @Environment(\.dismiss) private var dismiss

    private var favoriteIDs: Set<Int64> { Set(store.favoriteStickers.map(\.id)) }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: pack.title.isEmpty ? "贴纸包" : pack.title,
                              actionTitle: "分享",
                              actionEnabled: !pack.isLoading && !pack.name.isEmpty) {
                store.shareStickerPack(pack)
            }

            if pack.isLoading {
                VStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if pack.error != nil {
                VStack(spacing: 12) {
                    Spacer()
                    Text("贴纸包加载失败")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(WeUIStyle.primaryText)
                    Button("重试") { store.openStickerPack(id: pack.id) }
                        .buttonStyle(WeUIPrimaryButtonStyle())
                        .frame(width: 132)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if pack.stickers.isEmpty {
                VStack {
                    Spacer()
                    Text("贴纸包暂无贴纸")
                        .font(.system(size: 16))
                        .foregroundStyle(WeUIStyle.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(pack.count) 个贴纸")
                        .font(.system(size: 14))
                        .foregroundStyle(WeUIStyle.secondaryText)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                                  spacing: 8) {
                            ForEach(pack.stickers) { sticker in
                                StickerPackCell(store: store, sticker: sticker,
                                                isFavorite: favoriteIDs.contains(sticker.id)) {
                                    send(sticker)
                                }
                            }
                        }
                        .padding(.horizontal, 12).padding(.bottom, 12)
                    }
                }
            }

            if !pack.isLoading, pack.error == nil {
                Button {
                    store.setStickerPackInstalled(pack.id, installed: !pack.isInstalled)
                } label: {
                    Text(pack.isInstalled ? "移除贴纸包" : "添加贴纸包")
                }
                .buttonStyle(WeUIPrimaryButtonStyle())
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
            }
        }
        .background(WeUIStyle.surface)
        .presentationDetents([.medium, .large])
    }

    private func send(_ sticker: StickerItem) {
        guard canSendStickers else {
            store.showToast("当前聊天不能发送贴纸")
            return
        }
        store.sendSticker(sticker, to: chatID)
        dismiss()
    }
}

private struct StickerPackCell: View {
    @Bindable var store: TelegramStore
    let sticker: StickerItem
    let isFavorite: Bool
    let onSend: () -> Void

    var body: some View {
        Button(action: onSend) {
            StickerMedia(path: store.inputMediaPaths[sticker.id] ?? sticker.path,
                         thumbnailPath: sticker.thumbnailFileID.flatMap { store.inputMediaPaths[$0] } ?? sticker.thumbnailPath,
                         format: sticker.format, fallback: sticker.emoji, displaySize: 64)
                .frame(width: 64, height: 64)
        }
        .padding(6)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .topTrailing) {
            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(WeUIStyle.brand)
                    .padding(3)
                    .accessibilityHidden(true)
            }
        }
        .contextMenu {
            Button(isFavorite ? "取消收藏" : "收藏") {
                store.toggleFavoriteSticker(sticker)
            }
        }
        .onAppear { store.requestInputMedia(sticker) }
        .buttonStyle(.plain)
        .accessibilityLabel(sticker.emoji.isEmpty ? "贴纸" : sticker.emoji)
        .accessibilityHint("轻点发送，长按收藏")
    }
}

struct AlbumStackView: View {
    @Bindable var store: TelegramStore
    let messages: [MessageItem]
    let onExpand: () -> Void
    let onOpenMedia: (MessageItem) -> Void

    private let stageWidth: CGFloat = 142
    private let stageHeight: CGFloat = 190
    private let peek: CGFloat = 15
    private let peekStep: CGFloat = 12
    private let rotationStep: CGFloat = 2.2
    private let scaleStep: CGFloat = 0.08
    @State private var revealedSpoilers: Set<String> = []
    private func spoilerKey(_ message: MessageItem) -> String { "\(store.accountID):\(store.myUserID):\(message.chatID):\(message.id):\(message.fileID ?? 0)" }
    private func concealed(_ message: MessageItem) -> Bool { message.hasSpoiler && !revealedSpoilers.contains(spoilerKey(message)) }
    @State private var currentIndex = 0
    @State private var settleDirection = 0
    @State private var settleProgress: CGFloat = 0
    @GestureState private var drag = AlbumDrag()

    private var visibleQuota: (left: Int, right: Int) {
        let leftAvailable = currentIndex
        let rightAvailable = messages.count - currentIndex - 1
        var left = min(leftAvailable, 1)
        var right = min(rightAvailable, 1)
        if left + right < 2 {
            left = min(leftAvailable, 2 - right)
            right = min(rightAvailable, 2 - left)
        }
        return (left, right)
    }

    var body: some View {
        ZStack {
            ForEach(messages.indices.filter { abs($0 - currentIndex) <= 2 }, id: \.self) { index in
                image(for: messages[index])
                    .frame(width: stageWidth, height: stageHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.14), radius: 7, y: 3)
                    .modifier(AlbumCardMotion(progress: activeProgress) { progress in
                        self.pose(for: index, progress: progress, direction: activeDirection)
                    })
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                    .background { if index == currentIndex { GalleryFrameReporter(messageID: messages[index].id) } }
                    .onTapGesture {
                        guard index == currentIndex else { return }
                        if concealed(messages[index]) { revealedSpoilers.insert(spoilerKey(messages[index])) }
                        else { onOpenMedia(messages[index]) }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(messages[index].kind == .video ? "视频" : "图片")
                    .accessibilityValue(concealed(messages[index]) ? "防剧透媒体，点击揭开遮罩" : "点击查看媒体")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHidden(index != currentIndex)
            }

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button(action: onExpand) {
                        Label("展开 \(messages.count)", systemImage: "square.on.square")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(9)
                }
            }
        }
        .frame(width: stageWidth, height: stageHeight)
        .frame(width: stageWidth + (peek + peekStep) * 2, height: stageHeight)
        .contentShape(Rectangle())
        .simultaneousGesture(dragGesture)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("图片组，共 \(messages.count) 张，第 \(currentIndex + 1) 张")
    }

    private var activeDirection: Int {
        if settleDirection != 0 { return settleDirection }
        return drag.translation < 0 ? -1 : (drag.translation > 0 ? 1 : 0)
    }

    private var activeProgress: CGFloat {
        if settleDirection != 0 { return settleProgress }
        guard activeDirection != 0 else { return 0 }
        return min(1, abs(drag.translation) / max(120, drag.startX))
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($drag) { value, state, _ in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                state = AlbumDrag(translation: value.translation.width, startX: value.startLocation.x)
            }
            .onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height) else { return }
                let progress = min(1, abs(dx) / max(120, value.startLocation.x))
                let velocity = (value.predictedEndTranslation.width - dx) / 0.25
                let direction = dx < 0 ? -1 : 1
                let canAdvance = direction < 0 ? currentIndex < messages.count - 1 : currentIndex > 0
                let fling = abs(velocity) > 400 && velocity.sign == dx.sign && progress > 0.04
                settleDrag(translation: dx, startX: value.startLocation.x,
                           cancelled: !canAdvance || !(progress > 0.5 || fling))
            }
    }

    private func settleDrag(translation: CGFloat, startX: CGFloat, cancelled: Bool) {
        let direction = translation < 0 ? -1 : 1
        settleDirection = direction
        settleProgress = min(1, abs(translation) / max(120, startX))
        let finish = !cancelled
        let duration = max(0.14, (1 - settleProgress) * 0.34)
        withAnimation(.easeOut(duration: duration), completionCriteria: .logicallyComplete) {
            settleProgress = finish ? 1 : 0
        } completion: {
            if finish {
                currentIndex = min(max(currentIndex - direction, 0), messages.count - 1)
            }
            settleDirection = 0
            settleProgress = 0
        }
    }

    private func pose(for index: Int, progress p: CGFloat, direction dir: Int) -> AlbumCardPose {
        let quota = visibleQuota
        guard dir != 0, p > 0 else {
            if index < currentIndex {
                let depth = currentIndex - index
                return AlbumCardPose(x: -peek - CGFloat(depth - 1) * peekStep,
                                     rotation: -rotationStep * CGFloat(depth),
                                     scale: 1 - scaleStep * CGFloat(depth),
                                     opacity: depth <= quota.left ? 1 : 0,
                                     zIndex: Double(40 - depth))
            }
            if index > currentIndex {
                let depth = index - currentIndex
                return AlbumCardPose(x: peek + CGFloat(depth - 1) * peekStep,
                                     rotation: rotationStep * CGFloat(depth),
                                     scale: 1 - scaleStep * CGFloat(depth),
                                     opacity: depth <= quota.right ? 1 : 0,
                                     zIndex: Double(100 - depth))
            }
            return AlbumCardPose(zIndex: 100)
        }

        let atBoundary = (dir < 0 && currentIndex == messages.count - 1) || (dir > 0 && currentIndex == 0)
        if atBoundary {
            if index == currentIndex {
                return AlbumCardPose(x: CGFloat(dir) * 24 * p,
                                     rotation: CGFloat(dir) * 2.5 * p, zIndex: 110)
            }
            let depth = abs(index - currentIndex)
            if index == currentIndex + dir {
                return AlbumCardPose(x: CGFloat(dir) * (peek + 8 * p),
                                     rotation: CGFloat(dir) * rotationStep,
                                     scale: 1 - scaleStep, zIndex: 100)
            }
            if depth == 2 {
                return AlbumCardPose(x: CGFloat(dir) * (peek + peekStep + 5 * p),
                                     rotation: CGFloat(dir) * rotationStep * 2,
                                     scale: 1 - scaleStep * 2, zIndex: 99)
            }
            return AlbumCardPose(opacity: 0, zIndex: -1)
        }

        let maxX = stageWidth * 0.52
        let currentX: CGFloat
        let currentRotation: CGFloat
        let currentScale: CGFloat
        if p <= 0.5 {
            let q = p / 0.5
            currentX = CGFloat(dir) * maxX * q
            currentRotation = CGFloat(dir) * 8 * q
            currentScale = 1
        } else {
            let q = (p - 0.5) / 0.5
            currentX = CGFloat(dir) * (maxX - (maxX - peek) * q)
            currentRotation = CGFloat(dir) * (8 - (8 - rotationStep) * q)
            currentScale = 1 - scaleStep * q
        }
        if index == currentIndex {
            return AlbumCardPose(x: currentX, rotation: currentRotation, scale: currentScale,
                                 zIndex: p < 0.5 ? 110 : 102)
        }

        let incomingIndex = currentIndex - dir
        if index == incomingIndex {
            return AlbumCardPose(x: -CGFloat(dir) * peek * (1 - p),
                                 rotation: -CGFloat(dir) * rotationStep * (1 - p),
                                 scale: 1 - scaleStep + scaleStep * p,
                                 zIndex: 105)
        }

        let incomingSecondIndex = currentIndex - dir * 2
        if index == incomingSecondIndex {
            let q = max(0, (p - 0.5) / 0.5)
            let x = -CGFloat(dir) * peek * (1 - p)
            let opacity = min(1, q / 0.18) * 0.55 + 0.45 * q
            return AlbumCardPose(x: x * (1 - q) - CGFloat(dir) * peek * q,
                                 rotation: -CGFloat(dir) * (rotationStep * 2 - rotationStep * q),
                                 scale: 1 - scaleStep * 2.5 + scaleStep * 1.5 * q,
                                 opacity: opacity,
                                 zIndex: dir < 0 ? 98 : 38)
        }

        if index == currentIndex + dir {
            let newIndex = currentIndex - dir
            let depth = abs(index - newIndex)
            let staysVisible = index < newIndex ? depth <= quota.left : depth <= quota.right
            let q = max(0, (p - 0.5) / 0.5)
            if staysVisible {
                return AlbumCardPose(x: CGFloat(dir) * (peek + peekStep * p),
                                     rotation: CGFloat(dir) * (rotationStep + rotationStep * p),
                                     scale: 1 - scaleStep - scaleStep * p,
                                     zIndex: Double(40 - depth))
            }
            let eased = 1 - (1 - q) * (1 - q)
            let x = CGFloat(dir) * peek * (1 - eased) + currentX * eased
            let opacity = 1 - (min(1, q / 0.18) * 0.55 + 0.45 * q)
            return AlbumCardPose(x: x, rotation: CGFloat(dir) * rotationStep,
                                 scale: 1 - scaleStep - scaleStep * 1.5 * q,
                                 opacity: opacity, zIndex: 38)
        }

        return AlbumCardPose(opacity: 0, zIndex: -1)
    }

    private func image(for message: MessageItem) -> some View {
        MediaThumbnail(store: store, message: message, contentMode: .fill, concealsSpoiler: concealed(message))
    }
}

private struct AlbumDrag: Equatable {
    var translation: CGFloat = 0
    var startX: CGFloat = 0
}

private struct AlbumCardPose {
    var x: CGFloat = 0
    var rotation: CGFloat = 0
    var scale: CGFloat = 1
    var opacity: CGFloat = 1
    var zIndex: Double = 0
}

private struct AlbumCardMotion: AnimatableModifier {
    var progress: CGFloat
    let poseAtProgress: (CGFloat) -> AlbumCardPose

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let pose = poseAtProgress(progress)
        content
            .offset(x: pose.x)
            .rotationEffect(.degrees(pose.rotation))
            .scaleEffect(pose.scale)
            .opacity(pose.opacity)
            .zIndex(pose.zIndex)
    }
}

/// Internal links carry the original tag, never the soft-wrapped display string.
struct MessageHashtag: Identifiable {
    let query: String
    var id: String { query }

    var url: URL? {
        var components = URLComponents()
        components.scheme = "tg"
        components.host = "search_hashtag"
        components.queryItems = [URLQueryItem(name: "hashtag", value: query)]
        return components.url
    }

    init(query: String) { self.query = query }

    init?(url: URL) {
        guard url.scheme == "tg", url.host == "search_hashtag",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "hashtag" })?.value,
              query.first == "#", query.count > 1,
              query.dropFirst().allSatisfy(Self.isTagCharacter) else { return nil }
        self.query = query
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let protectedTypes: Set<String> = [
        "textEntityTypeCode", "textEntityTypePre", "textEntityTypePreCode",
        "textEntityTypeUrl", "textEntityTypeTextUrl", "textEntityTypeMention", "textEntityTypeMentionName",
        "textEntityTypeEmailAddress", "textEntityTypePhoneNumber", "textEntityTypeBotCommand", "textEntityTypeCashtag"
    ]

    private static func isTagCharacter(_ character: Character) -> Bool {
        if character.isLetter || character.isNumber || character == "_" { return true }
        // Iterate whole graphemes so skin tones, flags, keycaps and ZWJ emoji stay intact.
        guard let first = character.unicodeScalars.first else { return false }
        return first.properties.isEmoji && (first.value > 0x7F || character.unicodeScalars.count > 1)
    }

    static func ranges(in text: String, entities: [MessageEntity]) -> [NSRange] {
        let valid = entities.compactMap { entity in entity.range(in: text).map { (entity, $0) } }
        let protected = valid.filter { protectedTypes.contains($0.0.type) }.map { $0.1 }
            + (linkDetector?.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).map(\.range) ?? [])
        var ranges = valid.filter { $0.0.type == "textEntityTypeHashtag" }.map { $0.1 }
        var index = text.startIndex
        var previous: Character?
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            defer { previous = character; index = next }
            guard character == "#", previous.map({ !isTagCharacter($0) && $0 != "#" }) ?? true else { continue }
            var end = next
            while end < text.endIndex, isTagCharacter(text[end]) { end = text.index(after: end) }
            guard end > next else { continue }
            let range = NSRange(index..<end, in: text)
            guard !protected.contains(where: { NSIntersectionRange($0, range).length > 0 }) else { continue }
            // TDLib can stop before an emoji suffix; extend that tag without losing it.
            if let existing = ranges.firstIndex(where: { $0.location == range.location }) {
                if ranges[existing].length < range.length { ranges[existing] = range }
            } else if !ranges.contains(where: { NSIntersectionRange($0, range).length > 0 }) {
                ranges.append(range)
            }
        }
        return ranges.filter { range in !protected.contains { NSIntersectionRange($0, range).length > 0 } }
            .sorted { $0.location < $1.location }
    }
}

struct RichMessageText: View {
    let text: String
    let entities: [MessageEntity]
    var fontSize: CGFloat = 16
    var tracking: CGFloat = 0

    private final class CacheKey: NSObject {
        let text: String
        let entities: [MessageEntity]
        let fontSize: CGFloat
        let tracking: CGFloat
        init(_ text: String, _ entities: [MessageEntity], _ fontSize: CGFloat, _ tracking: CGFloat) {
            self.text = text; self.entities = entities; self.fontSize = fontSize; self.tracking = tracking
        }
        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(text); hasher.combine(entities); hasher.combine(fontSize); hasher.combine(tracking)
            return hasher.finalize()
        }
        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? CacheKey else { return false }
            return text == other.text && entities == other.entities && fontSize == other.fontSize && tracking == other.tracking
        }
    }
    private final class CachedText: NSObject {
        let source: NSAttributedString
        var display: AttributedString?
        init(_ source: NSAttributedString) { self.source = source }
    }
    private static let textCache: NSCache<CacheKey, CachedText> = {
        let cache = NSCache<CacheKey, CachedText>()
        cache.countLimit = 256; cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let codeTypes: Set<String> = ["textEntityTypeCode", "textEntityTypePre", "textEntityTypePreCode"]
    private static let linkTypes: Set<String> = ["textEntityTypeUrl", "textEntityTypeTextUrl", "textEntityTypeMention",
                                                "textEntityTypeMentionName", "textEntityTypeEmailAddress", "textEntityTypePhoneNumber", "textEntityTypeHashtag"]

    /// Shared with the context menu's UIKit selection view so both render the same string.
    static func makeAttributedString(text: String, entities: [MessageEntity], fontSize: CGFloat = 16,
                                     tracking: CGFloat = 0) -> NSAttributedString {
        let key = CacheKey(text, entities, fontSize, tracking)
        if let cached = textCache.object(forKey: key) { return cached.source }
        let wrapped = Self.addBreakOpportunities(to: text)
        let result = NSMutableAttributedString(string: wrapped.text, attributes: [
            .font: UIFont.systemFont(ofSize: fontSize), .foregroundColor: UIColor.label, .kern: tracking
        ])
        let valid = entities.compactMap { entity in entity.range(in: text).map { (entity, $0) } }
        func displayRange(_ source: NSRange) -> NSRange {
            let start = wrapped.outputOffset(for: source.location, end: false)
            return NSRange(location: start, length: wrapped.outputOffset(for: NSMaxRange(source), end: true) - start)
        }
        func addLink(_ target: String, range: NSRange) {
            guard let url = linkURL(target) else { return }
            result.addAttributes([.link: url, .foregroundColor: UIColor(WeUIStyle.link)], range: displayRange(range))
        }
        // Some local/legacy messages have no URL entities. Detect on the ORIGINAL text:
        // soft wrapping must never insert zero-width characters into the URL target.
        let protected = valid.filter { codeTypes.contains($0.0.type) || linkTypes.contains($0.0.type) }.map { $0.1 }
        for match in linkDetector?.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)) ?? [] {
            guard !protected.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                  let url = match.url else { continue }
            addLink(url.absoluteString, range: match.range)
        }
        for range in MessageHashtag.ranges(in: text, entities: entities) {
            let tag = (text as NSString).substring(with: range)
            if let url = MessageHashtag(query: tag).url { addLink(url.absoluteString, range: range) }
        }
        for (entity, sourceRange) in valid {
            let range = displayRange(sourceRange)
            switch entity.type {
            case "textEntityTypeBold", "textEntityTypeItalic":
                let trait: UIFontDescriptor.SymbolicTraits = entity.type == "textEntityTypeBold" ? .traitBold : .traitItalic
                result.enumerateAttribute(.font, in: range) { value, run, _ in
                    let font = value as? UIFont ?? UIFont.systemFont(ofSize: fontSize)
                    if let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(trait)) {
                        result.addAttribute(.font, value: UIFont(descriptor: descriptor, size: font.pointSize), range: run)
                    }
                }
            case "textEntityTypeSpoiler": result.addAttribute(.wegramSpoiler, value: true, range: range)
            case "textEntityTypeUnderline": result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case "textEntityTypeStrikethrough": result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case "textEntityTypeCode", "textEntityTypePre", "textEntityTypePreCode":
                result.addAttribute(.font, value: UIFont.monospacedSystemFont(ofSize: max(1, fontSize - 1), weight: .regular), range: range)
                result.addAttribute(.backgroundColor, value: UIColor.systemGray6, range: range)
            case "textEntityTypeUrl", "textEntityTypeTextUrl", "textEntityTypeMention", "textEntityTypeMentionName",
                 "textEntityTypeEmailAddress", "textEntityTypePhoneNumber":
                let visible = (text as NSString).substring(with: sourceRange)
                let target: String
                switch entity.type {
                case "textEntityTypeTextUrl": target = entity.value
                case "textEntityTypeMention": target = "https://t.me/" + String(visible.dropFirst())
                case "textEntityTypeMentionName": target = "tg://user?id=\(entity.tdlib.object("type").int64("user_id"))"
                case "textEntityTypeEmailAddress": target = "mailto:" + visible
                case "textEntityTypePhoneNumber": target = "tel:" + visible.filter { $0.isNumber || $0 == "+" }
                default: target = visible
                }
                addLink(target, range: sourceRange)
            default: break
            }
        }
        let source = NSAttributedString(attributedString: result)
        textCache.setObject(CachedText(source), forKey: key, cost: text.utf16.count * 8 + entities.count * 128)
        return source
    }

    static func linkURL(_ value: String) -> URL? {
        var target = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, target.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        if target.hasPrefix("//") {
            target = "https:" + target
        } else if let scheme = URLComponents(string: target)?.scheme {
            // A bare host with a port can be mistaken for a custom URL scheme.
            if scheme.contains(".") { target = "https://" + target }
        } else {
            target = "https://" + target
        }
        guard let components = URLComponents(string: target), let scheme = components.scheme?.lowercased(),
              ["http", "https", "tg", "mailto", "tel", "ton", "tonsite", "ftp"].contains(scheme) else { return nil }
        if ["http", "https", "ftp", "tonsite"].contains(scheme), components.host?.isEmpty != false { return nil }
        return components.url
    }

    static func makeDisplayString(text: String, entities: [MessageEntity], fontSize: CGFloat = 16,
                                  tracking: CGFloat = 0) -> AttributedString {
        let key = CacheKey(text, entities, fontSize, tracking)
        if let cached = textCache.object(forKey: key)?.display { return cached }
        let source = makeAttributedString(text: text, entities: entities, fontSize: fontSize, tracking: tracking)
        guard let uiKit = try? AttributedString(source, including: \.uiKit) else { return AttributedString(text) }
        var result = uiKit
        // UIFont/UIColor and SwiftUI Font/Color are different attribute keys. Merely
        // selecting the SwiftUI scope during bridging drops the UIKit styles.
        for run in uiKit.runs {
            if let font = run.uiKit.font { result[run.range].font = Font(font) }
            if let color = run.uiKit.foregroundColor { result[run.range].foregroundColor = Color(color) }
            if let color = run.uiKit.backgroundColor { result[run.range].backgroundColor = Color(color) }
            if run.uiKit.underlineStyle == .single { result[run.range].underlineStyle = .single }
            if run.uiKit.strikethroughStyle == .single { result[run.range].strikethroughStyle = .single }
        }
        textCache.object(forKey: key)?.display = result
        return result
    }

    private var attributedText: AttributedString {
        Self.makeDisplayString(text: text, entities: entities, fontSize: fontSize, tracking: tracking)
    }

    @ViewBuilder var body: some View {
        if entities.contains(where: { $0.type == "textEntityTypeSpoiler" && $0.range(in: text) != nil }) {
            SpoilerMessageText(text: Self.makeAttributedString(text: text, entities: entities, fontSize: fontSize, tracking: tracking))
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(attributedText)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private struct WrappedText {
        let text: String
        let insertionOffsets: [Int]

        func outputOffset(for sourceOffset: Int, end: Bool) -> Int {
            var low = 0, high = insertionOffsets.count
            while low < high {
                let middle = (low + high) / 2
                if end ? insertionOffsets[middle] <= sourceOffset : insertionOffsets[middle] < sourceOffset { low = middle + 1 }
                else { high = middle }
            }
            return sourceOffset + low
        }
    }

    private static func addBreakOpportunities(to source: String) -> WrappedText {
        let ns = source as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let whitespace = CharacterSet.whitespacesAndNewlines
        var token: [NSRange] = []
        var breaks: [Int] = []

        func flushToken() {
            guard token.count > 28 else { token.removeAll(keepingCapacity: true); return }
            for index in stride(from: 18, to: token.count, by: 18) {
                breaks.append(token[index].location)
            }
            token.removeAll(keepingCapacity: true)
        }

        ns.enumerateSubstrings(in: fullRange, options: .byComposedCharacterSequences) { substring, range, _, _ in
            guard let substring else { return }
            if substring.rangeOfCharacter(from: whitespace) != nil {
                flushToken()
            } else {
                token.append(range)
            }
        }
        flushToken()
        breaks = Array(Set(breaks)).sorted()
        guard !breaks.isEmpty else { return WrappedText(text: source, insertionOffsets: []) }

        let output = NSMutableString(string: source)
        for offset in breaks.reversed() { output.insert("\u{200B}", at: offset) }
        return WrappedText(text: output as String, insertionOffsets: breaks)
    }
}


extension NSAttributedString.Key {
    static let wegramSpoiler = NSAttributedString.Key("WegramSpoiler")
}

/// TextKit keeps the original metrics (including emoji / RTL / wrapped links), but
/// never draws concealed glyphs. Clear foreground alone doesn't hide color emoji.
final class SpoilerLayoutManager: NSLayoutManager {
    var revealed = false

    var hiddenCharacterRanges: [NSRange] {
        guard !revealed, let textStorage else { return [] }
        var ranges: [NSRange] = []
        textStorage.enumerateAttribute(.wegramSpoiler, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            if value as? Bool == true { ranges.append(range) }
        }
        return ranges
    }

    func hiddenGlyphRanges(in range: NSRange) -> [NSRange] {
        var indexes = IndexSet()
        for characters in hiddenCharacterRanges {
            let hidden = NSIntersectionRange(glyphRange(forCharacterRange: characters, actualCharacterRange: nil), range)
            if hidden.length > 0 { indexes.insert(integersIn: hidden.location..<NSMaxRange(hidden)) }
        }
        return indexes.rangeView.map { NSRange(location: $0.lowerBound, length: $0.count) }
    }

    private func visibleGlyphRanges(in range: NSRange) -> [NSRange] {
        var start = range.location
        var visible: [NSRange] = []
        for hidden in hiddenGlyphRanges(in: range) {
            if hidden.location > start { visible.append(NSRange(location: start, length: hidden.location - start)) }
            start = NSMaxRange(hidden)
        }
        if start < NSMaxRange(range) { visible.append(NSRange(location: start, length: NSMaxRange(range) - start)) }
        return visible
    }

    func spoilerRects(in container: NSTextContainer) -> [CGRect] {
        ensureLayout(for: container)
        var rects: [CGRect] = []
        for range in hiddenGlyphRanges(in: glyphRange(for: container)) {
            enumerateEnclosingRects(forGlyphRange: range, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                rects.append(rect)
            }
        }
        return rects
    }

    override func drawBackground(forGlyphRange range: NSRange, at origin: CGPoint) {
        for visible in visibleGlyphRanges(in: range) { super.drawBackground(forGlyphRange: visible, at: origin) }
    }

    override func drawGlyphs(forGlyphRange range: NSRange, at origin: CGPoint) {
        for visible in visibleGlyphRanges(in: range) { super.drawGlyphs(forGlyphRange: visible, at: origin) }
        guard let container = textContainers.first, let context = UIGraphicsGetCurrentContext() else { return }
        // A stationary dust pattern avoids a timer / particle emitter in every chat row.
        // Reveal crossfades, and Reduce Motion disables that transition entirely.
        for hidden in hiddenGlyphRanges(in: range) {
            enumerateEnclosingRects(forGlyphRange: hidden, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                let mask = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: 0, dy: 1)
                context.saveGState()
                context.addPath(UIBezierPath(roundedRect: mask, cornerRadius: 3).cgPath)
                context.clip()
                UIColor.secondaryLabel.withAlphaComponent(0.12).setFill()
                context.fill(mask)
                UIColor.secondaryLabel.withAlphaComponent(0.65).setFill()
                let dots = UIBezierPath()
                for row in 0..<max(1, Int(ceil(mask.height / 3))) {
                    for column in 0..<max(1, Int(ceil(mask.width / 3))) {
                        let seed = (row * 31 + column * 17) % 11
                        let x = mask.minX + CGFloat(column) * 3 + CGFloat(seed % 3) * 0.55
                        let y = mask.minY + CGFloat(row) * 3 + CGFloat(seed % 4) * 0.35
                        let size: CGFloat = seed.isMultiple(of: 3) ? 1.6 : 1
                        dots.append(UIBezierPath(ovalIn: CGRect(x: x, y: y, width: size, height: size)))
                    }
                }
                dots.fill()
                context.restoreGState()
            }
        }
    }
}

final class SpoilerTextView: UITextView, UITextViewDelegate {
    let spoilerLayout = SpoilerLayoutManager()
    private var source = NSAttributedString()
    private var contentID: AnyHashable?
    private lazy var revealTap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
    var onOpenLink: ((URL) -> Void)?
    var hasHiddenSpoilers: Bool { !spoilerLayout.hiddenCharacterRanges.isEmpty }

    init() {
        let container = NSTextContainer(size: .zero)
        let storage = NSTextStorage()
        storage.addLayoutManager(spoilerLayout)
        spoilerLayout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        backgroundColor = .clear
        isEditable = false
        isScrollEnabled = false
        textContainerInset = .zero
        container.lineFragmentPadding = 0
        dataDetectorTypes = []
        linkTextAttributes = [:]
        delegate = self
        addGestureRecognizer(revealTap)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setContent(_ text: NSAttributedString, id: AnyHashable? = nil) {
        guard !source.isEqual(to: text) || contentID != id else { return }
        source = NSAttributedString(attributedString: text)
        contentID = id
        spoilerLayout.revealed = false
        attributedText = text
        updateConcealment()
    }

    private func updateConcealment() {
        isSelectable = !hasHiddenSpoilers
        revealTap.isEnabled = hasHiddenSpoilers
        isAccessibilityElement = true
        let label = NSMutableString(string: source.string)
        for range in spoilerLayout.hiddenCharacterRanges.reversed() { label.replaceCharacters(in: range, with: "［剧透］") }
        accessibilityLabel = (label as String).replacingOccurrences(of: "\u{200B}", with: "")
        accessibilityHint = hasHiddenSpoilers ? "双击显示剧透内容" : nil
        accessibilityTraits = hasHiddenSpoilers ? [.staticText, .button] : .staticText
        accessibilityCustomActions = hasHiddenSpoilers ? [UIAccessibilityCustomAction(name: "显示剧透", target: self, selector: #selector(accessibilityReveal))] : nil
        spoilerLayout.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: source.length))
        setNeedsDisplay()
    }

    func revealSpoilers(animated: Bool = true) {
        guard hasHiddenSpoilers else { return }
        let reveal = {
            self.spoilerLayout.revealed = true
            self.updateConcealment()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled && window != nil {
            UIView.transition(with: self, duration: 0.18, options: [.transitionCrossDissolve, .allowAnimatedContent], animations: reveal)
        } else { reveal() }
    }

    @objc private func accessibilityReveal() -> Bool {
        revealSpoilers()
        return true
    }

    override func accessibilityActivate() -> Bool {
        if hasHiddenSpoilers { return accessibilityReveal() }
        return super.accessibilityActivate()
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) { activate(at: gesture.location(in: self)) }

    func activate(at point: CGPoint) {
        let location = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        // Test the actual laid-out spoiler rectangles first: revealing a hidden link
        // must never also open it on the same tap, including multi-line / RTL spans.
        if spoilerLayout.spoilerRects(in: textContainer).contains(where: { $0.contains(location) }) {
            revealSpoilers()
            return
        }
        guard layoutManager.numberOfGlyphs > 0 else { return }
        let glyph = layoutManager.glyphIndex(for: location, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(location) else { return }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        if spoilerLayout.hiddenCharacterRanges.contains(where: { NSLocationInRange(index, $0) }) {
            revealSpoilers()
            return
        }
        guard index < source.length, let url = source.attribute(.link, at: index, effectiveRange: nil) as? URL else { return }
        if let onOpenLink { onOpenLink(url) } else { UIApplication.shared.open(url) }
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = textItem.content, let onOpenLink else { return defaultAction }
        return UIAction { _ in onOpenLink(url) }
    }
}

private struct SpoilerMessageText: UIViewRepresentable {
    let text: NSAttributedString
    @Environment(\.openURL) private var openURL

    func makeUIView(context: Context) -> SpoilerTextView { SpoilerTextView() }

    func updateUIView(_ view: SpoilerTextView, context: Context) {
        view.onOpenLink = { openURL($0) }
        view.setContent(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: SpoilerTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? text.size().width
        guard width > 0, width.isFinite else { return nil }
        view.textContainer.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        view.layoutManager.ensureLayout(for: view.textContainer)
        let size = view.layoutManager.usedRect(for: view.textContainer).size
        return CGSize(width: min(width, ceil(size.width)), height: ceil(size.height))
    }
}

struct VideoThumbnail: View {
    let path: String
    @State private var image: UIImage?
    /// First frames are expensive to extract; reused cells and revisits share them.
    private static let frames = NSCache<NSString, UIImage>()

    var body: some View {
        Group {
            if let image = image ?? Self.frames.object(forKey: path as NSString) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                WeUIStyle.subtleFill(0.12)
            }
        }
        .task(id: path) {
            if let cached = Self.frames.object(forKey: path as NSString) { image = cached; return }
            let frame = await Task.detached(priority: .utility) {
                let asset = AVURLAsset(url: URL(fileURLWithPath: path))
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 720, height: 720)
                guard let frame = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil as UIImage? }
                return UIImage(cgImage: frame).preparingForDisplay()
            }.value
            guard let frame else { return }
            Self.frames.setObject(frame, forKey: path as NSString)
            withAnimation(.easeOut(duration: 0.15)) { image = frame }
        }
    }
}

struct ChatNavigationMaterial: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency { WeColors.canvas }
        else {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(WeColors.canvas.opacity(0.75))
                .accessibilityHidden(true)
        }
    }
}

struct BubbleShape: Shape {
    let outgoing: Bool
    let captionAbove: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: 4)
        // Same fixed 20pt tail anchor as the IPA bitmap, regardless of line count or reply height.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: outgoing ? rect.maxX - x : rect.minX + x, y: rect.minY + y)
        }
        path.move(to: point(0, 14.5))
        path.addQuadCurve(to: point(-1, 16), control: point(0, 15.3))
        path.addLine(to: point(-4.4, 19.1))
        path.addQuadCurve(to: point(-4.4, 20.9), control: point(-5.4, 20))
        path.addLine(to: point(-1, 24))
        path.addQuadCurve(to: point(0, 25.5), control: point(0, 24.7))
        path.closeSubpath()
        return path
    }
}

struct FileDocumentGlyph: View {
    let extensionName: String
    let downloading: Bool
    let downloaded: Bool

    static func assetName(extensionName: String, downloading: Bool, downloaded: Bool) -> String {
        let kind: String
        switch extensionName.uppercased() {
        case "DOC", "DOCX": kind = "Word"
        case "XLS", "XLSX": kind = "Excel"
        case "PPT", "PPTX": kind = "Ppt"
        case "PDF": kind = "Pdf"
        case "ZIP", "RAR", "7Z", "TAR", "GZ": kind = "Zip"
        case "TXT": kind = "Txt"
        case "EPUB": kind = "Epub"
        case "PAGES": kind = "Pages"
        case "NUMBERS": kind = "Number"
        case "KEY", "KEYNOTE": kind = "Keynote"
        case "OFD": kind = "Ofd"
        case "HTML", "HTM": kind = "Html"
        case "MD", "MARKDOWN": kind = "Md"
        case "JPG", "JPEG", "PNG", "HEIC", "GIF", "WEBP", "TIFF", "BMP": kind = "Photo"
        case "MP4", "MOV", "MKV", "AVI", "WEBM": kind = "Video"
        case "MP3", "M4A", "FLAC", "WAV", "AAC": kind = "Music"
        case "OGG", "OPUS": kind = "Voice"
        default: kind = "Unknown"
        }
        // A usable local file wins over an in-flight or stale download flag.
        let state = downloaded ? "Complete" : (downloading ? "Downloading" : "Pending")
        return "WeChatFile" + kind + state
    }

    var body: some View {
        Image(Self.assetName(extensionName: extensionName, downloading: downloading, downloaded: downloaded))
            .resizable().scaledToFit().frame(width: 38, height: 48)
            .accessibilityLabel("\(extensionName) 文件，\(downloaded ? "已下载" : (downloading ? "下载中" : "待下载"))")
    }
}

/// Telegram's "Pinned Messages" list; tapping an entry jumps to it in the history.
struct PinnedMessagesSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let onSelect: (Int64) -> Void

    private var pinned: [MessageItem] { store.pinnedMessageLists[chatID] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "置顶消息", leadingTitle: "完成")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(pinned) { message in
                        Button { onSelect(message.id) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 11)).foregroundStyle(WeColors.green)
                                    Text(store.authorName(of: message))
                                        .font(.system(size: 13)).foregroundStyle(WeColors.secondary).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(message.date.formatted(date: .numeric, time: .shortened))
                                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                                }
                                Text(message.previewText)
                                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                    .lineLimit(3).multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                    }
                    if pinned.isEmpty { EmptyState(text: "暂无置顶消息") }
                }
            }
            .buttonStyle(WeUICellButtonStyle())
        }
        .background(WeUIStyle.background)
        .onAppear { store.loadPinnedMessages(in: chatID) }
    }
}

/// WeChat 「收藏」picker: forward one of the Saved Messages into the current chat.
/// Mirrors the Telegram-iOS "Saved Messages" forwarding flow while keeping WeChat styling.
struct SavedMessagesPickerSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let onForward: (Int64, Int64) -> Void
    @Environment(\.dismiss) private var dismiss

    private var items: [MessageItem] { store.savedPickerItems }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "收藏")
            if store.savedPickerLoading && items.isEmpty {
                ProgressView().padding(.top, 60)
                Spacer(minLength: 0)
            } else if items.isEmpty {
                EmptyState(text: "暂无收藏内容")
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { message in
                            Button {
                                onForward(message.id, message.chatID)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: Self.symbol(for: message.kind))
                                        .font(.system(size: 20))
                                        .foregroundStyle(WeColors.green)
                                        .frame(width: 26)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(message.previewText)
                                            .font(.system(size: 16))
                                            .foregroundStyle(WeUIStyle.primaryText)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Text(message.date.weChatTime)
                                            .font(.system(size: 12))
                                            .foregroundStyle(WeColors.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16).frame(minHeight: 64)
                                .background(WeUIStyle.surface)
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                            }
                        }
                    }
                }
                .buttonStyle(WeUICellButtonStyle())
            }
        }
        .background(WeUIStyle.background)
        .onAppear { store.loadSavedMessagesForPicker() }
    }

    private static func symbol(for kind: MessageKind) -> String {
        switch kind {
        case .photo: return "photo"
        case .video: return "video"
        case .animation, .sticker: return "face.smiling"
        case .voice, .audio: return "waveform"
        case .videoNote: return "video.circle"
        case .document: return "doc"
        case .location: return "mappin.and.ellipse"
        case .contact: return "person.crop.circle"
        case .poll: return "chart.bar.doc.horizontal"
        case .call: return "phone"
        case .game: return "gamecontroller"
        default: return "text.alignleft"
        }
    }
}

/// The peer opened from a message avatar.
enum MessageSenderRoute: Hashable {
    case user(Int64)
    case chat(Int64)
}

/// Kept separate from ChatView's large body so Swift can type-check the navigation
/// destination quickly.
struct MessageSenderDestinationView: View {
    @Bindable var store: TelegramStore
    let route: MessageSenderRoute
    let sourceChatID: Int64
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch route {
        case .user(let userID):
            let name = store.userNames[userID] ?? "用户 \(userID)"
            ContactProfileView(store: store, contact: ContactItem(id: userID, name: name))
        case .chat(let infoChatID):
            ChatDetailsView(store: store, chatID: infoChatID,
                            chat: store.chat(by: infoChatID),
                            title: store.title(for: infoChatID),
                            onSelectMessage: { messageID in
                                if infoChatID == sourceChatID {
                                    store.jumpToMessage(messageID, in: infoChatID)
                                } else {
                                    store.requestedMessageJump[infoChatID] = messageID
                                    store.requestedChatID = infoChatID
                                }
                                dismiss()
                            })
        }
    }
}

/// WeChat's 聊天信息 page. Every entry point pushes it as a full page on top of the
/// chat (chat header, forum chat header, sender-avatar navigation), never as a sheet.
struct ChatDetailsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let chat: ChatItem?
    let title: String
    var onSelectMessage: (Int64) -> Void = { _ in }
    /// Opens the media gallery for a shared-media item, paging through the tab's items.
    var onOpenGallery: (MessageItem, [MessageItem]) -> Void = { _, _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var showSearch = false
    @State private var showMedia = false
    @State private var showMembers = false
    @State private var showNotificationSettings = false
    @State private var showManagement = false
    @State private var showStatistics = false
    @State private var showAutoDelete = false
    @State private var showPinned = false
    @State private var showMyTag = false
    @State private var showNewGroup = false
    @State private var showClearHistory = false
    @State private var clearingHistory = false
    @State private var clearHistoryError: String?
    @State private var showReport = false

    private var isPrivate: Bool { chat?.isGroup != true && chat?.isChannel != true }
    private var peerUserID: Int64? { chat?.userID ?? (chat?.isSavedMessages == true ? store.myUserID : nil) }
    private var isPinned: Bool { store.chat(by: chatID)?.isPinned ?? false }

    private var members: [Int64] { store.groupMemberIDs[chatID] ?? [] }
    /// The current user's own tag, editable when chat.permissions.can_edit_tag is set.
    private var myTag: String { store.memberTag(chatID: chatID, userID: store.myUserID) }
    private var canEditMyTag: Bool { chat?.canEditTag(of: store.myUserID, myUserID: store.myUserID) == true }
    private var isMuted: Bool { store.chats.first(where: { $0.id == chatID })?.isMuted ?? false }
    private var canCustomizeAppearance: Bool {
        guard let peer = store.chat(by: chatID) ?? chat,
              let userID = peer.userID else { return false }
        return !peer.isGroup && !peer.isChannel && !peer.isSavedMessages && !peer.isBot &&
            userID != store.myUserID
    }
    /// Supergroups / channels expose statistics only when TDLib reports can_get_statistics.
    private var canViewStatistics: Bool {
        guard chat?.isGroup == true || chat?.isChannel == true else { return false }
        return store.supergroupFullInfo[chatID]?.bool("can_get_statistics") ?? false
    }

    private func settingsRow(_ title: String, accessory: Bool = true) -> some View {
        HStack {
            Text(title).font(.system(size: 17))
            Spacer(minLength: 12)
            if accessory { WeUIAccessory() }
        }
        .foregroundStyle(WeUIStyle.primaryText)
        .padding(.horizontal, 16).frame(minHeight: 56)
        .background(WeUIStyle.surface).contentShape(Rectangle())
    }

    private var privateSettings: some View {
        VStack(spacing: 9) {
            HStack(alignment: .top, spacing: 16) {
                if let userID = peerUserID {
                    NavigationLink {
                        MessageSenderDestinationView(store: store, route: .user(userID), sourceChatID: chatID)
                    } label: {
                        VStack(spacing: 6) {
                            Avatar(name: title, group: false, size: 50,
                                   photoPath: chat?.avatarPath, assetName: chat?.avatarAssetName)
                            Text(title).font(.system(size: 12)).lineLimit(1)
                                .foregroundStyle(WeUIStyle.secondaryText)
                        }.frame(width: 54)
                    }
                    .accessibilityIdentifier("chat.details.peer")
                }
                if let userID = peerUserID, userID != store.myUserID {
                    Button { showNewGroup = true } label: {
                        Image(systemName: "plus").font(.system(size: 28, weight: .ultraLight))
                            .foregroundStyle(WeUIStyle.tertiaryText)
                            .frame(width: 50, height: 50)
                            .overlay { RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(WeUIStyle.tertiaryText, style: StrokeStyle(lineWidth: 1, dash: [5, 4])) }
                    }
                    .accessibilityLabel("发起群聊")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22).padding(.top, 17).padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)

            Button { showSearch = true } label: { settingsRow("查找聊天内容") }
                .accessibilityIdentifier("chat.details.search")
            VStack(spacing: 0) {
                Toggle("消息免打扰", isOn: Binding(get: { isMuted }, set: { store.setMuted($0, for: chatID) }))
                    .padding(.horizontal, 16).frame(minHeight: 56)
                WeChatSeparator(inset: 16)
                Toggle("置顶聊天", isOn: Binding(get: { isPinned }, set: { store.setPinned($0, for: chatID) }))
                    .padding(.horizontal, 16).frame(minHeight: 56)
            }
            .font(.system(size: 17)).tint(WeColors.green).background(WeUIStyle.surface)
            if canCustomizeAppearance {
                NavigationLink(destination: ChatAppearanceView(store: store, chatID: chatID)) {
                    settingsRow("设置当前聊天背景")
                }
            }
            Button { showClearHistory = true } label: {
                settingsRow(clearingHistory ? "正在清空…" : "清空聊天记录", accessory: false)
            }.disabled(clearingHistory)
            if let clearHistoryError { GroupSettingsError(text: clearHistoryError) }
            Button { showReport = true } label: { settingsRow("投诉") }
        }
        .padding(.bottom, 24)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: chat?.isChannel == true ? "频道信息" : (chat?.isGroup == true ? "群聊信息" : "聊天详情"))
            ScrollView {
                if isPrivate { privateSettings }
                else {
                VStack(spacing: 10) {
                    VStack(spacing: 0) {
                        if chat?.isGroup == true && !members.isEmpty {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 16) {
                                ForEach(Array(members.prefix(10)), id: \.self) { userID in
                                    Button { openUser(userID) } label: {
                                        VStack(spacing: 6) {
                                            Avatar(name: store.userNames[userID] ?? "用户", group: false, size: 44,
                                                   photoPath: store.userAvatarPaths[userID])
                                            Text(store.userNames[userID] ?? "用户")
                                                .font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                            .padding(16)
                            Button { showMembers = true } label: {
                                WeChatMenuRow(symbol: "person.2", title: "查看群组成员")
                            }
                        } else {
                            HStack(spacing: 16) {
                                Avatar(name: title, group: chat?.isGroup ?? false, size: 60,
                                       photoPath: chat?.avatarPath, assetName: chat?.avatarAssetName)
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(title).font(.system(size: 20, weight: .medium))
                                    if let userID = chat?.userID,
                                       let username = store.userProfiles[userID]?.username, !username.isEmpty {
                                        Text("@" + username)
                                            .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(20)
                        }
                    }
                    .background(WeUIStyle.surface)

                    VStack(spacing: 0) {
                        if chat?.isGroup == true {
                            HStack(spacing: 16) {
                                Text("群聊名称")
                                Spacer()
                                Text(title).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
                            }
                            .font(.system(size: 16)).padding(.horizontal, 16).frame(minHeight: 54)
                            WeChatSeparator(inset: 16)
                            Button { showMembers = true; store.requestGroupMembers(in: chatID) } label: {
                                WeChatMenuRow(symbol: "person.2", title: "群组成员")
                            }
                            if canEditMyTag {
                                Button { showMyTag = true } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "tag")
                                            .font(.system(size: 20)).foregroundStyle(WeUIStyle.secondaryText)
                                            .frame(width: 24)
                                        Text("我的头衔").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                        Spacer(minLength: 0)
                                        Text(myTag.isEmpty ? "未设置" : myTag)
                                            .font(.system(size: 15)).foregroundStyle(WeUIStyle.secondaryText)
                                            .lineLimit(1)
                                        WeUIAccessory()
                                    }
                                    .padding(.horizontal, 16).frame(minHeight: 54)
                                    .background(WeUIStyle.surface)
                                    .contentShape(Rectangle())
                                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 52) }
                                }
                            }
                        }
                        if let current = store.chat(by: chatID), current.supergroupID != nil,
                           (store.supergroupFullInfo[chatID]?.int64("linked_chat_id") ?? 0) != 0 || (current.isChannel && store.canManageDiscussion(in: chatID)) {
                            NavigationLink(destination: DiscussionGroupView(store: store, chatID: chatID)) {
                                WeChatMenuRow(symbol: "bubble.left.and.bubble.right", title: current.isChannel ? "讨论组" : "关联频道")
                            }
                        }
                        if store.chat(by: chatID)?.isChannel == true, store.directInfo(in: chatID)?.hasDirect == true {
                            ChannelDirectEntry(store: store, chatID: chatID)
                        }
                        // Telegram only exposes channel/supergroup management controls to admins.
                        // Requesting these TDLib APIs as a regular member raises CHAT_ADMIN_REQUIRED.
                        if chat?.rights.isOwner == true || chat?.rights.isAdmin == true {
                            Button { showManagement = true } label: {
                                WeChatMenuRow(symbol: "gearshape",
                                              title: chat?.isChannel == true ? "管理频道" : "管理群组")
                            }
                        }
                        if canViewStatistics {
                            Button { showStatistics = true } label: {
                                WeChatMenuRow(symbol: "chart.bar.xaxis", title: "统计")
                            }
                        }
                        if (store.chat(by: chatID) ?? chat)?.supergroupID != nil {
                            NavigationLink(destination: ChatBoostManagementView(store: store, chatID: chatID)) {
                                WeChatMenuRow(symbol: "bolt.fill", title: "助推")
                            }
                        }
                        if let similarCount = store.similarChatCounts[chatID], similarCount > 0 {
                            NavigationLink(destination: SimilarChatsView(store: store, chatID: chatID,
                                                                         isChannel: chat?.isChannel == true)) {
                                WeChatMenuRow(symbol: "square.stack.3d.up",
                                              title: chat?.isChannel == true ? "相似频道" : "相似群组")
                            }
                        }
                        if canCustomizeAppearance {
                            NavigationLink(destination: ChatAppearanceView(store: store, chatID: chatID)) {
                                WeChatMenuRow(symbol: "paintpalette", title: "聊天外观")
                            }
                        }
                        Button { showSearch = true } label: {
                            WeChatMenuRow(symbol: "magnifyingglass", title: "查找聊天内容")
                        }
                        if let pinned = store.pinnedMessageLists[chatID], !pinned.isEmpty {
                            Button { showPinned = true } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "pin")
                                        .font(.system(size: 20)).foregroundStyle(WeUIStyle.secondaryText)
                                        .frame(width: 24)
                                    Text("置顶消息").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                    Spacer(minLength: 0)
                                    Text("\(pinned.count)").font(.system(size: 15)).foregroundStyle(WeUIStyle.secondaryText)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16).frame(minHeight: 54)
                                .background(WeUIStyle.surface)
                                .contentShape(Rectangle())
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 52) }
                            }
                        }
                        Button { showMedia = true } label: {
                            WeChatMenuRow(symbol: "photo.on.rectangle.angled", title: "媒体与文件")
                        }
                    }
                    .background(WeUIStyle.surface)

                    Button { showNotificationSettings = true } label: {
                        HStack(spacing: 12) {
                            Text("消息免打扰")
                                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            Text(isMuted ? "已开启" : "已关闭")
                                .font(.system(size: 15)).foregroundStyle(WeUIStyle.secondaryText)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    Button { showAutoDelete = true } label: {
                        HStack(spacing: 12) {
                            Text(chat?.isSecret == true ? "自毁计时" : "自动删除消息")
                                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            Text(AutoDeleteOptions.label(chat?.autoDeleteTime ?? 0))
                                .font(.system(size: 15)).foregroundStyle(WeUIStyle.secondaryText)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    if let userID = chat?.userID, let profile = store.userProfiles[userID],
                       !profile.phone.isEmpty || !profile.bio.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            if !profile.phone.isEmpty { Text("手机号：" + profile.phone) }
                            if !profile.bio.isEmpty { Text(profile.bio) }
                        }
                        .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16).background(WeUIStyle.surface)
                    }
                    if let userID = chat?.userID, userID != store.myUserID {
                        Button {
                            if store.isContact(userID) { store.removeContact(userID) }
                            else { store.addContact(userID) }
                        } label: {
                            Text(store.isContact(userID) ? "删除联系人" : "添加到联系人")
                                .font(.system(size: 17))
                                .foregroundStyle(store.isContact(userID) ? WeUIStyle.warning : WeUIStyle.brand)
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .background(WeUIStyle.surface)
                        }
                    }
                }
                .padding(.top, 10).padding(.bottom, 24)
                }
            }
            .buttonStyle(WeUICellButtonStyle())
        }
        .background(WeUIStyle.background)
        .onAppear {
            store.requestChat(chatID)
            if let userID = chat?.userID { store.requestUserProfile(userID) }
            if chat?.isGroup == true { store.requestGroupMembers(in: chatID) }
            if chat?.isGroup == true || chat?.isChannel == true { store.loadSupergroupFullInfo(in: chatID) }
            if chat?.isForum == true { store.loadForumTopics(in: chatID) }
            store.loadPinnedMessages(in: chatID)
            // 相似频道／群组只对超级群组与频道存在；基础群组请求只会得到错误。
            if (store.chat(by: chatID) ?? chat)?.supergroupID != nil {
                store.loadSimilarChatCount(chatID: chatID)
            }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-WegramPreviewChatSearch") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    showSearch = true
                }
            }
            #endif
        }
        .onChange(of: chat?.id) { _, newChatID in
            guard let chatID = newChatID, let chat = store.chat(by: chatID) else { return }
            if chat.isGroup { store.requestGroupMembers(in: chatID) }
            if chat.isGroup || chat.isChannel { store.loadSupergroupFullInfo(in: chatID) }
        }
        .navigationDestination(isPresented: $showSearch) {
            ChatHistorySearchView(store: store, chatID: chatID, chat: chat,
                                  onSelectMessage: onSelectMessage, onOpenGallery: onOpenGallery)
        }
        .sheet(isPresented: $showNewGroup) {
            NewGroupSheet(store: store, initialMembers: Set(peerUserID.map { [$0] } ?? []))
        }
        .sheet(isPresented: $showReport) { MessageReportSheet(store: store, chatID: chatID) }
        .confirmationDialog("清空聊天记录", isPresented: $showClearHistory, titleVisibility: .visible) {
            Button("清空我的聊天记录", role: .destructive) {
                clearingHistory = true
                clearHistoryError = nil
                store.clearChatHistory(chatID) { error in
                    clearingHistory = false
                    clearHistoryError = error
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅清空你这边的记录，不删除会话，也不会删除对方的记录。此操作不可撤销。")
        }
        .sheet(isPresented: $showMedia) {
            SharedMediaView(store: store, chatID: chatID) { message, source in
                showMedia = false
                if message.opensInGallery { onOpenGallery(message, source) }
                else { onSelectMessage(message.id) }
            }
        }
        .sheet(isPresented: $showManagement) {
            NavigationStack {
                GroupManagementView(store: store, chatID: chatID, chat: chat)
            }
        }
        .sheet(isPresented: $showStatistics) {
            NavigationStack {
                ChatStatisticsView(store: store, chatID: chatID, chat: chat)
            }
        }
        .sheet(isPresented: $showNotificationSettings) {
            ChatNotificationSettingsView(store: store, chatID: chatID, scope: notificationScope(for: chat))
        }
        .sheet(isPresented: $showAutoDelete) {
            AutoDeleteTimerSheet(store: store, chatID: chatID, isSecret: chat?.isSecret ?? false)
        }
        .sheet(isPresented: $showPinned) {
            PinnedMessagesSheet(store: store, chatID: chatID) { messageID in
                onSelectMessage(messageID)
                showPinned = false
            }
        }
        .sheet(isPresented: $showMyTag) {
            MemberTagSheet(store: store, chatID: chatID, userID: store.myUserID, initialTag: myTag)
        }
        .sheet(isPresented: $showMembers) {
            VStack(spacing: 0) {
                WeChatSheetHeader(title: "群组成员", leadingTitle: "完成")
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(members, id: \.self) { userID in
                            Button { openUser(userID) } label: {
                                WeChatContactRow(name: store.userNames[userID] ?? "用户 \(userID)",
                                                 photoPath: store.userAvatarPaths[userID])
                            }
                        }
                        if members.isEmpty { EmptyState(text: "暂无已加载的群成员") }
                    }
                }
                .buttonStyle(WeUICellButtonStyle())
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func openUser(_ userID: Int64) {
        store.createChat(with: userID)
        showMembers = false
        dismiss()
    }
}

private struct ForwardDestinationSheet: View {
    @Bindable var store: TelegramStore
    let messageIDs: [Int64]
    let sourceChatID: Int64
    var onForward: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var chats: [ChatItem] {
        store.chats.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: messageIDs.count > 1 ? "转发 \(messageIDs.count) 条消息" : "选择一个聊天")
            SearchBox(text: $query)
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatSectionHeader(title: "最近聊天")
                    ForEach(chats) { chat in
                        Button {
                            // Telegram stages the forward instead of sending: the picked chat
                            // opens with the forward floating above its composer.
                            guard store.prepareForward(messageIDs, from: sourceChatID, to: chat.id) else { return }
                            onForward()
                            dismiss()
                        } label: {
                            WeChatContactRow(name: chat.title, group: chat.isGroup,
                                             photoPath: chat.avatarPath, assetName: chat.avatarAssetName)
                        }
                    }
                    if chats.isEmpty { EmptyState(text: "没有找到聊天") }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .buttonStyle(WeUICellButtonStyle())
        }
        .background(WeUIStyle.background)
    }
}

/// Telegram's staged-forward panel (图一): floats above the composer of the picked chat
/// until 发送 forwards it. Tapping the card opens the forward preview.
private struct PendingForwardStrip: View {
    let pending: PendingForward
    var onOpen: () -> Void
    var onCancel: () -> Void

    private var preview: String {
        guard let first = pending.items.first else { return "转发的消息" }
        return pending.items.count > 1 ? "\(first.preview) 等 \(pending.items.count) 条消息" : first.preview
    }

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(WeColors.green).frame(width: 3)
                .clipShape(Capsule())
            VStack(alignment: .leading, spacing: 3) {
                Text("转发消息").font(.system(size: 14, weight: .semibold)).foregroundStyle(WeColors.green)
                Text(preview).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(WeUIStyle.tertiaryText)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("取消转发")
        }
        .padding(.horizontal, 6)
        .frame(height: 52)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityIdentifier("chat.pendingForward")
    }
}

/// Telegram's forward preview (图二): the staged messages rendered over the destination
/// chat's background, with the forward options card.
private struct ForwardPreviewScreen: View {
    @Bindable var store: TelegramStore
    let pending: PendingForward
    var onChangeRecipient: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var previewMessages: [MessageItem] {
        pending.items.map { item in
            let source = store.message(item.messageID, in: pending.sourceChatID)
            var preview = source ?? MessageItem(id: item.messageID, chatID: pending.sourceChatID, senderID: nil,
                                                text: item.preview, date: Date(), outgoing: true)
            preview.outgoing = true
            if pending.hideSenderNames {
                preview.forwardOrigin = nil
            } else if preview.forwardOrigin == nil, !item.originName.isEmpty {
                preview.forwardOrigin = .hidden(item.originName)
            }
            return preview
        }
    }

    var body: some View {
        ZStack {
            ChatBackgroundView(store: store, chatID: pending.destinationChatID)
            VStack(spacing: 0) {
                VStack(spacing: 2) {
                    Text("转发消息").font(.system(size: 17, weight: .semibold))
                    Text(pending.items.count > 1
                         ? "\(pending.destinationTitle) 会看到选中的 \(pending.items.count) 条消息已被转发"
                         : "\(pending.destinationTitle) 会看到选中的消息已被转发")
                        .font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 12)
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .trailing, spacing: 10) {
                        ForEach(previewMessages, id: \.id) { message in
                            MessageContentView(store: store, message: message, maxWidth: 280, captionAbove: false)
                                .frame(maxWidth: 300, alignment: message.outgoing ? .trailing : .leading)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity)
                }
                HStack {
                    Spacer(minLength: 0)
                    VStack(spacing: 0) {
                        optionRow(icon: pending.hideSenderNames ? "person.fill" : "person.slash",
                                  title: pending.hideSenderNames ? "显示发送者姓名" : "隐藏发送者姓名",
                                  trailing: pending.hideSenderNames ? "checkmark" : nil) {
                            store.pendingForward?.hideSenderNames.toggle()
                        }
                        optionDivider()
                        optionRow(icon: "arrow.left.arrow.right", title: "修改收件人") {
                            onChangeRecipient()
                        }
                        optionDivider()
                        optionRow(icon: "checkmark.circle", title: "应用更改") { dismiss() }
                        optionDivider()
                        optionRow(icon: "trash", title: "取消转发", destructive: true) {
                            store.cancelPendingForward()
                            dismiss()
                        }
                    }
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding(20)
                }
            }
        }
    }

    private func optionDivider() -> some View {
        Divider().padding(.leading, 50)
    }

    private func optionRow(icon: String, title: String, trailing: String? = nil,
                           destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .frame(width: 26)
                    .foregroundStyle(destructive ? Color.red : WeColors.green)
                Text(title).font(.system(size: 15))
                    .foregroundStyle(destructive ? Color.red : WeUIStyle.primaryText)
                Spacer(minLength: 8)
                if let trailing {
                    Image(systemName: trailing).font(.system(size: 14, weight: .semibold)).foregroundStyle(WeColors.green)
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

// Input bar proportions follow SwiftUI-WeChat ChatView.Send; artwork comes from the supplied WeChat APK.
// Panels stay in the chat layout so the history resizes and keeps its reading anchor.
private enum ChatInputPanel { case emoji, more }

private struct ChatMorePanel: View {
    var apps: [AttachmentMenuApp] = []
    var appAvatarPaths: [Int64: String] = [:]
    /// Dedicated bot icons (TDLib ios_animated_icon TGS); falls back to the bot avatar.
    var appIconPaths: [Int64: String] = [:]
    var onApp: (AttachmentMenuApp) -> Void = { _ in }
    var onPhotos: (() -> Void)? = nil
    var onCamera: (() -> Void)? = nil
    var onFile: (() -> Void)? = nil
    var onLocation: (() -> Void)? = nil
    var onContact: (() -> Void)? = nil
    var onPoll: (() -> Void)? = nil
    var onSaved: (() -> Void)? = nil
    var onQuickReply: (() -> Void)? = nil
    var onGift: (() -> Void)? = nil
    var onVideoCall: (() -> Void)? = nil

    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 12

    private struct Item: Identifiable {
        let id: String
        let title: String
        var asset: String? = nil
        var symbol: String? = nil
        var app: AttachmentMenuApp? = nil
        var action: (() -> Void)?
    }

    private var items: [Item] {
        var result = [
            Item(id: "photos", title: "相册", asset: "WeChatPanelPhoto", action: onPhotos),
            Item(id: "camera", title: "拍摄", asset: "WeChatPanelCamera", action: onCamera),
            Item(id: "call", title: "视频通话", asset: "WeChatPanelVideo", action: onVideoCall),
            Item(id: "location", title: "位置", asset: "WeChatPanelLocation", action: onLocation),
            Item(id: "saved", title: "收藏", asset: "WeChatPanelFavorites", action: onSaved)
        ]
        if let onGift {
            result.append(Item(id: "gift", title: "礼物", asset: "WeChatPanelGift", action: onGift))
        }
        result += [
            Item(id: "contact", title: "名片", asset: "WeChatPanelContact", action: onContact),
            Item(id: "poll", title: "投票", symbol: "chart.bar.fill", action: onPoll),
            Item(id: "file", title: "文件", asset: "WeChatPanelFile", action: onFile)
        ]
        if let onQuickReply {
            result.append(Item(id: "quickReply", title: "快捷回复", asset: "WeChatPanelQuickReply", action: onQuickReply))
        }
        result += apps.map { app in
            Item(id: "app:\(app.id)", title: app.name, app: app, action: { onApp(app) })
        }
        return result
    }

    var body: some View {
        let entries = items
        let pageCount = (entries.count + 7) / 8
        GeometryReader { geometry in
            let compact = geometry.size.height < 220
            let topInset: CGFloat = compact ? 8 : 16
            let bottomInset: CGFloat = compact ? 4 : 8
            let indicatorHeight: CGFloat = compact ? 24 : 32
            let rowSpacing: CGFloat = compact ? 8 : 16
            let rowHeight = max(44, (geometry.size.height - topInset - bottomInset - indicatorHeight - rowSpacing) / 2)
            let labelHeight = labelSize * 1.25 * (dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            let availableSide = max(1, (geometry.size.width - 32) / 4 - 16)
            let side = min(64, max(28, rowHeight - labelHeight - 6), availableSide)
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    ForEach(0..<pageCount, id: \.self) { index in
                        ScrollView(showsIndicators: false) {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4), spacing: rowSpacing) {
                                ForEach(0..<8, id: \.self) { offset in
                                    let itemIndex = index * 8 + offset
                                    if itemIndex < entries.count {
                                        item(entries[itemIndex], side: side)
                                            .frame(minHeight: rowHeight, alignment: .top)
                                    } else {
                                        Color.clear.frame(height: rowHeight).accessibilityHidden(true)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, topInset)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .accessibilityIdentifier("chat.more.pager")

                HStack(spacing: 8) {
                    ForEach(0..<pageCount, id: \.self) { index in
                        Circle().fill(WeUIStyle.subtleFill(page == index ? 0.5 : 0.12))
                            .frame(width: 6, height: 6)
                    }
                }
                .frame(height: indicatorHeight)
                .opacity(pageCount > 1 ? 1 : 0)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("功能面板分页")
                .accessibilityValue("第 \(page + 1) 页，共 \(pageCount) 页")
                .accessibilityAdjustableAction { direction in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        switch direction {
                        case .increment: page = min(page + 1, pageCount - 1)
                        case .decrement: page = max(page - 1, 0)
                        @unknown default: break
                        }
                    }
                }
                .accessibilityHidden(pageCount <= 1)
                .accessibilityIdentifier("chat.more.pages")
                .padding(.bottom, bottomInset)
            }
        }
        .onChange(of: entries.map(\.id)) { _, _ in page = min(page, pageCount - 1) }
        .background(WeColors.bar)
        .overlay(alignment: .top) { WeChatSeparator() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.more.panel")
    }

    @ViewBuilder
    private func appIcon(_ app: AttachmentMenuApp, side: CGFloat) -> some View {
        if let path = appIconPaths[app.id] {
            StickerMedia(path: path, thumbnailPath: nil, format: .tgs, fallback: "🤖",
                         displaySize: side, playback: .loop)
                .frame(width: side, height: side)
        } else {
            Avatar(name: app.name, group: false, size: side, photoPath: appAvatarPaths[app.id])
        }
    }

    private func item(_ item: Item, side: CGFloat) -> some View {
        Button { item.action?() } label: {
            VStack(spacing: 6) {
                Group {
                    if let app = item.app {
                        appIcon(app, side: side)
                    } else if let asset = item.asset {
                        Image(asset).resizable().scaledToFit().frame(width: side * 0.5, height: side * 0.5)
                    } else if let symbol = item.symbol {
                        Image(systemName: symbol).font(.system(size: side * 0.42))
                    }
                }
                .foregroundStyle(WeUIStyle.chatMoreIcon)
                .frame(width: side, height: side)
                .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: side * 0.24))
                .accessibilityHidden(true)
                Text(item.title)
                    .font(.system(size: labelSize))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(WeUIStyle.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.action == nil)
        .opacity(item.action == nil ? 0.35 : 1)
        .accessibilityLabel(item.app == nil ? item.title : "打开小程序“\(item.title)”")
        .accessibilityHint(item.action == nil ? "暂不可用" : "")
        .accessibilityIdentifier("chat.more.action.\(item.id)")
    }
}

private struct StarGiftPickerSheet: View {
    @Bindable var store: TelegramStore
    let recipientUserID: Int64
    @Environment(\.dismiss) private var dismiss
    @State private var checkingGiftID: Int64?
    @State private var sendingGiftID: Int64?
    @State private var giftToConfirm: StarGiftItem?
    @State private var showConfirmation = false
    @State private var errorMessage: String?

    private var isBusy: Bool { checkingGiftID != nil || sendingGiftID != nil }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "赠送礼物", leadingTitle: "关闭")
            if let errorMessage {
                GroupSettingsError(text: errorMessage)
                    .padding(.horizontal, 16).padding(.vertical, 10)
            }
            if let error = store.availableGiftsError {
                HStack(spacing: 10) {
                    Text(error).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("重试") { store.loadAvailableGifts(force: true) }
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(WeColors.green)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            if store.availableGifts.isEmpty && store.availableGiftsLoading {
                ProgressView("正在加载礼物…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.availableGifts.isEmpty {
                EmptyState(text: store.availableGiftsError == nil ? "暂时没有可赠送的礼物" : "礼物目录加载失败")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.availableGifts) { gift in giftRow(gift) }
                    }
                }
            }
        }
        .background(WeUIStyle.background)
        .presentationDetents([.medium, .large])
        .task { store.loadAvailableGifts() }
        .confirmationDialog("确认赠送", isPresented: $showConfirmation, titleVisibility: .visible) {
            if let gift = giftToConfirm {
                Button("赠送 · \(StarTransactionItem.grouped(gift.starCount)) Stars") {
                    send(gift)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let gift = giftToConfirm {
                Text("将私密赠送「\(gift.title.isEmpty ? "礼物" : gift.title)」，仅收件人可见。")
            }
        }
        .onChange(of: showConfirmation) { _, isPresented in
            if !isPresented, sendingGiftID == nil { giftToConfirm = nil }
        }
    }

    private func giftRow(_ gift: StarGiftItem) -> some View {
        Button { check(gift) } label: {
            HStack(spacing: 12) {
                if let path = store.giftStickerPath(gift) {
                    StickerMedia(path: path, thumbnailPath: nil, format: .webp, fallback: "🎁",
                                 displaySize: 42, playback: .still)
                        .frame(width: 42, height: 42)
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(WeColors.canvas)
                        .frame(width: 42, height: 42)
                        .overlay { Text("🎁").font(.system(size: 21)) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(gift.title.isEmpty ? "礼物" : gift.title)
                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                    Text("赠送给对方").font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                }
                Spacer(minLength: 8)
                if checkingGiftID == gift.id || sendingGiftID == gift.id {
                    ProgressView().controlSize(.small)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(WeColors.green)
                        Text(StarTransactionItem.grouped(gift.starCount))
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                    }
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 68)
            .background(WeUIStyle.surface)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 70) }
        }
        .buttonStyle(WeUICellButtonStyle())
        .disabled(isBusy)
    }

    private func check(_ gift: StarGiftItem) {
        guard !isBusy else { return }
        errorMessage = nil
        checkingGiftID = gift.id
        store.checkCanSendGift(gift.id) { error in
            checkingGiftID = nil
            if let error {
                errorMessage = error
            } else {
                giftToConfirm = gift
                showConfirmation = true
            }
        }
    }

    private func send(_ gift: StarGiftItem) {
        sendingGiftID = gift.id
        errorMessage = nil
        store.sendStarGift(gift.id, to: recipientUserID, isPrivate: true) { error in
            sendingGiftID = nil
            giftToConfirm = nil
            if let error {
                errorMessage = error
            } else {
                store.showToast("礼物已发送")
                dismiss()
            }
        }
    }
}

private struct QuickReplyPickerSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "快捷回复", leadingTitle: "关闭")
            if store.quickReplyShortcuts.isEmpty {
                EmptyState(text: "还没有快捷回复")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.quickReplyShortcuts) { shortcut in
                            Button {
                                store.sendQuickReply(shortcut.id, to: chatID)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "text.bubble.fill")
                                        .foregroundStyle(WeColors.green)
                                        .frame(width: 28)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("/\(shortcut.name)")
                                            .font(.system(size: 16, weight: .medium))
                                            .foregroundStyle(WeUIStyle.primaryText)
                                        Text(shortcut.preview)
                                            .font(.system(size: 13))
                                            .foregroundStyle(WeUIStyle.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Text("\(shortcut.messageCount) 条")
                                        .font(.system(size: 12))
                                        .foregroundStyle(WeUIStyle.tertiaryText)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16)
                                .frame(minHeight: 64)
                                .background(WeUIStyle.surface)
                                .contentShape(Rectangle())
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 56) }
                            }
                            .buttonStyle(WeUICellButtonStyle())
                        }
                    }
                }
            }
        }
        .background(WeUIStyle.background)
        .presentationDetents([.medium, .large])
        .task { store.loadQuickReplyShortcuts() }
    }
}

private struct AttachmentDraft: Identifiable {
    let id = UUID()
    let url: URL
    let kind: MessageKind
}

private struct DocumentPreview: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

/// QuickLook needs the original extension; TDLib cache files have none, so preview through a named link.
struct DocumentPreviewSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    static func previewURL(path: String, name: String?) -> URL {
        let source = URL(fileURLWithPath: path)
        guard let name, !name.isEmpty, source.pathExtension.isEmpty || source.lastPathComponent != name else { return source }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(abs(path.hashValue))", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let link = directory.appendingPathComponent(name.replacingOccurrences(of: "/", with: "_"))
        if !FileManager.default.fileExists(atPath: link.path) {
            try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        }
        return link
    }

    var body: some View {
        NavigationStack {
            DocumentPreview(url: url)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(url.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("关闭") { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) { ShareLink(item: url) }
                }
        }
    }
}

/// System camera for the 拍摄 entry; returns a photo or video file.
private struct CameraPicker: UIViewControllerRepresentable {
    let onFinish: (URL?, MessageKind) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.videoQuality = .typeHigh
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (URL?, MessageKind) -> Void
        init(onFinish: @escaping (URL?, MessageKind) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let movie = info[.mediaURL] as? URL {
                onFinish(movie, .video)
            } else if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
                onFinish((try? data.write(to: url)) == nil ? nil : url, .photo)
            } else {
                onFinish(nil, .photo)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil, .photo) }
    }
}

extension Date {
    /// WeChat chat time labels: 今天 HH:mm, 昨天 HH:mm, 星期X HH:mm within a week, then dates.
    var weChatMessageTime: String {
        let calendar = Calendar.current
        let pattern: String
        if calendar.isDateInToday(self) { pattern = "HH:mm" }
        else if calendar.isDateInYesterday(self) { pattern = "昨天 HH:mm" }
        else if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: self), to: calendar.startOfDay(for: .now)).day,
                days < 7 { pattern = "EEEE HH:mm" }
        else if calendar.isDate(self, equalTo: .now, toGranularity: .year) { pattern = "M月d日 HH:mm" }
        else { pattern = "yyyy年M月d日 HH:mm" }
        return WeChatDateFormat.string(self, pattern)
    }
}



// MARK: - Scheduled messages (Telegram's scheduled-message flow)

/// Telegram's "Schedule message" sheet. WeChat has no equivalent, so the layout is
/// Telegram's: quick presets, a date picker, and "send when online" for private chats.
private struct ScheduleMessageSheet: View {
    let isPrivate: Bool
    let onSchedule: (MessageSendOptions) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date().addingTimeInterval(3600)
    @State private var whenOnline = false

    private var presets: [(String, Date)] {
        let calendar = Calendar.current
        let now = Date()
        var list: [(String, Date)] = [("1 小时后", now.addingTimeInterval(3600))]
        if let tonight = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now), tonight > now {
            list.append(("今天 18:00", tonight))
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
           let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            list.append(("明天 9:00", nine))
        }
        if let monday = calendar.nextDate(after: now,
                                          matching: DateComponents(hour: 9, minute: 0, weekday: 2),
                                          matchingPolicy: .nextTime) {
            list.append(("下周一 9:00", monday))
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "定时发送", actionTitle: "发送", action: commit)
            ScrollView {
                VStack(spacing: 10) {
                    WeChatSectionHeader(title: "快速选择")
                    VStack(spacing: 0) {
                        ForEach(Array(presets.enumerated()), id: \.offset) { _, preset in
                            Button {
                                date = preset.1
                                whenOnline = false
                            } label: {
                                HStack {
                                    Text(preset.0).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                    Spacer(minLength: 0)
                                    Text(preset.1.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                }
                                .padding(.horizontal, 16).frame(minHeight: 52)
                                .background(WeUIStyle.surface)
                                .contentShape(Rectangle())
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    WeChatSectionHeader(title: "自定义时间")
                    VStack(spacing: 0) {
                        DatePicker("发送时间", selection: $date, in: Date().addingTimeInterval(60)...,
                                   displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.compact)
                            .font(.system(size: 16))
                            .padding(.horizontal, 16).frame(minHeight: 52)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                            .onChange(of: date) { _, _ in whenOnline = false }
                        if isPrivate {
                            Toggle("对方在线时发送", isOn: $whenOnline)
                                .font(.system(size: 16))
                                .padding(.horizontal, 16).frame(minHeight: 52)
                                .background(WeUIStyle.surface)
                        }
                    }
                    Text("定时消息会在指定时间自动发送；可在聊天中的「定时消息」里修改或删除。")
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.top, 4)
                }
                .padding(.top, 10).padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .presentationDetents([.medium, .large])
    }

    private func commit() {
        onSchedule(MessageSendOptions(scheduledDate: whenOnline ? nil : date, sendWhenOnline: whenOnline))
        dismiss()
    }
}

/// Lists a chat's scheduled messages (getChatScheduledMessages) with reschedule / send-now / delete.
private struct ScheduledMessagesSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var rescheduling: MessageItem?
    @State private var rescheduleDate = Date().addingTimeInterval(3600)

    private var messages: [MessageItem] { store.scheduledMessages[chatID] ?? [] }

    private func scheduleLabel(_ message: MessageItem) -> String {
        if message.schedulingWhenOnline { return "对方在线时发送" }
        if let date = message.scheduledDate { return date.formatted(date: .abbreviated, time: .shortened) }
        return "定时消息"
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "定时消息", leadingTitle: "关闭")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(messages) { message in
                        Button {
                            rescheduleDate = message.scheduledDate ?? Date().addingTimeInterval(3600)
                            rescheduling = message
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "clock").font(.system(size: 18))
                                    .foregroundStyle(WeColors.green).frame(width: 26)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(message.text.isEmpty ? message.previewText : message.text)
                                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(2)
                                    Text(scheduleLabel(message))
                                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                }
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 64)
                            .background(WeUIStyle.surface)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 54) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        .contextMenu {
                            Button { store.sendScheduledMessageNow(message.id, in: chatID) } label: {
                                Label("立即发送", systemImage: "paperplane")
                            }
                            Button(role: .destructive) { store.deleteScheduledMessages([message.id], in: chatID) } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                    if messages.isEmpty { EmptyState(text: "暂无定时消息") }
                }
            }
            .background(WeUIStyle.background)
        }
        .onAppear { store.loadScheduledMessages(in: chatID) }
        .presentationDetents([.medium, .large])
        .sheet(item: $rescheduling) { message in
            RescheduleSheet(date: $rescheduleDate) {
                store.rescheduleMessage(message.id, in: chatID, to: rescheduleDate)
                rescheduling = nil
            }
        }
    }
}

private struct RescheduleSheet: View {
    @Binding var date: Date
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "更改发送时间", actionTitle: "完成", action: { onConfirm(); dismiss() })
            DatePicker("发送时间", selection: $date, in: Date().addingTimeInterval(60)...,
                       displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.graphical)
                .padding(.horizontal, 12)
            Spacer(minLength: 0)
        }
        .background(WeUIStyle.background)
        .presentationDetents([.medium, .large])
    }
}

/// Telegram's contact picker for the "名片" attachment: choose a Telegram contact to share.
struct ContactPickerSheet: View {
    @Bindable var store: TelegramStore
    let onPick: (Int64) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var results: [ContactItem] {
        let all = store.contacts
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "选择联系人", actionTitle: "取消") { dismiss() }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(WeColors.secondary)
                TextField("搜索联系人", text: $query)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(WeColors.secondary) }
                }
            }
            .padding(.horizontal, 12).frame(height: 38)
            .background(WeColors.canvas, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results) { contact in
                        Button { onPick(contact.id) } label: {
                            WeChatContactRow(name: contact.name, photoPath: store.userAvatarPaths[contact.id])
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if results.isEmpty { EmptyState(text: "没有可分享的联系人") }
                }
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
        .onAppear { store.loadContactsIfNeeded() }
    }
}


/// Location picker / viewer and poll composer sheets, split out of `ChatView`'s body
/// so the compiler does not have to type-check one enormous modifier chain.
private struct ChatSheets: ViewModifier {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let canSendStickers: Bool
    @Binding var showLocationPicker: Bool
    @Binding var viewedLocation: LocationItem?
    @Binding var showPollComposer: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showLocationPicker) {
                LocationPickerView(store: store, chatID: chatID)
            }
            .sheet(item: $viewedLocation) { location in
                LocationMapView(location: location)
            }
            .sheet(isPresented: $showPollComposer) {
                PollComposerSheet(store: store, chatID: chatID)
            }
            .sheet(item: $store.shareUsersRequest) { request in
                ShareUsersSheet(store: store, request: request)
            }
            .sheet(item: $store.shareChatRequest) { request in
                ShareChatSheet(store: store, request: request)
            }
            .sheet(item: $store.openedStickerPack) { pack in
                StickerPackSheet(store: store, pack: pack, chatID: chatID,
                                 canSendStickers: canSendStickers)
            }
            .sheet(item: $store.botPayment) { payment in
                BotPaymentSheet(store: store, chatID: payment.chatID, messageID: payment.messageID)
            }
    }
}
