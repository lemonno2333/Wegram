import SwiftUI

/// TDLib attachmentMenuBot. “Self chat” means the bot's own conversation,
/// not Saved Messages (which is an ordinary user chat for these flags).
struct AttachmentMenuApp: Identifiable, Hashable {
    let id: Int64
    let name: String
    let supportsSelf: Bool
    let supportsUsers: Bool
    let supportsBots: Bool
    let supportsGroups: Bool
    let supportsChannels: Bool
    let requestsWriteAccess: Bool
    let isAdded: Bool
    let inAttachmentMenu: Bool
    let inSideMenu: Bool
    let needsSideDisclaimer: Bool
    /// TDLib ios_animated_icon (TGS) — the attachment-grid icon the official client plays.
    let animatedIconFileID: Int64
    /// TDLib ios_side_menu_icon (PNG) — the static side-menu icon.
    let sideMenuIconFileID: Int64

    init?(_ raw: [String: Any]) {
        id = raw.int64("bot_user_id")
        guard id > 0 else { return nil }
        name = raw.string("name").isEmpty ? "小程序" : raw.string("name")
        supportsSelf = raw.bool("supports_self_chat")
        supportsUsers = raw.bool("supports_user_chats")
        supportsBots = raw.bool("supports_bot_chats")
        supportsGroups = raw.bool("supports_group_chats")
        supportsChannels = raw.bool("supports_channel_chats")
        requestsWriteAccess = raw.bool("request_write_access")
        isAdded = raw.bool("is_added")
        inAttachmentMenu = raw.bool("show_in_attachment_menu")
        inSideMenu = raw.bool("show_in_side_menu")
        needsSideDisclaimer = raw.bool("show_disclaimer_in_side_menu")
        animatedIconFileID = raw.object("ios_animated_icon").int64("id")
        sideMenuIconFileID = raw.object("ios_side_menu_icon").int64("id")
    }

    func supports(_ chat: ChatItem, types: MiniAppChatTypes = .all) -> Bool {
        guard !chat.isSecret, chat.canSendMessages else { return false }
        if chat.isChannel { return supportsChannels && types.channels }
        if chat.isGroup { return supportsGroups && types.groups }
        if chat.userID == id { return supportsSelf && types.bots }
        if chat.isBot { return supportsBots && types.bots }
        return chat.userID != nil && supportsUsers && types.users
    }
}

struct MiniAppChatTypes {
    var users = true
    var bots = true
    var groups = true
    var channels = true
    static let all = MiniAppChatTypes()

    init() {}
    init(_ raw: [String: Any]) {
        users = raw.bool("allow_user_chats")
        bots = raw.bool("allow_bot_chats")
        groups = raw.bool("allow_group_chats")
        channels = raw.bool("allow_channel_chats")
    }
}

enum MiniAppMenuTarget {
    case installOnly
    case sideMenu
    case chat(Int64, Int32?)
    case choose(MiniAppChatTypes)
}

struct MiniAppMenuFlow: Identifiable {
    enum Phase: Equatable {
        case loading, consent, choosingChat, choosingTopic(Int64), launching, browser, failure
    }
    let id = UUID()
    /// ForumTopicView is itself a sheet, and must present its own children.
    let hostTopic: ForumTopicKey?
    var target: MiniAppMenuTarget
    var url = ""
    var app: AttachmentMenuApp?
    var phase: Phase = .loading
    var error: String?
    var browserID: UUID?
    var launchChatID: Int64?
    var launchTopicID: Int32?
    /// The composer's active reply when the bot was opened from the attachment panel;
    /// openWebApp carries it so the message the bot sends replies to the same message.
    var launchReplyToMessageID: Int64?
}

/// WeChat's Discover grouping and contact rows, not a second attachment launcher.
struct MiniAppDirectoryView: View {
    @Bindable var store: TelegramStore
    @State private var query = ""
    @State private var username = ""
    @State private var showAdd = false
    @State private var removing: AttachmentMenuApp?

