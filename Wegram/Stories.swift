import SwiftUI
import AVKit
import PhotosUI
import UniformTypeIdentifiers
import Combine

// Stories (动态/故事) for Wegram.
//
// WeChat has no 24-hour story feature, so the interaction model follows Telegram's
// StoryListController + StoryContainer: a horizontal story bar above the chat list, and a
// full-screen viewer with progress bars, tap/hold navigation and swipe-down to close.
// The visual chrome (bar, viewer header, reply field) uses Wegram's WeChat styling.

/// Dates come from updateStoryStealthMode, never from an optimistic local countdown.
struct StoryStealthModeState: Equatable {
    var activeUntil = 0
    var cooldownUntil = 0
    var pastPeriod: Int?
    var futurePeriod: Int?

    func isActive(at date: Date) -> Bool { activeUntil > Int(date.timeIntervalSince1970) }
    func isCoolingDown(at date: Date) -> Bool { cooldownUntil > Int(date.timeIntervalSince1970) }
}

/// Identifiable wrapper so a chat id can drive `.fullScreenCover(item:)`.
struct StoryViewerTarget: Identifiable {
    let chatID: Int64
    var id: Int64 { chatID }
}

/// Identifies one story: which chat posted it and its per-chat id.
struct StoryFullID: Hashable, Codable {
    let posterChatID: Int64
    let storyID: Int32
}

/// Basic information about a story (TDLib storyInfo).
struct StoryInfoItem: Identifiable, Hashable {
    let id: Int32
    let date: Date
    let isForCloseFriends: Bool
    let isLive: Bool
}

/// One chat's active stories (TDLib chatActiveStories).
struct StoryPosterItem: Identifiable, Hashable {
    let chatID: Int64
    var stories: [StoryInfoItem]
    var maxReadStoryID: Int32
    var order: Int64
    var canBeArchived: Bool

    var id: Int64 { chatID }
    var hasUnread: Bool { stories.contains { $0.id > maxReadStoryID } }
    var newestStoryID: Int32? { stories.last?.id }
}

enum StoryContentKind: Hashable { case photo, video, unsupported }

/// A full story (TDLib story) with the file ids the viewer needs.
struct StoryItem: Identifiable, Hashable {
    let id: Int32
    let posterChatID: Int64
    let date: Date
    let kind: StoryContentKind
    let fileID: Int64?
    let filePath: String?
    let thumbnailFileID: Int64?
    let thumbnailPath: String?
    let miniThumbnail: Data?
    let width: Int
    let height: Int
    let duration: Double
    let caption: String
    let canBeAddedToAlbum: Bool
    var albumIDs: [Int32]
    let canBeReplied: Bool
    let canBeForwarded: Bool
    let canBeDeleted: Bool
    let canBeEdited: Bool
    var isPostedToChatPage: Bool
    let canToggleIsPostedToChatPage: Bool
    let isVisibleOnlyForSelf: Bool
    var privacySettings: StoryPrivacy?
    let canSetPrivacySettings: Bool
    let canGetInteractions: Bool
    let hasExpiredViewers: Bool
    var isCloseFriends: Bool { privacySettings?.audience == .closeFriends }
    let canGetStatistics: Bool
    let viewCount: Int
    var isBeingPosted = false
    var suggestedReactions: [MessageReaction] = []
    var chosenReaction: MessageReaction?

    var requiresCaptureProtection: Bool { !canBeForwarded }

    var fullID: StoryFullID { StoryFullID(posterChatID: posterChatID, storyID: id) }

    func withReaction(_ reaction: MessageReaction?) -> StoryItem {
        var copy = self
        copy.chosenReaction = reaction
        return copy
    }

    static func parse(_ raw: [String: Any]) -> StoryItem? {
        let storyID = Int32(raw.int("id"))
        guard storyID != 0 else { return nil }
        let content = raw.object("content")
        var kind: StoryContentKind = .unsupported
        var fileID: Int64?
        var filePath: String?
        var thumbID: Int64?
        var thumbPath: String?
        var mini: Data?
        var width = 0, height = 0
        var duration = 0.0
        switch content.string("@type") {
        case "storyContentPhoto":
            let photo = content.object("photo")
            kind = .photo
            let sizes = photo.array("sizes").compactMap { $0 as? [String: Any] }
            if let largest = sizes.max(by: { ($0.int("width") * $0.int("height")) < ($1.int("width") * $1.int("height")) }) {
                let file = largest.object("photo")
                fileID = MessageItem.fileID(file)
                filePath = MessageItem.completedPath(file)
                width = largest.int("width"); height = largest.int("height")
            }
            mini = MessageItem.bytes(photo.object("minithumbnail").string("data"))
        case "storyContentVideo":
            let video = content.object("video")
            kind = .video
            fileID = MessageItem.fileID(video.object("video"))
            filePath = MessageItem.completedPath(video.object("video"))
            thumbID = MessageItem.fileID(video.object("thumbnail").object("file"))
            thumbPath = MessageItem.completedPath(video.object("thumbnail").object("file"))
            mini = MessageItem.bytes(video.object("minithumbnail").string("data"))
            width = video.int("width"); height = video.int("height")
            duration = video.double("duration")
        default:
            kind = .unsupported
        }
        let privacy = StoryPrivacy.parse(raw.object("privacy_settings"))
        return StoryItem(id: storyID, posterChatID: raw.int64("poster_chat_id"),
                         date: Date(timeIntervalSince1970: TimeInterval(raw.int("date"))),
                         kind: kind, fileID: fileID, filePath: filePath,
                         thumbnailFileID: thumbID, thumbnailPath: thumbPath, miniThumbnail: mini,
                         width: width, height: height, duration: duration,
                         caption: raw.object("caption").string("text"),
                         canBeAddedToAlbum: raw.bool("can_be_added_to_album"),
                         albumIDs: raw.array("album_ids").compactMap { ($0 as? NSNumber)?.int32Value },
                         canBeReplied: raw.bool("can_be_replied"),
                         canBeForwarded: raw.bool("can_be_forwarded"),
                         canBeDeleted: raw.bool("can_be_deleted"),
                         canBeEdited: raw.bool("can_be_edited"),
                         isPostedToChatPage: raw.bool("is_posted_to_chat_page"),
                         canToggleIsPostedToChatPage: raw.bool("can_toggle_is_posted_to_chat_page"),
                         isVisibleOnlyForSelf: raw.bool("is_visible_only_for_self"),
                         privacySettings: privacy,
                         canSetPrivacySettings: raw.bool("can_set_privacy_settings"),
                         canGetInteractions: raw.bool("can_get_interactions"),
                         hasExpiredViewers: raw.bool("has_expired_viewers"),
                         canGetStatistics: raw.bool("can_get_statistics"),
                         viewCount: raw.object("interaction_info").int("view_count"),
                         isBeingPosted: raw.bool("is_being_posted"),
                         suggestedReactions: raw.array("areas").compactMap { value in
                             guard let area = value as? [String: Any] else { return nil }
                             let type = area.object("type")
                             guard type.string("@type") == "storyAreaTypeSuggestedReaction" else { return nil }
                             return MessageReaction(tdlib: type.object("reaction_type"))
                         },
                         chosenReaction: MessageReaction(tdlib: raw.object("chosen_reaction_type")))
    }
}

/// The home top-bar story entry (Telegram's story button, WeChat-styled): a small stack of
/// the first two story posters' avatars — the first unread poster first, then the next one.
/// Renders nothing when there are no active stories.
struct StoryHeaderButton: View {
    @Bindable var store: TelegramStore
    let onOpen: (StoryPosterItem) -> Void

    /// Unread posters first (so the entry surfaces what the user hasn't seen yet), then the rest.
    private var ordered: [StoryPosterItem] {
        store.storyPosters.filter(\.hasUnread) + store.storyPosters.filter { !$0.hasUnread }
    }

