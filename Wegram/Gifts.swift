import SwiftUI

// MARK: - Models

/// A gift received by the current user or an owned chat (TDLib receivedGift). The gift
/// payload keeps whichever variant TDLib sent: a regular gift (upgradeable) or an
/// upgraded collectible with model/symbol/backdrop details.
struct ReceivedGiftItem: Identifiable {
    enum Payload {
        case regular(GiftBaseInfo)
        case upgraded(UpgradedGiftInfo)

        init(_ sentGift: [String: Any]) {
            switch sentGift.string("@type") {
            case "sentGiftUpgraded":
                self = .upgraded(UpgradedGiftInfo(sentGift.object("gift")))
            default:
                self = .regular(GiftBaseInfo(sentGift.object("gift")))
            }
        }

        var isUpgraded: Bool {
            if case .upgraded = self { return true }
            return false
        }
    }

    var receivedGiftID: String
    var senderUserID: Int64
    var senderChatID: Int64
    var receiverUserID: Int64
    var receiverChatID: Int64
    var text: String
    var uniqueNumber: Int32
    var isPrivate: Bool
    var isSaved: Bool
    var canBeUpgraded: Bool
    var canBeTransferred: Bool
    var wasRefunded: Bool
    var isPinned: Bool
    var date: Int32
    var payload: Payload
    var sellStarCount: Int64
    var prepaidUpgradeStarCount: Int64
    var transferStarCount: Int64
    var nextTransferDate: Int32
    var nextResaleDate: Int32
    /// Collections the gift belongs to (receivedGift.collection_ids).
    var collectionIDs: [Int32]

    var id: String { receivedGiftID }

    /// The regular gift's upgrade price; prepaid upgrades are free (star_count 0).
    var upgradeStarCount: Int64 {
        if case .regular(let info) = payload { return info.upgradeStarCount }
        return 0
    }

    var title: String {
        switch payload {
        case .regular(let info): return info.title.isEmpty ? "礼物" : info.title
        case .upgraded(let info): return info.title.isEmpty ? "升级礼物" : info.title
        }
    }

    var starCount: Int64 {
        if case .regular(let info) = payload { return info.starCount }
        return 0
    }

    /// Model sticker for upgraded gifts, gift sticker for regular ones.
    var sticker: StickerItem? {
        switch payload {
        case .regular(let info): return info.sticker
        case .upgraded(let info): return info.model?.sticker ?? info.symbol?.sticker
        }
    }

    var dateText: String {
        Date(timeIntervalSince1970: TimeInterval(date)).weChatTime
    }

