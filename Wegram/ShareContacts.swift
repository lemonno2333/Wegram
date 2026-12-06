// Reply-keyboard "share users / share chat" pickers, ported from Telegram-iOS's
// ShareUsers / ShareChat screens (replyKeyboardButtonTypeRequestUsers / RequestChat).
// The chrome follows the WeUI sheet vocabulary used across Wegram.

import SwiftUI

/// Picker for `replyKeyboardButtonTypeRequestUsers`; confirms with `shareUsersWithBot`.
struct ShareUsersSheet: View {
    @Bindable var store: TelegramStore
    let request: ShareUsersRequest
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selection: [Int64] = []

    private var candidates: [Int64] {
        store.userProfiles.keys
            .filter { $0 != store.myUserID }
            .filter { id in
                let profile = store.userProfiles[id]
                if request.restrictIsBot, (profile?.isBot ?? false) != request.isBot { return false }
                if request.restrictIsPremium, (profile?.isPremium ?? false) != request.isPremium { return false }
                return true
            }
            .sorted { (store.userProfiles[$0]?.name ?? "").localizedCompare(store.userProfiles[$1]?.name ?? "") == .orderedAscending }
    }

    private var results: [Int64] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return candidates }
        return candidates.filter { (store.userProfiles[$0]?.name ?? "").localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "选择用户", leadingTitle: "取消",
                              actionTitle: "完成", actionEnabled: !selection.isEmpty) {
                store.shareUsersWithBot(selection)
                dismiss()
            }
            if request.maxQuantity > 1 {
                Text("最多可选择 \(request.maxQuantity) 位用户")
                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18).padding(.bottom, 6)
            }
            searchField
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results, id: \.self) { userID in
                        Button { toggle(userID) } label: {
                            WeChatContactRow(name: store.userProfiles[userID]?.name ?? "用户 \(userID)",
                                             photoPath: store.userAvatarPaths[userID],
                                             selected: selection.contains(userID))
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if results.isEmpty { EmptyState(text: "没有符合条件的用户") }
                }
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(WeColors.secondary)
            TextField("搜索用户", text: $query)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(WeColors.secondary) }
            }
        }
        .padding(.horizontal, 12).frame(height: 38)
        .background(WeColors.canvas, in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private func toggle(_ userID: Int64) {
        if let index = selection.firstIndex(of: userID) {
            selection.remove(at: index)
        } else if selection.count < request.maxQuantity {
            selection.append(userID)
        } else if request.maxQuantity == 1 {
            selection = [userID]
        }
    }
}

/// Picker for `replyKeyboardButtonTypeRequestChat`; confirms with `shareChatWithBot`.
struct ShareChatSheet: View {
    @Bindable var store: TelegramStore
    let request: ShareChatRequest
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var candidates: [ChatItem] {
        let all = store.chats + store.archivedChats
        return all
            .filter { $0.id != request.chatID }
            .filter { request.isChannel ? $0.isChannel : ($0.isGroup && !$0.isChannel) }
            .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
    }

    private var results: [ChatItem] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return candidates }
        return candidates.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: request.isChannel ? "选择频道" : "选择群聊", leadingTitle: "取消")
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(WeColors.secondary)
                TextField("搜索", text: $query)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(WeColors.secondary) }
                }
            }
            .padding(.horizontal, 12).frame(height: 38)
            .background(WeColors.canvas, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results) { chat in
                        Button {
                            store.shareChatWithBot(chat.id)
                            dismiss()
                        } label: {
                            WeChatContactRow(name: chat.title, group: true, photoPath: chat.avatarPath,
                                             assetName: chat.avatarAssetName)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if results.isEmpty { EmptyState(text: "没有符合条件的聊天") }
                }
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
    }
}
