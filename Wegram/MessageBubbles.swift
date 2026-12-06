import SwiftUI
import UIKit
import AVFoundation
import AVKit
import MapKit

// Message rows in WeChat's layout, covering every content type Telegram renders
// (ChatMessageBubbleItemNode content nodes). Media taps open the Telegram gallery.

private struct MessageMediaUsesViewport: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var messageMediaUsesViewport: Bool {
        get { self[MessageMediaUsesViewport.self] }
        set { self[MessageMediaUsesViewport.self] = newValue }
    }
}

/// Measured from the supplied 393pt WeChat screenshot; the tail uses the original IPA artwork.
enum WeChatBubbleMetrics {
    static let avatarSize: CGFloat = 41
    static let avatarGap: CGFloat = 12
    static let tailWidth: CGFloat = 5
    static let textSize: CGFloat = 17
    static let textTracking: CGFloat = -0.15
    static let rowPadding: CGFloat = 8.5

    static func maximumWidth(columnWidth: CGFloat) -> CGFloat {
        max(1, min(columnWidth - avatarSize - avatarGap, (columnWidth + 24) * 260 / 393))
    }
}

struct WeChatBubbleBackground: View {
    let outgoing: Bool

    var body: some View {
        Image(outgoing ? "WeChatBubbleOutgoing" : "WeChatBubbleIncoming")
            .renderingMode(.original)
            .resizable(capInsets: EdgeInsets(top: 26, leading: outgoing ? 5 : 9,
                                            bottom: 13, trailing: outgoing ? 9 : 5), resizingMode: .stretch)
            .padding(.leading, outgoing ? 0 : -WeChatBubbleMetrics.tailWidth)
            .padding(.trailing, outgoing ? -WeChatBubbleMetrics.tailWidth : 0)
            .accessibilityHidden(true)
    }
}

struct MessageRow: View {
    @Environment(\.messageMediaUsesViewport) private var mediaUsesViewport
    @Bindable var store: TelegramStore
    let message: MessageItem
    let name: String
    let showName: Bool
    let showAvatar: Bool
    let avatarPath: String?
    /// 伪装模式 override for Telegram's official account.
    var avatarAssetName: String? = nil
    var animationPath: String? = nil
    let rank: ChatMemberRank?
    let replyTarget: MessageItem?
    let replyAuthor: String
    let onReplyTap: () -> Void
    let onReaction: (MessageReaction) -> Void
    let columnWidth: CGFloat
    var albumMessages: [MessageItem]? = nil
    var isExpandedAlbum = false
    var onExpandAlbum: () -> Void = {}
    var onOpenMedia: (MessageItem) -> Void = { _ in }
    var onTap: (MessageItem) -> Void = { _ in }
    var onFailedTap: ((MessageItem) -> Void)? = nil
    var contextActions: [MessageContextAction] = []
    var canReact = true
    var onContextOpen: () -> Void = {}
    var onAvatarTap: () -> Void = {}
    /// Tapping a member tag chip; nil renders the chip read-only.
    var onTagTap: (() -> Void)? = nil
    /// Tapping the "转发自 …" header; mirrors Telegram's forwardInfoNode action.
    var onForwardTap: () -> Void = {}
    var failedMessageActionLabel = "发送失败，轻点重新发送"
    /// Swipe-left-to-reply travel; nil disables the reply action for this row. The
    /// gesture itself is recognized by `ChatHistoryList`.
    var swipeToReplyThreshold: CGFloat? = nil
    var onSwipeReply: () -> Void = {}

    private var rowMaxWidth: CGFloat { columnWidth }
    private var bubbleMaxWidth: CGFloat { WeChatBubbleMetrics.maximumWidth(columnWidth: columnWidth) }
    private var alignment: HorizontalAlignment { message.outgoing ? .trailing : .leading }

    var body: some View {
        rowContent
            .onAppear { if !mediaUsesViewport { store.setMessageMediaVisible(message, visible: true) } }
            .onDisappear { if !mediaUsesViewport { store.setMessageMediaVisible(message, visible: false) } }
    }

    @ViewBuilder private var rowContent: some View {
        if message.kind == .service {
            let text = store.serviceText(for: message)
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(WeColors.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                    .onTapGesture { onTap(message) }
            }
        } else {
            HStack(alignment: .top, spacing: WeChatBubbleMetrics.avatarGap) {
                if message.outgoing {
                    Spacer(minLength: 0)
                    swipeableRow {
                        statusIndicator
                        contextBubble
                    }
                    avatar(name: message.senderChatID.map { store.chat(by: $0)?.title ?? "频道" } ?? "我")
                } else {
                    swipeableRow {
                        avatar(name: name)
                        contextBubble
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: rowMaxWidth, alignment: message.outgoing ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: message.outgoing ? .trailing : .leading)
        }
    }

    /// The bubble and its avatar; `ChatHistoryList` slides the whole row during a
    /// swipe, as Telegram moves the attached avatar node with the bubble.
    private func swipeableRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: WeChatBubbleMetrics.avatarGap) { content() }
            .swipeToReplyAccessibility(enabled: swipeToReplyThreshold != nil, onReply: onSwipeReply)
    }

