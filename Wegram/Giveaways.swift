// Prepaid giveaways follow Telegram's CreateGiveawayController. Basic navigation,
// grouped rows and press feedback reuse Wegram's WeUI / SwiftUI-WeChat components.
import SwiftUI

struct PrepaidGiveawayData: Identifiable, Hashable {
    enum Prize: Hashable {
        case premium(months: Int)
        case stars(Int64)
        case unsupported
    }
    let id: Int64
    let winnerCount: Int
    let prize: Prize
    let boostCount: Int
    let paymentDate: Int64

    var title: String {
        switch prize {
        case let .premium(months): return "\(winnerCount) 份 \(months) 个月 Premium"
        case let .stars(count): return "\(count.formatted()) Stars · \(winnerCount) 位中奖者"
        case .unsupported: return "暂不支持的预付奖品"
        }
    }
    var starCount: Int64 { if case let .stars(count) = prize { return count }; return 0 }
    var isSupported: Bool { if case .unsupported = prize { return false }; return true }

    static func parse(_ raw: [String: Any]) -> PrepaidGiveawayData? {
        guard raw.string("@type") == "prepaidGiveaway", raw.int64("id") != 0,
              raw.int("winner_count") > 0, Int32(exactly: raw.int("winner_count")) != nil else { return nil }
        let item = raw.object("prize")
        let prize: Prize
        switch item.string("@type") {
        case "giveawayPrizePremium" where item.int("month_count") > 0:
            prize = .premium(months: item.int("month_count"))
        case "giveawayPrizeStars" where item.int64("star_count") > 0 && item.int64("star_count") <= 9_007_199_254_740_991:
            prize = .stars(item.int64("star_count"))
        default: prize = .unsupported
        }
        return PrepaidGiveawayData(id: raw.int64("id"), winnerCount: raw.int("winner_count"), prize: prize,
                                  boostCount: max(0, raw.int("boost_count")), paymentDate: raw.int64("payment_date"))
    }
}

struct PrepaidGiveawayKey: Hashable {
    let chatID: Int64
    let giveawayID: Int64
}

struct PrepaidGiveawayResult: Identifiable {
    let id = UUID()
    let key: PrepaidGiveawayKey
    let succeeded: Bool
    let message: String
}

enum GiveawayLimitKind: String, CaseIterable {
    case additionalChats = "giveaway_additional_chat_count_max"
    case countries = "giveaway_country_count_max"
    case duration = "giveaway_duration_max"
}

struct GiveawayLimits {
    let additionalChatCount: Int
    let countryCount: Int
    let duration: Int64

    init?(_ values: [GiveawayLimitKind: Int64]) {
        guard let chats = values[.additionalChats], let countries = values[.countries], let duration = values[.duration],
              chats >= 0, countries >= 0, duration >= 60,
              let chatCount = Int(exactly: chats), let countryCount = Int(exactly: countries) else { return nil }
        self.additionalChatCount = chatCount; self.countryCount = countryCount; self.duration = duration
    }
}

struct GiveawayDraft {
    var selectionDate = Date().addingTimeInterval(86_400)
    var onlyNewMembers = false
    var publicWinners = true
    var additionalChatIDs: [Int64] = []
    var countryCodes: [String] = []
    var prizeDescription = ""

    func validationError(chatID: Int64, limits: GiveawayLimits, now: Date) -> String? {
        let timestamp = Int64(selectionDate.timeIntervalSince1970.rounded(.down))
        let current = Int64(now.timeIntervalSince1970.rounded(.down))
        guard Int32(exactly: timestamp) != nil, timestamp >= current + 60, timestamp - current <= limits.duration else {
            return "开奖时间须至少在 1 分钟后，并在 Telegram 允许的期限内"
        }
        guard Set(additionalChatIDs).count == additionalChatIDs.count, !additionalChatIDs.contains(0),
              !additionalChatIDs.contains(chatID), additionalChatIDs.count <= limits.additionalChatCount else {
            return "附加聊天重复、无效或超过当前上限，请重新选择"
        }
        guard Set(countryCodes).count == countryCodes.count, countryCodes.count <= limits.countryCount,
              countryCodes.allSatisfy({ GiveawayCountry.codes.contains($0) }) else {
            return "限定国家或地区无效或超过当前上限，请重新选择"
        }
        guard prizeDescription.unicodeScalars.count <= 128 else { return "奖品说明最多 128 个字符" }
        return nil
    }