    private var apps: [AttachmentMenuApp] {
        store.attachmentMenuApps.filter {
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "小程序", trailingSymbol: "plus", trailingLabel: "添加小程序") {
                username = ""
                showAdd = true
            }
            directory
        }
        .toolbar(.hidden, for: .navigationBar)
        .alert("添加小程序", isPresented: $showAdd) {
            TextField("机器人用户名，例如 @examplebot", text: $username)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("查找") { store.addMenuApp(username: username) }
        } message: {
            Text("仅能添加 Telegram 支持附件菜单或侧栏的小程序，不会自动向机器人发送消息。")
        }
        .confirmationDialog("移除小程序？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { app in
            Button("移除“\(app.name)”", role: .destructive) { store.removeMenuApp(app) }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("将从小程序列表和聊天附件中移除，不会删除聊天，也不会撤销此前授予的发消息权限。")
        }
    }

    private var directory: some View {
        ScrollView {
            VStack(spacing: 0) {
                SearchBox(text: $query, prompt: "搜索已显示的小程序")
                    .padding(12)
                if apps.isEmpty {
                    EmptyState(text: store.attachmentMenuApps.isEmpty
                        ? "暂无小程序\n轻点右上角“＋”，通过机器人用户名添加"
                        : "没有匹配的小程序")
                } else {
                    ForEach(apps) { app in
                        Button { store.openMenuApp(app) } label: {
                            HStack(spacing: 12) {
                                appIcon(app)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(app.name).font(.body).foregroundStyle(WeUIStyle.primaryText)
                                    Text(app.inSideMenu ? (app.isAdded ? "小程序" : "待确认 · 打开前需授权") : "在聊天附件中使用")
                                        .font(.caption).foregroundStyle(WeUIStyle.secondaryText)
                                }
                                Spacer(minLength: 0)
                                if store.removingMenuAppIDs.contains(app.id) { ProgressView() }
                                else { WeUIAccessory() }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .background(WeUIStyle.surface)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 72) }
                        }
                        .disabled(store.removingMenuAppIDs.contains(app.id))
                        .contextMenu {
                            Button("移除小程序", role: .destructive) { removing = app }
                        }
                    }
                }
                Text("这里显示 Telegram 返回的小程序。仅支持附件菜单的小程序需先选择聊天；长按条目可移除。")
                    .font(.footnote).foregroundStyle(WeUIStyle.tertiaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
        }
        .buttonStyle(WeUICellButtonStyle())
        .background(WeColors.canvas)
    }

    /// The bot's dedicated side-menu icon (TDLib ios_side_menu_icon PNG) when
    /// downloaded, else its avatar.
    @ViewBuilder
    private func appIcon(_ app: AttachmentMenuApp) -> some View {
        if let path = store.attachmentMenuSideIconPaths[app.id] {
            StickerMedia(path: path, thumbnailPath: nil, format: .unknown, fallback: "🤖",
                         displaySize: 44, playback: .still)
                .frame(width: 44, height: 44)
        } else {
            Avatar(name: app.name, group: false, size: 44, photoPath: store.userAvatarPaths[app.id])
        }
    }
}

/// One full-window presenter per actual host; preparation and browser share it.
/// Switching Mini App chrome never dismisses/recreates the loaded WebView.
struct MiniAppMenuPresenter: ViewModifier {
    @Bindable var store: TelegramStore
    var hostTopic: ForumTopicKey?

    func body(content: Content) -> some View {
        content.fullScreenCover(item: Binding(
            get: { store.menuAppFlow?.hostTopic == hostTopic ? store.menuAppFlow : nil },
            set: { value in
                if value == nil, store.menuAppFlow?.hostTopic == hostTopic { store.cancelMenuAppFlow() }
            }
        ), onDismiss: { store.menuAppSheetDidDismiss() }) { flow in
            MiniAppMenuSheet(store: store, flowID: flow.id)
                .onAppear { store.menuAppSheetDidAppear(flow.id) }
        }
    }
}

