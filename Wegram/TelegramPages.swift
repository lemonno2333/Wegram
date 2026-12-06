import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

struct ContactsView: View {
    @Bindable var store: TelegramStore
    @Binding var query: String
    @Binding var scrollPosition: Int64?
    @State private var showSearchUser = false

    private var filtered: [ContactItem] {
        query.isEmpty ? store.contacts : store.contacts.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// `store.contacts` is already name-sorted, so grouping keeps each section in order.
    private static func groups(for contacts: [ContactItem]) -> [ContactGroup] {
        var keys: [String] = []
        var members: [String: [ContactItem]] = [:]
        for contact in contacts {
            let key = indexLetter(for: contact.name)
            if members[key] == nil { keys.append(key) }
            members[key, default: []].append(contact)
        }
        // "#" sorts after the letters, as in WeChat's index.
        return keys.sorted { ($0 == "#" ? "~" : $0) < ($1 == "#" ? "~" : $1) }
            .map { ContactGroup(key: $0, contacts: members[$0] ?? []) }
    }

    var body: some View {
        let filtered = filtered
        let groups = Self.groups(for: filtered)
        VStack(spacing: 0) {
            ScreenHeader(title: "通讯录", rightSymbol: "person.badge.plus", rightLabel: "添加联系人") { showSearchUser = true }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        SearchBox(text: $query, compact: true)
                            .accessibilityIdentifier("contacts.search")
                        VStack(spacing: 0) {
                            MainPageLink(store: store, route: .groups) {
                                ContactShortcut(symbol: "person.2", title: "群聊", tint: WeColors.green)
                            }
                            MainPageLink(store: store, route: .bots) {
                                ContactShortcut(symbol: "paperplane", title: "机器人", tint: .blue)
                            }
                            MainPageLink(store: store, route: .channels) {
                                ContactShortcut(symbol: "megaphone.fill", title: "频道", tint: .orange)
                            }
                        }
                        .background(WeUIStyle.surface)
                        .padding(.bottom, 10)

                        if filtered.isEmpty {
                            EmptyState(text: query.isEmpty ? "暂无 Telegram 联系人" : "没有找到联系人")
                        } else {
                            ForEach(groups) { group in
                                WeChatSectionHeader(title: group.key)
                                    .id("contact-section:\(group.key)")
                                    .accessibilityIdentifier("contacts.section.\(group.key)")
                                ForEach(group.contacts) { contact in
                                    MainPageLink(store: store, route: .contact(contact)) {
                                        WeChatContactRow(name: contact.name,
                                                         photoPath: store.userAvatarPaths[contact.id])
                                    }
                                    .buttonStyle(WeUICellButtonStyle())
                                    .id(contact.id)
                                }
                            }
                            Text("共 \(filtered.count) 位联系人")
                                .font(.system(size: 12))
                                .foregroundStyle(WeColors.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 18)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $scrollPosition, anchor: .top)
                .scrollDismissesKeyboard(.interactively)
                .background(WeUIStyle.surface)
                .overlay(alignment: .trailing) {
                    if groups.count > 3 {
                        ContactSectionIndex(letters: groups.map(\.key)) { letter in
                            // Track the finger immediately; animating every
                            // jump queues travel behind a fast index scrub.
                            proxy.scrollTo("contact-section:\(letter)", anchor: .top)
                        }
                        .padding(.trailing, 1)
                    }
                }
            }
            .refreshable { store.refresh() }
        }
        .sheet(isPresented: $showSearchUser) {
            AddContactSheet(store: store)
        }
    }

    /// ICU transliteration is the expensive part of grouping; contact names repeat across
    /// renders, so each first character is transliterated once.
    @MainActor private static var indexLetterCache: [String: String] = [:]

    private static func indexLetter(for name: String) -> String {
        let first = String(name.prefix(1))
        if let cached = indexLetterCache[first] { return cached }
        let latin = first.applyingTransform(.toLatin, reverse: false) ?? first
        let folded = latin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let letter = folded.first.flatMap { $0.isLetter && $0.isASCII ? String($0).uppercased() : nil } ?? "#"
        indexLetterCache[first] = letter
        return letter
    }
}

/// Continuous index tracking, with WeChat's selected-letter callout and the
/// section-change feedback used by Telegram's CollectionIndexNode.
struct ContactSectionIndex: View {
    let letters: [String]
    let onSelect: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: Int?
    @State private var currentLetter = ""

    static func index(at y: CGFloat, height: CGFloat, count: Int) -> Int? {
        guard count > 0, height > 0 else { return nil }
        return min(count - 1, max(0, Int(floor(y / height * CGFloat(count)))))
    }

    var body: some View {
        GeometryReader { geometry in
            index(rowHeight: min(16, geometry.size.height / CGFloat(max(1, letters.count))))
                .frame(maxHeight: .infinity)
        }
        .frame(width: 28)
    }

    private func index(rowHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(letters.enumerated()), id: \.element) { index, letter in
                Text(letter)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(selected == index ? .white : WeUIStyle.secondaryText)
                    .frame(width: 16, height: rowHeight)
                    .background(selected == index ? WeColors.green : .clear, in: Circle())
                    .frame(width: 28)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("跳到 \(letter)")
                    .accessibilityIdentifier("contacts.index.\(letter)")
                    .accessibilityAction { onSelect(letter) }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let index = Self.index(at: value.location.y, height: rowHeight * CGFloat(letters.count), count: letters.count),
                      selected != index else { return }
                selected = index
                currentLetter = letters[index]
                UISelectionFeedbackGenerator().selectionChanged()
                onSelect(letters[index])
            }
            .onEnded { _ in selected = nil })
        .overlay(alignment: .topTrailing) {
            if let selected, letters.indices.contains(selected) {
                Text(letters[selected])
                    .font(.system(size: 30, weight: .medium)).foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(WeUIStyle.secondaryText, in: RoundedRectangle(cornerRadius: 10))
                    .offset(x: -42, y: CGFloat(selected) * rowHeight + (rowHeight - 56) / 2)
                    .transition(.opacity)
                    .accessibilityIdentifier("contacts.index.callout")
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: selected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("联系人字母索引")
        .accessibilityIdentifier("contacts.index")
        .accessibilityValue(currentLetter)
        .onChange(of: letters) { _, _ in selected = nil }
    }
}

private struct ContactGroup: Identifiable {
    let key: String
    let contacts: [ContactItem]
    var id: String { key }
}

private struct ContactShortcut: View {
    let symbol: String
    let title: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            WeChatSymbol(name: symbol, size: 22, weight: .medium)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(tint, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            Text(title).font(.callout).foregroundStyle(WeUIStyle.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
    }
}

struct DiscoverView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "发现")
            ScrollView {
                VStack(spacing: 10) {
                    VStack(spacing: 0) {
                        MainPageLink(store: store, route: .archive) {
                            DiscoverRow(symbol: "archivebox.fill", title: "归档聊天", tint: .gray,
                                        detail: "查看和恢复已归档会话")
                        }
                    }
                    .background(WeUIStyle.surface)
                    // WeChat's 发现 keeps 扫一扫 in its own group, as well as in the ⊕ menu.
                    MainPageLink(store: store, route: .scanner) {
                        DiscoverRow(symbol: "qrcode.viewfinder", title: "扫一扫", tint: .blue)
                    }
                    .background(WeUIStyle.surface)
                    MainPageLink(store: store, route: .miniApps) {
                        DiscoverRow(symbol: "app.dashed", title: "小程序", tint: .purple)
                    }
                    .background(WeUIStyle.surface)
                }
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
    }
}

struct DiscoverRow: View {
    let symbol: String
    let title: String
    let tint: Color
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 13) {
            WeChatSymbol(name: symbol, size: 19, weight: .medium)
                .foregroundStyle(tint)
                .frame(width: 27)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: WeUIStyle.cellTitleFont)).foregroundStyle(WeUIStyle.primaryText)
                if let detail {
                    Text(detail)
                        .font(.system(size: WeUIStyle.cellDescriptionFont))
                        .foregroundStyle(WeUIStyle.tertiaryText)
                        .padding(.top, 4)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            WeUIAccessory()
        }
        .padding(.horizontal, WeUIStyle.cellHorizontalInset)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 56)
        }
    }
}

/// Telegram's Premium emoji status drawn after a name (EmojiStatusComponent in the official app).
/// The sticker file downloads lazily; nothing is drawn until it is ready.
struct EmojiStatusBadge: View {
    @Bindable var store: TelegramStore
    let customEmojiID: Int64
    var size: CGFloat = 17
    /// Name rows play the status once per appearance; the picker grid loops it.
    var playback: StickerPlayback = .once

    var body: some View {
        Group {
            if let sticker = store.emojiStatusSticker(customEmojiID) {
                StickerMedia(path: sticker.path, thumbnailPath: sticker.thumbnailPath,
                             format: sticker.format, fallback: sticker.emoji,
                             displaySize: size, playback: playback)
            } else {
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("表情状态")
    }
}

/// WeChat-styled sheet behind 「我」→「+ 状态」: pick the Premium emoji shown after the name.
/// Mirrors Telegram's EmojiStatusSelectionComponent — tapping the current status removes it.
struct EmojiStatusPickerSheet: View {
    @Bindable var store: TelegramStore
    @State private var applying = false
    @State private var showPremium = false
    @Environment(\.dismiss) private var dismiss

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 5)

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "表情状态")
            ScrollView {
                VStack(spacing: 10) {
                    if store.isPremium {
                        currentStatusCard
                        optionsCard
                        ForEach(store.emojiStatusPacks) { pack in
                            packCard(pack)
                        }
                    } else {
                        premiumCard
                    }
                }
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .onAppear {
            store.loadEmojiStatusOptions()
            store.loadEmojiStatusPacks()
        }
        .sheet(isPresented: $showPremium) {
            NavigationStack { PremiumView(store: store) }
        }
    }

