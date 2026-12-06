// Privacy & security, adapted from Telegram-iOS's PrivacySettingsController,
// PrivacyRuleController, TwoStepVerificationController and BlockedUsersController.
// Wegram renders them with the WeUI cell vocabulary used across the app.

import SwiftUI

/// TDLib userLink: the 免付费消息链接 the current user shares so others can message
/// without paying the paid-message fee.
struct UserLinkItem: Equatable {
    let url: String
    let expiresIn: Int32
    let canGetPermanentLink: Bool
}

/// One userPrivacySetting the privacy page can edit.
struct PrivacySettingEntry: Identifiable {
    let title: String
    let setting: String
    let detail: String
    var id: String { setting }
}

private let privacyEntries: [PrivacySettingEntry] = [
    PrivacySettingEntry(title: "手机号", setting: "userPrivacySettingShowPhoneNumber", detail: "谁可以看到我的手机号"),
    PrivacySettingEntry(title: "最后上线时间", setting: "userPrivacySettingShowStatus", detail: "谁可以看到我的在线状态"),
    PrivacySettingEntry(title: "头像", setting: "userPrivacySettingShowProfilePhoto", detail: "谁可以看到我的头像"),
    PrivacySettingEntry(title: "简介", setting: "userPrivacySettingShowBio", detail: "谁可以看到我的简介"),
    PrivacySettingEntry(title: "转发消息", setting: "userPrivacySettingShowLinkInForwardedMessages", detail: "转发我的消息时是否显示链接"),
    PrivacySettingEntry(title: "通话", setting: "userPrivacySettingAllowCalls", detail: "谁可以给我打电话"),
    PrivacySettingEntry(title: "语音消息", setting: "userPrivacySettingAllowPrivateVoiceAndVideoNoteMessages", detail: "谁可以给我发送语音和视频消息"),
    PrivacySettingEntry(title: "群组和频道", setting: "userPrivacySettingAllowChatInvites", detail: "谁可以邀请我加入群组和频道"),
    PrivacySettingEntry(title: "通过手机号找到我", setting: "userPrivacySettingAllowFindingByPhoneNumber", detail: "谁可以通过手机号找到我"),
]

private enum PrivacyBase: String, CaseIterable {
    case everybody = "所有人"
    case contacts = "我的联系人"
    case nobody = "无人"
}

private func privacyBase(for rules: [[String: Any]]) -> PrivacyBase {
    let types = rules.map { $0.string("@type") }
    if types.contains("userPrivacySettingRuleAllowAll") { return .everybody }
    if types.contains("userPrivacySettingRuleAllowContacts") { return .contacts }
    if types.contains("userPrivacySettingRuleRestrictAll") { return .nobody }
    return .everybody
}

private func privacyUserIDs(_ rule: [String: Any]) -> [Int64] {
    (rule["user_ids"] as? [Any])?.compactMap { ($0 as? NSNumber)?.int64Value } ?? []
}

/// 设置 → 隐私: privacy rules, blocked users and the unpaid-message link. Sign-in security
/// (password, passkeys, devices, deletion) lives in 设置 → 账号与安全, as in WeChat.
struct PrivacySecurityView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "隐私")
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatSectionHeader(title: "隐私")
                    ForEach(privacyEntries) { entry in
                        NavigationLink(destination: PrivacyRuleEditorView(store: store, entry: entry)) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                        .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                    Text(entry.detail)
                                        .font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Text(privacyBase(for: store.privacyRules[entry.setting] ?? []).rawValue)
                                    .font(.system(size: 15)).foregroundStyle(WeUIStyle.secondaryText)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 58)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    WeChatSectionHeader(title: "通讯录黑名单")
                    NavigationLink(destination: BlockedUsersView(store: store)) {
                        WeChatSettingRow(title: "已屏蔽用户", showsSeparator: false)
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    WeChatSectionHeader(title: "付费消息")
                    NavigationLink(destination: UnpaidMessagesLinkView(store: store)) {
                        WeChatSettingRow(title: "免付费消息链接", showsSeparator: false)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    Text("生成链接，让打开它的人免费给你发消息。")
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadPrivacySettings() }
    }
}

/// Three-way privacy rule editor (所有人 / 我的联系人 / 无人) with user exceptions.
struct PrivacyRuleEditorView: View {
    @Bindable var store: TelegramStore
    let entry: PrivacySettingEntry
    @State private var showAddException = false

    private var rules: [[String: Any]] { store.privacyRules[entry.setting] ?? [] }