private struct MiniAppMenuSheet: View {
    @Bindable var store: TelegramStore
    let flowID: UUID
    @State private var acceptedTerms = false
    @State private var allowWrite = false
    @State private var query = ""

    private var flow: MiniAppMenuFlow? { store.menuAppFlow?.id == flowID ? store.menuAppFlow : nil }

    var body: some View {
        Group {
            if let flow, flow.phase == .browser, let request = store.browserRequest, request.id == flow.browserID {
                TelegramBrowserSheet(store: store, request: request)
            } else if let flow {
                VStack(spacing: 0) {
                    WeChatSheetHeader(title: title(flow), leadingTitle: "关闭")
                    ScrollView {
                        VStack(spacing: 16) {
                            if let error = flow.error {
                                Text(error).font(.callout).foregroundStyle(.red)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                            }
                            switch flow.phase {
                            case .loading, .launching:
                                ProgressView(flow.phase == .loading ? "正在获取小程序信息…" : "正在打开小程序…")
                                    .padding(.top, 44)
                            case .consent:
                                if let app = flow.app { consent(app) }
                            case .choosingChat:
                                chatPicker
                            case .choosingTopic(let chatID):
                                topicPicker(chatID)
                            case .failure:
                                Text("未能打开小程序。请关闭后重试。")
                                    .font(.callout).foregroundStyle(WeUIStyle.secondaryText).padding(24)
                            case .browser:
                                EmptyView()
                            }
                        }.padding(.vertical, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
                .background(WeColors.canvas)
            }
        }
        // Preparation has one Close action. In browser phase, only its own Close
        // action may dismiss (including the Mini App's requested confirmation).
        .task(id: query) {
            guard flow?.phase == .choosingChat else { return }
            do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
            guard !Task.isCancelled else { return }
            store.searchMenuAppChats(query, flowID: flowID)
        }
    }

    private func title(_ flow: MiniAppMenuFlow) -> String {
        switch flow.phase {
        case .choosingChat: return "选择聊天"
        case .choosingTopic: return "选择话题"
        default: return flow.app?.name ?? "小程序"
        }
    }

    private func consent(_ app: AttachmentMenuApp) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Avatar(name: app.name, group: false, size: 52, photoPath: store.userAvatarPaths[app.id])
                Text(app.name).font(.title3.weight(.semibold))
            }
            Text("这是由第三方开发者提供的小程序，并非 Telegram 或 Wegram 提供的服务。打开后，开发者将收到你的公开资料，以及 Telegram 为本次启动提供的聊天相关信息。请仅信任你了解的服务。")
                .font(.callout).foregroundStyle(WeUIStyle.secondaryText)
            if !app.isAdded {
                Text("确认后会将此小程序添加到 Telegram 指定的附件菜单或小程序列表中。")
                    .font(.callout).foregroundStyle(WeUIStyle.secondaryText)
            }
            if app.needsSideDisclaimer {
                Text("此条目由 Telegram 返回，尚需你确认使用。你可以关闭此页，或在列表长按移除。")
                    .font(.callout).foregroundStyle(WeUIStyle.secondaryText)
            }
            Link("阅读 Telegram 小程序服务条款", destination: URL(string: "https://telegram.org/tos/mini-apps")!)
                .font(.callout).tint(WeColors.green)
            Toggle("我已阅读并同意小程序服务条款", isOn: $acceptedTerms)
                .tint(WeColors.green)
            if app.requestsWriteAccess {
                Toggle("允许此机器人给我发送消息（可选）", isOn: $allowWrite)
                    .tint(WeColors.green)
            }
            Button {
                store.acceptMenuApp(flowID: flowID, allowWriteAccess: allowWrite)
            } label: {
                Text(app.isAdded ? "同意并继续" : "同意并添加")
                    .font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent).tint(WeColors.green)
            .disabled(!acceptedTerms)
        }
        .padding(20).background(WeUIStyle.surface).padding(.horizontal, 16)
    }

