// WeChat's 我 tab and 设置 hierarchy, mapped onto Telegram's settings.
// Layout follows WeChat 8 (我 → 服务 / 收藏 / 朋友圈 / 表情 / 设置; 设置 → 账号与安全 /
// 消息通知 / 聊天 / 通用 / 隐私 / 关于) as reproduced by 第三方复刻/flutter_wechat-master
// (lib/views/profile/profile_page.dart, setting/setting_page.dart). Row artwork comes from
// the supplied WeChat APK, with colors and profile spacing matched to the reference screenshot.

import SwiftUI

/// One WeChat 我/设置 cell: optional icon, title, trailing detail and disclosure.
struct WeChatSettingRow: View {
    var asset: String? = nil
    var symbol: String? = nil
    var tint: Color = WeUIStyle.secondaryText
    var assetTint: Color? = nil
    let title: String
    var detail: String? = nil
    var detailColor: Color = WeUIStyle.tertiaryText
    var showsSeparator = true

    var body: some View {
        HStack(spacing: 16) {
            if let asset {
                if let assetTint {
                    Image(asset).renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(assetTint).frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                } else {
                    Image(asset).resizable().scaledToFit().frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                }
            } else if let symbol {
                WeChatSymbol(name: symbol, size: 24).foregroundStyle(tint)
                    .frame(width: 24, height: 24).accessibilityHidden(true)
            }
            Text(title).font(.body).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 8)
            if let detail, !detail.isEmpty {
                Text(detail).font(.subheadline).foregroundStyle(detailColor).lineLimit(1)
            }
            WeUIAccessory()
        }
        .padding(.horizontal, WeUIStyle.cellHorizontalInset)
        .frame(minHeight: 56)
        .background(WeUIStyle.surface)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if showsSeparator { WeChatSeparator(inset: asset == nil && symbol == nil ? 16 : 56) }
        }
    }
}

/// A white group on the grey canvas, separated by WeChat's 8pt gap.
private struct WeChatGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) { content() }.background(WeUIStyle.surface)
    }
}

/// A centered full-width action row (切换账号 / 退出登录).
private struct WeChatCenterRow: View {
    let title: String
    var body: some View {
        Text(title).font(.body).foregroundStyle(WeUIStyle.primaryText)
            .frame(maxWidth: .infinity, minHeight: 56).background(WeUIStyle.surface)
            .contentShape(Rectangle())
    }
}

extension TelegramStore {
    /// The link encoded in 我的二维码: the username link when set, otherwise a user link.
    var myProfileLink: String {
        let username = userProfiles[myUserID]?.username ?? ""
        return username.isEmpty ? "tg://user?id=\(myUserID)" : "https://t.me/\(username)"
    }
}

// MARK: - 我