    private var allowUserIDs: [Int64] {
        rules.filter { $0.string("@type") == "userPrivacySettingRuleAllowUsers" }.flatMap(privacyUserIDs)
    }
    private var restrictUserIDs: [Int64] {
        rules.filter { $0.string("@type") == "userPrivacySettingRuleRestrictUsers" }.flatMap(privacyUserIDs)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: entry.title)
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatSectionHeader(title: entry.detail)
                    ForEach(PrivacyBase.allCases, id: \.self) { option in
                        Button { setBase(option) } label: {
                            HStack(spacing: 12) {
                                Text(option.rawValue)
                                    .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                if privacyBase(for: rules) == option {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(WeColors.green)
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 54)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    if !allowUserIDs.isEmpty {
                        WeChatSectionHeader(title: "始终允许")
                        ForEach(allowUserIDs, id: \.self) { id in
                            exceptionRow(id: id, allow: true)
                        }
                    }
                    if !restrictUserIDs.isEmpty {
                        WeChatSectionHeader(title: "始终禁止")
                        ForEach(restrictUserIDs, id: \.self) { id in
                            exceptionRow(id: id, allow: false)
                        }
                    }

                    Button { showAddException = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 20)).foregroundStyle(WeColors.green)
                            Text("添加例外")
                                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 54)
                        .background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    .padding(.top, 10)
                }
                .padding(.bottom, 24)
            }
            .disabled(store.privacyRuleWrites.contains(entry.setting))
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showAddException) {
            PrivacyExceptionPicker(store: store, excluded: Set(allowUserIDs + restrictUserIDs)) { userID, allow in
                addException(userID: userID, allow: allow)
            }
        }
    }

    private func exceptionRow(id: Int64, allow: Bool) -> some View {
        HStack(spacing: 12) {
            Avatar(name: store.userNames[id] ?? "用户", group: false, size: 36,
                   photoPath: store.userAvatarPaths[id])
            Text(store.userNames[id] ?? "用户 \(id)")
                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
            Spacer(minLength: 0)
            Button {
                removeException(userID: id, allow: allow)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 20)).foregroundStyle(WeUIStyle.warning)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除例外")
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 64) }
    }

    private func setBase(_ base: PrivacyBase) {
        var newRules: [[String: Any]] = []
        switch base {
        case .everybody: newRules.append(["@type": "userPrivacySettingRuleAllowAll"])
        case .contacts: newRules.append(["@type": "userPrivacySettingRuleAllowContacts"])
        case .nobody: newRules.append(["@type": "userPrivacySettingRuleRestrictAll"])
        }
        newRules.append(contentsOf: rules.filter {
            let type = $0.string("@type")
            return type == "userPrivacySettingRuleAllowUsers" || type == "userPrivacySettingRuleRestrictUsers"
        })
        store.setPrivacyRules(entry.setting, rules: newRules)
    }

    private func addException(userID: Int64, allow: Bool) {
        var newRules = rules.filter {
            let type = $0.string("@type")
            return type != "userPrivacySettingRuleAllowUsers" && type != "userPrivacySettingRuleRestrictUsers"
        }
        var allowIDs = allowUserIDs
        var restrictIDs = restrictUserIDs
        if allow { restrictIDs.removeAll { $0 == userID }; if !allowIDs.contains(userID) { allowIDs.append(userID) } }
        else { allowIDs.removeAll { $0 == userID }; if !restrictIDs.contains(userID) { restrictIDs.append(userID) } }
        if !allowIDs.isEmpty { newRules.append(["@type": "userPrivacySettingRuleAllowUsers", "user_ids": allowIDs]) }
        if !restrictIDs.isEmpty { newRules.append(["@type": "userPrivacySettingRuleRestrictUsers", "user_ids": restrictIDs]) }
        store.setPrivacyRules(entry.setting, rules: newRules)
    }

    private func removeException(userID: Int64, allow: Bool) {
        var newRules = rules.filter {
            let type = $0.string("@type")
            return type != "userPrivacySettingRuleAllowUsers" && type != "userPrivacySettingRuleRestrictUsers"
        }
        var allowIDs = allowUserIDs; allowIDs.removeAll { $0 == userID }
        var restrictIDs = restrictUserIDs; restrictIDs.removeAll { $0 == userID }
        if !allowIDs.isEmpty { newRules.append(["@type": "userPrivacySettingRuleAllowUsers", "user_ids": allowIDs]) }
        if !restrictIDs.isEmpty { newRules.append(["@type": "userPrivacySettingRuleRestrictUsers", "user_ids": restrictIDs]) }
        store.setPrivacyRules(entry.setting, rules: newRules)
    }
}

