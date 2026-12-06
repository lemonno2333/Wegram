// Shared media browsing, adapted from Telegram-iOS's SharedMediaController: a WeChat tab
// bar over per-filter paginated TDLib searches (photo/video, files, links, voice, music, GIFs).
// The store owns the paginated pages (see TelegramStore.loadSharedMediaPage); this file renders them.

import SwiftUI

/// One tab of the shared-media screen. `tdFilter` is the TDLib searchMessagesFilter* type.
enum SharedMediaFilter: String, CaseIterable, Identifiable, Hashable {
    case media, files, links, voice, music, gifs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .media: return "照片"
        case .files: return "文件"
        case .links: return "链接"
        case .voice: return "语音"
        case .music: return "音乐"
        case .gifs: return "GIF"
        }
    }

    var tdFilter: String {
        switch self {
        case .media: return "searchMessagesFilterPhotoAndVideo"
        case .files: return "searchMessagesFilterDocument"
        case .links: return "searchMessagesFilterUrl"
        case .voice: return "searchMessagesFilterVoiceNote"
        case .music: return "searchMessagesFilterAudio"
        case .gifs: return "searchMessagesFilterAnimation"
        }
    }

    /// Photo/video and GIF tabs use a square grid; the rest use WeChat cell rows.
    var isGrid: Bool { self == .media || self == .gifs }
}