struct MeView: View {
    @Bindable var store: TelegramStore
    @State private var showEmojiStatus = false
    @State private var showQR = false
    @Environment(\.mainPageNavigation) private var navigation

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                header
                WeChatGroup {
                    MainPageLink(store: store, route: .services) {
                        WeChatSettingRow(asset: "WeChatMePay", assetTint: WeColors.tabSelected,
                                         title: "服务", showsSeparator: false)
                    }
                }
                WeChatGroup {
                    Button {
                        if let open = navigation.openSavedMessages { open() }
                        else { store.openSavedMessages() }
                    } label: {
                        WeChatSettingRow(asset: "WeChatMeFavorite", title: "收藏")
                    }
                    MainPageLink(store: store, route: .stories) {
                        WeChatSettingRow(asset: "WeChatMeAlbum", title: "我的动态")
                    }
                    MainPageLink(store: store, route: .calls) {
                        WeChatSettingRow(asset: "WeChatMeCall", title: "最近通话")
                    }
                    MainPageLink(store: store, route: .stickers) {
                        WeChatSettingRow(asset: "WeChatMeSticker", title: "表情", showsSeparator: false)
                    }
                }
                WeChatGroup {
                    MainPageLink(store: store, route: .settings) {
                        WeChatSettingRow(asset: "WeChatMeSettings",
                                         assetTint: Color(red: 28 / 255, green: 128 / 255, blue: 222 / 255),
                                         title: "设置", showsSeparator: false)
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .buttonStyle(WeUICellButtonStyle())
        .background(WeColors.canvas)
        .background(WeUIStyle.surface.ignoresSafeArea(edges: .top))
        .sheet(isPresented: $showEmojiStatus) { EmojiStatusPickerSheet(store: store) }
        .sheet(isPresented: $showQR) { MyQRCodeSheet(store: store, link: store.myProfileLink) }
    }

    /// WeChat's profile card: avatar, name, ID line with QR shortcut, and the 状态 chip.
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 16) {
                MainPageLink(store: store, route: .account) {
                    HStack(spacing: 20) {
                        Avatar(name: store.myName, group: false, size: 64,
                               photoPath: store.userAvatarPaths[store.myUserID])
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                Text(store.myName.isEmpty ? "Telegram 用户" : store.myName)
                                    .font(.system(size: 23, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
                                    .lineLimit(1)
                                if let status = store.myEmojiStatus {
                                    EmojiStatusBadge(store: store, customEmojiID: status.customEmojiID, size: 20)
                                }
                            }
                            Text(idLine).font(.system(size: 17)).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("查看个人信息")
                VStack(spacing: 0) {
                    Button { showQR = true } label: {
                        WeChatSymbol(name: "qrcode", size: 18)
                            .foregroundStyle(WeUIStyle.secondaryText)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("我的二维码")
                    MainPageLink(store: store, route: .account) {
                        WeUIAccessory().frame(width: 44, height: 20)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看个人信息")
                }
            }
            Button { showEmojiStatus = true } label: {
                Label("状态", systemImage: "plus")
                    .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                    .padding(.horizontal, 9).frame(height: 24)
                    .overlay(Capsule().stroke(WeUIStyle.separator, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.leading, 84)
            .accessibilityLabel("设置表情状态")
        }
        .padding(.horizontal, 28).padding(.top, 59).padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Extends upward so the status bar area and pull-down overscroll stay white, as in WeChat.
        .background(alignment: .bottom) { WeUIStyle.surface.frame(height: 1200) }
    }

    /// WeChat shows 微信号 here; Telegram's public handle is the username.
    private var idLine: String {
        let username = store.userProfiles[store.myUserID]?.username ?? ""
        let label = store.disguiseModeEnabled ? "微信号" : "用户名"
        return username.isEmpty ? "未设置\(label)" : "\(label)：\(username)"
    }
}

// MARK: - 服务

/// WeChat's 服务 page: a green card for the account's paid status, then a service grid.
/// GRAM 收付款 / 钱包 on top; Premium is an account-service shortcut.
struct ServicesView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "服务")
            ScrollView {
                VStack(spacing: 8) {
                    HStack(spacing: 0) {
                        NavigationLink(destination: GramReceiveView(store: store)) {
                            card(asset: "WeChatReceivePay", title: "收付款", detail: "")
                        }.accessibilityIdentifier("services.receive")
                        NavigationLink(destination: GramWalletView(store: store)) {
                            card(asset: "WeChatWalletOutline", title: "钱包",
                                 detail: store.gramWalletUSDText ?? (store.gramWalletLoading ? "加载中…" : "暂不可用"))
                        }.accessibilityIdentifier("services.wallet")
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 26)
                    .background(Color(red: 42.0 / 255, green: 173.0 / 255, blue: 103.0 / 255),
                                in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 8).padding(.top, 8)

                    VStack(alignment: .leading, spacing: 0) {
                        Text("账号服务").font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 3), spacing: 0) {
                            NavigationLink(destination: PremiumView(store: store)) {
                                tile(asset: "WeChatStarOutline", tint: .purple, title: "Telegram Premium", minHeight: 122)
                            }.accessibilityIdentifier("services.premium")
                            NavigationLink(destination: ReceivedGiftsView(store: store, ownerID: store.myUserID,
                                                                          ownerName: store.myName)) {
                                tile(asset: "WeChatPanelGift", tint: .red, title: "礼物", minHeight: 122)
                            }
                            NavigationLink(destination: QuickReplyShortcutsView(store: store)) {
                                tile(asset: "WeChatPanelQuickReply", tint: WeUIStyle.brand, title: "快捷回复", minHeight: 122)
                            }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 8)

                    VStack(alignment: .leading, spacing: 0) {
                        Text("Business").font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 3), spacing: 0) {
                            ForEach(BusinessProfileShortcut.allCases) { shortcut in
                                NavigationLink(destination: BusinessProfileView(store: store, focusSection: shortcut)) {
                                    tile(asset: businessAsset(shortcut), tint: shortcut.tint, title: shortcut.title)
                                }
                            }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 8)
                }
                .padding(.bottom, 24)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadPremium(); store.loadGramWallet() }
    }