    var body: some View {
        if let primary = ordered.first {
            let secondary = ordered.count > 1 ? ordered[1] : nil
            Button { onOpen(primary) } label: {
                ZStack(alignment: .topLeading) {
                    avatar(for: primary, size: 28, ring: primary.hasUnread, border: false)
                    if let secondary {
                        avatar(for: secondary, size: 20, ring: secondary.hasUnread, border: true)
                            .offset(x: 16, y: 14)
                    }
                }
                .frame(width: secondary == nil ? 28 : 36, height: 34, alignment: .topLeading)
                // Keep the circles clear of display corners, even in an edge-to-edge sidebar.
                .padding(.horizontal, 12)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("动态")
        }
    }

    @ViewBuilder
    private func avatar(for poster: StoryPosterItem, size: CGFloat, ring: Bool, border: Bool) -> some View {
        let stroke = border ? Color.white : (ring ? WeColors.green : Color.black.opacity(0.18))
        CachedLocalImage(path: store.avatarPath(for: poster.chatID), maxPixel: size * 3) {
            ZStack {
                WeColors.green.opacity(0.85)
                Text(String(store.storyAuthorName(for: poster.chatID).prefix(1)))
                    .font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(stroke, lineWidth: border ? 1.5 : (ring ? 2 : 1.5)))
    }
}

/// Full-screen story viewer (Telegram's StoryContainer).
struct StoryViewer: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var screenCaptured = StoryCaptureState.isCaptured
    @Bindable var store: TelegramStore
    let posters: [StoryPosterItem]
    @State private var currentStoryID: StoryFullID?
    @State private var deleteTarget: StoryFullID?
    @State private var confirmDelete = false
    @State private var deleteError: String?
    @State private var progress: Double = 0
    @State private var paused = false
    @State private var replyText = ""
    @State private var isSendingReply = false
    @State private var showReactionBar = false
    @State private var showMenu = false
    @State private var showStatistics = false
    @State private var showStealthMode = false
    @State private var showPrivacy = false
    @State private var showInteractions = false
    @State private var profileChangeError: String?
    @State private var confirmProfileRemoval = false
    private var profileSaving: Bool { currentStoryID.map { store.storyProfileSaving.contains($0) } ?? false }
    private var deleting: Bool { deleteTarget.map { store.storyDeleting.contains($0) } ?? false }
    private var captureObscured: Bool { scenePhase != .active || (item?.requiresCaptureProtection == true && screenCaptured) }
    private var playbackPaused: Bool { captureObscured || paused || showMenu || showStatistics || showStealthMode || showPrivacy || showInteractions || showReactionBar || confirmDelete || deleting || profileSaving || confirmProfileRemoval || profileChangeError != nil }
    private var ownsCurrent: Bool { item?.posterChatID == store.myUserID }
    @Environment(\.dismiss) private var dismiss
    @State private var ticker = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    init(store: TelegramStore, posters: [StoryPosterItem], startChatID: Int64, startStoryID: Int32? = nil) {
        self.store = store
        self.posters = posters
        #if DEBUG
        if store.isPreview, PreviewData.previewPage == "storyprotectedcapture" {
            _screenCaptured = State(initialValue: true)
        }
        #endif
        let poster = posters.first { $0.chatID == startChatID } ?? posters.first
        _currentStoryID = State(initialValue: poster.flatMap { poster in
            (poster.stories.first { $0.id == startStoryID } ?? poster.stories.first).map { StoryFullID(posterChatID: poster.chatID, storyID: $0.id) }
        })
    }

    private var originalOrder: [StoryFullID] {
        posters.flatMap { poster in poster.stories.map { StoryFullID(posterChatID: poster.chatID, storyID: $0.id) } }
    }
    private var availableOrder: [StoryFullID] { originalOrder.filter { !store.deletedStoryIDs.contains($0) } }
    private var poster: StoryPosterItem? {
        guard let currentStoryID, !store.deletedStoryIDs.contains(currentStoryID),
              var poster = posters.first(where: { $0.chatID == currentStoryID.posterChatID }) else { return nil }
        let chatID = poster.chatID
        poster.stories.removeAll { store.deletedStoryIDs.contains(StoryFullID(posterChatID: chatID, storyID: $0.id)) }
        return poster
    }
    private var storyIndex: Int { poster?.stories.firstIndex { $0.id == currentStoryID?.storyID } ?? 0 }
    private var storyInfo: StoryInfoItem? { poster?.stories.first { $0.id == currentStoryID?.storyID } }
    private var item: StoryItem? {
        guard let poster, let storyInfo else { return nil }
        return store.storyItems[StoryFullID(posterChatID: poster.chatID, storyID: storyInfo.id)]
    }
    private var duration: Double {
        #if DEBUG
        let previewDuration = UserDefaults.standard.double(forKey: "WegramPreviewStoryDuration")
        if store.isPreview, previewDuration > 0 { return previewDuration }
        #endif
        if let item, item.kind == .video, item.duration > 0 { return item.duration }
        return 5
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    progressBars
                    header
                    Spacer(minLength: 0)
                }
                .frame(height: 150)
                .background(
                    LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.0)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top)
                )
                Spacer(minLength: 0)
                controls
                    .disabled(deleting || profileSaving)
                    .background(
                        LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.55)],
                                       startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea(edges: .bottom)
                    )
            }
        }
        .accessibilityHidden(captureObscured)
        .overlay {
            if captureObscured {
                ZStack {
                    Color.black.ignoresSafeArea()
                    Label("动态内容已隐藏", systemImage: "lock.fill")
                        .font(.system(size: 15)).foregroundStyle(.white)
                    if scenePhase == .active {
                        VStack {
                            HStack {
                                Button { dismiss() } label: {
                                    Image(systemName: "xmark").font(.system(size: 20)).frame(width: 44, height: 44)
                                }.accessibilityLabel("关闭动态")
                                Spacer()
                            }
                            Spacer()
                        }.foregroundStyle(.white).padding(.horizontal, 12)
                    }
                }
            }
        }
        .privacySensitive()
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            screenCaptured = StoryCaptureState.isCaptured
        }
        .statusBarHidden()
        .onAppear { beginCurrent() }
        .onDisappear { closeCurrent() }
        .onReceive(ticker) { _ in advanceIfNeeded() }
        .onChange(of: store.deletedStoryIDs) { _, deleted in
            guard let currentStoryID, deleted.contains(currentStoryID) else { return }
            let replacement = StoryPlaybackOrder.replacement(for: currentStoryID, order: originalOrder, deleted: deleted)
            closeCurrent()
            self.currentStoryID = replacement
            showMenu = false; showStatistics = false; showStealthMode = false; showPrivacy = false; showInteractions = false
            confirmDelete = false; deleteError = nil; confirmProfileRemoval = false; profileChangeError = nil
            replyText = ""; showReactionBar = false
            if replacement == nil { dismiss() } else { beginCurrent() }
        }
        .interactiveDismissDisabled(deleting || profileSaving || store.storyStealthModeActivating)
        .confirmationDialog("", isPresented: $showMenu, titleVisibility: .hidden) {
            Button("隐身模式") { showStealthMode = true }
            if item?.canGetStatistics == true {
                Button("查看统计") { showStatistics = true }
            }
            if ownsCurrent, item?.canSetPrivacySettings == true, item?.privacySettings != nil {
                Button("谁可以看") { showPrivacy = true }
            }
            if let item, item.canToggleIsPostedToChatPage {
                Button(item.isPostedToChatPage ? "从个人主页移除" : "保留在个人主页") {
                    if item.isPostedToChatPage { confirmProfileRemoval = true }
                    else { changeProfileVisibility(false) }
                }
            }
            if item?.canBeDeleted == true {
                Button("删除动态", role: .destructive) {
                    deleteTarget = currentStoryID; deleteError = nil; confirmDelete = true
                }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("从个人主页移除？", isPresented: $confirmProfileRemoval) {
            Button("取消", role: .cancel) {}
            Button("移除") { changeProfileVisibility(true) }
        } message: { Text("动态过期后将只保留在归档中。尚未过期的动态仍可按原可见范围查看。") }
        .alert("设置失败", isPresented: Binding(get: { profileChangeError != nil }, set: { if !$0 { profileChangeError = nil } })) {
            Button("好", role: .cancel) { profileChangeError = nil }
        } message: { Text(profileChangeError ?? "请稍后重试") }
        .alert(deleteError == nil ? "删除这条动态？" : "删除失败", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) { deleteError = nil }
            Button(deleteError == nil ? "删除" : "重试", role: .destructive) { deleteCurrent() }
        } message: { Text(deleteError ?? "删除后，其他人将无法再查看这条动态。此操作无法撤回。") }
        .sheet(isPresented: $showStealthMode) {
            StoryStealthModeSheet(store: store)
        }
        .sheet(isPresented: $showPrivacy) {
            if let item, let privacy = item.privacySettings {
                StoryAudienceSheet(store: store, initial: privacy, storyID: item.fullID)
            }
        }
        .sheet(isPresented: $showInteractions) {
            if let item { NavigationStack { StoryInteractionsView(store: store, storyID: item.fullID) } }
        }
        .sheet(isPresented: $showStatistics) {
            NavigationStack {
                StoryStatisticsView(store: store, chatID: poster?.chatID ?? 0,
                                    storyID: Int(storyInfo?.id ?? 0), date: storyInfo?.date)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let item {
            GeometryReader { geo in
                Group {
                    switch item.kind {
                    case .photo:
                        if let path = store.localPath(for: item.fileID, fallback: item.filePath) {
                            if !item.requiresCaptureProtection {
                                StoryPhotoView(path: path).id(path)
                            } else {
                                StoryProtectedMedia(url: URL(fileURLWithPath: path), isVideo: false,
                                                    paused: playbackPaused, obscured: captureObscured).id(item.fullID)
                            }
                        } else {
                            loadingView
                        }
                    case .video:
                        if let path = store.localPath(for: item.fileID, fallback: item.filePath) {
                            if !item.requiresCaptureProtection {
                                StoryVideoPlayer(url: URL(fileURLWithPath: path), paused: playbackPaused).id(item.fullID)
                            } else {
                                StoryProtectedMedia(url: URL(fileURLWithPath: path), isVideo: true,
                                                    paused: playbackPaused, obscured: captureObscured).id(item.fullID)
                            }
                        } else {
                            loadingView
                        }
                    case .unsupported:
                        Text("当前版本暂不支持查看此动态")
                            .font(.system(size: 15)).foregroundStyle(.white)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .ignoresSafeArea()
            .overlay { tapZones }
            .onAppear { download(item) }
        } else {
            ProgressView().tint(.white)
        }
    }

    private var loadingView: some View {
        VStack(spacing: 10) {
            ProgressView().tint(.white)
            Text("正在加载…").font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
        }
    }

    private var tapZones: some View {
        HStack(spacing: 0) {
            Color.clear.contentShape(Rectangle()).onTapGesture { previous() }
            Color.clear.contentShape(Rectangle()).onTapGesture { next() }
        }
        .allowsHitTesting(!deleting && !confirmDelete)
        .onLongPressGesture(minimumDuration: 0.25) { paused = true } onPressingChanged: { pressing in
            if !pressing { paused = false }
        }
    }

    private var progressBars: some View {
        HStack(spacing: 4) {
            if let poster {
                ForEach(Array(poster.stories.enumerated()), id: \.element.id) { index, _ in
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.3))
                            Capsule().fill(.white)
                                .frame(width: geo.size.width * fillFraction(for: index))
                        }
                    }
                    .frame(height: 3)
                }
            }
        }
        .padding(.horizontal, 8).padding(.top, 8)
    }

    private func fillFraction(for index: Int) -> Double {
        if index < storyIndex { return 1 }
        if index > storyIndex { return 0 }
        return progress
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let poster, let path = store.avatarPath(for: poster.chatID) {
                // The viewer header redraws on every progress tick; decode once.
                CachedLocalImage(path: path, maxPixel: 102) { Color.white.opacity(0.2) }
                    .frame(width: 34, height: 34).clipShape(Circle())
            } else if let poster {
                ZStack {
                    WeColors.green
                    Text(String(store.storyAuthorName(for: poster.chatID).prefix(1)))
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(width: 34, height: 34).clipShape(Circle())
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(poster.map { store.storyAuthorName(for: $0.chatID) } ?? "")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                if let storyInfo {
                    Text(storyInfo.date.weChatTime).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
                }
            }
            Spacer()
            if item != nil {
                Button { showMenu = true } label: {
                    Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 44, height: 44)
                }
                .accessibilityLabel("更多")
            }
            if deleting || profileSaving { ProgressView().tint(.white).accessibilityLabel(deleting ? "正在删除动态" : "正在更新主页设置") }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 40, height: 40)
            }
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 12).padding(.top, 6)
        .disabled(deleting || profileSaving)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if let item, store.canReadStoryInteractions(item.fullID) {
                Button { showInteractions = true } label: {
                    Label(ownsCurrent ? "观看与回应 · \(item.viewCount)" : "回应与转发",
                          systemImage: ownsCurrent ? "eye" : "heart")
                        .font(.system(size: 14)).foregroundStyle(.white)
                        .frame(minHeight: 44)
                }
            }
            if let caption = item?.caption, !caption.isEmpty {
                Text(caption).font(.system(size: 15)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            if showReactionBar {
                reactionBar
            }
            if item?.canBeReplied == true {
                HStack(spacing: 8) {
                    TextField("回复…", text: $replyText, prompt: Text("回复…").foregroundColor(.white.opacity(0.7)))
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.white.opacity(0.16), in: Capsule())
                        .foregroundStyle(.white)
                    Image(systemName: "heart").font(.system(size: 20)).foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            store.setStoryReaction(posterChatID: poster?.chatID ?? 0, storyID: storyInfo?.id ?? 0,
                                                   reaction: storyInfo == nil ? nil : .emoji("❤"))
                        }
                        .onLongPressGesture(minimumDuration: 0.3) { showReactionBar = true }
                        .accessibilityLabel("喜欢")
                        .accessibilityAddTraits(.isButton)
                    Button {
                        let draft = replyText
                        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty, let poster, storyInfo != nil else { return }
                        isSendingReply = true
                        store.sendText(text, to: poster.chatID, replyingTo: nil) { sent in
                            isSendingReply = false
                            guard sent else { return }
                            if replyText == draft { replyText = "" }
                            store.showToast("已回复动态")
                        }
                    } label: {
                        Text("发送").font(.system(size: 15, weight: .medium))
                            .foregroundStyle(isSendingReply || replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                             ? .white.opacity(0.5) : WeColors.green)
                    }
                    .disabled(isSendingReply || replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 14)
    }

    private var reactionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(store.storyReactions, id: \.reaction) { option in
                    Button {
                        store.setStoryReaction(posterChatID: poster?.chatID ?? 0,
                                               storyID: storyInfo?.id ?? 0, reaction: option.reaction)
                        showReactionBar = false
                    } label: {
                        Text(option.reaction.fallback).font(.system(size: 26))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: Playback

    private func beginCurrent() {
        guard let poster, let storyInfo else { return }
        progress = 0
        if let index = store.storyPosters.firstIndex(where: { $0.chatID == poster.chatID }) {
            store.storyPosters[index].maxReadStoryID = max(store.storyPosters[index].maxReadStoryID, storyInfo.id)
        }
        store.openStory(posterChatID: poster.chatID, storyID: storyInfo.id)
        store.loadStory(posterChatID: poster.chatID, storyID: storyInfo.id)
        store.loadStoryReactions()
    }

    private func closeCurrent() {
        guard let currentStoryID else { return }
        store.closeStory(posterChatID: currentStoryID.posterChatID, storyID: currentStoryID.storyID)
    }

    private func download(_ item: StoryItem) {
        if let fileID = item.fileID, store.localPath(for: fileID, fallback: item.filePath) == nil {
            store.downloadFile(fileID)
        }
        if let thumbID = item.thumbnailFileID, store.localPath(for: thumbID, fallback: item.thumbnailPath) == nil {
            store.downloadFile(thumbID)
        }
    }

    private func advanceIfNeeded() {
        guard !playbackPaused, item != nil else { return }
        progress += 0.05 / duration
        if progress >= 1 { next() }
    }

    private func changeProfileVisibility(_ wasPosted: Bool) {
        guard let item, item.isPostedToChatPage == wasPosted else { return }
        store.setStoryPostedToProfile(item.fullID, posted: !wasPosted) { message in
            if let message { profileChangeError = message }
            else { store.showToast(wasPosted ? "已从个人主页移除" : "已保留在个人主页") }
        }
    }

    private func deleteCurrent() {
        guard let target = deleteTarget else { return }
        store.deleteStory(posterChatID: target.posterChatID, storyID: target.storyID) { message in
            if let message {
                deleteError = message; confirmDelete = true
            } else {
                store.showToast("动态已删除")
            }
        }
    }

    private func move(to key: StoryFullID) {
        closeCurrent()
        currentStoryID = key; replyText = ""; showReactionBar = false
        beginCurrent()
    }
    private func next() {
        guard !deleting, !profileSaving, !confirmDelete else { return }
        guard let currentStoryID, let index = availableOrder.firstIndex(of: currentStoryID),
              index + 1 < availableOrder.count else { dismiss(); return }
        move(to: availableOrder[index + 1])
    }
    private func previous() {
        guard !deleting, !profileSaving, !confirmDelete else { return }
        guard let currentStoryID, let index = availableOrder.firstIndex(of: currentStoryID), index > 0 else {
            progress = 0; return
        }
        move(to: availableOrder[index - 1])
    }

}

/// Preserve the image across progress ticks instead of decoding it on every frame.
private struct StoryPhotoView: View {
    let path: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else { ProgressView().tint(.white) }
        }
        .task(id: path) {
            image = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: path)?.preparingForDisplay() }.value
        }
    }
}

