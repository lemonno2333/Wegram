import SwiftUI

struct CloseFriendsState {
    var userIDs: Set<Int64> = []
    var contactIDs: Set<Int64> = []
    var loading = false
    var loaded = false
    var saving = false
    var error: String?
    var revision = UUID()
}

/// This edits the account-wide Telegram list, independently of the story's audience.
struct CloseFriendsSheet: View {
    @Bindable var store: TelegramStore
    var telegramStyle = false
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int64>?
    @State private var query = ""
    @State private var confirmSave = false

    private var people: [ContactItem] {
        store.closeFriends.contactIDs.union(store.closeFriends.userIDs).map {
            ContactItem(id: $0, name: store.userNames[$0] ?? "用户 \($0)")
        }
        .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || String($0.id).contains(query) }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var canSave: Bool {
        selected != nil && store.closeFriends.loaded && !store.closeFriends.loading && !store.closeFriends.saving
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if telegramStyle {
                    TelegramMediaSheetHeader(title: "亲密好友", cancelEnabled: !store.closeFriends.saving,
                        actionTitle: store.closeFriends.saving ? "保存中…" : "完成", actionEnabled: canSave, action: commit)
                } else {
                    WeChatSheetHeader(title: "亲密好友", cancelEnabled: !store.closeFriends.saving,
                        actionTitle: store.closeFriends.saving ? "保存中…" : "完成", actionEnabled: canSave, action: commit)
                }
                ScrollView {
                    VStack(spacing: 16) {
                        Text("名单修改会影响所有使用“亲密好友可见”的动态，包括已发布的动态。只有 Telegram 联系人可以加入名单。")
                            .font(.system(size: 13)).foregroundStyle(secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if store.closeFriends.loading || (selected == nil && store.closeFriends.error == nil) {
                            ProgressView("正在读取名单…").frame(maxWidth: .infinity).padding()
                        } else if let selected {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass").foregroundStyle(secondary)
                                TextField("搜索联系人", text: $query)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                            }.padding(12).background(surface, in: RoundedRectangle(cornerRadius: 8))
                            Text("已选 \(selected.count) 人").font(.system(size: 13))
                                .foregroundStyle(secondary).frame(maxWidth: .infinity, alignment: .leading)
                            LazyVStack(spacing: 0) {
                                ForEach(people) { person in
                                    Button {
                                        if selected.contains(person.id) { self.selected?.remove(person.id) }
                                        else if store.closeFriends.contactIDs.contains(person.id) { self.selected?.insert(person.id) }
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: selected.contains(person.id) ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 23))
                                                .foregroundStyle(selected.contains(person.id) ? accent : secondary)
                                            Avatar(name: person.name, group: false, size: 36, photoPath: store.avatarPath(for: person.id))
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(person.name).foregroundStyle(primary)
                                                if !store.closeFriends.contactIDs.contains(person.id) {
                                                    Text("已不在联系人中，可从名单移除").font(.system(size: 12)).foregroundStyle(secondary)
                                                }
                                            }
                                            Spacer(minLength: 0)
                                        }.padding(.horizontal, 16).frame(minHeight: 60).background(surface)
                                    }
                                    .buttonStyle(WeUICellButtonStyle())
                                    .accessibilityAddTraits(selected.contains(person.id) ? .isSelected : [])
                                    if person.id != people.last?.id { Divider().padding(.leading, 60) }
                                }
                                if people.isEmpty {
                                    Text(query.isEmpty ? "暂无 Telegram 联系人" : "没有匹配的联系人")
                                        .foregroundStyle(secondary).padding(24)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            Text(selected.isEmpty ? "当前未选择任何人。保存后，亲密好友名单将为空。" : "保存后，名单将用于所有亲密好友动态。")
                                .font(.system(size: 13)).foregroundStyle(secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let error = store.closeFriends.error {
                            Text(error).font(.system(size: 14)).foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if !store.closeFriends.loaded {
                                Button("重新读取名单") { store.loadCloseFriends(refresh: true) }.tint(accent)
                            }
                        }
                    }.padding(16).disabled(store.closeFriends.saving)
                }
            }
            .background(canvas).toolbar(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(telegramStyle ? .dark : .light)
        .foregroundStyle(primary).tint(accent)
        .interactiveDismissDisabled(store.closeFriends.saving)
        .task { store.loadCloseFriends(refresh: true) }
        .onChange(of: store.closeFriends.revision) { _, _ in
            if selected == nil, store.closeFriends.loaded { selected = store.closeFriends.userIDs }
        }
        .alert("更新亲密好友名单？", isPresented: $confirmSave) {
            Button("取消", role: .cancel) {}
            Button("保存名单") {
                guard let selected else { return }
                store.setCloseFriends(selected) { if $0 == nil { dismiss() } }
            }
        } message: { Text("名单将保存到 Telegram，并用于所有亲密好友动态。当前选择 \(selected?.count ?? 0) 人。") }
    }
    private func commit() { if selected == store.closeFriends.userIDs { dismiss() } else { confirmSave = true } }
    private var primary: Color { telegramStyle ? .white : WeUIStyle.primaryText }
    private var secondary: Color { telegramStyle ? .white.opacity(0.65) : WeUIStyle.secondaryText }
    private var surface: Color { telegramStyle ? TelegramMediaStyle.panel : WeUIStyle.surface }
    private var canvas: Color { telegramStyle ? .black : WeColors.canvas }
    private var accent: Color { telegramStyle ? TelegramMediaStyle.accent : WeColors.green }

}