    private func card(asset: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(asset).resizable().scaledToFit().frame(width: 32, height: 32)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 15))
            Text(detail.isEmpty ? " " : detail).font(.system(size: 13)).opacity(0.85)
                .accessibilityHidden(detail.isEmpty)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func tile(asset: String, tint: Color, title: String, minHeight: CGFloat = 96) -> some View {
        VStack(spacing: 10) {
            Image(asset).resizable().scaledToFit().frame(width: 28, height: 28)
                .foregroundStyle(tint).accessibilityHidden(true)
            Text(title).font(.system(size: 13)).foregroundStyle(WeUIStyle.primaryText)
        }
        .frame(maxWidth: .infinity, minHeight: minHeight).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func businessAsset(_ shortcut: BusinessProfileShortcut) -> String {
        switch shortcut {
        case .bot: "WeChatLinkOutline"
        case .greeting: "WeChatChatsOutline"
        case .away, .hours: "WeChatClockOutline"
        case .startPage: "WeChatWalletSubscriptions"
        case .location: "WeChatLocationOutline"
        }
    }
}

// MARK: - 设置

struct SettingsView: View {
    @Environment(\.accountManager) private var accounts
    @Bindable var store: TelegramStore
    @State private var confirmLogout = false
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "设置")
            ScrollView {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        WeChatSymbol(name: "magnifyingglass", size: 20)
                            .foregroundStyle(WeUIStyle.secondaryText).accessibilityHidden(true)
                        TextField("搜索", text: $search).font(.body)
                            .accessibilityIdentifier("settings.search")
                        if !search.isEmpty {
                            Button { search = "" } label: { WeChatSymbol(name: "xmark", size: 18) }
                                .foregroundStyle(WeUIStyle.tertiaryText)
                                .frame(minWidth: 44, minHeight: 44).accessibilityLabel("清除搜索")
                        }
                    }
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 8).padding(.bottom, 12)

                    settingsGroup("账号", titles: ["个人资料", "账号安全", "个人信息与权限"]) {
                        setting("个人资料") { AccountProfileView(store: store) }
                        setting("账号安全") { AccountSecurityView(store: store) }
                        setting("个人信息与权限", last: true) { PrivacySecurityView(store: store) }
                    }
                    settingsGroup("通用", titles: ["通知", "界面与显示", "存储空间", "更多"]) {
                        setting("通知") { NotificationSettingsView(store: store) }
                        setting("界面与显示") { ChatBackgroundPickerView(store: store) }
                        setting("存储空间") { StorageSettingsView(store: store) }
                        setting("更多", last: true) { GeneralSettingsView(store: store) }
                    }
                    settingsGroup("功能", titles: ["聊天", "音视频通话", "其他功能"]) {
                        setting("聊天") { ChatSettingsView(store: store) }
                        setting("音视频通话") { CallHistoryView(store: store) }
                        setting("其他功能", last: true) { WegramSettingsView(store: store) }
                    }
                    settingsGroup("帮助与关于", titles: ["帮助与反馈", "关于 Wegram"]) {
                        if matches("帮助与反馈") {
                            Button { store.openLink(URL(string: "https://telegram.org/faq")!) } label: {
                                WeChatSettingRow(title: "帮助与反馈")
                            }
                        }
                        setting("关于 Wegram", detail: "版本 \(AboutWegramView.appVersion)", last: true) {
                            AboutWegramView(store: store)
                        }
                    }
                    if let accounts, matches("切换账号") {
                        NavigationLink(destination: AccountSwitcherView(accounts: accounts)) {
                            WeChatCenterRow(title: "切换账号")
                        }
                    }
                    if matches("退出登录") {
                        Button { confirmLogout = true } label: { WeChatCenterRow(title: "退出登录") }
                    }
                    if !search.isEmpty && !["个人资料", "账号安全", "个人信息与权限", "通知", "界面与显示", "存储空间", "更多",
                                            "聊天", "音视频通话", "其他功能", "帮助与反馈", "关于 Wegram", "退出登录"]
                        .contains(where: matches) && !(accounts != nil && matches("切换账号")) {
                        Text("没有找到相关设置").foregroundStyle(WeUIStyle.secondaryText).padding(24)
                    }
                }
                .padding(.top, 8).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("退出后不会删除任何历史数据，下次登录依然可以使用本账号。",
                            isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { store.logOut() }
            Button("取消", role: .cancel) {}
        }
    }

    private func matches(_ title: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || title.localizedCaseInsensitiveContains(query)
    }

    @ViewBuilder private func setting<Destination: View>(_ title: String, detail: String? = nil,
                                                        last: Bool = false, @ViewBuilder destination: () -> Destination) -> some View {
        if matches(title) {
            NavigationLink(destination: destination()) {
                WeChatSettingRow(title: title, detail: detail, showsSeparator: !last)
            }
        }
    }

    @ViewBuilder private func settingsGroup<Content: View>(_ title: String, titles: [String],
                                                          @ViewBuilder content: @escaping () -> Content) -> some View {
        if titles.contains(where: matches) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                    .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
                WeChatGroup(content: content)
            }
        }
    }
}

