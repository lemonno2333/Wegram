import SwiftUI

// MARK: - Models

/// TDLib messageInvoice 的账单数据（气泡卡片与支付表单共用）。
struct InvoiceItem: Hashable {
    var title = ""
    var description = ""
    var currency = ""
    var totalAmount: Int64 = 0
    var isTest = false
    var needShipping = false
    /// 非零表示已完成支付并有回执消息。
    var receiptMessageID: Int64 = 0
    var photoFileID: Int64 = 0
    var photoPath: String?

    var isPaid: Bool { receiptMessageID != 0 }

    /// Telegram 金额以 currency 的最小单位计（USD×100 等）。
    var priceText: String {
        Self.format(amount: totalAmount, currency: currency)
    }

    static func format(amount: Int64, currency: String) -> String {
        let multiplier: Double = ["TON", "XTR"].contains(currency) ? 1 : 100
        let value = Double(amount) / multiplier
        let symbol = currencySymbol(currency)
        return String(format: "%@%.2f", symbol, value)
    }

    private static func currencySymbol(_ code: String) -> String {
        switch code {
        case "USD": return "$"
        case "EUR": return "€"
        case "CNY", "RMB": return "¥"
        case "GBP": return "£"
        case "RUB": return "₽"
        case "TON": return "TON "
        case "XTR": return "★"
        default: return code + " "
        }
    }
}

/// 解析后的 paymentForm（Bot 支付表单页使用）。
struct BotPaymentFormData: Equatable {
    var formID: Int64 = 0
    var title = ""
    var productDescription = ""
    var currency = ""
    var priceParts: [(label: String, amount: Int64)] = []
    var totalAmount: Int64 = 0
    var isStars = false
    var starCount: Int64 = 0
    var providerWebURL: String?
    var needName = false
    var needPhone = false
    var needEmail = false
    var needShipping = false
    var termsURL: String = ""
    var savedCredentialsTitle: String?
    var savedCredentialsID: String = ""

    static func == (lhs: BotPaymentFormData, rhs: BotPaymentFormData) -> Bool {
        lhs.formID == rhs.formID && lhs.totalAmount == rhs.totalAmount
            && lhs.isStars == rhs.isStars && lhs.savedCredentialsID == rhs.savedCredentialsID
    }
}

struct ShippingOptionItem: Identifiable, Equatable {
    let id: String
    let title: String
    let amount: Int64
}

struct BotPaymentKey: Equatable, Identifiable {
    let chatID: Int64
    let messageID: Int64
    var id: String { "\(chatID):\(messageID)" }
}

// MARK: - Payment sheet

