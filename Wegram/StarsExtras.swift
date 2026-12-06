import SwiftUI

// MARK: - Telegram Stars subscriptions (getStarSubscriptions)

/// One Star subscription: a channel the account subscribed to with Stars, or a bot /
/// business product renewed through an invoice link.
struct StarSubscriptionItem: Identifiable {
    enum Kind {
        case channel(canReuse: Bool, inviteLink: String)
        case bot(isCanceledByBot: Bool, title: String, invoiceLink: String)
    }

    let id: String
    let chatID: Int64
    let expirationDate: Int32
    let isCanceled: Bool
    let isExpiring: Bool
    let period: Int32
    let starCount: Int64
    let kind: Kind

    static func parse(_ raw: [String: Any]) -> StarSubscriptionItem {
        let type = raw.object("type")
        let kind: Kind
        switch type.string("@type") {
        case "starSubscriptionTypeChannel":
            kind = .channel(canReuse: type.bool("can_reuse"), inviteLink: type.string("invite_link"))
        default:
            kind = .bot(isCanceledByBot: type.bool("is_canceled_by_bot"), title: type.string("title"),
                        invoiceLink: type.string("invoice_link"))
        }
        return StarSubscriptionItem(
            id: raw.string("id"),
            chatID: raw.int64("chat_id"),
            expirationDate: Int32(truncatingIfNeeded: raw.int("expiration_date")),
            isCanceled: raw.bool("is_canceled"),
            isExpiring: raw.bool("is_expiring"),
            period: Int32(truncatingIfNeeded: raw.object("pricing").int("period")),
            starCount: raw.object("pricing").int64("star_count"),
            kind: kind)
    }

    /// 续订周期 label; Telegram periods are whole days/months, shown as days here.
    var periodText: String {
        period % 2592000 == 0 && period / 2592000 > 0 ? "每 \(period / 2592000) 个月"
            : (period % 604800 == 0 && period / 604800 > 0 ? "每 \(period / 604800) 周"
               : "每 \(period / 86400) 天")
    }

    var expirationText: String {
        let date = Date(timeIntervalSince1970: TimeInterval(expirationDate))
        if isCanceled { return "已于 \(date.weChatTime) 到期" }
        return "\(Calendar.current.isDateInToday(date) ? "今天" : date.weChatTime) 到期"
    }

    var stateText: String? {
        if case .bot(let canceledByBot, _, _) = kind, canceledByBot { return "机器人已取消" }
        if isCanceled { return "已取消" }
        if isExpiring { return "即将到期" }
        return nil
    }
}

