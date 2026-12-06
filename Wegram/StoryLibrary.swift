import SwiftUI
import ImageIO

/// TDLib's profile list is public according to each story's audience; archive is owner-only.
enum StoryLibraryKind: String, CaseIterable, Identifiable {
    case profile, archive, albums
    var id: Self { self }
    var title: String {
        switch self {
        case .profile: "主页"
        case .archive: "归档"
        case .albums: "相册"
        }
    }
}

struct StoryLibraryKey: Hashable {
    let chatID: Int64
    let kind: StoryLibraryKind
}

struct StoryLibraryPage {
    var ids: [Int32] = []
    // TDLib supplies the complete ordered set on the first page, including unloaded stories.
    var pinnedOrder: [Int32] = []
    var pinnedIDs: Set<Int32> { Set(pinnedOrder) }
    mutating func sortStories() {
        let available = Set(ids), pinned = pinnedIDs
        ids = pinnedOrder.filter { available.contains($0) } + ids.filter { !pinned.contains($0) }.sorted(by: >)
    }
    var totalCount = 0
    var cursor: Int32 = 0
    var loaded = false
    var reachedEnd = false
    var error: String?
    var requestToken: String?
    var loading: Bool { requestToken != nil }
}

struct StoryAlbumItem: Identifiable, Equatable {
    let id: Int32
    var name: String

    static func parse(_ raw: [String: Any]) -> StoryAlbumItem? {
        let id = Int32(raw.int("id"))
        guard id > 0 else { return nil }
        return StoryAlbumItem(id: id, name: raw.string("name"))
    }
}

struct StoryAlbumsPage {
    var albums: [StoryAlbumItem] = []
    var loaded = false
    var error: String?
    var requestToken: String?
    var loading: Bool { requestToken != nil }
}

struct StoryAlbumKey: Hashable {
    let chatID: Int64
    let albumID: Int32
}

struct StoryAlbumStoriesPage {
    var ids: [Int32] = []
    var cursor = 0
    var totalCount = 0
    var loaded = false
    var reachedEnd = false
    var error: String?
    var requestToken: String?
    var loading: Bool { requestToken != nil }
}

