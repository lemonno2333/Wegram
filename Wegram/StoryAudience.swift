import SwiftUI

/// TDLib keeps exclusions for everyone/contacts and inclusions for selected users.
struct StoryPrivacy: Hashable, Codable {
    enum Audience: String, CaseIterable, Identifiable, Codable {
        case everyone, contacts, closeFriends, selectedUsers
        var id: String { rawValue }
        var title: String {
            switch self {
            case .everyone: return "公开"
            case .contacts: return "联系人可见"
            case .closeFriends: return "亲密好友可见"
            case .selectedUsers: return "部分人可见"
            }
        }
        var detail: String {
            switch self {
            case .everyone: return "所有人都可以查看，可排除指定用户"
            case .contacts: return "Telegram 联系人可以查看，可排除指定用户"
            case .closeFriends: return "使用 Telegram 已设置的亲密好友名单"
            case .selectedUsers: return "仅选中的用户可以查看"
            }
        }
        var type: String {
            switch self {
            case .everyone: return "storyPrivacySettingsEveryone"
            case .contacts: return "storyPrivacySettingsContacts"
            case .closeFriends: return "storyPrivacySettingsCloseFriends"
            case .selectedUsers: return "storyPrivacySettingsSelectedUsers"
            }
        }
    }
    let audience: Audience
    let userIDs: [Int64]
    init(_ audience: Audience, userIDs: [Int64] = []) {
        self.audience = audience
        self.userIDs = audience == .closeFriends ? [] : Array(Set(userIDs.filter { $0 > 0 })).sorted()
    }
    static func parse(_ raw: [String: Any]) -> StoryPrivacy? {
        guard let audience = Audience.allCases.first(where: { $0.type == raw.string("@type") }) else { return nil }
        let field = audience == .selectedUsers ? "user_ids" : "except_user_ids"
        let ids = raw.array(field).compactMap { ($0 as? NSNumber)?.int64Value }
        return StoryPrivacy(audience, userIDs: ids)
    }
    var tdlib: [String: Any] {
        var result: [String: Any] = ["@type": audience.type]
        if audience != .closeFriends { result[audience == .selectedUsers ? "user_ids" : "except_user_ids"] = userIDs }
        return result
    }
    var isValid: Bool { audience != .selectedUsers || !userIDs.isEmpty }
    var summary: String {
        guard !userIDs.isEmpty else { return audience.title }
        return audience == .selectedUsers ? "部分人可见（\(userIDs.count) 人）" : "\(audience.title) · 排除 \(userIDs.count) 人"
    }
}

/// One entry in the composer and one in the viewer's More menu; both use this editor.
struct StoryAudienceSheet: View {
    @Bindable var store: TelegramStore
    let storyID: StoryFullID?
    let telegramStyle: Bool
    let onSelect: (StoryPrivacy) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var audience: StoryPrivacy.Audience
    @State private var exclusions: [StoryPrivacy.Audience: Set<Int64>]
    @State private var showPeople = false
    @State private var showCloseFriends = false
    @State private var saving = false
    @State private var error: String?