    /// The status currently set on the account, with a remove action.
    @ViewBuilder
    private var currentStatusCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("当前状态")
                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 0)
                if let status = store.myEmojiStatus {
                    EmojiStatusBadge(store: store, customEmojiID: status.customEmojiID,
                                     size: 26, playback: .loop)
                    Button("移除") { apply(nil) }
                        .font(.system(size: 15))
                        .foregroundStyle(WeUIStyle.warning)
                        .disabled(applying)
                } else {
                    Text("未设置").font(.system(size: 15)).foregroundStyle(WeUIStyle.tertiaryText)
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 54)
            WeChatSeparator(inset: 16)
            Text("表情状态会显示在你的名字旁边，其他 Telegram 用户都能看到。")
                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(WeUIStyle.surface)
    }

    private var optionsCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("选择表情").font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                Spacer(minLength: 0)
                if store.emojiStatusLoading {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            WeChatSeparator(inset: 16)
            if store.emojiStatusOptions.isEmpty {
                Text(store.emojiStatusLoading ? "正在加载表情状态…" : "暂无可用的表情状态")
                    .font(.system(size: 14)).foregroundStyle(WeUIStyle.tertiaryText)
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(store.emojiStatusOptions, id: \.customEmojiID) { option in
                        optionCell(option)
                    }
                }
                .padding(16)
            }
            WeChatSeparator(inset: 16)
            Text("点按表情即可设置为状态；再次点按当前状态可移除。")
                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(WeUIStyle.surface)
    }

    private func optionCell(_ option: EmojiStatusItem) -> some View {
        let selected = store.myEmojiStatus?.customEmojiID == option.customEmojiID
        return Button {
            apply(selected ? nil : option.customEmojiID)
        } label: {
            EmojiStatusBadge(store: store, customEmojiID: option.customEmojiID,
                             size: 40, playback: .loop)
                .padding(6)
                .background(selected ? WeUIStyle.brand.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(selected ? WeUIStyle.brand : WeUIStyle.subtleFill(0.06), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .disabled(applying)
        .accessibilityLabel(selected ? "移除表情状态" : "设置表情状态")
    }

    /// Non-Premium accounts see the upsell instead of the grid (TDLib rejects setEmojiStatus).
    private var premiumCard: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(WeColors.green.opacity(0.14)).frame(width: 66, height: 66)
                Image(systemName: "face.smiling.inverse")
                    .font(.system(size: 34)).foregroundStyle(WeColors.green)
            }
            Text("表情状态是 Telegram Premium 功能")
                .font(.system(size: 18, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
            Text("订阅后可以在名字旁边显示一个动态表情，其他用户都能看到。")
                .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("订阅 Telegram Premium") { showPremium = true }
                .buttonStyle(WeUIPrimaryButtonStyle())
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(WeUIStyle.surface)
    }

    /// A single installed custom-emoji pack shown as a titled grid section.
    private func packCard(_ pack: StickerSetItem) -> some View {
        let ids = store.emojiStatusPackContents[pack.id] ?? []
        return VStack(spacing: 0) {
            HStack {
                Text(pack.title)
                    .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(ids.count)")
                    .font(.system(size: 13)).foregroundStyle(WeUIStyle.tertiaryText)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            WeChatSeparator(inset: 16)
            if ids.isEmpty {
                HStack {
                    Spacer()
                    ProgressView().controlSize(.small)
                    Spacer()
                }
                .padding(.vertical, 20)
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(ids, id: \.self) { customEmojiID in
                        packCell(packID: pack.id, customEmojiID: customEmojiID)
                    }
                }
                .padding(16)
            }
        }
        .background(WeUIStyle.surface)
    }

    private func packCell(packID: Int64, customEmojiID: Int64) -> some View {
        let selected = store.myEmojiStatus?.customEmojiID == customEmojiID
        return Button {
            apply(selected ? nil : customEmojiID)
        } label: {
            EmojiStatusBadge(store: store, customEmojiID: customEmojiID,
                             size: 40, playback: .loop)
                .padding(6)
                .background(selected ? WeUIStyle.brand.opacity(0.12) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(selected ? WeUIStyle.brand : WeUIStyle.subtleFill(0.06), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .disabled(applying)
        .accessibilityLabel(selected ? "移除表情状态" : "设置表情状态")
    }

    /// Applies a status and closes the sheet; TDLib errors surface through the store alert.
    private func apply(_ customEmojiID: Int64?) {
        guard !applying else { return }
        applying = true
        store.setEmojiStatus(customEmojiID) { success in
            applying = false
            if success { dismiss() }
        }
    }
}

struct ContactProfileView: View {
    @Bindable var store: TelegramStore
    let contact: ContactItem
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false
    @State private var showCommonGroups = false
    @State private var showCallOptions = false
    private var isOwnProfile: Bool { contact.id == store.myUserID }
    private var profile: UserProfile? { store.userProfiles[contact.id] }
    private var name: String { store.userNames[contact.id] ?? contact.name }
    private var libraryKey: StoryLibraryKey { StoryLibraryKey(chatID: contact.id, kind: .profile) }
    private var stories: [StoryItem] {
        (store.storyLibraryPages[libraryKey]?.ids ?? []).prefix(5).compactMap {
            store.storyItems[StoryFullID(posterChatID: contact.id, storyID: $0)]
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 19, weight: .regular))
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("返回")
                Spacer()
                if !isOwnProfile {
                    Button { showSettings = true } label: {
                        Image(systemName: "ellipsis").font(.system(size: 22, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("联系人设置")
                    .accessibilityIdentifier("contact.profile.settings")
                }
            }
            .foregroundStyle(WeUIStyle.primaryText)
            .padding(.horizontal, 6)
            .background(WeUIStyle.surface)
            .background(InteractivePopGesture())

            ScrollView {
                VStack(spacing: 8) {
                    VStack(spacing: 0) {
                        identity
                        NavigationLink(destination: ContactInformationView(store: store, contact: contact)) {
                            WeChatSettingRow(title: "朋友资料", showsSeparator: false)
                        }
                        .accessibilityIdentifier("contact.profile.information")
                    }
                    .background(WeUIStyle.surface)

                    VStack(spacing: 0) {
                        NavigationLink(destination: StoryLibraryView(store: store, chatID: contact.id)) {
                            HStack(spacing: 16) {
                                Text("动态").foregroundStyle(WeUIStyle.primaryText)
                                    .frame(minWidth: 64, alignment: .leading)
                                ViewThatFits(in: .horizontal) {
                                    storyPreviews
                                    storyPreviews.frame(width: 144, alignment: .leading).clipped()
                                }
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .font(.body)
                            .padding(.horizontal, 16).padding(.vertical, 16)
                            .frame(minHeight: 80)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("contact.profile.stories")
                        ContactProfileSeparator(inset: 16)
                        NavigationLink(destination: ReceivedGiftsView(store: store, ownerID: contact.id, ownerName: name)) {
                            WeChatSettingRow(title: "礼物", showsSeparator: false)
                        }
                        if !isOwnProfile, (profile?.commonGroupCount ?? 0) > 0 {
                            ContactProfileSeparator(inset: 16)
                            Button { store.requestCommonGroups(contact.id); showCommonGroups = true } label: {
                                WeChatSettingRow(title: "共同群组", detail: "\(profile?.commonGroupCount ?? 0)", showsSeparator: false)
                            }
                        }
                    }
                    .background(WeUIStyle.surface)

                    VStack(spacing: 0) {
                        profileAction("发消息", icon: Image("WeChatChatsOutline")
                            .renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22)) {
                            if isOwnProfile { store.openSavedMessages() }
                            else { store.createChat(with: contact.id) }
                        }
                            .accessibilityIdentifier("contact.profile.message")
                        if profile?.isBot != true, !isOwnProfile {
                            ContactProfileSeparator(inset: 0)
                            profileAction("音视频通话", icon: Image("WeChatPhoneVideoOutline")
                                .renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22)) { showCallOptions = true }
                                .accessibilityIdentifier("contact.profile.call")
                        }
                    }
                    if !store.isContact(contact.id), !isOwnProfile {
                        profileAction("添加到联系人", icon: Image(systemName: "person.badge.plus")) { store.addContact(contact.id) }
                    }
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.surface.ignoresSafeArea(edges: .top))
        .buttonStyle(WeUICellButtonStyle())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showSettings) {
            ContactProfileSettingsView(store: store, contact: contact)
        }
        .onAppear {
            store.requestUserProfile(contact.id)
            store.loadUserProfilePhotos(contact.id)
            store.loadStoryLibrary(libraryKey)
        }
        .sheet(isPresented: $showCommonGroups) {
            CommonGroupsSheet(store: store, userID: contact.id, userName: name)
        }
        .confirmationDialog("音视频通话", isPresented: $showCallOptions, titleVisibility: .visible) {
            Button("视频通话") { store.startCall(to: contact.id, video: true) }
            Button("语音通话") { store.startCall(to: contact.id, video: false) }
            Button("取消", role: .cancel) { }
        }
    }

    private var idLine: String {
        let username = profile?.username ?? ""
        if store.disguiseModeEnabled {
            return username.isEmpty ? "未设置微信号" : "微信号：\(username)"
        }
        return username.isEmpty ? "Telegram ID：\(contact.id)" : "Telegram：@\(username)"
    }

    private var identity: some View {
        HStack(alignment: .top, spacing: 16) {
            NavigationLink(destination: ProfilePhotosView(store: store, userID: contact.id, name: name, isOwnProfile: isOwnProfile)) {
                Avatar(name: name, group: false, size: 64, photoPath: store.userAvatarPaths[contact.id],
                       animationPath: store.animatedAvatarPath(for: contact.id))
            }
            .accessibilityLabel("查看\(name)的头像历史")
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(name).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if let status = store.userEmojiStatuses[contact.id] {
                        EmojiStatusBadge(store: store, customEmojiID: status.customEmojiID, size: 21)
                    }
                }
                Text(idLine)
                    .font(.subheadline).foregroundStyle(WeUIStyle.secondaryText)
                    .textSelection(.enabled)
                if profile?.isBlocked == true {
                    Text("已加入黑名单").font(.subheadline).foregroundStyle(WeUIStyle.warning)
                } else if let status = store.userStatuses[contact.id], let title = status.title() {
                    Text(title).font(.subheadline).foregroundStyle(WeUIStyle.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(WeUIStyle.primaryText)
        .padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { ContactProfileSeparator(inset: 16) }
    }

    private var storyPreviews: some View {
        HStack(spacing: 4) {
            ForEach(stories) { item in ContactStoryThumbnail(store: store, item: item) }
        }
        .accessibilityHidden(true)
    }

    private func profileAction(_ title: String, icon: some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                icon.accessibilityHidden(true)
                Text(title).font(.body.weight(.semibold))
            }
            .font(.body.weight(.regular)).foregroundStyle(WeUIStyle.link)
            .frame(maxWidth: .infinity, minHeight: 56).padding(.vertical, 2)
            .background(WeUIStyle.surface).contentShape(Rectangle())
        }
    }
}

private struct ContactStoryThumbnail: View {
    @Bindable var store: TelegramStore
    let item: StoryItem
    @State private var image: UIImage?
    private var fileID: Int64? { item.kind == .video ? item.thumbnailFileID : item.fileID }
    private var path: String? {
        fileID.flatMap { store.localPath(for: $0, fallback: item.kind == .video ? item.thumbnailPath : item.filePath) }
    }
    var body: some View {
        Color.clear.frame(width: 48, height: 48)
            .background(WeUIStyle.background)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .task(id: path) {
                if let path {
                    let loaded = await Task.detached(priority: .utility) {
                        GalleryImageLoader.load(path: path, maxPixel: 160)
                    }.value
                    guard !Task.isCancelled else { return }
                    image = loaded
                } else {
                    image = item.miniThumbnail.flatMap(UIImage.init(data:))
                    if let fileID { store.downloadFile(fileID) }
                }
            }
    }
}

private struct ContactInformationView: View {
    @Bindable var store: TelegramStore
    let contact: ContactItem
    private var profile: UserProfile? { store.userProfiles[contact.id] }
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "朋友资料")
            ScrollView {
                VStack(spacing: 0) {
                    DetailInfoRow(title: store.disguiseModeEnabled ? "用户 ID" : "Telegram ID", value: "\(contact.id)")
                    if store.disguiseModeEnabled {
                        let username = profile?.username ?? ""
                        DetailInfoRow(title: "微信号", value: username.isEmpty ? "未设置" : username)
                    } else if let username = profile?.username, !username.isEmpty {
                        DetailInfoRow(title: "用户名", value: "@\(username)")
                    }
                    if let phone = profile?.phone, !phone.isEmpty { DetailInfoRow(title: "手机号", value: phone) }
                    if let bio = profile?.bio, !bio.isEmpty {
                        DetailInfoRow(title: store.disguiseModeEnabled ? "签名" : "简介", value: bio)
                    }
                }
                .textSelection(.enabled).background(WeUIStyle.surface).padding(.top, 8)
            }
        }
        .background(WeUIStyle.background).toolbar(.hidden, for: .navigationBar)
    }
}

private struct ContactProfileSettingsView: View {
    @Bindable var store: TelegramStore
    let contact: ContactItem
    @State private var confirmRemove = false
    @State private var showRename = false
    @State private var showRecommend = false
    @State private var showReport = false
    private var name: String { store.userNames[contact.id] ?? contact.name }
    private var profile: UserProfile? { store.userProfiles[contact.id] }
    private var privateChat: ChatItem? {
        store.chats.first { $0.userID == contact.id && !$0.isSecret }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "设置")
            ScrollView {
                VStack(spacing: 8) {
                    if store.isContact(contact.id) {
                        Button { showRename = true } label: {
                            WeChatSettingRow(title: "编辑备注", showsSeparator: false)
                        }
                        .accessibilityIdentifier("contact.settings.rename")
                    }
                    Button { showRecommend = true } label: {
                        WeChatSettingRow(title: "把TA推荐给朋友", showsSeparator: false)
                    }
                    .accessibilityIdentifier("contact.settings.recommend")
                    if profile?.isBot != true, contact.id != store.myUserID {
                        Button { store.createSecretChat(with: contact.id) } label: {
                            WeChatSettingRow(title: "发起秘密聊天", showsSeparator: false)
                        }
                    }
                    VStack(spacing: 0) {
                        Toggle("加入黑名单", isOn: Binding(
                            get: { profile?.isBlocked == true },
                            set: { store.setBlocked($0, userID: contact.id) }
                        ))
                        .tint(WeUIStyle.brand).font(.body)
                        .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 56)
                        .accessibilityIdentifier("contact.settings.block")
                        if privateChat != nil {
                            ContactProfileSeparator(inset: 16)
                            Button { showReport = true } label: {
                                WeChatSettingRow(title: "投诉", showsSeparator: false)
                            }
                        }
                    }
                    .background(WeUIStyle.surface)
                    if store.isContact(contact.id) {
                        Button(role: .destructive) { confirmRemove = true } label: {
                            Text("删除联系人").font(.body).foregroundStyle(WeUIStyle.warning)
                                .frame(maxWidth: .infinity, minHeight: 56).background(WeUIStyle.surface)
                        }
                        .accessibilityIdentifier("contact.settings.remove")
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .background(WeUIStyle.background).foregroundStyle(WeUIStyle.primaryText)
        .buttonStyle(WeUICellButtonStyle()).toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showRename) { ContactRemarkSheet(store: store, contact: contact) }
        .sheet(isPresented: $showRecommend) { ContactRecommendationSheet(store: store, contact: contact) }
        .sheet(isPresented: $showReport) {
            if let chat = privateChat { MessageReportSheet(store: store, chatID: chat.id) }
        }
        .confirmationDialog("从 Telegram 通讯录删除 \(name)？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("删除联系人", role: .destructive) { store.removeContact(contact.id) }
            Button("取消", role: .cancel) { }
        }
    }
}

private struct ContactRemarkSheet: View {
    @Bindable var store: TelegramStore
    let contact: ContactItem
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "编辑备注", cancelEnabled: !busy, actionTitle: "完成",
                              actionEnabled: !busy && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                busy = true; error = nil
                store.renameContact(contact.id, name: name) { message in
                    busy = false
                    if let message { error = message } else { dismiss() }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("备注名").font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(.horizontal, 16)
                    TextField("备注名", text: $name).padding(16).background(WeUIStyle.surface)
                        .accessibilityIdentifier("contact.remark.name")
                        .onChange(of: name) { _, value in if value.count > 64 { name = String(value.prefix(64)) } }
                    Text("备注名会同步到 Telegram 联系人。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(.horizontal, 16)
                    if busy { ProgressView().frame(maxWidth: .infinity) }
                    if let error { Text(error).foregroundStyle(WeUIStyle.warning).padding(.horizontal, 16) }
                }.padding(.top, 24)
            }
        }
        .background(WeUIStyle.background).interactiveDismissDisabled(busy)
        .onAppear { name = store.userNames[contact.id] ?? contact.name }
    }
}

private struct ContactRecommendationSheet: View {
    @Bindable var store: TelegramStore
    let contact: ContactItem
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var recipient: ChatItem?
    private var chats: [ChatItem] {
        store.chats.filter { !$0.isSecret && !$0.isChannel && $0.canSendOtherMessages
            && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
    }
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "推荐给朋友")
            SearchBox(text: $query)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(chats) { chat in
                        Button { recipient = chat } label: {
                            WeChatContactRow(name: chat.title, group: chat.isGroup,
                                             photoPath: chat.avatarPath, assetName: chat.avatarAssetName)
                        }
                    }
                    if chats.isEmpty { EmptyState(text: "没有找到聊天") }
                }
            }.scrollDismissesKeyboard(.interactively)
        }
        .background(WeUIStyle.background).buttonStyle(WeUICellButtonStyle())
        .confirmationDialog("发送\(store.userNames[contact.id] ?? contact.name)的名片给\(recipient?.title ?? "")？",
                            isPresented: Binding(get: { recipient != nil }, set: { if !$0 { recipient = nil } }),
                            titleVisibility: .visible) {
            Button("发送名片") {
                guard let recipient else { return }
                store.sendContact(contact.id, to: recipient.id)
                dismiss()
            }
            Button("取消", role: .cancel) { recipient = nil }
        }
    }
}

