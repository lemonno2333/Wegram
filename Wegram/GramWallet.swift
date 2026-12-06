import SwiftUI

/// TDLib wallet state uses nano-Gram; the option rate is USD per one million GRAM.
struct GramWalletState: Equatable {
    let amount: Int64
    let address: String
    let isBeingCreated: Bool

    init?(_ raw: [String: Any]) {
        guard raw.string("@type") == "tonWalletState" else { return nil }
        let value: Int64?
        if let text = raw["gram_amount"] as? String { value = Int64(text) }
        else if let number = raw["gram_amount"] as? NSNumber,
                CFGetTypeID(number) != CFBooleanGetTypeID() {
            value = Int64(number.stringValue)
        } else { value = nil }
        guard let value, value >= 0 else { return nil }
        amount = value
        address = raw.string("address")
        isBeingCreated = raw.bool("is_being_created")
    }

    var amountText: String { "\(GramTransferItem.formatAmount(amount)) GRAM" }
    // Match Telegram-iOS WalletReceiveScreen, not a profile QR or a wallet-bot link.
    var receiveLink: String? {
        guard !isBeingCreated, !address.isEmpty else { return nil }
        return "ton://transfer/\(address)"
    }

    static func usdText(amount: Int64, millionGramRate: Int64) -> String? {
        guard amount >= 0, millionGramRate > 0 else { return nil }
        let value = Decimal(amount) * Decimal(millionGramRate) / Decimal(1_000_000_000_000_000 as Int64)
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.currencySymbol = "$"
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: value as NSDecimalNumber)
    }
}

struct GramWalletView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            WalletHeader(title: "钱包") { GramWalletHistoryView(store: store) }
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 0) {
                        NavigationLink(destination: WalletBalanceView(store: store, isStars: false)) {
                            WeChatSettingRow(asset: "WeChatWalletBalance", title: "零钱",
                                             detail: store.gramWallet?.amountText ?? "未加载",
                                             detailColor: WeUIStyle.primaryText)
                        }.accessibilityIdentifier("wallet.gram")
                        NavigationLink(destination: WalletBalanceView(store: store, isStars: true)) {
                            WeChatSettingRow(asset: "WeChatStarOutline", assetTint: .orange, title: "Telegram Stars",
                                             detail: store.starBalanceLoaded ? StarTransactionItem.grouped(store.starBalance) : "未加载",
                                             detailColor: WeUIStyle.primaryText,
                                             showsSeparator: false)
                        }.accessibilityIdentifier("wallet.stars")
                    }
                    VStack(spacing: 0) {
                        NavigationLink(destination: GramReceiveView(store: store)) {
                            WeChatSettingRow(asset: "WeChatReceivePay", assetTint: WeColors.green, title: "收付款")
                        }
                        NavigationLink(destination: StarSubscriptionsView(store: store)) {
                            WeChatSettingRow(asset: "WeChatWalletSubscriptions", assetTint: .blue,
                                             title: "Stars 订阅", showsSeparator: false)
                        }
                    }
                    GramWalletStatus(store: store)
                    StarsWalletStatus(store: store)
                }.padding(.bottom, 24)
            }.background(WeColors.canvas)
        }
        .buttonStyle(WeUICellButtonStyle())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { store.loadGramWallet(); store.loadStars(force: true) }
        .accessibilityIdentifier("wallet.home")
    }
}

private struct WalletHeader<Destination: View>: View {
    let title: String
    var actionTitle = "账单"
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        PageHeader(title: title, backgroundColor: title.isEmpty ? WeUIStyle.surface : WeColors.canvas)
            .overlay(alignment: .trailing) {
                NavigationLink(destination: destination()) {
                    Text(actionTitle).font(.body).foregroundStyle(WeUIStyle.primaryText)
                        .frame(minWidth: 44, minHeight: 44)
                }.padding(.trailing, 16)
            }
    }
}

private struct GramWalletStatus: View {
    @Bindable var store: TelegramStore
    var body: some View {
        VStack(spacing: 8) {
            if store.gramWalletLoading { ProgressView("正在更新钱包…").font(.footnote) }
            if let error = store.gramWalletError {
                Text(error).font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                if store.gramWallet != nil { Text("当前显示上次获取的余额").font(.caption).foregroundStyle(WeUIStyle.secondaryText) }
                Button("重试") { store.loadGramWallet() }.frame(minHeight: 44).foregroundStyle(WeUIStyle.link)
            }
        }.multilineTextAlignment(.center).padding(.horizontal, 20)
    }
}