    func parameters(chatID: Int64) -> [String: Any] {
        ["@type": "giveawayParameters", "boosted_chat_id": chatID, "additional_chat_ids": additionalChatIDs,
         "winners_selection_date": Int64(selectionDate.timeIntervalSince1970.rounded(.down)),
         "only_new_members": onlyNewMembers, "has_public_winners": publicWinners,
         "country_codes": countryCodes, "prize_description": prizeDescription]
    }
}

private struct GiveawayCountry: Identifiable {
    let id: String
    let name: String
    static let all: [GiveawayCountry] = {
        let excluded: Set<String> = ["ZZ", "EU", "EZ", "UN", "QO", "AC", "CP", "DG", "EA", "IC", "TA", "CQ", "FT"]
        let locale = Locale(identifier: "zh_Hans_CN")
        return Locale.Region.isoRegions.map(\.identifier)
            .filter { $0.utf8.count == 2 && $0.utf8.allSatisfy { (65...90).contains($0) } && !excluded.contains($0) }
            .compactMap { code in locale.localizedString(forRegionCode: code).map { GiveawayCountry(id: code, name: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()
    static let codes = Set(all.map(\.id))
    static func name(_ code: String) -> String { all.first { $0.id == code }?.name ?? code }
}

struct PrepaidGiveawayView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let giveaway: PrepaidGiveawayData
    @Environment(\.dismiss) private var dismiss
    @State private var draft = GiveawayDraft()
    @State private var limitValues: [GiveawayLimitKind: Int64] = [:]
    @State private var loading = false
    @State private var error: String?
    @State private var loadID: UUID?
    @State private var tokens: [GiveawayLimitKind: String] = [:]
    @State private var showChats = false
    @State private var showCountries = false
    @State private var confirmedDraft: GiveawayDraft?

    private var key: PrepaidGiveawayKey { PrepaidGiveawayKey(chatID: chatID, giveawayID: giveaway.id) }
    private var limits: GiveawayLimits? { GiveawayLimits(limitValues) }
    private var allowed: Bool { store.canLaunchPrepaidGiveaway(in: chatID) }
    private var busy: Bool { store.prepaidGiveawayLaunching != nil }
    private var launched: Bool { store.consumedPrepaidGiveaways.contains(key) }
    private var result: PrepaidGiveawayResult? { store.prepaidGiveawayResult?.key == key ? store.prepaidGiveawayResult : nil }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "预付抽奖")
            Form {
                Section("已付款的奖品") {
                    Text(giveaway.title).font(.headline)
                    Text("发起聊天：\(store.title(for: chatID))")
                    if giveaway.boostCount > 0 { Text("助推数：\(giveaway.boostCount)") }
                    if giveaway.paymentDate > 0 {
                        Text("付款时间：\(Date(timeIntervalSince1970: Double(giveaway.paymentDate)).formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                    }
                }
                if !allowed {
                    Section { Text("需要此群组的管理员权限；频道还需要发布消息权限。") }
                } else if loading {
                    Section { ProgressView("正在读取抽奖限制") }
                } else if let error {
                    Section {
                        Text(error).foregroundStyle(WeUIStyle.warning)
                        Button("重试读取") { loadLimits() }.frame(minHeight: 44).disabled(busy)
                    }
                } else if let limits {
                    settings(limits)
                }
                if let result {
                    Section { Text(result.message).foregroundStyle(result.succeeded ? WeUIStyle.link : WeUIStyle.warning) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(WeUIStyle.background)
            .tint(.purple)
            .disabled(busy || launched)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TimelineView(.periodic(from: .now, by: 15)) { context in submitBar(date: context.date) }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { loadLimits() }
        .onDisappear { cancelReads() }
        .onChange(of: allowed) { _, permitted in
            confirmedDraft = nil; showChats = false; showCountries = false
            if permitted { loadLimits() } else { cancelReads(); limitValues = [:] }
        }
        .onChange(of: store.myUserID) { _, _ in close() }
        .onChange(of: store.stage) { _, stage in if stage != .ready { close() } }
        .onChange(of: store.prepaidGiveawayLaunching) { _, pending in
            if pending != nil { confirmedDraft = nil; showChats = false; showCountries = false }
        }
        .onChange(of: store.prepaidGiveawayResult?.id) { _, _ in
            if let result, !result.succeeded { loadLimits() }
        }
        .sheet(isPresented: $showChats) {
            GiveawayChatPicker(store: store, targetChatID: chatID, selected: $draft.additionalChatIDs,
                               maximum: limits?.additionalChatCount ?? 0)
        }
        .sheet(isPresented: $showCountries) {
            GiveawayCountryPicker(selected: $draft.countryCodes, maximum: limits?.countryCount ?? 0)
        }
        .sheet(isPresented: Binding(get: { confirmedDraft != nil }, set: { if !$0 { confirmedDraft = nil } })) {
            if let confirmedDraft {
                GiveawayConfirmationSheet(store: store, chatID: chatID, giveaway: giveaway, draft: confirmedDraft) {
                    self.confirmedDraft = nil
                    store.launchPrepaidGiveaway(chatID: chatID, giveaway: giveaway, draft: confirmedDraft)
                }
            }
        }
    }

    @ViewBuilder private func settings(_ limits: GiveawayLimits) -> some View {
        Section("开奖时间") {
            DatePicker("开奖", selection: $draft.selectionDate, in: dateRange(limits), displayedComponents: [.date, .hourAndMinute])
            Text("由 Telegram 随机选出 \(giveaway.winnerCount) 位中奖者。")
                .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
        }
        Section("参与资格") {
            Toggle("仅限新成员", isOn: $draft.onlyNewMembers)
            Toggle("公开中奖者名单", isOn: $draft.publicWinners)
            if limits.additionalChatCount > 0 || !draft.additionalChatIDs.isEmpty {
                Button { showChats = true } label: {
                    HStack {
                        Text("必须加入的附加聊天").foregroundStyle(WeUIStyle.primaryText)
                        Spacer()
                        Text("\(draft.additionalChatIDs.count)/\(limits.additionalChatCount)").foregroundStyle(WeUIStyle.secondaryText)
                        WeUIAccessory()
                    }.frame(minHeight: 44)
                }
                ForEach(draft.additionalChatIDs, id: \.self) { id in
                    Text(store.chat(by: id)?.title ?? "聊天 #\(id)").font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                }
            }
            if limits.countryCount > 0 || !draft.countryCodes.isEmpty {
                Button { showCountries = true } label: {
                    HStack {
                        Text("国家／地区限制").foregroundStyle(WeUIStyle.primaryText)
                        Spacer()
                        Text(draft.countryCodes.isEmpty ? "不限" : "\(draft.countryCodes.count) 个")
                            .foregroundStyle(WeUIStyle.secondaryText)
                        WeUIAccessory()
                    }.frame(minHeight: 44)
                }
                if !draft.countryCodes.isEmpty {
                    Text(draft.countryCodes.map(GiveawayCountry.name).joined(separator: "、"))
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                }
            }
            Text("按用户手机号所属国家／地区判断；Fragment 虚拟号码用户可参加任何地区的抽奖。")
                .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
        }
        Section("附加奖品说明") {
            TextField("可选，最多 128 个字符", text: $draft.prizeDescription, axis: .vertical)
                .lineLimit(2...6).accessibilityLabel("附加奖品说明")
            Text("\(draft.prizeDescription.unicodeScalars.count)/128")
                .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
        }
    }

    private func submitBar(date: Date) -> some View {
        let validation = limits.flatMap { draft.validationError(chatID: chatID, limits: $0, now: date) }
            ?? (draft.additionalChatIDs.contains { !store.canLaunchPrepaidGiveaway(in: $0) }
                ? "附加聊天的发布权限已变化，请重新选择" : nil)
        return VStack(spacing: 8) {
            if let pending = store.prepaidGiveawayLaunching {
                ProgressView(pending == key ? "正在核对并等待启动结果" : "正在处理另一次抽奖")
                Text("可以返回，提交会继续等待 Telegram 确认。").font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
            } else if let validation, allowed, !launched, error == nil, !loading {
                Text(validation).font(.footnote).foregroundStyle(WeUIStyle.warning)
            }
            Button {
                guard allowed, !busy, !launched, let limits,
                      draft.validationError(chatID: chatID, limits: limits, now: Date()) == nil else { return }
                confirmedDraft = draft
            } label: {
                Text(launched ? "抽奖已启动" : "查看并确认启动")
                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent).tint(.purple)
            .disabled(!allowed || busy || launched || limits == nil || loading || error != nil || validation != nil)
        }
        .multilineTextAlignment(.center).padding(16).background(WeUIStyle.surface)
    }

    private func dateRange(_ limits: GiveawayLimits) -> ClosedRange<Date> {
        let now = Date()
        let first = now.addingTimeInterval(60)
        let last = max(first.timeIntervalSince1970, min(Double(Int32.max), now.timeIntervalSince1970 + Double(limits.duration)))
        return first...Date(timeIntervalSince1970: last)
    }

    private func loadLimits() {
        cancelReads(); limitValues = [:]; error = nil
        guard allowed, !launched else { loading = false; return }
        loading = true
        let id = UUID(); loadID = id
        for kind in GiveawayLimitKind.allCases {
            var completed = false
            let token = store.requestChatBoost(.giveawayLimit(kind), chatID: chatID) { raw, message in
                completed = true
                guard loadID == id else { return }
                tokens[kind] = nil
                guard let raw, raw.string("@type") == "optionValueInteger", raw["value"] != nil else {
                    cancelReads(); loading = false; error = message ?? "无法读取抽奖限制，请重试"; return
                }
                limitValues[kind] = raw.int64("value")
                if limitValues.count == GiveawayLimitKind.allCases.count {
                    loading = false; loadID = nil
                    guard let limits else { error = "Telegram 返回的抽奖限制无效"; return }
                    let range = dateRange(limits)
                    draft.selectionDate = min(range.upperBound, max(range.lowerBound, draft.selectionDate))
                }
            }
            if let token, !completed, loadID == id { tokens[kind] = token }
            if loadID != id { break }
        }
    }

    private func cancelReads() {
        loadID = nil
        for token in tokens.values { store.cancelChatBoostReading(token) }
        tokens.removeAll()
    }
    private func close() { cancelReads(); confirmedDraft = nil; showChats = false; showCountries = false; dismiss() }
}

private struct GiveawayConfirmationSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let giveaway: PrepaidGiveawayData
    let draft: GiveawayDraft
    let confirm: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "确认启动抽奖")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(giveaway.title, systemImage: "gift.fill").font(.headline).foregroundStyle(.purple)
                    Text("发起聊天：\(store.title(for: chatID))")
                    Text("开奖时间：\(draft.selectionDate.formatted(date: .abbreviated, time: .shortened))")
                    Text("参与者：\(draft.onlyNewMembers ? "仅限新成员" : "所有符合条件的成员")")
                    Text("中奖者名单：\(draft.publicWinners ? "公开" : "不公开")")
                    if !draft.additionalChatIDs.isEmpty {
                        Text("还须加入以下聊天：").font(.headline)
                        ForEach(draft.additionalChatIDs, id: \.self) { id in Text(store.chat(by: id)?.title ?? "聊天 #\(id)") }
                    }
                    Text("国家／地区：" + (draft.countryCodes.isEmpty ? "不限" : draft.countryCodes.map(GiveawayCountry.name).joined(separator: "、")))
                    if !draft.prizeDescription.isEmpty { Text("附加奖品说明：\(draft.prizeDescription)") }
                    Text("确认后会使用这份已付款的奖品并在聊天中发布抽奖。启动后不能在此撤回或修改规则。")
                        .font(.subheadline).foregroundStyle(WeUIStyle.secondaryText)
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(action: confirm) {
                    Text("使用预付奖品并启动").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent).tint(.purple)
                .disabled(store.prepaidGiveawayLaunching != nil || !store.canLaunchPrepaidGiveaway(in: chatID))
                .padding(16).background(WeUIStyle.surface)
            }
        }
        .background(WeUIStyle.background)
    }
}

private struct GiveawayCountryPicker: View {
    @Binding var selected: [String]
    let maximum: Int
    @State private var query = ""
    private var countries: [GiveawayCountry] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? GiveawayCountry.all : GiveawayCountry.all.filter {
            $0.name.localizedCaseInsensitiveContains(value) || $0.id.localizedCaseInsensitiveContains(value)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "限定国家／地区", leadingTitle: "完成")
            Text("已选 \(selected.count)/\(maximum)；不选择时所有地区均可参与。")
                .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
            SearchBox(text: $query, prompt: "搜索国家或地区")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(countries) { country in
                        let checked = selected.contains(country.id)
                        Button {
                            if checked { selected.removeAll { $0 == country.id } }
                            else if selected.count < maximum { selected.append(country.id) }
                        } label: {
                            HStack {
                                Text(country.name).foregroundStyle(WeUIStyle.primaryText)
                                Spacer()
                                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(checked ? Color.purple : WeUIStyle.tertiaryText).accessibilityHidden(true)
                            }
                            .padding(16).frame(maxWidth: .infinity, minHeight: 52)
                            .background(WeUIStyle.surface).contentShape(Rectangle())
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle()).disabled(!checked && selected.count >= maximum)
                        .accessibilityValue(checked ? "已选择" : "未选择")
                        .accessibilityAddTraits(checked ? .isSelected : [])
                    }
                    if countries.isEmpty { EmptyState(text: "没有匹配的国家或地区") }
                }
            }
        }.background(WeUIStyle.background).tint(.purple)
    }
}