private struct ContactProfileSeparator: View {
    var inset: CGFloat = 16
    var body: some View {
        Rectangle().fill(WeUIStyle.separator.opacity(0.4)).frame(height: 0.5)
            .padding(.leading, inset).accessibilityHidden(true)
    }
}

/// Telegram's profile-photo history (PeerInfoAvatarListNode), adapted to WeChat-style grids.
struct ProfilePhotosView: View {
    @Bindable var store: TelegramStore
    let userID: Int64
    let name: String
    var isOwnProfile = false
    @State private var selectedPhoto: UserAvatarPhoto?
    @State private var showPicker = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var importing = false
    @State private var uploading = false
    @State private var importError: String?

    private var photos: [UserAvatarPhoto] { store.userProfilePhotos[userID] ?? [] }
    private var isLoading: Bool { store.userProfilePhotosLoading.contains(userID) }
    private var canManage: Bool { isOwnProfile && userID == store.myUserID }
    private var busy: Bool { importing || uploading || store.profilePhotoMutationID != nil }
    private var error: String? { store.userProfilePhotosErrors[userID] }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "历史头像", trailingSymbol: canManage ? "plus" : nil,
                       trailingLabel: "更换头像", trailingAction: { if !busy { showPicker = true } })
            ScrollView {
                VStack(spacing: 16) {
                    if !photos.isEmpty {
                        HStack {
                            Text(store.userProfilePhotoCounts[userID].map { "共 \($0) 张头像" } ?? "头像历史")
                            Spacer()
                            if busy { ProgressView() }
                        }
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        photoGrid
                    }
                    if photos.isEmpty && busy { ProgressView("正在更新头像").padding(.vertical, 20) }
                    if let error {
                        VStack(spacing: 12) {
                            Text(photos.isEmpty ? "暂时无法加载头像" : "未能加载更多头像")
                                .font(.system(size: 16, weight: .medium))
                            Text(error).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                .multilineTextAlignment(.center)
                            Button("重试") { store.loadUserProfilePhotos(userID, refresh: photos.isEmpty) }
                                .foregroundStyle(WeUIStyle.link).frame(minWidth: 80, minHeight: 44)
                        }
                        .padding(.vertical, 28)
                    } else if isLoading {
                        ProgressView().padding(.vertical, 32).accessibilityLabel("正在加载头像")
                    } else if photos.isEmpty {
                        EmptyState(text: "暂无可见的历史头像")
                    } else if !store.userProfilePhotosReachedEnd.contains(userID) {
                        Button("加载更多") { store.loadUserProfilePhotos(userID) }
                            .foregroundStyle(WeUIStyle.link).frame(minHeight: 44)
                    }
                    Text(canManage ? "点按查看大图。右上角可更换头像；历史头像可在大图中设为头像或删除。动态头像需为正方形 MP4，时长不超过 10 秒、大小不超过 2 MB。"
                         : "这里只显示 Telegram 允许你查看的历史头像。")
                        .font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
            }
            .background(WeColors.canvas)
            .refreshable {
                guard !busy else { return }
                store.loadUserProfilePhotos(userID, refresh: true)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadUserProfilePhotos(userID) }
        .fullScreenCover(item: $selectedPhoto) { photo in
            ProfilePhotoViewer(store: store, userID: userID, name: name,
                               initialPhotoID: photo.id, canManage: canManage)
        }
        .photosPicker(isPresented: $showPicker, selection: $avatarItem, matching: .any(of: [.images, .videos]))
        .task(id: avatarItem) {
            guard let item = avatarItem, canManage, !busy else { return }
            importing = true
            defer { importing = false; avatarItem = nil }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    importError = "无法读取所选媒体，请重新选择"; return
                }
                guard !Task.isCancelled, canManage else { return }
                let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                let fileExtension = item.supportedContentTypes.first?.preferredFilenameExtension ?? (isVideo ? "mp4" : "jpg")
                uploading = true
                store.setProfilePhoto(data: data, fileExtension: fileExtension) { error in
                    uploading = false
                    if let error { importError = error } else { store.showToast("头像已更新") }
                }
            } catch {
                if !Task.isCancelled { importError = "无法读取所选媒体：\(error.localizedDescription)" }
            }
        }
        .alert("无法更换头像", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("知道了", role: .cancel) { importError = nil }
        } message: { Text(importError ?? "") }
    }
    private var photoGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 16) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                photoButton(photo)
                    .onAppear {
                        if index >= photos.count - 8, error == nil { store.loadUserProfilePhotos(userID) }
                    }
            }
        }
    }

    private func photoButton(_ photo: UserAvatarPhoto) -> some View {
        let isCurrent = photo.id == store.userCurrentProfilePhotoIDs[userID]
        return Button { selectedPhoto = photo } label: {
            VStack(spacing: 7) {
                Avatar(name: name, group: false, size: 104, photoPath: photo.path)
                    .overlay(alignment: .bottomTrailing) {
                        if photo.hasAnimation {
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(.white).padding(5).shadow(radius: 2)
                        }
                    }
                Text(isCurrent
                     ? "当前头像" : (photo.date?.chatDateLabel ?? "Telegram 头像"))
                    .font(.system(size: 12))
                    .foregroundStyle(isCurrent
                                     ? WeColors.green : WeUIStyle.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(WeUICellButtonStyle())
        .accessibilityLabel("\(isCurrent ? "当前头像" : "历史头像")，\(photo.date?.chatDateLabel ?? "无日期")")
    }

}

/// Live profile-photo pages keep downloaded files and current-photo permissions up to date.
struct ProfilePhotoViewer: View {
    @Bindable var store: TelegramStore
    let userID: Int64
    let name: String
    let initialPhotoID: Int64
    var canManage = false
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: Int64 = 0
    @State private var confirmDelete = false
    @State private var actionError: String?

    private var photos: [UserAvatarPhoto] { store.userProfilePhotos[userID] ?? [] }
    private var current: UserAvatarPhoto? { photos.first { $0.id == selectedID } }
    private var busy: Bool { store.profilePhotoMutationID != nil }
    private var own: Bool { canManage && userID == store.myUserID }

    var body: some View {
        GeometryReader { _ in
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 16) {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.system(size: 17, weight: .medium))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("关闭头像")
                        Spacer()
                        Text(positionText).font(.system(size: 15)).monospacedDigit()
                        Spacer()
                        Color.clear.frame(width: 44, height: 44)
                    }
                    .padding(.horizontal, 12)
                    TabView(selection: $selectedID) {
                        ForEach(photos) { photo in
                            ProfilePhotoContent(photo: photo, name: name, isSelected: selectedID == photo.id)
                                .tag(photo.id)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    VStack(spacing: 6) {
                        Text(name).font(.system(size: 20, weight: .semibold))
                        Text(current?.date?.chatDateLabel ?? "Telegram 头像")
                            .font(.system(size: 14)).foregroundStyle(.white.opacity(0.7))
                        if selectedID == store.userCurrentProfilePhotoIDs[userID] {
                            Text("当前头像").font(.system(size: 12)).foregroundStyle(WeColors.green)
                        }
                        if let error = store.userProfilePhotosErrors[userID] {
                            Text(error).font(.system(size: 12)).lineLimit(2).foregroundStyle(.white.opacity(0.7))
                            Button("重试加载") { store.loadUserProfilePhotos(userID) }.frame(minHeight: 44)
                        } else if store.userProfilePhotosLoading.contains(userID) {
                            ProgressView().tint(.white)
                        }
                    }
                    .padding(.horizontal, 20)
                    if own, let current {
                        HStack(spacing: 20) {
                            if selectedID != store.userCurrentProfilePhotoIDs[userID] {
                                Button("设为头像") {
                                    store.restoreProfilePhoto(current.id) { error in
                                        if let error { actionError = error }
                                        else { store.showToast("头像已更新"); dismiss() }
                                    }
                                }
                                .frame(minWidth: 100, minHeight: 44)
                            }
                            Button(role: .destructive) { confirmDelete = true } label: {
                                Label("删除头像", systemImage: "trash").frame(minWidth: 100, minHeight: 44)
                            }
                            if busy { ProgressView().tint(.white) }
                        }
                        .font(.system(size: 16, weight: .medium)).disabled(busy)
                    }
                    Spacer(minLength: 12)
                }
                .foregroundStyle(.white)
            }
        }
        // Keep the viewer's theme local; a presentation-wide preference can outlive dismissal.
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .onAppear { selectedID = initialPhotoID; loadSelection() }
        .onChange(of: selectedID) { _, _ in loadSelection() }
        .onChange(of: photos.map(\.id)) { _, ids in
            if !ids.isEmpty, !ids.contains(selectedID) { selectedID = ids[0] }
            loadSelection()
        }
        .confirmationDialog("删除这张头像？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除头像", role: .destructive) {
                let photoID = selectedID
                store.deleteProfilePhoto(photoID) { error in
                    if let error { actionError = error }
                    else { store.showToast("头像已删除"); dismiss() }
                }
            }
            Button("取消", role: .cancel) { }
        } message: { Text("删除后无法恢复。") }
        .alert("操作未完成", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("知道了", role: .cancel) { actionError = nil }
        } message: { Text(actionError ?? "") }
    }

    private var positionText: String {
        guard let index = photos.firstIndex(where: { $0.id == selectedID }) else { return "头像" }
        return "\(index + 1) / \(store.userProfilePhotoCounts[userID] ?? photos.count)"
    }

    private func loadSelection() {
        store.requestProfilePhotoMedia(userID: userID, photoID: selectedID)
        if let index = photos.firstIndex(where: { $0.id == selectedID }), index >= photos.count - 3,
           store.userProfilePhotosErrors[userID] == nil {
            store.loadUserProfilePhotos(userID)
        }
    }
}

