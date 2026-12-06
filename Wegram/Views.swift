import SwiftUI
import AudioToolbox
import UIKit
import CoreImage

enum WeColors {
    static let green = WeUIStyle.brand
    static let tabSelected = Color(red: 0, green: 199 / 255, blue: 119 / 255)
    static let canvas = WeUIStyle.background
    static let bar = WeUIStyle.tabBackground
    // Chat bubbles: the light greens/whites of WeChat, the weui dark bubble palette
    // (DARK_BRAND_BG_100 / DARK_BG_5) in dark mode.
    static let outgoing = Color(uiColor: WeUIStyle.bubbleOutgoing)
    static let incomingBubble = Color(uiColor: WeUIStyle.bubbleIncoming)
    /// Text on chat bubbles: black on the light bubbles, white on the dark ones.
    static let bubbleText = WeUIStyle.dynamic(light: .black, dark: .white)
    static let secondary = WeUIStyle.tertiaryText
}

/// Official artwork from the supplied WeChat APK; use at the reviewed WeChat UI entry points.
struct WeChatSymbol: View {
    let name: String
    let size: CGFloat
    var weight: Font.Weight = .regular

    private var asset: String? {
        switch name {
        case "plus.circle": "WeChatComposerMore"
        case "photo.on.rectangle": "WeChatPictureOutline"
        case "camera": "WeChatCameraOutline"
        case "video": "WeChatVideoOutline"
        case "mappin.and.ellipse": "WeChatLocationOutline"
        case "cube.box": "WeChatFavoritesOutline"
        case "folder": "WeChatFolderOutline"
        case "bubble.left.and.bubble.right": "WeChatGroupOutline"
        case "person.badge.plus": "WeChatAddFriendsOutline"
        case "home.menu.chats.fill": "WeChatMenuChatsFilled"
        case "home.menu.add-friends.fill": "WeChatMenuAddFriendsFilled"
        case "person.2": "WeChatGroupFilled"
        case "magnifyingglass": "WeChatSearchOutline"
        case "app.dashed": "WeChatMiniProgramOutline"
        case "qrcode": "WeChatQRCodeOutline"
        case "delete.left": "WeChatEmojiDelete"
        case "clock": "WeChatClockOutline"
        case "star": "WeChatStarOutline"
        case "chevron.left": "WeChatBackOutline"
        case "xmark": "WeChatCloseOutline"
        case "ellipsis": "WeChatMoreOutline"
        default: nil
        }
    }

    var body: some View {
        if let asset {
            Image(asset).resizable().scaledToFit().frame(width: size, height: size)
        } else {
            Image(systemName: name).font(.system(size: size, weight: weight))
        }
    }
}

struct RootView: View {
    @Bindable var store: TelegramStore
    @AppStorage("wegram-has-entered-authentication") private var hasEnteredAuthentication = false
    @State private var showWelcome = false
    @State private var authenticationIntent: AuthenticationIntent = .login

    private var presentsWelcome: Bool {
        guard !store.hasAuthorizedSession, !hasEnteredAuthentication || showWelcome else { return false }
        switch store.stage {
        case .loading, .credentials, .phone: return true
        default: return false
        }
    }

