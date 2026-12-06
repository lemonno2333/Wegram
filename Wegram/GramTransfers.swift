import SwiftUI

/// TDLib messageTonWalletTransfer.amount is signed nano-Gram, not Gram cents.
struct GramTransferItem: Hashable {
    let amount: Int64
    let transactionID: String
    let peerAddress: String
    let comment: String
    let isCommentEncrypted: Bool

    init(_ content: [String: Any]) {
        amount = content.int64("amount")
        transactionID = content.string("transaction_id")
        peerAddress = content.string("peer_address")
        comment = content.string("comment")
        isCommentEncrypted = content.bool("is_comment_encrypted")
    }

    var isOutgoing: Bool { amount < 0 }
    var isPending: Bool { transactionID.isEmpty }
    var amountText: String { Self.formatAmount(amount) }
    var cardStatus: String { isPending ? "转账处理中" : "已被接收" }
    var visibleComment: String? {
        // Ciphertext must never be displayed as a human-readable payment note.
        if isCommentEncrypted { return "加密备注" }
        return comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : comment
    }

    static func formatAmount(_ amount: Int64) -> String {
        // Integer arithmetic preserves all nine decimals, including Int64.min.
        let magnitude = amount.magnitude
        let fraction = String(magnitude % 1_000_000_000)
        var decimals = String(repeating: "0", count: 9 - fraction.count) + fraction
        while decimals.count > 2 && decimals.last == "0" { decimals.removeLast() }
        return "\(magnitude / 1_000_000_000).\(decimals)"
    }
}

struct GramTransferReceipt: Equatable {
    let date: Date?
    let failed: Bool
    let fee: Int64

    init?(_ raw: [String: Any], transactionID: String) {
        guard raw.string("@type") == "tonWalletTransaction", raw.string("id") == transactionID,
              ["tonWalletTransactionStateSucceeded", "tonWalletTransactionStateFailed"]
                .contains(raw.object("state").string("@type")) else { return nil }
        date = raw.int("date") > 0 ? Date(timeIntervalSince1970: TimeInterval(raw.int("date"))) : nil
        failed = raw.object("state").string("@type") == "tonWalletTransactionStateFailed"
        fee = raw.int64("fee_amount")
    }
}


struct GramTransferBubble: View {
    let transfer: GramTransferItem
    let outgoing: Bool
    let width: CGFloat
    let onTap: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title3) private var amountSize = 18.0
    @ScaledMetric(relativeTo: .subheadline) private var statusSize = 13.0

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 11) {
                    Image(transfer.isPending ? "WeChatTransferPending" : "WeChatTransferReceived")
                        .resizable().scaledToFit().frame(width: 40, height: 40)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(transfer.amountText + (typeSize.isAccessibilitySize ? "\nGram" : " Gram"))
                            .font(.system(size: amountSize, weight: .medium))
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.3 : 0.55)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(transfer.cardStatus).font(.system(size: statusSize))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                }
                .padding(.horizontal, 12).padding(.vertical, 12)
                Rectangle().fill(.white.opacity(0.15)).frame(height: 0.5)
                Text("Gram 转账").font(.caption)
                    .padding(.horizontal, 10).padding(.vertical, 4)
            }
            .foregroundStyle(contrast == .increased ? WeUIStyle.dynamic(light: Color(red: 0.35, green: 0.22, blue: 0.1), dark: .white) : .white)
            .frame(width: width, alignment: .leading)
            .background(BubbleShape(outgoing: outgoing, captionAbove: false).fill(WeUIStyle.transferReceived))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Gram 转账，\(transfer.amountText) Gram，\(transfer.cardStatus)")
        .accessibilityHint("查看转账详情")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onTap)
        .accessibilityIdentifier("gram-transfer-card")
    }
}