private struct ProfilePhotoContent: View {
    let photo: UserAvatarPhoto
    let name: String
    let isSelected: Bool
    @State private var image: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                    if isSelected, !reduceMotion, let path = photo.animationPath ?? photo.smallAnimationPath {
                        LoopingVideoView(path: path)
                            .aspectRatio(image.size.width / max(1, image.size.height), contentMode: .fit)
                    }
                } else {
                    ProgressView().tint(.white).accessibilityLabel("正在下载头像")
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityLabel("\(name)的头像")
        .task(id: photo.path) {
            guard let path = photo.path else { image = nil; return }
            let loaded = await Task.detached(priority: .userInitiated) {
                GalleryImageLoader.load(path: path, maxPixel: 2048)
            }.value
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

/// Telegram's "共同群组" list for a user (getGroupsInCommon).
struct CommonGroupsSheet: View {
    @Bindable var store: TelegramStore
    let userID: Int64
    let userName: String
    @Environment(\.dismiss) private var dismiss

    private var groups: [ChatItem] {
        (store.commonGroupIDs[userID] ?? []).compactMap { id in store.chats.first { $0.id == id } }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "共同群组", leadingTitle: "完成")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(groups) { chat in
                        Button { store.createChat(with: chat.id); dismiss() } label: {
                            WeChatContactRow(name: chat.title, group: true, photoPath: chat.avatarPath)
                        }
                    }
                    if groups.isEmpty { EmptyState(text: "暂无共同群组") }
                }
            }
            .buttonStyle(WeUICellButtonStyle())
        }
        .background(WeUIStyle.background)
        .onAppear { store.requestCommonGroups(userID) }
    }
}

