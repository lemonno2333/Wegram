import SwiftUI

/// Account credentials returned by TDLib. IDs are opaque, not device/session IDs.
struct LoginPasskey: Identifiable, Equatable {
    let id: String
    let name: String
    let addedAt: Date?
    let lastUsedAt: Date?

    init?(raw: [String: Any]) {
        guard let id = raw["id"] as? String, !id.isEmpty else { return nil }
        self.id = id
        let name = raw.string("name").trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.isEmpty ? "未命名的通行密钥" : name
        let added = raw.int64("addition_date"), used = raw.int64("last_usage_date")
        addedAt = added > 0 ? Date(timeIntervalSince1970: TimeInterval(added)) : nil
        lastUsedAt = used > 0 ? Date(timeIntervalSince1970: TimeInterval(used)) : nil
    }
}

/// WeUI grouped security cells; Telegram's credential metadata and revoke semantics.
/// Tap is the sole management action: no duplicate swipe, context-menu or toolbar delete.
struct LoginPasskeysView: View {
    @Bindable var store: TelegramStore
    @State private var selected: Selection?

    private struct Selection {
        let passkey: LoginPasskey
        let scope: UUID
    }

    private var busy: Bool { store.loginPasskeysLoading || store.removingLoginPasskeyID != nil }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "通行密钥")
            ScrollView {
                LazyVStack(spacing: 0) {
                    Text("管理可用于登录此 Telegram 账号的通行密钥。撤销密钥不会退出已登录的设备。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)

                    if store.loginPasskeysLoading && store.loginPasskeys.isEmpty {
                        ProgressView("正在读取通行密钥…").padding(24)
                    }
                    if let error = store.loginPasskeysError {
                        Text(error + "\n请下拉刷新，确认服务器上的最新状态。")
                            .font(.footnote).foregroundStyle(WeUIStyle.warning)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    }
                    if store.loginPasskeysLoaded && store.loginPasskeys.isEmpty {
                        EmptyState(text: "尚未添加通行密钥")
                    }
                    if !store.loginPasskeys.isEmpty {
                        WeChatSectionHeader(title: store.loginPasskeysLoaded ? "已添加的通行密钥" : "上次读取的通行密钥")
                        ForEach(store.loginPasskeys) { passkey in
                            Button {
                                selected = Selection(passkey: passkey, scope: store.loginPasskeysScope)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "key.fill")
                                        .font(.title3).foregroundStyle(WeUIStyle.brand)
                                        .frame(width: 32).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(passkey.name).font(.body).foregroundStyle(WeUIStyle.primaryText)
                                        Text(passkey.addedAt.map { "添加于 \(dateText($0))" } ?? "添加时间未知")
                                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                                        Text(passkey.lastUsedAt.map { "上次使用：\(dateText($0))" } ?? "尚未用于登录")
                                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                                    }.fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                    if store.removingLoginPasskeyID == passkey.id {
                                        ProgressView().accessibilityLabel("正在撤销")
                                    } else {
                                        WeUIAccessory()
                                    }
                                }
                                .padding(16).frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                                .background(WeUIStyle.surface)
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 60) }
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            .disabled(busy || !store.loginPasskeysLoaded)
                            .accessibilityElement(children: .combine)
                            .accessibilityHint("查看撤销确认")
                        }
                    }
                    Text("当前版本可查看和撤销已有密钥，暂不支持创建密钥或使用密钥登录。可在支持此功能的 Telegram 官方客户端添加后，下拉刷新此列表。\n\n这里撤销的是 Telegram 登录授权，不会删除 iCloud 钥匙串或其他密码管理器中保存的密钥。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }.padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
            .refreshable {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.loadLoginPasskeys { continuation.resume() }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadLoginPasskeys() }
        .onChange(of: store.loginPasskeysScope) { selected = nil }
        .alert("撤销通行密钥？", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
               presenting: selected) { selection in
            Button("撤销通行密钥", role: .destructive) {
                store.removeLoginPasskey(selection.passkey.id, scope: selection.scope)
            }
            Button("取消", role: .cancel) {}
        } message: { selection in
            Text("撤销「\(selection.passkey.name)」后，它将不能再用于登录此 Telegram 账号。请确保仍可通过其他方式登录。已登录的设备不会退出，密码管理器中的密钥也不会被删除。")
        }
    }

    private func dateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