struct StoryLibraryView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var kind: StoryLibraryKind = .profile
    @State private var selection: LibrarySelection?
    @State private var editingPins = false
    @State private var pinError: String?
    @State private var selectedAlbumID: Int32?
    @State private var editingAlbums = false
    @State private var nameEditor: AlbumNameRequest?
    @State private var addStoriesRequest: AddStoriesRequest?
    @State private var albumToDelete: StoryAlbumItem?
    @State private var albumError: String?
    @State private var showComposer = false
    @Environment(\.dismiss) private var dismiss
    private var savingPins: Bool { store.storyPinSaving.contains(chatID) }
    private var own: Bool { chatID == store.myUserID }
    private var key: StoryLibraryKey { StoryLibraryKey(chatID: chatID, kind: own ? kind : .profile) }
    private var page: StoryLibraryPage { store.storyLibraryPages[key] ?? StoryLibraryPage() }
    private var items: [StoryItem] {
        page.ids.compactMap { store.storyItems[StoryFullID(posterChatID: chatID, storyID: $0)] }
    }
    private var albumsPage: StoryAlbumsPage { store.storyAlbums[chatID] ?? StoryAlbumsPage() }
    private var selectedAlbum: StoryAlbumItem? { albumsPage.albums.first { $0.id == selectedAlbumID } }
    private var albumKey: StoryAlbumKey? { selectedAlbumID.map { StoryAlbumKey(chatID: chatID, albumID: $0) } }
    private var albumStoriesPage: StoryAlbumStoriesPage {
        albumKey.flatMap { store.storyAlbumStories[$0] } ?? StoryAlbumStoriesPage()
    }
    private var albumItems: [StoryItem] {
        albumStoriesPage.ids.compactMap { store.storyItems[StoryFullID(posterChatID: chatID, storyID: $0)] }
    }
    var body: some View {
        VStack(spacing: 0) {
            if own, let selectedAlbum {
                HStack(spacing: 0) {
                    Button { selectedAlbumID = nil; albumError = nil } label: {
                        Image(systemName: "chevron.left").font(.system(size: 19, weight: .medium))
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel("返回相册列表")
                    Spacer()
                    Text(selectedAlbum.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Button { addStoriesRequest = AddStoriesRequest(albumID: selectedAlbum.id) } label: {
                        Image(systemName: "plus").font(.system(size: 20)).frame(width: 44, height: 44)
                    }.accessibilityLabel("添加动态到相册")
                        .disabled(store.storyAlbumSaving.contains(chatID))
                }
                .padding(.horizontal, 10).frame(height: 44)
                .overlay(alignment: .bottom) { Rectangle().fill(WeUIStyle.subtleFill(0.06)).frame(height: 0.5) }
            } else {
                if own && kind == .albums {
                    HStack(spacing: 0) {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.left").font(.system(size: 19, weight: .medium))
                                .frame(width: 44, height: 44)
                        }.accessibilityLabel("返回")
                        Spacer()
                        Text("我的动态").font(.system(size: 17, weight: .semibold)).lineLimit(1)
                        Spacer()
                        Button { editingAlbums = true } label: {
                            Image(systemName: "arrow.up.arrow.down").font(.system(size: 18)).frame(width: 44, height: 44)
                        }.accessibilityLabel("调整相册顺序")
                            .disabled(albumsPage.albums.count < 2 || albumsPage.loading || store.storyAlbumSaving.contains(chatID))
                        Button { nameEditor = AlbumNameRequest(album: nil) } label: {
                            Image(systemName: "plus").font(.system(size: 20)).frame(width: 44, height: 44)
                        }.accessibilityLabel("新建相册")
                    }
                    .foregroundStyle(WeUIStyle.primaryText)
                    .padding(.horizontal, 10).frame(height: 44).background(WeColors.canvas)
                    .overlay(alignment: .bottom) { Rectangle().fill(WeUIStyle.subtleFill(0.06)).frame(height: 0.5) }
                } else if own {
                    // WeChat posts from the Moments page's camera button; this is the
                    // only place Wegram starts a new story.
                    PageHeader(title: "我的动态", trailingSymbol: "camera", trailingLabel: "发布动态") {
                        showComposer = true
                    }
                } else {
                    PageHeader(title: "动态")
                }
            }
            if own {
                Picker("动态列表", selection: $kind) {
                    ForEach(StoryLibraryKind.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 10)
            }
            if own && (!store.failedStoryDrafts.isEmpty || store.storyDraftRecoveryLoading || store.storyDraftRecoveryError != nil || store.storyProtectedExportCount > 0) {
                NavigationLink(destination: StoryFailedUploadsView(store: store)) {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.text").foregroundStyle(WeUIStyle.secondaryText)
                        Text("发布草稿").foregroundStyle(WeUIStyle.primaryText)
                        Spacer()
                        Text(store.failedStoryDrafts.isEmpty && store.storyProtectedExportCount > 0 ? "待核对" : "\(store.failedStoryDrafts.count)").foregroundStyle(WeColors.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(WeColors.secondary)
                    }.padding(.horizontal, 16).frame(minHeight: 52).background(WeUIStyle.surface)
                }.buttonStyle(.plain).accessibilityIdentifier("storyFailedUploadsEntry")
            }
            if own && kind == .albums {
                if let selectedAlbum { albumStoriesView(selectedAlbum) }
                else { albumsView }
            } else { storyLibraryContent }
        }
        .background(WeColors.canvas).tint(WeColors.green)
        .toolbar(.hidden, for: .navigationBar)
        .task(id: key) {
            guard kind != .albums else { return }
            if !page.loaded && !page.loading { store.loadStoryLibrary(key) }
        }
        .task(id: kind) {
            if kind == .albums, !albumsPage.loaded && !albumsPage.loading { store.loadStoryAlbums(chatID: chatID) }
        }
        .task(id: albumKey) {
            guard let albumKey, !albumStoriesPage.loaded && !albumStoriesPage.loading else { return }
            store.loadStoryAlbumStories(albumKey)
        }
        .onChange(of: kind) { _, _ in selectedAlbumID = nil; albumError = nil }
        .onChange(of: pinError) { _, value in if let value { UIAccessibility.post(notification: .announcement, argument: value) } }
        .onChange(of: page.error) { _, value in if let value { UIAccessibility.post(notification: .announcement, argument: value) } }
        .sheet(isPresented: $editingPins) { StoryPinOrderView(store: store, chatID: chatID, original: page.pinnedOrder) }
        .sheet(isPresented: $editingAlbums) { StoryAlbumOrderView(store: store, chatID: chatID, original: albumsPage.albums) }
        .sheet(item: $nameEditor) { request in
            StoryAlbumNameEditor(store: store, chatID: chatID, album: request.album)
        }
        .sheet(item: $addStoriesRequest) { request in
            StoryAlbumStoryPicker(store: store, chatID: chatID, albumID: request.albumID)
        }
        .confirmationDialog("删除「\(albumToDelete?.name ?? "")」？", isPresented: Binding(
            get: { albumToDelete != nil }, set: { if !$0 { albumToDelete = nil } }), titleVisibility: .visible) {
            if let albumToDelete {
                Button("删除相册", role: .destructive) {
                    let id = albumToDelete.id
                    store.deleteStoryAlbum(chatID: chatID, albumID: id) { error in
                        albumError = error
                        if error == nil, selectedAlbumID == id { selectedAlbumID = nil }
                    }
                    self.albumToDelete = nil
                }
            }
            Button("取消", role: .cancel) { albumToDelete = nil }
        }
        .fullScreenCover(isPresented: $showComposer) { StoryComposerSheet(store: store) }
        .fullScreenCover(item: $selection) { selection in
            StoryViewer(store: store, posters: [StoryPosterItem(chatID: chatID, stories: selection.stories.map {
                StoryInfoItem(id: $0.id, date: $0.date, isForCloseFriends: $0.isCloseFriends, isLive: false)
            }, maxReadStoryID: 0, order: 0, canBeArchived: false)], startChatID: chatID, startStoryID: selection.startID)
        }
    }

    private var storyLibraryContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(own ? (kind == .profile ? "保留在个人主页的动态，仍按每条动态的可见范围展示。" : "你发布过的所有动态，仅自己可在这里查看；保留在主页的动态仍可能对其他人可见。") : "这里只显示对你可见、保留在个人主页的动态。")
                    .font(.footnote).foregroundStyle(WeColors.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
                if !items.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 105, maximum: 180), spacing: 2)], spacing: 2) {
                        ForEach(items) { item in
                            Button { selection = LibrarySelection(stories: items, startID: item.id) } label: {
                                StoryLibraryTile(store: store, item: item, pinned: page.pinnedIDs.contains(item.id) && kind == .profile)
                            }.buttonStyle(.plain).contextMenu { storyPinMenu(for: item) }
                                .accessibilityLabel("\(item.date.formatted(date: .abbreviated, time: .shortened))，\(item.kind == .video ? "视频" : "照片")，\(item.caption)\(page.pinnedIDs.contains(item.id) && kind == .profile ? "，已置顶" : "")")
                        }
                    }
                } else if page.loaded && page.error == nil && !page.loading {
                    VStack(spacing: 12) {
                        Image(systemName: kind == .archive ? "archivebox" : "photo.on.rectangle").font(.system(size: 36)).accessibilityHidden(true)
                        Text(own ? (kind == .archive ? "还没有发布过动态" : "暂无保留在主页的动态") : "暂无可见动态")
                    }.foregroundStyle(WeColors.secondary).padding(.vertical, 60)
                }
                if savingPins { ProgressView("正在保存置顶…").padding(8) }
                if let pinError { Text(pinError).font(.footnote).foregroundStyle(.red).padding(.horizontal, 16) }
                if page.loading { ProgressView("正在读取动态…").padding(16) }
                if let error = page.error {
                    VStack(spacing: 8) {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("重新读取") { store.loadStoryLibrary(key) }.frame(minHeight: 44)
                    }.padding(.horizontal, 16)
                } else if page.loaded && !page.reachedEnd && !page.loading {
                    Button("加载更多") { store.loadStoryLibrary(key) }.frame(minHeight: 44)
                }
            }.padding(.top, 16).padding(.bottom, 12)
            if own {
                // 直播故事与导出对账依赖当前 TDLib 未暴露／未验证的能力，保留入口指向官方客户端。
                VStack(spacing: 0) {
                    Button { store.showOfficialClientHint("直播故事") } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 18)).foregroundStyle(.red).frame(width: 24)
                            Text("开直播").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16).frame(minHeight: 54)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    WeChatSeparator(inset: 16)
                    Button { store.showOfficialClientHint("动态导出结果对账") } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.seal")
                                .font(.system(size: 18)).foregroundStyle(WeColors.green).frame(width: 24)
                            Text("导出对账").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16).frame(minHeight: 54)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                }
                .background(WeUIStyle.surface)
                .padding(.bottom, 24)
            } else {
                Color.clear.frame(height: 12)
            }
        }.refreshable { store.loadStoryLibrary(key, refresh: true) }
    }

    @ViewBuilder
    private func storyPinMenu(for item: StoryItem) -> some View {
        if own && kind == .profile {
            Button(page.pinnedIDs.contains(item.id) ? "取消置顶" : "置顶到主页顶部",
                   systemImage: page.pinnedIDs.contains(item.id) ? "pin.slash" : "pin") {
                pinError = nil
                store.changeStoryPins(chatID: chatID, change: .toggle(item.id, pinned: !page.pinnedIDs.contains(item.id))) { pinError = $0 }
            }.disabled(savingPins || page.loading)
            if page.pinnedIDs.contains(item.id) && page.pinnedOrder.count > 1 {
                Button("调整置顶顺序", systemImage: "arrow.up.arrow.down") { editingPins = true }
                    .disabled(savingPins || page.loading)
            }
        }
    }

    private var albumsView: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let albumError { Text(albumError).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
                if albumsPage.loading { ProgressView("正在读取相册…").padding(20) }
                if let error = albumsPage.error {
                    VStack(spacing: 8) {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("重新读取") { store.loadStoryAlbums(chatID: chatID, refresh: true) }.frame(minHeight: 44)
                    }.padding(16)
                } else if albumsPage.loaded && albumsPage.albums.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "rectangle.stack").font(.system(size: 36)).accessibilityHidden(true)
                        Text("还没有故事相册").font(.body)
                    }.foregroundStyle(WeColors.secondary).padding(.vertical, 60)
                } else {
                    ForEach(albumsPage.albums) { album in
                        Button { selectedAlbumID = album.id; albumError = nil } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "rectangle.stack.fill").font(.system(size: 22)).foregroundStyle(WeColors.green)
                                    .frame(width: 38, height: 38)
                                Text(album.name).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(WeUIStyle.tertiaryText)
                            }.padding(.horizontal, 16).frame(minHeight: 58).contentShape(Rectangle())
                                .background(WeUIStyle.surface)
                        }.buttonStyle(.plain).contextMenu {
                            Button("重命名", systemImage: "pencil") { nameEditor = AlbumNameRequest(album: album) }
                            Button("删除相册", systemImage: "trash", role: .destructive) { albumToDelete = album }
                        }
                        Rectangle().fill(WeUIStyle.subtleFill(0.06)).frame(height: 0.5).padding(.leading, 68)
                    }
                }
            }.padding(.top, 8).padding(.bottom, 24)
        }.refreshable { store.loadStoryAlbums(chatID: chatID, refresh: true) }
    }

    private func albumStoriesView(_ album: StoryAlbumItem) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if !albumItems.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 105, maximum: 180), spacing: 2)], spacing: 2) {
                        ForEach(albumItems) { item in
                            Button { selection = LibrarySelection(stories: albumItems, startID: item.id) } label: {
                                StoryLibraryTile(store: store, item: item, pinned: false)
                            }.buttonStyle(.plain).contextMenu {
                                Button("从相册移除", systemImage: "minus.circle") {
                                    store.removeStoryFromAlbum(chatID: chatID, albumID: album.id, storyID: item.id) { albumError = $0 }
                                }.disabled(store.storyAlbumSaving.contains(chatID))
                            }
                        }
                    }
                } else if albumStoriesPage.loaded && albumStoriesPage.error == nil && !albumStoriesPage.loading {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle").font(.system(size: 36)).accessibilityHidden(true)
                        Text("相册里还没有动态").font(.body)
                    }.foregroundStyle(WeColors.secondary).padding(.vertical, 60)
                }
                if store.storyAlbumSaving.contains(chatID) { ProgressView("正在保存…").padding(8) }
                if let albumError { Text(albumError).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16) }
                if albumStoriesPage.loading { ProgressView("正在读取动态…").padding(16) }
                if let error = albumStoriesPage.error {
                    VStack(spacing: 8) {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("重新读取") { store.loadStoryAlbumStories(StoryAlbumKey(chatID: chatID, albumID: album.id), refresh: true) }.frame(minHeight: 44)
                    }.padding(.horizontal, 16)
                } else if albumStoriesPage.loaded && !albumStoriesPage.reachedEnd && !albumStoriesPage.loading {
                    Button("加载更多") { store.loadStoryAlbumStories(StoryAlbumKey(chatID: chatID, albumID: album.id)) }.frame(minHeight: 44)
                }
            }.padding(.top, 8).padding(.bottom, 24)
        }.refreshable { store.loadStoryAlbumStories(StoryAlbumKey(chatID: chatID, albumID: album.id), refresh: true) }
    }

    private struct LibrarySelection: Identifiable {
        let id = UUID()
        let stories: [StoryItem]
        let startID: Int32
    }

    private struct AlbumNameRequest: Identifiable {
        let id = UUID()
        let album: StoryAlbumItem?
    }

    private struct AddStoriesRequest: Identifiable {
        let id = UUID()
        let albumID: Int32
    }
}