    @ViewBuilder
    private func avatar(name: String) -> some View {
        if showAvatar {
            Button(action: onAvatarTap) {
                Avatar(name: name, group: false, size: WeChatBubbleMetrics.avatarSize,
                       photoPath: message.senderChatID.flatMap { store.chat(by: $0)?.avatarPath } ?? avatarPath,
                       assetName: avatarAssetName, animationPath: animationPath, cornerRadius: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看\(name)资料")
        } else {
            Color.clear.frame(width: WeChatBubbleMetrics.avatarSize, height: WeChatBubbleMetrics.avatarSize)
        }
    }

    /// WeChat shows a red "!" left of a failed bubble (tap to resend) and a spinner while sending.
    @ViewBuilder
    private var statusIndicator: some View {
        if message.sendFailed {
            if message.canRetry, let onFailedTap {
                Button { onFailedTap(message) } label: {
                    Image("WeChatMessageSendFail").resizable().frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .padding(.top, 9)
                .accessibilityLabel(failedMessageActionLabel)
            } else {
                Image("WeChatMessageSendFail").resizable().frame(width: 22, height: 22)
                    .padding(.top, 9)
                    .accessibilityLabel("发送失败")
            }
        } else if message.isSending {
            ProgressView().controlSize(.small).padding(.top, 11)
                .accessibilityLabel("正在发送")
        }
    }

    private var contextBubble: some View {
        MessageContextSource(store: store, message: message, actions: contextActions,
                             canReact: canReact, onOpen: onContextOpen) { bubble }
    }

    private var bubble: some View {
        VStack(alignment: alignment, spacing: 4) {
            if showName && !message.outgoing {
                HStack(spacing: 4) {
                    Text(name)
                        .font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                        .lineLimit(1)
                    if let rank, !rank.title.isEmpty {
                        memberTag(rank)
                    }
                    if let senderID = message.senderID, let status = store.userEmojiStatuses[senderID] {
                        EmojiStatusBadge(store: store, customEmojiID: status.customEmojiID, size: 12)
                    }
                }
            }
            MessageContentView(store: store, message: message, maxWidth: bubbleMaxWidth,
                               captionAbove: showName && !message.outgoing,
                               albumMessages: albumMessages, isExpandedAlbum: isExpandedAlbum,
                               onExpandAlbum: onExpandAlbum, onOpenMedia: onOpenMedia,
                               onTap: { onTap(message) },
                               onForwardTap: onForwardTap)
            if message.hasEphemeralContent {
                EphemeralContentNote()
                    .frame(maxWidth: bubbleMaxWidth, alignment: message.outgoing ? .trailing : .leading)
            }
            if message.selfDestruct != nil || message.selfDestructIn > 0 {
                SelfDestructBadge(message: message)
                    .frame(maxWidth: bubbleMaxWidth, alignment: message.outgoing ? .trailing : .leading)
            }
            if let restriction = message.restriction {
                RestrictionNotice(info: restriction)
                    .frame(maxWidth: bubbleMaxWidth, alignment: message.outgoing ? .trailing : .leading)
            }
            if let factCheck = message.factCheck, !factCheck.text.isEmpty {
                FactCheckNote(factCheck: factCheck)
                    .frame(maxWidth: bubbleMaxWidth, alignment: message.outgoing ? .trailing : .leading)
            }
            if let suggestedPost = message.suggestedPost {
                SuggestedPostCard(store: store, message: message, info: suggestedPost)
                    .frame(maxWidth: bubbleMaxWidth, alignment: message.outgoing ? .trailing : .leading)
            }
            if let reply = replyTarget {
                replyQuote(author: replyAuthor, text: message.replyQuote ?? quote(for: reply), thumbnail: reply)
            } else if let snippet = message.replyQuote ?? message.replySnippet, !snippet.isEmpty {
                replyQuote(author: replyAuthor, text: snippet, thumbnail: nil)
            }
            if !message.reactions.isEmpty { reactions }
            if let markup = message.replyMarkup, !markup.inlineRows.isEmpty {
                InlineKeyboardView(rows: markup.inlineRows) { store.tapInlineButton($0, in: message) }
                    .frame(maxWidth: bubbleMaxWidth)
            }
        }
        .frame(maxWidth: bubbleMaxWidth, alignment: message.outgoing ? .trailing : .leading)
    }

    /// The member tag (chatMember.tag / administrator custom title) shown after the
    /// nickname. Administrators get the colored palette; tapping opens the tag editor
    /// when the current user may change the tag.
    @ViewBuilder
    private func memberTag(_ rank: ChatMemberRank) -> some View {
        let label = WeUITagLabel(text: rank.title, tone: rank.isAdmin ? .orange : .black)
        if let onTagTap {
            Button(action: onTagTap) { label }
                .buttonStyle(.plain)
                .accessibilityLabel("头衔 \(rank.title)，轻点修改")
        } else {
            label.accessibilityLabel("头衔 \(rank.title)")
        }
    }

    /// WeChat's quoted reply sits below the bubble in a grey box.
    private func replyQuote(author: String, text: String, thumbnail: MessageItem?) -> some View {
        Button(action: onReplyTap) {
            HStack(spacing: 6) {
                Text("\(author)：\(text)")
                    .font(.system(size: 14))
                    .foregroundStyle(WeUIStyle.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let thumbnail, thumbnail.opensInGallery {
                    MediaThumbnail(store: store, message: thumbnail, contentMode: .fill)
                        .frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(WeUIStyle.subtleFill(0.05), in: RoundedRectangle(cornerRadius: 4))
            .frame(maxWidth: bubbleMaxWidth, alignment: message.outgoing ? .trailing : .leading)
        }
        .buttonStyle(.plain)
        .disabled(message.replyToMessageID == nil)
        .accessibilityLabel("引用 \(author)：\(text)")
    }

    private func quote(for target: MessageItem) -> String {
        switch target.kind {
        case .text: return target.text
        case .service: return store.serviceText(for: target)
        default: return target.previewText
        }
    }

    private var displaysReactionAvatars: Bool {
        let chat = store.chat(by: message.chatID)
        return message.showsReactionAvatars && chat?.isChannel != true && chat?.isSavedMessages != true
    }

    private var reactions: some View {
        MessageReactionLayout(alignment: message.outgoing ? .trailing : .leading) {
            ForEach(message.reactions) { reaction in
                Button { onReaction(reaction.reaction) } label: {
                    HStack(spacing: 3) {
                        MessageReactionImage(store: store, reaction: reaction.reaction, size: 18)
                        if displaysReactionAvatars {
                            HStack(spacing: -6) {
                                ForEach(reaction.recentSenders) { sender in
                                    MessageParticipantAvatar(store: store, sender: sender, size: 20, border: true)
                                }
                            }
                        } else {
                            Text("\(reaction.count)").lineLimit(1)
                        }
                    }
                    .overlay { ReactionDestinationAnchor(reaction: reaction.reaction).frame(maxWidth: .infinity, maxHeight: .infinity) }
                    .font(.system(size: 12))
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(reaction.chosen ? WeColors.green.opacity(0.18) : WeUIStyle.surface, in: Capsule())
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(reaction.reaction.fallback)，\(reaction.count)个回应")
                .accessibilityValue(displaysReactionAvatars
                    ? "头像：" + reaction.recentSenders.map { store.reactionSenderName($0) }.joined(separator: "、") : "数量：\(reaction.count)")
                .accessibilityAddTraits(reaction.chosen ? [.isButton, .isSelected] : [.isButton])
                .accessibilityIdentifier("message.reaction.\(message.id).\(reaction.id)")
            }
        }
        .frame(maxWidth: bubbleMaxWidth, alignment: message.outgoing ? .trailing : .leading)
        .task(id: message.reactions) {
            if displaysReactionAvatars { store.loadReactionSenders(message.reactions.flatMap(\.recentSenders)) }
        }
    }
}

/// Measure each reaction at its natural width, then wrap whole buttons. A HStack
/// compresses the count before it can wrap and can exceed the message column.
struct MessageReactionLayout: Layout {
    var alignment: HorizontalAlignment = .leading
    var spacing: CGFloat = 4

    private func arrangement(width: CGFloat, subviews: Subviews) -> (size: CGSize, rows: [[CGRect]]) {
        var rows: [[CGRect]] = []
        var row: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0, usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !row.isEmpty, x + size.width > width {
                rows.append(row)
                row = []
                y += height + spacing
                x = 0; height = 0
            }
            row.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + spacing
            height = max(height, size.height)
        }
        if !row.isEmpty { rows.append(row) }
        return (CGSize(width: usedWidth, height: row.isEmpty ? 0 : y + height), rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(width: proposal.width ?? .greatestFiniteMagnitude, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = arrangement(width: bounds.width, subviews: subviews)
        var index = 0
        for row in layout.rows {
            let shift = alignment == .trailing ? bounds.width - (row.last?.maxX ?? 0) : 0
            for rect in row {
                subviews[index].place(at: CGPoint(x: bounds.minX + rect.minX + shift, y: bounds.minY + rect.minY),
                                      anchor: .topLeading, proposal: ProposedViewSize(rect.size))
                index += 1
            }
        }
    }
}

struct MessageContentView: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let maxWidth: CGFloat
    let captionAbove: Bool
    var albumMessages: [MessageItem]? = nil
    var isExpandedAlbum = false
    var onExpandAlbum: () -> Void = {}
    var onOpenMedia: (MessageItem) -> Void = { _ in }
    var onTap: () -> Void = {}
    var onForwardTap: () -> Void = {}

    private var bubbleColor: Color { message.outgoing ? WeColors.outgoing : WeColors.incomingBubble }
    private var bubble: BubbleShape { BubbleShape(outgoing: message.outgoing, captionAbove: captionAbove) }
    @State private var originTooltipText: String?
    @State private var originTooltipTask: Task<Void, Never>? = nil
    @State private var hashtag: MessageHashtag?

    var body: some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                if let tag = MessageHashtag(url: url) { hashtag = tag }
                else { store.openLink(url) }
                return .handled
            })
            .sheet(item: $hashtag) { tag in
                NavigationStack {
                    ChatHistorySearchView(store: store, chatID: message.chatID, chat: store.chat(by: message.chatID),
                                          onSelectMessage: { id in
                                              hashtag = nil
                                              store.requestedMessageJump[message.chatID] = id
                                              store.requestedChatID = message.chatID
                                          }, onOpenGallery: { item, _ in onOpenMedia(item) }, query: tag.query)
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch message.kind {
        case .text:
            textBubble
        case .photo, .video, .animation:
            mediaBubble
        case .videoNote:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                VideoNoteBubble(store: store, message: message)
            }
        case .voice:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                VoiceBubble(player: VoicePlayer.shared, message: message, maxWidth: maxWidth, captionAbove: captionAbove,
                            isLoading: message.filePath == nil)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
            }
        case .audio:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                AudioBubble(store: store, player: VoicePlayer.shared, message: message, width: maxWidth)
                    .background(bubble.fill(WeColors.incomingBubble))
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
            }
        case .document:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                DocumentBubble(store: store, message: message, width: maxWidth)
                    .background(bubble.fill(WeColors.incomingBubble))
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
            }
        case .sticker:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                StickerMedia(path: message.filePath, thumbnailPath: message.thumbnailPath,
                             format: message.stickerFormat, fallback: message.text)
                    .frame(width: 154, height: 154)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
            }
        case .dice:
            Text(message.text).font(.system(size: 64))
        case .location:
            LocationBubble(message: message, width: min(maxWidth, 240))
                .background(bubble.fill(WeColors.incomingBubble))
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)
        case .contact:
            ContactCardBubble(store: store, message: message, width: min(maxWidth, 240))
                .background(bubble.fill(WeColors.incomingBubble))
                .contentShape(Rectangle())
                .onTapGesture(perform: onTap)
        case .call:
            CallBubble(message: message)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(bubble.fill(bubbleColor))
        case .poll:
            PollBubble(store: store, message: message, width: min(maxWidth, 260))
                .background(bubble.fill(WeColors.incomingBubble))
        case .game:
            GameBubble(store: store, message: message, width: min(maxWidth, 260))
                .background(bubble.fill(WeColors.incomingBubble))
        case .gramTransfer:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                if let transfer = message.gramTransfer {
                    GramTransferBubble(transfer: transfer, outgoing: message.outgoing,
                                       width: min(maxWidth, 244), onTap: onTap)
                }
            }
        case .gift:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                GiftBubble(store: store, message: message, width: min(maxWidth, 280))
            }
            .background(bubble.fill(WeColors.incomingBubble))
        case .giveaway:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                GiveawayBubble(store: store, message: message, width: min(maxWidth, 280))
            }
            .background(bubble.fill(WeColors.incomingBubble))
        case .checklist:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                ChecklistBubble(store: store, message: message, width: min(maxWidth, 290))
            }
            .background(bubble.fill(WeColors.incomingBubble))
        case .invoice:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                InvoiceBubble(store: store, message: message, width: min(maxWidth, 280))
            }
        case .paidMedia:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                PaidMediaBubble(store: store, message: message, width: min(maxWidth, 280))
            }
            .background(bubble.fill(WeColors.incomingBubble))
        case .groupCall:
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                GroupCallBubble(store: store, message: message, width: min(maxWidth, 280))
            }
            .background(bubble.fill(WeColors.incomingBubble))
        case .service, .other:
            Text(message.text.isEmpty ? message.previewText : message.text).font(.system(size: 16)).foregroundStyle(WeColors.bubbleText)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(bubble.fill(bubbleColor))
        }
    }

    @ViewBuilder
    private var forwardHeader: some View {
        if let origin = message.forwardOrigin {
            Button {
                // Telegram displays a bubble over forwardInfoNode for both hidden users
                // and inaccessible private-channel sources.
                let tooltip: String?
                if origin.isHidden {
                    tooltip = "该账号已被用户隐藏"
                } else if store.forwardSourcePrivacy(origin) == true {
                    tooltip = "该频道为私密频道"
                } else {
                    tooltip = nil
                }
                if let tooltip {
                    withAnimation(.easeOut(duration: 0.16)) { originTooltipText = tooltip }
                    originTooltipTask?.cancel()
                    originTooltipTask = Task {
                        try? await Task.sleep(nanoseconds: 2_200_000_000)
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeIn(duration: 0.18)) { originTooltipText = nil }
                    }
                } else {
                    if origin.originMessageID != nil { store.loadSupergroupInfo(in: origin.originPeerID ?? 0) }
                    onForwardTap()
                }
            } label: {
                (Text("转发自 ").foregroundColor(WeColors.secondary)
                 + Text(store.originName(origin)).foregroundColor(WeColors.green))
                    .font(.system(size: 12))
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .overlay(alignment: .top) {
                if let originTooltipText {
                    Text(originTooltipText)
                        .font(.system(size: 11))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 6))
                        .fixedSize(horizontal: true, vertical: false)
                        .offset(y: -30)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
                        .zIndex(10)
                }
            }
            .accessibilityLabel("转发自 \(store.originName(origin))")
            .accessibilityHint(origin.isHidden ? "来源已隐藏" : "查看来源")
            .onDisappear {
                originTooltipTask?.cancel()
                originTooltipText = nil
            }
        }
    }

    private var textBubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            forwardHeader
            RichMessageText(text: message.text, entities: message.entities,
                            fontSize: WeChatBubbleMetrics.textSize, tracking: WeChatBubbleMetrics.textTracking)
                .id(message.id)
                .font(.system(size: WeChatBubbleMetrics.textSize))
                .foregroundStyle(WeColors.bubbleText)
                .modifier(MessageTextSelection())
            if let link = message.linkPreview, !(link.title.isEmpty && link.description.isEmpty && link.siteName.isEmpty) {
                LinkPreviewCard(store: store, link: link)
            }
            if message.effectID > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "sparkles")
                    Text(store.messageEffects[message.effectID]?.emoji.isEmpty == false
                         ? store.messageEffects[message.effectID]!.emoji : "特效")
                }
                .font(.system(size: 11))
                .foregroundStyle(WeColors.secondary)
                .accessibilityLabel("消息特效")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(minHeight: WeChatBubbleMetrics.avatarSize)
        .background(WeChatBubbleBackground(outgoing: message.outgoing))
    }

    @ViewBuilder
    private var mediaBubble: some View {
        if message.kind == .photo, let albumMessages, albumMessages.count > 1, albumMessages.first?.id == message.id {
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                AlbumStackView(store: store, messages: albumMessages, onExpand: onExpandAlbum, onOpenMedia: onOpenMedia)
                caption
            }
        } else {
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                forwardHeader
                VisualMediaView(store: store, message: message, maxSide: 180) { onOpenMedia(message) }
                if isExpandedAlbum, let albumMessages, albumMessages.count > 1, albumMessages.first?.id == message.id {
                    Button("收起图片", action: onExpandAlbum)
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(WeColors.green)
                }
                caption
            }
        }
    }

    /// Telegram media captions; WeChat has none, so the caption reads as a text bubble under the media.
    @ViewBuilder
    private var caption: some View {
        if !message.text.isEmpty {
            RichMessageText(text: message.text, entities: message.entities)
                .id(message.id)
                .font(.system(size: 16))
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(BubbleShape(outgoing: message.outgoing, captionAbove: true).fill(bubbleColor))
        }
    }
}