/// WeChat-style shared media / files browser, opened from the chat details page.
struct SharedMediaView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    /// Called with the tapped message and the current tab's items so the gallery can page through them.
    let onOpenMedia: (MessageItem, [MessageItem]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter: SharedMediaFilter

    init(store: TelegramStore, chatID: Int64,
         initialFilter: SharedMediaFilter = .media,
         onOpenMedia: @escaping (MessageItem, [MessageItem]) -> Void) {
        self.store = store
        self.chatID = chatID
        self.onOpenMedia = onOpenMedia
        _filter = State(initialValue: initialFilter)
    }

    private var items: [MessageItem] { store.sharedMediaList(chatID: chatID, filter: filter.tdFilter) }
    private var isLoading: Bool { store.sharedMediaIsLoading(chatID: chatID, filter: filter.tdFilter) }
    private var error: String? { store.sharedMediaError(chatID: chatID, filter: filter.tdFilter) }
    private var reachedEnd: Bool { store.sharedMediaReachedEnd(chatID: chatID, filter: filter.tdFilter) }

    var body: some View {
        WegramContentRegion {
            VStack(spacing: 0) {
                WeChatSheetHeader(title: "媒体与文件", leadingTitle: "完成")
                tabBar
                Divider().overlay(WeUIStyle.separator)
                content
            }
        }
        .background(WeUIStyle.background)
        .onAppear { load(filter) }
        .onChange(of: filter) { _, value in load(value) }
    }

    private func load(_ value: SharedMediaFilter) {
        store.loadSharedMediaPage(chatID: chatID, filter: value.tdFilter)
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(SharedMediaFilter.allCases) { tab in
                    Button {
                        filter = tab
                    } label: {
                        VStack(spacing: 6) {
                            Text(tab.title)
                                .font(.subheadline.weight(filter == tab ? .semibold : .regular))
                                .foregroundStyle(filter == tab ? WeColors.green : WeUIStyle.primaryText)
                            Rectangle()
                                .fill(filter == tab ? WeColors.green : .clear)
                                .frame(width: 24, height: 2.5)
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .background(WeUIStyle.surface)
    }

    @ViewBuilder
    private var content: some View {
        if items.isEmpty {
            if isLoading {
                ProgressView().padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if error != nil || !reachedEnd {
                footer.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                EmptyState(text: emptyText).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if filter.isGrid {
            grid
        } else {
            list
        }
    }

    private var emptyText: String {
        switch filter {
        case .media: return "暂无照片或视频"
        case .files: return "暂无文件"
        case .links: return "暂无链接"
        case .voice: return "暂无语音"
        case .music: return "暂无音乐"
        case .gifs: return "暂无 GIF"
        }
    }

    private var grid: some View {
        GeometryReader { geometry in
            // Three square cells with 2pt gutters, measured in this pane/sheet.
            let cellSide = max(0, geometry.size.width - 4) / 3
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                    ForEach(items) { message in
                        Button {
                            onOpenMedia(message, items)
                        } label: {
                            gridCell(message, side: cellSide)
                        }
                        .buttonStyle(.plain)
                        .onAppear { loadMoreIfNeeded(message) }
                    }
                }
                footer
            }
        }
    }

    private func gridCell(_ message: MessageItem, side: CGFloat) -> some View {
        ZStack {
            MediaThumbnail(store: store, message: message, contentMode: .fill)
            if message.kind == .video || message.kind == .animation {
                Image(systemName: "play.fill")
                    .font(.system(size: 16)).foregroundStyle(.white)
                    .shadow(radius: 2)
            }
            if message.duration > 0 {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Text(Self.durationText(message.duration))
                            .font(.system(size: 11)).foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                }
                .padding(5)
            }
        }
        .frame(width: side, height: side)
        .clipped()
        .background(WeUIStyle.subtleFill(0.05))
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items) { message in
                    Button {
                        onOpenMedia(message, items)
                    } label: {
                        row(message)
                    }
                    .buttonStyle(WeUICellButtonStyle())
                    .onAppear { loadMoreIfNeeded(message) }
                }
            }
            footer
        }
    }

    private func row(_ message: MessageItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol(for: message))
                .font(.system(size: 20)).foregroundStyle(WeColors.green)
                .frame(width: 40, height: 40)
                .background(WeUIStyle.background, in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(rowTitle(message))
                    .font(.callout).foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                Text(rowSubtitle(message))
                    .font(.caption).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(message.date.formatted(date: .numeric, time: .omitted))
                .font(.caption).foregroundStyle(WeUIStyle.tertiaryText)
        }
        .padding(.horizontal, 16).frame(minHeight: 60)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 68) }
    }

    @ViewBuilder
    private var footer: some View {
        if isLoading {
            ProgressView().padding(.vertical, 16).frame(maxWidth: .infinity)
        } else if let error {
            VStack(spacing: 8) {
                Text(error).font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                Button("重试") { load(filter) }
            }.padding(16).frame(maxWidth: .infinity)
        } else if !reachedEnd {
            Button("加载更多") { load(filter) }.padding(16).frame(maxWidth: .infinity)
        } else if reachedEnd && !items.isEmpty {
            Text("没有更多了")
                .font(.footnote).foregroundStyle(WeUIStyle.tertiaryText)
                .padding(.vertical, 16).frame(maxWidth: .infinity)
        }
    }

    private func loadMoreIfNeeded(_ message: MessageItem) {
        guard error == nil, message.id == items.last?.id else { return }
        store.loadSharedMediaPage(chatID: chatID, filter: filter.tdFilter)
    }

    private func symbol(for message: MessageItem) -> String {
        switch message.kind {
        case .voice: return "waveform"
        case .audio: return "music.note"
        case .document: return "doc"
        default: return filter == .links ? "link" : "doc"
        }
    }

    private func rowTitle(_ message: MessageItem) -> String {
        if filter == .links, let preview = message.linkPreview, !preview.title.isEmpty {
            return preview.title
        }
        if !message.audioTitle.isEmpty { return message.audioTitle }
        return message.fileName ?? message.previewText
    }

    private func rowSubtitle(_ message: MessageItem) -> String {
        if filter == .links {
            if let preview = message.linkPreview, !preview.url.isEmpty { return preview.url }
            return message.text
        }
        var parts: [String] = []
        if !message.audioPerformer.isEmpty { parts.append(message.audioPerformer) }
        if message.duration > 0 { parts.append(Self.durationText(message.duration)) }
        if message.fileSize > 0 { parts.append(ByteCountFormatter.string(fromByteCount: message.fileSize, countStyle: .file)) }
        return parts.isEmpty ? message.previewText : parts.joined(separator: " · ")
    }

    static func durationText(_ seconds: Int) -> String {
        let m = seconds / 60, s = seconds % 60
        return String(format: "%d:%02d", m, s)
    }
}