/// 设置 → 账号与安全: Telegram's sign-in security (password, passkeys, devices, deletion).
struct AccountSecurityView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "账号与安全")
            ScrollView {
                VStack(spacing: 8) {
                    WeChatGroup {
                        NavigationLink(destination: AccountProfileView(store: store)) {
                            WeChatSettingRow(title: "手机号", detail: store.myPhone.isEmpty ? "未提供" : "+\(store.myPhone)",
                                             showsSeparator: false)
                        }
                    }
                    WeChatGroup {
                        NavigationLink(destination: TwoStepVerificationView(store: store)) {
                            WeChatSettingRow(title: "两步验证",
                                             detail: (store.passwordState["has_password"] as? Bool ?? false) ? "已开启" : "未开启")
                        }
                        NavigationLink(destination: LoginPasskeysView(store: store)) {
                            WeChatSettingRow(title: "通行密钥")
                        }
                        NavigationLink(destination: ActiveSessionsView(store: store)) {
                            WeChatSettingRow(title: "登录设备管理", showsSeparator: false)
                        }
                    }
                    WeChatGroup {
                        NavigationLink(destination: DeleteAccountView(store: store)) {
                            WeChatSettingRow(title: "注销账号", showsSeparator: false)
                        }
                    }
                }
                .padding(.top, 8).padding(.bottom, 24)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadPasswordState() }
    }
}