/// Bubble-fitted photo/video/GIF following Telegram's sizing (fit into a box, keep a minimum side).
struct VisualMediaView: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let maxSide: CGFloat
    let onOpen: () -> Void
    @State private var revealedMessage: String?
    private var spoilerKey: String { "\(store.accountID):\(store.myUserID):\(message.chatID):\(message.id):\(message.fileID ?? 0)" }
    private var concealed: Bool { message.hasSpoiler && revealedMessage != spoilerKey }

    private var displaySize: CGSize {
        let width = CGFloat(max(1, message.width)), height = CGFloat(max(1, message.height))
        guard message.width > 0, message.height > 0 else { return CGSize(width: maxSide, height: maxSide) }
        let scale = min(maxSide / width, maxSide / height)
        let minSide: CGFloat = 70
        return CGSize(width: max(minSide, min(maxSide, width * scale)), height: max(minSide, min(maxSide, height * scale)))
    }

    private var progress: FileProgress? { message.fileID.flatMap { store.fileProgress[$0] } }
    private var hasFile: Bool { store.localPath(for: message.fileID, fallback: message.filePath) != nil }

    var body: some View {
        ZStack {
            if message.kind == .animation, !concealed, let path = store.localPath(for: message.fileID, fallback: message.filePath) {
                LoopingVideoView(path: path, mimeType: message.mimeType)
            } else {
                MediaThumbnail(store: store, message: message, contentMode: .fill, concealsSpoiler: false)
            }
            if !concealed { overlay }
        }
        .frame(width: displaySize.width, height: displaySize.height)
        .mediaSpoiler(concealed, showsHint: true)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(WeUIStyle.subtleFill(0.05), lineWidth: 0.5))
        .background(GalleryFrameReporter(messageID: message.id))
        .contentShape(Rectangle())
        .onTapGesture {
            if concealed { revealedMessage = spoilerKey }
            else { onOpen() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityValue(concealed ? "防剧透媒体，点击揭开遮罩" : "点击查看媒体")
        .accessibilityIdentifier(concealed ? "mediaSpoilerReveal.\(message.id)" : "mediaOpen.\(message.id)")
        .accessibilityLabel(message.kind == .photo ? "图片" : message.kind == .video ? "视频 \(message.duration) 秒" : "动画")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var overlay: some View {
        if message.kind == .video {
            if let progress, progress.isActive, !hasFile {
                ProgressRing(progress: progress.fraction).frame(width: 44, height: 44)
            } else {
                Image("WeChatVideoPlay").resizable().frame(width: 40, height: 40)
            }
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Text(GalleryScrubberView.format(Double(message.duration)))
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.white).shadow(color: .black.opacity(0.4), radius: 2)
                        .padding(6)
                }
            }
        } else if message.kind == .animation, !hasFile {
            Text("GIF").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.black.opacity(0.45), in: Capsule())
        }
    }
}

/// Registers a visible media bubble's window frame for the gallery zoom transition.
struct GalleryFrameReporter: View {
    let messageID: Int64
    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { GalleryTransitionRegistry.frames[messageID] = proxy.frame(in: .global) }
                .onChange(of: proxy.frame(in: .global)) { _, frame in GalleryTransitionRegistry.frames[messageID] = frame }
                .onDisappear { GalleryTransitionRegistry.frames.removeValue(forKey: messageID) }
        }
    }
}

/// Presentation only: the original pixels and TDLib upload remain untouched.
// ponytail: static noise keeps dense grids inexpensive; use a shared GPU effect if animated dust is needed.
struct MediaSpoilerCover: View {
    var showsHint = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.30), Color(white: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, size in
                let count = min(1600, max(20, Int(size.width * size.height / 90)))
                var seed: UInt32 = 0x7349_27AB
                func next() -> CGFloat {
                    seed = seed &* 1_664_525 &+ 1_013_904_223
                    return CGFloat(seed) / CGFloat(UInt32.max)
                }
                for i in 0..<count {
                    let x = next() * size.width
                    let y = next() * size.height
                    let radius: CGFloat = i.isMultiple(of: 5) ? 1.5 : 0.8
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)),
                                 with: .color(.white.opacity(i.isMultiple(of: 3) ? 0.35 : 0.15)))
                }
            }
            if showsHint {
                Label("防剧透遮罩", systemImage: "eye.slash.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .padding(12).background(.black.opacity(0.4), in: Capsule())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("防剧透遮罩")
        .accessibilityIdentifier(showsHint ? "mediaSpoilerCover" : "mediaSpoilerThumbnail")
    }
}

extension View {
    func mediaSpoiler(_ concealed: Bool, showsHint: Bool = false) -> some View {
        accessibilityHidden(concealed)
            .overlay { if concealed { MediaSpoilerCover(showsHint: showsHint) } }
    }
}

/// Best available still for a message: preview → full photo → minithumbnail.
struct MediaThumbnail: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    var contentMode: ContentMode = .fill
    var concealsSpoiler = true
    @State private var image: UIImage?

    private var path: String? {
        store.localPath(for: message.thumbnailFileID, fallback: message.thumbnailPath)
            ?? (message.kind == .photo ? store.localPath(for: message.fileID, fallback: message.filePath) : nil)
    }

    var body: some View {
        let path = path
        Group {
            if let image = image ?? ThumbnailCache.cached(path: path, maxPixel: 600) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else if let mini = ThumbnailCache.miniThumbnail(message.miniThumbnail) {
                Image(uiImage: mini).resizable().aspectRatio(contentMode: contentMode).blur(radius: 6)
            } else {
                Color.black.opacity(0.07)
            }
        }
        .mediaSpoiler(concealsSpoiler && message.hasSpoiler)
        .task(id: path) {
            guard let path else { image = nil; return }
            let loaded = await ThumbnailCache.image(path: path, maxPixel: 600)
            // The download replaces the blurred minithumbnail; fade it in like Telegram.
            withAnimation(image == nil ? .easeOut(duration: 0.18) : nil) { image = loaded }
            if let loaded { GalleryTransitionRegistry.images[message.id] = loaded }
        }
    }
}

/// Decoded, downsampled images shared by bubbles, avatars and list rows. Decoding runs
/// off the main thread; `cached` lets a reused cell draw a known image in its first
/// frame instead of flashing the placeholder while `.task` runs.
enum ThumbnailCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()
    private static let blurred = NSCache<NSData, UIImage>()

    private static func key(_ path: String, _ maxPixel: CGFloat) -> NSString { "\(path)#\(Int(maxPixel))" as NSString }

    static func cached(path: String?, maxPixel: CGFloat) -> UIImage? {
        path.flatMap { cache.object(forKey: key($0, maxPixel)) }
    }

    static func image(path: String, maxPixel: CGFloat) async -> UIImage? {
        let key = key(path, maxPixel)
        if let cached = cache.object(forKey: key) { return cached }
        let image = await Task.detached(priority: .userInitiated) {
            GalleryImageLoader.load(path: path, maxPixel: maxPixel)?.preparingForDisplay()
        }.value
        if let image {
            let pixels = image.size.width * image.size.height * image.scale * image.scale
            cache.setObject(image, forKey: key, cost: Int(pixels * 4))
        }
        return image
    }

    /// TDLib minithumbnails are tiny JPEGs; decode each one once instead of per render.
    static func miniThumbnail(_ data: Data?) -> UIImage? {
        guard let data else { return nil }
        if let cached = blurred.object(forKey: data as NSData) { return cached }
        guard let image = UIImage(data: data) else { return nil }
        blurred.setObject(image, forKey: data as NSData)
        return image
    }
}

