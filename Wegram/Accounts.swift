import SwiftUI
import Combine

struct AccountRecord: Codable, Identifiable, Equatable {
    let id: String
    var userID: Int64 = 0
    var name = ""
    var phone = ""
    var authorized = false

    static func isValidID(_ id: String) -> Bool { id == "legacy" || UUID(uuidString: id) != nil }
}

/// One TDLib client and one state graph per account, as in Telegram's AccountManager.
/// The original installation keeps its paths and encryption key without moving an open database.
@MainActor
final class AccountManager: ObservableObject {
    @Published private(set) var records: [AccountRecord]
    @Published private(set) var selectedID: String
    private(set) var stores: [String: TelegramStore] = [:]
    private let defaults: UserDefaults
    private let makeStore: @MainActor (String, UserDefaults) -> TelegramStore
    private var started = false
    private var token: Data?
    @Published private(set) var addingAccountID: String?
    private var returnAccountID: String?
    var current: TelegramStore { stores[selectedID]! }

    init(defaults: UserDefaults = .standard,
         makeStore: @escaping @MainActor (String, UserDefaults) -> TelegramStore = {
             TelegramStore(accountID: $0, sessionDefaults: $1)
         }) {
        self.defaults = defaults; self.makeStore = makeStore
        let saved = defaults.data(forKey: "wegram-accounts-v1")
            .flatMap { try? JSONDecoder().decode([AccountRecord].self, from: $0) } ?? []
        var seen = Set<String>()
        let restored = saved.filter { AccountRecord.isValidID($0.id) && seen.insert($0.id).inserted }
        let restoredRecords = restored.isEmpty ? [AccountRecord(id: "legacy")] : restored
        let selected = defaults.string(forKey: "wegram-selected-account") ?? "legacy"
        self.records = restoredRecords
        self.selectedID = restoredRecords.contains { $0.id == selected } ? selected : restoredRecords[0].id
        for record in records { attach(record.id) }
        updateSelection()
    }

    private func attach(_ id: String) {
        let preferences: UserDefaults
        if id == "legacy" { preferences = defaults }
        else { preferences = UserDefaults(suiteName: "com.leo.wegram.account.\(id)")! }
        let store = makeStore(id, preferences)
        stores[id] = store
        store.onIdentityChanged = { [weak self] in self?.identified(id) }
        store.onLoggedOut = { [weak self] in self?.removeClosedAccount(id) }
        // Views observe each store directly; only call routing needs to watch every account.
        store.callManager.onActiveCallChange = { [weak self] in
            DispatchQueue.main.async { self?.routeIncomingCall(for: id) }
        }
    }

    func start() {
        guard !started else { return }; started = true
        #if DEBUG
        if PreviewData.isRequested { PreviewData.load(into: current); return }
        #endif
        for store in stores.values { store.start() }
    }

    func select(_ id: String) {
        guard stores[id] != nil, selectedID != id else { return }
        guard !current.hasOngoingCall else { current.showToast("请先结束当前通话"); return }
        selectedID = id; updateSelection(); save()
    }

    private func routeIncomingCall(for id: String) {
        guard id != selectedID, let store = stores[id], let call = store.callManager.activeCall,
              !call.isOutgoing, !call.phase.isEnded else { return }
        if stores.contains(where: { $0.key != id && $0.value.hasOngoingCall }) {
            store.callManager.hangUp()
        } else {
            select(id)
        }
    }

    func addAccount() {
        guard addingAccountID == nil, !stores.values.contains(where: { $0.hasOngoingCall }) else {
            current.showToast("请先结束通话或完成当前账号登录"); return
        }
        returnAccountID = selectedID
        let id = UUID().uuidString
        records.append(AccountRecord(id: id)); attach(id)
        addingAccountID = id; select(id); current.start()
    }

    func cancelAddingAccount() {
        guard let id = addingAccountID, let store = stores[id], !store.hasAuthorizedSession else { return }
        addingAccountID = nil
        if let back = returnAccountID { select(back) }
        returnAccountID = nil
        store.onClosed = { [weak self] in self?.removeClosedAccount(id) }
        store.closeForTermination()
    }

    private func identified(_ id: String) {
        guard let store = stores[id], store.myUserID > 0, let index = records.firstIndex(where: { $0.id == id }) else { return }
        if let existing = records.first(where: { $0.id != id && $0.userID == store.myUserID && $0.authorized }) {
            store.logOut(); select(existing.id)
            current.showToast("此账号已登录，已切换到现有账号")
            return
        }
        records[index] = AccountRecord(id: id, userID: store.myUserID, name: store.myName,
                                       phone: store.myPhone, authorized: true)
        if addingAccountID == id { addingAccountID = nil; returnAccountID = nil }
        refreshPushAccounts(); save()
    }

    private func removeClosedAccount(_ id: String) {
        guard stores[id] != nil else { return }
        let outgoingDirectory = stores[id]?.outgoingDirectory
        stores[id] = nil; records.removeAll { $0.id == id }
        if addingAccountID == id { addingAccountID = nil }
        if records.isEmpty {
            let next = UUID().uuidString
            records = [AccountRecord(id: next)]; attach(next)
            selectedID = next
            if started { current.start() }
        } else if selectedID == id {
            selectedID = records.first(where: { $0.authorized })?.id ?? records[0].id
        }
        updateSelection(); refreshPushAccounts(); save()
        // TDLib has confirmed Closed before any local directory is removed.
        if let outgoingDirectory { try? FileManager.default.removeItem(at: outgoingDirectory) }
        if id != "legacy" {
            try? FileManager.default.removeItem(at: TelegramStore.accountDirectory(id))
            UserDefaults.standard.removePersistentDomain(forName: "com.leo.wegram.account.\(id)")
        }
    }