/// Subscription management opened from the Stars page: renewal states per subscription,
/// with the only actions Telegram offers here — opening the channel or the invoice link.
struct StarSubscriptionsView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "订阅管理")
            ScrollView {
                VStack(spacing: 10) {
                    if store.expiringStarSubscriptionCount > 0 {
                        expiringBanner
                    }
                    if store.starSubscriptions.isEmpty {
                        if store.starSubscriptionsLoading && !store.starSubscriptionsLoaded {
                            ProgressView().padding(.top, 80)
                        } else if let error = store.starSubscriptionsError {
                            EmptyState(text: error)
                            Button("重试") { store.loadStarSubscriptions(force: true) }
                                .font(.system(size: 15)).foregroundStyle(WeColors.green)
                        } else {
                            EmptyState(text: "暂无 Stars 订阅")
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(store.starSubscriptions) { subscription in
                                subscriptionRow(subscription)
                            }
                            if store.starSubscriptionsLoading {
                                ProgressView().padding(.vertical, 16)
                            } else if !store.starSubscriptionsNextOffset.isEmpty {
                                Button { store.loadMoreStarSubscriptions() } label: {
                                    Text("加载更多")
                                        .font(.system(size: 14)).foregroundStyle(WeColors.green)
                                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                                }
                            } else {
                                Text("没有更多了")
                                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 14)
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
        .onAppear { store.loadStarSubscriptions() }
        .refreshable { store.loadStarSubscriptions(force: true) }
    }

    private var expiringBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16)).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(store.expiringStarSubscriptionCount) 个订阅即将到期")
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                if store.expiringStarsRequired > 0 {
                    Text("续订需要 \(StarTransactionItem.grouped(store.expiringStarsRequired)) Stars，余额不足时订阅将停止续费")
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func subscriptionRow(_ subscription: StarSubscriptionItem) -> some View {
        let chat = store.chat(by: subscription.chatID)
        let title = (chat?.title.isEmpty == false ? chat?.title : nil) ?? "订阅"
        let label = HStack(spacing: 12) {
            Avatar(name: title, group: chat?.userID == nil, size: 42,
                   photoPath: chat?.avatarPath)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if case .bot(_, let productTitle, _) = subscription.kind, !productTitle.isEmpty {
                        Text(productTitle).lineLimit(1)
                    } else {
                        Text(subscription.periodText)
                    }
                    Text(subscription.expirationText)
                }
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
            Spacer(minLength: 6)
            if let state = subscription.stateText {
                Text(state)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(subscription.isCanceled ? WeColors.secondary : .orange)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background((subscription.isCanceled ? Color.gray.opacity(0.15) : Color.orange.opacity(0.14)),
                                in: Capsule())
            }
            HStack(spacing: 3) {
                Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(WeColors.green)
                Text(StarTransactionItem.grouped(subscription.starCount))
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 70)
        }
        // 频道订阅进入会话（可从频道再次续订）；机器人订阅打开其续费发票链接。
        if case .channel = subscription.kind, let chat {
            NavigationLink(destination: ChatDestinationView(store: store, chatID: chat.id)) {
                label
            }
            .buttonStyle(WeUICellButtonStyle())
        } else {
            Button(action: { openInvoice(subscription) }) { label }
                .buttonStyle(WeUICellButtonStyle())
        }
    }

    private func openInvoice(_ subscription: StarSubscriptionItem) {
        guard case .bot(_, _, let invoiceLink) = subscription.kind, !invoiceLink.isEmpty,
              let url = URL(string: invoiceLink) else { return }
        store.browserRequest = BrowserRequest(url: url, title: "订阅续费")
    }
}

// MARK: - Telegram Stars revenue (getStarRevenueStatistics / getStarWithdrawalUrl)

/// A channel/supergroup's Stars revenue snapshot plus its resolved daily revenue graph.
struct StarRevenueData: Equatable {
    var graph: StatsGraphState
    var totalAmount: Int64
    var currentAmount: Int64
    var availableAmount: Int64
    var withdrawalEnabled: Bool
    var nextWithdrawalIn: Int
    var usdRate: Double
}