/// A local image decoded off the main thread through `ThumbnailCache`; the placeholder
/// shows only until the first decode, and a known image draws in the first frame.
struct CachedLocalImage<Placeholder: View>: View {
    let path: String?
    var maxPixel: CGFloat = 300
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var loaded: (path: String, image: UIImage)?

    var body: some View {
        let current = loaded.flatMap { $0.path == path ? $0.image : nil } ?? ThumbnailCache.cached(path: path, maxPixel: maxPixel)
        Group {
            if let current { Image(uiImage: current).resizable().scaledToFill() }
            else { placeholder() }
        }
        .task(id: path) {
            guard let path, current == nil else { return }
            if let image = await ThumbnailCache.image(path: path, maxPixel: maxPixel) {
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.15)) { loaded = (path, image) }
            }
        }
    }
}

struct ProgressRing: View {
    let progress: Double
    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.5))
            Circle().trim(from: 0, to: max(0.03, progress))
                .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(4)
                .animation(.linear(duration: 0.2), value: progress)
        }
        .accessibilityLabel("正在下载 \(Int(progress * 100))%")
    }
}

/// Silent looping GIF/MP4 playback (Telegram autoplays gifs in the chat).
@MainActor protocol InlinePlaybackTarget: AnyObject {
    func updatePlayback()
}

/// One low-frequency visibility observer for all inline media, including cached pages.
@MainActor final class InlinePlaybackObserver: NSObject {
    static let shared = InlinePlaybackObserver()
    private let views = NSHashTable<UIView>.weakObjects()
    private var link: CADisplayLink?
    func add(_ view: UIView) {
        views.add(view)
        if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 10, preferred: 10)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }
    func remove(_ view: UIView) { views.remove(view); stopIfEmpty() }
    private func stopIfEmpty() {
        if views.allObjects.isEmpty { link?.invalidate(); link = nil }
    }
    @objc private func tick() {
        for view in views.allObjects { (view as? InlinePlaybackTarget)?.updatePlayback() }
        stopIfEmpty()
    }
    static func isVisible(_ view: UIView) -> Bool {
        guard let window = view.window, !window.isHidden,
              window.windowScene.map({ $0.activationState == .foregroundActive }) ?? true else { return false }
        var visible = view.convert(view.bounds, to: window).intersection(window.bounds)
        var current: UIView? = view
        while let node = current {
            if node.isHidden || node.alpha < 0.01 { return false }
            if node.clipsToBounds { visible = visible.intersection(node.convert(node.bounds, to: window)) }
            if visible.isNull || visible.isEmpty { return false }
            current = node.superview
        }
        return true
    }
}

struct LoopingVideoView: UIViewRepresentable {
    let path: String
    var mimeType = ""
    var muted = true
    var loopLimit: Int? = nil
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> LoopingPlayerView { LoopingPlayerView() }
    func updateUIView(_ view: LoopingPlayerView, context: Context) {
        view.configure(path: path, mimeType: mimeType, muted: muted,
                       playing: scenePhase == .active && !reduceMotion, loopLimit: loopLimit)
    }
    static func dismantleUIView(_ view: LoopingPlayerView, coordinator: ()) { view.stop() }
}

/// Muting AVPlayer only silences its output; it can still activate the shared
/// audio session. Autoplay uses video-only assets without changing that session.
@MainActor
enum SilentVideoPlayback {
    static func item(url: URL) async throws -> AVPlayerItem {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let composition = AVMutableComposition()
        for source in tracks {
            guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let range = try await source.load(.timeRange)
            track.preferredTransform = try await source.load(.preferredTransform)
            try track.insertTimeRange(range, of: source, at: range.start)
        }
        return AVPlayerItem(asset: composition)
    }

    static func player() async -> AVQueuePlayer {
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        if #available(iOS 27.0, *) {
            // Wait for disconnection before attaching an item or starting playback.
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                player.setDisconnectedFromSystemAudio(true) { continuation.resume() }
            }
        }
        return player
    }
}

final class LoopingPlayerView: UIView, InlinePlaybackTarget {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var path: String?
    private var mimeType = ""
    private(set) var isMuted = true
    private var loadTask: Task<Void, Never>?
    private var playRequested = true
    private var loopLimit: Int?
    private var completedLoops = 0
    private var playbackFailed = false
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    func configure(path: String, mimeType: String, muted: Bool, playing: Bool = true, loopLimit: Int? = nil) {
        playerLayer.videoGravity = .resizeAspectFill
        if self.path != path || self.mimeType != mimeType || isMuted != muted {
            stop()
            self.path = path; self.mimeType = mimeType; isMuted = muted
        }
        playRequested = playing; self.loopLimit = loopLimit
        syncVisibilityObserver()
        updatePlayback()
    }

    private func syncVisibilityObserver() {
        if window != nil, path != nil, playRequested, !playbackFailed,
           loopLimit.map({ completedLoops < $0 }) ?? true { InlinePlaybackObserver.shared.add(self) }
        else { InlinePlaybackObserver.shared.remove(self) }
    }

    func updatePlayback() {
        guard playRequested, InlinePlaybackObserver.isVisible(self) else {
            releasePlayer()
            return
        }
        if let limit = loopLimit, completedLoops + (looper?.loopCount ?? 0) >= limit {
            releasePlayer()
            syncVisibilityObserver()
            return
        }
        if let player { player.play(); return }
        guard !playbackFailed, let path, loadTask == nil else { return }
        let url = GalleryImageLoader.playableURL(path: path, mimeType: mimeType)
        let muted = isMuted
        loadTask = Task { [weak self] in
            defer { if !Task.isCancelled { self?.loadTask = nil } }
            do {
                let item = muted ? try await SilentVideoPlayback.item(url: url) : AVPlayerItem(url: url)
                let player = muted ? await SilentVideoPlayback.player() : AVQueuePlayer()
                guard !Task.isCancelled, let self, self.playRequested, InlinePlaybackObserver.isVisible(self) else { return }
                player.isMuted = muted
                player.preventsDisplaySleepDuringVideoPlayback = false
                self.looper = AVPlayerLooper(player: player, templateItem: item)
                self.player = player; self.playerLayer.player = player; self.loadTask = nil
                player.play()
            } catch {
                if !Task.isCancelled {
                    self?.loadTask = nil
                    self?.playbackFailed = true
                    self?.syncVisibilityObserver()
                }
            }
        }
    }

    func restart() {
        releasePlayer()
        completedLoops = 0
        playbackFailed = false
        syncVisibilityObserver()
        updatePlayback()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncVisibilityObserver()
        updatePlayback()
    }

    private func releasePlayer() {
        loadTask?.cancel(); loadTask = nil
        completedLoops += looper?.loopCount ?? 0
        player?.pause(); looper = nil; player = nil; playerLayer.player = nil
    }

    func stop() {
        releasePlayer()
        path = nil; completedLoops = 0; playbackFailed = false
        InlinePlaybackObserver.shared.remove(self)
    }
}

/// Telegram round video message: muted loop in the list; tap plays once with sound.
struct VideoNoteBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    @State private var withSound = false

    private var path: String? { store.localPath(for: message.fileID, fallback: message.filePath) }

    var body: some View {
        ZStack {
            if let path {
                VideoNotePlayer(path: path, withSound: $withSound)
            } else {
                MediaThumbnail(store: store, message: message, contentMode: .fill)
                if let progress = message.fileID.flatMap({ store.fileProgress[$0] }), progress.isActive {
                    ProgressRing(progress: progress.fraction).frame(width: 44, height: 44)
                } else {
                    Image("WeChatVideoPlay").resizable().frame(width: 40, height: 40)
                }
            }
            if !withSound && path != nil {
                VStack { Spacer(); HStack {
                    Image(systemName: "speaker.slash.fill").font(.system(size: 11)).foregroundStyle(.white)
                        .padding(5).background(Color.black.opacity(0.4), in: Circle())
                    Spacer()
                } }.padding(14)
            }
        }
        .frame(width: 200, height: 200)
        .clipShape(Circle())
        .overlay(alignment: .topTrailing) {
            if !message.outgoing && !message.isListened {
                Circle().fill(WeUIStyle.warning).frame(width: 8, height: 8).offset(x: 4)
            }
        }
        .contentShape(Circle())
        .onTapGesture {
            if path == nil, message.fileID != nil { store.downloadMessageFile(message); return }
            withSound.toggle()
            if withSound { store.openMessageContent(message) }
        }
        .accessibilityElement()
        .accessibilityLabel("视频消息 \(message.duration) 秒")
        .accessibilityHint(withSound ? "轻点静音" : "轻点播放声音")
    }
}

private struct VideoNotePlayer: UIViewRepresentable {
    let path: String
    @Binding var withSound: Bool

    func makeUIView(context: Context) -> LoopingPlayerView { LoopingPlayerView() }
    func updateUIView(_ view: LoopingPlayerView, context: Context) {
        let wasMuted = view.isMuted
        view.configure(path: path, mimeType: "video/mp4", muted: !withSound)
        if wasMuted && withSound {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            VoicePlayer.shared.stop()
            view.restart()
        }
    }
    static func dismantleUIView(_ view: LoopingPlayerView, coordinator: ()) { view.stop() }
}