/// Minimal AVPlayer wrapper that mirrors the viewer's paused state.
private struct StoryVideoPlayer: View {
    let url: URL
    let paused: Bool
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear {
                let newPlayer = AVPlayer(url: url)
                player = newPlayer
                if !paused { newPlayer.play() }
            }
            .onDisappear { player?.pause() }
            .onChange(of: paused) { _, isPaused in
                if isPaused { player?.pause() } else { player?.play() }
            }
    }
}

/// Stories and chat attachments share Telegram-style media selection and editing.
/// Recovery keeps the original media and non-destructive edits, not a flattened export.
struct StoryUploadDraft {
    let media: TelegramMediaDraft
    let privacy: StoryPrivacy
    let options: StoryPostOptions

    func retained(in directory: URL) throws -> Self {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = media.url
        let target = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(source.pathExtension)
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: source, to: target)
        var copy = TelegramMediaDraft(url: target, isVideo: media.isVideo)
        copy.photo = media.photo; copy.video = media.video
        copy.muted = media.muted; copy.caption = media.caption
        return Self(media: copy, privacy: privacy, options: options)
    }

    func removeMedia() { StoryDraftRecovery.removeMedia(media.url) }
}

struct FailedStoryDraft: Identifiable {
    let id: StoryFullID
    let draft: StoryUploadDraft
    let message: String
    let date: Date
    var requiresPublicationCheck = false
    var replacesDraftID: StoryFullID? = nil
    var exportedMediaURL: URL? = nil
    var editorSessionID: UUID? = nil
    var editorSourceMediaID: UUID? = nil
    var isEditorDraft: Bool { editorSessionID != nil }
}