private struct StoryLibraryTile: View {
    @Bindable var store: TelegramStore
    let item: StoryItem
    let pinned: Bool
    @State private var image: UIImage?
    private var fileID: Int64? { item.kind == .video ? item.thumbnailFileID : item.fileID }
    private var path: String? { fileID.flatMap { store.localPath(for: $0, fallback: item.kind == .video ? item.thumbnailPath : item.filePath) } }
    var body: some View {
        Color.black.aspectRatio(0.72, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { Image(systemName: item.kind == .video ? "video" : "photo").foregroundStyle(.white.opacity(0.6)) }
            }
            .overlay(alignment: .bottomLeading) {
                Text(item.date.formatted(.dateTime.month(.twoDigits).day(.twoDigits)))
                    .font(.caption.weight(.medium)).foregroundStyle(.white).padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
            }
            .overlay(alignment: .topTrailing) {
                if pinned || item.kind == .video {
                    Image(systemName: pinned ? "pin.fill" : "play.fill").font(.caption)
                        .foregroundStyle(.white).padding(8).shadow(radius: 2)
                }
            }.clipped()
            .task(id: path) {
                if let path {
                    image = await Task.detached(priority: .utility) {
                        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
                              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 480, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil as UIImage? }
                        return UIImage(cgImage: cg)
                    }.value
                } else {
                    image = item.miniThumbnail.flatMap(UIImage.init(data:))
                    if let fileID { store.downloadFile(fileID) }
                }
            }
    }
}