struct GroupDirectoryView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        ChatDirectoryView(store: store, title: "群组", chats: store.chats.filter(\.isGroup))
    }
}

struct ChannelDirectoryView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        ChatDirectoryView(store: store, title: "频道", chats: store.chats.filter(\.isChannel))
    }
}

struct ArchiveChatsView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "归档聊天")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.archivedChats) { chat in
                        NavigationLink(destination: ChatDestinationView(store: store, chatID: chat.id)) { ChatRow(store: store, chat: chat) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("移出归档", systemImage: "tray.and.arrow.up") {
                                    store.setArchived(false, for: chat.id)
                                }
                            }
                    }
                    if !store.archiveAllLoaded {
                        if store.archiveChatsLoadFailed {
                            Button("加载失败，点击重试") { store.loadMoreArchiveChats() }
                                .font(.system(size: 13)).tint(WeColors.green)
                                .padding(.vertical, 14)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .padding(.vertical, 14)
                                .task(id: store.loadingMoreArchive) { store.loadMoreArchiveChats() }
                        }
                    } else if store.archiveAllLoaded && !store.archivedChats.isEmpty {
                        Text("没有更多了")
                            .font(.system(size: 13))
                            .foregroundStyle(WeColors.secondary)
                            .padding(.vertical, 14)
                    }
                    if store.archiveAllLoaded && store.archivedChats.isEmpty { EmptyState(text: "暂无归档聊天") }
                }
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct BotDirectoryView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        ChatDirectoryView(store: store, title: "机器人", chats: store.chats.filter(\.isBot))
    }
}

private struct ChatDirectoryView: View {
    @Bindable var store: TelegramStore
    let title: String
    let chats: [ChatItem]

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: title)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(chats) { chat in
                        NavigationLink(destination: ChatDestinationView(store: store, chatID: chat.id)) {
                            HStack(spacing: 12) {
                                Avatar(name: chat.title, group: chat.isGroup, size: 42,
                                       photoPath: chat.avatarPath, assetName: chat.avatarAssetName)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(chat.title).font(.system(size: WeUIStyle.cellTitleFont)).foregroundStyle(WeUIStyle.primaryText)
                                    Text(chat.preview).font(.system(size: WeUIStyle.cellDescriptionFont)).foregroundStyle(WeUIStyle.tertiaryText).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(height: 64).background(WeUIStyle.surface)
                            .overlay(alignment: .bottomTrailing) {
                                Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 70)
                            }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if chats.isEmpty { EmptyState(text: "暂无\(title)") }
                }
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct MediaArchiveView: View {
    @Bindable var store: TelegramStore

    private var records: [MediaRecord] {
        var result: [MediaRecord] = []
        for chat in store.chats {
            for message in store.cachedMessages(in: chat.id) {
                switch message.kind {
                case .photo, .video, .document, .voice:
                    result.append(MediaRecord(chatID: chat.id, chatTitle: chat.title, message: message))
                default: continue
                }
            }
        }
        return Array(result.sorted { $0.message.date > $1.message.date }.prefix(60))
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "媒体和文件")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(records) { record in
                        NavigationLink(destination: ChatDestinationView(store: store, chatID: record.chatID)) {
                            HStack(spacing: 12) {
                                Image(systemName: record.symbol)
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(record.tint)
                                    .frame(width: 42, height: 42)
                                    .background(WeColors.canvas, in: RoundedRectangle(cornerRadius: 7))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(record.title).font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                                    Text("\(record.chatTitle) · \(record.message.date.weChatTime)")
                                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(height: 62).background(WeUIStyle.surface)
                            .overlay(alignment: .bottomTrailing) {
                                Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 70)
                            }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if records.isEmpty { EmptyState(text: "加载过的媒体和文件会显示在这里") }
                }
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct MediaRecord: Identifiable {
    let chatID: Int64
    let chatTitle: String
    let message: MessageItem
    var id: String { "\(chatID)-\(message.id)" }
    var title: String {
        switch message.kind {
        case .photo: "图片"
        case .video: "视频"
        case .voice: "语音消息 · \(message.duration) 秒"
        case .document: message.fileName ?? message.text
        default: message.text
        }
    }
    var symbol: String {
        switch message.kind {
        case .photo: "photo"
        case .video: "video"
        case .voice: "waveform"
        default: "doc"
        }
    }
    var tint: Color { message.kind == .document ? .blue : WeColors.green }
}

struct AccountProfileView: View {
    @Bindable var store: TelegramStore
    @State private var showEdit = false
    @State private var showQR = false
    @State private var showEmojiStatus = false
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var username = ""
    @State private var bio = ""

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "个人资料")
            ScrollView {
                VStack(spacing: 8) {
                    VStack(spacing: 0) {
                        NavigationLink(destination: ProfilePhotosView(store: store, userID: store.myUserID,
                                                                      name: store.myName, isOwnProfile: true)) {
                            HStack {
                                Text("头像").font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer()
                                Avatar(name: store.myName, group: false, size: 32,
                                       photoPath: store.userAvatarPaths[store.myUserID],
                                       animationPath: store.animatedAvatarPath(for: store.myUserID))
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        .accessibilityLabel("头像，查看历史或更换头像")

                        DetailInfoRow(title: "名字", value: store.myName.isEmpty ? "未设置" : store.myName)
                        DetailInfoRow(title: "手机号", value: store.myPhone.isEmpty ? "未提供" : store.myPhone)
                        let publicUsername = store.userProfiles[store.myUserID]?.username ?? ""
                        DetailInfoRow(
                            title: store.disguiseModeEnabled ? "微信号" : "用户名",
                            value: publicUsername.isEmpty ? "未设置" : (store.disguiseModeEnabled ? publicUsername : "@" + publicUsername)
                        )

                        Button { showQR = true } label: {
                            HStack(spacing: 10) {
                                Text("我的二维码").font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 8)
                                WeChatSymbol(name: "qrcode", size: 20).foregroundStyle(WeUIStyle.tertiaryText)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        }
                        .buttonStyle(WeUICellButtonStyle())

                        DetailInfoRow(title: "用户 ID", value: store.myUserID == 0 ? "—" : "\(store.myUserID)")
                        DetailInfoRow(title: store.disguiseModeEnabled ? "签名" : "简介",
                                      value: store.userProfiles[store.myUserID]?.bio ?? "未设置")
                    }
                    .background(WeUIStyle.surface)

                    VStack(spacing: 0) {
                        Button { showEmojiStatus = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "face.smiling")
                                    .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text("表情状态").font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                if let status = store.myEmojiStatus {
                                    EmojiStatusBadge(store: store, customEmojiID: status.customEmojiID, size: 22)
                                } else {
                                    Text(store.isPremium ? "未设置" : "Premium 功能")
                                        .font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                                }
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 52) }
                        }
                        .buttonStyle(WeUICellButtonStyle())

                        NavigationLink(destination: BusinessProfileView(store: store)) {
                            HStack(spacing: 12) {
                                Image(systemName: "briefcase")
                                    .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text("Business 资料").font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                Text(store.businessProfileInfo?.location == nil &&
                                     store.businessProfileInfo?.openingHours == nil &&
                                     store.businessProfileInfo?.greetingMessageSettings == nil &&
                                     store.businessProfileInfo?.awayMessageSettings == nil &&
                                     store.businessProfileInfo?.startPage == nil ? "未设置" : "已设置")
                                    .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 52) }
                        }
                        .buttonStyle(WeUICellButtonStyle())

                        NavigationLink(destination: ReceivedGiftsView(store: store, ownerID: store.myUserID,
                                                                      ownerName: store.myName)) {
                            HStack(spacing: 12) {
                                Image(systemName: "gift")
                                    .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                                Text("礼物").font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        .accessibilityLabel("礼物，查看收到的礼物")
                    }
                    .background(WeUIStyle.surface)
                }
                .padding(.top, 10)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if store.myUserID > 0 {
                store.requestUserProfile(store.myUserID)
                store.loadUserProfilePhotos(store.myUserID)
            }
        }
        .sheet(isPresented: $showQR) {
            MyQRCodeSheet(store: store, link: store.myProfileLink)
        }
        .sheet(isPresented: $showEmojiStatus) {
            EmojiStatusPickerSheet(store: store)
        }
        .safeAreaInset(edge: .bottom) {
            Button("编辑资料") {
                firstName = store.myFirstName
                lastName = store.myLastName
                username = store.userProfiles[store.myUserID]?.username ?? ""
                bio = store.userProfiles[store.myUserID]?.bio ?? ""
                showEdit = true
            }
            .buttonStyle(WeUIPrimaryButtonStyle())
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(WeColors.canvas)
        }
        .sheet(isPresented: $showEdit) {
            VStack(spacing: 0) {
                WeChatSheetHeader(title: "编辑资料", actionTitle: "保存",
                                  actionEnabled: !firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    store.saveOwnProfile(firstName: firstName, lastName: lastName,
                                         username: username, bio: bio)
                    showEdit = false
                }
                ScrollView {
                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "姓名")
                        WeChatFormField(title: "名字", prompt: "输入名字", text: $firstName)
                        WeChatFormField(title: "姓氏", prompt: "选填", text: $lastName)
                        WeChatSectionHeader(title: "公开资料")
                        WeChatFormField(title: "用户名", prompt: "Telegram 用户名", text: $username, identifier: true)
                        WeChatFormField(title: "简介", prompt: "介绍一下自己", text: $bio, multiline: true)
                        Text("用户名用于让其他 Telegram 用户找到你。")
                            .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(WeUIStyle.background)
        }
    }

}

/// WeChat's "我的二维码": a scannable code for the current account's profile link.
struct MyQRCodeSheet: View {
    @Bindable var store: TelegramStore
    let link: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "我的二维码", leadingTitle: "完成")
            ScrollView {
                VStack(spacing: 20) {
                    HStack(spacing: 14) {
                        Avatar(name: store.myName, group: false, size: 52,
                               photoPath: store.userAvatarPaths[store.myUserID])
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Text(store.myName.isEmpty ? "我" : store.myName)
                                    .font(.system(size: 18, weight: .semibold))
                                if let status = store.myEmojiStatus {
                                    EmojiStatusBadge(store: store, customEmojiID: status.customEmojiID, size: 18)
                                }
                            }
                            Text(link)
                                .font(.system(size: 13)).foregroundStyle(WeColors.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 12))

                    QRCodeView(text: link, label: "我的二维码")
                        .frame(width: 240, height: 240)
                        .padding(20)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))

                    Text("扫一扫上面的二维码，加我为好友")
                        .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                }
                .padding(20)
            }
            .background(WeUIStyle.background)
        }
    }
}