    init(store: TelegramStore, initial: StoryPrivacy, storyID: StoryFullID? = nil, telegramStyle: Bool = false,
         onSelect: @escaping (StoryPrivacy) -> Void = { _ in }) {
        self.store = store; self.storyID = storyID; self.onSelect = onSelect; self.telegramStyle = telegramStyle
        _audience = State(initialValue: initial.audience)
        _exclusions = State(initialValue: [initial.audience: Set(initial.userIDs)])
    }
    private var selection: StoryPrivacy { StoryPrivacy(audience, userIDs: Array(exclusions[audience] ?? [])) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if telegramStyle {
                    TelegramMediaSheetHeader(title: "谁可以看", cancelEnabled: !saving, actionTitle: saving ? "保存中…" : "完成", actionEnabled: selection.isValid && !saving, action: save)
                } else {
                    WeChatSheetHeader(title: "谁可以看", cancelEnabled: !saving, actionTitle: saving ? "保存中…" : "完成", actionEnabled: selection.isValid && !saving, action: save)
                }
                ScrollView {
                    VStack(spacing: 16) {
                        VStack(spacing: 0) {
                            ForEach(StoryPrivacy.Audience.allCases) { option in
                                Button {
                                    audience = option; error = nil
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: audience == option ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 23))
                                            .foregroundStyle(audience == option ? accent : secondary)
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(option.title).font(.system(size: 17)).foregroundStyle(primary)
                                            Text(option.detail).font(.system(size: 13)).foregroundStyle(secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(16).frame(minHeight: 72)
                                    .background(surface)
                                }
                                .buttonStyle(WeUICellButtonStyle())
                                .accessibilityAddTraits(audience == option ? .isSelected : [])
                                if option != .selectedUsers { WeChatSeparator(inset: 51) }
                            }
                        }
                        if audience != .closeFriends {
                            Button { showPeople = true } label: {
                                HStack {
                                    Text(audience == .selectedUsers ? "选择可见用户" : "不给谁看")
                                        .foregroundStyle(primary)
                                    Spacer()
                                    Text("\(selection.userIDs.count) 人").foregroundStyle(secondary)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16).frame(minHeight: 54).background(surface)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                        }
                        if audience == .closeFriends {
                            Button { showCloseFriends = true } label: {
                                HStack {
                                    Text("管理亲密好友").foregroundStyle(primary)
                                    Spacer()
                                    WeUIAccessory()
                                }.padding(.horizontal, 16).frame(minHeight: 54).background(surface)
                            }.buttonStyle(WeUICellButtonStyle())
                        }
                        Text(audience == .closeFriends
                             ? "使用账号的亲密好友名单。名单单独保存，取消本页不会撤回已保存的名单修改。"
                             : (audience == .selectedUsers && !selection.isValid ? "请至少选择一位可见用户。" : "范围按 Telegram 的隐私规则生效。"))
                            .font(.system(size: 13)).foregroundStyle(secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                        if let error {
                            Text(error).font(.system(size: 14)).foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                                .accessibilityLabel("保存失败：\(error)")
                        }
                        if saving { ProgressView().accessibilityLabel("正在保存可见范围") }
                    }
                    .padding(.vertical, 16).disabled(saving)
                }
                .background(canvas)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showPeople) {
                StoryAudiencePeople(store: store, title: audience == .selectedUsers ? "选择可见用户" : "不给谁看",
                                    initial: exclusions[audience] ?? [], telegramStyle: telegramStyle) { exclusions[audience] = $0 }
            }
        }
        .sheet(isPresented: $showCloseFriends) { CloseFriendsSheet(store: store, telegramStyle: telegramStyle) }
        .interactiveDismissDisabled(saving)
        .preferredColorScheme(telegramStyle ? .dark : .light)
    }
    private var primary: Color { telegramStyle ? .white : WeUIStyle.primaryText }
    private var secondary: Color { telegramStyle ? .white.opacity(0.65) : WeUIStyle.secondaryText }
    private var surface: Color { telegramStyle ? TelegramMediaStyle.panel : WeUIStyle.surface }
    private var canvas: Color { telegramStyle ? Color(white: 0.04) : WeColors.canvas }
    private var accent: Color { telegramStyle ? TelegramMediaStyle.accent : WeColors.green }
    private func save() {
        guard selection.isValid, !saving else { return }
        let value = selection
        if let storyID {
            saving = true; error = nil
            store.setStoryPrivacy(storyID, privacy: value) { message in
                saving = false
                if let message { error = message } else { onSelect(value); dismiss() }
            }
        } else { onSelect(value); dismiss() }
    }
}

private struct StoryAudiencePeople: View {
    @Bindable var store: TelegramStore
    let telegramStyle: Bool
    let title: String
    let onSelect: (Set<Int64>) -> Void
    let retainedIDs: Set<Int64>
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int64>
    @State private var query = ""
    init(store: TelegramStore, title: String, initial: Set<Int64>, telegramStyle: Bool = false, onSelect: @escaping (Set<Int64>) -> Void) {
        self.store = store; self.telegramStyle = telegramStyle; self.title = title; self.onSelect = onSelect; self.retainedIDs = initial
        _selected = State(initialValue: initial)
    }
    private var people: [ContactItem] {
        var contacts = Dictionary(store.contacts.filter { $0.id != store.myUserID }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Preserve exclusions/inclusions that are no longer in the address book.
        for id in retainedIDs.union(selected) where contacts[id] == nil {
            contacts[id] = ContactItem(id: id, name: store.userNames[id] ?? "用户 \(id)")
        }
        return contacts.values.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || String($0.id).contains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var body: some View {
        List {
            Section {
                ForEach(people) { person in
                    Button {
                        if selected.contains(person.id) { selected.remove(person.id) } else { selected.insert(person.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selected.contains(person.id) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 23))
                                .foregroundStyle(selected.contains(person.id) ? (telegramStyle ? TelegramMediaStyle.accent : WeColors.green) : (telegramStyle ? Color.white.opacity(0.65) : WeUIStyle.tertiaryText))
                            Avatar(name: person.name, group: false, size: 36, photoPath: store.avatarPath(for: person.id))
                            Text(person.name).foregroundStyle((telegramStyle ? Color.white : WeUIStyle.primaryText))
                        }.frame(minHeight: 44)
                    }
                    .accessibilityAddTraits(selected.contains(person.id) ? .isSelected : [])
                }
            } footer: {
                Text("已选 \(selected.count) 人。已选的非联系人会保留在列表中。")
            }
            if people.isEmpty { Text(query.isEmpty ? "暂无联系人" : "没有匹配的用户").foregroundStyle((telegramStyle ? Color.white.opacity(0.65) : WeUIStyle.secondaryText)) }
        }
        .searchable(text: $query, prompt: "搜索联系人")
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { onSelect(selected); dismiss() }.tint((telegramStyle ? TelegramMediaStyle.accent : WeColors.green)) } }
        .task { store.loadContactsIfNeeded() }
    }
}