private struct StoryAlbumNameEditor: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let album: StoryAlbumItem?
    @State private var name: String
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(store: TelegramStore, chatID: Int64, album: StoryAlbumItem?) {
        self.store = store
        self.chatID = chatID
        self.album = album
        _name = State(initialValue: album?.name ?? "")
    }

    private var saving: Bool { store.storyAlbumSaving.contains(chatID) }
    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { (1...12).contains(cleanName.count) }

    var body: some View {
        VStack(spacing: 16) {
            WeChatSheetHeader(title: album == nil ? "新建相册" : "重命名相册",
                              cancelEnabled: !saving,
                              actionTitle: saving ? "保存中…" : (album == nil ? "创建" : "保存"),
                              actionEnabled: valid && !saving && cleanName != album?.name) {
                error = nil
                if let album {
                    store.renameStoryAlbum(chatID: chatID, albumID: album.id, name: cleanName) { result in
                        if let result { error = result } else { dismiss() }
                    }
                } else {
                    store.createStoryAlbum(chatID: chatID, name: cleanName) { result in
                        if let result { error = result } else { dismiss() }
                    }
                }
            }
            TextField("相册名称", text: $name)
                .font(.system(size: 16)).padding(14).background(WeUIStyle.surface)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(WeUIStyle.separator, lineWidth: 0.5))
                .padding(.horizontal, 16).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityLabel("相册名称，最多 12 个字符")
            Text("名称为 1 至 12 个字符。")
                .font(.footnote).foregroundStyle(WeColors.secondary).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
            if let error { Text(error).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16) }
            Spacer(minLength: 0)
        }
        .background(WeColors.canvas).tint(WeColors.green)
        .interactiveDismissDisabled(saving)
        .onChange(of: error) { _, value in if let value { UIAccessibility.post(notification: .announcement, argument: value) } }
    }
}

