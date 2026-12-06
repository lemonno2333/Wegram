import SwiftUI

/// TDLib supplies the prompt and its associated context, including automatic archive
/// status and the group/channel whose administrator the user is contacting.
struct ChatActionBar: Hashable {
    var type = ""
    var canUnarchive = false
    var joinTitle = ""
    var joinIsChannel = false
    var joinRequestDate = 0
    var registrationMonth = 0
    var registrationYear = 0
    var phoneCountryCode = ""

    init(_ raw: [String: Any] = [:]) {
        type = raw.string("@type")
        canUnarchive = raw.bool("can_unarchive")
        joinTitle = raw.string("title")
        joinIsChannel = raw.bool("is_channel")
        joinRequestDate = raw.int("request_date")
        let account = raw.object("account_info")
        registrationMonth = account.int("registration_month")
        registrationYear = account.int("registration_year")
        phoneCountryCode = account.string("phone_number_country_code")
    }

    var canReport: Bool { ["chatActionBarReportSpam", "chatActionBarReportAddBlock"].contains(type) }
    var canAddContact: Bool { ["chatActionBarAddContact", "chatActionBarReportAddBlock"].contains(type) }
    var isKnown: Bool {
        canReport || canAddContact || ["chatActionBarInviteMembers", "chatActionBarSharePhoneNumber", "chatActionBarJoinRequest"].contains(type)
    }
}

enum ChatPromptAction { case addContact, block, sharePhone, dismiss, unarchive }

/// WeChat-style notice card: one action inline, multiple actions on a row below.
struct ChatActionBarView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var busy = false
    @State private var error: String?
    @State private var confirmation: ChatPromptAction?
    @State private var showReport = false
    @State private var showInvite = false

    @ScaledMetric private var noticeFont: CGFloat = 14
    @ScaledMetric private var detailFont: CGFloat = 12
    @ScaledMetric private var actionFont: CGFloat = 15

    private struct Action {
        let title: String
        var destructive = false
        let perform: () -> Void
    }

    private var chat: ChatItem? { store.chat(by: chatID) }
    private var bar: ChatActionBar { chat?.actionBar ?? ChatActionBar() }
    private var userID: Int64 { chat?.userID ?? 0 }

    var body: some View {
        if bar.isKnown {
            let buttons = availableActions
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 20))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, WeUIStyle.warning)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(notice).font(.system(size: noticeFont)).foregroundStyle(WeUIStyle.primaryText)
                            .accessibilityIdentifier("chat.prompt.notice")
                        if let dateText {
                            Text(dateText).font(.system(size: detailFont)).foregroundStyle(WeUIStyle.secondaryText)
                        }
                        if let user = chat?.userID, bar.canReport, store.userEmojiStatuses[user] != nil {
                            Text("Emoji 状态可由用户自行设置，不能作为身份认证。")
                                .font(.system(size: detailFont)).foregroundStyle(WeUIStyle.secondaryText)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 4) {
                        if buttons.count == 1, let action = buttons.first {
                            actionButton(action).disabled(busy)
                        }
                        if busy { ProgressView().frame(width: 44, height: 44) }
                        else {
                            Button { perform(.dismiss) } label: {
                                Image(systemName: "xmark").font(.system(size: 14, weight: .light))
                                    .foregroundStyle(WeUIStyle.tertiaryText).frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("不再显示此提示")
                            .accessibilityIdentifier("chat.prompt.dismiss")
                        }
                    }
                }
                .padding(.leading, 18).padding(.trailing, 4).padding(.vertical, 10)
                if buttons.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 20) {
                            ForEach(buttons, id: \.title) { action in actionButton(action) }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.bottom, 4)
                    .disabled(busy)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("chat.prompt.actions")
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(WeUIStyle.warning)
                        .padding(.horizontal, 18).padding(.bottom, 10)
                }
            }
            .background(WeUIStyle.chatPromptBackground, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 8)
            .buttonStyle(.plain)
            .sheet(isPresented: $showReport) { MessageReportSheet(store: store, chatID: chatID) }
            .sheet(isPresented: $showInvite) { InviteChatMemberSheet(store: store, chatID: chatID) }
            .confirmationDialog(confirmation == .sharePhone ? "共享你的手机号？" : "加入黑名单？",
                                isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
                                titleVisibility: .visible) {
                if let action = confirmation {
                    Button(action == .sharePhone ? "共享手机号" : "加入黑名单", role: action == .block ? .destructive : nil) {
                        confirmation = nil; perform(action)
                    }
                }
                Button("取消", role: .cancel) { confirmation = nil }
            } message: {
                Text(confirmation == .sharePhone ? "对方将能看到你在 Telegram 使用的手机号。" : "对方将无法向你发送消息或发起通话。")
            }
        }
    }

    private var notice: String {
        switch bar.type {
        case "chatActionBarInviteMembers": return "邀请联系人加入群聊"
        case "chatActionBarSharePhoneNumber": return "对方已是你的联系人，你可以向对方共享手机号。"
        case "chatActionBarJoinRequest": return "你已申请加入\(bar.joinIsChannel ? "频道" : "群聊")「\(bar.joinTitle)」，对方是管理员。"
        case "chatActionBarAddContact": return "对方尚未添加到你的联系人"
        default: return "此聊天来自陌生人，请留意身份和信息安全。"
        }
    }

    private var dateText: String? {
        if bar.type == "chatActionBarJoinRequest", bar.joinRequestDate > 0 {
            return "申请时间：" + Date(timeIntervalSince1970: Double(bar.joinRequestDate)).formatted(date: .abbreviated, time: .shortened)
        }
        if bar.registrationYear > 0, (1...12).contains(bar.registrationMonth) {
            let region = Locale(identifier: "zh_CN").localizedString(forRegionCode: bar.phoneCountryCode.uppercased())
            return "注册于 \(bar.registrationYear) 年 \(bar.registrationMonth) 月" + (region.map { " · 手机号地区：\($0)" } ?? "")
        }
        return nil
    }

    private var availableActions: [Action] {
        var actions: [Action] = []
        if bar.canAddContact, userID > 0, !store.isContact(userID) {
            actions.append(Action(title: "添加到联系人", perform: { perform(.addContact) }))
        }
        if bar.canReport {
            actions.append(Action(title: "举报", perform: { showReport = true }))
        }
        if bar.type == "chatActionBarReportAddBlock", userID > 0 {
            actions.append(Action(title: "加入黑名单", destructive: true, perform: { confirmation = .block }))
        }
        if bar.type == "chatActionBarSharePhoneNumber", userID > 0 {
            actions.append(Action(title: "共享手机号", perform: { confirmation = .sharePhone }))
        }
        if bar.type == "chatActionBarInviteMembers", chat?.canInviteUsers == true {
            actions.append(Action(title: "邀请成员", perform: { showInvite = true }))
        }
        if bar.canUnarchive {
            actions.append(Action(title: "移回聊天列表", perform: { perform(.unarchive) }))
        }
        return actions
    }

    private func actionButton(_ action: Action) -> some View {
        Button(action: action.perform) {
            Text(action.title).font(.system(size: actionFont))
                .foregroundStyle(action.destructive ? WeUIStyle.warning : WeUIStyle.link)
                .fixedSize(horizontal: false, vertical: true).frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("chat.prompt.action.\(action.title)")
    }

    private func perform(_ action: ChatPromptAction) {
        guard !busy else { return }
        busy = true; error = nil
        store.performChatPrompt(action, chatID: chatID) { failure in busy = false; error = failure }
    }
}

