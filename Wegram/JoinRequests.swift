// Pending join requests for groups and channels, styled after WeChat's 新的朋友
// list. Telegram's own group info only exposes a count, so this page is the single
// review entry (getChatJoinRequests / processChatJoinRequest).

import SwiftUI

struct JoinRequestsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64

    private var requests: [JoinRequestItem] { store.joinRequests[chatID] ?? [] }
    private var total: Int {
        store.joinRequestTotals[chatID] ?? store.chat(by: chatID)?.pendingJoinRequestCount ?? 0
    }
    private var loading: Bool { store.joinRequestsLoading.contains(chatID) }
    private var chatTitle: String { store.chat(by: chatID)?.title ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "入群申请")
            ScrollView {
                LazyVStack(spacing: 0) {
                    if !chatTitle.isEmpty {
                        Text(chatTitle)
                            .font(.system(size: 13))
                            .foregroundStyle(WeUIStyle.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                            .padding(.bottom, 8)
                    }
                    if requests.isEmpty && !loading {
                        EmptyState(text: "暂无入群申请")
                            .padding(.top, 60)
                    }
                    ForEach(requests) { request in
                        requestRow(request)
                    }
                    if loading {
                        ProgressView().padding(.vertical, 20)
                    } else if !requests.isEmpty && requests.count < total {
                        Button("加载更多") { store.loadJoinRequests(in: chatID) }
                            .font(.system(size: 15))
                            .foregroundStyle(WeColors.green)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    } else if !requests.isEmpty {
                        Text("没有更多了")
                            .font(.system(size: 13))
                            .foregroundStyle(WeUIStyle.secondaryText)
                            .padding(.vertical, 16)
                    }
                }
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadJoinRequests(in: chatID, reset: true) }
    }

    private func requestRow(_ request: JoinRequestItem) -> some View {
        let processing = store.processingJoinRequests.contains("\(chatID):\(request.userID)")
        return HStack(spacing: 12) {
            Avatar(name: store.userNames[request.userID] ?? "用户", group: false, size: 44,
                   photoPath: store.userAvatarPaths[request.userID])
            VStack(alignment: .leading, spacing: 4) {
                Text(store.userNames[request.userID] ?? "用户 \(request.userID)")
                    .font(.system(size: 17))
                    .foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                Text(request.bio.isEmpty ? request.date.formatted(date: .abbreviated, time: .shortened) : request.bio)
                    .font(.system(size: 13))
                    .foregroundStyle(WeUIStyle.secondaryText)
                    .lineLimit(2)
                if !request.bio.isEmpty {
                    Text(request.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 11))
                        .foregroundStyle(WeUIStyle.tertiaryText)
                }
            }
            Spacer(minLength: 8)
            if processing {
                ProgressView().controlSize(.small).frame(width: 88)
            } else {
                HStack(spacing: 8) {
                    reviewButton("拒绝", filled: false) {
                        store.processJoinRequest(in: chatID, userID: request.userID, approve: false)
                    }
                    reviewButton("同意", filled: true) {
                        store.processJoinRequest(in: chatID, userID: request.userID, approve: true)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 72) }
    }

    private func reviewButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(filled ? .white : WeUIStyle.secondaryText)
                .padding(.horizontal, 13)
                .frame(height: 30)
                .background(filled ? WeColors.green : WeUIStyle.background,
                            in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title == "同意" ? "同意入群申请" : "拒绝入群申请")
    }
}