private struct StoryAlbumStoryPicker: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let albumID: Int32
    @State private var selected = Set<Int32>()
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    private var archiveKey: StoryLibraryKey { StoryLibraryKey(chatID: chatID, kind: .archive) }
    private var page: StoryLibraryPage { store.storyLibraryPages[archiveKey] ?? StoryLibraryPage() }
    private var albumKey: StoryAlbumKey { StoryAlbumKey(chatID: chatID, albumID: albumID) }
    private var existing: Set<Int32> { Set(store.storyAlbumStories[albumKey]?.ids ?? []) }
    private var candidates: [StoryItem] {
        page.ids.compactMap { store.storyItems[StoryFullID(posterChatID: chatID, storyID: $0)] }
            .filter { $0.canBeAddedToAlbum && !$0.albumIDs.contains(albumID) && !existing.contains($0.id) }
    }
    private var saving: Bool { store.storyAlbumSaving.contains(chatID) }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "添加动态", cancelEnabled: !saving,
                              actionTitle: saving ? "添加中…" : (selected.isEmpty ? "完成" : "添加 \(selected.count)"),
                              actionEnabled: !selected.isEmpty && !saving) {
                error = nil
                store.addStoryAlbumStories(chatID: chatID, albumID: albumID, storyIDs: Array(selected)) { result in
                    if let result { error = result } else { dismiss() }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
            ScrollView {
                VStack(spacing: 16) {
                    if !candidates.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 105, maximum: 180), spacing: 2)], spacing: 2) {
                            ForEach(candidates) { item in
                                Button {
                                    if !selected.insert(item.id).inserted { selected.remove(item.id) }
                                } label: {
                                    StoryLibraryTile(store: store, item: item, pinned: false)
                                        .overlay(alignment: .topTrailing) {
                                            Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 23, weight: .medium))
                                                .foregroundStyle(selected.contains(item.id) ? WeColors.green : .white)
                                                .shadow(color: .black.opacity(0.6), radius: 2)
                                                .padding(8)
                                        }
                                }.buttonStyle(.plain)
                                .accessibilityLabel("\(item.date.formatted(date: .abbreviated, time: .shortened))，\(selected.contains(item.id) ? "已选择" : "未选择")")
                                .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
                            }
                        }
                    } else if page.loaded && page.error == nil && !page.loading {
                        VStack(spacing: 12) {
                            Image(systemName: "photo.on.rectangle").font(.system(size: 36)).accessibilityHidden(true)
                            Text(existing.isEmpty ? "没有可添加的动态" : "没有更多可添加的动态")
                        }.foregroundStyle(WeColors.secondary).padding(.vertical, 60)
                    }
                    if page.loading { ProgressView("正在读取动态…").padding(16) }
                    if let pageError = page.error {
                        VStack(spacing: 8) {
                            Text(pageError).font(.footnote).foregroundStyle(.red)
                            Button("重新读取") { store.loadStoryLibrary(archiveKey, refresh: true) }.frame(minHeight: 44)
                        }.padding(.horizontal, 16)
                    } else if page.loaded && !page.reachedEnd && !page.loading {
                        Button("加载更多") { store.loadStoryLibrary(archiveKey) }.frame(minHeight: 44)
                    }
                }.padding(.top, 12).padding(.bottom, 24)
            }
            .refreshable { store.loadStoryLibrary(archiveKey, refresh: true) }
        }
        .background(WeColors.canvas).tint(WeColors.green)
        .task(id: archiveKey) { if !page.loaded && !page.loading { store.loadStoryLibrary(archiveKey) } }
        .interactiveDismissDisabled(saving)
        .onChange(of: error) { _, value in if let value { UIAccessibility.post(notification: .announcement, argument: value) } }
    }
}