/// 设置 → 聊天: WeChat's chat settings plus Telegram's folders and quick replies.
struct ChatSettingsView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "聊天")
            ScrollView {
                VStack(spacing: 8) {
                    WeChatGroup {
                        Toggle("使用独立的发送按钮", isOn: $store.usesSeparateSendButton)
                            .font(.body).tint(WeColors.green)
                            .padding(.horizontal, 16).frame(minHeight: 56)
                            .accessibilityIdentifier("settings.separate-send")
                    }
                    Text("默认使用键盘回车发送消息。开启后，回车用于换行，点击输入框旁的发送按钮发送。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                    WeChatGroup {
                        NavigationLink(destination: ChatBackgroundPickerView(store: store)) {
                            WeChatSettingRow(title: "聊天背景", detail: store.chatBackground.title)
                        }
                        NavigationLink(destination: ChatFoldersView(store: store)) {
                            WeChatSettingRow(title: "聊天文件夹",
                                             detail: store.chatFolders.isEmpty ? nil : "\(store.chatFolders.count) 个",
                                             showsSeparator: false)
                        }
                    }
                    WeChatGroup {
                        NavigationLink(destination: QuickReplyShortcutsView(store: store)) {
                            WeChatSettingRow(title: "快捷回复",
                                             detail: store.isPremium ? nil : "Premium 功能", showsSeparator: false)
                        }
                    }
                }
                .padding(.top, 8).padding(.bottom, 24)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// 设置 → 通用: storage/network (Telegram's Data and Storage) and Wegram's own options.
struct GeneralSettingsView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "通用")
            ScrollView {
                VStack(spacing: 8) {
                    WeChatGroup {
                        NavigationLink(destination: StorageSettingsView(store: store)) {
                            WeChatSettingRow(title: "存储空间与网络", detail: "缓存、自动下载、代理",
                                             showsSeparator: false)
                        }
                    }
                    WeChatGroup {
                        NavigationLink(destination: WegramSettingsView(store: store)) {
                            WeChatSettingRow(title: "Wegram设置", detail: "伪装模式、诊断日志",
                                             showsSeparator: false)
                        }
                    }
                }
                .padding(.top, 8).padding(.bottom, 24)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// 设置 → 关于 Wegram: app/TDLib versions, Telegram's legal pages and bundled notices.
struct AboutWegramView: View {
    @Bindable var store: TelegramStore

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
    /// The compiled app icon is only reachable through the CFBundleIcons file names.
    private static var appIcon: UIImage? {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let files = (icons?["CFBundlePrimaryIcon"] as? [String: Any])?["CFBundleIconFiles"] as? [String]
        return files?.last.flatMap(UIImage.init(named:))
    }
    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }
    private var tdlibVersion: String {
        store.optionValues["version"]?.string ?? ""
    }

    /// Notices copied into the bundle by project.yml.
    private static let licenses: [(title: String, file: String)] = [
        ("fake-world 图标（GPL-3.0）", "LICENSE"),
        ("SwiftUI-WeChat（MIT）", "LICENSE-SwiftUI-WeChat"),
        ("WeUI（MIT）", "LICENSE-WeUI"),
        ("FFmpeg（LGPL）", "LICENSE-FFmpeg"),
        ("libvpx", "LICENSE-libvpx"),
        ("libvpx 专利授权", "PATENTS-libvpx"),
        ("Opus", "LICENSE-opus"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "关于 Wegram")
            ScrollView {
                VStack(spacing: 8) {
                    VStack(spacing: 10) {
                        if let icon = Self.appIcon {
                            Image(uiImage: icon)
                                .resizable().frame(width: 72, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .accessibilityHidden(true)
                        }
                        Text("Wegram").font(.system(size: 20, weight: .semibold))
                        Text("Version \(Self.appVersion)\(build.isEmpty ? "" : " (\(build))")")
                            .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                        if !tdlibVersion.isEmpty {
                            Text("TDLib \(tdlibVersion)").font(.system(size: 13)).foregroundStyle(WeUIStyle.tertiaryText)
                        }
                        Text("基于 TDLib 的 Telegram 第三方客户端，并非 Telegram 或微信官方应用。")
                            .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                            .multilineTextAlignment(.center).padding(.horizontal, 32)
                    }
                    .padding(.vertical, 32).frame(maxWidth: .infinity)
                    WeChatGroup {
                        Button { store.openLink(URL(string: "https://telegram.org/tos")!) } label: {
                            WeChatSettingRow(title: "Telegram 服务条款")
                        }
                        Button { store.openLink(URL(string: "https://telegram.org/privacy")!) } label: {
                            WeChatSettingRow(title: "Telegram 隐私政策", showsSeparator: false)
                        }
                    }
                    WeChatSectionHeader(title: "开源许可")
                    WeChatGroup {
                        ForEach(Array(Self.licenses.enumerated()), id: \.offset) { index, license in
                            NavigationLink(destination: LicenseTextView(title: license.title, file: license.file)) {
                                WeChatSettingRow(title: license.title, showsSeparator: index < Self.licenses.count - 1)
                            }
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct LicenseTextView: View {
    let title: String
    let file: String

    private var text: String {
        (Bundle.main.url(forResource: file, withExtension: "txt") ?? Bundle.main.url(forResource: file, withExtension: nil))
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "未找到许可文件"
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: title)
            ScrollView {
                Text(text).font(.system(size: 13, design: .monospaced)).foregroundStyle(WeUIStyle.primaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
            .background(WeUIStyle.surface)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