struct StoryEditorSnapshot: Equatable {
    let chatID: Int64
    let media: TelegramMediaDraft
    let privacy: StoryPrivacy
    let options: StoryPostOptions
    var upload: StoryUploadDraft { StoryUploadDraft(media: media, privacy: privacy, options: options) }
}

/// Coalesces edits and owns a single disk write at a time. Flushing waits for the newest
/// snapshot, so a close or publish action cannot race an older automatic save.
@MainActor final class StoryEditorDraftSession: ObservableObject {
    @Published private(set) var saving = false
    @Published private(set) var error: String?
    @Published private(set) var savedDate: Date?
    @Published private(set) var hasPendingChanges = false
    @Published private(set) var invalidated = false
    private weak var store: TelegramStore?
    private var accountID: Int64 = 0
    private var session = UUID()
    private var editorID = UUID()
    private var configured = false
    private var record: FailedStoryDraft?
    private var replacing: FailedStoryDraft?
    private var latest: StoryEditorSnapshot?
    private var committed: StoryEditorSnapshot?
    private var debounce: Task<Void, Never>?
    private var waiters: [(StoryFullID?, String?) -> Void] = []
    private var sessionObservation: StoreObservation?
    private var recoveryObservation: StoreObservation?
    private var publishing = false
    private var discarded = false
    private var discarding = false
    private var discardCompletion: ((Bool) -> Void)?
    private var ending = false
    private var temporaryDirectory: URL?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    func configure(store: TelegramStore, recovered: FailedStoryDraft?) {
        guard !configured else { return }
        configured = true; self.store = store; accountID = store.myUserID; session = store.storyEditorSessionToken()
        if let recovered, recovered.isEditorDraft {
            record = recovered; editorID = recovered.editorSessionID ?? editorID; savedDate = recovered.date
        } else { replacing = recovered }
        if store.stage != .ready { invalidate() }
        // An account switch or sign-out invalidates the draft.
        sessionObservation = StoreObservation(track: { [weak store] in
            _ = store?.myUserID; _ = store?.stage
        }) { [weak self] in
            guard let self, let store = self.store else { return }
            if store.myUserID != self.accountID || store.stage != .ready { self.invalidate() }
        }
        // Each finished recovery pass lets pending edits save.
        recoveryObservation = StoreObservation(track: { [weak store] in
            _ = store?.storyDraftRecoveryLoading
        }) { [weak self] in
            guard let self, let store = self.store, !store.storyDraftRecoveryLoading,
                  store.storyDraftRecoveryError == nil else { return }
            self.schedule()
        }
        store.restoreStoryDrafts()
    }

    func changed(_ snapshot: StoryEditorSnapshot?) {
        guard configured, !invalidated, !discarded, !discarding, !publishing, !ending else { return }
        latest = snapshot
        hasPendingChanges = latest != committed
        schedule()
    }

    func retry() { guard !publishing, !discarding, !invalidated else { return }; error = nil; drain() }

    func flush(_ snapshot: StoryEditorSnapshot?) async -> (StoryFullID?, String?) {
        await withCheckedContinuation { continuation in
            guard configured, !invalidated, !discarded, !discarding else {
                continuation.resume(returning: (nil, "草稿会话已结束，请重新打开编辑器")); return
            }
            latest = snapshot
            hasPendingChanges = latest != committed
            debounce?.cancel(); debounce = nil
            waiters.append { continuation.resume(returning: ($0, $1)) }
            drain()
        }
    }

    func suspendForPublishing() { publishing = true; debounce?.cancel(); debounce = nil }
    func resumeAfterPublicationFailure() { publishing = false; if !invalidated { schedule() } }

    func discard(completion: @escaping (Bool) -> Void) {
        guard !invalidated, !publishing, !discarding else { completion(false); return }
        discarding = true; discardCompletion = completion
        debounce?.cancel(); debounce = nil
        if !saving { performDiscard() }
    }

    func flushInBackground(_ snapshot: StoryEditorSnapshot?) {
        guard configured, !invalidated, !publishing, !discarding, !discarded else { return }
        latest = snapshot; debounce?.cancel(); debounce = nil
        hasPendingChanges = latest != committed
        if latest != committed, backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Save story editing draft") { [weak self] in
                Task { @MainActor in self?.endBackgroundTask() }
            }
        }
        drain()
    }

    func end(directory: URL) {
        temporaryDirectory = directory; ending = true; debounce?.cancel(); debounce = nil
        if publishing || discarded || invalidated { cleanupTemporaryDirectory() }
        else { drain() }
    }

    private func schedule() {
        debounce?.cancel(); debounce = nil
        guard latest != committed, !saving, !publishing, !discarding, !invalidated, !ending else { return }
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            self?.debounce = nil; self?.drain()
        }
    }

    private func drain() {
        guard !saving, !invalidated, !discarded else { return }
        if discarding { performDiscard(); return }
        guard let snapshot = latest, snapshot != committed else {
            completeWaiters(id: record?.id ?? replacing?.id, message: nil)
            endBackgroundTask()
            if ending { cleanupTemporaryDirectory() }
            return
        }
        guard let store else { fail("草稿会话已结束"); return }
        saving = true; error = nil
        store.saveStoryEditorDraft(editorID: editorID, accountID: accountID, session: session,
            chatID: snapshot.chatID, source: snapshot.upload, previous: record, replacing: replacing) { item, message in
            self.saving = false
            if self.invalidated { self.completeWaiters(id: nil, message: "登录状态已变化"); self.endBackgroundTask(); return }
            if let item {
                self.record = item; self.replacing = nil; self.committed = snapshot; self.savedDate = item.date
                self.hasPendingChanges = self.latest != self.committed
            } else {
                self.fail(message ?? "无法保存草稿，请重试")
            }
            if self.discarding { self.performDiscard(); return }
            guard item != nil else { return }
            if self.latest == self.committed {
                self.completeWaiters(id: item?.id, message: nil)
                self.endBackgroundTask()
                if self.ending { self.cleanupTemporaryDirectory() }
            } else if !self.waiters.isEmpty || self.ending || self.backgroundTask != .invalid {
                self.drain()
            } else { self.schedule() }
        }
    }

    private func performDiscard() {
        guard !saving else { return }
        guard let id = record?.id ?? replacing?.id else { finishDiscard(true); return }
        guard let store else { finishDiscard(false); return }
        saving = true
        store.discardFailedStory(id) { success in self.saving = false; self.finishDiscard(success) }
    }

    private func finishDiscard(_ success: Bool) {
        discarded = success; discarding = false
        if !success { error = "无法放弃本地草稿，内容仍保留，请稍后重试" }
        let completion = discardCompletion; discardCompletion = nil
        completeWaiters(id: nil, message: success ? "草稿已放弃" : error)
        endBackgroundTask()
        if success { latest = nil; committed = nil; hasPendingChanges = false; record = nil; replacing = nil; cleanupTemporaryDirectory() }
        completion?(success)
    }

    private func fail(_ message: String) {
        error = message; completeWaiters(id: nil, message: message); endBackgroundTask()
    }
    private func completeWaiters(id: StoryFullID?, message: String?) {
        let callbacks = waiters; waiters.removeAll()
        for callback in callbacks { callback(id, message) }
    }
    private func invalidate() {
        invalidated = true; debounce?.cancel(); debounce = nil
        completeWaiters(id: nil, message: "登录状态已变化，请重新打开编辑器")
        if let completion = discardCompletion { discardCompletion = nil; completion(false) }
        if !saving { endBackgroundTask() }
    }
    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid
    }
    private func cleanupTemporaryDirectory() {
        if let temporaryDirectory { StoryDraftRecovery.cleanEditorTemporaryDirectory(temporaryDirectory); self.temporaryDirectory = nil }
    }
}