/// A complete ordered set is required by setChatPinnedStories; unloaded pins remain in this list.
enum StoryPinChange {
    case toggle(Int32, pinned: Bool)
    case reorder([Int32])
}

private struct StoryPinOrderView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let original: [Int32]
    @State private var order: [Int32] = []
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    private var saving: Bool { store.storyPinSaving.contains(chatID) }
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "置顶顺序", cancelEnabled: !saving,
                              actionTitle: saving ? "保存中…" : "完成", actionEnabled: !saving && order != original) {
                error = nil
                store.changeStoryPins(chatID: chatID, change: .reorder(order)) { message in
                    if let message { error = message } else { dismiss() }
                }
            }
            Text("拖动右侧手柄调整顺序，排在前面的动态会先显示。").font(.footnote)
                .foregroundStyle(WeColors.secondary).padding(16)
            if let error { Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal, 16) }
            List {
                ForEach(order, id: \.self) { id in
                    HStack(spacing: 12) {
                        Image(systemName: "pin.fill").foregroundStyle(WeColors.green).accessibilityHidden(true)
                        if let item = store.storyItems[StoryFullID(posterChatID: chatID, storyID: id)] {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                Text(item.caption.isEmpty ? (item.kind == .video ? "视频动态" : "照片动态") : item.caption)
                                    .font(.footnote).foregroundStyle(WeColors.secondary).lineLimit(1)
                            }
                        } else { Text("动态 \(id)") }
                    }.frame(minHeight: 44)
                }.onMove { source, destination in order.move(fromOffsets: source, toOffset: destination) }
            }.listStyle(.plain).environment(\.editMode, .constant(.active)).disabled(saving)
        }.background(WeColors.canvas).tint(WeColors.green)
            .onAppear { order = original }.interactiveDismissDisabled(saving)
    }
}