    private var chatPicker: some View {
        VStack(spacing: 0) {
            SearchBox(text: $query, prompt: "搜索可使用此小程序的聊天").padding(.horizontal, 12).padding(.bottom, 12)
            let chats = store.menuAppDestinationChats(query: query)
            ForEach(chats) { chat in
                Button { store.chooseMenuAppChat(chat.id, flowID: flowID) } label: {
                    WeChatContactRow(name: chat.title, group: chat.isGroup, photoPath: chat.avatarPath)
                }
            }
            if store.menuAppSearchLoading { ProgressView().padding(16) }
            if chats.isEmpty && !store.menuAppSearchLoading {
                EmptyState(text: "没有可用聊天\n仅显示此小程序支持且你可以发送消息的聊天")
            }
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (!store.allChatsLoaded || !store.archiveAllLoaded) {
                Button("加载更多聊天") { store.loadMoreChats(); store.loadMoreArchiveChats() }
                    .padding(16).foregroundStyle(WeColors.green)
            }
        }.buttonStyle(WeUICellButtonStyle())
    }

    private func topicPicker(_ chatID: Int64) -> some View {
        VStack(spacing: 0) {
            if let flow, case .choose = flow.target {
                Button("返回聊天列表") { store.returnToMenuAppChats(flowID: flowID) }
                    .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(WeColors.green)
            }
            ForEach((store.forumTopics[chatID] ?? []).filter { !$0.isClosed && !$0.isHidden }) { topic in
                Button { store.chooseMenuAppTopic(topic.id, chatID: chatID, flowID: flowID) } label: {
                    WeChatContactRow(name: topic.name, group: true)
                }
            }
            if let error = store.forumTopicsErrors[chatID] {
                Text(error).font(.callout).foregroundStyle(.red).padding(16)
            }
            if store.forumTopicsLoading.contains(chatID) { ProgressView().padding(16) }
            else if !store.forumTopicsReachedEnd.contains(chatID) {
                Button(store.forumTopicsErrors[chatID] == nil ? "加载更多话题" : "重试加载话题") {
                    store.loadMoreForumTopics(in: chatID)
                }
                .padding(16).foregroundStyle(WeColors.green)
            }
            if !store.forumTopicsLoading.contains(chatID), store.forumTopicsErrors[chatID] == nil,
               (store.forumTopics[chatID] ?? []).allSatisfy({ $0.isClosed || $0.isHidden }) {
                EmptyState(text: "暂无可用话题；已关闭或隐藏的话题不可使用小程序")
            }
        }.buttonStyle(WeUICellButtonStyle())
    }
}

/// Shared bridge wiring for the ordinary root browser and the menu's hosted browser.
struct TelegramBrowserSheet: View {
    @Bindable var store: TelegramStore
    let request: BrowserRequest

    var body: some View {
        InAppBrowserView(request: request,
            onOpenExternal: { UIApplication.shared.open($0) },
            onOpenTelegramLink: { store.handleDeepLink($0) },
            onWebAppEvent: { store.handleWebAppEvent($0, $1, requestID: request.id) },
            onRequestWriteAccess: { reply, confirm in
                store.requestWebAppWriteAccess(requestID: request.id, reply: reply, confirm: confirm)
            }, onRequestPhoneAccess: { reply, confirm in
                store.requestWebAppPhoneAccess(requestID: request.id, reply: reply, confirm: confirm)
            }, onCustomRequest: { callbackID, method, parameters, reply in
                store.sendWebAppCustomRequest(requestID: request.id, callbackID: callbackID,
                    method: method, parameters: parameters, reply: reply)
            }, onStorageRequest: { event, payload, reply, confirm in
                store.handleWebAppStorageRequest(requestID: request.id, event: event, payload: payload,
                    reply: reply, confirm: confirm)
            }, biometryIdentity: { store.webAppBiometryIdentity(requestID: request.id) },
            websiteDataStoreID: store.browserDataStoreID,
            onInvalidatePermissions: { store.cancelWebAppPermissions(requestID: request.id) })
            .id(request.id)
    }
}