struct AudioBubble: View {
    @Bindable var store: TelegramStore
    @ObservedObject var player: VoicePlayer
    let message: MessageItem
    let width: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(WeColors.green.opacity(0.12))
                if message.thumbnailFileID != nil || message.miniThumbnail != nil {
                    MediaThumbnail(store: store, message: message, contentMode: .fill)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Image(systemName: player.isPlaying(message) ? "pause.fill" : "play.fill")
                    .font(.system(size: 18)).foregroundStyle(message.thumbnailFileID == nil ? WeColors.green : .white)
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(message.audioTitle.isEmpty ? (message.fileName ?? "音频") : message.audioTitle)
                    .font(.system(size: 15, weight: .medium)).lineLimit(1)
                Text([message.audioPerformer, GalleryScrubberView.format(Double(message.duration))]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(WeColors.bubbleText)
        .padding(12)
        .frame(width: width)
        .accessibilityElement(children: .combine)
    }
}

/// WeChat file card: name and size on the left, the type glyph on the right.
struct DocumentBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat

    private var title: String { message.fileName ?? "文件" }
    private var ext: String {
        let suffix = URL(fileURLWithPath: title).pathExtension.uppercased()
        return suffix.isEmpty ? "FILE" : suffix
    }
    private var progress: FileProgress? { message.fileID.flatMap { store.fileProgress[$0] } }
    private var downloading: Bool { message.fileID.map { store.isFileDownloadActive($0) } ?? false }
    private var downloaded: Bool { store.localPath(for: message.fileID, fallback: message.filePath) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(2)
                    Text(sizeText).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
                Spacer(minLength: 0)
                if downloaded, message.thumbnailFileID != nil, ["JPG", "JPEG", "PNG", "HEIC", "MP4", "MOV"].contains(ext) {
                    MediaThumbnail(store: store, message: message).frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    FileDocumentGlyph(extensionName: ext, downloading: downloading, downloaded: downloaded)
                }
            }
            if let progress, downloading, !downloaded {
                ProgressView(value: progress.fraction).tint(WeColors.green)
            }
            if !message.text.isEmpty {
                RichMessageText(text: message.text, entities: message.entities, fontSize: 14).id(message.id)
            }
        }
        .padding(12)
        .frame(width: min(width, 250), alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityHint(downloaded ? "轻点打开" : (downloading ? "轻点暂停下载" : "轻点下载"))
    }

    private var sizeText: String {
        let total = ByteCountFormatter.string(fromByteCount: message.fileSize, countStyle: .file)
        if let progress, downloading, !downloaded {
            return ByteCountFormatter.string(fromByteCount: progress.downloaded, countStyle: .file) + " / " + total
        }
        return total
    }
}

/// WeChat location card: title/address over a map snapshot with a centred pin.
struct LocationBubble: View {
    let message: MessageItem
    let width: CGFloat
    @State private var snapshot: UIImage?

    var body: some View {
        let location = message.location ?? LocationItem(latitude: 0, longitude: 0)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if location.isLive {
                        Image(systemName: "location.fill")
                            .font(.system(size: 12)).foregroundStyle(WeColors.green)
                            .accessibilityHidden(true)
                    }
                    Text(location.title.isEmpty ? (location.isLive ? "实时位置" : "位置") : location.title)
                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                    Spacer(minLength: 0)
                }
                if location.isLive {
                    LiveLocationBubbleStatus(expiresAt: location.liveExpiresAt(from: message.date))
                } else {
                    Text(location.address.isEmpty ? String(format: "%.5f, %.5f", location.latitude, location.longitude) : location.address)
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            ZStack {
                if let snapshot { Image(uiImage: snapshot).resizable().scaledToFill() }
                else { Color.black.opacity(0.05) }
                Image(systemName: "mappin").font(.system(size: 26, weight: .semibold)).foregroundStyle(.red)
                    .offset(y: -10)
            }
            .frame(width: width, height: 110)
            .clipped()
        }
        .frame(width: width)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .task(id: "\(location.latitude),\(location.longitude)") {
            snapshot = await MapSnapshotCache.image(latitude: location.latitude, longitude: location.longitude,
                                                    size: CGSize(width: width, height: 110))
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(location.isLive ? "轻点查看实时位置" : "轻点在地图中打开")
    }
}

/// Countdown shown inside a live-location bubble, mirroring WeChat's 正在共享位置 state.
struct LiveLocationBubbleStatus: View {
    let expiresAt: Date?

    var body: some View {
        if let expiresAt {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = Int(expiresAt.timeIntervalSince(context.date))
                statusRow(active: remaining > 0,
                          text: remaining > 0 ? "实时共享中 · \(formatLiveLocationDuration(remaining))" : "共享已结束")
            }
        } else {
            statusRow(active: true, text: "持续实时共享中")
        }
    }

    private func statusRow(active: Bool, text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(active ? WeColors.green : WeColors.secondary)
                .frame(width: 6, height: 6)
            Text(text)
        }
        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
        .accessibilityLabel(text)
    }
}

@MainActor
enum MapSnapshotCache {
    private static var images: [String: UIImage] = [:]

    static func image(latitude: Double, longitude: Double, size: CGSize) async -> UIImage? {
        let key = "\(latitude),\(longitude),\(Int(size.width))"
        if let image = images[key] { return image }
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                                            latitudinalMeters: 600, longitudinalMeters: 600)
        options.size = size
        options.traitCollection = UITraitCollection(userInterfaceStyle: .light)
        let image = try? await MKMapSnapshotter(options: options).start().image
        if let image { images[key] = image }
        return image
    }

    static func open(_ location: LocationItem) {
        let placemark = MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude))
        let item = MKMapItem(placemark: placemark)
        item.name = location.title.isEmpty ? "位置" : location.title
        item.openInMaps()
    }
}