private struct StoryAlbumOrderView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let original: [StoryAlbumItem]
    @State private var order: [StoryAlbumItem] = []
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    private var saving: Bool { store.storyAlbumSaving.contains(chatID) }
    private var originalIDs: [Int32] { original.map(\.id) }
    private var orderedIDs: [Int32] { order.map(\.id) }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "相册顺序", cancelEnabled: !saving,
                              actionTitle: saving ? "保存中…" : "完成", actionEnabled: !saving && orderedIDs != originalIDs) {
                error = nil
                store.reorderStoryAlbums(chatID: chatID, albumIDs: orderedIDs) { message in
                    if let message { error = message } else { dismiss() }
                }
            }
            Text("拖动右侧手柄调整相册顺序。此操作仅改变排列，不会修改相册内容。")
                .font(.footnote).foregroundStyle(WeColors.secondary).padding(16)
            if let error { Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal, 16) }
            List {
                ForEach(order) { album in
                    HStack(spacing: 12) {
                        Image(systemName: "rectangle.stack.fill").foregroundStyle(WeColors.green).accessibilityHidden(true)
                        Text(album.name).foregroundStyle(WeUIStyle.primaryText)
                    }.frame(minHeight: 44)
                }.onMove { source, destination in order.move(fromOffsets: source, toOffset: destination) }
            }.listStyle(.plain).environment(\.editMode, .constant(.active)).disabled(saving)
        }
        .background(WeColors.canvas).tint(WeColors.green)
        .onAppear { order = original }
        .interactiveDismissDisabled(saving)
    }
}


/// One recovery entry in My Stories; uncertain results require confirmation before reopening the editor.
struct StoryFailedUploadsView: View {
    @Bindable var store: TelegramStore
    @State private var editing: FailedStoryDraft?
    @State private var checking: FailedStoryDraft?
    @State private var deleting: FailedStoryDraft?

    private func posterName(_ chatID: Int64) -> String {
        chatID == store.myUserID ? "我的动态" : (store.chat(by: chatID)?.title ?? "频道或群组 \(chatID)")
    }