/// Listed by getChatsToPostStories; availability still needs canPostStory immediately before posting.
struct StoryPostingIdentity: Identifiable {
    let id: Int64
    let title: String
    let isChannel: Bool
}

/// Metadata stores only a filename: iOS container paths may change after an app update.
private struct StoredStoryDraft: Codable {
    var version = 1
    // A channel's negative chat ID is the publishing identity, never the logged-in owner.
    let ownerAccountID: Int64?
    let id: StoryFullID
    let mediaFile: String
    let isVideo: Bool
    let photo: MediaPhotoEdits
    let video: MediaVideoRange
    let muted: Bool
    let caption: String
    let privacy: StoryPrivacy
    let options: StoryPostOptions
    let message: String
    let date: Date
    let requiresPublicationCheck: Bool
    let replacesDraftID: StoryFullID?
    let exportFile: String?
    let exportLeaseID: UUID?
    let editorSessionID: UUID?
    let editorSourceMediaID: UUID?

    init(_ item: FailedStoryDraft, ownerAccountID: Int64) {
        self.ownerAccountID = ownerAccountID
        id = item.id; mediaFile = item.draft.media.url.lastPathComponent
        isVideo = item.draft.media.isVideo
        photo = item.draft.media.photo; video = item.draft.media.video
        muted = item.draft.media.muted; caption = item.draft.media.caption
        privacy = item.draft.privacy; options = item.draft.options
        message = item.message; date = item.date
        requiresPublicationCheck = item.requiresPublicationCheck
        replacesDraftID = item.replacesDraftID
        exportFile = item.exportedMediaURL?.lastPathComponent
        exportLeaseID = item.exportedMediaURL.flatMap { StoryExportRecovery.leaseID(for: $0, accountID: ownerAccountID) }
        editorSessionID = item.editorSessionID; editorSourceMediaID = item.editorSourceMediaID
    }

    func restored(in directory: URL, accountID: Int64) throws -> FailedStoryDraft {
        guard version == 1, (ownerAccountID ?? id.posterChatID) == accountID,
              id.posterChatID != 0, id.storyID != 0,
              !mediaFile.isEmpty, mediaFile != ".", mediaFile != "..",
              URL(fileURLWithPath: mediaFile).lastPathComponent == mediaFile,
              (editorSessionID != nil || privacy.isValid), privacy.userIDs.allSatisfy({ $0 > 0 }),
              options.validationError(isPremium: true) == nil else { throw CocoaError(.fileReadCorruptFile) }
        if editorSessionID != nil {
            guard id.storyID < 0, !requiresPublicationCheck, exportFile == nil else { throw CocoaError(.fileReadCorruptFile) }
        }
        if let replacesDraftID {
            guard replacesDraftID.posterChatID == id.posterChatID, replacesDraftID.storyID != 0,
                  replacesDraftID != id else { throw CocoaError(.fileReadCorruptFile) }
        }
        if let exportFile {
            guard !exportFile.isEmpty, exportFile != ".", exportFile != "..",
                  URL(fileURLWithPath: exportFile).lastPathComponent == exportFile else { throw CocoaError(.fileReadCorruptFile) }
        }
        var media = TelegramMediaDraft(url: directory.appendingPathComponent(mediaFile), isVideo: isVideo)
        media.photo = photo; media.video = video; media.muted = muted; media.caption = caption
        return FailedStoryDraft(id: id, draft: StoryUploadDraft(media: media, privacy: StoryPrivacy(privacy.audience, userIDs: privacy.userIDs), options: options),
                                message: message, date: date, requiresPublicationCheck: requiresPublicationCheck,
                                replacesDraftID: replacesDraftID,
                                exportedMediaURL: exportFile.map {
                                    if let exportLeaseID {
                                        return StoryExportRecovery.directory(accountID: accountID, leaseID: exportLeaseID).appendingPathComponent($0)
                                    }
                                    return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                                        .appendingPathComponent("Outgoing", isDirectory: true).appendingPathComponent($0)
                                }, editorSessionID: editorSessionID, editorSourceMediaID: editorSourceMediaID)
    }
}

/// A serial file queue preserves save/delete/logout ordering without blocking story playback.
enum StoryDraftRecovery {
    fileprivate static let queue = DispatchQueue(label: "wegram.story-draft-recovery", qos: .utility)
    private static var accountSessions: [Int64: UUID] = [:]

    static func registerSession(accountID: Int64, session: UUID) {
        guard accountID > 0 else { return }
        queue.async { accountSessions[accountID] = session }
    }
    static func endSession(accountID: Int64, session: UUID) {
        queue.async { if accountSessions[accountID] == session { accountSessions[accountID] = nil } }
    }
    fileprivate static func sessionIsCurrent(accountID: Int64, session: UUID?) -> Bool {
        session.map { accountSessions[accountID] == $0 } ?? true
    }

    struct LoadedDrafts {
        let drafts: [FailedStoryDraft]
        let unreadableCount: Int
        var cleanupFailureCount = 0
        var reclaimedExportCount = 0
        var exportCleanupFailureCount = 0
        var protectedExportIDs = Set<UUID>()
    }

    /// Called from media preparation, never from the main thread. Serialize with logout/deletion.
    static func prepare(_ source: StoryUploadDraft, id: StoryFullID, replacing: StoryFullID?,
                        replacingDraft: FailedStoryDraft? = nil, in directory: URL, session: UUID? = nil) throws -> FailedStoryDraft {
        try queue.sync {
            try Task.checkCancellation()
            guard sessionIsCurrent(accountID: Int64(directory.lastPathComponent) ?? 0, session: session) else { throw CocoaError(.fileNoSuchFile) }
            let retained = try source.retained(in: directory)
            let item = FailedStoryDraft(id: id, draft: retained, message: "上次提交的发布结果尚未确认，请先核对我的动态。",
                                       date: Date(), requiresPublicationCheck: true, replacesDraftID: replacing)
            do {
                try writeInitial(item, in: directory)
                // Before any request can be sent, retire the editor-only classification.
                // Even if deleting this old copy later fails, a restart must require checking
                // the publication result rather than offer it as a never-submitted draft.
                if let previous = replacingDraft {
                    let uncertain = FailedStoryDraft(id: previous.id, draft: previous.draft,
                        message: "上次提交的发布结果尚未确认，请先核对原发布身份的动态。", date: previous.date,
                        requiresPublicationCheck: true, replacesDraftID: previous.replacesDraftID,
                        exportedMediaURL: previous.exportedMediaURL)
                    try writeInitial(uncertain, in: directory)
                }
                try Task.checkCancellation()
                return item
            } catch {
                try? FileManager.default.removeItem(at: metadataURL(for: retained.media.url))
                try? FileManager.default.removeItem(at: retained.media.url)
                throw error
            }
        }
    }

    static func recordExport(_ item: FailedStoryDraft, url: URL, in directory: URL, session: UUID? = nil) throws {
        try queue.sync {
            try Task.checkCancellation()
            guard sessionIsCurrent(accountID: Int64(directory.lastPathComponent) ?? 0, session: session) else { throw CocoaError(.fileNoSuchFile) }
            var item = item
            item.exportedMediaURL = url
            try writeInitial(item, in: directory)
        }
    }

