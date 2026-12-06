// Telegram Stars, adapted from Telegram-iOS's StarsController / StarTransactionsScreen.
// WeChat has no equivalent, so the structure follows the official Telegram client while the
// rows, cards and section headers reuse the WeUI cell vocabulary used across Wegram.

import SwiftUI

/// A request to open the Stars screen (from the 发现/设置 entry or an internalLinkTypeStarPurchase).
struct StarsRequest: Identifiable, Equatable {
    let id = UUID()
    /// A preselected amount when the link asked for a specific number of Stars (0 = none).
    var starCount: Int64 = 0
    /// Free-form purpose string from the link (may be empty).
    var purpose: String = ""
}

/// One Telegram Stars purchase option (TDLib starPaymentOption).
struct StarPaymentOptionItem: Identifiable, Equatable {
    let currency: String
    let amount: Int64
    let starCount: Int64
    let storeProductID: String
    let isAdditional: Bool

    var id: String { "\(currency):\(amount):\(starCount):\(storeProductID)" }

    var priceText: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency.isEmpty ? "USD" : currency
        let value = Double(amount) / 100
        return formatter.string(from: NSNumber(value: value)) ?? "\(value) \(currency)"
    }

    static func from(_ raw: [String: Any]) -> StarPaymentOptionItem? {
        let stars = raw.int64("star_count")
        guard stars > 0 else { return nil }
        return StarPaymentOptionItem(currency: raw.string("currency"), amount: raw.int64("amount"),
                                     starCount: stars, storeProductID: raw.string("store_product_id"),
                                     isAdditional: raw.bool("is_additional"))
    }
}

/// One Telegram Stars transaction (TDLib starTransaction).
struct StarTransactionItem: Identifiable, Equatable {
    let id: String
    let starCount: Int64
    let isRefund: Bool
    let date: Date
    let type: String
    let title: String
    let symbol: String

    var isIncome: Bool { starCount >= 0 }

    var amountText: String {
        let value = abs(starCount)
        return (isIncome ? "+" : "-") + Self.grouped(value)
    }

    static func from(_ raw: [String: Any]) -> StarTransactionItem? {
        let id = raw.string("id")
        guard !id.isEmpty else { return nil }
        let type = raw.object("type").string("@type")
        let label = Self.label(for: type)
        return StarTransactionItem(id: id, starCount: raw.object("star_amount").int64("star_count"),
                                   isRefund: raw.bool("is_refund"),
                                   date: Date(timeIntervalSince1970: TimeInterval(raw.int64("date"))),
                                   type: type, title: label.title, symbol: label.symbol)
    }