/// WeChat 名片: avatar and name, a separator and "个人名片".
struct ContactCardBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat

    var body: some View {
        let contact = message.contact ?? ContactCardItem(firstName: "", lastName: "", phone: "", userID: 0)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Avatar(name: contact.name.isEmpty ? contact.phone : contact.name, group: false, size: 44,
                       photoPath: store.userAvatarPaths[contact.userID])
                VStack(alignment: .leading, spacing: 3) {
                    Text(contact.name.isEmpty ? contact.phone : contact.name)
                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                    if !contact.phone.isEmpty {
                        Text(contact.phone).font(.system(size: 12)).foregroundStyle(WeColors.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            WeChatSeparator(inset: 12)
            Text(contact.userID > 0 ? "个人名片" : "联系人")
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
    }
}

/// A bot game card (messageGame) in WeChat's card-bubble style; the inline keyboard
/// below the bubble carries the "开始游戏" button that starts the game.
struct GameBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat
    @State private var image: UIImage?

    private var photoPath: String? { store.localPath(for: message.game?.photoFileID, fallback: nil) }

    var body: some View {
        let game = message.game ?? GameItem(title: message.text, description: "", photoFileID: nil)
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Rectangle().fill(WeColors.canvas)
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 34)).foregroundStyle(WeColors.green)
                }
            }
            .frame(width: width, height: 130)
            .clipped()
            .task(id: photoPath) {
                guard let photoPath else { image = nil; return }
                image = await ThumbnailCache.image(path: photoPath, maxPixel: 600)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(game.title.isEmpty ? "游戏" : game.title)
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                if !game.description.isEmpty {
                    Text(game.description).font(.system(size: 13)).foregroundStyle(WeColors.secondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
    }
}

/// A gift / upgraded collectible / gifted Stars card. The warm gold header matches
/// WeChat's red-packet card while the sticker is rendered with Telegram's StickerMedia.
struct GiftBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat
    @State private var showDetail = false

    private var gift: GiftItem { message.gift ?? GiftItem() }

    var body: some View {
        Button { showDetail = true } label: {
            VStack(spacing: 0) {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.99, green: 0.84, blue: 0.47),
                                            Color(red: 0.97, green: 0.61, blue: 0.24)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    HStack(spacing: 12) {
                        StickerMedia(path: gift.sticker?.path, thumbnailPath: gift.sticker?.thumbnailPath,
                                     format: gift.sticker?.format ?? .unknown, fallback: "🎁",
                                     displaySize: 64)
                            .frame(width: 68, height: 68)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(gift.title.isEmpty ? "礼物" : gift.title)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color(red: 0.33, green: 0.19, blue: 0.02))
                                .lineLimit(1)
                            Text(subtitle)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color(red: 0.42, green: 0.26, blue: 0.06))
                                .lineLimit(1)
                            if gift.uniqueNumber > 0 {
                                Text("#\(gift.uniqueNumber)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.42, green: 0.26, blue: 0.06).opacity(0.75))
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(red: 0.42, green: 0.26, blue: 0.06).opacity(0.6))
                    }
                    .padding(12)
                }
                if !gift.note.isEmpty {
                    Text(gift.note)
                        .font(.system(size: 14))
                        .foregroundStyle(WeUIStyle.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                }
                HStack(spacing: 4) {
                    Image(systemName: "gift.fill").font(.system(size: 11))
                    Text("查看礼物详情")
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                .padding(.horizontal, 12).padding(.top, gift.note.isEmpty ? 7 : 0).padding(.bottom, 8)
            }
            .frame(width: width)
            .background(WeUIStyle.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showDetail) { GiftDetailSheet(store: store, message: message) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(gift.title)，\(subtitle)，轻点查看详情")
    }

    private var subtitle: String {
        if !gift.subtitle.isEmpty { return gift.subtitle }
        if gift.starCount > 0 { return "价值 \(gift.starCount) Stars" }
        if gift.isUpgraded { return "限量收藏礼物" }
        return "Telegram 礼物"
    }
}

/// Telegram gift details, using the profile-sheet structure from Telegram's gift screen.
struct GiftDetailSheet: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    @Environment(\.dismiss) private var dismiss

    private var gift: GiftItem { message.gift ?? GiftItem() }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("礼物").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(WeColors.secondary)
                        .frame(width: 32, height: 32)
                        .background(WeUIStyle.subtleFill(0.05), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 16).frame(height: 54)
            .background(WeUIStyle.surface)
            WeChatSeparator(inset: 0)
            ScrollView {
                VStack(spacing: 16) {
                    ZStack {
                        LinearGradient(colors: [Color(red: 0.99, green: 0.84, blue: 0.47),
                                                Color(red: 0.97, green: 0.61, blue: 0.24)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        StickerMedia(path: gift.sticker?.path, thumbnailPath: gift.sticker?.thumbnailPath,
                                     format: gift.sticker?.format ?? .unknown, fallback: "🎁",
                                     displaySize: 148)
                            .frame(width: 156, height: 156)
                    }
                    .frame(maxWidth: .infinity).frame(height: 190)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    VStack(spacing: 6) {
                        Text(gift.title.isEmpty ? "礼物" : gift.title)
                            .font(.system(size: 22, weight: .semibold))
                        if !subtitle.isEmpty {
                            Text(subtitle).font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                        }
                    }
                    VStack(spacing: 0) {
                        if gift.senderUserID != nil || gift.senderChatID != nil {
                            GiftDetailRow(title: "赠送者", value: store.partyName(userID: gift.senderUserID,
                                                                              chatID: gift.senderChatID))
                            WeChatSeparator(inset: 16)
                        }
                        if gift.receiverUserID != nil || gift.receiverChatID != nil {
                            GiftDetailRow(title: "收礼者", value: store.partyName(userID: gift.receiverUserID,
                                                                              chatID: gift.receiverChatID))
                            WeChatSeparator(inset: 16)
                        }
                        if gift.starCount > 0 {
                            GiftDetailRow(title: "价值", value: "\(gift.starCount) Stars")
                            WeChatSeparator(inset: 16)
                        }
                        GiftDetailRow(title: "类型", value: gift.isUpgraded ? "升级收藏礼物"
                                                       : (gift.isGiftedStars ? "Telegram Stars" : "Telegram 礼物"))
                        if gift.uniqueNumber > 0 {
                            WeChatSeparator(inset: 16)
                            GiftDetailRow(title: "编号", value: "#\(gift.uniqueNumber)")
                        }
                    }
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    if !gift.note.isEmpty {
                        Text(gift.note)
                            .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if !gift.receivedGiftID.isEmpty {
                        // 收到的礼物在详情内直接提供升级/转赠/出售/收藏操作，
                        // 不再另开一个管理页入口。
                        GiftMessageManagementSection(store: store, receivedGiftID: gift.receivedGiftID)
                    }
                }
                .padding(16)
            }
            .background(WeColors.canvas)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var subtitle: String {
        if !gift.subtitle.isEmpty { return gift.subtitle }
        if gift.starCount > 0 { return "价值 \(gift.starCount) Stars" }
        if gift.isUpgraded { return "限量收藏礼物" }
        return "Telegram 礼物"
    }
}

private struct GiftDetailRow: View {
    let title: String
    let value: String
    var body: some View {
        HStack {
            Text(title).font(.system(size: 15)).foregroundStyle(WeColors.secondary)
            Spacer(minLength: 12)
            Text(value).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 16).frame(minHeight: 48)
    }
}

/// A giveaway card (messageGiveaway / winners / completed / prize).
struct GiveawayBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat

    private var item: GiveawayItem { message.giveaway ?? GiveawayItem() }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            details.padding(12)
        }
        .frame(width: width)
        .background(WeUIStyle.surface)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var header: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 1.0, green: 0.42, blue: 0.32),
                                    Color(red: 0.93, green: 0.19, blue: 0.18)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 12) {
                StickerMedia(path: item.sticker?.path, thumbnailPath: item.sticker?.thumbnailPath,
                             format: item.sticker?.format ?? .unknown, fallback: "🎁",
                             displaySize: 58)
                    .frame(width: 62, height: 62)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                }
                Spacer(minLength: 0)
            }
            .padding(12)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            prizeRow
            if item.style == .winners { winnersRow }
            if item.style != .prize { badgesRow }
            if item.unclaimedCount > 0 {
                Text("\(item.unclaimedCount) 份奖品尚未领取")
                    .font(.system(size: 11)).foregroundStyle(WeColors.secondary)
            }
            if item.wasRefunded {
                Text("本次抽奖已退款").font(.system(size: 11)).foregroundStyle(WeUIStyle.warning)
            }
        }
    }

    private var prizeRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("奖品").font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            Text(prizeText).font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 8)
            if let date = item.selectionDate {
                Text(date.weChatTime).font(.system(size: 11)).foregroundStyle(WeColors.secondary)
            }
        }
    }

    private var winnersRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("中奖者").font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            Text(winnerText).font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText).lineLimit(2)
        }
    }

    private var badgesRow: some View {
        HStack(spacing: 12) {
            Label("\(item.winnerCount) 位中奖", systemImage: "person.2")
            if item.additionalChatCount > 0 {
                Label("+\(item.additionalChatCount) 个频道", systemImage: "rectangle.stack")
            }
            if item.onlyNewMembers {
                Label("仅限新成员", systemImage: "person.badge.plus")
            }
        }
        .font(.system(size: 11)).foregroundStyle(WeColors.secondary)
    }

    private var accessibilityText: String {
        item.style == .prize ? "\(title)，\(prizeText)" : "\(title)，\(prizeText)，\(item.winnerCount) 位中奖"
    }

    private var title: String {
        switch item.style {
        case .created: return "抽奖已创建"
        case .active: return item.isStarGiveaway ? "Stars 抽奖" : "礼物抽奖"
        case .winners: return "抽奖结果"
        case .completed: return item.isStarGiveaway ? "Stars 抽奖已结束" : "抽奖已结束"
        case .prize: return "抽奖奖励"
        }
    }

    private var subtitle: String {
        switch item.style {
        case .created: return "等待成员参与"
        case .active: return "参与即有机会中奖"
        case .winners: return "中奖名单已公布"
        case .completed: return "感谢参与"
        case .prize: return item.unclaimedCount > 0 ? "奖品尚未领取" : "奖品已到账"
        }
    }

    private var prizeText: String {
        if item.starCount > 0 { return "\(item.starCount) Stars" }
        if item.premiumMonths > 0 { return "\(item.premiumMonths) 个月 Premium" }
        if !item.prizeDescription.isEmpty { return item.prizeDescription }
        if item.style == .completed && item.isStarGiveaway { return "Stars 奖品" }
        return "礼物"
    }

    private var winnerText: String {
        guard !item.winnerUserIDs.isEmpty else { return "暂未公布" }
        let names = item.winnerUserIDs.prefix(3).map { store.senderName(for: $0, fallback: "用户") }
        let suffix = item.winnerUserIDs.count > 3 ? " 等 \(item.winnerUserIDs.count) 人" : ""
        return names.joined(separator: "、") + suffix
    }
}

/// A checklist card. Ticking calls markChecklistTasksAsDone and shows a pending spinner.
struct ChecklistBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat

    private var checklist: ChecklistItem { message.checklist ?? ChecklistItem() }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(checklist.title.isEmpty ? "清单" : checklist.title)
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
                    Text("\(checklist.completedCount)/\(checklist.tasks.count) 已完成")
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "checklist")
                    .font(.system(size: 20)).foregroundStyle(WeColors.green)
            }
            .padding(12)
            if !checklist.tasks.isEmpty {
                WeChatSeparator(inset: 12)
            }
            ForEach(checklist.tasks) { task in
                Button { store.toggleChecklistTask(task.id, in: message) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 19))
                            .foregroundStyle(task.isCompleted ? WeColors.green : WeUIStyle.tertiaryText)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(task.text)
                                .font(.system(size: 15))
                                .foregroundStyle(task.isCompleted ? WeColors.secondary : WeUIStyle.primaryText)
                                .strikethrough(task.isCompleted, color: WeColors.secondary)
                                .multilineTextAlignment(.leading)
                            if task.isCompleted, let date = task.completionDate {
                                Text("\(completedBy(task)) · \(date.weChatTime)")
                                    .font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if store.pendingChecklistTasks.contains(pendingKey(task)) {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!checklist.canMarkTasks || store.pendingChecklistTasks.contains(pendingKey(task)))
                if task.id != checklist.tasks.last?.id { WeChatSeparator(inset: 43) }
            }
            if !checklist.tasks.isEmpty && !checklist.canMarkTasks {
                Text("勾选任务需要 Telegram Premium")
                    .font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                    .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 9)
            }
        }
        .frame(width: width)
        .background(WeUIStyle.surface)
        .accessibilityElement(children: .contain)
    }

    private func pendingKey(_ task: ChecklistTaskItem) -> String {
        "\(message.chatID):\(message.id):\(task.id)"
    }

    private func completedBy(_ task: ChecklistTaskItem) -> String {
        let name = store.partyName(userID: task.completedByUserID, chatID: task.completedByChatID, fallback: "成员")
        return "由 \(name) 完成"
    }
}