/// Picks a contact to add as an "always allow" / "always block" privacy exception.
private struct PrivacyExceptionPicker: View {
    @Bindable var store: TelegramStore
    let excluded: Set<Int64>
    let onSelect: (Int64, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var allow = true

    private var contacts: [ContactItem] {
        store.contacts.filter {
            !excluded.contains($0.id) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "添加例外", leadingTitle: "取消")
            Picker("", selection: $allow) {
                Text("始终允许").tag(true)
                Text("始终禁止").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(12)
            .background(WeUIStyle.surface)
            SearchBox(text: $query, prompt: "搜索联系人")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(contacts) { contact in
                        Button {
                            onSelect(contact.id, allow); dismiss()
                        } label: {
                            WeChatContactRow(name: contact.name, photoPath: store.userAvatarPaths[contact.id])
                        }
                    }
                    if contacts.isEmpty { EmptyState(text: "没有可添加的联系人") }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .buttonStyle(WeUICellButtonStyle())
        }
        .background(WeUIStyle.background)
    }
}

/// Two-step verification: set, change or remove the account password.
struct TwoStepVerificationView: View {
    @Bindable var store: TelegramStore
    @State private var oldPassword = ""
    @State private var newPassword = ""
    @State private var hint = ""
    @State private var recoveryEmail = ""
    @State private var mode: Mode = .idle

    private enum Mode { case idle, set, change, remove }
    private var hasPassword: Bool { store.passwordState["has_password"] as? Bool ?? false }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "两步验证")
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatSectionHeader(title: "状态")
                    HStack(spacing: 12) {
                        Image(systemName: hasPassword ? "lock.fill" : "lock.open")
                            .font(.system(size: 20)).foregroundStyle(hasPassword ? WeColors.green : WeUIStyle.secondaryText)
                            .frame(width: 24)
                        Text(hasPassword ? "已开启两步验证" : "未开启两步验证")
                            .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)

                    if let hint = store.passwordState["password_hint"] as? String, !hint.isEmpty {
                        HStack(spacing: 12) {
                            Text("密码提示").font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            Text(hint).font(.system(size: 15)).foregroundStyle(WeUIStyle.secondaryText)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                    }

                    if mode == .idle {
                        Button { start(hasPassword ? .change : .set) } label: {
                            Text(hasPassword ? "修改密码" : "设置密码")
                                .font(.system(size: 17)).foregroundStyle(WeColors.green)
                                .frame(maxWidth: .infinity).frame(minHeight: 56).background(WeUIStyle.surface)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        if hasPassword {
                            Button { start(.remove) } label: {
                                Text("关闭两步验证")
                                    .font(.system(size: 17)).foregroundStyle(WeUIStyle.warning)
                                    .frame(maxWidth: .infinity).frame(minHeight: 56).background(WeUIStyle.surface)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                        }
                    } else {
                        WeChatSectionHeader(title: mode == .remove ? "输入当前密码" : "设置新密码")
                        if mode != .set {
                            WeChatFormField(title: "当前密码", prompt: "输入当前密码", text: $oldPassword, identifier: true)
                        }
                        if mode != .remove {
                            WeChatFormField(title: "新密码", prompt: "输入新密码", text: $newPassword, identifier: true)
                            WeChatFormField(title: "密码提示", prompt: "提示语（可选）", text: $hint)
                            WeChatFormField(title: "恢复邮箱", prompt: "用于找回密码（可选）", text: $recoveryEmail, identifier: true)
                        }
                        Button {
                            submit()
                        } label: {
                            Text(mode == .remove ? "关闭两步验证" : "保存")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(minHeight: 48)
                                .background(WeColors.green, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 16).padding(.top, 16)
                        Button("取消") { mode = .idle }
                            .font(.system(size: 16)).foregroundStyle(WeUIStyle.secondaryText)
                            .padding(.top, 12)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadPasswordState() }
    }

    private func start(_ newMode: Mode) {
        oldPassword = ""; newPassword = ""; hint = ""; recoveryEmail = ""
        mode = newMode
    }

    private func submit() {
        let email = recoveryEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .set:
            store.setPassword(old: "", new: newPassword, hint: hint, recoveryEmail: email.isEmpty ? nil : email)
        case .change:
            store.setPassword(old: oldPassword, new: newPassword, hint: hint, recoveryEmail: email.isEmpty ? nil : email)
        case .remove:
            store.setPassword(old: oldPassword, new: "", hint: "", recoveryEmail: nil)
        case .idle:
            return
        }
        mode = .idle
    }
}

/// Blocked users list with unblock.
struct BlockedUsersView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "已屏蔽用户")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.blockedSenderIDs, id: \.self) { id in
                        HStack(spacing: 12) {
                            Avatar(name: store.userNames[id] ?? "用户", group: false, size: 40,
                                   photoPath: store.userAvatarPaths[id])
                            Text(store.userNames[id] ?? "用户 \(id)")
                                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                            Spacer(minLength: 0)
                            Button("取消屏蔽") { store.unblockSender(id) }
                                .font(.system(size: 15)).foregroundStyle(WeColors.green)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 60).background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                    }
                    if store.blockedSenderIDs.isEmpty { EmptyState(text: "没有被屏蔽的用户") }
                }
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.loadBlockedSenders()
            for id in store.blockedSenderIDs { store.requestUserProfile(id) }
        }
    }
}