    static func grouped(_ value: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    /// Chinese label + SF Symbol for every starTransactionType variant.
    static func label(for type: String) -> (title: String, symbol: String) {
        switch type {
        case "starTransactionTypePremiumBotDeposit": return ("通过 Premium 机器人充值", "arrow.down.circle")
        case "starTransactionTypeAppStoreDeposit": return ("App Store 充值", "app.badge")
        case "starTransactionTypeGooglePlayDeposit": return ("Google Play 充值", "play.circle")
        case "starTransactionTypeFragmentDeposit": return ("通过 Fragment 充值", "arrow.down.circle")
        case "starTransactionTypeUserDeposit": return ("收到用户赠送的 Stars", "gift")
        case "starTransactionTypeGiveawayDeposit": return ("收到抽奖赠送的 Stars", "gift.fill")
        case "starTransactionTypeFragmentWithdrawal": return ("提现到 Fragment", "arrow.up.circle")
        case "starTransactionTypeTelegramAdsWithdrawal": return ("提现到 Telegram 广告平台", "megaphone")
        case "starTransactionTypeTelegramApiUsage": return ("Telegram API 用量", "server.rack")
        case "starTransactionTypeBotPaidMediaPurchase": return ("购买付费媒体", "photo")
        case "starTransactionTypeBotPaidMediaSale": return ("出售付费媒体", "photo")
        case "starTransactionTypeChannelPaidMediaPurchase": return ("购买频道付费媒体", "photo")
        case "starTransactionTypeChannelPaidMediaSale": return ("出售频道付费媒体", "photo")
        case "starTransactionTypeBotInvoicePurchase": return ("购买机器人商品", "bag")
        case "starTransactionTypeBotInvoiceSale": return ("出售机器人商品", "bag")
        case "starTransactionTypeBotSubscriptionPurchase": return ("订阅机器人服务", "repeat")
        case "starTransactionTypeBotSubscriptionSale": return ("出售机器人订阅", "repeat")
        case "starTransactionTypeChannelSubscriptionPurchase": return ("订阅频道", "repeat")
        case "starTransactionTypeChannelSubscriptionSale": return ("出售频道订阅", "repeat")
        case "starTransactionTypeGiftPurchase": return ("购买礼物", "gift")
        case "starTransactionTypeGiftSale": return ("出售礼物", "gift")
        case "starTransactionTypeGiftTransfer": return ("转赠礼物", "gift")
        case "starTransactionTypeGiftUpgrade": return ("升级礼物", "arrow.up.circle")
        case "starTransactionTypeGiftUpgradePurchase": return ("购买礼物升级", "arrow.up.circle")
        case "starTransactionTypeGiftAuctionBid": return ("礼物竞拍出价", "hammer")
        case "starTransactionTypeGiftPurchaseOffer": return ("礼物购买报价", "gift")
        case "starTransactionTypeGiftOriginalDetailsDrop": return ("礼物原始信息", "gift")
        case "starTransactionTypeUpgradedGiftPurchase": return ("购买升级礼物", "gift")
        case "starTransactionTypeUpgradedGiftSale": return ("出售升级礼物", "gift")
        case "starTransactionTypeChannelPaidReactionSend": return ("发送付费回应", "heart")
        case "starTransactionTypeChannelPaidReactionReceive": return ("收到付费回应", "heart")
        case "starTransactionTypeAffiliateProgramCommission": return ("联盟佣金", "person.2")
        case "starTransactionTypePaidMessageSend": return ("发送付费消息", "envelope")
        case "starTransactionTypePaidMessageReceive": return ("收到付费消息", "envelope")
        case "starTransactionTypePaidGroupCallMessageSend": return ("发送付费通话消息", "phone")
        case "starTransactionTypePaidGroupCallMessageReceive": return ("收到付费通话消息", "phone")
        case "starTransactionTypePaidGroupCallReactionSend": return ("发送付费通话回应", "phone")
        case "starTransactionTypePaidGroupCallReactionReceive": return ("收到付费通话回应", "phone")
        case "starTransactionTypeSuggestedPostPaymentSend": return ("支付推荐帖", "doc.text")
        case "starTransactionTypeSuggestedPostPaymentReceive": return ("收到推荐帖付款", "doc.text")
        case "starTransactionTypePremiumPurchase": return ("购买 Telegram Premium", "star.circle")
        default: return ("Stars 交易", "star")
        }
    }
}

/// One available gift (TDLib availableGift) shown in the Stars screen's 礼物 list.
struct StarGiftItem: Identifiable, Equatable {
    let id: Int64
    let starCount: Int64
    let title: String
    let resaleCount: Int
    let minResaleStarCount: Int64
    /// TDLib gift.auction_info.id；非空表示此礼物经拍卖出售（入口跳拍卖详情）。
    let auctionID: String
    let sticker: StickerItem?