/// Paid media (messagePaidMedia): a locked preview with an explicit Stars confirmation,
/// then the unlocked photo/video payloads.
struct PaidMediaBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat

    private var media: PaidMediaContent { message.paidMedia ?? PaidMediaContent() }
    private var first: PaidMediaThumbnail? { media.thumbnails.first }

    private var previewHeight: CGFloat {
        guard let first, first.width > 0, first.height > 0 else { return width * 0.72 }
        let ratio = CGFloat(first.height) / CGFloat(first.width)
        return min(width * 1.3, max(width * 0.55, width * ratio))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if media.isLocked {
                ZStack {
                    PaidMediaImageView(path: first.flatMap(previewPath(for:)),
                                       miniThumbnail: first?.miniThumbnail,
                                       width: width, height: previewHeight, blur: 7)
                    Color.black.opacity(0.32)
                    Button { store.unlockPaidMedia(message) } label: {
                        HStack(spacing: 9) {
                            if store.isUnlockingPaidMedia(message) {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "lock.fill").font(.system(size: 14, weight: .semibold))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.isUnlockingPaidMedia(message) ? "正在获取价格…" : "解锁付费媒体")
                                    .font(.system(size: 14, weight: .semibold))
                                if !store.isUnlockingPaidMedia(message) {
                                    Text("\(media.starCount) Stars")
                                        .font(.system(size: 12, weight: .medium)).opacity(0.82)
                                }
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 15).padding(.vertical, 10)
                        .background(Color.black.opacity(0.62), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isUnlockingPaidMedia(message))
                    .accessibilityLabel("解锁付费媒体，\(media.starCount) Stars")
                    if first?.isVideo == true {
                        VStack {
                            Spacer()
                            HStack {
                                Label(durationText, systemImage: "play.fill")
                                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                                    .padding(.horizontal, 7).padding(.vertical, 4)
                                    .background(Color.black.opacity(0.45), in: Capsule())
                                Spacer()
                            }
                        }
                        .padding(8)
                        .allowsHitTesting(false)
                    }
                }
                .frame(width: width, height: previewHeight)
                .clipped()
            } else {
                ForEach(Array(media.thumbnails.enumerated()), id: \.offset) { _, item in
                    let height = mediaHeight(item)
                    if item.isVideo {
                        PaidMediaVideoView(store: store, message: message, item: item,
                                           width: width, height: height)
                    } else {
                        PaidMediaImageView(path: unlockedPath(for: item), miniThumbnail: item.miniThumbnail,
                                           width: width, height: height)
                    }
                }
            }
            if !media.caption.isEmpty {
                Text(media.caption)
                    .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        }
        .frame(width: width)
        .background(WeUIStyle.surface)
    }

    private func previewPath(for item: PaidMediaThumbnail) -> String? {
        store.localPath(for: item.fileID, fallback: item.path)
    }

    private func unlockedPath(for item: PaidMediaThumbnail) -> String? {
        store.localPath(for: item.mediaFileID, fallback: item.mediaPath)
            ?? store.localPath(for: item.fileID, fallback: item.path)
    }

    private func mediaHeight(_ item: PaidMediaThumbnail) -> CGFloat {
        guard item.width > 0, item.height > 0 else { return width * 0.72 }
        return min(width * 1.3, max(width * 0.55, width * CGFloat(item.height) / CGFloat(item.width)))
    }

    private var durationText: String {
        first.map { GalleryScrubberView.format(Double($0.duration)) } ?? "视频"
    }
}

private struct PaidMediaImageView: View {
    let path: String?
    let miniThumbnail: Data?
    let width: CGFloat
    let height: CGFloat
    var blur: CGFloat = 0
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image = image ?? ThumbnailCache.cached(path: path, maxPixel: 1_200) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let thumbnail = ThumbnailCache.miniThumbnail(miniThumbnail) {
                Image(uiImage: thumbnail).resizable().scaledToFill()
            } else {
                Color(uiColor: .secondarySystemBackground)
            }
        }
        .frame(width: width, height: height)
        .blur(radius: blur)
        .clipped()
        .task(id: path) {
            guard let path else { image = nil; return }
            image = await ThumbnailCache.image(path: path, maxPixel: 1_200)
        }
    }
}

private struct PaidMediaVideoView: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let item: PaidMediaThumbnail
    let width: CGFloat
    let height: CGFloat
    @State private var player: AVPlayer?
    @State private var requestedPlayback = false

    private var filePath: String? { store.localPath(for: item.mediaFileID, fallback: item.mediaPath) }
    private var coverPath: String? { store.localPath(for: item.fileID, fallback: item.path) }
    private var progress: FileProgress? { item.mediaFileID.flatMap { store.fileProgress[$0] } }

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else {
                PaidMediaImageView(path: coverPath, miniThumbnail: item.miniThumbnail,
                                   width: width, height: height)
                Button(action: play) {
                    HStack(spacing: 8) {
                        if progress?.isActive == true {
                            ProgressView().tint(.white)
                            if let progress, progress.total > 0 {
                                Text("\(Int(progress.fraction * 100))%")
                                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                            }
                        } else {
                            Image(systemName: "play.fill").font(.system(size: 16, weight: .semibold))
                            Text("播放视频").font(.system(size: 13, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color.black.opacity(0.62), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(progress?.isActive == true)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .onChange(of: filePath) { _, path in
            guard requestedPlayback, let path else { return }
            startPlayback(path: path)
        }
        .onDisappear {
            player?.pause()
            player = nil
            requestedPlayback = false
        }
    }

    private func play() {
        if let filePath {
            startPlayback(path: filePath)
        } else {
            requestedPlayback = true
            store.downloadPaidMediaVideo(item, in: message)
        }
    }

    private func startPlayback(path: String) {
        let player = AVPlayer(url: GalleryImageLoader.playableURL(path: path, mimeType: "video/mp4"))
        self.player = player
        player.play()
    }
}

/// A group call card (messageGroupCall). The app shows the call state; joining a
/// group call is not implemented, so no dead join button is offered.
struct GroupCallBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat

    private var call: GroupCallMessageItem { message.groupCall ?? GroupCallMessageItem() }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.12)).frame(width: 46, height: 46)
                Image(systemName: call.isVideo ? "video.fill" : "phone.fill")
                    .font(.system(size: 18, weight: .medium)).foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(call.isVideo ? "视频聊天" : "语音聊天")
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                Text(statusText).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                if !participantText.isEmpty {
                    Text(participantText).font(.system(size: 11)).foregroundStyle(WeColors.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: width)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(call.isVideo ? "视频聊天" : "语音聊天")，\(statusText)")
    }

    private var tint: Color { call.isActive ? WeColors.green : WeColors.secondary }

    private var statusText: String {
        if call.wasMissed { return "未接听" }
        if call.isActive {
            return call.duration > 0 ? "进行中 · 已进行 \(GalleryScrubberView.format(Double(call.duration)))" : "进行中"
        }
        return call.duration > 0 ? "已结束 · 时长 \(GalleryScrubberView.format(Double(call.duration)))" : "已结束"
    }

    private var participantText: String {
        let users = call.participantUserIDs.prefix(2).map { store.senderName(for: $0, fallback: "成员") }
        let chats = call.participantChatIDs.prefix(2).map { store.title(for: $0) }
        var names = Array(users) + Array(chats)
        if names.count > 2 { names = Array(names.prefix(2)) }
        guard !names.isEmpty else { return "" }
        let total = call.participantCount
        return names.joined(separator: "、") + (total > names.count ? " 等 \(total) 人" : "")
    }
}

/// Marks message.ephemeral_content, which replaces the regular content and is visible only here.
struct EphemeralContentNote: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "eye.fill")
                .font(.system(size: 10))
                .foregroundStyle(WeColors.secondary)
            Text("临时内容 · 仅你可见")
                .font(.system(size: 11))
                .foregroundStyle(WeColors.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("临时内容，仅你可见")
    }
}

/// Secret-chat status under the bubble: a flame and the live self-destruct countdown.
struct SelfDestructBadge: View {
    let message: MessageItem

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let text = label(at: context.date)
            HStack(spacing: 3) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.orange)
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(WeColors.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("自毁消息：\(text)")
        }
    }

    private func label(at now: Date) -> String {
        switch message.selfDestruct {
        case .immediately:
            return "阅后即焚"
        case let .timer(seconds):
            if let deadline = message.selfDestructDeadline {
                let remaining = deadline.timeIntervalSince(now)
                return remaining <= 0 ? "即将消失" : "\(max(1, Int(remaining.rounded(.up)))) 秒后消失"
            }
            return "\(seconds) 秒后自动消失"
        case nil:
            return "即将消失"
        }
    }
}

/// Server-side restriction reason, shown once under the affected bubble.
struct RestrictionNotice: View {
    let info: MessageRestrictionInfo

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.orange)
            Text(info.label)
                .font(.system(size: 11))
                .foregroundStyle(WeUIStyle.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("内容限制：\(info.label)")
    }
}

/// message.fact_check, shown compactly below the bubble content and expanded in a sheet.
struct FactCheckNote: View {
    let factCheck: FactCheckItem
    @State private var showDetail = false

    var body: some View {
        Button { showDetail = true } label: {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 12)).foregroundStyle(WeColors.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("事实核查").font(.system(size: 12, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                    Text(factCheck.text)
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(WeUIStyle.subtleFill(0.045), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showDetail) { FactCheckSheet(factCheck: factCheck) }
        .accessibilityLabel("事实核查：\(factCheck.text)")
    }
}

private struct FactCheckSheet: View {
    let factCheck: FactCheckItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("事实核查").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(WeColors.secondary)
                        .frame(width: 32, height: 32)
                        .background(WeUIStyle.subtleFill(0.05), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.horizontal, 16).frame(height: 54)
            .background(WeUIStyle.surface)
            WeChatSeparator(inset: 0)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 26)).foregroundStyle(WeColors.green)
                        Text("Telegram 对这条消息附加了事实核查")
                            .font(.system(size: 15, weight: .medium))
                    }
                    Text(factCheck.text)
                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let region = regionLabel {
                        Text("适用地区：\(region)")
                            .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                .padding(16)
            }
            .background(WeColors.canvas)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private var regionLabel: String? {
        let code = factCheck.countryCode.uppercased()
        guard code.count == 2 else { return nil }
        let flag = code.unicodeScalars.compactMap { scalar -> String? in
            guard let value = UnicodeScalar(0x1F1E6 + scalar.value - 0x41) else { return nil }
            return String(value)
        }.joined()
        return flag.isEmpty ? code : "\(flag) \(code)"
    }
}