/// Permanently delete the account (deleteAccount).
struct DeleteAccountView: View {
    @Bindable var store: TelegramStore
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var password = ""
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "删除我的账号")
            ScrollView {
                LazyVStack(spacing: 0) {
                    Text("删除账号会永久移除你的账号、消息、群组和联系人，且无法恢复。")
                        .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16).background(WeUIStyle.surface)
                    WeChatSectionHeader(title: "原因（可选）")
                    WeChatFormField(title: "原因", prompt: "为什么删除账号？", text: $reason, multiline: true)
                    WeChatSectionHeader(title: "确认")
                    WeChatFormField(title: "密码", prompt: "输入两步验证密码", text: $password, identifier: true)
                    Button(role: .destructive) {
                        confirm = true
                    } label: {
                        Text("删除我的账号")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(minHeight: 48)
                            .background(WeUIStyle.warning, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16).padding(.top, 16)
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("永久删除账号？", isPresented: $confirm, titleVisibility: .visible) {
            Button("永久删除", role: .destructive) {
                store.deleteAccount(reason: reason, password: password)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }
}

/// 免付费消息链接管理（getUserLink）：生成临时／永久链接并撤销，让通过链接打开对话
/// 的人免费给当前用户发消息。WeChat 式表单，单页单入口。
struct UnpaidMessagesLinkView: View {
    @Bindable var store: TelegramStore

    @State private var link: UserLinkItem?
    @State private var loading = false
    @State private var error: String?
    @State private var confirmRevoke = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "免付费消息链接")
            ScrollView {
                VStack(spacing: 10) {
                    Text("生成一个链接并分享给他人。对方通过该链接打开与你的对话后，可以免费给你发送消息；开启付费消息后此链接同样免收费。")
                        .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                    if let error {
                        Text(error)
                            .font(.system(size: 13)).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if let link {
                        VStack(spacing: 0) {
                            HStack(alignment: .top) {
                                Text("链接").font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                                Spacer(minLength: 12)
                                Text(link.url)
                                    .font(.system(size: 14)).foregroundStyle(WeUIStyle.primaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.trailing)
                                    .textSelection(.enabled)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            WeChatSeparator(inset: 16)
                            HStack {
                                Text("有效期").font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                                Spacer(minLength: 0)
                                Text(link.expiresIn > 0
                                     ? "\(max(1, link.expiresIn / 3600)) 小时"
                                     : "长期有效")
                                    .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12)
                        }
                        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))

                        Button {
                            if let url = URL(string: link.url) {
                                store.sharePayload = SharePayload(url: url)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text("分享链接").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    VStack(spacing: 0) {
                        Button { generate(permanent: false) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "link.badge.plus")
                                    .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text(link == nil ? "生成链接" : "重新生成（临时）")
                                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                if loading { ProgressView().controlSize(.small) }
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        .disabled(loading)
                        WeChatSeparator(inset: 16)
                        Button { generate(permanent: true) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "link")
                                    .font(.system(size: 18))
                                    .foregroundStyle(link?.canGetPermanentLink == true
                                                     ? WeColors.green : WeUIStyle.tertiaryText)
                                    .frame(width: 24)
                                Text("生成永久链接")
                                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        .disabled(loading || link?.canGetPermanentLink != true)
                        WeChatSeparator(inset: 16)
                        Button(role: .destructive) { confirmRevoke = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "link.slash")
                                    .font(.system(size: 18)).foregroundStyle(.red).frame(width: 24)
                                Text("撤销已生成的链接")
                                    .font(.system(size: 16)).foregroundStyle(.red)
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        .disabled(loading || link == nil)
                    }
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    Text("撤销后，之前分享的链接将失效，需要重新生成并分享。")
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("撤销链接？", isPresented: $confirmRevoke, titleVisibility: .visible) {
            Button("撤销", role: .destructive) {
                generate(removeFee: true, permanent: false, revoke: true)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("之前分享的链接会立即失效。")
        }
    }

    private func generate(permanent: Bool) {
        generate(removeFee: true, permanent: permanent, revoke: false)
    }

    private func generate(removeFee: Bool, permanent: Bool, revoke: Bool) {
        loading = true
        error = nil
        store.loadUserLink(removeFee: removeFee, permanent: permanent, revoke: revoke) { result, failure in
            loading = false
            if let failure {
                error = failure
            } else if let result {
                link = result
            }
        }
    }
}