/// Wegram-specific customization, separate from Telegram/WeChat-compatible settings.
struct WegramSettingsView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Wegram设置")
            ScrollView {
                VStack(spacing: 10) {
                    VStack(spacing: 0) {
                        Toggle(isOn: Binding(
                            get: { store.disguiseModeEnabled },
                            set: { store.setDisguiseMode($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("伪装模式")
                                    .font(.system(size: 17))
                                    .foregroundStyle(WeUIStyle.primaryText)
                                Text("开启后首页显示微信、桌面图标换成微信图标，Telegram 官方账号显示为微信团队")
                                    .font(.system(size: 13))
                                    .foregroundStyle(WeUIStyle.tertiaryText)
                            }
                        }
                        .tint(WeColors.green)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 64)
                        .background(WeUIStyle.surface)
                    }
                    .background(WeUIStyle.surface)

                    NavigationLink(destination: DiagnosticsLogView(store: store)) {
                        DiscoverRow(symbol: "stethoscope", title: "诊断日志", tint: .gray,
                                    detail: "TDLib 日志的开关、导出与清除")
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    .background(WeUIStyle.surface)
                }
                .padding(.top, 10).padding(.bottom, 24)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

struct QuickReplyShortcutsView: View {
    @Bindable var store: TelegramStore
    @State private var showCreate = false
    @State private var editingShortcut: QuickReplyShortcutItem?
    @State private var deletingShortcut: QuickReplyShortcutItem?
    @State private var actionError: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "快捷回复", trailingSymbol: store.isPremium && !store.quickReplyWriting.contains(0) ? "plus" : nil,
                       trailingLabel: "新建快捷回复") {
                showCreate = true
            }
            ScrollView {
                if store.isPremium {
                    LazyVStack(spacing: 0) {
                        WeChatSectionHeader(title: "我的快捷回复")
                        if store.quickReplyShortcutsLoading {
                            ProgressView("正在读取…").frame(maxWidth: .infinity, minHeight: 64).background(WeUIStyle.surface)
                        }
                        if let error = store.quickReplyLoadError {
                            Text(error + "\n下拉可重新读取。")
                                .font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(16).background(WeUIStyle.surface)
                        }
                        if store.quickReplyShortcuts.isEmpty && !store.quickReplyShortcutsLoading && store.quickReplyLoadError == nil {
                            EmptyState(text: "还没有快捷回复")
                                .frame(maxWidth: .infinity, minHeight: 180)
                                .background(WeUIStyle.surface)
                        } else {
                            ForEach(Array(store.quickReplyShortcuts.enumerated()), id: \.element.id) { entry in
                                let shortcutIndex = entry.offset
                                let shortcut = entry.element
                                NavigationLink(destination: QuickReplyMessagesView(store: store, shortcutID: shortcut.id)) {
                                    HStack(spacing: 12) {
                                        Image(systemName: "text.bubble.fill")
                                            .font(.system(size: 19))
                                            .foregroundStyle(WeColors.green)
                                            .frame(width: 28)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("/\(shortcut.name)")
                                                .font(.system(size: 16, weight: .medium))
                                                .foregroundStyle(WeUIStyle.primaryText)
                                                .lineLimit(1)
                                            Text(shortcut.preview)
                                                .font(.system(size: 13))
                                                .foregroundStyle(WeUIStyle.secondaryText)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        Text("\(shortcut.messageCount) 条")
                                            .font(.system(size: 12))
                                            .foregroundStyle(WeUIStyle.tertiaryText)
                                        WeUIAccessory()
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 66)
                                    .background(WeUIStyle.surface)
                                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 56) }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(WeUICellButtonStyle())
                                .contextMenu {
                                    Button("上移", systemImage: "arrow.up") {
                                        moveShortcut(at: shortcutIndex, by: -1)
                                    }
                                    .disabled(shortcutIndex == 0)
                                    Button("下移", systemImage: "arrow.down") {
                                        moveShortcut(at: shortcutIndex, by: 1)
                                    }
                                    .disabled(shortcutIndex == store.quickReplyShortcuts.count - 1)
                                    Button("重命名", systemImage: "pencil") { editingShortcut = shortcut }
                                    Button("删除快捷回复", systemImage: "trash", role: .destructive) {
                                        deletingShortcut = shortcut
                                    }
                                }
                                .disabled(store.quickReplyWriting.contains(shortcut.id))
                            }
                        }
                    }
                    .padding(.bottom, 24)
                } else {
                    QuickReplyPremiumPrompt(store: store)
                }
            }
            .refreshable { store.loadQuickReplyShortcuts(force: true) }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
        .toolbar(.hidden, for: .navigationBar)
        .task { store.loadQuickReplyShortcuts() }
        .onChange(of: store.quickReplySessionID) { _, _ in showCreate = false; editingShortcut = nil; deletingShortcut = nil }
        .sheet(isPresented: $showCreate) {
            QuickReplyCreateSheet(store: store)
        }
        .sheet(item: $editingShortcut) { shortcut in
            QuickReplyRenameSheet(name: shortcut.name) { name, completion in
                store.renameQuickReply(shortcut.id, to: name, completion: completion)
            }
        }
        .confirmationDialog("删除快捷回复？", isPresented: Binding(
            get: { deletingShortcut != nil }, set: { if !$0 { deletingShortcut = nil } }),
            titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                guard let shortcut = deletingShortcut else { return }
                store.deleteQuickReply(shortcut.id) { error in
                    if let error { actionError = error }
                    deletingShortcut = nil
                }
            }
        }
        .alert("操作未完成", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("好", role: .cancel) { actionError = nil }
        } message: { Text(actionError ?? "") }
    }

    private func moveShortcut(at index: Int, by offset: Int) {
        let destination = index + offset
        guard store.quickReplyShortcuts.indices.contains(index),
              store.quickReplyShortcuts.indices.contains(destination) else { return }
        var shortcuts = store.quickReplyShortcuts
        shortcuts.swapAt(index, destination)
        store.reorderQuickReplyShortcuts(shortcuts)
    }
}

private struct QuickReplyMediaRequest: Identifiable {
    let id = UUID()
    let session: UUID
}

private struct QuickReplyCreateSheet: View {
    @Bindable var store: TelegramStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var text = ""
    @State private var usesMedia = false
    @State private var saving = false
    @State private var error: String?
    @State private var session: UUID
    @State private var selectingMedia = false
    @State private var mediaAccepted = false