/// WeChat 式支付表单：商品卡、价格明细、按需订单信息（姓名/电话/邮箱/地址 → 配送选项）、
/// 支付方式（Stars 余额／已保存凭据／支付提供方网页）。不收集新卡号——
/// 新卡支付一律走提供方网页或官方客户端。
struct BotPaymentSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let messageID: Int64
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var phone = ""
    @State private var email = ""
    @State private var address = ""
    @State private var shippingOptions: [ShippingOptionItem]?
    @State private var selectedShippingID = ""
    @State private var error: String?
    @State private var infoValidated = false

    private var data: BotPaymentFormData? { store.botPaymentFormData }
    private var needOrderInfo: Bool {
        guard let data else { return false }
        return data.needName || data.needPhone || data.needEmail || data.needShipping
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "支付", leadingTitle: "关闭") { dismiss() }
            ScrollView {
                VStack(spacing: 12) {
                    if let error {
                        Text(error).font(.system(size: 13)).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if let data {
                        productCard(data)
                        if needOrderInfo && !infoValidated { orderInfoForm(data) }
                        if let shippingOptions, !shippingOptions.isEmpty, !infoValidated || selectedShippingID.isEmpty {
                            shippingSection(shippingOptions)
                        }
                        paymentSection(data)
                    } else if let error = store.botPaymentError {
                        EmptyState(text: error)
                    } else {
                        ProgressView().padding(.top, 60)
                    }
                }
                .padding(16)
            }
            .background(WeColors.canvas)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { store.loadBotPaymentForm(chatID: chatID, messageID: messageID) }
    }

    private func productCard(_ data: BotPaymentFormData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 20)).foregroundStyle(WeColors.green)
                    .frame(width: 44, height: 44)
                    .background(WeColors.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text(data.title.isEmpty ? "商品" : data.title)
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
                    if !data.productDescription.isEmpty {
                        Text(data.productDescription).font(.system(size: 12))
                            .foregroundStyle(WeColors.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            ForEach(data.priceParts, id: \.label) { part in
                HStack {
                    Text(part.label).font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                    Spacer(minLength: 12)
                    Text(InvoiceItem.format(amount: part.amount, currency: data.currency))
                        .font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText)
                }
            }
            HStack {
                Text("合计").font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 12)
                Text(data.isStars
                     ? "\(StarTransactionItem.grouped(data.starCount)) Stars"
                     : InvoiceItem.format(amount: data.totalAmount, currency: data.currency))
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeColors.green)
            }
            if !data.termsURL.isEmpty {
                Button("查看服务条款") {
                    if let url = URL(string: data.termsURL) {
                        store.browserRequest = BrowserRequest(url: url, title: "服务条款")
                    }
                }
                .font(.system(size: 13)).foregroundStyle(WeColors.green)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func orderInfoForm(_ data: BotPaymentFormData) -> some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "订单信息")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.top, 12)
            if data.needName { WeChatFormField(title: "姓名", prompt: "收货人姓名", text: $name) }
            if data.needPhone { WeChatFormField(title: "电话", prompt: "联系电话", text: $phone) }
            if data.needEmail { WeChatFormField(title: "邮箱", prompt: "电子邮箱", text: $email) }
            if data.needShipping { WeChatFormField(title: "地址", prompt: "收货地址", text: $address, multiline: true) }
            Button {
                store.validateBotOrderInfo(name: name, phone: phone, email: email, address: address) { options, failure in
                    if let failure {
                        error = failure
                    } else {
                        shippingOptions = options ?? []
                        infoValidated = true
                    }
                }
            } label: {
                Text("校验订单信息")
                    .font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(WeColors.green, in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(14)
        }
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func shippingSection(_ options: [ShippingOptionItem]) -> some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "配送方式")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.top, 12)
            ForEach(options) { option in
                Button {
                    selectedShippingID = option.id
                } label: {
                    HStack {
                        Text(option.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 12)
                        Text(InvoiceItem.format(amount: option.amount, currency: data?.currency ?? ""))
                            .font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                        Image(systemName: selectedShippingID == option.id ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selectedShippingID == option.id ? WeColors.green : WeUIStyle.tertiaryText)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 48)
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 10)
        }
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func paymentSection(_ data: BotPaymentFormData) -> some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "支付方式")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.top, 12)
            // Stars 余额支付
            if data.isStars {
                payRow(icon: "star.fill", tint: WeColors.green,
                       title: "Telegram Stars 余额",
                       subtitle: "\(StarTransactionItem.grouped(data.starCount)) Stars",
                       enabled: !needOrderInfo || infoValidated) {
                    pay(savedCredentials: false)
                }
            }
            // 已保存的支付凭据
            if let savedTitle = data.savedCredentialsTitle, !data.isStars {
                WeChatSeparator(inset: 14)
                payRow(icon: "creditcard.fill", tint: .blue,
                       title: savedTitle,
                       subtitle: "已保存的支付方式",
                       enabled: !needOrderInfo || infoValidated) {
                    pay(savedCredentials: true)
                }
            }
            // 支付提供方网页（paymentProviderOther）
            if let webURL = data.providerWebURL, let url = URL(string: webURL) {
                WeChatSeparator(inset: 14)
                payRow(icon: "safari", tint: .orange,
                       title: "在支付页面完成",
                       subtitle: url.host ?? "",
                       enabled: true) {
                    store.browserRequest = BrowserRequest(url: url, title: "支付")
                    dismiss()
                }
            }
            if !data.isStars && data.savedCredentialsTitle == nil && data.providerWebURL == nil {
                // 无安全支付通道（如 Stripe 原生）：指向官方客户端。
                WeChatSeparator(inset: 14)
                payRow(icon: "exclamationmark.shield", tint: WeColors.secondary,
                       title: "此账单需要原生支付通道",
                       subtitle: "Wegram 不收集卡号，请使用官方客户端支付",
                       enabled: true) {
                    store.showPurchaseHint(for: "此账单的支付")
                }
            }
            Text("Wegram 不收集新卡号；新增支付方式请在支付页面或官方客户端完成。")
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func payRow(icon: String, tint: Color, title: String, subtitle: String,
                        enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            guard enabled, !(needOrderInfo && !infoValidated) else {
                error = "请先填写并校验订单信息"; return
            }
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16)).foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if store.botPaymentWorking { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 14).frame(minHeight: 56)
        }
        .buttonStyle(.plain)
        .disabled(store.botPaymentWorking)
    }

    private func pay(savedCredentials: Bool) {
        store.submitBotPayment(savedCredentials: savedCredentials) { failure in
            if let failure {
                error = failure
            } else {
                store.showToast("支付已提交")
                dismiss()
            }
        }
    }
}