/// Stars 收益, opened from the group/channel management page by the chat's creator.
/// Withdrawal hands a Fragment URL obtained with the 2FA password to the in-app browser.
struct StarRevenueView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let chatTitle: String

    @State private var showWithdrawal = false
    @State private var withdrawalPassword = ""
    @State private var withdrawing = false
    @State private var withdrawalError: String?

    private var data: StarRevenueData? { store.starRevenue[chatID] }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Stars 收益")
            ScrollView {
                VStack(spacing: 10) {
                    if let data {
                        summaryCards(data)
                        graphCard(data.graph)
                        withdrawalSection(data)
                    } else if store.starRevenueLoading.contains(chatID) {
                        ProgressView().padding(.top, 80)
                    } else if let error = store.starRevenueError[chatID] {
                        EmptyState(text: error)
                        Button("重试") { store.loadStarRevenue(chatID: chatID, force: true) }
                            .font(.system(size: 15)).foregroundStyle(WeColors.green)
                    } else {
                        EmptyState(text: "暂无收益数据")
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadStarRevenue(chatID: chatID) }
        .refreshable { store.loadStarRevenue(chatID: chatID, force: true) }
        .sheet(isPresented: $showWithdrawal) { withdrawalSheet }
    }

    private func summaryCards(_ data: StarRevenueData) -> some View {
        VStack(spacing: 10) {
            if !chatTitle.isEmpty {
                Text(chatTitle)
                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            HStack(spacing: 10) {
                revenueCard(title: "总收入", amount: data.totalAmount, highlight: false)
                revenueCard(title: "当前余额", amount: data.currentAmount, highlight: false)
            }
            HStack(spacing: 10) {
                revenueCard(title: "可提现", amount: data.availableAmount, highlight: true)
                revenueCard(title: "汇率", text: data.usdRate > 0
                            ? String(format: "≈ $%.4f", data.usdRate) : "—", highlight: false)
            }
        }
    }

    private func revenueCard(title: String, amount: Int64, highlight: Bool) -> some View {
        revenueCard(title: title, text: StarTransactionItem.grouped(amount), highlight: highlight)
    }

    private func revenueCard(title: String, text: String, highlight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13)).foregroundStyle(WeColors.secondary)
            Text(text)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(highlight ? WeColors.green : WeUIStyle.primaryText)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func graphCard(_ state: StatsGraphState) -> some View {
        switch state {
        case .chart(let chart):
            VStack(alignment: .leading, spacing: 12) {
                Text("每日收益").font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                StatsChartView(chart: chart)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        case .loading:
            HStack {
                Text("每日收益").font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 0)
                ProgressView()
            }
            .padding(16).frame(maxWidth: .infinity)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        case .error(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text("每日收益").font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                Text(message).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        case .empty:
            EmptyView()
        }
    }

    @ViewBuilder
    private func withdrawalSection(_ data: StarRevenueData) -> some View {
        VStack(spacing: 0) {
            if data.withdrawalEnabled && data.availableAmount > 0 {
                Button {
                    withdrawalPassword = ""
                    withdrawalError = nil
                    showWithdrawal = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                        Text("提现").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 0)
                        Text("\(StarTransactionItem.grouped(data.availableAmount)) Stars")
                            .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                        WeUIAccessory()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54)
                }
                .buttonStyle(WeUICellButtonStyle())
            } else {
                HStack {
                    Text(data.nextWithdrawalIn > 0
                         ? "提现已开启，\(Self.durationText(data.nextWithdrawalIn)) 后可再次提现"
                         : (data.availableAmount > 0 ? "此聊天暂未开启提现" : "暂无可提现的 Stars"))
                        .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).frame(minHeight: 52)
            }
        }
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private static func durationText(_ seconds: Int) -> String {
        let days = seconds / 86400
        if days > 0 { return "\(days) 天" }
        let hours = seconds / 3600
        if hours > 0 { return "\(hours) 小时" }
        return "\(max(1, seconds / 60)) 分钟"
    }

    /// TDLib requires the 2FA password (when set) to mint the withdrawal URL.
    private var withdrawalSheet: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "提现", leadingTitle: "取消")
            VStack(spacing: 12) {
                if let data = store.starRevenue[chatID] {
                    Text("可提现 \(StarTransactionItem.grouped(data.availableAmount)) Stars")
                        .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                SecureField("两步验证密码（未设置可留空）", text: $withdrawalPassword)
                    .font(.system(size: 15))
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                if let withdrawalError {
                    Text(withdrawalError)
                        .font(.system(size: 13)).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if withdrawing {
                    ProgressView()
                } else {
                    Button(action: requestWithdrawal) {
                        Text("获取提现链接")
                            .font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .background(WeColors.green, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                Text("提现在 Telegram 官方 Fragment 平台完成，链接会在应用内浏览器打开。")
                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func requestWithdrawal() {
        withdrawing = true
        withdrawalError = nil
        store.requestStarWithdrawal(chatID: chatID, password: withdrawalPassword) { url, error in
            withdrawing = false
            if let error {
                withdrawalError = error
            } else if let url, let link = URL(string: url) {
                showWithdrawal = false
                store.browserRequest = BrowserRequest(url: link, title: "Stars 提现")
            } else {
                withdrawalError = "未获取到提现链接"
            }
        }
    }
}
