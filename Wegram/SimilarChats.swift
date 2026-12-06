import SwiftUI

/// 相似频道／相似群组 (getChatSimilarChats), opened from the chat details menu when the
/// local count is non-zero — the same gating the official client uses to hide the entry.
struct SimilarChatsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let isChannel: Bool

    private var chatIDs: [Int64] { store.similarChatIDs[chatID] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: isChannel ? "相似频道" : "相似群组")
            ScrollView {
                VStack(spacing: 10) {
                    if chatIDs.isEmpty {
                        if store.similarChatsLoading.contains(chatID) {
                            ProgressView().padding(.top, 80)
                        } else {
                            EmptyState(text: isChannel ? "暂无相似频道" : "暂无相似群组")
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(chatIDs, id: \.self) { id in
                                if let chat = store.chat(by: id) {
                                    NavigationLink(destination: ChatDestinationView(store: store, chatID: chat.id)) {
                                        similarRow(chat)
                                    }
                                    .buttonStyle(WeUICellButtonStyle())
                                }
                            }
                        }
                        .background(WeUIStyle.surface)
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadSimilarChats(chatID: chatID) }
        .refreshable { store.loadSimilarChats(chatID: chatID, force: true) }
    }

    private func similarRow(_ chat: ChatItem) -> some View {
        HStack(spacing: 12) {
            Avatar(name: chat.title, group: true, size: 44, photoPath: chat.avatarPath)
            VStack(alignment: .leading, spacing: 3) {
                Text(chat.title).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                if let subtitle = subtitle(chat) {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 72)
        }
    }

    private func subtitle(_ chat: ChatItem) -> String? {
        if !chat.preview.isEmpty { return chat.preview }
        return chat.isChannel ? "频道" : "群聊"
    }
}