struct GramTransferDetailView: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    let initialTransfer: GramTransferItem
    @State private var receipt: GramTransferReceipt?
    @State private var loading = false
    @State private var showBill = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize = 46.0

    private var transfer: GramTransferItem {
        store.message(message.id, in: message.chatID)?.gramTransfer ?? initialTransfer
    }

    private var status: String {
        if receipt?.failed == true { return "转账未成功" }
        if transfer.isPending { return "转账处理中" }
        if message.isForwarded { return "转账已完成" }
        return transfer.isOutgoing ? "对方已收款" : "你已收款，资金已存入 Gram 钱包"
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                HStack {
                    Button { dismiss() } label: {
                        Image("WeChatBackOutline").resizable().scaledToFit()
                            .frame(width: 24, height: 24)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain).accessibilityLabel("返回")
                    Spacer()
                }.padding(.horizontal, 10).background(InteractivePopGesture())
                ScrollView {
                    VStack(spacing: 0) {
                        summary
                            .padding(.top, min(60, geometry.size.height * 0.075))
                        VStack(spacing: 10) {
                            if let note = transfer.visibleComment {
                                detailRow("转账说明", value: note)
                            }
                            detailRow("转账时间", value: Self.dateText(message.date))
                            if !transfer.isPending, receipt?.failed != true {
                                detailRow("收款时间", value: receipt?.date.map(Self.dateText) ?? (loading ? "查询中…" : "暂未获取"))
                            }
                        }
                        .padding(.top, 16)
                        .overlay(alignment: .top) { WeChatSeparator(inset: 0) }
                        .padding(.top, 28)
                        if !transfer.isPending, !loading, receipt == nil {
                            Button("重新查询收款时间", action: loadReceipt)
                                .font(.footnote).foregroundStyle(WeUIStyle.link)
                                .frame(minHeight: 44).padding(.top, 4)
                        }
                        Spacer(minLength: 60)
                        Button("账单详情") { showBill = true }
                            .font(.body.weight(.semibold)).foregroundStyle(WeUIStyle.link)
                            .frame(minHeight: 44).padding(.bottom, 32)
                    }
                    .padding(.horizontal, 30)
                    .frame(minHeight: max(0, geometry.size.height - 44))
                }
            }
        }
        .background(WeUIStyle.surface.ignoresSafeArea())
        .foregroundStyle(WeUIStyle.primaryText)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .task(id: transfer.transactionID) { receipt = nil; loading = false; loadReceipt() }
        .sheet(isPresented: $showBill) { billSheet }
        .accessibilityIdentifier("gram-transfer-detail")
    }

    private var summary: some View {
        VStack(spacing: 0) {
            Group {
                if receipt?.failed == true {
                    Image("WeChatMessageSendFail").resizable().scaledToFit()
                        .frame(width: 50, height: 50)
                } else if transfer.isPending {
                    Image("WeChatTransferWaiting").resizable().scaledToFit()
                        .frame(width: 60, height: 60)
                } else {
                    // Original WeChat payment SVG has an even-odd cutout for the check.
                    Image("WeChatTransferSuccess").resizable().scaledToFit()
                        .frame(width: 60, height: 60)
                        .background(Circle().fill(.white).padding(5))
                }
            }
            .accessibilityHidden(true)
            Text(status).font(.body.weight(.semibold))
                .multilineTextAlignment(.center).padding(.top, 36)
            Text(transfer.amountText)
                .font(.system(size: amountSize, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.35)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
                .accessibilityLabel("\(transfer.amountText) Gram")
            Text("Gram").font(.title3.weight(.medium)).padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
    }

    private func detailRow(_ title: String, value: String) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            Text(title).foregroundStyle(WeUIStyle.secondaryText).fixedSize()
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(value)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("gram-transfer-row-\(title)")
    }

    private var billSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    detailRow("转账金额", value: "\(transfer.amountText) Gram")
                    detailRow("交易状态", value: status)
                    detailRow("交易编号", value: transfer.transactionID.isEmpty ? "尚未生成" : transfer.transactionID)
                    if !transfer.peerAddress.isEmpty { detailRow("对方地址", value: transfer.peerAddress) }
                    if let receipt { detailRow("手续费", value: "\(GramTransferItem.formatAmount(receipt.fee)) Gram") }
                }.padding(24)
            }
            .background(WeUIStyle.surface).navigationTitle("账单详情").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showBill = false } } }
        }
    }

    private func loadReceipt() {
        guard !transfer.isPending, !loading else { return }
        loading = true
        let transactionID = transfer.transactionID
        store.loadGramTransferReceipt(transactionID) { result in
            guard transfer.transactionID == transactionID else { return }
            receipt = result; loading = false
        }
    }

    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy年MM月dd日 HH:mm:ss"
        return formatter.string(from: date)
    }
}