    static func from(_ raw: [String: Any]) -> StarGiftItem? {
        let gift = raw.object("gift")
        let id = gift.int64("id")
        guard id != 0 else { return nil }
        return StarGiftItem(id: id, starCount: gift.int64("star_count"),
                            title: raw.string("title"), resaleCount: raw.int("resale_count"),
                            minResaleStarCount: gift.int64("min_resale_star_count"),
                            auctionID: gift.object("auction_info").string("id"), sticker: nil)
    }
}

/// Telegram Stars: balance, purchase options, gifts and transaction history.
struct StarsView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Telegram Stars")
            ScrollView {
                LazyVStack(spacing: 0) {
                    summaryContent.padding(.bottom, 10)
                    if store.starTransactions.isEmpty && !store.starTransactionsLoading {
                        Text("暂无交易记录")
                            .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 28)
                            .background(WeUIStyle.surface)
                    }
                    ForEach(store.starTransactions) { transaction in
                        transactionRow(transaction).background(WeUIStyle.surface)
                    }
                    if store.starTransactionsLoading {
                        ProgressView().padding(.vertical, 16).frame(maxWidth: .infinity).background(WeUIStyle.surface)
                    } else if !store.starTransactionsNextOffset.isEmpty {
                        Button("加载更多") { store.loadMoreStarTransactions() }
                            .font(.system(size: 14)).foregroundStyle(WeColors.green)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity).background(WeUIStyle.surface)
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.loadStars()
            store.loadAvailableGifts()
            store.loadExpiringStarSubscriptions()
        }
        .refreshable {
            store.loadStars(force: true)
            store.loadAvailableGifts(force: true)
        }
    }

    private var summaryContent: some View {
        VStack(spacing: 10) {
            balanceCard
            if !store.starPaymentOptions.isEmpty {
                WeChatSectionHeader(title: "购买 Stars")
                VStack(spacing: 0) {
                    ForEach(store.starPaymentOptions) { option in
                        paymentRow(option)
                    }
                }
                .background(WeUIStyle.surface)
            }
            if !store.availableGifts.isEmpty {
                WeChatSectionHeader(title: "礼物")
                VStack(spacing: 0) {
                    ForEach(store.availableGifts) { gift in
                        giftRow(gift)
                    }
                }
                .background(WeUIStyle.surface)
            }
            WeChatSectionHeader(title: "订阅")
            NavigationLink(destination: StarSubscriptionsView(store: store)) {
                DiscoverRow(symbol: "arrow.triangle.2.circlepath",
                            title: "订阅管理",
                            tint: .blue,
                            detail: store.expiringStarSubscriptionCount > 0
                                ? "\(store.expiringStarSubscriptionCount) 个订阅即将到期"
                                : "Stars 订阅的续期与状态")
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeUIStyle.surface)
            WeChatSectionHeader(title: "交易记录")
        }
    }

    private var balanceCard: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(WeColors.green.opacity(0.14)).frame(width: 74, height: 74)
                Image(systemName: "star.fill")
                    .font(.system(size: 40)).foregroundStyle(WeColors.green)
            }
            Text(StarTransactionItem.grouped(store.starBalance))
                .font(.system(size: 34, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
            Text("Stars 余额").font(.system(size: 14)).foregroundStyle(WeColors.secondary)
            if let request = store.starsRequest, request.starCount > 0 {
                Text("需要 \(StarTransactionItem.grouped(request.starCount)) 个 Stars")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(WeColors.green)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(WeColors.green.opacity(0.12), in: Capsule())
            }
            Text("Stars 可用于购买礼物、付费内容与频道订阅。购买通过 Telegram 的网页支付完成。")
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(WeUIStyle.surface)
    }

    private func paymentRow(_ option: StarPaymentOptionItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "star.fill")
                .font(.system(size: 16)).foregroundStyle(WeColors.green)
                .frame(width: 30, height: 30)
                .background(WeColors.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(StarTransactionItem.grouped(option.starCount)) 个 Stars")
                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                if option.isAdditional {
                    Text("追加购买").font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
            }
            Spacer(minLength: 6)
            Text(option.priceText).font(.system(size: 15, weight: .medium)).foregroundStyle(WeColors.green)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .contentShape(Rectangle())
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 58)
        }
        .onTapGesture { store.openStarPurchase(option) }
    }

    @ViewBuilder
    private func giftRow(_ gift: StarGiftItem) -> some View {
        let row = HStack(spacing: 12) {
            if let path = store.giftStickerPath(gift) {
                StickerMedia(path: path, thumbnailPath: nil, format: .webp, fallback: "🎁",
                             displaySize: 40, playback: .still)
                    .frame(width: 40, height: 40)
            } else {
                RoundedRectangle(cornerRadius: 8).fill(WeColors.canvas)
                    .frame(width: 40, height: 40)
                    .overlay { Text("🎁").font(.system(size: 20)) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(gift.title.isEmpty ? "礼物" : gift.title)
                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                if gift.resaleCount > 0 {
                    Text("可转售 · 最低 \(StarTransactionItem.grouped(gift.minResaleStarCount)) Stars")
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
            }
            Spacer(minLength: 6)
            HStack(spacing: 3) {
                Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(WeColors.green)
                Text(StarTransactionItem.grouped(gift.starCount))
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 68)
        }
        // 拍卖礼物进拍卖详情；否则可转售礼物进转售市场；其余仅展示。
        if !gift.auctionID.isEmpty {
            NavigationLink(destination: GiftAuctionView(store: store, auctionID: gift.auctionID,
                                                        giftID: gift.id, title: gift.title)) {
                row
            }
            .buttonStyle(WeUICellButtonStyle())
        } else if gift.resaleCount > 0 {
            NavigationLink(destination: GiftResaleMarketView(store: store, gift: gift)) {
                row
            }
            .buttonStyle(WeUICellButtonStyle())
        } else {
            row
        }
    }

    private func transactionRow(_ transaction: StarTransactionItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: transaction.symbol)
                .font(.system(size: 16)).foregroundStyle(WeColors.secondary)
                .frame(width: 30, height: 30)
                .background(WeColors.canvas, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(transaction.date.weChatTime).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                    if transaction.isRefund {
                        Text("已退款").font(.system(size: 11)).foregroundStyle(.orange)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }
            }
            Spacer(minLength: 6)
            Text(transaction.amountText)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(transaction.isIncome ? WeColors.green : WeUIStyle.primaryText)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 58)
        }
    }
}