    private var busy: Bool {
        store.storyPhotoPosting || store.storyDraftRecoveryLoading || store.storyDraftRecoverySaving
            || !store.storyDraftRecoveryDeleting.isEmpty || !store.storyEditorDraftSaving.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "发布草稿")
            List {
                if store.storyDraftRecoveryLoading || store.storyDraftRecoverySaving || !store.storyDraftRecoveryDeleting.isEmpty {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(!store.storyDraftRecoveryDeleting.isEmpty ? "正在删除本地草稿…" : (store.storyDraftRecoverySaving ? "正在保存本地草稿…" : "正在恢复本地草稿…"))
                        }.frame(minHeight: 44)
                    }
                }
                if let error = store.storyDraftRecoveryError {
                    Section {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("重试保存／恢复") { store.retryStoryDraftRecovery() }
                            .frame(minHeight: 44).disabled(busy)
                    }
                }
                if store.storyProtectedExportCount > 0 {
                    Section {
                        Text("有 \(store.storyProtectedExportCount) 份动态导出副本受到保护，可能正在上传或等待发布结果核对。删除本地草稿不会删除这些文件。")
                            .font(.footnote).foregroundStyle(WeColors.secondary)
                    }
                }
                if store.failedStoryDrafts.isEmpty && !store.storyDraftRecoveryLoading {
                    ContentUnavailableView(store.storyProtectedExportCount > 0 ? "发布结果待核对" : "没有待处理的草稿",
                                           systemImage: store.storyProtectedExportCount > 0 ? "hourglass" : "checkmark.circle",
                                           description: Text(store.storyProtectedExportCount > 0 ? "没有可编辑的本地原稿，请先核对原发布身份的动态。相关导出副本仍保留。" : "未发布的编辑草稿、上传失败或发布结果待核对的动态会显示在这里。"))
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(store.failedStoryDrafts) { item in
                            Button {
                                if item.requiresPublicationCheck { checking = item } else { editing = item }
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: item.draft.media.isVideo ? "video.fill" : "photo.fill")
                                        .font(.system(size: 24)).foregroundStyle(WeColors.secondary).frame(width: 40, height: 44)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(item.draft.media.caption.isEmpty ? (item.draft.media.isVideo ? "视频动态" : "照片动态") : item.draft.media.caption)
                                            .foregroundStyle(WeUIStyle.primaryText).lineLimit(2)
                                        Text("发布为：\(posterName(item.id.posterChatID))")
                                            .font(.footnote).foregroundStyle(WeColors.secondary).lineLimit(2)
                                        if item.requiresPublicationCheck {
                                            Text("发布结果待核对").font(.footnote.bold()).foregroundStyle(.orange)
                                        } else if item.isEditorDraft {
                                            Text("未发布的编辑草稿").font(.footnote.bold()).foregroundStyle(WeColors.green)
                                        }
                                        Text(FileManager.default.fileExists(atPath: item.draft.media.url.path) ? item.message : "原始素材已丢失，点击重新选择")
                                            .font(.footnote).foregroundStyle(item.requiresPublicationCheck ? .orange : (item.isEditorDraft ? WeColors.secondary : .red)).lineLimit(3)
                                        Text(item.draft.options.summary).font(.footnote).foregroundStyle(WeColors.secondary)
                                        Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(WeColors.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(WeColors.secondary)
                                }.padding(.vertical, 6).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(busy)
                                .accessibilityHint(item.requiresPublicationCheck ? "先核对是否已发布，再确认继续编辑" : (item.isEditorDraft ? "继续编辑，确认后才发布" : "重新编辑，确认后重新发布"))
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button("删除", role: .destructive) { deleting = item }.disabled(busy)
                                }
                        }
                    } footer: {
                        Text("未发布的编辑稿会自动保存在本机；原始素材与编辑内容可在重新打开 App 后恢复，退出登录会清除。结果待核对的动态可能已发布或仍在上传，请先查看原发布身份的动态和归档，避免重复发布。点击草稿只进入编辑，确认后才提交；左滑删除仅移除本地恢复副本，不会取消正在进行的上传。")
                    }
                }
            }.listStyle(.insetGrouped).scrollContentBackground(.hidden)
        }
        .background(WeColors.canvas).tint(WeColors.green).toolbar(.hidden, for: .navigationBar)
        .onAppear { store.restoreStoryDrafts(force: true) }
        .fullScreenCover(item: $editing) { item in
            TelegramMediaComposer(storyStore: store, recoveredStory: item)
        }
        .alert("请先核对发布结果", isPresented: Binding(get: { checking != nil }, set: { if !$0 { checking = nil } }), presenting: checking) { item in
            Button("已核对，继续编辑") {
                if let current = store.confirmStoryDraftForEditing(item.id) {
                    editing = current
                } else { store.showToast("草稿已变化或正在处理，请返回列表重试") }
                checking = nil
            }
            Button("取消", role: .cancel) { checking = nil }
        } message: { item in
            let name = posterName(item.id.posterChatID)
            Text("上次退出时未收到最终发布结果。这条动态可能已经发布或仍在上传。请先核对「\(name)」的动态和归档；再次提交可能产生重复动态。")
        }
        .confirmationDialog("删除这份本地草稿？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            if let deleting {
                Button("删除草稿", role: .destructive) { store.discardFailedStory(deleting.id); self.deleting = nil }
            }
            Button("取消", role: .cancel) { deleting = nil }
        } message: {
            Text("只删除本机保存的原素材和编辑记录，不会删除已发布的动态，也不会取消已经提交的上传。")
        }
    }
}