    init(store: TelegramStore) {
        self.store = store; _session = State(initialValue: store.quickReplySessionID)
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "新建快捷回复", cancelEnabled: !saving,
                              actionTitle: saving ? "保存中" : (usesMedia ? "下一步" : "保存"),
                              actionEnabled: !saving && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                && name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count <= 32
                                && (usesMedia || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) {
                error = nil
                if usesMedia { mediaAccepted = false; selectingMedia = true }
                else {
                    saving = true
                    store.createQuickReply(name: name, text: text, session: session) { message in
                        saving = false
                        if let message { error = message } else { dismiss() }
                    }
                }
            }
            ScrollView {
                WeChatFormField(title: "名称", prompt: "例如：问候", text: $name, identifier: true).disabled(saving).padding(.top, 12)
                Picker("首条消息", selection: $usesMedia) {
                    Text("文字").tag(false)
                    Text("照片或视频").tag(true)
                }.pickerStyle(.segmented).disabled(saving).padding(16)
                if usesMedia {
                    Text("下一步选择照片或视频，可编辑说明、裁剪或涂鸦。只添加到此快捷回复，发送给客户时仍需在聊天中选择。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                } else {
                    WeChatFormField(title: "内容", prompt: "输入常用回复", text: $text, multiline: true).disabled(saving)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
                if saving { ProgressView("正在保存…").padding() }
            }
        }.background(WeUIStyle.background).interactiveDismissDisabled(saving)
        .fullScreenCover(isPresented: $selectingMedia, onDismiss: { if mediaAccepted { dismiss() } }) {
            TelegramMediaComposer(actionTitle: "创建") { outputs in
                await withCheckedContinuation { continuation in
                    store.addQuickReplyMedia(shortcutID: 0, session: session, media: outputs, newShortcutName: name) { message in
                        if message == nil { mediaAccepted = true }
                        continuation.resume(returning: message)
                    }
                }
            }
        }
    }
}

private struct QuickReplyMessagesView: View {
    @Bindable var store: TelegramStore
    let shortcutID: Int32
    @State private var showAddMessage = false
    @State private var showAddChoice = false
    @State private var mediaRequest: QuickReplyMediaRequest?
    @State private var showFileImporter = false
    @State private var showAudioImporter = false
    @State private var editingMessage: QuickReplyMessageItem?
    @State private var deletingMessage: QuickReplyMessageItem?
    @State private var actionError: String?

    private var shortcut: QuickReplyShortcutItem? {
        store.quickReplyShortcuts.first { $0.id == shortcutID }
    }
    private var busy: Bool { store.quickReplyWriting.contains(shortcutID) }

    /// 把安全作用域文件拷贝到临时目录后交给 store（TDLib 稍后按路径上传）。
    private func addPickedFile(url: URL, isAudio: Bool) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        do {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            actionError = "无法读取所选文件：\(error.localizedDescription)"
            return
        }
        store.addQuickReplyFile(shortcutID: shortcutID, session: store.quickReplySessionID,
                                url: target, isAudio: isAudio) { actionError = $0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: shortcut.map { "/\($0.name)" } ?? "快捷回复消息",
                       trailingSymbol: store.isPremium && shortcut != nil && !busy ? "plus" : nil, trailingLabel: "添加消息") {
                if !busy { showAddChoice = true }
            }
            if store.isPremium {
                List {
                    Section {
                        HStack {
                            Text("快捷回复名称")
                            Spacer()
                            Text(shortcut?.name ?? "")
                                .foregroundStyle(WeUIStyle.secondaryText)
                        }
                    }
                    Section("消息") {
                        if let error = store.quickReplyMessageErrors[shortcutID] {
                            Text(error + "\n下拉可重新读取。")
                                .font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                        }
                        if store.quickReplyMessagesLoading.contains(shortcutID) &&
                            store.quickReplyMessages[shortcutID] == nil {
                            ProgressView().frame(maxWidth: .infinity)
                        } else if store.quickReplyMessages[shortcutID]?.isEmpty != false {
                            Text("没有快捷回复消息")
                                .foregroundStyle(WeUIStyle.secondaryText)
                        } else {
                            ForEach(store.quickReplyMessages[shortcutID] ?? []) { message in
                                Group {
                                    if message.supportsTextEditing || message.supportsMediaReplacement {
                                        Button { editingMessage = message } label: { messageContent(message) }
                                            .buttonStyle(.plain).disabled(busy)
                                            .accessibilityHint(message.isText ? "编辑此条常用文字" : "编辑此媒体的说明")
                                    } else { messageContent(message) }
                                }
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button("删除", systemImage: "trash", role: .destructive) {
                                            deletingMessage = message
                                        }.disabled(busy)
                                        if message.sendingState == "messageSendingStateFailed", message.canRetry {
                                            Button("重试", systemImage: "arrow.clockwise") {
                                                store.retryQuickReplyMessage(shortcutID: shortcutID, messageID: message.id) { actionError = $0 }
                                            }.tint(WeColors.green).disabled(busy)
                                        }
                                    }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .background(WeUIStyle.background)
                .refreshable { store.reloadQuickReplyMessages(shortcutID) }
            } else {
                QuickReplyPremiumPrompt(store: store)
            }
        }
        .background(WeUIStyle.background)
        .toolbar(.hidden, for: .navigationBar)
        .task { store.loadQuickReplyMessages(shortcutID: shortcutID) }
        .onChange(of: store.quickReplySessionID) { _, _ in
            showAddChoice = false; showAddMessage = false; mediaRequest = nil; editingMessage = nil; deletingMessage = nil
        }
        .confirmationDialog("添加快捷回复消息", isPresented: $showAddChoice, titleVisibility: .visible) {
            Button("文字") { showAddMessage = true }
            Button("照片或视频") { mediaRequest = QuickReplyMediaRequest(session: store.quickReplySessionID) }
            Button("文件") { showFileImporter = true }
            Button("音频") { showAudioImporter = true }
            Button("取消", role: .cancel) {}
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.data],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            addPickedFile(url: url, isAudio: false)
        }
        .fileImporter(isPresented: $showAudioImporter, allowedContentTypes: [.audio],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            addPickedFile(url: url, isAudio: true)
        }
        .sheet(isPresented: $showAddMessage) {
            QuickReplyTextEditorSheet(title: "添加快捷回复消息", initialName: shortcut?.name ?? "", initialText: "",
                                      showsName: false) { _, text, completion in
                store.addQuickReplyMessage(shortcutID: shortcutID, text: text, completion: completion)
            }
        }
        .sheet(item: $editingMessage) { message in
            QuickReplyMessageEditorSheet(store: store, shortcutID: shortcutID, original: message)
        }
        .fullScreenCover(item: $mediaRequest) { request in
            TelegramMediaComposer(actionTitle: "添加") { outputs in
                await withCheckedContinuation { continuation in
                    store.addQuickReplyMedia(shortcutID: shortcutID, session: request.session, media: outputs) { continuation.resume(returning: $0) }
                }
            }
        }
        .confirmationDialog("删除这条快捷回复消息？", isPresented: Binding(get: { deletingMessage != nil }, set: { if !$0 { deletingMessage = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                guard let message = deletingMessage else { return }
                store.deleteQuickReplyMessages([message.id], in: shortcutID) { actionError = $0 }
                deletingMessage = nil
            }
            Button("取消", role: .cancel) { deletingMessage = nil }
        } message: { Text("已经发送到聊天中的消息不会删除。") }
        .alert("操作未完成", isPresented: Binding(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("好", role: .cancel) { actionError = nil }
        } message: { Text(actionError ?? "") }
    }

    private func messageContent(_ message: QuickReplyMessageItem) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(rowTitle(message))
                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText).lineLimit(4)
                if !message.isText, !message.editableText.isEmpty {
                    Text(message.editableText).font(.subheadline).foregroundStyle(WeUIStyle.secondaryText).lineLimit(3)
                }
                if message.sendingState == "messageSendingStatePending" {
                    Label("正在同步…", systemImage: "clock").font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                } else if message.sendingState == "messageSendingStateFailed" {
                    Label(message.sendingError.isEmpty ? "添加失败" : message.sendingError, systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    if let retry = message.retryAt, retry > Date() {
                        Text("可重试时间：\(retry.formatted(date: .omitted, time: .standard))")
                            .font(.caption).foregroundStyle(WeUIStyle.secondaryText)
                    }
                }
            }
            Spacer(minLength: 0)
            if message.supportsTextEditing || message.supportsMediaReplacement { WeUIAccessory() }
        }.padding(.vertical, 6).frame(minHeight: 44).contentShape(Rectangle())
    }

    private func rowTitle(_ message: QuickReplyMessageItem) -> String {
        switch message.content.string("@type") {
        case "messagePhoto": return "照片"
        case "messageVideo": return "视频"
        case "messageAnimation": return "动画"
        case "messageAudio": return message.content.object("audio").string("title").isEmpty ? "音频" : message.content.object("audio").string("title")
        case "messageDocument": return message.content.object("document").string("file_name").isEmpty ? "文件" : message.content.object("document").string("file_name")
        default: return message.preview.isEmpty ? "消息" : message.preview
        }
    }
}

private struct QuickReplyMessageEditorSheet: View {
    @Bindable var store: TelegramStore
    let shortcutID: Int32
    let original: QuickReplyMessageItem
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var saving = false
    @State private var error: String?
    @State private var session: UUID
    @State private var replacingMedia = false
    @State private var replacementAccepted = false