/// message.suggested_post_info: price/date/state plus approve and decline actions.
struct SuggestedPostCard: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let info: SuggestedPostItem
    @State private var showDecline = false
    @State private var comment = ""

    private var pendingKey: String { "\(message.chatID):\(message.id)" }
    private var busy: Bool { store.suggestedPostActions.contains(pendingKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            priceRow
            if info.state == .pending && (info.canApprove || info.canDecline) {
                actionRow
            }
        }
        .padding(10)
        .background(WeUIStyle.subtleFill(0.04), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(WeUIStyle.subtleFill(0.06), lineWidth: 0.5))
        .sheet(isPresented: $showDecline) {
            declineSheet
                .presentationDetents([.height(300)])
                .presentationDragIndicator(.visible)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "paperplane.fill")
                .font(.system(size: 12)).foregroundStyle(WeColors.green)
            Text("付费投稿").font(.system(size: 14, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text(stateLabel)
                .font(.system(size: 11))
                .foregroundStyle(stateColor)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(stateColor.opacity(0.1), in: Capsule())
        }
    }

    private var priceRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(priceText)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 8)
            if let date = info.sendDate {
                Text("计划 \(date.weChatTime) 发布")
                    .font(.system(size: 11)).foregroundStyle(WeColors.secondary)
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            if info.canDecline { declineButton }
            if info.canApprove { approveButton }
        }
    }

    private var declineButton: some View {
        Button { showDecline = true } label: {
            Text("拒绝")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(WeUIStyle.warning)
                .frame(maxWidth: .infinity).frame(height: 34)
                .background(WeUIStyle.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private var approveButton: some View {
        Button { store.approveSuggestedPost(message) } label: {
            HStack(spacing: 5) {
                if busy { ProgressView().controlSize(.small).tint(.white) }
                Text("同意发布").font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity).frame(height: 34)
            .background(WeColors.green, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private var declineSheet: some View {
        VStack(spacing: 0) {
            Text("拒绝付费投稿").font(.system(size: 17, weight: .semibold))
                .padding(.top, 20)
            Text("创作者会收到拒绝原因（选填）")
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                .padding(.top, 4)
            TextField("填写拒绝原因", text: $comment, axis: .vertical)
                .font(.system(size: 15))
                .lineLimit(2...4)
                .padding(10)
                .background(WeUIStyle.subtleFill(0.04), in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 20).padding(.top, 16)
            HStack(spacing: 12) {
                Button { showDecline = false } label: {
                    Text("取消").font(.system(size: 16))
                        .foregroundStyle(WeUIStyle.primaryText)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(WeUIStyle.subtleFill(0.05), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                Button {
                    store.declineSuggestedPost(message, comment: comment)
                    showDecline = false
                    comment = ""
                } label: {
                    Text("确认拒绝").font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(WeUIStyle.warning, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20).padding(.top, 16)
            Spacer(minLength: 0)
        }
        .background(WeColors.canvas)
    }

    private var priceText: String {
        guard let price = info.price else { return "免费投稿" }
        switch price {
        case let .stars(count): return "\(count) Stars"
        case let .gram(cents): return String(format: "%.2f Gram", Double(cents) / 100)
        }
    }

    private var stateLabel: String {
        switch info.state {
        case .pending: return "待处理"
        case .approved: return "已同意"
        case .declined: return "已拒绝"
        }
    }

    private var stateColor: Color {
        switch info.state {
        case .pending: return WeColors.secondary
        case .approved: return WeColors.green
        case .declined: return WeUIStyle.warning
        }
    }
}

/// Telegram call messages (ServiceMessageStrings .phoneCall) in WeChat's call-record bubble.
struct CallBubble: View {
    let message: MessageItem

    static func text(for message: MessageItem) -> String {
        guard let call = message.call else { return "通话" }
        if call.duration > 0 { return "通话时长 " + GalleryScrubberView.format(Double(call.duration)) }
        switch call.discardReason {
        case "callDiscardReasonMissed": return message.outgoing ? "对方无应答" : "未接听"
        case "callDiscardReasonDeclined": return message.outgoing ? "对方已拒绝" : "已拒绝"
        case "callDiscardReasonDisconnected": return "连接已断开"
        default: return message.outgoing ? "已取消" : "对方已取消"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            if message.outgoing { Text(Self.text(for: message)); icon }
            else { icon; Text(Self.text(for: message)) }
        }
        .font(.system(size: 16))
        .foregroundStyle(WeUIStyle.primaryText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel((message.call?.isVideo == true ? "视频通话，" : "语音通话，") + Self.text(for: message))
    }

    private var icon: some View {
        Image(systemName: message.call?.isVideo == true ? "video" : "phone")
            .font(.system(size: 16))
            .scaleEffect(x: message.outgoing ? -1 : 1, y: 1)
    }
}

/// Telegram poll (ChatMessagePollBubbleContentNode) drawn as a WeChat card.
struct PollBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat
    @State private var selection = Set<Int>()

    var body: some View {
        let poll = message.poll ?? PollItem(question: "", options: [], totalVoters: 0, isAnonymous: true,
                                            allowsMultiple: false, isQuiz: false, correctOptions: [], isClosed: false)
        let showResults = poll.hasVoted || poll.isClosed
        VStack(alignment: .leading, spacing: 10) {
            Text(poll.question).font(.system(size: 16, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
            Text([poll.isQuiz ? "测验" : (poll.isAnonymous ? "匿名投票" : "公开投票"),
                  poll.allowsMultiple ? "多选" : "单选", poll.isClosed ? "已结束" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            ForEach(Array(poll.options.enumerated()), id: \.offset) { index, option in
                Button {
                    guard !showResults else { return }
                    if poll.allowsMultiple {
                        if !selection.insert(index).inserted { selection.remove(index) }
                    } else {
                        store.setPollAnswer([index], messageID: message.id, in: message.chatID)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            if !showResults {
                                Image(systemName: selection.contains(index) || option.isBeingChosen ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selection.contains(index) ? WeColors.green : WeColors.secondary)
                            }
                            Text(option.text).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if showResults {
                                if option.isChosen { Image(systemName: "checkmark").font(.system(size: 12)).foregroundStyle(WeColors.green) }
                                Text("\(option.percentage)%").font(.system(size: 13, weight: .medium)).monospacedDigit()
                            }
                        }
                        if showResults {
                            GeometryReader { proxy in
                                Capsule().fill(poll.isQuiz && poll.correctOptions.contains(index) ? WeColors.green
                                               : (option.isChosen ? WeColors.green : WeUIStyle.subtleFill(0.15)))
                                    .frame(width: max(3, proxy.size.width * CGFloat(option.percentage) / 100))
                            }
                            .frame(height: 3)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(showResults)
                .accessibilityValue(showResults ? "\(option.percentage)%" : (selection.contains(index) ? "已选" : ""))
            }
            HStack {
                Text(poll.totalVoters == 0 ? "暂无人投票" : "\(poll.totalVoters) 人已参与")
                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                Spacer()
                if poll.allowsMultiple && !showResults {
                    Button("投票") {
                        store.setPollAnswer(selection.sorted(), messageID: message.id, in: message.chatID)
                        selection = []
                    }
                    .font(.system(size: 14, weight: .medium))
                    .disabled(selection.isEmpty)
                } else if poll.hasVoted && !poll.isClosed && !poll.isQuiz {
                    Button("撤回投票") { store.setPollAnswer([], messageID: message.id, in: message.chatID) }
                        .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                }
            }
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
    }
}

/// Link preview in WeChat's shared-link style (title, description, thumbnail on the right).
struct LinkPreviewCard: View {
    @Bindable var store: TelegramStore
    let link: LinkPreviewItem
    @State private var image: UIImage?

    var body: some View {
        Button {
            if let url = URL(string: link.url) { UIApplication.shared.open(url) }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    if !link.siteName.isEmpty {
                        Text(link.siteName).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(WeUIStyle.link).lineLimit(1)
                    }
                    if !link.title.isEmpty {
                        Text(link.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText).lineLimit(2)
                    }
                    if !link.description.isEmpty {
                        Text(link.description).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText).lineLimit(3)
                    }
                }
                Spacer(minLength: 0)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
            }
            .padding(.leading, 8)
            .overlay(alignment: .leading) {
                Rectangle().fill(WeUIStyle.link.opacity(0.6)).frame(width: 2)
            }
        }
        .buttonStyle(.plain)
        .task(id: link.photoPath ?? store.localPath(for: link.photoFileID)) {
            guard let path = link.photoPath ?? store.localPath(for: link.photoFileID) else { return }
            image = await ThumbnailCache.image(path: path, maxPixel: 200)
        }
    }
}


/// WeChat-style invoice card: product, total, and a single Pay action that opens
/// the payment sheet (BotPaymentSheet). Paid invoices show a receipt state instead.
struct InvoiceBubble: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let width: CGFloat

    private var invoice: InvoiceItem { message.invoice ?? InvoiceItem() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 18)).foregroundStyle(WeColors.green)
                    .frame(width: 38, height: 38)
                    .background(WeColors.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(invoice.title.isEmpty ? "账单" : invoice.title)
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                        .lineLimit(1)
                    Text(invoice.isTest ? "测试账单" : "Telegram 账单")
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
                Spacer(minLength: 0)
            }
            HStack {
                Text("合计").font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                Spacer(minLength: 8)
                Text(invoice.priceText)
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeColors.green)
            }
            Button {
                store.openBotPayment(chatID: message.chatID, messageID: message.id)
            } label: {
                Text(invoice.isPaid ? "已支付 · 查看详情" : "支付")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 36)
                    .background(invoice.isPaid ? WeUIStyle.tertiaryText : WeColors.green,
                                in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .disabled(false)
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(message.outgoing ? WeColors.green.opacity(0.12) : WeUIStyle.surface,
                    in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("账单 \(invoice.title)，合计 \(invoice.priceText)\(invoice.isPaid ? "，已支付" : "")")
    }
}