private struct StarsWalletStatus: View {
    @Bindable var store: TelegramStore
    var body: some View {
        VStack(spacing: 8) {
            if store.starsLoading { ProgressView("正在更新 Stars…").font(.footnote) }
            if let error = store.starBalanceError {
                Text(error).font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                if store.starBalanceLoaded {
                    Text("当前显示上次获取的余额").font(.caption).foregroundStyle(WeUIStyle.secondaryText)
                }
                Button("重试") { store.loadStars(force: true) }
                    .frame(minHeight: 44).foregroundStyle(WeUIStyle.link)
            }
        }.multilineTextAlignment(.center).padding(.horizontal, 20)
    }
}

struct WalletBalanceView: View {
    @Bindable var store: TelegramStore
    let isStars: Bool
    @State private var showWithdrawalInfo = false
    @State private var showHelp = false
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize = 48

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                WalletHeader(title: "", actionTitle: isStars ? "Stars 明细" : "零钱明细") {
                    if isStars { StarsView(store: store) }
                    else { GramWalletHistoryView(store: store) }
                }
                ScrollView {
                    VStack(spacing: 0) {
                        Image(isStars ? "WeChatWalletStar" : "WeChatWalletBalance")
                            .resizable().scaledToFit().frame(width: 64, height: 64)
                            .foregroundStyle(Color.orange)
                            .accessibilityHidden(true).padding(.top, 48)
                        Text(isStars ? "我的 Stars" : "我的零钱")
                            .font(.title3.weight(.semibold)).padding(.top, 36)
                        Text(isStars ? (store.starBalanceLoaded ? "\(StarTransactionItem.grouped(store.starBalance)) Stars" : "未加载")
                             : (store.gramWallet?.amountText ?? "未加载"))
                            .font(.system(size: amountSize, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.3)
                            .padding(.top, 16).padding(.horizontal, 24)
                            .accessibilityIdentifier("wallet.balance")
                        if isStars {
                            StarsWalletStatus(store: store).padding(.top, 12)
                        } else {
                            Text(store.gramWalletUSDText ?? "美元估值暂不可用")
                                .font(.subheadline).foregroundStyle(WeUIStyle.secondaryText)
                                .padding(.top, 8).accessibilityIdentifier("wallet.usd")
                            GramWalletStatus(store: store).padding(.top, 12)
                        }
                        Spacer(minLength: 100)
                        VStack(spacing: 16) {
                            if isStars {
                                NavigationLink(destination: StarsView(store: store)) { actionLabel("充值", primary: true) }
                                NavigationLink(destination: StarSubscriptionsView(store: store)) { actionLabel("管理订阅", primary: false) }
                            } else {
                                NavigationLink(destination: GramReceiveView(store: store)) { actionLabel("充值", primary: true) }
                                Button { showWithdrawalInfo = true } label: { actionLabel("提现", primary: false) }
                            }
                        }.frame(maxWidth: 208)
                        Button("常见问题") { showHelp = true }
                            .font(.body.weight(.semibold)).foregroundStyle(WeUIStyle.link)
                            .frame(minHeight: 44).padding(.top, 60).padding(.bottom, 42)
                    }
                    .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - 44))
                }
            }
        }
        .background(WeUIStyle.surface.ignoresSafeArea())
        .foregroundStyle(WeUIStyle.primaryText)
        .buttonStyle(.plain)
        .toolbar(.hidden, for: .navigationBar).toolbar(.hidden, for: .tabBar)
        .onAppear { if isStars { store.loadStars(force: true) } else { store.loadGramWallet() } }
        .alert("在 Telegram 中提现", isPresented: $showWithdrawalInfo) {
            Button("知道了", role: .cancel) {}
        } message: { Text("请在 Telegram 官方客户端的钱包中完成转出。Wegram 当前仅提供余额、收款码和账单查询，不会发起转账或索取钱包密钥。") }
        .alert("常见问题", isPresented: $showHelp) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(isStars ? "Stars 可用于礼物、付费内容与订阅。个人购买的 Stars 不提供提现；充值和交易记录可在 Stars 明细中查看。"
                 : "余额来自当前 Telegram 账号的钱包。美元金额按 Telegram 提供的汇率估算，不代表实际成交金额。充值请使用收款码，务必确认网络和地址。")
        }
    }

    private func actionLabel(_ title: String, primary: Bool) -> some View {
        Text(title).font(.title3.weight(.semibold))
            .foregroundStyle(primary ? .white : WeUIStyle.primaryText)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(primary ? WeColors.green : WeUIStyle.subtleFill(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct GramReceiveView: View {
    @Bindable var store: TelegramStore
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "收付款")
            ScrollView {
                VStack(spacing: 24) {
                    Text("接收 GRAM").font(.title2.weight(.semibold))
                    if store.isPreview {
                        Text("演示数据 · 不可用于转账").font(.footnote).foregroundStyle(.orange)
                    }
                    if !store.gramWalletLoading, store.gramWalletError == nil,
                       let wallet = store.gramWallet, let link = wallet.receiveLink {
                        QRCodeView(text: link, label: "GRAM 收款二维码")
                            .frame(maxWidth: 240).padding(20).background(.white)
                            .accessibilityIdentifier("wallet.receive-qr")
                        Text(wallet.address).font(.footnote.monospaced()).textSelection(.enabled)
                            .multilineTextAlignment(.center).accessibilityIdentifier("wallet.address")
                        Button(copied ? "已复制地址" : "复制收款地址") {
                            UIPasteboard.general.string = wallet.address; copied = true
                        }.foregroundStyle(WeUIStyle.link).frame(minHeight: 44)
                        Text("仅用于接收 TON 网络的 GRAM，请核对地址后再转账。")
                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).multilineTextAlignment(.center)
                    } else if !store.gramWalletLoading && store.gramWalletError == nil {
                        Text(store.gramWallet?.isBeingCreated == true ? "钱包正在创建，请稍后刷新" : "暂无收款地址，请先在 Telegram 官方客户端开通钱包")
                            .font(.body).foregroundStyle(WeUIStyle.secondaryText).multilineTextAlignment(.center)
                        Button("刷新") { store.loadGramWallet() }.frame(minHeight: 44)
                    }
                    GramWalletStatus(store: store)
                }.padding(.horizontal, 32).padding(.vertical, 40).frame(maxWidth: .infinity)
            }
        }
        .background(WeUIStyle.surface.ignoresSafeArea())
        .foregroundStyle(WeUIStyle.primaryText)
        .toolbar(.hidden, for: .navigationBar).toolbar(.hidden, for: .tabBar)
        .onAppear { copied = false; store.loadGramWallet() }
        .onChange(of: store.gramWallet?.address) { _, _ in copied = false }
    }
}