    static func directory(accountID: Int64) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StoryRecovery/v1", isDirectory: true)
            .appendingPathComponent(String(accountID), isDirectory: true)
    }

    static func writeInitial(_ item: FailedStoryDraft, in directory: URL) throws {
        // A delayed upload/save callback must not recreate a discarded recovery record.
        guard !FileManager.default.fileExists(atPath: discardedURL(for: item.draft.media.url).path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var directory = directory
        var resources = URLResourceValues(); resources.isExcludedFromBackup = true
        try directory.setResourceValues(resources)
        if FileManager.default.fileExists(atPath: item.draft.media.url.path) {
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                 ofItemAtPath: item.draft.media.url.path)
        }
        guard let ownerAccountID = Int64(directory.lastPathComponent), ownerAccountID > 0 else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let data = try JSONEncoder().encode(StoredStoryDraft(item, ownerAccountID: ownerAccountID))
        try data.write(to: metadataURL(for: item.draft.media.url),
                       options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func save(_ item: FailedStoryDraft, in directory: URL, session: UUID? = nil, completion: @escaping (Error?) -> Void) {
        queue.async {
            do {
                guard sessionIsCurrent(accountID: Int64(directory.lastPathComponent) ?? 0, session: session) else { throw CocoaError(.fileNoSuchFile) }
                try writeInitial(item, in: directory)
                DispatchQueue.main.async { completion(nil) }
            } catch {
                DispatchQueue.main.async { completion(error) }
            }
        }
    }

    /// One write per editor is in flight. Reuse the retained original for metadata-only
    /// changes; a replacement media file is committed before the previous one is discarded.
    static func saveEditor(_ source: StoryUploadDraft, id: StoryFullID, editorID: UUID,
                           previous: FailedStoryDraft?, replacing: FailedStoryDraft?, in directory: URL,
                           session: UUID? = nil,
                           completion: @escaping (FailedStoryDraft?, String?, Error?) -> Void) {
        queue.async {
            var copied: URL?
            do {
                guard sessionIsCurrent(accountID: Int64(directory.lastPathComponent) ?? 0, session: session) else { throw CocoaError(.fileNoSuchFile) }
                let retained: StoryUploadDraft
                if let previous, previous.editorSessionID == editorID,
                   FileManager.default.fileExists(atPath: previous.draft.media.url.path),
                   previous.editorSourceMediaID == source.media.id || previous.draft.media.url == source.media.url {
                    var media = TelegramMediaDraft(url: previous.draft.media.url, isVideo: source.media.isVideo)
                    media.photo = source.media.photo; media.video = source.media.video
                    media.muted = source.media.muted; media.caption = source.media.caption
                    retained = StoryUploadDraft(media: media, privacy: source.privacy, options: source.options)
                } else {
                    retained = try source.retained(in: directory)
                    copied = retained.media.url
                }
                let parent = previous?.replacesDraftID ?? replacing?.id
                let item = FailedStoryDraft(id: id, draft: retained, message: "未发布 · 已保存编辑草稿", date: Date(),
                    replacesDraftID: parent?.posterChatID == id.posterChatID ? parent : nil,
                    editorSessionID: editorID, editorSourceMediaID: source.media.id)
                try writeInitial(item, in: directory)
                copied = nil
                var warnings: [String] = []
                var removed = Set<URL>()
                for old in [previous, replacing].compactMap({ $0 }) where old.draft.media.url != item.draft.media.url {
                    guard removed.insert(old.draft.media.url).inserted else { continue }
                    let outcome = discardOnQueue(old.draft.media.url)
                    if let error = outcome.1 { warnings.append(error.localizedDescription) }
                }
                let warning = warnings.isEmpty ? nil : "草稿已保存，部分旧素材尚未清理：" + warnings.joined(separator: "；")
                DispatchQueue.main.async { completion(item, warning, nil) }
            } catch {
                if let copied {
                    try? removeFileIfPresent(metadataURL(for: copied))
                    try? removeFileIfPresent(copied)
                }
                DispatchQueue.main.async { completion(nil, nil, error) }
            }
        }
    }

    /// Enqueued after editor saves, so dismissing a view cannot remove a copy source early.
    static func cleanEditorTemporaryDirectory(_ directory: URL) {
        guard directory.lastPathComponent.hasPrefix("media-editor-"),
              directory.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL else { return }
        queue.async { try? FileManager.default.removeItem(at: directory) }
    }

    static func load(accountID: Int64, session: UUID? = nil, completion: @escaping (Result<LoadedDrafts, Error>) -> Void) {
        queue.async {
            do {
                if let session { accountSessions[accountID] = session }
                let directory = directory(accountID: accountID)
                var files: [URL] = []
                do {
                    files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                } catch {
                    guard isMissingFile(error) else { throw error }
                    files = []
                }
                var drafts: [FailedStoryDraft] = []
                var unreadableCount = 0
                var cleanupFailureCount = 0
                // Keep the small marker until logout: it also rejects late saves for this source.
                for marker in files where marker.pathExtension == "discarded" {
                    let metadata = marker.deletingPathExtension()
                    guard metadata.pathExtension == "json" else { continue }
                    do {
                        try removeFileIfPresent(metadata)
                        try removeFileIfPresent(metadata.deletingPathExtension())
                    } catch { cleanupFailureCount += 1 }
                }
                // A corrupt record must not hide valid drafts or delete media it might reference.
                for file in files where file.pathExtension == "json" {
                    guard !FileManager.default.fileExists(atPath: file.appendingPathExtension("discarded").path) else { continue }
                    do {
                        let stored = try JSONDecoder().decode(StoredStoryDraft.self, from: Data(contentsOf: file))
                        let item = try stored.restored(in: directory, accountID: accountID)
                        guard metadataURL(for: item.draft.media.url).standardizedFileURL == file.standardizedFileURL else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        drafts.append(item)
                    } catch { unreadableCount += 1 }
                }
                let exports = StoryExportRecovery.reclaimOnQueue(accountID: accountID, drafts: &drafts,
                                                                 hasUnreadableDrafts: unreadableCount > 0)
                let result = LoadedDrafts(drafts: drafts.sorted { $0.date > $1.date }, unreadableCount: unreadableCount,
                    cleanupFailureCount: cleanupFailureCount, reclaimedExportCount: exports.reclaimedCount,
                    exportCleanupFailureCount: exports.failureCount, protectedExportIDs: exports.protectedIDs)
                DispatchQueue.main.async { completion(.success(result)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    /// The Bool confirms durable deletion intent; a later cleanup error must not resurrect the row.
    static func removeMedia(_ url: URL, completion: ((Bool, Error?) -> Void)? = nil) {
        queue.async {
            let outcome = discardOnQueue(url)
            if let completion { DispatchQueue.main.async { completion(outcome.0, outcome.1) } }
        }
    }

    /// A canceled worker must not delete a journal already recovered by a new session.
    static func removePreparation(_ url: URL, accountID: Int64, session: UUID) {
        queue.async {
            guard sessionIsCurrent(accountID: accountID, session: session) else { return }
            _ = discardOnQueue(url)
        }
    }

    private static func discardOnQueue(_ url: URL) -> (Bool, Error?) {
        var discarded = false
        do {
            let manager = FileManager.default
            do {
                _ = try manager.attributesOfItem(atPath: url.deletingLastPathComponent().path)
            } catch {
                if isMissingFile(error) { return (true, nil) }
                throw error
            }
            let marker = discardedURL(for: url)
            if !manager.fileExists(atPath: marker.path) {
                try Data().write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            discarded = true
            try removeFileIfPresent(metadataURL(for: url))
            try removeFileIfPresent(url)
            return (true, nil)
        } catch {
            return (discarded, error)
        }
    }

    private static func removeFileIfPresent(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch { if !isMissingFile(error) { throw error } }
    }

    private static func isMissingFile(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain
            && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError)
    }

    static func clear(accountID: Int64) {
        guard accountID > 0 else { return }
        queue.async { accountSessions[accountID] = nil; try? FileManager.default.removeItem(at: directory(accountID: accountID)) }
    }

    private static func metadataURL(for media: URL) -> URL { media.appendingPathExtension("json") }
    private static func discardedURL(for media: URL) -> URL { metadataURL(for: media).appendingPathExtension("discarded") }
}

/// Each export lives in a private account/UUID directory. The submission checkpoint is
/// durable before postStory; an absent draft alone never proves an upload has finished.
struct StoryExportLease: Codable {
    enum Phase: String, Codable { case preparing, submitting, accepted }
    var version = 1
    let id: UUID
    let accountID: Int64
    let journalID: StoryFullID
    let session: UUID
    var phase = Phase.preparing
    var fileName: String?
    var temporaryStoryID: Int32?
    var directory: URL { StoryExportRecovery.directory(accountID: accountID, leaseID: id) }
}

enum StoryExportRecovery {
    struct Report {
        var reclaimedCount = 0
        var failureCount = 0
        var protectedIDs = Set<UUID>()
    }
    // Access only on StoryDraftRecovery.queue; preparation is excluded from live sweeps.
    private static var preparing = Set<URL>()
    private static var terminalRetries = Set<URL>()
    private static var legacyTerminalRetries: [Int64: Set<URL>] = [:]

    static func root(accountID: Int64) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StoryExports/v1", isDirectory: true)
            .appendingPathComponent(String(accountID), isDirectory: true)
    }

    static func directory(accountID: Int64, leaseID: UUID) -> URL { root(accountID: accountID).appendingPathComponent(leaseID.uuidString, isDirectory: true) }

    // URL's directory hint can add a trailing slash. Use one identity for sets,
    // and always construct the sibling terminal marker as a file URL.
    private static func folderKey(_ url: URL) -> URL {
        URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: false)
    }

    private static func terminalMarker(for folder: URL) -> URL {
        folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + ".finished", isDirectory: false)
    }

    static func leaseID(for url: URL, accountID: Int64) -> UUID? {
        guard accountID > 0, let id = UUID(uuidString: url.deletingLastPathComponent().lastPathComponent),
              url.deletingLastPathComponent().standardizedFileURL.path == directory(accountID: accountID, leaseID: id).standardizedFileURL.path,
              validFileName(url.lastPathComponent) else { return nil }
        return id
    }

    /// Called by the detached media preparation task, never on the main actor.
    static func begin(accountID: Int64, journalID: StoryFullID, session: UUID) throws -> StoryExportLease {
        try StoryDraftRecovery.queue.sync {
            guard accountID > 0, journalID.posterChatID != 0, journalID.storyID < 0,
                  StoryDraftRecovery.sessionIsCurrent(accountID: accountID, session: session) else { throw CocoaError(.fileWriteInvalidFileName) }
            let lease = StoryExportLease(id: UUID(), accountID: accountID, journalID: journalID, session: session)
            do {
                try FileManager.default.createDirectory(at: lease.directory, withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                var accountDirectory = root(accountID: accountID)
                var resources = URLResourceValues(); resources.isExcludedFromBackup = true
                try accountDirectory.setResourceValues(resources)
                try write(lease)
            }
            catch { try? FileManager.default.removeItem(at: lease.directory); throw error }
            preparing.insert(folderKey(lease.directory))
            return lease
        }
    }

    static func ready(_ url: URL, accountID: Int64) throws {
        try StoryDraftRecovery.queue.sync {
            var lease = try read(for: url, accountID: accountID)
            guard lease.phase == .preparing, regularFile(url),
                  StoryDraftRecovery.sessionIsCurrent(accountID: accountID, session: lease.session) else { throw CocoaError(.fileReadCorruptFile) }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
            lease.fileName = url.lastPathComponent
            try write(lease)
        }
    }

    static func markSubmitting(_ url: URL, accountID: Int64, completion: @escaping (Error?) -> Void) {
        StoryDraftRecovery.queue.async {
            do {
                var lease = try read(for: url, accountID: accountID)
                guard lease.phase == .preparing, lease.fileName == url.lastPathComponent, regularFile(url),
                      StoryDraftRecovery.sessionIsCurrent(accountID: accountID, session: lease.session) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                lease.phase = .submitting
                try write(lease)
                preparing.remove(folderKey(lease.directory))
                DispatchQueue.main.async { completion(nil) }
            } catch { DispatchQueue.main.async { completion(error) } }
        }
    }

    static func accepted(_ url: URL, accountID: Int64, storyID: Int32, completion: @escaping (Error?) -> Void) {
        StoryDraftRecovery.queue.async {
            do {
                var lease = try read(for: url, accountID: accountID)
                guard storyID > 0, lease.fileName == url.lastPathComponent,
                      lease.phase == .submitting || lease.phase == .accepted,
                      StoryDraftRecovery.sessionIsCurrent(accountID: accountID, session: lease.session) else { throw CocoaError(.fileReadCorruptFile) }
                lease.phase = .accepted; lease.temporaryStoryID = storyID
                try write(lease)
                DispatchQueue.main.async { completion(nil) }
            } catch { DispatchQueue.main.async { completion(error) } }
        }
    }

    /// Only for a path which has never been passed to postStory. If its session ended,
    /// preserve the journal and the preparing checkpoint for the new recovery pass.
    static func abandon(_ url: URL, accountID: Int64, session: UUID) {
        StoryDraftRecovery.queue.async {
            do {
                guard let id = leaseID(for: url, accountID: accountID) else { return }
                let folder = folderKey(directory(accountID: accountID, leaseID: id))
                guard try directoryExists(folder) else { return }
                var lease = try read(directory: folder, accountID: accountID)
                guard lease.session == session, lease.phase != .accepted else { return }
                if StoryDraftRecovery.sessionIsCurrent(accountID: accountID, session: session) {
                    terminalRetries.insert(folder)
                    try finishOnQueue(folder)
                } else {
                    lease.phase = .preparing; lease.temporaryStoryID = nil
                    try write(lease)
                    preparing.remove(folder)
                }
            } catch {
                // Keep uncertain data; the next recovery pass exposes malformed or
                // unreadable records instead of inferring that their files are unused.
            }
        }
    }

    static func endSession(accountID: Int64, session: UUID) {
        guard accountID > 0 else { return }
        StoryDraftRecovery.queue.async {
            let accountRoot = root(accountID: accountID).standardizedFileURL
            for folder in Array(preparing) where folder.deletingLastPathComponent().standardizedFileURL.path == accountRoot.path {
                guard let lease = try? read(directory: folder, accountID: accountID), lease.session == session,
                      lease.phase == .preparing, lease.fileName != nil else { continue }
                preparing.remove(folder)
            }
        }
    }

    /// Use only for a definitive final outcome, or when the caller knows postStory was
    /// never sent. The terminal marker survives a partial directory deletion.
    static func finish(_ url: URL, accountID: Int64, completion: ((Error?) -> Void)? = nil) {
        StoryDraftRecovery.queue.async {
            do {
                guard accountID > 0 else { throw CocoaError(.fileWriteInvalidFileName) }
                if let id = leaseID(for: url, accountID: accountID) {
                    let folder = folderKey(directory(accountID: accountID, leaseID: id))
                    terminalRetries.insert(folder)
                    try finishOnQueue(folder)
                } else {
                    let legacy = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("Outgoing", isDirectory: true)
                    guard url.deletingLastPathComponent().standardizedFileURL.path == legacy.standardizedFileURL.path,
                          validFileName(url.lastPathComponent) else { throw CocoaError(.fileWriteInvalidFileName) }
                    legacyTerminalRetries[accountID, default: []].insert(url)
                    try removeIfPresent(url)
                    legacyTerminalRetries[accountID]?.remove(url)
                }
                if let completion { DispatchQueue.main.async { completion(nil) } }
            } catch { if let completion { DispatchQueue.main.async { completion(error) } } }
        }
    }

    /// The same serial queue owns recovery records and export leases. Rewrite a known
    /// never-submitted journal before removing its proof; damaged records stop reclamation.
    fileprivate static func reclaimOnQueue(accountID: Int64, drafts: inout [FailedStoryDraft], hasUnreadableDrafts: Bool) -> Report {
        var report = Report()
        let accountRoot = root(accountID: accountID).standardizedFileURL
        guard accountID > 0 else { return report }
        do {
            for url in Array(legacyTerminalRetries[accountID] ?? []) {
                do { try removeIfPresent(url); legacyTerminalRetries[accountID]?.remove(url); report.reclaimedCount += 1 }
                catch { report.failureCount += 1 }
            }
            guard try directoryExists(accountRoot) else { return report }
            for folder in Array(terminalRetries) where folder.deletingLastPathComponent().standardizedFileURL.path == accountRoot.path {
                do { try finishOnQueue(folder); report.reclaimedCount += 1 }
                catch { report.failureCount += 1 }
            }
            let files = try FileManager.default.contentsOfDirectory(at: accountRoot, includingPropertiesForKeys: nil)
            for marker in files where marker.pathExtension == "finished" && UUID(uuidString: marker.deletingPathExtension().lastPathComponent) != nil {
                guard regularFile(marker) else { report.failureCount += 1; continue }
                do { try finishOnQueue(marker.deletingPathExtension()); report.reclaimedCount += 1 }
                catch { report.failureCount += 1 }
            }
            for folder in files where UUID(uuidString: folder.lastPathComponent) != nil && folder.pathExtension.isEmpty {
                do {
                    guard try directoryExists(folder), !preparing.contains(folderKey(folder)) else { continue }
                    let lease = try read(directory: folder, accountID: accountID)
                    guard lease.phase == .preparing else { report.protectedIDs.insert(lease.id); continue }
                    guard !hasUnreadableDrafts else { continue }
                    let matches = drafts.indices.filter { drafts[$0].id == lease.journalID }
                    guard matches.count <= 1 else { report.failureCount += 1; continue }
                    if let index = matches.first {
                        let old = drafts[index]
                        if old.isEditorDraft {
                            guard old.editorSessionID == lease.id, old.exportedMediaURL == nil else {
                                report.failureCount += 1; continue
                            }
                        } else {
                            if let exported = old.exportedMediaURL, leaseID(for: exported, accountID: accountID) != lease.id {
                                report.failureCount += 1; continue
                            }
                            let restored = FailedStoryDraft(id: old.id, draft: old.draft,
                                message: "未发布 · 上次准备被中断，编辑内容已恢复", date: old.date,
                                replacesDraftID: old.replacesDraftID, editorSessionID: lease.id)
                            try StoryDraftRecovery.writeInitial(restored, in: StoryDraftRecovery.directory(accountID: accountID))
                            drafts[index] = restored
                        }
                    }
                    try finishOnQueue(folder)
                    report.reclaimedCount += 1
                } catch { report.failureCount += 1 }
            }
        } catch { report.failureCount += 1 }
        return report
    }

    static func clear(accountID: Int64) {
        guard accountID > 0 else { return }
        StoryDraftRecovery.queue.async {
            let accountRoot = root(accountID: accountID).standardizedFileURL
            preparing = preparing.filter { $0.deletingLastPathComponent().standardizedFileURL.path != accountRoot.path }
            terminalRetries = terminalRetries.filter { $0.deletingLastPathComponent().standardizedFileURL.path != accountRoot.path }
            for url in legacyTerminalRetries.removeValue(forKey: accountID) ?? [] { try? removeIfPresent(url) }
            try? FileManager.default.removeItem(at: accountRoot)
        }
    }

    private static func finishOnQueue(_ folder: URL) throws {
        let folder = folderKey(folder)
        let marker = terminalMarker(for: folder)
        guard try directoryExists(folder) else {
            try removeIfPresent(marker); preparing.remove(folder); terminalRetries.remove(folder); return
        }
        if !FileManager.default.fileExists(atPath: marker.path) {
            try Data().write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        preparing.remove(folder)
        try FileManager.default.removeItem(at: folder)
        try removeIfPresent(marker)
        terminalRetries.remove(folder)
    }

    private static func read(for url: URL, accountID: Int64) throws -> StoryExportLease {
        guard let id = leaseID(for: url, accountID: accountID) else { throw CocoaError(.fileReadCorruptFile) }
        return try read(directory: directory(accountID: accountID, leaseID: id), accountID: accountID)
    }

    private static func read(directory: URL, accountID: Int64) throws -> StoryExportLease {
        let metadata = directory.appendingPathComponent("lease.json")
        guard try directoryExists(directory), regularFile(metadata) else { throw CocoaError(.fileReadCorruptFile) }
        let lease = try JSONDecoder().decode(StoryExportLease.self, from: Data(contentsOf: metadata))
        guard lease.version == 1, lease.accountID == accountID, lease.journalID.posterChatID != 0, lease.journalID.storyID < 0,
              lease.directory.standardizedFileURL.path == directory.standardizedFileURL.path,
              lease.fileName.map(validFileName) ?? true else { throw CocoaError(.fileReadCorruptFile) }
        return lease
    }

    private static func write(_ lease: StoryExportLease) throws {
        guard !FileManager.default.fileExists(atPath: terminalMarker(for: lease.directory).path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try JSONEncoder().encode(lease).write(to: lease.directory.appendingPathComponent("lease.json"),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func validFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && URL(fileURLWithPath: name).lastPathComponent == name
            && !name.contains("/") && !name.contains("\\")
    }
    private static func regularFile(_ url: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        return attributes[.type] as? FileAttributeType == .typeRegular
    }
    private static func directoryExists(_ url: URL) throws -> Bool {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return true
        } catch {
            if missing(error) { return false }; throw error
        }
    }
    private static func removeIfPresent(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) } catch { if !missing(error) { throw error } }
    }
    private static func missing(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError)
    }
}

/// Telegram-only functionality uses native, dark story controls instead of inventing a WeChat setting.
private struct StoryStealthModeSheet: View {
    @Bindable var store: TelegramStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmActivation = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.blue)
                        .frame(maxWidth: .infinity, minHeight: 88)
                        .accessibilityHidden(true)
                    Text("隐身查看动态")
                        .font(.title2.bold())
                        .frame(maxWidth: .infinity)
                    descriptionRow(symbol: "clock.arrow.circlepath", title: "隐藏近期观看记录",
                                   detail: pastDescription)
                    descriptionRow(symbol: "eye.slash", title: "隐藏接下来的观看记录",
                                   detail: futureDescription)
                    Text("隐身只影响动态观看记录。回复或回应仍可能暴露你的身份。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        VStack(alignment: .leading, spacing: 16) {
                            status(at: context.date)
                            if !store.isPremium {
                                NavigationLink {
                                    PremiumView(store: store)
                                } label: {
                                    Text("了解 Telegram Premium")
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(.borderedProminent)
                            } else {
                                Button {
                                    confirmActivation = true
                                } label: {
                                    HStack(spacing: 8) {
                                        if store.storyStealthModeActivating { ProgressView().tint(.white) }
                                        Text(buttonTitle(at: context.date))
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(store.stage != .ready || store.storyStealthModeActivating ||
                                          store.storyStealthMode.isActive(at: context.date) ||
                                          store.storyStealthMode.isCoolingDown(at: context.date))
                            }
                        }
                    }
                    if let error = store.storyStealthModeError {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(.red)
                            .accessibilityElement(children: .combine)
                    }
                }
                .padding(24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("隐身模式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .frame(minWidth: 44, minHeight: 44)
                        .disabled(store.storyStealthModeActivating)
                }
            }
            .alert("开启隐身模式？", isPresented: $confirmActivation) {
                Button("取消", role: .cancel) {}
                Button("开启") { store.activateStoryStealthMode() }
            } message: {
                Text("\(pastDescription)\n\(futureDescription)\n开启后不能手动关闭，下一次开启需等待服务器冷却结束。")
            }
        }
        .tint(.blue)
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(store.storyStealthModeActivating)
        .task { store.loadStoryStealthModeOptions() }
    }

    private var pastDescription: String {
        if let seconds = store.storyStealthMode.pastPeriod {
            return "隐藏过去 \(duration(seconds))内的动态观看记录。"
        }
        return "隐藏近期已产生的动态观看记录，具体范围以 Telegram 配置为准。"
    }

    private var futureDescription: String {
        if let seconds = store.storyStealthMode.futurePeriod {
            return "隐藏接下来 \(duration(seconds))内的动态观看记录。"
        }
        return "在接下来的一段时间内隐藏观看记录，具体时长以 Telegram 配置为准。"
    }

    private func duration(_ seconds: Int) -> String {
        seconds > 0 && seconds % 60 == 0 ? "\(seconds / 60) 分钟" : "\(seconds) 秒"
    }

    private func descriptionRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.blue)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func status(at date: Date) -> some View {
        if store.storyStealthModeActivating {
            Text("正在等待 Telegram 确认开启，请稍候…")
                .font(.callout).foregroundStyle(.secondary)
        } else if store.storyStealthMode.isActive(at: date) {
            countdown("隐身模式已开启，剩余", until: store.storyStealthMode.activeUntil, now: date)
        } else if store.storyStealthMode.isCoolingDown(at: date) {
            countdown("距离下次可开启还有", until: store.storyStealthMode.cooldownUntil, now: date)
        } else if !store.isPremium {
            Text("这是 Telegram Premium 功能，不会自动订阅或开启。")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            Text("确认后才会开启；生效时间与冷却状态以 Telegram 服务器为准。")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func countdown(_ title: String, until deadline: Int, now: Date) -> some View {
        let remaining = max(0, deadline - Int(now.timeIntervalSince1970))
        let value = String(format: "%02d:%02d:%02d", remaining / 3600, remaining / 60 % 60, remaining % 60)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout)
            Text(value).font(.title3.monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private func buttonTitle(at date: Date) -> String {
        if store.storyStealthModeActivating { return "正在开启" }
        if store.storyStealthMode.isActive(at: date) { return "隐身模式已开启" }
        if store.storyStealthMode.isCoolingDown(at: date) { return "冷却中" }
        return "开启隐身模式"
    }
}

struct StoryComposerSheet: View {
    @Bindable var store: TelegramStore
    let initialPhotoURL: URL?
    let initialVideoURL: URL?
    init(store: TelegramStore, initialPhotoURL: URL? = nil, initialVideoURL: URL? = nil) {
        self.store = store; self.initialPhotoURL = initialPhotoURL; self.initialVideoURL = initialVideoURL
    }
    var body: some View {
        TelegramMediaComposer(storyStore: store, initial: (initialVideoURL ?? initialPhotoURL).map {
            [TelegramMediaDraft(url: $0, isVideo: initialVideoURL != nil)]
        } ?? [])
    }
}

/// Keep the viewer on its current story, or continue forward after a remote/local deletion.
enum StoryPlaybackOrder {
    static func replacement(for current: StoryFullID, order: [StoryFullID], deleted: Set<StoryFullID>) -> StoryFullID? {
        guard deleted.contains(current) else { return current }
        guard let index = order.firstIndex(of: current) else { return order.first { !deleted.contains($0) } }
        return order.dropFirst(index + 1).first { !deleted.contains($0) }
            ?? order.prefix(index).reversed().first { !deleted.contains($0) }
    }
}