/// Full-page chat search. Empty filtered queries browse shared content through the same
/// paginated TDLib search as keyword queries; search results always retain message IDs.
struct ChatHistorySearchView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let chat: ChatItem?
    let onSelectMessage: (Int64) -> Void
    let onOpenGallery: (MessageItem, [MessageItem]) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    // May be seeded by a tapped message hashtag.
    @State var query = ""
    @State private var filter: SharedMediaFilter?
    @State private var categoryMode = false
    @State private var senderID: Int64?
    @State private var topicID: Int32?
    @State private var showDate = false
    @State private var date = Date()
    @State private var findingDate = false
    @State private var dateError: String?
    @State private var previewDocument: URL?
    @State private var pendingDocument: MessageItem?

    private var cleanQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isLanding: Bool { cleanQuery.isEmpty && filter == nil }
    private var items: [MessageItem] { store.searchResults[chatID] ?? [] }
    private var requestKey: String { "\(query)|\(filter?.rawValue ?? "")|\(senderID ?? 0)|\(topicID ?? 0)" }
    private var members: [Int64] { store.groupMemberIDs[chatID] ?? [] }
    private let tabs: [SharedMediaFilter?] = [nil, .media, .files, .links, .music, .voice, .gifs]

    var body: some View {
        WegramContentRegion {
            VStack(spacing: 0) {
                searchHeader
                if isLanding { landing }
                else {
                    if !categoryMode { filterTabs }
                    scopes
                    results
                }
            }
        }
        .background(isLanding ? WeColors.canvas : WeUIStyle.surface, ignoresSafeAreaEdges: .bottom)
        .background(WeColors.canvas.ignoresSafeArea(edges: .top))
        .toolbar(.hidden, for: .navigationBar)
        .background(InteractivePopGesture())
        .task(id: requestKey) {
            // Invalidate old in-flight queries before the debounce, including when clearing.
            store.searchMessages("", in: chatID)
            if !cleanQuery.isEmpty {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            runSearch()
        }
        .onDisappear { pendingDocument = nil }
        .onChange(of: pendingDocument.flatMap { store.localPath(for: $0.fileID, fallback: $0.filePath) }) { _, path in
            if let path, let message = pendingDocument {
                previewDocument = DocumentPreviewSheet.previewURL(path: path, name: message.fileName)
                pendingDocument = nil
            }
        }
        .fullScreenCover(isPresented: Binding(get: { previewDocument != nil }, set: { if !$0 { previewDocument = nil } })) {
            if let url = previewDocument { DocumentPreviewSheet(url: url) }
        }
        .sheet(isPresented: $showDate) {
            VStack(spacing: 0) {
                WeChatSheetHeader(title: "按日期查找", actionTitle: findingDate ? "查找中…" : "查看",
                                  actionEnabled: !findingDate) {
                    findingDate = true
                    dateError = nil
                    store.findChatMessage(on: date, in: chatID) { messageID, error in
                        findingDate = false
                        guard showDate else { return }
                        dateError = error
                        if let messageID {
                            showDate = false
                            onSelectMessage(messageID)
                        }
                    }
                }
                DatePicker("选择日期", selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical).padding(12)
                if let dateError { GroupSettingsError(text: dateError) }
                Spacer(minLength: 0)
            }.background(WeColors.canvas)
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-WegramPreviewSearchResults") { query = "会议" }
        }
        #endif
    }

    private func runSearch() {
        store.searchMessages(query, in: chatID, filter: filter, senderID: senderID, topicID: topicID)
    }

    private func title(_ filter: SharedMediaFilter?) -> String {
        switch filter {
        case .media: return "图片与视频"
        case .music: return "音乐与音频"
        default: return filter?.title ?? "全部"
        }
    }

    private var searchHeader: some View {
        HStack(spacing: 8) {
            if categoryMode {
                Button {
                    filter = nil; query = ""; categoryMode = false; focused = false
                } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20))
                        .foregroundStyle(WeUIStyle.primaryText).frame(width: 28, height: 44)
                }.accessibilityLabel("返回搜索分类")
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 18))
                    .foregroundStyle(WeUIStyle.tertiaryText).accessibilityHidden(true)
                if categoryMode, let filter {
                    Text(title(filter)).font(.system(size: 17)).foregroundStyle(WeColors.green).fixedSize()
                }
                TextField(categoryMode ? "" : "搜索", text: $query)
                    .font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                    .focused($focused).submitLabel(.search)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .onSubmit { focused = false; runSearch() }
                    .accessibilityLabel("搜索聊天记录").accessibilityIdentifier("chat.search.query")
                if !query.isEmpty || categoryMode {
                    Button {
                        if query.isEmpty { filter = nil; categoryMode = false }
                        else { query = "" }
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17))
                            .foregroundStyle(WeUIStyle.tertiaryText).frame(width: 32, height: 44)
                    }.accessibilityLabel("清除搜索")
                }
            }
            .padding(.leading, 10).padding(.trailing, 2).frame(height: 36)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 5))
            Button("取消") { focused = false; dismiss() }
                .font(.system(size: 17)).foregroundStyle(WeUIStyle.link).frame(minWidth: 40, minHeight: 44)
                .accessibilityIdentifier("chat.search.cancel")
        }
        .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, categoryMode ? 12 : 4)
        .background(WeColors.canvas)
    }

    private var landing: some View {
        ScrollView {
            VStack(spacing: 25) {
                Text("快速搜索聊天内容").font(.system(size: 14))
                    .foregroundStyle(WeUIStyle.tertiaryText).padding(.top, 38)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 3), spacing: 5) {
                    category("日期", divider: true) { focused = false; showDate = true }
                    category("图片与视频", divider: true) { selectCategory(.media) }
                    category("文件", divider: false) { selectCategory(.files) }
                    category("链接", divider: true) { selectCategory(.links) }
                    category("音乐与音频", divider: false) { selectCategory(.music) }
                }
                .padding(.horizontal, 46)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func category(_ label: String, divider: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 16)).foregroundStyle(WeUIStyle.link)
                .lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity, minHeight: 44)
                .overlay(alignment: .trailing) {
                    if divider { Rectangle().fill(WeUIStyle.separator).frame(width: 0.5, height: 20) }
                }
        }.buttonStyle(.plain)
    }

    private func selectCategory(_ value: SharedMediaFilter) {
        filter = value; categoryMode = true; focused = false
    }

    private var filterTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(tabs, id: \.self) { tab in
                    Button { filter = tab; focused = false } label: {
                        Text(title(tab)).font(.system(size: 15, weight: filter == tab ? .semibold : .regular))
                            .foregroundStyle(filter == tab ? WeUIStyle.primaryText : WeUIStyle.secondaryText)
                            .padding(.horizontal, 6).frame(minHeight: 38)
                            .overlay(alignment: .bottom) {
                                if filter == tab { Rectangle().fill(WeUIStyle.primaryText).frame(height: 2) }
                            }
                    }
                    .accessibilityAddTraits(filter == tab ? .isSelected : [])
                }
            }.padding(.horizontal, 12)
        }.background(WeColors.canvas)
    }

    @ViewBuilder private var scopes: some View {
        if categoryMode && (filter == .music || filter == .voice) {
            HStack {
                scope("音乐", selected: filter == .music) { filter = .music }
                scope("语音", selected: filter == .voice) { filter = .voice }
                Spacer()
            }.padding(.horizontal, 16).padding(.vertical, 4).background(WeColors.canvas)
        }
        if chat?.isGroup == true && !members.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    scope("所有人", selected: senderID == nil) { senderID = nil }
                    ForEach(members, id: \.self) { userID in
                        scope(store.userNames[userID] ?? "用户", selected: senderID == userID) { senderID = userID }
                    }
                }.padding(.horizontal, 12)
            }.background(WeColors.canvas)
        }
        if chat?.isForum == true, let topics = store.forumTopics[chatID], !topics.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    scope("所有话题", selected: topicID == nil) { topicID = nil }
                    ForEach(topics) { topic in
                        scope(topic.name, selected: topicID == topic.id) { topicID = topic.id }
                    }
                }.padding(.horizontal, 12)
            }.background(WeColors.canvas)
        }
    }

    private func scope(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 13)).lineLimit(1)
                .foregroundStyle(selected ? WeColors.green : WeUIStyle.secondaryText)
                .padding(.horizontal, 8).frame(minHeight: 44)
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var results: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if categoryMode && filter == .files {
                    ForEach(fileSections, id: \.date) { section in
                        Text(section.title).font(.system(size: 14, weight: .medium))
                            .foregroundStyle(WeUIStyle.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 14)
                        ForEach(section.items) { message in fileRow(message) }
                    }
                } else {
                    ForEach(items) { message in
                        Button {
                            focused = false
                            if categoryMode && message.opensInGallery { onOpenGallery(message, items) }
                            else { onSelectMessage(message.id) }
                        } label: { resultRow(message) }
                        .buttonStyle(WeUICellButtonStyle())
                        .accessibilityIdentifier("chat.search.result.\(message.id)")
                    }
                }
                if store.chatSearchLoading.contains(chatID) {
                    ProgressView().frame(maxWidth: .infinity).padding(20)
                } else if let error = store.chatSearchErrors[chatID] {
                    GroupSettingsError(text: error)
                    Button("重试") { runSearch() }.frame(minHeight: 44)
                } else if items.isEmpty {
                    EmptyState(text: "没有找到相关聊天记录")
                } else if store.chatSearchHasMore.contains(chatID) {
                    Button("加载更多") { store.loadMoreSearchMessages(in: chatID) }
                        .foregroundStyle(WeUIStyle.link).frame(maxWidth: .infinity, minHeight: 52)
                        .onAppear { store.loadMoreSearchMessages(in: chatID) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(WeUIStyle.surface)
    }

    private func avatar(_ message: MessageItem, size: CGFloat) -> some View {
        Avatar(name: store.authorName(of: message), group: false, size: size,
               photoPath: message.senderChatID.flatMap { store.chat(by: $0)?.avatarPath }
                ?? message.senderID.flatMap { store.userAvatarPaths[$0] },
               assetName: store.disguiseAvatarAssetName(for: message))
    }

    private func resultRow(_ message: MessageItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            avatar(message, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(store.authorName(of: message)).font(.system(size: 13))
                        .foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(message.date.weChatMessageTime).font(.system(size: 12))
                        .foregroundStyle(WeUIStyle.tertiaryText).lineLimit(1)
                }
                Text(Self.highlight(message.text.isEmpty ? message.previewText : message.text, query: cleanQuery))
                    .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 16).frame(minHeight: 75, alignment: .top)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    static func highlight(_ text: String, query: String) -> AttributedString {
        var result = AttributedString(text)
        guard !query.isEmpty else { return result }
        var start = result.startIndex
        while start < result.endIndex, let range = result[start...].range(of: query, options: .caseInsensitive) {
            result[range].foregroundColor = WeColors.green
            start = range.upperBound
        }
        return result
    }

    private var fileSections: [(date: Date, title: String, items: [MessageItem])] {
        let calendar = Calendar.current
        let week = calendar.dateInterval(of: .weekOfYear, for: Date())
        let grouped = Dictionary(grouping: items) { message in
            if let week, week.contains(message.date) { return week.start }
            return calendar.dateInterval(of: .month, for: message.date)?.start ?? message.date
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN"); formatter.dateFormat = "yyyy年M月"
        return grouped.keys.sorted(by: >).map { key in
            (key, key == week?.start ? "本周" : formatter.string(from: key),
             (grouped[key] ?? []).sorted { $0.date > $1.date })
        }
    }

    private func fileDateLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: .now)).day ?? 7
        return WeChatDateFormat.string(date, (0..<7).contains(days) ? "EEEE" : "M月d日")
    }

    private func fileRow(_ message: MessageItem) -> some View {
        let path = store.localPath(for: message.fileID, fallback: message.filePath)
        let downloading = message.fileID.map { store.isFileDownloadActive($0) } ?? false
        let ext = URL(fileURLWithPath: message.fileName ?? "").pathExtension
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                avatar(message, size: 25)
                Text(store.authorName(of: message)).font(.system(size: 15)).lineLimit(1)
                Spacer(minLength: 8)
                Text(fileDateLabel(message.date))
                    .font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
            }
            Button {
                focused = false
                if let path { previewDocument = DocumentPreviewSheet.previewURL(path: path, name: message.fileName) }
                else if let id = message.fileID {
                    if downloading { pendingDocument = nil; store.cancelDownload(id) }
                    else { pendingDocument = message; store.downloadMessageFile(message) }
                }
            } label: {
                HStack(spacing: 12) {
                    FileDocumentGlyph(extensionName: ext, downloading: downloading, downloaded: path != nil)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(Self.highlight(message.fileName ?? "文件", query: cleanQuery))
                            .font(.system(size: 16)).lineLimit(2)
                        Text(ext.lowercased() + " " + ByteCountFormatter.string(fromByteCount: message.fileSize, countStyle: .file))
                            .font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                        if downloading, let id = message.fileID, let progress = store.fileProgress[id] {
                            ProgressView(value: progress.fraction).tint(WeColors.green)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(WeColors.bar, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .accessibilityHint(path != nil ? "轻点打开" : (downloading ? "轻点暂停下载" : "轻点下载并打开"))
            .contextMenu { Button("定位到聊天记录") { onSelectMessage(message.id) } }
        }
        .foregroundStyle(WeUIStyle.primaryText)
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 12)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 20) }
    }
}