struct InviteChatMemberSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selected: Int64?
    @State private var busy = false
    @State private var error: String?
    private var contacts: [ContactItem] {
        store.contacts.filter { $0.id != store.myUserID && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
    }
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "邀请成员", cancelEnabled: !busy)
            TextField("搜索联系人", text: $query).padding(16).background(WeUIStyle.surface)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(contacts) { contact in
                        Button { selected = contact.id } label: {
                            HStack(spacing: 12) {
                                Avatar(name: contact.name, group: false, size: 40, photoPath: store.userAvatarPaths[contact.id])
                                Text(contact.name).foregroundStyle(WeUIStyle.primaryText)
                                Spacer()
                                Image(systemName: selected == contact.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected == contact.id ? WeColors.green : WeUIStyle.tertiaryText)
                            }.padding(.horizontal, 16).frame(minHeight: 64).background(WeUIStyle.surface)
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
                        }.disabled(busy).accessibilityAddTraits(selected == contact.id ? .isSelected : [])
                    }
                    if contacts.isEmpty { EmptyState(text: query.isEmpty ? "暂无可邀请的联系人" : "没有找到联系人") }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(WeUIStyle.warning).padding(16) }
            Button {
                guard let selected, !busy else { return }
                busy = true; error = nil
                store.inviteChatMember(selected, chatID: chatID) { failure in
                    busy = false
                    if let failure { error = failure }
                    else { store.showToast("已邀请成员"); dismiss() }
                }
            } label: {
                HStack { if busy { ProgressView() }; Text("邀请加入") }
                    .frame(maxWidth: .infinity, minHeight: 48)
            }.buttonStyle(.borderedProminent).tint(WeColors.green).padding(16).disabled(selected == nil || busy)
        }.background(WeUIStyle.background).buttonStyle(WeUICellButtonStyle())
            .interactiveDismissDisabled(busy).onAppear { store.loadContactsIfNeeded() }
    }
}