    private func updateSelection() {
        for (id, store) in stores { store.isSelectedAccount = id == selectedID }
        current.syncAppIconWithDisguiseMode()
    }

    func applicationDidBecomeActive(clearNotifications: () -> Void = SystemNotifications.dismissAll) {
        for store in stores.values { store.dismissSystemNotifications() }
        clearNotifications()
        current.syncAppIconWithDisguiseMode()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: "wegram-accounts-v1") }
        defaults.set(selectedID, forKey: "wegram-selected-account")
    }

    private func refreshPushAccounts() {
        let ids = records.filter(\.authorized).map(\.userID)
        for store in stores.values {
            store.refreshPushAccountList(ids)
            if let token { store.setApnsDeviceToken(token) }
        }
    }

    func setPushToken(_ data: Data) {
        token = data; refreshPushAccounts()
    }

    func processPush(_ payload: [AnyHashable: Any], completion: @escaping () -> Void = {}) {
        // TDLib validates/decrypts the receiver id; unknown recipients produce no updates.
        let group = DispatchGroup()
        for store in stores.values {
            group.enter()
            store.processPushPayload(payload) { group.leave() }
        }
        group.notify(queue: .main, execute: completion)
    }

    /// A tapped notification is either one Wegram posted (`wegram_account_id`/`wegram_chat_id`)
    /// or a raw Telegram push shown by iOS. For the latter the account comes from TDLib's push
    /// receiver id and the chat from `from_id`/`chat_id`/`channel_id`, as Telegram-iOS does.
    func openNotification(_ info: [AnyHashable: Any]) {
        guard let (id, chatID) = notificationTarget(info) else { return }
        select(id)
        guard selectedID == id, let store = stores[id] else { return }
        store.openChatFromNotification(chatID)
    }

    func notificationTarget(_ info: [AnyHashable: Any],
                            receiverID: ([AnyHashable: Any]) -> Int64? = PushReceiver.id(for:)) -> (String, Int64)? {
        let chatID = NotificationAvatarStore.chatID(fromPushPayload: info)
            ?? (info["wegram_chat_id"] as? NSNumber)?.int64Value
        guard let chatID, chatID != 0 else { return nil }
        // A raw push's server identity outranks hints written by older avatar extensions.
        if NotificationAvatarStore.chatID(fromPushPayload: info) != nil {
            if let userID = SystemNotifications.integer(SystemNotifications.pushField("user_id", in: info)), userID > 0 {
                guard let match = records.first(where: { $0.userID == userID || stores[$0.id]?.myUserID == userID }) else { return nil }
                return (match.id, chatID)
            }
            if let receiver = receiverID(info), receiver != 0 {
                guard let match = stores.first(where: { $0.value.pushReceiverID == receiver }) else { return nil }
                return (match.key, chatID)
            }
            // An unidentifiable raw push must not open the same chat in the wrong account.
            return stores.count == 1 ? (selectedID, chatID) : nil
        }
        if let id = info["wegram_account_id"] as? String, stores[id] != nil { return (id, chatID) }
        return (selectedID, chatID)
    }

    func close() { for store in stores.values { store.closeForTermination() } }
}

private struct AccountManagerKey: EnvironmentKey {
    static let defaultValue: AccountManager? = nil
}
extension EnvironmentValues {
    var accountManager: AccountManager? {
        get { self[AccountManagerKey.self] }
        set { self[AccountManagerKey.self] = newValue }
    }
}

struct AccountSwitcherView: View {
    @ObservedObject var accounts: AccountManager

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "切换账号")
            ScrollView {
                VStack(spacing: 16) {
                    Text("轻触账号头像即可切换")
                        .font(.subheadline).foregroundStyle(WeUIStyle.secondaryText).padding(.top, 28)
                    VStack(spacing: 0) {
                        ForEach(accounts.records.filter(\.authorized)) { record in
                            Button { accounts.select(record.id) } label: {
                                HStack(spacing: 16) {
                                    Avatar(name: record.name, group: false, size: 56,
                                           photoPath: accounts.stores[record.id]?.userAvatarPaths[record.userID])
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(record.name.isEmpty ? "Telegram 用户" : record.name)
                                            .font(.body).foregroundStyle(WeUIStyle.primaryText)
                                        if !record.phone.isEmpty {
                                            Text("+\(record.phone)").font(.subheadline).foregroundStyle(WeUIStyle.secondaryText)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    if record.id == accounts.selectedID {
                                        Label("当前账号", systemImage: "checkmark.circle.fill")
                                            .font(.caption).foregroundStyle(WeColors.green)
                                    } else if let count = accounts.stores[record.id]?.totalUnreadCount, count > 0 {
                                        WeUIBadge(text: count > 99 ? "99+" : "\(count)")
                                    }
                                }
                                .padding(20).frame(maxWidth: .infinity, minHeight: 88)
                                .background(WeUIStyle.surface)
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 92) }
                            }
                            .accessibilityLabel("\(record.name)，\(record.id == accounts.selectedID ? "当前账号" : "切换账号")")
                        }
                    }
                    Button { accounts.addAccount() } label: {
                        Label("添加账号", systemImage: "plus.circle")
                            .font(.body).foregroundStyle(WeColors.green)
                            .frame(maxWidth: .infinity, minHeight: 56).background(WeUIStyle.surface)
                    }
                    Text("切换不会退出登录，其他账号仍可接收消息。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(.horizontal, 20)
                }
                .padding(.bottom, 24)
            }
            .buttonStyle(WeUICellButtonStyle())
        }
        .background(WeUIStyle.background).toolbar(.hidden, for: .navigationBar)
    }
}