    /// Transfer / resale open again at this date; nil when available now.
    var transferBlockedText: String? {
        guard nextTransferDate > 0 else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(nextTransferDate))
        guard date > Date() else { return nil }
        return "此礼物 \(date.weChatTime) 后才能转赠"
    }

    var modelText: String? {
        if case .upgraded(let info) = payload {
            var parts: [String] = []
            if let model = info.model, !model.name.isEmpty { parts.append(model.name) }
            if let symbol = info.symbol, !symbol.name.isEmpty { parts.append(symbol.name) }
            if let backdrop = info.backdrop, !backdrop.name.isEmpty { parts.append(backdrop.name) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
        return nil
    }
}

/// TDLib `gift` (a regular, not-yet-upgraded gift from the catalogue).
struct GiftBaseInfo {
    var id: Int64
    var title: String
    var sticker: StickerItem?
    var starCount: Int64
    var upgradeStarCount: Int64

    init(_ raw: [String: Any]) {
        id = raw.int64("id")
        title = raw.string("title")
        sticker = MessageItem.stickerItem(raw.object("sticker"))
        starCount = raw.int64("star_count")
        upgradeStarCount = raw.int64("upgrade_star_count")
    }
}

/// TDLib `upgradedGift` (a collectible gift with model/symbol/backdrop).
struct UpgradedGiftInfo {
    var id: Int64
    /// The regular gift type this collectible was upgraded from (crafting key).
    var regularGiftID: Int64
    var title: String
    /// Unique name used by sendResoldGift, e.g. "PlushPepe-1234".
    var name: String
    var number: Int32
    var model: UpgradedGiftModel?
    var symbol: UpgradedGiftSymbol?
    var backdrop: UpgradedGiftBackdrop?
    var resaleStarCount: Int64

    init(_ raw: [String: Any]) {
        id = raw.int64("id")
        regularGiftID = raw.int64("regular_gift_id")
        title = raw.string("title")
        name = raw.string("name")
        number = Int32(truncatingIfNeeded: raw.int("number"))
        model = raw.object("model").isEmpty ? nil : UpgradedGiftModel(raw.object("model"))
        symbol = raw.object("symbol").isEmpty ? nil : UpgradedGiftSymbol(raw.object("symbol"))
        backdrop = raw.object("backdrop").isEmpty ? nil : UpgradedGiftBackdrop(raw.object("backdrop"))
        resaleStarCount = raw.object("resale_parameters").int64("star_count")
    }
}

struct UpgradedGiftModel {
    var name: String
    var sticker: StickerItem?
    var rarityText: String

    init(_ raw: [String: Any]) {
        name = raw.string("name")
        sticker = MessageItem.stickerItem(raw.object("sticker"))
        switch raw.object("rarity").string("@type") {
        case "rarityUncommon": rarityText = "非普通"
        case "rarityRare": rarityText = "稀有"
        case "rarityEpic": rarityText = "史诗"
        case "rarityLegendary": rarityText = "传说"
        default: rarityText = "普通"
        }
    }
}

struct UpgradedGiftSymbol {
    var name: String
    var sticker: StickerItem?

    init(_ raw: [String: Any]) {
        name = raw.string("name")
        sticker = MessageItem.stickerItem(raw.object("sticker"))
    }
}

struct UpgradedGiftBackdrop {
    var name: String

    init(_ raw: [String: Any]) {
        name = raw.string("name")
    }
}

/// One resale-market entry (TDLib giftForResale). The listing price lives on the
/// upgraded gift's resale_parameters; received_gift_id identifies the seller's copy.
struct ResaleGiftItem: Identifiable {
    var gift: UpgradedGiftInfo
    var receivedGiftID: String

    var id: String { gift.name }
    var name: String { gift.name }
    var priceStarCount: Int64 { gift.resaleStarCount }
    var sticker: StickerItem? { gift.model?.sticker }

    static func parse(_ raw: [String: Any]) -> ResaleGiftItem {
        ResaleGiftItem(gift: UpgradedGiftInfo(raw.object("gift")),
                       receivedGiftID: raw.string("received_gift_id"))
    }
}

/// Sort orders the resale list supports (TDLib GiftForResaleOrder).
enum ResaleGiftOrder: String, CaseIterable, Identifiable {
    case price = "giftForResaleOrderPrice"
    case number = "giftForResaleOrderNumber"

    var id: String { rawValue }
    var title: String { self == .price ? "价格从低到高" : "按编号排序" }
}

/// Attribute chips for the resale list, parsed from giftsForResale counts. Selecting a
/// chip narrows the next searchGiftsForResale request through UpgradedGiftAttributeId.
struct ResaleGiftAttributes: Equatable {
    struct Option: Identifiable, Equatable {
        let id: Int64
        let name: String
        let count: Int
        let kind: Kind

        enum Kind: String {
            case model = "upgradedGiftAttributeIdModel"
            case symbol = "upgradedGiftAttributeIdSymbol"
            case backdrop = "upgradedGiftAttributeIdBackdrop"

            var requestKey: String {
                switch self {
                case .model: return "model_id"
                case .symbol: return "symbol_id"
                case .backdrop: return "backdrop_id"
                }
            }
        }
    }

    var models: [Option] = []
    var symbols: [Option] = []
    var backdrops: [Option] = []
    var selected: Set<String> = []

    var hasOptions: Bool { !models.isEmpty || !symbols.isEmpty || !backdrops.isEmpty }

    static func from(_ raw: [String: Any]) -> ResaleGiftAttributes {
        func options(_ raw: [Any], _ objectKey: String, _ kind: Option.Kind) -> [Option] {
            raw.compactMap { value in
                guard let item = value as? [String: Any] else { return nil }
                let info = item.object(objectKey)
                guard !info.isEmpty else { return nil }
                return Option(id: info.int64("id"), name: info.string("name"),
                              count: item.int("total_count"), kind: kind)
            }
        }
        return ResaleGiftAttributes(
            models: options(raw.array("models"), "model", .model),
            symbols: options(raw.array("symbols"), "symbol", .symbol),
            backdrops: options(raw.array("backdrops"), "backdrop", .backdrop))
    }

    /// Selected attribute ids as UpgradedGiftAttributeId objects for the next request.
    var requestAttributes: [[String: Any]] {
        var attributes: [[String: Any]] = []
        func append(_ option: Option) {
            attributes.append(["@type": option.kind.rawValue, option.kind.requestKey: option.id])
        }
        for option in models where selected.contains("model:\(option.id)") { append(option) }
        for option in symbols where selected.contains("symbol:\(option.id)") { append(option) }
        for option in backdrops where selected.contains("backdrop:\(option.id)") { append(option) }
        return attributes
    }
}

// MARK: - Received gifts page (profile 礼物)

/// A user's received gifts, opened from the profile page. WeChat-style paginated list;
/// rows open the gift's management page. Gift collections (self only) sit above the
/// list as the single collections entry.
struct ReceivedGiftsView: View {
    @Bindable var store: TelegramStore
    let ownerID: Int64
    let ownerName: String
    @State private var showCreateCollection = false

    private var key: String { TelegramStore.receivedGiftsKey(ownerID) }
    private var gifts: [ReceivedGiftItem] { store.receivedGifts[key] ?? [] }
    private var hasMore: Bool { !(store.receivedGiftsNextOffset[key] ?? "").isEmpty }
    private var canManage: Bool { ownerID == store.myUserID }
    private var collections: [GiftCollectionItem] { store.giftCollections[ownerID] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "礼物")
            ScrollView {
                VStack(spacing: 10) {
                    if canManage { collectionsSection }
                    if gifts.isEmpty {
                        if store.receivedGiftsLoading.contains(key) {
                            ProgressView().padding(.top, 80)
                        } else if let error = store.receivedGiftsError[key] {
                            EmptyState(text: error)
                            Button("重试") { store.loadReceivedGifts(ownerID: ownerID, force: true) }
                                .font(.system(size: 15)).foregroundStyle(WeColors.green)
                        } else {
                            EmptyState(text: "还没有收到礼物")
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(gifts) { gift in
                                NavigationLink(destination: ReceivedGiftDetailPage(store: store, gift: gift)) {
                                    GiftListRow(store: store, gift: gift)
                                }
                                .buttonStyle(WeUICellButtonStyle())
                            }
                            if store.receivedGiftsLoading.contains(key) {
                                ProgressView().padding(.vertical, 16)
                            } else if hasMore {
                                Button { store.loadMoreReceivedGifts(ownerID: ownerID) } label: {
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
        .onAppear {
            store.loadReceivedGifts(ownerID: ownerID)
            if canManage { store.loadGiftCollections(ownerID: ownerID) }
        }
        .refreshable {
            store.loadReceivedGifts(ownerID: ownerID, force: true)
            if canManage { store.loadGiftCollections(ownerID: ownerID, force: true) }
        }
        .sheet(isPresented: $showCreateCollection) {
            GiftCollectionCreateSheet(store: store, ownerID: ownerID, gifts: gifts)
        }
    }

    /// 收藏集以横向 chips 呈现：一个分组入口加一个新建入口，不重复列表本身。
    /// 自己的礼物页始终显示（含新建）；他人礼物页仅在有收藏集时显示入口。
    @ViewBuilder
    private var collectionsSection: some View {
        if store.giftCollectionsLoaded.contains(ownerID), canManage || !collections.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(collections.enumerated()), id: \.element.id) { index, collection in
                        NavigationLink(destination: GiftCollectionView(store: store, ownerID: ownerID,
                                                                       collection: collection)) {
                            collectionChip(collection)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if index > 0 {
                                Button("上移") { moveCollection(index: index, offset: -1) }
                            }
                            if index < collections.count - 1 {
                                Button("下移") { moveCollection(index: index, offset: 1) }
                            }
                        }
                    }
                    if canManage {
                        Button { showCreateCollection = true } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "plus")
                                Text("新建收藏集")
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(WeColors.green)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(WeUIStyle.surface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 12)
        }
    }

    /// reorders the chips (reorderGiftCollections); local order applies instantly and a
    /// failed request reloads the server order.
    private func moveCollection(index: Int, offset: Int) {
        var ids = collections.map(\.id)
        let target = index + offset
        guard ids.indices.contains(index), ids.indices.contains(target) else { return }
        ids.swapAt(index, target)
        store.reorderGiftCollections(ownerID: ownerID, collectionIDs: ids) { error in
            if let error { store.showToast(error) }
        }
    }

    private func collectionChip(_ collection: GiftCollectionItem) -> some View {
        HStack(spacing: 6) {
            collectionIcon(collection)
            Text("\(collection.name) \(collection.giftCount)")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                .lineLimit(1)
        }
        .padding(.leading, 4).padding(.trailing, 12).frame(height: 32)
        .background(WeUIStyle.surface, in: Capsule())
    }

    @ViewBuilder
    private func collectionIcon(_ collection: GiftCollectionItem) -> some View {
        let key = store.giftCollectionKey(ownerID, collection.id)
        if let path = store.giftCollectionStickerPaths[key], let sticker = collection.icon {
            StickerMedia(path: path, thumbnailPath: sticker.thumbnailPath,
                         format: sticker.format, fallback: "🎁",
                         displaySize: 24, playback: .still)
                .frame(width: 24, height: 24)
        } else {
            Text("🎁").font(.system(size: 16))
        }
    }
}

/// One received-gift list row, shared by the profile gift list and collection pages.
struct GiftListRow: View {
    @Bindable var store: TelegramStore
    let gift: ReceivedGiftItem

    var body: some View {
        HStack(spacing: 12) {
            GiftStickerView(store: store, gift: gift, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(gift.title).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                HStack(spacing: 6) {
                    Text(gift.dateText)
                    if gift.isSaved { Text("已收藏到主页") }
                    if gift.wasRefunded { Text("已退款") }
                }
                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
            Spacer(minLength: 6)
            if gift.uniqueNumber > 0 {
                Text("#\(gift.uniqueNumber)")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(WeUIStyle.secondaryText)
            }
            WeUIAccessory()
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 72)
        }
    }
}

/// The received gift's sticker, downloaded through the store's reverse file map.
struct GiftStickerView: View {
    @Bindable var store: TelegramStore
    let gift: ReceivedGiftItem
    var size: CGFloat

    var body: some View {
        Group {
            if let path = store.receivedGiftStickerPaths[gift.receivedGiftID], let sticker = gift.sticker {
                StickerMedia(path: path, thumbnailPath: sticker.thumbnailPath,
                             format: sticker.format, fallback: "🎁",
                             displaySize: size, playback: .still)
                    .frame(width: size, height: size)
            } else {
                RoundedRectangle(cornerRadius: 8).fill(WeColors.canvas)
                    .frame(width: size, height: size)
                    .overlay { Text("🎁").font(.system(size: size * 0.5)) }
            }
        }
    }
}

// MARK: - Gift management page

/// Full gift management for one received gift: details plus the single set of actions
/// (收藏到主页 / 升级 / 转赠 / 出售). The gift message sheet reuses `GiftManagementActions`.
struct ReceivedGiftDetailPage: View {
    @Bindable var store: TelegramStore
    let gift: ReceivedGiftItem
    @State private var current: ReceivedGiftItem?

    private var displayed: ReceivedGiftItem { current ?? gift }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "礼物")
            ScrollView {
                VStack(spacing: 16) {
                    GiftDetailHeaderCard(store: store, gift: displayed)
                    GiftManagementActions(store: store, gift: displayed) { updated in
                        current = updated
                    }
                }
                .padding(16)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// The gradient sticker header + info rows shared by the management page and sheet.
struct GiftDetailHeaderCard: View {
    @Bindable var store: TelegramStore
    let gift: ReceivedGiftItem

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                LinearGradient(colors: [Color(red: 0.99, green: 0.84, blue: 0.47),
                                        Color(red: 0.97, green: 0.61, blue: 0.24)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                GiftStickerView(store: store, gift: gift, size: 140)
            }
            .frame(maxWidth: .infinity).frame(height: 176)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(spacing: 6) {
                Text(gift.title).font(.system(size: 21, weight: .semibold))
                HStack(spacing: 8) {
                    if gift.uniqueNumber > 0 { Text("#\(gift.uniqueNumber)") }
                    if gift.starCount > 0 { Text("\(StarTransactionItem.grouped(gift.starCount)) Stars") }
                    Text(gift.dateText)
                }
                .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
            }
            VStack(spacing: 0) {
                if gift.senderUserID != 0 || gift.senderChatID != 0 {
                    GiftDetailInfoRow(title: "赠送者",
                                      value: store.partyName(userID: gift.senderUserID, chatID: gift.senderChatID))
                    WeChatSeparator(inset: 16)
                }
                if gift.receiverUserID != 0 || gift.receiverChatID != 0 {
                    GiftDetailInfoRow(title: "收礼者",
                                      value: store.partyName(userID: gift.receiverUserID, chatID: gift.receiverChatID))
                    WeChatSeparator(inset: 16)
                }
                if let modelText = gift.modelText {
                    GiftDetailInfoRow(title: "外观", value: modelText)
                    WeChatSeparator(inset: 16)
                }
                if !gift.text.isEmpty {
                    GiftDetailInfoRow(title: "留言", value: gift.text)
                    WeChatSeparator(inset: 16)
                }
                GiftDetailInfoRow(title: "可见性",
                                  value: gift.isPrivate ? "仅收礼者可见" : "公开")
            }
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

private struct GiftDetailInfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(title).font(.system(size: 15)).foregroundStyle(WeColors.secondary)
            Spacer(minLength: 12)
            Text(value).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

/// The gift's management actions. One instance per surface — the received-gift page and
/// the gift message sheet — so there is never a second entry for the same operation.
struct GiftManagementActions: View {
    @Bindable var store: TelegramStore
    let gift: ReceivedGiftItem
    /// Called after a successful action with the refreshed gift, so wrappers can update.
    var onChanged: (ReceivedGiftItem) -> Void = { _ in }

    @State private var busy = false
    @State private var message: String?
    @State private var showUpgradeConfirm = false
    @State private var transferTarget: Int64?
    @State private var showRecipientPicker = false
    @State private var showSellConfirm = false
    @State private var showCraftSheet = false
    @State private var confirmAuction = false

    var body: some View {
        VStack(spacing: 10) {
            if let message {
                Text(message)
                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
            }
            VStack(spacing: 0) {
                if gift.wasRefunded {
                    HStack {
                        Text("此礼物已退款").font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 52)
                } else if availableActions.isEmpty {
                    HStack {
                        Text(noActionText).font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 52)
                } else {
                    ForEach(Array(availableActions.enumerated()), id: \.offset) { index, action in
                        actionRow(action)
                        if index < availableActions.count - 1 {
                            WeChatSeparator(inset: 16)
                        }
                    }
                }
            }
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        }
        .disabled(busy)
        .confirmationDialog(Text(upgradeConfirmTitle), isPresented: $showUpgradeConfirm, titleVisibility: .visible) {
            Button("确认升级（\(upgradePriceText)）", role: .none) { upgrade(keepOriginalDetails: true) }
            Button("升级并移除原礼物信息") { upgrade(keepOriginalDetails: false) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("升级后的收藏礼物将拥有唯一编号与外观。")
        }
        .sheet(isPresented: $showRecipientPicker) {
            GiftRecipientPickerSheet(store: store) { userID in
                showRecipientPicker = false
                transferTarget = userID
            }
        }
        .sheet(isPresented: $showCraftSheet) {
            GiftCraftSheet(store: store, ownerID: gift.receiverUserID,
                           regularGiftID: regularGiftID) { result, error in
                showCraftSheet = false
                if let error {
                    message = error
                } else if let result {
                    message = "合成完成：\(result.title) #\(result.number)"
                    onChanged(gift)
                }
            }
        }
        .confirmationDialog("确认转赠", isPresented: Binding(
            get: { transferTarget != nil },
            set: { if !$0 { transferTarget = nil } }), titleVisibility: .visible) {
            Button("转赠给 \(transferName)") { if let target = transferTarget { transfer(to: target) } }
            Button("取消", role: .cancel) { transferTarget = nil }
        } message: {
            Text(transferMessage)
        }
        .confirmationDialog("确认出售", isPresented: $showSellConfirm, titleVisibility: .visible) {
            Button("出售（获得 \(StarTransactionItem.grouped(gift.sellStarCount)) Stars）") { sell() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("出售后礼物将转移给买家，收益以 Stars 记入交易记录。")
        }
        .confirmationDialog("送去拍卖？", isPresented: $confirmAuction, titleVisibility: .visible) {
            Button("开启拍卖") { toggleAuction(open: true) }
            Button("撤回拍卖", role: .destructive) { toggleAuction(open: false) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("开启后礼物按 Telegram 平台拍卖轮次出售；正在进行的拍卖可能无法撤回。")
        }
    }

    private var canSave: Bool { !gift.receivedGiftID.isEmpty }
    private var canUpgrade: Bool { gift.canBeUpgraded && !gift.payload.isUpgraded }
    private var canCraft: Bool { gift.payload.isUpgraded && !busy }
    private var canPin: Bool { gift.payload.isUpgraded && gift.isSaved && !busy }
    private var canAuction: Bool { gift.payload.isUpgraded && !busy }
    private var canTransfer: Bool {
        gift.canBeTransferred && gift.payload.isUpgraded && gift.transferBlockedText == nil
    }
    private var canSell: Bool { gift.sellStarCount > 0 && gift.payload.isUpgraded }

    private enum ActionKind { case save, upgrade, transfer, sell, craft, pin, auction, listForSale }

    private var availableActions: [ActionKind] {
        var actions: [ActionKind] = []
        if canSave { actions.append(.save) }
        if canUpgrade { actions.append(.upgrade) }
        if canTransfer { actions.append(.transfer) }
        if canSell { actions.append(.sell) }
        if canCraft { actions.append(.craft) }
        if canPin { actions.append(.pin) }
        if canAuction { actions.append(.auction) }
        if canAuction { actions.append(.listForSale) }
        return actions
    }

    @ViewBuilder
    private func actionRow(_ action: ActionKind) -> some View {
        switch action {
        case .save: Button { toggleSaved() } label: { savedRow }
        case .upgrade: Button { showUpgradeConfirm = true } label: { upgradeRow }
        case .transfer: Button { showRecipientPicker = true } label: { transferRow }
        case .sell: Button { showSellConfirm = true } label: { sellRow }
        case .craft: Button { showCraftSheet = true } label: { craftRow }
        case .pin: Button { togglePinned() } label: { pinRow }
        case .auction: Button { confirmAuction = true } label: { auctionRow }
        case .listForSale: Button { store.showOfficialClientHint("礼物挂单定价出售") } label: { listForSaleRow }
        }
    }

    private var noActionText: String {
        if let blocked = gift.transferBlockedText { return blocked }
        return "此礼物暂无可用操作"
    }

    private var savedRow: some View {
        HStack(spacing: 12) {
            Image(systemName: gift.isSaved ? "star.slash" : "star")
                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
            Text(gift.isSaved ? "从主页取消收藏" : "收藏到主页")
                .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
    }

    private var upgradeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.up.circle")
                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
            Text("升级礼物").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text(upgradePriceText).font(.system(size: 14)).foregroundStyle(WeColors.secondary)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
    }

    private var transferRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "paperplane")
                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
            Text("转赠").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text(gift.transferStarCount > 0
                 ? "费用 \(StarTransactionItem.grouped(gift.transferStarCount)) Stars" : "免费")
                .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
    }

    private var craftRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.merge")
                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
            Text("合成礼物").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text("消耗同类礼物")
                .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
    }

    private var pinRow: some View {
        HStack(spacing: 12) {
            Image(systemName: gift.isPinned ? "pin.slash" : "pin")
                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
            Text(gift.isPinned ? "从主页取消置顶" : "置顶到主页")
                .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
    }

    private var auctionRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "gavel")
                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
            Text("送去拍卖").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text("按 Telegram 拍卖规则")
                .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
    }

    private var listForSaleRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "tag")
                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
            Text("挂单定价出售").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text("自定价上架")
                .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
    }

    private var sellRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "banknote")
                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
            Text("出售").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
            Text("约 \(StarTransactionItem.grouped(gift.sellStarCount)) Stars")
                .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
    }

    private var upgradePriceText: String {
        gift.prepaidUpgradeStarCount > 0
            ? "使用预付升级"
            : "\(StarTransactionItem.grouped(gift.upgradeStarCount)) Stars"
    }

    private var upgradeConfirmTitle: String {
        gift.prepaidUpgradeStarCount > 0 ? "使用预付升级确认升级？" : "支付 \(upgradePriceText) 升级？"
    }

    private var transferName: String {
        guard let target = transferTarget else { return "" }
        return store.partyName(userID: target, chatID: nil)
    }

    private var transferMessage: String {
        gift.transferStarCount > 0
            ? "转赠需要支付 \(StarTransactionItem.grouped(gift.transferStarCount)) Stars 费用，礼物将转移给对方。"
            : "礼物将免费转移给对方。"
    }

    private func finish(_ gift: ReceivedGiftItem?) {
        busy = false
        if let gift {
            message = nil
            onChanged(gift)
        }
    }

    private func toggleSaved() {
        busy = true
        store.toggleGiftIsSaved(gift) { [self] updated, error in
            message = error
            finish(updated)
        }
    }

    private func upgrade(keepOriginalDetails: Bool) {
        busy = true
        store.upgradeGift(gift, keepOriginalDetails: keepOriginalDetails) { [self] updated, error in
            message = error ?? "升级完成"
            finish(updated)
        }
    }

    private func transfer(to userID: Int64) {
        busy = true
        transferTarget = nil
        store.transferGift(gift, toUserID: userID) { [self] error in
            message = error ?? "礼物已转赠"
            busy = false
        }
    }

    private var regularGiftID: Int64 {
        if case .upgraded(let info) = gift.payload { return info.regularGiftID }
        return 0
    }

    private func togglePinned() {
        busy = true
        store.setReceivedGiftPinned(gift, pinned: !gift.isPinned) { [self] error in
            message = error ?? (gift.isPinned ? "已取消置顶" : "已置顶到主页")
            busy = false
        }
    }

    private func toggleAuction(open: Bool) {
        busy = true
        store.toggleGiftAuction(gift, open: open) { [self] error in
            message = error ?? (open ? "已送去拍卖" : "已撤回拍卖")
            busy = false
        }
    }

    private func sell() {
        busy = true
        store.sellGift(gift) { [self] error in
            message = error ?? "礼物已出售"
            busy = false
        }
    }
}

// MARK: - Recipient picker (转赠 / 转售购买)

/// Single-select picker over Telegram contacts plus the current account (buying for
/// yourself). Shared by gift transfer and resale purchase.
struct GiftRecipientPickerSheet: View {
    @Bindable var store: TelegramStore
    var onPick: (Int64) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [ContactItem] {
        let clean = query.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return store.contacts }
        return store.contacts.filter { $0.name.localizedCaseInsensitiveContains(clean) }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "选择收件人", leadingTitle: "取消")
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                TextField("搜索", text: $query)
                    .font(.system(size: 15))
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                    }
                }
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 16).padding(.vertical, 8)

            ScrollView {
                LazyVStack(spacing: 0) {
                    Button {
                        onPick(store.myUserID)
                    } label: {
                        recipientRow(name: store.myName.isEmpty ? "我自己" : "\(store.myName)（我自己）",
                                     photoPath: store.userAvatarPaths[store.myUserID])
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    ForEach(filtered) { contact in
                        Button {
                            onPick(contact.id)
                        } label: {
                            recipientRow(name: contact.name,
                                         photoPath: store.userAvatarPaths[contact.id])
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if filtered.isEmpty && !query.isEmpty {
                        EmptyState(text: "没有匹配的联系人")
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear { store.loadContactsIfNeeded() }
    }

    private func recipientRow(name: String, photoPath: String?) -> some View {
        HStack(spacing: 12) {
            Avatar(name: name, group: false, size: 40, photoPath: photoPath)
            Text(name).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).frame(minHeight: 56)
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 68)
        }
    }
}

// MARK: - Resale market

/// The resale market for one gift model (searchGiftsForResale). Reached from the Stars
/// gift catalogue rows that advertise resale availability.
struct GiftResaleMarketView: View {
    @Bindable var store: TelegramStore
    let gift: StarGiftItem

    @State private var order: ResaleGiftOrder = .price
    @State private var selectedAttributes: Set<String> = []
    @State private var buying: ResaleGiftItem?
    @State private var toast: String?

    private var attributes: ResaleGiftAttributes {
        var value = store.resaleGiftAttributes[gift.id] ?? ResaleGiftAttributes()
        value.selected = selectedAttributes
        return value
    }
    private var items: [ResaleGiftItem] { store.resaleGifts[gift.id] ?? [] }
    private var hasMore: Bool { !(store.resaleGiftsNextOffset[gift.id] ?? "").isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "转售市场")
            ScrollView {
                VStack(spacing: 10) {
                    summaryCard
                    if attributes.hasOptions { attributeChips }
                    orderChips
                    if items.isEmpty {
                        if store.resaleGiftsLoading.contains(gift.id) {
                            ProgressView().padding(.top, 60)
                        } else if let error = store.resaleGiftsError[gift.id] {
                            EmptyState(text: error)
                            Button("重试") { reload() }
                                .font(.system(size: 15)).foregroundStyle(WeColors.green)
                        } else {
                            EmptyState(text: "暂时没有在售的\(gift.title)")
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(items) { item in
                                resaleRow(item)
                            }
                            if store.resaleGiftsLoading.contains(gift.id) {
                                ProgressView().padding(.vertical, 16)
                            } else if hasMore {
                                Button { loadMore() } label: {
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
                    if let toast {
                        Text(toast)
                            .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: reload)
        .onChange(of: order) { _, _ in reload() }
        .sheet(item: $buying) { item in
            ResaleBuySheet(store: store, gift: gift, item: item) { message, newPrice in
                buying = nil
                if newPrice != nil {
                    // 服务端涨价：展示新价提示并重新拉取列表，让行内价格同步更新。
                    toast = message
                } else {
                    store.showToast(message)
                }
                reload()
            }
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 14) {
            if let path = store.giftStickerPath(gift) {
                StickerMedia(path: path, thumbnailPath: nil, format: .webp, fallback: "🎁",
                             displaySize: 52, playback: .still)
                    .frame(width: 52, height: 52)
            } else {
                RoundedRectangle(cornerRadius: 10).fill(WeColors.canvas)
                    .frame(width: 52, height: 52)
                    .overlay { Text("🎁").font(.system(size: 24)) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(gift.title.isEmpty ? "礼物" : gift.title)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
                Text("在售 \(gift.resaleCount) 件 · 最低 \(StarTransactionItem.grouped(gift.minResaleStarCount)) Stars")
                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private var attributeChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            chipRow(title: "模型", options: attributes.models, prefix: "model")
            if !attributes.symbols.isEmpty {
                chipRow(title: "符号", options: attributes.symbols, prefix: "symbol")
            }
            if !attributes.backdrops.isEmpty {
                chipRow(title: "背景", options: attributes.backdrops, prefix: "backdrop")
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func chipRow(title: String, options: [ResaleGiftAttributes.Option], prefix: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13)).foregroundStyle(WeColors.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options) { option in
                        let key = "\(prefix):\(option.id)"
                        Button {
                            if selectedAttributes.contains(key) {
                                selectedAttributes.remove(key)
                            } else {
                                selectedAttributes.insert(key)
                            }
                            store.setResaleAttributeSelection(giftID: gift.id, selected: selectedAttributes)
                            reload()
                        } label: {
                            Text("\(option.name) \(option.count)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(selectedAttributes.contains(key) ? .white : WeUIStyle.primaryText)
                                .padding(.horizontal, 10).frame(height: 26)
                                .background(selectedAttributes.contains(key)
                                            ? WeColors.green : WeColors.canvas,
                                            in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var orderChips: some View {
        HStack(spacing: 8) {
            ForEach(ResaleGiftOrder.allCases) { candidate in
                Button {
                    order = candidate
                } label: {
                    Text(candidate.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(order == candidate ? .white : WeUIStyle.primaryText)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(order == candidate ? WeColors.green : WeUIStyle.surface, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    private func resaleRow(_ item: ResaleGiftItem) -> some View {
        Button { buying = item } label: {
            HStack(spacing: 12) {
                resaleSticker(item)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.gift.title.isEmpty ? gift.title : item.gift.title)
                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                    Text("#\(item.gift.number)")
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                }
                Spacer(minLength: 6)
                HStack(spacing: 4) {
                    Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(WeColors.green)
                    Text(StarTransactionItem.grouped(item.priceStarCount))
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .overlay(alignment: .bottomTrailing) {
                Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 76)
            }
        }
        .buttonStyle(WeUICellButtonStyle())
    }

    @ViewBuilder
    private func resaleSticker(_ item: ResaleGiftItem) -> some View {
        if let path = store.resaleStickerPaths[item.name], let sticker = item.sticker {
            StickerMedia(path: path, thumbnailPath: sticker.thumbnailPath,
                         format: sticker.format, fallback: "🎁",
                         displaySize: 44, playback: .still)
                .frame(width: 44, height: 44)
        } else {
            RoundedRectangle(cornerRadius: 8).fill(WeColors.canvas)
                .frame(width: 44, height: 44)
                .overlay { Text("🎁").font(.system(size: 22)) }
        }
    }

    private func reload() {
        store.loadResaleGifts(giftID: gift.id, order: order, force: true)
    }

    private func loadMore() {
        store.loadResaleGifts(giftID: gift.id, order: order)
    }
}

/// Confirms one resale purchase: price, receiver (self or a contact) and an optional
/// message. A server-side price increase returns the new price for re-confirmation.
private struct ResaleBuySheet: View {
    @Bindable var store: TelegramStore
    let gift: StarGiftItem
    let item: ResaleGiftItem
    var onDone: (String, Int64?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var recipient: Int64?
    @State private var showRecipientPicker = false
    @State private var message = ""
    @State private var sending = false
    @State private var price: Int64

    /// TDLib caps the resale gift note at getOption("gift_text_length_max") characters.
    private var messageLimit: Int {
        let cached = store.optionInt64("gift_text_length_max") ?? 128
        return max(0, Int(cached))
    }

    init(store: TelegramStore, gift: StarGiftItem, item: ResaleGiftItem,
         onDone: @escaping (String, Int64?) -> Void) {
        self.store = store
        self.gift = gift
        self.item = item
        self.onDone = onDone
        _price = State(initialValue: item.priceStarCount)
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "确认购买", leadingTitle: "取消")
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        if let path = store.resaleStickerPaths[item.name], let sticker = item.sticker {
                            StickerMedia(path: path, thumbnailPath: sticker.thumbnailPath,
                                         format: sticker.format, fallback: "🎁",
                                         displaySize: 48, playback: .still)
                                .frame(width: 48, height: 48)
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(WeColors.canvas)
                                .frame(width: 48, height: 48)
                                .overlay { Text("🎁").font(.system(size: 22)) }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(gift.title.isEmpty ? "礼物" : gift.title)
                                .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                            Text("#\(item.gift.number)")
                                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill").font(.system(size: 13)).foregroundStyle(WeColors.green)
                            Text(StarTransactionItem.grouped(price))
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
                        }
                    }
                    .padding(16).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))

                    Button { showRecipientPicker = true } label: {
                        HStack(spacing: 12) {
                            Text("送给自己").font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                            Spacer(minLength: 0)
                            Text(recipientName).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16).frame(minHeight: 52)
                        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    TextField("留言（可选）", text: $message, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(2...4)
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                        .onChange(of: message) { _, value in
                            if value.count > messageLimit {
                                message = String(value.prefix(messageLimit))
                            }
                        }

                    if sending {
                        ProgressView().padding(.top, 8)
                    } else {
                        Button(action: buy) {
                            Text("确认购买")
                                .font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 48)
                                .background(WeColors.green, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    Text("购买后礼物将发送给所选收件人，费用从 Stars 余额中扣除。")
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
            }
            .background(WeColors.canvas)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showRecipientPicker) {
            GiftRecipientPickerSheet(store: store) { userID in
                showRecipientPicker = false
                recipient = userID
            }
        }
    }

    private var recipientName: String {
        guard let recipient else { return "我自己" }
        return store.partyName(userID: recipient, chatID: nil)
    }

    private func buy() {
        sending = true
        store.sendResoldGift(name: item.name, toOwner: recipient ?? store.myUserID,
                             priceStarCount: price, text: message) { newPrice, error in
            sending = false
            if let newPrice {
                price = newPrice
                onDone(error ?? "礼物价格已上涨，请确认新价格后重新购买", newPrice)
            } else if let error {
                onDone(error, nil)
            } else {
                onDone("已购买并发送", nil)
            }
        }
    }
}

// MARK: - Gift message sheet integration

/// Loads the received gift behind a gift message and renders its management actions
/// inside the existing gift detail sheet — the sheet stays the single surface for
/// acting on that gift.
struct GiftMessageManagementSection: View {
    @Bindable var store: TelegramStore
    let receivedGiftID: String

    @State private var gift: ReceivedGiftItem?
    @State private var error: String?
    @State private var loadFailed = false

    var body: some View {
        VStack(spacing: 10) {
            if let gift {
                GiftManagementActions(store: store, gift: gift) { updated in
                    self.gift = updated
                }
            } else if loadFailed {
                VStack(spacing: 8) {
                    Text(error ?? "无法读取礼物详情")
                        .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                    Button("重试", action: load)
                        .font(.system(size: 14)).foregroundStyle(WeColors.green)
                }
                .frame(maxWidth: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .onAppear(perform: load)
            }
        }
    }

    private func load() {
        loadFailed = false
        store.fetchReceivedGift(receivedGiftID) { gift, error in
            if let gift {
                self.gift = gift
            } else {
                self.error = error
                loadFailed = true
            }
        }
    }
}

// MARK: - Gift collections

/// TDLib giftCollection: a named grouping of gifts on the owner's profile page.
struct GiftCollectionItem: Identifiable, Equatable {
    let id: Int32
    let name: String
    let icon: StickerItem?
    let giftCount: Int32

    static func parse(_ raw: [String: Any]) -> GiftCollectionItem? {
        let id = Int32(truncatingIfNeeded: raw.int("id"))
        guard id > 0 else { return nil }
        let icon = raw.object("icon")
        return GiftCollectionItem(id: id, name: raw.string("name"),
                                  icon: icon.isEmpty ? nil : MessageItem.stickerItem(icon),
                                  giftCount: Int32(truncatingIfNeeded: raw.int("gift_count")))
    }
}

/// One gift collection's gifts, opened from the 礼物 page's collection chips. The owner
/// can rename or delete the collection (管理 sheet) and swipe gifts out of it.
struct GiftCollectionView: View {
    @Bindable var store: TelegramStore
    let ownerID: Int64
    let collection: GiftCollectionItem

    @State private var showManage = false
    @State private var showRename = false
    @State private var showAddGifts = false
    @State private var showRemoveGifts = false
    @State private var confirmDelete = false
    @State private var message: String?

    private var canManage: Bool { ownerID == store.myUserID }
    private var key: String {
        TelegramStore.receivedGiftsKey(ownerID, collectionID: collection.id)
    }
    private var gifts: [ReceivedGiftItem] { store.receivedGifts[key] ?? [] }
    private var hasMore: Bool { !(store.receivedGiftsNextOffset[key] ?? "").isEmpty }
    /// The store keeps the list fresh via mutations; fall back to the loaded copy.
    private var currentCollection: GiftCollectionItem {
        store.giftCollections[ownerID]?.first { $0.id == collection.id } ?? collection
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: currentCollection.name,
                       trailingLabel: canManage ? "管理" : nil,
                       trailingAction: { showManage = true })
            ScrollView {
                VStack(spacing: 10) {
                    if let message {
                        Text(message)
                            .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if gifts.isEmpty {
                        if store.receivedGiftsLoading.contains(key) {
                            ProgressView().padding(.top, 80)
                        } else if let error = store.receivedGiftsError[key] {
                            EmptyState(text: error)
                            Button("重试") { store.loadReceivedGifts(ownerID: ownerID, collectionID: collection.id, force: true) }
                                .font(.system(size: 15)).foregroundStyle(WeColors.green)
                        } else {
                            EmptyState(text: "收藏集还没有礼物")
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(gifts) { gift in
                                giftRow(gift)
                            }
                            if store.receivedGiftsLoading.contains(key) {
                                ProgressView().padding(.vertical, 16)
                            } else if hasMore {
                                Button { store.loadMoreReceivedGifts(ownerID: ownerID, collectionID: collection.id) } label: {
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
        .onAppear { store.loadReceivedGifts(ownerID: ownerID, collectionID: collection.id) }
        .refreshable { store.loadReceivedGifts(ownerID: ownerID, collectionID: collection.id, force: true) }
        .sheet(isPresented: $showManage) {
            manageSheet
        }
        .sheet(isPresented: $showRename) {
            GiftCollectionRenameSheet(store: store, ownerID: ownerID,
                                      collection: currentCollection) { error in
                showRename = false
                showManage = false
                message = error
            }
        }
        .sheet(isPresented: $showAddGifts) {
            GiftCollectionPickSheet(store: store, ownerID: ownerID,
                                    collection: currentCollection) { error in
                showAddGifts = false
                showManage = false
                message = error
                if error == nil {
                    store.loadReceivedGifts(ownerID: ownerID, collectionID: collection.id, force: true)
                }
            }
        }
        .sheet(isPresented: $showRemoveGifts) {
            GiftCollectionRemoveSheet(store: store, ownerID: ownerID,
                                      collection: currentCollection, gifts: gifts) { error in
                showRemoveGifts = false
                showManage = false
                message = error
                if error == nil {
                    store.loadReceivedGifts(ownerID: ownerID, collectionID: collection.id, force: true)
                }
            }
        }
        .confirmationDialog("删除收藏集？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                store.deleteGiftCollection(ownerID: ownerID, collectionID: collection.id) { error in
                    if let error {
                        message = error
                    } else {
                        store.showToast("收藏集已删除")
                        showManage = false
                        // The collection list refreshes when the 礼物 page reappears.
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("收藏集会被删除，里面的礼物仍保留在礼物列表中。")
        }
    }

    private func giftRow(_ gift: ReceivedGiftItem) -> some View {
        NavigationLink(destination: ReceivedGiftDetailPage(store: store, gift: gift)) {
            GiftListRow(store: store, gift: gift)
        }
        .buttonStyle(WeUICellButtonStyle())
    }

    private var manageSheet: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "管理收藏集", leadingTitle: "关闭")
            VStack(spacing: 0) {
                Button { showRename = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "pencil").font(.system(size: 17)).foregroundStyle(WeColors.green)
                        Text("重命名").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 0)
                        WeUIAccessory()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54)
                }
                .buttonStyle(WeUICellButtonStyle())
                WeChatSeparator(inset: 16)
                Button { showAddGifts = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle").font(.system(size: 17)).foregroundStyle(WeColors.green)
                        Text("添加礼物").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 0)
                        WeUIAccessory()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54)
                }
                .buttonStyle(WeUICellButtonStyle())
                WeChatSeparator(inset: 16)
                Button { showRemoveGifts = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "minus.circle").font(.system(size: 17)).foregroundStyle(WeColors.green)
                        Text("移出礼物").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 0)
                        WeUIAccessory()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54)
                }
                .buttonStyle(WeUICellButtonStyle())
                WeChatSeparator(inset: 16)
                Button { confirmDelete = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "trash").font(.system(size: 17)).foregroundStyle(.red)
                        Text("删除收藏集").font(.system(size: 16)).foregroundStyle(.red)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54)
                }
                .buttonStyle(WeUICellButtonStyle())
            }
            .background(WeUIStyle.surface)
            Spacer(minLength: 0)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// Creates a collection: a 1–12 character name plus at least one received gift.
private struct GiftCollectionCreateSheet: View {
    @Bindable var store: TelegramStore
    let ownerID: Int64
    let gifts: [ReceivedGiftItem]
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selected: Set<String> = []
    @State private var sending = false
    @State private var error: String?

    private var nameValid: Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...12).contains(clean.count)
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "新建收藏集", leadingTitle: "取消",
                              actionTitle: "创建", actionEnabled: nameValid && !selected.isEmpty && !sending) {
                create()
            }
            if let error {
                Text(error).font(.system(size: 13)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
            WeChatFormField(title: "名称", prompt: "1–12 个字", text: $name)
            WeChatSectionHeader(title: "选择礼物（\(selected.count)）")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(gifts) { gift in
                        Button { toggle(gift) } label: {
                            HStack(spacing: 12) {
                                selectionCircle(selected.contains(gift.receivedGiftID))
                                GiftStickerView(store: store, gift: gift, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(gift.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                                    Text(gift.dateText).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 56)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if gifts.isEmpty {
                        EmptyState(text: "还没有可加入的礼物")
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func selectionCircle(_ on: Bool) -> some View {
        ZStack {
            Circle().stroke(on ? WeColors.green : WeUIStyle.secondaryText.opacity(0.5), lineWidth: 1.5)
                .frame(width: 20, height: 20)
            if on {
                Circle().fill(WeColors.green).frame(width: 20, height: 20)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            }
        }
    }

    private func toggle(_ gift: ReceivedGiftItem) {
        if selected.contains(gift.receivedGiftID) {
            selected.remove(gift.receivedGiftID)
        } else {
            selected.insert(gift.receivedGiftID)
        }
    }

    private func create() {
        sending = true
        error = nil
        store.createGiftCollection(ownerID: ownerID, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                   giftIDs: Array(selected)) { result in
            sending = false
            if let result {
                error = result
            } else {
                store.showToast("收藏集已创建")
                dismiss()
            }
        }
    }
}

/// Renames one collection (setGiftCollectionName).
private struct GiftCollectionRenameSheet: View {
    @Bindable var store: TelegramStore
    let ownerID: Int64
    let collection: GiftCollectionItem
    var onDone: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "重命名收藏集", leadingTitle: "取消",
                              actionTitle: "保存", actionEnabled: !sending) {
                save()
            }
            WeChatFormField(title: "名称", prompt: "1–12 个字", text: $name)
            if let error {
                Text(error).font(.system(size: 13)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            Spacer(minLength: 0)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .onAppear { name = collection.name }
    }

    private func save() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...12).contains(clean.count) else {
            error = "名称需要 1–12 个字"; return
        }
        sending = true
        error = nil
        store.setGiftCollectionName(ownerID: ownerID, collectionID: collection.id, name: clean) { result in
            sending = false
            if let result {
                error = result
            } else {
                store.showToast("已重命名")
                dismiss()
                onDone(nil)
            }
        }
    }
}

/// Picks received gifts to add to a collection; gifts already inside are hidden.
private struct GiftCollectionPickSheet: View {
    @Bindable var store: TelegramStore
    let ownerID: Int64
    let collection: GiftCollectionItem
    var onDone: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var sending = false
    @State private var error: String?

    private var available: [ReceivedGiftItem] {
        let all = store.receivedGifts[TelegramStore.receivedGiftsKey(ownerID)] ?? []
        return all.filter { !Array($0.collectionIDs).contains(collection.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "添加礼物", leadingTitle: "取消",
                              actionTitle: "添加", actionEnabled: !selected.isEmpty && !sending) {
                add()
            }
            if let error {
                Text(error).font(.system(size: 13)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(available) { gift in
                        Button { toggle(gift) } label: {
                            HStack(spacing: 12) {
                                selectionCircle(selected.contains(gift.receivedGiftID))
                                GiftStickerView(store: store, gift: gift, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(gift.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                                    Text(gift.dateText).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 56)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if available.isEmpty {
                        EmptyState(text: "没有可添加的礼物\n礼物列表中的礼物都已在此收藏集里")
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear { store.loadReceivedGifts(ownerID: ownerID) }
    }

    private func selectionCircle(_ on: Bool) -> some View {
        ZStack {
            Circle().stroke(on ? WeColors.green : WeUIStyle.secondaryText.opacity(0.5), lineWidth: 1.5)
                .frame(width: 20, height: 20)
            if on {
                Circle().fill(WeColors.green).frame(width: 20, height: 20)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            }
        }
    }

    private func toggle(_ gift: ReceivedGiftItem) {
        if selected.contains(gift.receivedGiftID) {
            selected.remove(gift.receivedGiftID)
        } else {
            selected.insert(gift.receivedGiftID)
        }
    }

    private func add() {
        sending = true
        error = nil
        store.addGiftCollectionGifts(ownerID: ownerID, collectionID: collection.id,
                                     giftIDs: Array(selected)) { result in
            sending = false
            if let result {
                error = result
            } else {
                store.showToast("已添加到收藏集")
                dismiss()
                onDone(nil)
            }
        }
    }
}

/// Picks gifts inside a collection to remove (removeGiftCollectionGifts).
private struct GiftCollectionRemoveSheet: View {
    @Bindable var store: TelegramStore
    let ownerID: Int64
    let collection: GiftCollectionItem
    let gifts: [ReceivedGiftItem]
    var onDone: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "移出礼物", leadingTitle: "取消",
                              actionTitle: "移出", actionEnabled: !selected.isEmpty && !sending) {
                remove()
            }
            if let error {
                Text(error).font(.system(size: 13)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(gifts) { gift in
                        Button { toggle(gift) } label: {
                            HStack(spacing: 12) {
                                selectionCircle(selected.contains(gift.receivedGiftID))
                                GiftStickerView(store: store, gift: gift, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(gift.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                                    Text(gift.dateText).font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 56)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if gifts.isEmpty {
                        EmptyState(text: "收藏集还没有礼物")
                    }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func selectionCircle(_ on: Bool) -> some View {
        ZStack {
            Circle().stroke(on ? WeColors.green : WeUIStyle.secondaryText.opacity(0.5), lineWidth: 1.5)
                .frame(width: 20, height: 20)
            if on {
                Circle().fill(WeColors.green).frame(width: 20, height: 20)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            }
        }
    }

    private func toggle(_ gift: ReceivedGiftItem) {
        if selected.contains(gift.receivedGiftID) {
            selected.remove(gift.receivedGiftID)
        } else {
            selected.insert(gift.receivedGiftID)
        }
    }

    private func remove() {
        sending = true
        error = nil
        store.removeGiftCollectionGifts(ownerID: ownerID, collectionID: collection.id,
                                        giftIDs: Array(selected)) { result in
            sending = false
            if let result {
                error = result
            } else {
                store.showToast("已移出收藏集")
                dismiss()
                onDone(nil)
            }
        }
    }
}

// MARK: - Gift crafting

/// 合成礼物：从 `getGiftsForCrafting` 列出可消耗的同类礼物，多选后经 `craftGift`
/// 合成。所选礼物会被永久消耗，确认弹层需二次强调。
struct GiftCraftSheet: View {
    @Bindable var store: TelegramStore
    let ownerID: Int64
    let regularGiftID: Int64
    var onDone: (UpgradedGiftInfo?, String?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var selected: Set<String> = []
    @State private var crafting = false
    @State private var error: String?

    private var gifts: [ReceivedGiftItem] {
        store.craftableGifts[regularGiftID] ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "合成礼物", leadingTitle: "取消",
                              actionTitle: "合成", actionEnabled: selected.count >= 2 && !crafting) {
                craft()
            }
            ScrollView {
                VStack(spacing: 10) {
                    Text("选择两个及以上同类礼物合成新礼物。参与合成的礼物将被永久消耗，合成结果继承第一个礼物的编号。")
                        .font(.system(size: 13)).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                    if let error {
                        Text(error)
                            .font(.system(size: 13)).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if gifts.isEmpty {
                        if store.craftableGiftsLoading.contains(regularGiftID) {
                            ProgressView().padding(.top, 60)
                        } else {
                            EmptyState(text: "没有可参与合成的礼物")
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(gifts) { gift in
                                Button { toggle(gift) } label: {
                                    HStack(spacing: 12) {
                                        selectionCircle(selected.contains(gift.receivedGiftID))
                                        GiftStickerView(store: store, gift: gift, size: 40)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(gift.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                                            HStack(spacing: 6) {
                                                if gift.uniqueNumber > 0 { Text("#\(gift.uniqueNumber)") }
                                                Text(gift.dateText)
                                            }
                                            .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 16).frame(minHeight: 56)
                                    .background(WeUIStyle.surface)
                                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                                }
                                .buttonStyle(WeUICellButtonStyle())
                            }
                            if store.craftableGiftsLoading.contains(regularGiftID) && !gifts.isEmpty {
                                ProgressView().padding(.vertical, 12)
                            } else if !(store.craftableGiftsNextOffset[regularGiftID] ?? "").isEmpty {
                                Button("加载更多") { store.loadCraftableGifts(regularGiftID: regularGiftID) }
                                    .font(.system(size: 14)).foregroundStyle(WeColors.green)
                                    .padding(.vertical, 12)
                            }
                        }
                        .background(WeUIStyle.surface)
                    }
                }
                .padding(.top, 10).padding(.bottom, 20)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear { store.loadCraftableGifts(regularGiftID: regularGiftID, force: true) }
    }

    private func selectionCircle(_ on: Bool) -> some View {
        ZStack {
            Circle().stroke(on ? WeColors.green : WeUIStyle.secondaryText.opacity(0.5), lineWidth: 1.5)
                .frame(width: 20, height: 20)
            if on {
                Circle().fill(WeColors.green).frame(width: 20, height: 20)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            }
        }
    }

    private func toggle(_ gift: ReceivedGiftItem) {
        if selected.contains(gift.receivedGiftID) {
            selected.remove(gift.receivedGiftID)
        } else {
            selected.insert(gift.receivedGiftID)
        }
    }

    private func craft() {
        crafting = true
        error = nil
        store.craftGift(from: Array(selected)) { result, failure in
            crafting = false
            if let failure {
                error = failure
            } else {
                store.showToast("合成完成")
                if result != nil {
                    store.loadReceivedGifts(ownerID: ownerID, force: true)
                }
                dismiss()
                onDone(result, nil)
            }
        }
    }
}

// MARK: - Gift auction

/// 礼物拍卖详情：状态卡片（当前轮次/剩余件数/最低出价/我的出价）、出价面板
/// （金额 + 收件人 + 留言，placeGiftAuctionBid / increaseGiftAuctionBid）与我竞得的礼物列表。
struct GiftAuctionView: View {
    @Bindable var store: TelegramStore
    let auctionID: String
    let giftID: Int64
    let title: String

    @State private var showBidSheet = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "礼物拍卖")
            ScrollView {
                VStack(spacing: 10) {
                    if let state = store.giftAuctionState, state.auctionID == auctionID {
                        stateCard(state)
                        actions(state)
                        acquiredSection
                    } else if store.giftAuctionLoading {
                        ProgressView().padding(.top, 80)
                    } else if let error = store.giftAuctionError {
                        EmptyState(text: error)
                        Button("重试") { store.loadGiftAuctionState(auctionID: auctionID, force: true) }
                            .font(.system(size: 15)).foregroundStyle(WeColors.green)
                    } else {
                        EmptyState(text: "拍卖详情不可用")
                    }
                    if let message {
                        Text(message)
                            .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.loadGiftAuctionState(auctionID: auctionID)
            store.loadGiftAuctionAcquired(giftID: giftID)
        }
        .refreshable { store.loadGiftAuctionState(auctionID: auctionID, force: true) }
        .sheet(isPresented: $showBidSheet) {
            GiftAuctionBidSheet(store: store, state: store.giftAuctionState) { error in
                showBidSheet = false
                message = error
            }
        }
    }

    private func stateCard(_ state: GiftAuctionStateItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(state.giftTitle.isEmpty ? title : state.giftTitle)
                .font(.system(size: 18, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
            switch state.phase {
            case .scheduled(let start):
                infoRow("开始时间", Date(timeIntervalSince1970: TimeInterval(start)).weChatTime)
                infoRow("状态", "尚未开始")
            case .active(let start, let end, let minBid, let round, let rounds,
                         let left, let acquired, let myBid, let nextBid, let roundEnd):
                infoRow("拍卖时间", "\(Date(timeIntervalSince1970: TimeInterval(start)).weChatTime) – \(Date(timeIntervalSince1970: TimeInterval(end)).weChatTime)")
                infoRow("当前轮次", "\(round) / \(rounds)")
                infoRow("本轮截止", Date(timeIntervalSince1970: TimeInterval(roundEnd)).weChatTime)
                infoRow("剩余 / 已成交", "\(left) / \(acquired)")
                infoRow("最低出价", "\(StarTransactionItem.grouped(minBid)) Stars")
                if myBid > 0 {
                    infoRow("我的出价", "\(StarTransactionItem.grouped(myBid)) Stars")
                    if nextBid > myBid {
                        infoRow("提高至", "\(StarTransactionItem.grouped(nextBid)) Stars")
                    }
                }
            case .finished(let start, let end, let average, let acquired, let fragmentURL):
                infoRow("拍卖时间", "\(Date(timeIntervalSince1970: TimeInterval(start)).weChatTime) – \(Date(timeIntervalSince1970: TimeInterval(end)).weChatTime)")
                infoRow("状态", "已结束")
                infoRow("成交均价", "\(StarTransactionItem.grouped(average)) Stars")
                infoRow("成交数量", "\(acquired)")
                if !fragmentURL.isEmpty {
                    Button {
                        if let url = URL(string: fragmentURL) {
                            store.browserRequest = BrowserRequest(url: url, title: "Fragment")
                        }
                    } label: {
                        Label("在 Fragment 查看挂单", systemImage: "safari")
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(WeColors.green)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func actions(_ state: GiftAuctionStateItem) -> some View {
        if case .active(_, _, let minBid, _, _, _, _, let myBid, let nextBid, _) = state.phase {
            VStack(spacing: 0) {
                if myBid > 0, nextBid > myBid {
                    Button {
                        store.increaseGiftAuctionBid(giftID: giftID, starCount: nextBid) { error in
                            message = error ?? "已提高出价"
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.up.circle")
                                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                            Text("提高出价至 \(StarTransactionItem.grouped(nextBid)) Stars")
                                .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16).frame(minHeight: 54)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    .disabled(store.giftAuctionBidWorking)
                    WeChatSeparator(inset: 16)
                }
                Button { showBidSheet = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "gavel")
                            .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                        Text(myBid > 0 ? "修改出价" : "参与出价")
                            .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 0)
                        Text("最低 \(StarTransactionItem.grouped(minBid)) Stars")
                            .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                        WeUIAccessory()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54)
                }
                .buttonStyle(WeUICellButtonStyle())
                .disabled(store.giftAuctionBidWorking)
            }
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    @ViewBuilder
    private var acquiredSection: some View {
        if !store.giftAuctionAcquired.isEmpty {
            VStack(spacing: 0) {
                WeChatSectionHeader(title: "我竞得的礼物")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 12)
                ForEach(store.giftAuctionAcquired) { item in
                    HStack(spacing: 12) {
                        Image(systemName: "gift.fill")
                            .font(.system(size: 16)).foregroundStyle(WeColors.green)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("#\(item.uniqueNumber) · 第 \(item.roundNumber) 轮第 \(item.roundPosition) 位")
                                .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                            Text(Date(timeIntervalSince1970: TimeInterval(item.date)).weChatTime)
                                .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        }
                        Spacer(minLength: 6)
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(WeColors.green)
                            Text(StarTransactionItem.grouped(item.starCount))
                                .font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.primaryText)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .overlay(alignment: .bottomTrailing) {
                        Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 44)
                    }
                }
            }
            .background(WeUIStyle.surface)
        }
    }

    private func infoRow(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(key).font(.system(size: 14)).foregroundStyle(WeColors.secondary)
            Spacer(minLength: 12)
            Text(value).font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// 出价面板：金额（默认最低出价或下一档）、收件人与可选留言；提交前显示金额确认。
private struct GiftAuctionBidSheet: View {
    @Bindable var store: TelegramStore
    let state: GiftAuctionStateItem?
    var onDone: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var amountText = ""
    @State private var recipient: Int64?
    @State private var message = ""
    @State private var error: String?
    @State private var showRecipientPicker = false
    @State private var working = false

    private var minBid: Int64 {
        if case .active(_, _, _, _, _, _, _, let myBid, let nextBid, _) = state?.phase,
           myBid > 0, nextBid > myBid { return nextBid }
        if case .active(_, _, let minBid, _, _, _, _, _, _, _) = state?.phase { return minBid }
        return 0
    }

    private var amount: Int64 { Int64(amountText.trimmingCharacters(in: .whitespaces)) ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "参与出价", leadingTitle: "取消")
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "star.fill").font(.system(size: 15)).foregroundStyle(WeColors.green)
                        TextField(minBid > 0 ? "最低 \(StarTransactionItem.grouped(minBid))" : "出价金额",
                                  text: $amountText)
                            .font(.system(size: 16))
                            .keyboardType(.numberPad)
                    }
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))

                    Button { showRecipientPicker = true } label: {
                        HStack(spacing: 12) {
                            Text("收件人").font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                            Spacer(minLength: 0)
                            Text(recipient.map { store.partyName(userID: $0, chatID: nil) } ?? "我自己")
                                .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16).frame(minHeight: 52)
                        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    TextField("留言（可选）", text: $message, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(2...4)
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))

                    if let error {
                        Text(error).font(.system(size: 13)).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if working {
                        ProgressView()
                    } else {
                        Button(action: submit) {
                            Text("确认出价")
                                .font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 48)
                                .background(WeColors.green, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    Text("出价即时从 Stars 余额冻结；拍卖失败会自动退回。竞得后礼物发送给所选收件人。")
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showRecipientPicker) {
            GiftRecipientPickerSheet(store: store) { userID in
                showRecipientPicker = false
                recipient = userID
            }
        }
    }

    private func submit() {
        guard amount >= minBid, minBid > 0 else {
            error = "出价不得低于 \(StarTransactionItem.grouped(minBid)) Stars"; return
        }
        working = true
        error = nil
        store.placeGiftAuctionBid(giftID: state?.giftID ?? 0, starCount: amount,
                                  recipientUserID: recipient ?? store.myUserID,
                                  text: message, isPrivate: true) { failure in
            working = false
            if let failure {
                error = failure
            } else {
                store.showToast("出价已提交")
                dismiss()
                onDone(nil)
            }
        }
    }
}