    var body: some View {
        Group {
            if presentsWelcome {
                AuthenticationWelcomeView { intent in
                    authenticationIntent = intent
                    hasEnteredAuthentication = true
                    showWelcome = false
                }
            } else if store.showsMainView && (store.stage != .loading || store.hasAuthorizedSession) {
                MainView(store: store)
            } else {
                LoginView(store: store, intent: authenticationIntent) {
                    showWelcome = true
                }
            }
        }
        .onChange(of: store.stage) { _, stage in
            if stage == .ready {
                hasEnteredAuthentication = true
                showWelcome = false
                authenticationIntent = .login
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = store.toastMessage {
                Text(toast)
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 40)
                    .padding(.bottom, 96)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.toastMessage)
        .sheet(item: $store.termsUpdate) { prompt in
            TermsOfServiceSheet(title: "服务条款更新",
                                text: prompt.text,
                                minUserAge: prompt.minUserAge,
                                acceptTitle: "接受") {
                store.acceptTermsUpdate()
            }
            .interactiveDismissDisabled()
        }
        .sheet(item: $store.proxyLinkDraft) { draft in
            ProxyEditorSheet(store: store, initial: draft)
        }
        .sheet(item: Binding(
            get: { store.termsUpdate == nil && store.proxyLinkDraft == nil ? store.unconfirmedSession : nil },
            set: { store.unconfirmedSession = $0 }
        )) { session in
            UnconfirmedSessionSheet(store: store, session: session).id(session.id)
        }
        #if DEBUG
        .fullScreenCover(isPresented: Binding(
            get: { PreviewData.previewPage != nil },
            set: { if !$0 { PreviewData.previewPage = nil } }
        )) {
            NavigationStack {
                if ["chatprompt", "archivedchatprompt", "addcontactprompt", "reportprompt", "sharephone", "joincontext"].contains(PreviewData.previewPage ?? "") {
                    ChatView(store: store, chatID: PreviewData.privateChat)
                } else if PreviewData.previewPage == "invitemember" {
                    InviteChatMemberSheet(store: store, chatID: PreviewData.groupChat)
                } else if PreviewData.previewPage == "chatreport" {
                    MessageReportSheet(store: store, chatID: PreviewData.privateChat)
                } else if PreviewData.previewPage == "adminlog" {
                    AdminEventLogView(store: store, chatID: PreviewData.groupChat)
                } else if PreviewData.previewPage == "adminfilters" {
                    AdminLogFilterSheet(store: store, chatID: PreviewData.groupChat, initial: AdminLogFilter()) { _ in }
                        .onAppear { store.loadChatAdministrators(in: PreviewData.groupChat) }
                } else if PreviewData.previewPage == "adminevent", let event = PreviewData.adminLogPreviewEvents().compactMap(AdminLogEvent.init).first(where: { event in
                    let args = ProcessInfo.processInfo.arguments
                    guard let index = args.firstIndex(of: "-WegramPreviewAdminEvent"), args.indices.contains(index + 1) else { return event.id == 900 }
                    return event.id == Int64(args[index + 1])
                }) {
                    AdminEventDetailView(store: store, chatID: PreviewData.groupChat, event: event)
                } else if PreviewData.previewPage?.hasPrefix("closefriends") == true {
                    CloseFriendsSheet(store: store)
                } else if PreviewData.previewPage == "storyprivacy" {
                    StoryAudienceSheet(store: store, initial: StoryPrivacy(.contacts, userIDs: [PreviewData.bob]))
                } else if ["storyedit", "storyprivacyerror"].contains(PreviewData.previewPage ?? "") {
                    StoryAudienceSheet(store: store, initial: StoryPrivacy(.contacts, userIDs: [PreviewData.bob]),
                                       storyID: StoryFullID(posterChatID: PreviewData.me, storyID: 5))
                } else if PreviewData.previewPage == "mediaeditor", let photo = PreviewData.storyPhotoURL, let video = Bundle.main.url(forResource: "story-video", withExtension: "mp4") {
                    TelegramMediaComposer(initial: [.init(url: photo, isVideo: false), .init(url: video, isVideo: true)], onSend: { _ in "合成预览：保留编辑以便检查" })
                } else if PreviewData.previewPage == "mediapicker" {
                    TelegramMediaComposer(onSend: { _ in "合成预览：保留编辑以便检查" })
                } else if ["storyvideo", "storyvideoerror", "storyvideolong"].contains(PreviewData.previewPage ?? "") {
                    StoryComposerSheet(store: store, initialVideoURL: Bundle.main.url(forResource: PreviewData.previewPage == "storyvideolong" ? "story-long-preview" : "story-video", withExtension: "mp4"))
                } else if ["storycompose", "storyposterror"].contains(PreviewData.previewPage ?? "") {
                    StoryComposerSheet(store: store, initialPhotoURL: PreviewData.storyPhotoURL)
                } else if ["storyview", "storyreadonly", "storydelete", "storydeleteerror", "storyprotectedphoto", "storyprotectedvideo", "storyprotectedcapture"].contains(PreviewData.previewPage ?? "") {
                    StoryViewer(store: store, posters: store.storyPosters,
                                startChatID: PreviewData.previewPage == "storyreadonly" ? PreviewData.bob : PreviewData.me)
                } else if PreviewData.previewPage == "storyfailed" {
                    StoryFailedUploadsView(store: store)
                } else if PreviewData.previewPage == "storyrecovered", let item = store.failedStoryDrafts.first {
                    TelegramMediaComposer(storyStore: store, recoveredStory: item)
                } else if PreviewData.previewPage?.hasPrefix("storylibrary") == true {
                    StoryLibraryView(store: store, chatID: PreviewData.previewPage == "storylibrarycontact" ? PreviewData.bob : PreviewData.me)
                } else if PreviewData.previewPage?.hasPrefix("story") == true, PreviewData.previewPage != "storystats" {
                    StoryInteractionsView(store: store, storyID: StoryFullID(posterChatID: PreviewData.me, storyID: 5))
                } else if PreviewData.previewPage == "downloads" {
                    DownloadManagerView(store: store)
                } else if PreviewData.previewPage == "storage" {
                    StorageSettingsView(store: store)
                } else if PreviewData.previewPage == "storagechats" {
                    StorageChatListView(store: store)
                        .task { store.loadStorageStatistics() }
                } else if PreviewData.previewPage == "storagechatdetail" {
                    StorageChatDetailsView(store: store, chatID: PreviewData.groupChat)
                        .task { store.loadStorageStatistics() }
                } else if PreviewData.previewPage == "proxies" {
                    ProxySettingsView(store: store)
                } else if PreviewData.previewPage == "proxyeditor" {
                    ProxyEditorSheet(store: store, initial: ProxyDraft())
                } else if PreviewData.previewPage == "devices" {
                    ActiveSessionsView(store: store)
                } else if PreviewData.previewPage == "translation" {
                    MessageTranslationSheet(store: store, message: MessageItem(
                        id: 1024, chatID: PreviewData.privateChat, senderID: PreviewData.alice,
                        text: "Hello, see you tomorrow.", date: Date(), outgoing: false))
                } else if PreviewData.previewPage == "report", let message = store.messages[PreviewData.privateChat]?.first {
                    MessageReportSheet(store: store, message: message)
                } else if PreviewData.previewPage == "general" {
                    GeneralSettingsView(store: store)
                } else if PreviewData.previewPage == "premium" {
                    PremiumView(store: store)
                } else if PreviewData.previewPage == "emojistatus" {
                    EmojiStatusPickerSheet(store: store)
                } else if PreviewData.previewPage == "me" {
                    MeView(store: store)
                } else if PreviewData.previewPage == "settings" {
                    SettingsView(store: store)
                } else if PreviewData.previewPage == "services" {
                    ServicesView(store: store)
                } else if PreviewData.previewPage == "wallet" {
                    GramWalletView(store: store)
                } else if PreviewData.previewPage == "grambalance" {
                    WalletBalanceView(store: store, isStars: false)
                } else if PreviewData.previewPage == "starbalance" {
                    WalletBalanceView(store: store, isStars: true)
                } else if PreviewData.previewPage == "gramreceive" {
                    GramReceiveView(store: store)
                } else if PreviewData.previewPage == "accountsecurity" {
                    AccountSecurityView(store: store)
                } else if PreviewData.previewPage == "chatsettings" {
                    ChatSettingsView(store: store)
                } else if PreviewData.previewPage == "privacy" {
                    PrivacySecurityView(store: store)
                } else if PreviewData.previewPage == "about" {
                    AboutWegramView(store: store)
                } else if PreviewData.previewPage == "stars" {
                    StarsView(store: store)
                } else if PreviewData.previewPage == "location" {
                    LocationMapView(location: LocationItem(latitude: 31.2304, longitude: 121.4737,
                                                            title: "上海",
                                                            address: "上海市黄浦区人民大道 200 号"))
                } else if PreviewData.previewPage == "locationpicker" {
                    LocationPickerView(store: store, chatID: 0)
                } else if PreviewData.previewPage == "poll" {
                    PollComposerSheet(store: store, chatID: PreviewData.channelChat)
                } else if PreviewData.previewPage == "shareusers" {
                    ShareUsersSheet(store: store, request: ShareUsersRequest(
                        chatID: PreviewData.privateChat, messageID: 0, buttonID: 0,
                        maxQuantity: 3, restrictIsBot: false, isBot: false,
                        restrictIsPremium: false, isPremium: false))
                } else if PreviewData.previewPage == "autodelete" {
                    AutoDeleteTimerSheet(store: store, chatID: PreviewData.privateChat, isSecret: false)
                } else if PreviewData.previewPage == "autodeletesecret" {
                    AutoDeleteTimerSheet(store: store, chatID: PreviewData.privateChat, isSecret: true)
                } else if PreviewData.previewPage == "sharechat" {
                    ShareChatSheet(store: store, request: ShareChatRequest(
                        chatID: PreviewData.privateChat, messageID: 0, buttonID: 0, isChannel: false))
                } else if PreviewData.previewPage == "pinned" {
                    PinnedMessagesSheet(store: store, chatID: PreviewData.groupChat) { _ in }
                } else if PreviewData.previewPage == "chatdetails" {
                    ChatDetailsView(store: store, chatID: PreviewData.groupChat,
                                    chat: store.chats.first { $0.id == PreviewData.groupChat },
                                    title: "Wegram 测试群") { _ in }
                } else if PreviewData.previewPage == "profile" {
                    ContactProfileView(store: store, contact: ContactItem(id: PreviewData.alice, name: "Alice"))
                } else if PreviewData.previewPage == "commongroups" {
                    CommonGroupsSheet(store: store, userID: PreviewData.alice, userName: "Alice")
                } else if ["profilephotos", "photoempty", "photoerror", "photopageerror"].contains(PreviewData.previewPage ?? "") {
                    ProfilePhotosView(store: store, userID: PreviewData.alice,
                                      name: store.userNames[PreviewData.alice] ?? "Alice")
                } else if PreviewData.previewPage == "ownphotos" {
                    ProfilePhotosView(store: store, userID: PreviewData.me,
                                      name: store.userNames[PreviewData.me] ?? "我", isOwnProfile: true)
                } else if ["photoviewer", "ownphotoviewer", "owncurrentphoto", "photoactionerror"].contains(PreviewData.previewPage ?? "") {
                    ProfilePhotoViewer(store: store, userID: PreviewData.previewPage == "photoviewer" ? PreviewData.alice : PreviewData.me,
                                       name: PreviewData.previewPage == "photoviewer" ? "Alice" : "Wegram",
                                       initialPhotoID: PreviewData.previewPage == "owncurrentphoto" ? 9_001 : 9_002,
                                       canManage: PreviewData.previewPage != "photoviewer")
                        .task { store.loadUserProfilePhotos(PreviewData.previewPage == "photoviewer" ? PreviewData.alice : PreviewData.me) }
                } else if PreviewData.previewPage == "accountprofile" {
                    AccountProfileView(store: store)
                } else if PreviewData.previewPage == "myqr" {
                    MyQRCodeSheet(store: store, link: "https://t.me/wegram")
                } else if PreviewData.previewPage == "savedpicker" {
                    SavedMessagesPickerSheet(store: store, chatID: PreviewData.privateChat) { _, _ in }
                } else if PreviewData.previewPage == "tag" {
                    MemberTagSheet(store: store, chatID: PreviewData.groupChat, userID: PreviewData.me,
                                   initialTag: "群主")
                } else if PreviewData.previewPage == "members" {
                    MemberListView(store: store, chatID: PreviewData.groupChat)
                } else if PreviewData.previewPage == "groupmanage" {
                    GroupManagementView(store: store, chatID: PreviewData.groupChat,
                                        chat: store.chats.first { $0.id == PreviewData.groupChat })
                } else if ["discussion", "discussionlinked", "discussionempty", "discussionerror"].contains(PreviewData.previewPage) {
                    DiscussionGroupView(store: store, chatID: PreviewData.channelChat)
                } else if PreviewData.previewPage == "discussiongroup" {
                    DiscussionGroupView(store: store, chatID: PreviewData.groupChat)
                } else if PreviewData.previewPage == "newdiscussion" {
                    NewDiscussionGroupSheet(store: store, channelID: PreviewData.channelChat)
                } else if PreviewData.previewPage == "directsettings" {
                    ChannelDirectSettingsView(store: store, chatID: PreviewData.channelChat)
                } else if ["directinbox", "directempty", "directerror"].contains(PreviewData.previewPage) {
                    ChatView(store: store, chatID: PreviewData.directChat)
                } else if PreviewData.previewPage == "directconversation" {
                    DirectConversationView(store: store, key: DirectMessageKey(chatID: PreviewData.directChat, topicID: PreviewData.directTopicID))
                } else if ["directsubscriber", "directfree"].contains(PreviewData.previewPage) {
                    ChatView(store: store, chatID: PreviewData.directChat)
                } else if PreviewData.previewPage == "directdetails" {
                    ChatDetailsView(store: store, chatID: PreviewData.channelChat, chat: store.chat(by: PreviewData.channelChat), title: "Wegram 频道") { _ in }
                } else if ["channelmanage", "directmanage"].contains(PreviewData.previewPage) {
                    GroupManagementView(store: store, chatID: PreviewData.channelChat,
                                        chat: store.chat(by: PreviewData.channelChat))
                } else if PreviewData.previewPage == "newchannel" {
                    NewChannelSheet(store: store)
                } else if PreviewData.previewPage == "channelaccess" {
                    ChannelAccessSheet(store: store, chatID: PreviewData.channelChat)
                } else if PreviewData.previewPage == "grouppermissions" {
                    GroupPermissionsSheet(store: store, chatID: PreviewData.groupChat)
                } else if PreviewData.previewPage == "bannedmembers" {
                    BannedMembersView(store: store, chatID: PreviewData.groupChat)
                } else if PreviewData.previewPage == "addcontact" {
                    AddContactSheet(store: store)
                } else if PreviewData.previewPage == "contactimport" {
                    ContactImportReview(store: store, contacts: [
                        ContactImportDraft(firstName: "Alice", phoneNumber: "+886912345678"),
                        ContactImportDraft(firstName: "张三", phoneNumber: "13800138000")])
                } else if PreviewData.previewPage == "joinrequests" {
                    JoinRequestsView(store: store, chatID: PreviewData.groupChat)
                } else if PreviewData.previewPage == "stats" {
                    ChatStatisticsView(store: store, chatID: PreviewData.groupChat,
                                       chat: store.chats.first { $0.id == PreviewData.groupChat })
                } else if PreviewData.previewPage == "statschannel" {
                    ChatStatisticsView(store: store, chatID: PreviewData.channelChat,
                                       chat: store.chats.first { $0.id == PreviewData.channelChat })
                } else if PreviewData.previewPage == "messagestats" {
                    MessageStatisticsView(store: store, chatID: PreviewData.channelChat,
                                          messageID: PreviewData.channelPostID,
                                          message: store.message(PreviewData.channelPostID, in: PreviewData.channelChat))
                } else if PreviewData.previewPage == "storystats" {
                    StoryStatisticsView(store: store, chatID: PreviewData.privateChat, storyID: 1,
                                        date: Date(timeIntervalSinceNow: -1_800))
                } else if PreviewData.previewPage == "pollstats" {
                    PollVoteStatisticsView(store: store, chatID: PreviewData.groupChat, messageID: 1_048_700,
                                           question: "下次聚会去哪里？")
                } else if PreviewData.previewPage == "adminrights" {
                    AdminRightsSheet(store: store, chatID: PreviewData.groupChat, userID: PreviewData.alice,
                                     isChannel: false, rights: .constant(.promotedDefault), customTitle: .constant(""))
                } else if PreviewData.previewPage?.hasPrefix("memberaction") == true {
                    let uid: Int64 = PreviewData.previewPage?.hasSuffix(":bob") == true ? PreviewData.bob : PreviewData.alice
                    MemberActionSheet(store: store, chatID: PreviewData.groupChat, userID: uid,
                                      chat: store.chats.first { $0.id == PreviewData.groupChat })
                } else if PreviewData.previewPage?.hasPrefix("sharedmedia") == true {
                    let tab = (PreviewData.previewPage ?? "").split(separator: ":").dropFirst().first
                        .flatMap { SharedMediaFilter(rawValue: String($0)) } ?? .media
                    SharedMediaView(store: store, chatID: PreviewData.groupChat, initialFilter: tab) { _, _ in }
                }
            }
        }
        #endif
        .alert(store.paidMessageConfirmation != nil ? "确认发送付费消息"
            : (store.paidMediaConfirmation != nil ? "确认解锁付费媒体" : "提示"), isPresented: Binding(
            get: { store.paidMessageConfirmation != nil || store.paidMediaConfirmation != nil || !store.errorMessage.isEmpty },
            set: { isPresented in
                guard !isPresented else { return }
                if store.paidMessageConfirmation != nil { store.cancelPaidMessage() }
                else if store.paidMediaConfirmation != nil { store.cancelPaidMediaUnlock() }
                else { store.errorMessage = "" }
            }
        )) {
            if let confirmation = store.paidMessageConfirmation {
                Button("取消", role: .cancel) { store.cancelPaidMessage() }
                Button("发送并支付 \(confirmation.totalStarCount) Stars") { store.confirmPaidMessage() }
            } else if let confirmation = store.paidMediaConfirmation {
                Button("取消", role: .cancel) { store.cancelPaidMediaUnlock() }
                Button("购买并解锁 \(confirmation.starCount) Stars") { store.confirmPaidMediaUnlock() }
            } else {
                Button("知道了") { store.errorMessage = "" }
            }
        } message: {
            if let confirmation = store.paidMessageConfirmation {
                Text("发送这 \(confirmation.messageCount) 条消息共需支付 \(confirmation.totalStarCount) Telegram Stars。确认后会重新核对费用。")
            } else if let confirmation = store.paidMediaConfirmation {
                Text("解锁这条付费媒体将支付 \(confirmation.starCount) Telegram Stars。确认后会重新核对资格和金额。")
            } else {
                Text(store.errorMessage)
            }
        }
    }
}

private enum AuthenticationIntent {
    case login, registration
}

/// Unlike the system LaunchScreen, this welcome page stays until the user chooses an action.
private struct AuthenticationWelcomeView: View {
    let onSelect: (AuthenticationIntent) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        WegramContentRegion {
            GeometryReader { geometry in
                ScrollView(showsIndicators: false) {
                    VStack {
                        Spacer(minLength: 32)
                        VStack(spacing: 20) {
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(spacing: 16) {
                                    loginButton
                                    registrationButton
                                }
                            } else {
                                HStack(spacing: 20) {
                                    loginButton
                                    registrationButton
                                }
                            }
                        }
                        .frame(maxWidth: 480)
                        .padding(.horizontal, 32)
                        .padding(.bottom, 24)
                    }
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .background {
            GeometryReader { geometry in
                Image("WeChatLaunchEarth")
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .accessibilityHidden(true)
            }
            .ignoresSafeArea()
        }
        .background(Color(red: 0, green: 10 / 255, blue: 24 / 255).ignoresSafeArea())
        .statusBarHidden(true)
    }

    private var loginButton: some View {
        Button {
            onSelect(.login)
        } label: {
            Text("登录")
                .foregroundStyle(.white)
        }
        .buttonStyle(WeUIPrimaryButtonStyle())
    }

    private var registrationButton: some View {
        Button {
            onSelect(.registration)
        } label: {
            Text("注册")
                .font(.body.weight(.medium))
                .foregroundStyle(WeUIStyle.brand)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(WeUICellButtonStyle())
    }
}

private struct LoginView: View {
    @Bindable var store: TelegramStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let intent: AuthenticationIntent
    let onBackToWelcome: () -> Void
    @State private var apiID = ""
    @State private var apiHash = ""
    @State private var countryCode = "+86"
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""
    @State private var email = ""
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var newPassword = ""
    @State private var newHint = ""
    @State private var recoveryCode = ""
    @State private var showTerms = false
    @State private var showProxySettings = false
    @State private var showLoginMethods = false
    @State private var showChangePhoneConfirmation = false
    @State private var botToken = ""

    var body: some View {
        WegramContentRegion {
            GeometryReader { window in
                let expanded = window.size.width >= 600
                let footerPadding: CGFloat = window.size.height < 400 ? 12 : 24
                VStack(spacing: 0) {
                    navigationBar(expanded: expanded)
                    GeometryReader { geometry in
                        ScrollView {
                            VStack(spacing: 0) {
                                loginHeader(expanded: expanded)
                                authenticationFields(expanded: expanded)
                                    .padding(.top, expanded ? 48 : 36)
                            }
                            .frame(maxWidth: 480, alignment: .center)
                            .padding(.horizontal, 32)
                            .padding(.vertical, 24)
                            // GeometryReader already excludes system safe areas and the fixed bars.
                            // Center when the form fits; otherwise let it grow and scroll above the keyboard.
                            .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                        }
                        .accessibilityIdentifier("login.viewport")
                        .scrollDismissesKeyboard(.interactively)
                    }
                    loginFooter
                        .padding(.horizontal, 32)
                        .padding(.vertical, footerPadding)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(WeUIStyle.primaryText)
        .multilineTextAlignment(.center)
        .background(WeUIStyle.surface.ignoresSafeArea())
        .tint(WeUIStyle.link)
        .buttonStyle(.plain)
        .sheet(isPresented: $showProxySettings) {
            NavigationStack { ProxySettingsView(store: store) }
        }
        .sheet(isPresented: $showTerms) {
            TermsOfServiceSheet(title: "Telegram 服务条款",
                                text: store.registrationTermsText,
                                minUserAge: store.registrationMinUserAge)
        }
        .confirmationDialog("其他登录方式", isPresented: $showLoginMethods, titleVisibility: .visible) {
            Button("扫码登录") { store.requestQrCodeLogin() }
            Button("Bot Token 登录") { store.beginBotTokenLogin() }
            Button("API 凭据设置") { store.editCredentials() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请选择登录方式")
        }
        .alert("修改手机号？", isPresented: $showChangePhoneConfirmation) {
            Button("继续验证", role: .cancel) {}
            Button("修改手机号") { store.useAnotherPhoneNumber() }
        } message: {
            Text("返回后可重新输入手机号，获取新号码的验证码。")
        }
        .onChange(of: store.stage) { _, stage in
            if stage != .code {
                code = ""
                showChangePhoneConfirmation = false
            }
            if stage != .botToken { botToken = "" }
        }
    }

    // Keep one form tree so resizing does not replace inputs or reset authentication state.
    private func loginHeader(expanded: Bool) -> some View {
        VStack(spacing: 14) {
            Text(pageTitle)
                .font(expanded ? .title2.weight(.medium) : .title.weight(.medium))
                .accessibilityAddTraits(.isHeader)
            if store.stage == .phone && !expanded {
                Text(phoneDescription)
                    .font(.subheadline)
                    .foregroundStyle(WeUIStyle.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var phoneDescription: String {
        intent == .registration
            ? "验证手机号后创建 Telegram 账号；已有账号会直接登录。"
            : "使用 Telegram 账号登录 Wegram"
    }

    private var pageTitle: String {
        switch store.stage {
        case .credentials: return "配置 Telegram API"
        case .phone: return intent == .registration ? "手机号注册" : "手机号登录"
        case .qrCode: return "扫码登录"
        case .botToken: return "机器人登录"
        case .code: return "填写验证码"
        case .password: return "输入登录密码"
        case .passwordRecoveryCode: return "找回登录密码"
        case .passwordRecoveryNewPassword: return "设置新密码"
        case .email: return "设置登录邮箱"
        case .emailCode: return "填写邮箱验证码"
        case .registration: return "设置个人资料"
        case .premiumRequired: return "登录需要 Premium"
        case .loading, .ready: return "正在连接 Telegram"
        }
    }

    private func navigationBar(expanded: Bool) -> some View {
        HStack {
            switch store.stage {
            case .credentials, .phone:
                backButton("返回欢迎页", symbol: expanded ? "xmark" : "chevron.left", perform: onBackToWelcome)
                    .disabled(store.phoneRequestPending || store.qrCodePending)
            case .code:
                backButton("返回修改手机号") { showChangePhoneConfirmation = true }
            case .qrCode:
                backButton("返回手机号登录") { store.cancelQrCodeLogin() }
            case .botToken:
                backButton("返回手机号登录") { store.cancelBotTokenLogin() }
                    .disabled(store.botTokenRequestPending)
            case .passwordRecoveryCode, .passwordRecoveryNewPassword:
                backButton("返回登录密码") { store.cancelPasswordRecovery() }
            default:
                Color.clear.frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
        .padding(.horizontal, expanded ? 20 : 12)
        .padding(.top, expanded ? 8 : 0)
    }

    private func backButton(_ title: String, symbol: String = "chevron.left",
                            perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .frame(width: 44, height: 44)
        }
        .foregroundStyle(WeUIStyle.primaryText)
        .accessibilityLabel(title)
    }

    private var loginFooter: some View {
        VStack(spacing: 8) {
            HStack(spacing: 20) {
                if store.stage == .phone {
                    Button("其他登录方式") { showLoginMethods = true }
                        .disabled(store.phoneRequestPending || store.qrCodePending)
                        .frame(minHeight: 44)
                    Rectangle()
                        .fill(WeUIStyle.separator)
                        .frame(width: 0.5, height: 14)
                        .accessibilityHidden(true)
                }
                Button("代理设置") { showProxySettings = true }
                    .frame(minHeight: 44)
            }
            .font(.footnote)
            .foregroundStyle(WeUIStyle.link)
        }
        .frame(maxWidth: .infinity)
    }

    private func authenticationFields(expanded: Bool) -> some View {
        VStack(spacing: 16) {
            switch store.stage {
            case .credentials:
                field("API ID", prompt: "Telegram API ID", text: $apiID, keyboard: .numberPad)
                secureField("API Hash", prompt: "Telegram API Hash", text: $apiHash, contentType: nil)
                action("继续", expanded: expanded) { store.saveCredentials(id: apiID, hash: apiHash) }
                Text("在 my.telegram.org 创建应用并获取 API 凭据")
                    .font(.caption).foregroundStyle(WeUIStyle.secondaryText)
            case .phone:
                VStack(spacing: 0) {
                    field("国家/地区", prompt: "区号，如 +86", text: $countryCode, keyboard: .phonePad)
                    field("手机号", prompt: "请输入手机号", text: $phone,
                          keyboard: .phonePad, contentType: .telephoneNumber)
                }
                .disabled(store.phoneRequestPending)
                .overlay(alignment: .top) {
                    if expanded {
                        Rectangle()
                            .fill(WeUIStyle.separator)
                            .frame(height: 0.5)
                            .accessibilityHidden(true)
                    }
                }
                if expanded {
                    Text(phoneDescription)
                        .font(.footnote)
                        .foregroundStyle(WeUIStyle.secondaryText)
                }
                action(store.verifyingApplication ? "正在安全验证…" : (store.phoneRequestPending ? "正在获取…" : "获取验证码"), expanded: expanded, disabled: store.phoneRequestPending, loading: store.phoneRequestPending) {
                    store.submitPhone(countryCode: countryCode, phone: phone)
                }
            case .qrCode:
                Text("用手机 Telegram 扫描二维码登录")
                    .font(.footnote)
                    .foregroundStyle(WeUIStyle.secondaryText)
                if store.qrCodeLink.isEmpty {
                    ProgressView().padding(.vertical, 40)
                } else {
                    QRCodeView(text: store.qrCodeLink)
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: 220)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                }
                Text("设置 → 设备 → 扫描二维码")
                    .font(.caption).foregroundStyle(WeUIStyle.secondaryText)
            case .botToken:
                secureField("Token", prompt: "请输入 Bot Token", text: $botToken, contentType: nil)
                Text("此方式登录机器人账号。Bot Token 可控制对应机器人，请勿输入他人提供的 token。")
                    .font(.caption)
                    .foregroundStyle(WeUIStyle.secondaryText)
                action(store.botTokenRequestPending ? "正在登录…" : "登录机器人账号", expanded: expanded,
                       disabled: store.botTokenRequestPending, loading: store.botTokenRequestPending) {
                    store.submitBotToken(botToken)
                }
            case .code:
                if !store.loginPhoneNumber.isEmpty {
                    Text(store.loginPhoneNumber)
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .textSelection(.enabled)
                        .accessibilityLabel("接收验证码的手机号：\(store.loginPhoneNumber)")
                }
                Text(store.codeDeliveryMessage)
                    .font(.footnote)
                    .foregroundStyle(WeUIStyle.secondaryText)
                field("验证码", prompt: "请输入验证码", text: $code, keyboard: .numberPad, contentType: .oneTimeCode)
                action("验证", expanded: expanded) { store.submitCode(code) }
            case .password:
                if !store.passwordHint.isEmpty {
                    Text("密码提示：\(store.passwordHint)")
                        .font(.footnote)
                        .foregroundStyle(WeUIStyle.secondaryText)
                }
                secureField("登录密码", prompt: "Telegram 两步验证密码", text: $password)
                action("登录", expanded: expanded) { store.submitPassword(password) }
                if store.hasPasswordRecoveryEmail {
                    Button("忘记密码？通过恢复邮箱找回") { store.requestPasswordRecovery() }
                        .font(.footnote)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
                        .padding(.top, 4)
                    if !store.passwordRecoveryPattern.isEmpty {
                        Text("恢复邮箱：\(store.passwordRecoveryPattern)")
                            .font(.caption)
                            .foregroundStyle(WeUIStyle.secondaryText)
                    }
                } else {
                    Text("该账号未设置恢复邮箱，无法通过邮箱找回密码")
                        .font(.caption)
                        .foregroundStyle(WeUIStyle.secondaryText)
                }
            case .passwordRecoveryCode:
                Text("恢复代码已发送到 \(store.passwordRecoveryPattern.isEmpty ? "你的恢复邮箱" : store.passwordRecoveryPattern)")
                    .font(.footnote)
                    .foregroundStyle(WeUIStyle.secondaryText)
                field("恢复代码", prompt: "请输入邮箱恢复代码", text: $recoveryCode, keyboard: .numberPad, contentType: .oneTimeCode)
                action("下一步", expanded: expanded) { store.checkPasswordRecoveryCode(recoveryCode) }
            case .passwordRecoveryNewPassword:
                if store.hasPassportData {
                    Text("重设密码会删除该账号的 Telegram Passport 数据")
                        .font(.caption)
                        .foregroundStyle(WeUIStyle.secondaryText)
                }
                secureField("新密码", prompt: "至少 8 个字符", text: $newPassword, contentType: .newPassword)
                field("密码提示", prompt: "选填", text: $newHint)
                action("重设密码并登录", expanded: expanded) { store.recoverPassword(newPassword: newPassword, hint: newHint) }
            case .email:
                field("邮箱", prompt: "请输入电子邮件地址", text: $email, keyboard: .emailAddress, contentType: .emailAddress)
                action("继续", expanded: expanded) { store.submitEmail(email) }
            case .emailCode:
                field("验证码", prompt: "请输入邮箱验证码", text: $code, keyboard: .numberPad, contentType: .oneTimeCode)
                action("验证", expanded: expanded) { store.submitEmailCode(code) }
            case .registration:
                field("名字", prompt: "请输入名字", text: $firstName, contentType: .givenName)
                field("姓氏", prompt: "选填", text: $lastName, contentType: .familyName)
                if store.registrationMinUserAge > 0 {
                    Text("注册 Telegram 需年满 \(store.registrationMinUserAge) 岁")
                        .font(.caption)
                        .foregroundStyle(WeUIStyle.secondaryText)
                }
                action("完成注册", expanded: expanded) { store.register(firstName: firstName, lastName: lastName) }
                if !store.registrationTermsText.isEmpty {
                    Button("查看服务条款") { showTerms = true }
                        .font(.footnote)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
                        .padding(.top, 4)
                }
            case .premiumRequired:
                Image(systemName: "crown.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(WeColors.green)
                Text("该手机号需要开通 Telegram Premium 才能完成登录")
                    .font(.callout.weight(.semibold))
                if store.premiumLoginDays > 0 {
                    Text("Telegram 要求购买 \(store.premiumLoginDays) 天 Premium 后继续。Wegram 暂不支持应用内购买。")
                        .font(.footnote)
                        .foregroundStyle(WeUIStyle.secondaryText)
                }
                if let support = premiumSupportLink {
                    Link("联系 Telegram 支持", destination: support)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
                }
                Button("使用其他手机号") { store.useAnotherPhoneNumber() }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
                    .padding(.top, 4)
            case .loading, .ready:
                ProgressView("正在连接 Telegram…")
                    .padding(.top, 20)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var premiumSupportLink: URL? {
        guard !store.premiumLoginSupportEmail.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = store.premiumLoginSupportEmail
        if !store.premiumLoginSupportSubject.isEmpty {
            components.queryItems = [URLQueryItem(name: "subject", value: store.premiumLoginSupportSubject)]
        }
        return components.url
    }

    private func field(_ title: String, prompt: String? = nil, text: Binding<String>,
                       keyboard: UIKeyboardType = .default, contentType: UITextContentType? = nil) -> some View {
        formRow(title) {
            TextField(prompt ?? title, text: text)
                .keyboardType(keyboard)
                .textContentType(contentType)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel(title)
        }
    }

    private func secureField(_ title: String, prompt: String, text: Binding<String>,
                             contentType: UITextContentType? = .password) -> some View {
        formRow(title) {
            SecureField(prompt, text: text)
                .textContentType(contentType)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel(title)
        }
    }

    private func formRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .accessibilityHidden(true)
            content()
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .font(.body)
        .padding(.vertical, 16)
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(WeUIStyle.separator)
                .frame(height: 0.5)
                .accessibilityHidden(true)
        }
    }

    private func action(_ title: String, expanded: Bool, disabled: Bool = false, loading: Bool = false,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                if loading {
                    ProgressView().tint(WeUIStyle.secondaryText)
                }
                Text(title)
            }
        }
        .buttonStyle(WeUIPrimaryButtonStyle())
        .disabled(disabled)
        .frame(maxWidth: expanded && !dynamicTypeSize.isAccessibilitySize ? 216 : .infinity, alignment: .center)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, expanded ? 48 : 24)
    }
}

/// Displays Telegram's terms of service. With an `acceptTitle` it also confirms them,
/// as required for `updateTermsOfService` during a signed-in session.
struct TermsOfServiceSheet: View {
    let title: String
    let text: String
    let minUserAge: Int
    var acceptTitle: String?
    var onAccept: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if minUserAge > 0 {
                        Text("使用 Telegram 需年满 \(minUserAge) 岁。")
                            .font(.system(size: 13))
                            .foregroundStyle(WeUIStyle.secondaryText)
                    }
                    Text(text.isEmpty ? "暂时无法加载服务条款内容。" : text)
                        .font(.system(size: 15))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .background(WeUIStyle.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let acceptTitle, let onAccept {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(acceptTitle) { onAccept(); dismiss() }
                            .fontWeight(.semibold)
                            .foregroundStyle(WeColors.green)
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private enum MainTab: String, CaseIterable {
    case chats = "微信", contacts = "通讯录", discover = "发现", me = "我"
    func assetName(selected: Bool) -> String {
        let state = selected ? "Active" : "Inactive"
        switch self {
        case .chats: return "WeChatTabChats\(state)"
        case .contacts: return "WeChatTabContacts\(state)"
        case .discover: return "WeChatTabDiscover\(state)"
        case .me: return "WeChatTabMe\(state)"
        }
    }
}

/// Main-tab entries share one destination model so a wide window opens them in the detail pane.
enum MainPageRoute: Hashable {
    case chat(Int64)
    case contact(ContactItem)
    case groups, bots, channels, archive, scanner, miniApps
    case services, stories, calls, stickers, settings, account, folders
    case linkedProfile(Int64)
}

struct MainPageNavigation {
    var open: ((MainPageRoute) -> Void)?
    var openSavedMessages: (() -> Void)?
    var selected: MainPageRoute?
}

private struct MainPageNavigationKey: EnvironmentKey {
    static let defaultValue = MainPageNavigation()
}

extension EnvironmentValues {
    var mainPageNavigation: MainPageNavigation {
        get { self[MainPageNavigationKey.self] }
        set { self[MainPageNavigationKey.self] = newValue }
    }
}

/// Outside the main shell (for example, a preview), retain ordinary push navigation.
struct MainPageLink<Label: View>: View {
    let store: TelegramStore
    let route: MainPageRoute
    @ViewBuilder let label: () -> Label
    @Environment(\.mainPageNavigation) private var navigation

    var body: some View {
        if let open = navigation.open {
            Button { open(route) } label: {
                label()
                    .overlay {
                        if navigation.selected == route, !isChat {
                            WeUIStyle.subtleFill(0.06).allowsHitTesting(false)
                        }
                    }
            }
            .accessibilityAddTraits(navigation.selected == route ? .isSelected : [])
        } else {
            NavigationLink {
                MainPageDestinationView(store: store, route: route)
            } label: {
                label()
            }
        }
    }

    private var isChat: Bool {
        if case .chat = route { return true }
        return false
    }
}

private struct MainPageDestinationView: View {
    @Bindable var store: TelegramStore
    let route: MainPageRoute

    var body: some View {
        switch route {
        case let .chat(id): ChatDestinationView(store: store, chatID: id)
        case let .contact(contact): ContactProfileView(store: store, contact: contact)
        case .groups: GroupDirectoryView(store: store)
        case .bots: BotDirectoryView(store: store)
        case .channels: ChannelDirectoryView(store: store)
        case .archive: ArchiveChatsView(store: store)
        case .scanner: ScanCodeView(store: store)
        case .miniApps: MiniAppDirectoryView(store: store)
        case .services: ServicesView(store: store)
        case .stories: StoryLibraryView(store: store, chatID: store.myUserID)
        case .calls: CallHistoryView(store: store)
        case .stickers: StickerSettingsView(store: store)
        case .settings: SettingsView(store: store)
        case .account: AccountProfileView(store: store)
        case .folders: ChatFoldersView(store: store)
        case let .linkedProfile(chatID):
            if let chat = store.chat(by: chatID) {
                if let userID = chat.userID {
                    ContactProfileView(store: store, contact: ContactItem(id: userID, name: chat.title))
                } else {
                    ChatDetailsView(store: store, chatID: chatID, chat: chat, title: chat.title) { messageID in
                        store.requestedMessageJump[chatID] = messageID
                        store.requestedChatID = chatID
                    }
                }
            } else {
                EmptyState(text: "暂时无法加载资料")
            }
        }
    }
}

private struct EmptyMainDetailView: View {
    var body: some View {
        ZStack {
            WeUIStyle.surface
            Image("WeChatEmptyDetailLogo")
                .resizable()
                .renderingMode(.template)
                .scaledToFit()
                .frame(width: 96, height: 96)
                .foregroundStyle(WeUIStyle.subtleFill(0.10))
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WeUIStyle.surface.ignoresSafeArea())
        .accessibilityIdentifier("main.detail.empty")
    }
}

private struct MainView: View {
    @Bindable var store: TelegramStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: MainTab = .chats
    @State private var path = NavigationPath()
    @State private var selectedRootPage: MainPageRoute?
    @State private var navigationRevision = 0
    @State private var usesSplitLayout = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var chatQuery = ""
    @State private var activeChatFolder: Int32?
    @State private var chatScrollPosition: AnyHashable?
    @State private var contactsQuery = ""
    @State private var contactScrollPosition: Int64?
    @ScaledMetric(relativeTo: .caption2) private var tabLabelSize: CGFloat = 10

    var body: some View {
        adaptiveLayout
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: store.inAppNotification?.id)
        .sheet(item: $store.inviteLinkPreview) { preview in
            InviteLinkSheet(preview: preview) { store.confirmInviteLink() }
                .onDisappear { store.dismissInviteLink() }
        }
        .sheet(item: $store.folderInvitePreview) { preview in
            ChatFolderInviteSheet(preview: preview) { store.confirmFolderInviteLink() }
                .onDisappear { store.dismissFolderInviteLink() }
        }
        .sheet(item: Binding(
            get: { store.chatBoostLinkRequest },
            set: { value in
                if value == nil, let request = store.chatBoostLinkRequest { store.dismissChatBoostLink(id: request.id) }
            }
        )) { request in
            ChatBoostLinkDestinationView(store: store, requestID: request.id)
                .id(request.id)
        }
        .sheet(item: $store.sharePayload) { payload in
            ActivityView(url: payload.url)
        }
        .sheet(isPresented: Binding(
            get: { !usesSplitLayout && store.linkedProfileChatID != nil },
            set: { if !$0 { store.linkedProfileChatID = nil } }
        )) {
            NavigationStack {
                if let chatID = store.linkedProfileChatID, let chat = store.chat(by: chatID) {
                    if let userID = chat.userID {
                        ContactProfileView(store: store, contact: ContactItem(id: userID, name: chat.title))
                    } else {
                        ChatDetailsView(store: store, chatID: chatID, chat: chat, title: chat.title) { messageID in
                            store.linkedProfileChatID = nil
                            store.requestedMessageJump[chatID] = messageID
                            store.requestedChatID = chatID
                        }
                    }
                }
            }
        }
        .fullScreenCover(item: Binding(
            get: { store.menuAppFlow == nil && !store.menuAppSheetDismissing ? store.browserRequest : nil },
            set: { if store.menuAppFlow == nil && !store.menuAppSheetDismissing { store.browserRequest = $0 } }
        ), onDismiss: {
            store.resumeChatBoostLinkAfterBrowser()
            store.resumeMenuAppLinkAfterDismissal()
        }) { request in
            TelegramBrowserSheet(store: store, request: request)
        }
        .modifier(MiniAppMenuPresenter(store: store, hostTopic: nil))
        .sheet(item: $store.starsRequest) { _ in
            NavigationStack { StarsView(store: store) }
        }
        .sheet(item: $store.pendingSharedItem) { item in
            SharedItemSendSheet(store: store, item: item)
        }
        .sheet(isPresented: $store.profileEditRequested) {
            NavigationStack { AccountProfileView(store: store) }
        }
        .sheet(isPresented: $store.giftAuctionRequested) {
            if let auction = store.giftAuctionState {
                NavigationStack {
                    GiftAuctionView(store: store, auctionID: auction.auctionID,
                                    giftID: auction.giftID, title: auction.giftTitle)
                }
            }
        }
        .sheet(isPresented: $store.loginEmailSetupRequested) {
            if let action = store.suggestedActions.first(where: { $0.id == "setLoginEmailAddress" }) {
                LoginEmailSetupSheet(store: store, action: action)
            }
        }
        .sheet(isPresented: $store.premiumSheetRequested) {
            NavigationStack { PremiumView(store: store) }
        }
        .alert("使用官方客户端", isPresented: Binding(
            get: { store.purchaseHint != nil },
            set: { if !$0 { store.purchaseHint = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.purchaseHint ?? "")
        }
        .alert("使用官方客户端", isPresented: Binding(
            get: { store.officialClientHint != nil },
            set: { if !$0 { store.officialClientHint = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.officialClientHint ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.checkSharedInbox() }
        }
        .background(CallPresentationLayer(store: store))
        .onChange(of: store.stage, initial: true) { _, _ in store.checkSharedInbox() }
    }

    private var adaptiveLayout: some View {
        GeometryReader { geometry in
            // Both columns keep a stable identity across opening, closing and window resizing.
            // The system handles fold-aware column geometry; custom headers/tabs stay unchanged.
            let sidebarMinimum: CGFloat = 280
            let detailMinimum: CGFloat = 320
            // Duo portrait can collapse the sidebar even with a regular, 600pt-wide window.
            // Keep home in the visible detail stack unless the window is wide enough for landscape columns.
            let split = horizontalSizeClass == .regular
                && geometry.size.width > geometry.size.height
                && geometry.size.width >= sidebarMinimum + detailMinimum
            // Render home once: in the sidebar when wide, in the detail stack when compact.
            NavigationSplitView(columnVisibility: .constant(split ? .all : .detailOnly),
                                preferredCompactColumn: .constant(.detail)) {
                Group {
                    if split {
                        mainPages
                    } else {
                        Color.clear
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .navigationSplitViewColumnWidth(min: sidebarMinimum,
                                                ideal: min(420, max(300, geometry.size.width * 0.38)),
                                                max: 420)
                .toolbar(.hidden, for: .navigationBar)
                .accessibilityIdentifier("main.sidebar")
            } detail: {
                detailNavigation(split: split)
            }
            .navigationSplitViewStyle(.balanced)
            .toolbar(removing: .sidebarToggle)
            .environment(\.mainPageNavigation, MainPageNavigation(
                open: { openPage($0, split: split) },
                openSavedMessages: {
                    if split { clearDetail() }
                    store.openSavedMessages()
                },
                selected: split ? selectedRootPage : nil
            ))
            .onChange(of: split, initial: true) { _, value in
                usesSplitLayout = value
                if value { openLinkedProfileIfNeeded(split: true) }
            }
            .onChange(of: store.requestedChatID, initial: true) { _, id in
                guard let id else { return }
                store.requestedChatID = nil
                // Requests from inside a detail page keep its back history; sidebar cards
                // and search results use openPage and replace the wide-screen selection.
                if path.isEmpty { selectedRootPage = .chat(id) }
                path.append(MainPageRoute.chat(id))
            }
            .onChange(of: store.linkedProfileChatID, initial: true) { _, _ in
                openLinkedProfileIfNeeded(split: split)
            }
            .onChange(of: path.isEmpty) { _, empty in
                if empty { selectedRootPage = nil }
            }
            .overlay(alignment: .top) {
                if let notification = store.inAppNotification {
                    InAppMessageNotification(item: notification) {
                        store.dismissInAppNotification()
                        if let chatID = notification.chatID { openPage(.chat(chatID), split: split) }
                    }
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
                }
            }
        }
    }

    private func detailNavigation(split: Bool) -> some View {
        NavigationStack(path: $path) {
            // A compact chat pops to home, not to the wide layout's empty detail page.
            Group {
                if split {
                    EmptyMainDetailView()
                } else {
                    mainPages
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: MainPageRoute.self) { route in
                MainPageDestinationView(store: store, route: route)
            }
            .navigationDestination(for: Int64.self) { id in
                ChatDestinationView(store: store, chatID: id)
            }
        }
        // Only explicit sidebar/tab selections reset nested, view-based destinations.
        .id(navigationRevision)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("main.detail")
    }

    private var mainPages: some View {
        // The split container owns the fold division; custom content still avoids the camera.
        WegramContentRegion(avoidsDivisions: false) { primaryContent }
            // Me’s white header cannot paint the status bar through the clipped content region.
            .background(tab == .me ? WeUIStyle.surface : WeColors.canvas,
                        ignoresSafeAreaEdges: [.top, .leading, .trailing])
            // Paint below the clipped content without moving tabs into the bottom safe area.
            .background(WeColors.bar, ignoresSafeAreaEdges: .bottom)
    }

    private var primaryContent: some View {
        VStack(spacing: 0) {
            Group {
                switch tab {
                case .chats:
                    ChatsView(store: store, query: $chatQuery, activeFolder: $activeChatFolder,
                              scrollPosition: $chatScrollPosition)
                case .contacts:
                    ContactsView(store: store, query: $contactsQuery, scrollPosition: $contactScrollPosition)
                case .discover: DiscoverView(store: store)
                case .me: MeView(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                ForEach(MainTab.allCases, id: \.self) { item in
                    Button {
                        guard tab != item else { return }
                        tab = item
                        clearDetail()
                    } label: {
                        VStack(spacing: 2) {
                            ZStack(alignment: .topTrailing) {
                                Image(item.assetName(selected: tab == item))
                                    .renderingMode(tab == item ? .original : .template)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 28, height: 28)
                                if item == .chats && store.totalUnreadCount > 0 {
                                    WeUIBadge(text: store.totalUnreadCount > 99 ? "99+" : "\(store.totalUnreadCount)")
                                        .offset(x: 16, y: -7)
                                } else if item == .chats && store.hasMutedUnread {
                                    WeUIBadge().offset(x: 6, y: -2)
                                }
                            }
                            .frame(height: 28)
                            Text(item.rawValue).font(.system(size: tabLabelSize))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .foregroundStyle(tab == item ? WeColors.tabSelected : WeUIStyle.primaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.rawValue)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }
            .padding(.vertical, 8)
            .background(WeColors.bar)
            .overlay(alignment: .top) { Rectangle().fill(WeUIStyle.separator).frame(height: 0.5) }
        }
        .background(WeColors.canvas)
        // Do not swipe past the compact home root into the split's unused sidebar.
        .background(InteractivePopGesture(allowsPop: !path.isEmpty))
    }

    private func clearDetail() {
        // A chat covered by its info page deliberately stays open. Replacing the whole
        // detail stack must close it explicitly, including when reopening that same chat.
        store.closeActiveChat()
        VoicePlayer.shared.stop()
        path = NavigationPath()
        selectedRootPage = nil
        // Compact tabs live inside this stack; rebuilding it during a tab tap
        // can detach the split view's visible detail after returning from a chat.
        if usesSplitLayout { navigationRevision &+= 1 }
    }

    private func openPage(_ route: MainPageRoute, split: Bool) {
        if split {
            clearDetail()
            selectedRootPage = route
        } else if path.isEmpty {
            selectedRootPage = route
        }
        path.append(route)
    }

    private func openLinkedProfileIfNeeded(split: Bool) {
        guard split, let id = store.linkedProfileChatID else { return }
        store.linkedProfileChatID = nil
        openPage(.linkedProfile(id), split: true)
    }

}

struct ScreenHeader: View {
    let title: String
    var rightSymbol: String? = nil
    var rightLabel: String = "更多"
    var onRight: (() -> Void)? = nil

    var body: some View {
        ZStack {
            Text(title)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, rightSymbol == nil ? 0 : 44)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
            HStack {
                Spacer()
                if let rightSymbol {
                    Button(action: { onRight?() }) {
                        WeChatSymbol(name: rightSymbol, size: 21)
                            .foregroundStyle(WeUIStyle.primaryText)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(rightLabel)
                }
            }
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 44)
        .background(WeColors.canvas)
    }
}

private struct ChatsView: View {
    @Bindable var store: TelegramStore
    @Environment(\.mainPageNavigation) private var navigation
    @Binding var query: String
    @State private var showMenu = false
    @State private var showNewGroup = false
    @State private var showNewChannel = false
    @State private var showAddContact = false
    @State private var chatToRemove: ChatItem?
    @State private var openSwipeRow: Int64?
    @State private var folderOffset: CGFloat = 0
    @State private var isFolderDragging = false
    @State private var isFolderSettling = false
    @State private var folderTransition = 0
    @State private var folderScrollPositions: [Int32?: AnyHashable] = [:]
    @Binding var activeFolder: Int32?
    @Binding var scrollPosition: AnyHashable?
    @State private var storyViewerTarget: StoryViewerTarget?
    @State private var showActions = false
    @State private var showScanner = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var didAutoOpenStory = false

    private func setActionsShown(_ shown: Bool) {
        withAnimation(.easeOut(duration: 0.15)) { showActions = shown }
    }

    /// WeChat's trailing swipe (标为未读 / 不显示 / 删除, colours from the IPA's Table_SwipeActions_*),
    /// mapped to Telegram's toggleChatIsMarkedAsUnread, archive and delete/leave.
    private func swipeActions(for chat: ChatItem) -> [SwipeAction] {
        let unread = chat.unread > 0 || chat.isMarkedUnread
        return [
            SwipeAction(title: unread ? "标为已读" : "标为未读", color: SwipeAction.blue, width: 92) {
                store.setChatUnread(!unread, for: chat.id)
            },
            SwipeAction(title: "不显示", color: SwipeAction.orange, width: 82) {
                store.setArchived(true, for: chat.id)
            },
            SwipeAction(title: "删除", color: SwipeAction.red, width: 72, confirmTitle: "确认删除") {
                chatToRemove = chat
            },
        ]
    }

    private func removeTitle(_ chat: ChatItem) -> String {
        chat.isGroup || chat.isChannel ? "退出后不会再收到“\(chat.title)”的消息" : "删除后，将清空与“\(chat.title)”的聊天记录"
    }

    private var folderIDs: [Int32?] {
        ChatFolderPaging.orderedIDs(store.chatFolders.map(\.id), mainPosition: store.folderMainPosition)
    }

    private func filtered(folderID: Int32?) -> [ChatItem] {
        let source = folderID.map { store.folderChats($0) } ?? store.chats
        guard !query.isEmpty else { return source }
        let local = source.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.preview.localizedCaseInsensitiveContains(query) }
        return local + store.searchedChats.filter { result in !local.contains(where: { $0.id == result.id }) }
    }

    private var isSearchingHome: Bool {
        store.isSearchingChats || store.isSearchingMessages || store.isSearchingPublicPosts
    }

    private func hasSearchResults(_ rows: [ChatItem]) -> Bool {
        !rows.isEmpty || !store.globalMessageResults.isEmpty || !store.publicMessageResults.isEmpty
    }

    /// Chat-type scope for the global message search (`searchMessages.chat_type_filter`).
    private var homeSearchFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchChatTypeFilter.allCases) { type in
                    let selected = store.homeSearchChatType == type
                    Button { store.setHomeSearchChatType(type) } label: {
                        Text(type.title)
                            .font(.footnote.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? .white : WeUIStyle.primaryText)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .background(selected ? WeColors.green : WeUIStyle.surface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(WeColors.canvas)
    }

    @ViewBuilder
    private func chatRows(_ rows: [ChatItem], folderID: Int32?) -> some View {
        ForEach(rows) { chat in
            SwipeActionRow(id: chat.id, openRow: $openSwipeRow, actions: swipeActions(for: chat)) {
                if let open = navigation.open { open(.chat(chat.id)) }
                else { store.requestedChatID = chat.id }
            } content: {
                ChatRow(store: store, chat: chat)
            }
            .id(AnyHashable(chat.id))
            .contextMenu {
                Button(chat.unread > 0 || chat.isMarkedUnread ? "标为已读" : "标为未读",
                       systemImage: chat.unread > 0 || chat.isMarkedUnread ? "checkmark.message" : "message.badge") {
                    store.setChatUnread(!(chat.unread > 0 || chat.isMarkedUnread), for: chat.id)
                }
                Button(chat.isPinned ? "取消置顶" : "置顶该聊天",
                       systemImage: chat.isPinned ? "pin.slash" : "pin") {
                    store.setPinned(!chat.isPinned, for: chat.id)
                }
                Button(chat.isMuted ? "允许消息通知" : "消息免打扰",
                       systemImage: chat.isMuted ? "bell" : "bell.slash") {
                    store.setMuted(!chat.isMuted, for: chat.id)
                }
                Button("不显示该聊天", systemImage: "archivebox") {
                    store.setArchived(true, for: chat.id)
                }
                Button("删除该聊天", systemImage: "trash", role: .destructive) {
                    chatToRemove = chat
                }
            }
        }
        // Telegram pages the main list as the end comes into view; loadMoreChats ignores
        // repeats while a page is in flight.
        if query.isEmpty && folderID == nil && !store.allChatsLoaded {
            if store.mainChatsLoadFailed {
                Button("加载失败，点击重试") { store.loadMoreChats() }
                    .font(.system(size: 13)).tint(WeColors.green)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    // Updates can change the count before loadChats completes. Re-arm
                    // after its reply so a visible footer never loses that next page.
                    .task(id: store.loadingMoreChats) { store.loadMoreChats() }
            }
        }
    }

    /// Telegram-style folder tabs. WeChat has no folders, so the tab strip follows Telegram's UI.
    /// "全部" (chatListMain) is inserted at updateChatFolders.main_chat_list_position.
    private var folderTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(folderIDs, id: \.self) { folderID in
                        folderTab(title: folderID.flatMap { id in store.chatFolders.first { $0.id == id }?.title } ?? "全部",
                                  folderID: folderID)
                            .id(folderTabID(folderID))
                    }
                    MainPageLink(store: store, route: .folders) {
                        Image(systemName: "ellipsis").font(.system(size: 16)).foregroundStyle(WeColors.secondary)
                            .frame(width: 44, height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("管理聊天文件夹")
                }
                .padding(.horizontal, 4)
            }
            .onChange(of: activeFolder) { _, folderID in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                    proxy.scrollTo(folderTabID(folderID), anchor: .center)
                }
            }
        }
        .background(WeColors.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(WeUIStyle.subtleFill(0.06)).frame(height: 0.5) }
        .accessibilityIdentifier("chat.folders")
    }

    private func folderTabID(_ id: Int32?) -> String { id.map { "chat.folder.\($0)" } ?? "chat.folder.all" }

    private func folderTab(title: String, folderID: Int32?) -> some View {
        let selected = activeFolder == folderID
        let unread = folderID.map { store.folderUnread[$0] ?? 0 } ?? store.totalUnreadCount
        return Button {
            selectFolder(folderID)
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? WeColors.green : WeUIStyle.primaryText)
                        .lineLimit(1)
                    if unread > 0 {
                        Text(unread > 99 ? "99+" : "\(unread)")
                            .font(.system(size: 10)).foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(WeColors.green, in: Capsule())
                    }
                }
                Rectangle().fill(selected ? WeColors.green : .clear)
                    .frame(width: 22, height: 2.5).clipShape(Capsule())
            }
            .padding(.horizontal, 14).padding(.vertical, 4).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(folderTabID(folderID))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func folderScrollPosition(_ folderID: Int32?) -> Binding<AnyHashable?> {
        Binding(get: {
            folderID == activeFolder ? scrollPosition : folderScrollPositions[folderID]
        }, set: { value in
            folderScrollPositions[folderID] = value
            if folderID == activeFolder { scrollPosition = value }
        })
    }

    private func loadFolder(_ id: Int32?) {
        if let id { store.loadFolderChats(id); store.loadFolderNewChats(id) }
    }

    private func resetFolderDrag() {
        folderTransition += 1
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            folderOffset = 0
            isFolderDragging = false
            isFolderSettling = false
        }
    }

    private func selectFolder(_ id: Int32?) {
        guard folderIDs.contains(id) else { return }
        resetFolderDrag()
        openSwipeRow = nil
        guard id != activeFolder else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            folderScrollPositions[activeFolder] = scrollPosition
            scrollPosition = folderScrollPositions[id]
            activeFolder = id
        }
    }

    private func dragFolder(_ translation: CGFloat, _ width: CGFloat) {
        guard !isFolderSettling, let index = folderIDs.firstIndex(of: activeFolder) else { return }
        if !isFolderDragging {
            isFolderDragging = true
            openSwipeRow = nil
        }
        folderOffset = ChatFolderPaging.offset(translation, width: width, index: index, count: folderIDs.count)
    }

    private func finishFolderDrag(_ translation: CGFloat, _ velocity: CGFloat, _ width: CGFloat, _ cancelled: Bool) {
        guard isFolderDragging, !isFolderSettling, let index = folderIDs.firstIndex(of: activeFolder) else { return }
        let target = ChatFolderPaging.targetIndex(translation: translation, velocity: velocity, width: width,
                                                 index: index, count: folderIDs.count, cancelled: cancelled)
        let targetID = folderIDs[target]
        isFolderDragging = false
        isFolderSettling = true
        folderTransition += 1
        let transition = folderTransition
        let animation: Animation = reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.45, dampingFraction: 0.9)
        withAnimation(animation, completionCriteria: .logicallyComplete) {
            folderOffset = CGFloat(index - target) * width
        } completion: {
            // Folder removal, rotation, search, tab taps and leaving home invalidate a pending settle.
            guard folderTransition == transition else { return }
            selectFolder(targetID)
        }
    }

    private var folderPages: some View {
        GeometryReader { geometry in
            let ids = folderIDs
            let index = ids.firstIndex(of: activeFolder) ?? 0
            let visible = query.isEmpty ? Array(ids[max(0, index - 1)...min(ids.count - 1, index + 1)]) : [activeFolder]
            ZStack(alignment: .leading) {
                ForEach(visible, id: \.self) { id in
                    folderList(id)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .offset(x: CGFloat((ids.firstIndex(of: id) ?? index) - index) * geometry.size.width + folderOffset)
                        .allowsHitTesting(id == activeFolder && !isFolderSettling)
                        .accessibilityHidden(id != activeFolder)
                        .onAppear { loadFolder(id) }
                }
            }
            .clipped()
            .onChange(of: geometry.size) { _, _ in resetFolderDrag() }
        }
    }

    private func folderList(_ folderID: Int32?) -> some View {
        let rows = filtered(folderID: folderID)
        return ScrollView {
            LazyVStack(spacing: 0) {
                SearchBox(text: $query, compact: true)
                if !query.isEmpty {
                    homeSearchFilterBar
                }
                if let banner = store.inAppBanner {
                    InAppBannerRow(item: banner)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let action = store.suggestedActions.first {
                    SuggestedActionBannerRow(store: store, action: action)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if query.isEmpty {
                    if let folderID, let newChats = store.folderNewChats[folderID], !newChats.isEmpty {
                        ForEach(newChats) { chat in
                            MainPageLink(store: store, route: .chat(chat.id)) {
                                ChatRow(store: store, chat: chat)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            .id(AnyHashable("folder-new:\(chat.id)"))
                        }
                    }
                    if rows.isEmpty {
                        if store.stage == .ready && store.connectionState == .ready {
                            EmptyState(text: "暂无会话")
                        }
                    } else {
                        chatRows(rows, folderID: folderID)
                    }
                } else {
                    Group {
                        if !rows.isEmpty {
                            WeChatSectionHeader(title: "聊天")
                            chatRows(rows, folderID: folderID)
                        }
                        if !store.globalMessageResults.isEmpty {
                            WeChatSectionHeader(title: "消息")
                            ForEach(store.globalMessageResults, id: \.chatScopedID) { message in
                                SearchMessageRow(store: store, message: message)
                                    .id(AnyHashable("message:\(message.chatScopedID)"))
                            }
                            if store.homeSearchHasMore && !store.isSearchingMessages {
                                SearchLoadingRow(title: "正在加载消息")
                                    .task(id: store.globalMessageResults.count) { store.loadMoreHomeSearchMessages() }
                            }
                        }
                        if !store.publicMessageResults.isEmpty {
                            WeChatSectionHeader(title: "公开内容")
                            ForEach(store.publicMessageResults, id: \.chatScopedID) { message in
                                SearchMessageRow(store: store, message: message)
                                    .id(AnyHashable("public:\(message.chatScopedID)"))
                            }
                            if store.publicSearchHasMore && !store.isSearchingPublicPosts {
                                SearchLoadingRow(title: "正在加载公开内容")
                                    .task(id: store.publicMessageResults.count) { store.loadMorePublicSearchPosts() }
                            }
                        }
                        if isSearchingHome {
                            SearchLoadingRow(title: hasSearchResults(rows) ? "正在搜索更多内容" : "正在搜索 Telegram")
                        }
                        if let notice = store.publicSearchNotice {
                            Text(notice)
                                .font(.system(size: 13))
                                .foregroundStyle(WeColors.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 16).padding(.vertical, 14)
                        } else if !isSearchingHome && !hasSearchResults(rows) {
                            EmptyState(text: "没有找到相关内容")
                        }
                    }
                }
            }
            .scrollTargetLayout()
            .background {
                ChatFolderPagingGesture(enabled: folderIDs.count > 1 && folderID == activeFolder
                                        && query.isEmpty && !showActions && !isFolderSettling,
                                        onChanged: dragFolder,
                                        onEnded: finishFolderDrag)
            }
        }
        .scrollPosition(id: folderScrollPosition(folderID), anchor: .top)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier(folderID == activeFolder ? "chat.list" : "chat.list.neighbor")
        .background(WeColors.canvas)
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-WegramPreviewHomeSearch"), query.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { query = "会议" }
            }
        }
        #endif
        .animation(.easeInOut(duration: 0.2), value: store.inAppBanner?.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 6) {
                    if store.connectionState != .ready {
                        ProgressView()
                            .controlSize(.small)
                            .tint(WeColors.secondary)
                            .accessibilityHidden(true)
                    }
                    Text(store.chatListTitle)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 52)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
                HStack {
                    StoryHeaderButton(store: store) { poster in
                        storyViewerTarget = StoryViewerTarget(chatID: poster.chatID)
                    }
                    Spacer()
                    Button { setActionsShown(!showActions) } label: {
                        WeChatSymbol(name: "plus.circle", size: 26).foregroundStyle(WeUIStyle.primaryText)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("更多功能")
                }
            }
            .padding(.horizontal, 9).frame(minHeight: 44).background(WeColors.canvas)
            if !store.chatFolders.isEmpty {
                folderTabs
            }
            folderPages
        }
        .confirmationDialog(chatToRemove.map(removeTitle) ?? "", isPresented: Binding(
            get: { chatToRemove != nil }, set: { if !$0 { chatToRemove = nil } }
        ), titleVisibility: .visible) {
            if let chat = chatToRemove {
                if chat.isGroup || chat.isChannel {
                    Button(chat.isChannel ? "退出频道" : "删除并退出", role: .destructive) { store.leaveChat(chat.id) }
                } else {
                    Button("删除聊天", role: .destructive) { store.deleteChat(chat.id, forBoth: false) }
                    if chat.canDeleteForAll && !chat.isSavedMessages {
                        Button("同时为\(chat.title)删除", role: .destructive) { store.deleteChat(chat.id, forBoth: true) }
                    }
                }
                Button("取消", role: .cancel) { chatToRemove = nil }
            }
        }
        .onChange(of: folderIDs) { _, ids in
            resetFolderDrag()
            folderScrollPositions = folderScrollPositions.filter { ids.contains($0.key) }
            if !ids.contains(activeFolder) { selectFolder(nil) }
        }
        .onChange(of: activeFolder) { _, id in
            resetFolderDrag()
            openSwipeRow = nil
            loadFolder(id)
        }
        .onChange(of: query) { _, _ in resetFolderDrag(); openSwipeRow = nil }
        .onDisappear { resetFolderDrag(); openSwipeRow = nil }
        .task(id: query) {
            guard !query.isEmpty else { store.clearHomeSearch(); return }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { store.searchHome(query) }
        }
        .sheet(isPresented: $showNewGroup) { NewGroupSheet(store: store) }
        .sheet(isPresented: $showNewChannel) { NewChannelSheet(store: store) }
        .sheet(isPresented: $showAddContact) { AddContactSheet(store: store) }
        .fullScreenCover(isPresented: $showScanner) { NavigationStack { ScanCodeView(store: store) } }
        .overlay {
            if showActions {
                HomeActionPopover { action in
                    setActionsShown(false)
                    switch action {
                    case .newGroup: showNewGroup = true
                    case .newChannel: showNewChannel = true
                    case .addContact: showAddContact = true
                    case .scan:
                        if let open = navigation.open { open(.scanner) }
                        else { showScanner = true }
                    }
                } onDismiss: { setActionsShown(false) }
                // WeChat's menu grows out of the ⊕ button and shrinks back into it.
                .transition(reduceMotion ? .opacity : .scale(scale: 0.85, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        .fullScreenCover(item: $storyViewerTarget) { target in
            StoryViewer(store: store, posters: store.storyPosters, startChatID: target.chatID)
        }
        .onAppear {
            store.loadChatFolders()
            store.loadStories()
            if let activeFolder { store.loadFolderChats(activeFolder) }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-WegramPreviewHomeMenu") { showActions = true }
            #endif
            if ProcessInfo.processInfo.arguments.contains("-WegramPreviewStory") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if !didAutoOpenStory, let first = store.storyPosters.first {
                        didAutoOpenStory = true
                        storyViewerTarget = StoryViewerTarget(chatID: first.chatID)
                    }
                }
            }
        }
        .onChange(of: store.storyPosters) { _, posters in
            // "-WegramPreviewStory" auto-opens the first poster so the viewer can be checked.
            guard ProcessInfo.processInfo.arguments.contains("-WegramPreviewStory"),
                  !didAutoOpenStory, let first = posters.first else { return }
            didAutoOpenStory = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                storyViewerTarget = StoryViewerTarget(chatID: first.chatID)
            }
        }
    }
}

private struct SearchMessageRow: View {
    @Bindable var store: TelegramStore
    @Environment(\.mainPageNavigation) private var navigation
    let message: MessageItem

    var body: some View {
        Button {
            if let open = navigation.open {
                store.requestedMessageJump[message.chatID] = message.id
                open(.chat(message.chatID))
            } else {
                store.openSearchResult(message)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(store.title(for: message.chatID))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(WeUIStyle.primaryText)
                Text(message.previewText)
                    .font(.system(size: 13))
                    .foregroundStyle(WeColors.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(WeUIStyle.surface)
        }
        .buttonStyle(.plain)
    }
}

private struct SearchLoadingRow: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(WeColors.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }
}

struct NewGroupSheet: View {
    @Bindable var store: TelegramStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var query = ""
    @State private var selected = Set<Int64>()
    @State private var isCreating = false
    @State private var error: String?

    init(store: TelegramStore, initialMembers: Set<Int64> = []) {
        self.store = store
        _selected = State(initialValue: initialMembers)
    }

    private var contacts: [ContactItem] {
        store.contacts.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "创建群聊",
                              cancelEnabled: !isCreating,
                              actionTitle: isCreating ? "创建中…" : (selected.isEmpty ? "创建" : "创建(\(selected.count))"),
                              actionEnabled: !isCreating && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 128) {
                isCreating = true
                error = nil
                store.createGroup(title: title, userIDs: Array(selected)) { message in
                    isCreating = false
                    if let message { error = message }
                    else { dismiss() }
                }
            }
            SearchBox(text: $query, prompt: "搜索联系人")
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatFormField(title: "群聊名称", prompt: "输入名称", text: $title)
                    if title.count > 128 { GroupSettingsError(text: "群名称最多 128 个字") }
                    if let error { GroupSettingsError(text: error) }
                    if !selected.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 16) {
                                ForEach(selected.sorted(), id: \.self) { userID in
                                    let name = store.userNames[userID] ?? store.contacts.first(where: { $0.id == userID })?.name ?? "用户"
                                    Button { selected.remove(userID) } label: {
                                        VStack(spacing: 4) {
                                            Avatar(name: name, group: false, size: 40,
                                                   photoPath: store.userAvatarPaths[userID])
                                            Text(name).font(.system(size: 11)).lineLimit(1)
                                        }
                                        .foregroundStyle(WeUIStyle.secondaryText)
                                        .frame(width: 52)
                                    }
                                    .accessibilityLabel("移除\(name)")
                                }
                            }
                            .padding(16)
                        }
                        .background(WeUIStyle.surface)
                    }
                    WeChatSectionHeader(title: "选择成员")
                    ForEach(contacts) { contact in
                        Button {
                            if !selected.insert(contact.id).inserted { selected.remove(contact.id) }
                        } label: {
                            WeChatContactRow(name: contact.name, photoPath: store.userAvatarPaths[contact.id],
                                             selected: selected.contains(contact.id))
                        }
                    }
                    if contacts.isEmpty {
                        EmptyState(text: query.isEmpty ? "暂无 Telegram 联系人" : "没有找到联系人")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .buttonStyle(WeUICellButtonStyle())
            .disabled(isCreating)
        }
        .background(WeUIStyle.background)
        .interactiveDismissDisabled(isCreating)
    }
}

/// A Telegram suggested action (updateSuggestedActions) shown like the in-app banner.
/// Only actionable kinds reach the store; the banner opens the matching page or URL.
private struct SuggestedActionBannerRow: View {
    @Bindable var store: TelegramStore
    let action: SuggestedActionItem

    var body: some View {
        Button { store.openSuggestedAction(action) } label: {
            HStack(spacing: 10) {
                Text("建议")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 26)
                    .background(WeColors.green, in: RoundedRectangle(cornerRadius: 5))
                VStack(alignment: .leading, spacing: 3) {
                    Text(action.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(WeUIStyle.primaryText)
                        .lineLimit(1)
                    if let detail = action.detail {
                        Text(detail)
                            .font(.system(size: 14))
                            .foregroundStyle(WeUIStyle.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if action.canBeHidden {
                    Button {
                        store.hideSuggestedAction(action) { error in
                            if let error { store.showToast(error) }
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(WeUIStyle.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭此建议")
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WeUIStyle.tertiaryText)
            }
            .padding(.horizontal, 16)
            .frame(height: 64)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 24))
            .shadow(color: .black.opacity(0.08), radius: 12, x: 0, y: 5)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("建议：\(action.title)")
    }
}

private struct InAppBannerRow: View {    let item: InAppBannerItem

    var body: some View {
        HStack(spacing: 10) {
            Text(item.badge)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 26)
                .background(Color(red: 0.36, green: 0.52, blue: 0.64), in: RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                Text(item.preview)
                    .font(.system(size: 14))
                    .foregroundStyle(WeUIStyle.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(WeUIStyle.tertiaryText)
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.08), radius: 12, x: 0, y: 5)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct InAppMessageNotification: View {
    let item: InAppNotificationItem
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 9) {
                if item.chatID != nil {
                    Avatar(name: item.title, group: item.isGroup, size: 40,
                           photoPath: item.avatarPath, assetName: item.avatarAssetName)
                } else {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(WeColors.green)
                        .frame(width: 40, height: 40)
                        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 9))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(WeUIStyle.primaryText)
                        .lineLimit(1)
                    Text(item.preview)
                        .font(.system(size: 14))
                        .foregroundStyle(WeUIStyle.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .frame(height: 56)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WeUIStyle.dynamic(light: Color(red: 0.96, green: 0.96, blue: 0.96),
                                          dark: Color(red: 30 / 255, green: 30 / 255, blue: 30 / 255)),
                        in: RoundedRectangle(cornerRadius: 23))
            .overlay(RoundedRectangle(cornerRadius: 23).stroke(WeUIStyle.dynamic(light: .white.opacity(0.85), dark: .white.opacity(0.1)), lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 8)
            .contentShape(RoundedRectangle(cornerRadius: 23))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title)，\(item.preview)")
    }
}

struct SearchBox: View {
    @Binding var text: String
    var prompt = "搜索"
    var compact = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var isCompact: Bool { compact && !dynamicTypeSize.isAccessibilitySize }
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                HStack(spacing: 4) {
                    WeChatSymbol(name: "magnifyingglass", size: 17)
                        .foregroundStyle(WeUIStyle.tertiaryText)
                        .frame(width: 24, height: 24)
                    TextField(prompt, text: $text)
                        .font(isCompact ? .system(size: 16) : .body)
                        .padding(.vertical, isCompact ? 4 : 8)
                        .focused($isFocused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { isFocused = false }
                        .accessibilityLabel(prompt)
                    if !text.isEmpty {
                        Button { text = ""; isFocused = true } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(WeUIStyle.tertiaryText)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("清除搜索")
                    }
                }
                .padding(.leading, 8)
                .frame(minHeight: 44)

                if text.isEmpty && !isFocused {
                    Button { isFocused = true } label: {
                        HStack(spacing: 4) {
                            WeChatSymbol(name: "magnifyingglass", size: 17)
                            Text(prompt)
                                .font(isCompact ? .system(size: 16) : .body)
                        }
                        .foregroundStyle(WeUIStyle.tertiaryText)
                        .padding(.vertical, isCompact ? 4 : 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background {
                        RoundedRectangle(cornerRadius: WeUIStyle.searchRadius).fill(WeUIStyle.surface)
                            .frame(height: isCompact ? 32 : nil)
                    }
                }
            }
            .frame(height: isCompact ? 32 : nil)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: WeUIStyle.searchRadius))
            if isFocused {
                Button("取消") { text = ""; isFocused = false }
                    .font(isCompact ? .system(size: 16) : .body)
                    .foregroundStyle(WeUIStyle.primaryText)
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.vertical, isCompact ? -6 : 0)
                    .accessibilityLabel("取消搜索")
            }
        }
        .padding(.horizontal, isCompact ? 10 : 12)
        .padding(.vertical, isCompact ? 6 : 10)
        .accessibilityIdentifier(compact ? "home.search" : "search")
        .background(WeUIStyle.background)
    }
}

struct ChatRow: View {
    @Bindable var store: TelegramStore
    @Environment(\.mainPageNavigation) private var navigation
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var previewSize: CGFloat = 14
    let chat: ChatItem

    /// The peer's Premium emoji status (private chats only) drawn after the title.
    private var emojiStatus: EmojiStatusItem? {
        guard let userID = chat.userID, !chat.isSavedMessages else { return nil }
        return store.userEmojiStatuses[userID]
    }

    /// WeChat: muted chats and "标为未读" show a dot; others show the unread count.
    private var showsDot: Bool { (chat.isMuted && chat.unread > 0) || (chat.isMarkedUnread && chat.unread == 0) }

    var body: some View {
        let titleLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        HStack(spacing: 12) {
            Avatar(name: chat.title, group: chat.isGroup, size: 48,
                   photoPath: chat.avatarPath, assetName: chat.avatarAssetName,
                   animationPath: chat.isGroup ? nil : chat.userID.flatMap { store.animatedAvatarPath(for: $0) })
                .overlay(alignment: .topTrailing) {
                    if showsDot {
                        WeUIBadge()
                            .overlay(Circle().stroke(.white, lineWidth: 1))
                            .offset(x: 3, y: -3)
                            .accessibilityLabel("有新消息")
                    } else if chat.unread > 0 {
                        WeUIBadge(text: chat.unread > 99 ? "99+" : "\(chat.unread)")
                            .overlay(Capsule().stroke(.white, lineWidth: 1))
                            .offset(x: 5, y: -5)
                            .accessibilityLabel("\(chat.unread) 条未读消息")
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }
                // Badges pop in and out like WeChat's instead of appearing between frames.
                .animation(.spring(response: 0.28, dampingFraction: 0.7), value: chat.unread > 0)
                .animation(.spring(response: 0.28, dampingFraction: 0.7), value: showsDot)
            VStack(alignment: .leading, spacing: 8) {
                titleLayout {
                    HStack(spacing: 4) {
                        if chat.isSecret {
                            Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(WeColors.green)
                        }
                        Text(chat.title).font(.callout.weight(.medium))
                            .foregroundStyle(WeUIStyle.primaryText)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                            .fixedSize(horizontal: false, vertical: true)
                        if let status = emojiStatus {
                            EmojiStatusBadge(store: store, customEmojiID: status.customEmojiID, size: 16)
                        }
                    }
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 5) }
                    if let time = chat.time {
                        Text(time.weChatTime).font(.caption)
                            .foregroundStyle(WeUIStyle.tertiaryText)
                    }
                }
                HStack(spacing: 3) {
                    previewLine
                    Spacer(minLength: 5)
                    if chat.unreadReactionCount > 0 {
                        unreadDotBadge("heart.fill", count: chat.unreadReactionCount, color: .pink)
                    }
                    if chat.unreadPollVoteCount > 0 {
                        unreadDotBadge("chart.bar.fill", count: chat.unreadPollVoteCount, color: .orange)
                    }
                    if chat.isMuted {
                        Image(systemName: "bell.slash")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(WeUIStyle.tertiaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.leading, 16).padding(.trailing, 15)
        .padding(.vertical, 12)
        .frame(minHeight: 72)
        .background(chat.isPinned ? WeUIStyle.dynamic(light: Color(red: 0.929, green: 0.929, blue: 0.929),
                                                      dark: Color(red: 30 / 255, green: 30 / 255, blue: 30 / 255)) : WeUIStyle.surface)
        .overlay {
            if navigation.selected == .chat(chat.id) {
                WeUIStyle.subtleFill(0.06).allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(navigation.selected == .chat(chat.id) ? .isSelected : [])
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.subtleFill(0.102))
                .frame(height: 0.5).padding(.leading, 76)
        }
        .accessibilityElement(children: .combine)
    }

    private func unreadDotBadge(_ symbol: String, count: Int, color: Color) -> some View {
        HStack(spacing: 1) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
            Text("\(count)").font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(color)
        .accessibilityLabel(symbol == "heart.fill" ? "\(count) 条未读回应" : "\(count) 个未读投票")
    }

    @ViewBuilder
    private var previewLine: some View {
        let secondary = WeUIStyle.tertiaryText
        if !chat.draftText.isEmpty {
            (Text("[草稿] ").foregroundColor(Color(red: 0.98, green: 0.32, blue: 0.32)) + Text(ComposerMentionText.decode(chat.draftText).string).foregroundColor(secondary))
                .font(.system(size: previewSize))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            HStack(spacing: 3) {
                if chat.lastMessageFailed && chat.lastMessageOutgoing {
                    Image("WeChatMessageSendFail").resizable().frame(width: 14, height: 14)
                        .accessibilityLabel("发送失败")
                }
                (mentionPrefix + countPrefix + Text(chat.preview.isEmpty ? " " : chat.preview).foregroundColor(secondary))
                    .font(.system(size: previewSize))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var mentionPrefix: Text {
        chat.unreadMentionCount > 0 ? Text("[有人@我] ").foregroundColor(Color(red: 0.98, green: 0.32, blue: 0.32)) : Text("")
    }

    /// Muted chats prefix the preview with the unread count, as WeChat does.
    private var countPrefix: Text {
        chat.isMuted && chat.unread > 1 ? Text("[\(chat.unread > 99 ? "99+" : "\(chat.unread)")条] ").foregroundColor(WeUIStyle.tertiaryText) : Text("")
    }
}

struct SwipeAction: Identifiable {
    var id: String { title }
    let title: String
    let color: Color
    let width: CGFloat
    var confirmTitle: String? = nil
    let perform: () -> Void

    static let blue = Color(red: 0.078, green: 0.522, blue: 0.933)
    static let orange = Color(red: 0.98, green: 0.616, blue: 0.231)
    static let red = Color(red: 0.98, green: 0.318, blue: 0.318)
}

/// WeChat-style trailing swipe drawer for a ScrollView row; one row open at a time.
struct SwipeActionRow<Content: View>: View {
    let id: Int64
    @Binding var openRow: Int64?
    let actions: [SwipeAction]
    let onTap: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var offset: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var confirming: String?

    private var totalWidth: CGFloat { actions.reduce(0) { $0 + $1.width } }

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                ForEach(actions) { action in
                    if confirming == nil || confirming == action.id {
                        Button { tap(action) } label: {
                            Text(confirming == action.id ? (action.confirmTitle ?? action.title) : action.title)
                                .font(.callout).foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 6)
                                .frame(width: confirming == action.id ? totalWidth : action.width)
                                .frame(minHeight: 44, maxHeight: .infinity)
                                .background(action.color)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("chat.swipe.\(id).\(action.title)")
                    }
                }
            }
            .frame(width: max(0, -offset), alignment: .leading)
            .contentShape(Rectangle())
            .clipped()
            .opacity(offset < 0 ? 1 : 0)
            content()
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("chat.row.\(id)")
                .accessibilityAction { if offset != 0 { close() } else { onTap() } }
                .accessibilityActions {
                    ForEach(actions) { action in Button(action.title, action: action.perform) }
                }
                .offset(x: offset)
        }
        .clipped()
        .overlay {
            GeometryReader { geometry in
                SwipeRowGestureView(isRevealed: offset != 0, onTap: { x in
                    let contentEdge = max(0, geometry.size.width + offset)
                    if offset == 0 { onTap() }
                    else if x < contentEdge { close() }
                    else {
                        var actionX = x - contentEdge
                        for action in actions where confirming == nil || confirming == action.id {
                            let width = confirming == action.id ? totalWidth : action.width
                            if actionX < width { tap(action); break }
                            actionX -= width
                        }
                    }
                }, onChanged: updateDrag, onEnded: finishDrag, onCancelled: {
                    dragStart = nil
                    close()
                })
                .accessibilityHidden(true)
            }
        }
        .onChange(of: openRow) { _, value in if value != id && offset != 0 { close() } }
    }

    private func tap(_ action: SwipeAction) {
        if action.confirmTitle != nil && confirming != action.id {
            withAnimation(.easeOut(duration: 0.2)) { confirming = action.id }
            return
        }
        action.perform()
        close()
    }

    private func close() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { offset = 0 }
        confirming = nil
        if openRow == id { openRow = nil }
    }

    private func updateDrag(_ translation: CGFloat) {
        if dragStart == nil { dragStart = offset; openRow = id; confirming = nil }
        let proposed = (dragStart ?? 0) + translation
        offset = proposed > 0 ? 0 : (proposed < -totalWidth ? -totalWidth + (proposed + totalWidth) / 4 : proposed)
    }

    private func finishDrag(_ translation: CGFloat, _ velocity: CGFloat) {
        let predicted = (dragStart ?? 0) + translation + velocity * 0.2
        let open = predicted < -totalWidth / 2
        dragStart = nil
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { offset = open ? -totalWidth : 0 }
        if !open { openRow = nil; confirming = nil }
    }
}

/// A native pan rejects vertical motion before recognition, so the enclosing
/// UIScrollView receives it. A tap recognizer cannot fire after a recognized pan.
struct SwipeRowGestureView: UIViewRepresentable {
    var isRevealed: Bool
    var onTap: (CGFloat) -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat, CGFloat) -> Void
    var onCancelled: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> GestureView {
        let view = GestureView()
        view.isRevealed = isRevealed
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.allowedScrollTypesMask = .all
        pan.delegate = context.coordinator
        context.coordinator.view = view
        view.pan = pan
        // Like Telegram's reveal-options rows, this row owns its recognizers.
        // The overlay includes the drawer so a drag starting on an action can close it.
        view.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: pan)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: GestureView, context: Context) {
        uiView.isRevealed = isRevealed
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ view: GestureView, coordinator: Coordinator) {
        if let pan = view.pan { pan.view?.removeGestureRecognizer(pan) }
        view.pan = nil
    }

    final class GestureView: UIView {
        var isRevealed = false
        var pan: UIPanGestureRecognizer?
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: SwipeRowGestureView
        weak var view: GestureView?
        init(_ parent: SwipeRowGestureView) { self.parent = parent }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view, !view.isHidden, view.window != nil else { return false }
            return view.bounds.contains(touch.location(in: view))
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: nil)
            return abs(velocity.x) > abs(velocity.y) && (parent.isRevealed || velocity.x < 0)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is ChatFolderPanGestureRecognizer
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // UIScrollView may recognize its pan first even for horizontal movement.
            // Let the directional row pan participate; vertical pans still fail above.
            !(otherGestureRecognizer is ChatFolderPanGestureRecognizer)
                && otherGestureRecognizer.view is UIScrollView && otherGestureRecognizer is UIPanGestureRecognizer
        }

        @objc func pan(_ recognizer: UIPanGestureRecognizer) {
            // Window coordinates stay fixed while the row moves under the finger.
            let translation = recognizer.translation(in: nil).x
            switch recognizer.state {
            case .began, .changed: parent.onChanged(translation)
            case .ended: parent.onEnded(translation, recognizer.velocity(in: nil).x)
            case .cancelled, .failed: parent.onCancelled()
            default: break
            }
        }

        @objc func tap(_ recognizer: UITapGestureRecognizer) {
            guard let view else { return }
            parent.onTap(recognizer.location(in: view).x)
        }
    }
}

struct Avatar: View {
    let name: String
    let group: Bool
    let size: CGFloat
    var photoPath: String? = nil
    var assetName: String? = nil
    /// TDLib chatPhoto.smallAnimation for Telegram animated profile photos.
    var animationPath: String? = nil
    var isCircular = false
    var cornerRadius: CGFloat = 5
    @State private var localPhoto: (path: String, image: UIImage)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var color: Color {
        let colors: [Color] = [Color(red: 0.40, green: 0.65, blue: 0.78), Color(red: 0.72, green: 0.57, blue: 0.77), Color(red: 0.80, green: 0.65, blue: 0.45), Color(red: 0.53, green: 0.72, blue: 0.58)]
        return colors[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % colors.count]
    }

    var body: some View {
        ZStack {
            // Keep the static chatPhoto as a poster/fallback under the looping MP4.
            // Asset avatars are explicit overrides (for example 伪装模式), so they must win
            // over a downloaded Telegram avatar.
            if let assetName {
                Image(assetName)
                    .resizable()
                    .scaledToFill()
            } else if let photo = localPhoto.flatMap({ $0.path == photoPath ? $0.image : nil })
                ?? ThumbnailCache.cached(path: photoPath, maxPixel: pixelSize) {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
            } else if group {
                RoundedRectangle(cornerRadius: cornerRadius).fill(color)
                    .overlay {
                        Image(systemName: "person.3.fill")
                            .font(.system(size: size * 0.42, weight: .medium))
                            .foregroundStyle(.white)
                    }
            } else {
                RoundedRectangle(cornerRadius: cornerRadius).fill(color)
                    .overlay {
                        Text(String(name.prefix(1)))
                            .font(.system(size: size * 0.42, weight: .medium))
                            .foregroundStyle(.white)
                    }
            }
            if let animationPath, !reduceMotion {
                LoopingVideoView(path: animationPath, loopLimit: 2)
            }
        }
        .frame(width: size, height: size)
        .clipShape(isCircular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius)))
        .accessibilityLabel(name)
        .task(id: photoPath) {
            guard let photoPath else {
                localPhoto = nil
                return
            }
            // Decoded once at display size off the main thread and shared by every row
            // that shows this avatar; reused cells draw it without a placeholder frame.
            let image = await ThumbnailCache.image(path: photoPath, maxPixel: pixelSize)
            guard !Task.isCancelled else { return }
            localPhoto = image.map { (photoPath, $0) }
        }
    }

    private var pixelSize: CGFloat { (size * UIScreen.main.scale).rounded(.up) }
}

struct EmptyState: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 14)).foregroundStyle(WeColors.secondary)
            .frame(maxWidth: .infinity).padding(.top, 80)
    }
}

/// DateFormatter is expensive to create; chat rows and history labels format on every
/// render, so each pattern gets one shared formatter (formatting is thread-safe).
enum WeChatDateFormat {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]
    static func string(_ date: Date, _ pattern: String) -> String {
        let formatter: DateFormatter = lock.withLock {
            if let formatter = formatters[pattern] { return formatter }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = pattern
            formatters[pattern] = formatter
            return formatter
        }
        return formatter.string(from: date)
    }
}

extension Date {
    var chatDateLabel: String { WeChatDateFormat.string(self, "EEEE HH:mm") }

    var weChatTime: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return WeChatDateFormat.string(self, "HH:mm") }
        if calendar.isDateInYesterday(self) { return WeChatDateFormat.string(self, "昨天 HH:mm") }
        return WeChatDateFormat.string(self, calendar.isDate(self, equalTo: .now, toGranularity: .year) ? "M月d日" : "yyyy/M/d")
    }
}

enum SendSound {
    private static let soundID: SystemSoundID = {
        guard let url = Bundle.main.url(forResource: "sendmsg", withExtension: "caf") else { return 0 }
        var id: SystemSoundID = 0
        AudioServicesCreateSystemSoundID(url as CFURL, &id)
        return id
    }()

    static func play() {
        guard soundID != 0 else { return }
        AudioServicesPlaySystemSound(soundID)
    }
}

/// Renders a QR code for a `tg://login?token=…` link using CoreImage.
struct QRCodeView: View {
    let text: String
    var label: String = "登录二维码"

    var body: some View {
        if let image = Self.make(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .accessibilityLabel(label)
        } else {
            Image(systemName: "qrcode")
                .resizable().scaledToFit()
                .foregroundStyle(WeColors.secondary)
        }
    }

    private static func make(_ text: String) -> UIImage? {
        guard !text.isEmpty, let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