private struct GiveawayChatPicker: View {
    @Bindable var store: TelegramStore
    let targetChatID: Int64
    @Binding var selected: [Int64]
    let maximum: Int
    @State private var query = ""
    @State private var resultID: Int64?
    @State private var token: String?
    @State private var searchID: UUID?
    @State private var loading = false
    @State private var error: String?

    private var chats: [ChatItem] {
        var seen = Set<Int64>()
        let additional = (selected + (resultID.map { [$0] } ?? [])).compactMap { store.chat(by: $0) }
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (additional + store.chats + store.archivedChats).filter {
            $0.id != targetChatID && seen.insert($0.id).inserted && $0.supergroupID != nil
                && (selected.contains($0.id) || store.canLaunchPrepaidGiveaway(in: $0.id))
                && (value.isEmpty || $0.title.localizedCaseInsensitiveContains(value) || $0.id == resultID)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "附加聊天", leadingTitle: "完成")
            Text("已选 \(selected.count)/\(maximum)。只能选择你有抽奖发布权限的频道或超级群组。")
                .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
            SearchBox(text: $query, prompt: "聊天名称或公开用户名")
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("按公开用户名查找") { searchUsername() }.frame(minHeight: 44).disabled(loading)
            }
            if loading { ProgressView("正在查找") }
            if let error { Text(error).font(.footnote).foregroundStyle(WeUIStyle.warning).padding(12) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(chats) { chat in
                        let checked = selected.contains(chat.id)
                        Button {
                            if checked { selected.removeAll { $0 == chat.id } }
                            else if selected.count < maximum, store.canLaunchPrepaidGiveaway(in: chat.id) { selected.append(chat.id) }
                        } label: {
                            WeChatContactRow(name: chat.title, group: chat.isGroup, photoPath: chat.avatarPath,
                                             assetName: chat.avatarAssetName, selected: checked)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        .disabled(!checked && (selected.count >= maximum || !store.canLaunchPrepaidGiveaway(in: chat.id)))
                    }
                    if chats.isEmpty, !loading { EmptyState(text: "没有符合条件的聊天，可按公开用户名查找") }
                }
            }
        }
        .background(WeUIStyle.background)
        .onChange(of: query) { _, _ in cancel(); resultID = nil; error = nil }
        .onDisappear { cancel() }
    }
    private func searchUsername() {
        cancel(); error = nil; resultID = nil
        let id = UUID(); searchID = id; loading = true
        var completed = false
        let pending = store.requestChatBoost(.giveawayChat(query), chatID: targetChatID) { raw, message in
            completed = true
            guard searchID == id else { return }
            searchID = nil; token = nil; loading = false
            guard let raw, store.canLaunchPrepaidGiveaway(in: raw.int64("id")) else {
                error = message ?? "未找到具备抽奖发布权限的聊天"; return
            }
            resultID = raw.int64("id")
        }
        if !completed, searchID == id { token = pending }
    }
    private func cancel() {
        searchID = nil; loading = false
        if let token { store.cancelChatBoostReading(token) }
        token = nil
    }
}