private struct GramWalletHistoryView: View {
    @Bindable var store: TelegramStore
    @State private var transactions: [[String: Any]] = []
    @State private var nextOffset = ""
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "零钱明细")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(transactions.indices, id: \.self) { index in
                        let transaction = transactions[index]
                        let type = transaction.object("type")
                        let amount = type.int64("amount")
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(type["amount"] == nil ? "钱包交易" : (amount < 0 ? "转出" : "收入")).font(.body)
                                Text(Date(timeIntervalSince1970: TimeInterval(transaction.int("date"))), style: .date)
                                    .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                                if transaction.object("state").string("@type") == "tonWalletTransactionStateFailed" {
                                    Text("交易失败").font(.footnote).foregroundStyle(.red)
                                }
                            }
                            Spacer()
                            if type["amount"] != nil {
                                Text("\(amount < 0 ? "−" : "+")\(GramTransferItem.formatAmount(amount)) GRAM")
                                    .font(.body.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                            }
                        }.padding(16).background(WeUIStyle.surface)
                        WeChatSeparator(inset: 16)
                    }
                    if loading { ProgressView().padding(24) }
                    else if let error {
                        Text(error).foregroundStyle(WeUIStyle.secondaryText).padding()
                        Button("重试") { load(reset: transactions.isEmpty) }.frame(minHeight: 44)
                    } else if transactions.isEmpty {
                        Text("暂无交易记录").foregroundStyle(WeUIStyle.secondaryText).padding(32)
                    } else if !nextOffset.isEmpty {
                        Button("加载更多") { load(reset: false) }.frame(minHeight: 44)
                    }
                }
            }
        }
        .background(WeColors.canvas).toolbar(.hidden, for: .navigationBar)
        .onAppear { load(reset: true) }
    }

    private func load(reset: Bool) {
        guard !loading else { return }
        loading = true; error = nil
        store.loadGramWalletTransactions(offset: reset ? "" : nextOffset) { raw in
            loading = false
            guard raw.string("@type") == "tonWalletTransactions" else { error = "账单加载失败，请重试"; return }
            let page = raw.array("transactions").compactMap { $0 as? [String: Any] }
            if reset { transactions = page }
            else {
                let ids = Set(transactions.map { $0.string("id") })
                transactions += page.filter { !ids.contains($0.string("id")) }
            }
            nextOffset = raw.string("next_offset")
        }
    }
}
