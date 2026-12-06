import SwiftUI

// Channel comments and forum-topic threads (Telegram's ChatHistoryThreadController).
// Wegram presents the root post plus its replies in a WeChat-styled sheet.

struct MessageThreadView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let messageID: Int64
    /// 让评论串里的转发头也能回到父聊天中的来源消息/资料页。
    var onForwardTap: (MessageItem) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var composerContext = ComposerContext()
    @State private var isComposerFocused = false

    private var key: MessageThreadKey { MessageThreadKey(chatID: chatID, messageID: messageID) }
    private var items: [MessageItem] { store.threadItems(key) }
    private var root: MessageItem? { items.first ?? store.message(messageID, in: chatID) }
    private var replies: [MessageItem] { Array(items.dropFirst()) }
    private var isLoading: Bool { store.loadingThreads.contains(key) }
    private var error: String? { store.threadErrors[key] }
    private var reachedOldest: Bool { store.threadReachedOldest.contains(key) }

    var body: some View {
        NavigationStack {
            WegramContentRegion {
                GeometryReader { geometry in
                    threadContent(columnWidth: max(1, geometry.size.width - 24))
                }
            }
            .background(ChatBackgroundView(store: store, chatID: chatID))
            .navigationTitle("评论")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear { store.openThread(chatID: chatID, messageID: messageID) }
        .onDisappear {
            store.closeThread(chatID: chatID, messageID: messageID)
            isComposerFocused = false
        }
    }

    private func threadContent(columnWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let root {
                            rootCard(root, columnWidth: columnWidth)
                        }
                        if !reachedOldest && !replies.isEmpty {
                            Button {
                                store.loadOlderThreadMessages(chatID: chatID, messageID: messageID)
                            } label: {
                                Text(isLoading ? "正在加载…" : "查看更早的评论")
                                    .font(.system(size: 13)).foregroundStyle(WeColors.green)
                            }
                            .disabled(isLoading)
                            .padding(.vertical, 6)
                        }
                        ForEach(replies) { message in
                            replyRow(message, columnWidth: columnWidth)
                        }
                        if isLoading && replies.isEmpty {
                            ProgressView("正在加载评论…").padding(.vertical, 24)
                        }
                        if let error, replies.isEmpty {
                            Text(error).font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                                .padding(.vertical, 24)
                        }
                        Color.clear.frame(height: 1).id("thread-bottom")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(ChatBackgroundView(store: store, chatID: chatID))
                .onChange(of: items.count) { _, _ in
                    if let last = items.last {
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            ChatInputSuggestions(store: store, chatID: store.threadLocations[key]?.chatID ?? chatID,
                                 messageThreadID: store.threadLocations[key]?.threadID,
                                 context: composerContext, enabled: isComposerFocused &&
                                     store.chat(by: store.threadLocations[key]?.chatID ?? chatID)?.canSendText == true) { command in
                store.sendThreadText(command, chatID: chatID, threadMessageID: messageID)
                draft = ""
            }
            .id(store.threadLocations[key]?.chatID ?? chatID)
            composer
        }
    }

    @ViewBuilder
    private func rootCard(_ message: MessageItem, columnWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Avatar(name: store.authorName(of: message), group: false, size: 32,
                       photoPath: avatarPath(for: message),
                       animationPath: animatedAvatarPath(for: message))
                Text(store.authorName(of: message))
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(WeColors.secondary)
                Spacer()
                Text(message.date.weChatMessageTime)
                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
            MessageRow(store: store, message: message,
                       name: store.authorName(of: message), showName: false, showAvatar: false,
                       avatarPath: nil, rank: nil, replyTarget: nil, replyAuthor: "",
                       onReplyTap: {}, onReaction: { _ in }, columnWidth: max(1, columnWidth - 24),
                       onOpenMedia: { store.openMessageContent($0) },
                       onForwardTap: { onForwardTap(message) })
        }
        .padding(12)
        .background(WeColors.bar, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .bottom) {
            Text("\(max(message.replyInfo?.replyCount ?? 0, replies.count))条评论")
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                .padding(.top, 6)
                .offset(y: 8)
        }
        .padding(.bottom, 12)
    }

    private func replyRow(_ message: MessageItem, columnWidth: CGFloat) -> some View {
        MessageRow(store: store, message: message,
                   name: store.authorName(of: message),
                   showName: !message.outgoing,
                   showAvatar: true,
                   avatarPath: avatarPath(for: message),
                   animationPath: animatedAvatarPath(for: message),
                   rank: store.memberRank(for: key.chatID, userID: message.senderID),
                   replyTarget: message.replyToMessageID.flatMap { store.message($0, in: message.chatID) },
                   replyAuthor: message.replyToMessageID.flatMap { store.message($0, in: message.chatID) }
                       .map { store.authorName(of: $0) } ?? "回复消息",
                   onReplyTap: {}, onReaction: { _ in }, columnWidth: columnWidth,
                   onOpenMedia: { store.openMessageContent($0) },
                   onTap: { store.openMessageContent($0) },
                   onForwardTap: { onForwardTap(message) })
            .id(message.id)
    }

    private var composer: some View {
        HStack(spacing: 8) {
            MessageComposer(text: $draft, placeholder: "写评论…", focus: $isComposerFocused, maxLines: 4, inputContext: composerContext,
                            sendsOnReturn: !store.usesSeparateSendButton, onSend: sendDraft)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(WeColors.bar, in: RoundedRectangle(cornerRadius: 6))
            if store.usesSeparateSendButton {
                Button(action: sendDraft) {
                    Text("发送").font(.subheadline.weight(.medium))
                        .frame(minWidth: 44, minHeight: 44)
                        .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                         ? WeColors.secondary : WeColors.green)
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(WeColors.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func sendDraft() {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let text = draft
        draft = ""
        store.sendThreadText(text, chatID: chatID, threadMessageID: messageID)
    }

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