    init(store: TelegramStore, shortcutID: Int32, original: QuickReplyMessageItem) {
        self.store = store; self.shortcutID = shortcutID; self.original = original
        _text = State(initialValue: original.editableText)
        _session = State(initialValue: store.quickReplySessionID)
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: original.isText ? "编辑文字" : "编辑媒体", cancelEnabled: !saving,
                              actionTitle: saving ? "保存中" : "保存",
                              actionEnabled: !saving && original.supportsTextEditing && text != original.editableText && (!original.isText || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) {
                saving = true; error = nil
                store.editQuickReplyMessage(shortcutID: shortcutID, session: session, original: original, text: text) { message in
                    saving = false
                    if let message { error = message } else { dismiss() }
                }
            }
            ScrollView {
                WeChatFormField(title: original.isText ? "内容" : "说明", prompt: original.isText ? "输入常用回复" : "添加媒体说明", text: $text, multiline: true)
                    .disabled(saving || !original.supportsTextEditing).padding(.top, 12)
                if original.supportsMediaReplacement {
                    Button {
                        replacementAccepted = false; replacingMedia = true
                    } label: {
                        HStack {
                            Text("更换照片或视频").foregroundStyle(WeUIStyle.brand)
                            Spacer()
                            WeUIAccessory()
                        }.padding(.horizontal, 16).frame(minHeight: 52).background(WeUIStyle.surface)
                    }.buttonStyle(WeUICellButtonStyle()).disabled(saving)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if original.hasTextFormatting, text != original.editableText {
                        Text("修改后的文字将以纯文本保存，原有加粗、链接等格式会移除。")
                            .foregroundStyle(WeUIStyle.secondaryText)
                    }
                    Text("修改仅影响此快捷回复，已经发送到聊天中的消息保持原样。")
                        .foregroundStyle(WeUIStyle.secondaryText)
                    if let error { Text(error).foregroundStyle(.red) }
                    if saving { ProgressView("正在提交修改…") }
                }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }.background(WeUIStyle.background).interactiveDismissDisabled(saving)
        .fullScreenCover(isPresented: $replacingMedia, onDismiss: { if replacementAccepted { dismiss() } }) {
            TelegramMediaComposer(allowsSpoilers: false, selectionLimit: 1, initialCaption: text,
                                  captionFormattingReference: original.hasTextFormatting ? original.editableText : nil, actionTitle: "替换") { outputs in
                guard let output = outputs.first, outputs.count == 1 else { return "请选择一项替换媒体" }
                return await withCheckedContinuation { continuation in
                    store.replaceQuickReplyMedia(shortcutID: shortcutID, session: session, original: original, media: output) { message in
                        if message == nil { replacementAccepted = true }
                        continuation.resume(returning: message)
                    }
                }
            }
        }
    }
}

private struct QuickReplyPremiumPrompt: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "star.circle")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(WeColors.green)
            Text("快捷回复是 Telegram Premium 功能")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(WeUIStyle.primaryText)
                .multilineTextAlignment(.center)
            NavigationLink(destination: PremiumView(store: store)) {
                Text("了解 Premium")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(WeColors.green)
                    .cornerRadius(8)
            }
            .buttonStyle(.plain)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WeUIStyle.background)
    }
}

private struct QuickReplyTextEditorSheet: View {
    let title: String
    let initialName: String
    let initialText: String
    var showsName = true
    let onSave: (String, String, @escaping (String?) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var text: String
    @State private var saving = false
    @State private var error: String?

    init(title: String, initialName: String, initialText: String, showsName: Bool = true,
         onSave: @escaping (String, String, @escaping (String?) -> Void) -> Void) {
        self.title = title
        self.initialName = initialName
        self.initialText = initialText
        self.showsName = showsName
        self.onSave = onSave
        _name = State(initialValue: initialName)
        _text = State(initialValue: initialText)
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: title, cancelEnabled: !saving, actionTitle: saving ? "保存中" : "保存",
                              actionEnabled: !saving && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                                (!showsName || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)) {
                saving = true; error = nil
                onSave(name, text) { message in
                    saving = false
                    if let message { error = message } else { dismiss() }
                }
            }
            ScrollView {
                VStack(spacing: 0) {
                    if showsName {
                        WeChatFormField(title: "名称", prompt: "例如：问候", text: $name, identifier: true)
                    }
                    WeChatFormField(title: "内容", prompt: "输入常用回复", text: $text, multiline: true)
                }
                .disabled(saving).padding(.top, 12)
                if let error { Text(error).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
                if saving { ProgressView("正在保存…").padding() }
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background).interactiveDismissDisabled(saving)
    }
}

private struct QuickReplyRenameSheet: View {
    let onSave: (String, @escaping (String?) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var saving = false
    @State private var error: String?

    init(name: String, onSave: @escaping (String, @escaping (String?) -> Void) -> Void) {
        self.onSave = onSave
        _name = State(initialValue: name)
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "重命名快捷回复", cancelEnabled: !saving, actionTitle: saving ? "保存中" : "保存",
                              actionEnabled: !saving && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                saving = true; error = nil
                onSave(name) { message in
                    saving = false
                    if let message { error = message } else { dismiss() }
                }
            }
            WeChatFormField(title: "名称", prompt: "输入快捷回复名称", text: $name, identifier: true)
                .disabled(saving).padding(.top, 12)
            if let error { Text(error).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
            if saving { ProgressView("正在保存…").padding() }
            Spacer()
        }
        .background(WeUIStyle.background).interactiveDismissDisabled(saving)
    }
}

struct ChatFoldersView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "聊天文件夹")
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatSectionHeader(title: "文件夹")
                    ForEach(store.chatFolders) { folder in
                        NavigationLink(destination: FolderEditorView(store: store, folderID: folder.id)) {
                            HStack(spacing: 12) {
                                FolderIconBadge(name: folder.iconName)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(folder.title)
                                        .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                        .lineLimit(1)
                                    Text("\(folderCount(folder)) 个聊天")
                                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                }
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 60)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 58) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    NavigationLink(destination: FolderEditorView(store: store, folderID: nil)) {
                        HStack(spacing: 12) {
                            Image(systemName: "plus")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(WeColors.green)
                                .frame(width: 30, height: 30)
                            Text("新建文件夹")
                                .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 56)
                        .background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 58) }
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    if store.chatFolders.isEmpty {
                        Text("聊天文件夹可以把会话分类，例如“未读”“工作”“家人”。")
                            .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                }
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.loadChatFolders()
            for folder in store.chatFolders { store.loadFolderChats(folder.id) }
        }
    }

    private func folderCount(_ folder: ChatFolderItem) -> Int {
        store.folderChatCounts[folder.id] ?? store.folderChats(folder.id).count
    }
}

struct CallHistoryView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "最近通话")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(store.callHistory) { message in
                        Button {
                            if let userID = store.chat(by: message.chatID)?.userID {
                                store.startCall(to: userID, video: message.call?.isVideo == true)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: message.call?.isVideo == true ? "video" : "phone")
                                    .font(.system(size: 20)).foregroundStyle(WeColors.green).frame(width: 28)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(store.title(for: message.chatID))
                                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                    Text(message.previewText.isEmpty ? "通话" : message.previewText)
                                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                }
                                Spacer(minLength: 0)
                                Text(message.date.formatted(date: .numeric, time: .shortened))
                                    .font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 14)
                            .frame(minHeight: 64).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 56) }
                        }
                        .disabled(store.chat(by: message.chatID)?.userID == nil)
                        .accessibilityHint("再次拨打")
                    }
                    if store.callHistory.isEmpty { EmptyState(text: "暂无通话记录") }
                }

            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadCallHistory() }
    }
}

private struct DetailInfoRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 20) {
            Text(title).foregroundStyle(WeUIStyle.secondaryText).frame(width: 78, alignment: .leading)
            Text(value).foregroundStyle(WeUIStyle.primaryText).lineLimit(title == "简介" || title == "签名" ? nil : 1)
                .padding(.vertical, 12)
            Spacer(minLength: 0)
        }
        .font(.system(size: WeUIStyle.cellTitleFont))
        .padding(.horizontal, WeUIStyle.cellHorizontalInset).frame(minHeight: 56)
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 110)
        }
    }
}

struct ChatDestinationView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64

    var body: some View {
        if store.isForumChat(chatID) {
            ForumChatView(store: store, chatID: chatID)
        } else {
            ChatView(store: store, chatID: chatID)
        }
    }
}

struct PageHeader: View {
    let title: String
    var backgroundColor: Color = WeColors.canvas
    var trailingSymbol: String? = nil
    var trailingLabel: String? = nil
    var trailingAction: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Text(title)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 52)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(WeUIStyle.primaryText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("返回")
                Spacer()
                if let trailingSymbol {
                    Button(action: trailingAction) {
                        Image(systemName: trailingSymbol).font(.system(size: 20)).frame(width: 44, height: 44)
                    }
                    .foregroundStyle(WeUIStyle.primaryText)
                    .accessibilityLabel(trailingLabel ?? (trailingSymbol == "plus" ? "添加" : "更多"))
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .background(backgroundColor)
        .overlay(alignment: .bottom) { Rectangle().fill(WeUIStyle.subtleFill(0.06)).frame(height: 0.5) }
        .background(InteractivePopGesture())
    }
}
