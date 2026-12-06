import SwiftUI
import AVKit

// Kept local to media flows; the rest of Wegram retains its WeChat theme.
enum TelegramMediaStyle {
    static let background = Color.black
    static let panel = Color(white: 0.10)
    static let field = Color(white: 0.18)
    static let accent = Color(red: 0.20, green: 0.62, blue: 0.96)
}

struct TelegramMediaOutput {
    let url: URL
    let isVideo: Bool
    let caption: String
    var hasSpoiler = false
}

struct MediaPickerPreviewContext {
    let title: String
    let selectedNumber: Int?
    let onToggle: () -> Void
    let onChange: (TelegramMediaDraft) -> Void
    let onClose: () -> Void
    let onMove: (Int) -> Void
}

/// Owns only exported, unsent copies. A TDLib-accepted submission takes over
/// their lifetime; a rejected request keeps the attachments ready to retry.
final class PendingChatMedia: ObservableObject {
    @Published private(set) var items: [TelegramMediaOutput] = []
    @Published private(set) var isSending = false
    // A failed or interrupted submission may still have a retryable TDLib message.
    // Keep its source until account cleanup, rather than deleting it with the composer.
    private var submittedURLs: Set<URL> = []

    func markSubmitted() { submittedURLs.formUnion(items.map(\.url)) }

    func append(_ outputs: [TelegramMediaOutput]) -> String? {
        guard !isSending else { return "正在发送，请稍候" }
        guard items.count + outputs.count <= 10 else { return "每次最多选择 10 项媒体" }
        items.append(contentsOf: outputs)
        return nil
    }

    func remove(_ url: URL) {
        guard !isSending, items.contains(where: { $0.url == url }) else { return }
        items.removeAll { $0.url == url }
        if !submittedURLs.contains(url) { try? FileManager.default.removeItem(at: url) }
    }

    func begin(caption: String) -> [TelegramMediaOutput]? {
        guard !isSending, !items.isEmpty else { return nil }
        isSending = true
        return items.enumerated().map { index, item in
            TelegramMediaOutput(url: item.url, isVideo: item.isVideo,
                                caption: index == 0 && !caption.isEmpty ? caption : item.caption, hasSpoiler: item.hasSpoiler)
        }
    }

    func complete(sent: Bool) {
        if sent { items = [] }
        isSending = false
    }

    deinit { for item in items where !submittedURLs.contains(item.url) { try? FileManager.default.removeItem(at: item.url) } }
}

/// Copies a Files-provider URL while its security scope and coordinated read are active.
/// Each copy has its own directory so the original filename survives the TDLib upload.
enum ChatAttachmentFile {
    static func copy(_ source: URL, into directory: URL) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = folder.appendingPathComponent(source.lastPathComponent)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            do {
                guard try readable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "请选择文件，不能发送文件夹"])
                }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: readable, to: target)
            } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError as NSError? {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return target
    }
}

/// Owns the imported draft, not the separate copy handed to TDLib by sendFile.
final class PendingChatFile: ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var isSending = false

    func replace(with url: URL) {
        guard !isSending else { return }
        remove()
        self.url = url
    }

    func remove() {
        guard !isSending else { return }
        if let url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        url = nil
    }

    func begin() -> URL? {
        guard !isSending, let url else { return nil }
        isSending = true
        return url
    }

    func complete(sent: Bool) {
        isSending = false
        if sent { remove() }
    }

    deinit { if let url { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) } }
}

struct PendingChatFileStrip: View {
    @ObservedObject var file: PendingChatFile

    var body: some View {
        if let url = file.url {
            HStack(spacing: 12) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 34)).foregroundStyle(WeUIStyle.link)
                    .frame(width: 42, height: 54).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(url.lastPathComponent).font(.system(size: 15)).lineLimit(2)
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                        .font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if file.isSending { ProgressView().controlSize(.small) }
                Button { file.remove() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20)).foregroundStyle(WeUIStyle.tertiaryText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("移除文件")
                .accessibilityIdentifier("chat.pendingFile.remove")
            }
            .foregroundStyle(WeUIStyle.primaryText)
            .padding(10)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .disabled(file.isSending)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("chat.pendingFile")
        }
    }
}

struct PendingChatMediaStrip: View {
    @ObservedObject var media: PendingChatMedia
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(media.items.enumerated()), id: \.element.url) { index, item in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if item.isVideo { VideoThumbnail(path: item.url.path) }
                            else { LocalPhotoThumbnail(url: item.url) }
                        }
                        .frame(width: 76, height: 76).clipped()
                        .mediaSpoiler(item.hasSpoiler)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(alignment: .bottomLeading) {
                            HStack(spacing: 3) { Image(systemName: "checkmark.circle.fill"); Text("\(index + 1)") }
                                .font(.caption.weight(.semibold)).foregroundStyle(.white)
                                .padding(4).background(WeColors.green, in: RoundedRectangle(cornerRadius: 4))
                        }
                        .accessibilityLabel("已选择第 \(index + 1) 项\(item.isVideo ? "视频" : "图片")")
                        Button { media.remove(item.url) } label: {
                            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.black.opacity(0.65))
                                .font(.system(size: 20)).frame(width: 32, height: 32)
                        }
                        .accessibilityLabel("移除第 \(index + 1) 项媒体")
                        .accessibilityIdentifier("chat.pendingMedia.remove.\(index)")
                    }
                }
            }.padding(10)
        }
        .frame(height: 96)
        .background(.white, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .disabled(media.isSending)
        .accessibilityIdentifier("chat.pendingMedia")
    }
}

struct TelegramMediaComposer: View {
    var storyStore: TelegramStore? = nil
    /// 聊天编辑模式的 store（贴纸选择等需要已装贴纸数据）。
    var editorStore: TelegramStore? = nil
    var initial: [TelegramMediaDraft] = []
    var recoveredStory: FailedStoryDraft? = nil
    var allowPhotos = true
    var allowVideos = true
    var allowsSpoilers = true
    var selectionLimit = 10
    var initialCaption: String? = nil
    var captionFormattingReference: String? = nil
    var actionTitle: String? = nil
    var prepareFromPicker = false
    var pickerPreview: MediaPickerPreviewContext? = nil
    var onSend: (([TelegramMediaOutput]) async -> String?)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var drafts: [TelegramMediaDraft] = []
    @State private var activeID: UUID?
    @State private var choosing = false
    @State private var initialized = false
    @State private var busy = false
    @State private var processingDraft = false
    @StateObject private var editorDraft = StoryEditorDraftSession()
    @State private var error: String?
    @State private var confirmDiscard = false
    @State private var confirmReplace = false
    @State private var tool: Tool?
    @State private var pickingSticker = false
    @State private var brushColors: [MediaPhotoEdits.Brush: Int] = [:]
    @State private var brush: MediaPhotoEdits.Brush = .pen
    @GestureState private var resizingBrush = false
    @State private var brushResizeTranslation: CGFloat = 0
    @State private var brushWidths: [MediaPhotoEdits.Brush: CGFloat] = [:]
    @State private var privacy = StoryPrivacy(.contacts)
    @State private var options = StoryPostOptions()
    @State private var showPrivacy = false
    @State private var showOptions = false
    @State private var showPostingIdentity = false
    @State private var postingChatID: Int64?
    @State private var postingTitle = "我的动态"
    @State private var postingAccountID: Int64 = 0
    @State private var infos: [UUID: StoryVideoEncoder.Info] = [:]
    @State private var inspecting = false
    @StateObject private var playback = TelegramMediaPlayer()
    @State private var directory = FileManager.default.temporaryDirectory.appendingPathComponent("media-editor-" + UUID().uuidString, isDirectory: true)
    @State private var captionFocused = false
    @FocusState private var textFocused: Bool
    private enum Tool { case crop, draw, text, adjust, trim, sticker }
    private var activeBrush: MediaPhotoEdits.Brush { current?.isVideo == true && brush == .blur ? .pen : brush }
    private var color: Int { brushColors[activeBrush] ?? 0 }
    private var strokeWidth: CGFloat { brushWidths[activeBrush] ?? activeBrush.defaultWidth }
    private var story: Bool { storyStore != nil }
    private var spoilersAvailable: Bool { allowsSpoilers && !story }
    private var storyChatID: Int64 { recoveredStory?.id.posterChatID ?? postingChatID ?? storyStore?.myUserID ?? 0 }
    private var personalStory: Bool { storyStore.map { storyChatID == $0.myUserID } ?? false }
    private var index: Int? { drafts.firstIndex { $0.id == activeID } }
    private var current: TelegramMediaDraft? { index.map { drafts[$0] } }
    private var editorSnapshot: StoryEditorSnapshot? {
        guard story, initialized, let media = drafts.first else { return nil }
        return StoryEditorSnapshot(chatID: storyChatID, media: media, privacy: privacy, options: options)
    }
    private var canSend: Bool { !drafts.isEmpty && !busy && !inspecting && drafts.allSatisfy { !$0.isVideo || $0.video.duration > 0 } }
    private var dirty: Bool {
        drafts.contains { item in
            item.hasSpoiler || item.photo.hasChanges || !item.caption.isEmpty || item.muted || item.video.start > 0 ||
            (item.isVideo && infos[item.id].map { abs(item.video.duration - min($0.duration, story ? 60 : $0.duration)) > 0.001 } == true)
        }
    }

    var body: some View {
        Group {
            if initialized {
                if choosing {
                    TelegramMediaPicker(story: story, editorStore: editorStore, allowPhotos: allowPhotos, allowVideos: allowVideos, allowsSpoilers: spoilersAvailable, selectionLimit: story ? 1 : selectionLimit, directory: directory,
                        onCancel: { if prepareFromPicker || drafts.isEmpty { dismiss() } else { choosing = false } },
                        onSelect: { items in
                            let caption = initialCaption.map { drafts.first?.caption ?? $0 }
                            drafts = items
                            if let caption, drafts.count == 1 { drafts[0].caption = caption }
                            activeID = items.first?.id; choosing = prepareFromPicker; tool = nil; error = nil
                            if prepareFromPicker { Task { await inspectVideos(); await submit() } }
                        })
                } else { editor }
            } else { Color.black.overlay { ProgressView().tint(.white) } }
        }
        .disabled(choosing && (busy || inspecting))
        .overlay {
            if choosing && (busy || inspecting) {
                Color.black.opacity(0.5).ignoresSafeArea().overlay {
                    ProgressView("正在准备媒体…").tint(.white).foregroundStyle(.white)
                }
            }
        }
        .overlay(alignment: .top) {
            if choosing, let error {
                Text(error).font(.footnote).foregroundStyle(.red).padding(10)
                    .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 8)).padding(.top, 50)
            }
        }
        .onChange(of: resizingBrush) { _, resizing in if !resizing { brushResizeTranslation = 0 } }
        .onChange(of: drafts) { _, items in if let item = items.first { pickerPreview?.onChange(item) } }
        // Keep the dark palette local to this flow. A preferredColorScheme can
        // update the presentation's hosting window and flash the light chat dark.
        .environment(\.colorScheme, .dark).tint(TelegramMediaStyle.accent)
        .interactiveDismissDisabled(busy || dirty || (story && !drafts.isEmpty))
        .task {
            guard !initialized else { return }
            do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            catch { self.error = "无法创建编辑草稿：\(error.localizedDescription)" }
            var starting = recoveredStory.map {
                FileManager.default.fileExists(atPath: $0.draft.media.url.path) ? [$0.draft.media] : []
            } ?? initial
            #if DEBUG
            if pickerPreview == nil, editorStore?.isPreview == true,
               ProcessInfo.processInfo.arguments.contains("-WegramPreviewAlbumCompose") {
                starting = PreviewData.composerPhotos.enumerated().map { index, url in
                    var draft = TelegramMediaDraft(url: url, isVideo: false)
                    draft.caption = index == 0 ? "双图发送测试" : ""
                    return draft
                }
            }
            #endif
            if !spoilersAvailable { for i in starting.indices { starting[i].hasSpoiler = false } }
            drafts = starting; activeID = starting.first?.id; choosing = starting.isEmpty
            if let recoveredStory { privacy = recoveredStory.draft.privacy; options = recoveredStory.draft.options }
            if let store = storyStore {
                postingAccountID = store.myUserID
                postingChatID = recoveredStory?.id.posterChatID ?? store.myUserID
                editorDraft.configure(store: store, recovered: recoveredStory)
                if !personalStory {
                    postingTitle = store.chat(by: storyChatID)?.title ?? "频道或群组 \(storyChatID)"
                    store.loadStoryPostingIdentity(chatID: storyChatID) { identity, _ in
                        guard store.myUserID == postingAccountID, let identity, identity.id == storyChatID else { return }
                        postingTitle = identity.title
                    }
                }
            }
            initialized = true
            editorDraft.changed(editorSnapshot)
        }
        .onDisappear {
            playback.teardown()
            if story { editorDraft.changed(editorSnapshot); editorDraft.end(directory: directory) }
            else { try? FileManager.default.removeItem(at: directory) }
        }
        .onChange(of: editorSnapshot) { _, snapshot in editorDraft.changed(snapshot) }
        .onChange(of: scenePhase) { _, phase in
            if story && phase != .active { editorDraft.flushInBackground(editorSnapshot) }
        }
        .onChange(of: editorDraft.invalidated) { _, invalidated in if invalidated { dismiss() } }
        .confirmationDialog(story ? "保存此次动态编辑？" : "放弃此次编辑？", isPresented: $confirmDiscard, titleVisibility: .visible) {
            if story {
                Button("保存草稿并退出") { saveDraftAndExit() }
                Button("放弃草稿", role: .destructive) { discardDraftAndExit() }
            } else {
                Button("放弃编辑", role: .destructive) { dismiss() }
            }
            Button("继续编辑", role: .cancel) {}
        } message: {
            if story { Text("草稿仅保存在本机。放弃会删除这份本地草稿，不会删除已发布的动态或取消已提交的上传。") }
        }
        .confirmationDialog("更换媒体将放弃当前编辑", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("更换媒体", role: .destructive) { choosing = true }
            Button("继续编辑", role: .cancel) {}
        }
        .sheet(isPresented: $showPrivacy) {
            if let store = storyStore { StoryAudienceSheet(store: store, initial: privacy, telegramStyle: true) { privacy = $0 } }
        }
        .sheet(isPresented: $showOptions) {
            if let store = storyStore { StoryPostOptionsSheet(store: store, initial: options, telegramStyle: true, personalStory: personalStory) { options = $0 } }
        }
        .sheet(isPresented: $showPostingIdentity) {
            if let store = storyStore {
                StoryPostingIdentitySheet(store: store, selectedChatID: storyChatID) { identity in
                    postingChatID = identity.id; postingTitle = identity.title
                }
            }
        }
        .onChange(of: error) { _, value in if let value { UIAccessibility.post(notification: .announcement, argument: value) } }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geometry in
                ZStack {
                    Color.black
                    if let i = index {
                        if drafts[i].isVideo {
                            TelegramVideoCanvas(url: drafts[i].url, edits: $drafts[i].photo, drawing: tool == .draw, movingText: tool == .text, movingSticker: tool == .sticker, color: color, brush: activeBrush, strokeWidth: strokeWidth, previewBrushSize: resizingBrush && tool == .draw, range: drafts[i].video, muted: drafts[i].muted,
                                                paused: (drafts[i].hasSpoiler && tool == nil) || busy || choosing || showPrivacy || showOptions || showPostingIdentity || captionFocused || tool != nil, playback: playback, concealsSpoiler: drafts[i].hasSpoiler && tool == nil)
                                .id(drafts[i].id)
                        } else {
                            TelegramPhotoCanvas(url: drafts[i].url, edits: $drafts[i].photo,
                                drawing: tool == .draw, movingText: tool == .text, movingSticker: tool == .sticker, cropping: tool == .crop, color: color, brush: activeBrush, strokeWidth: strokeWidth, previewBrushSize: resizingBrush && tool == .draw, concealsSpoiler: drafts[i].hasSpoiler && tool == nil)
                                .id(drafts[i].id)
                        }
                    }
                    if inspecting { ProgressView().tint(.white) }
                }
                .frame(width: story ? min(geometry.size.width, geometry.size.height * 9 / 16) : geometry.size.width,
                       height: story ? min(geometry.size.height, geometry.size.width * 16 / 9) : geometry.size.height)
                .clipShape(RoundedRectangle(cornerRadius: story ? 14 : 0))
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .frame(maxWidth: story ? 520 : .infinity)
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
                guard pickerPreview != nil, tool == nil, !captionFocused,
                      abs(value.translation.width) > abs(value.translation.height) * 1.3 else { return }
                pickerPreview?.onMove(value.translation.width < 0 ? 1 : -1)
            }, including: pickerPreview == nil || tool != nil ? .none : .all)
            .overlay(alignment: .topTrailing) {
                if current?.isVideo == true, let i = index, infos[drafts[i].id]?.hasAudio == true {
                    icon(drafts[i].muted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: drafts[i].muted ? "取消静音" : "静音视频") { drafts[i].muted.toggle() }
                        .background(.black.opacity(0.5), in: Circle()).padding(12)
                }
            }
            if let i = index, let info = infos[drafts[i].id], drafts[i].isVideo {
                TelegramVideoTimeline(url: drafts[i].url, sourceDuration: info.duration, maximum: story ? 60 : info.duration, range: $drafts[i].video, playback: playback,
                                      resumeAfterInteraction: !drafts[i].hasSpoiler && !busy && !choosing && !showPrivacy && !showOptions && !showPostingIdentity && !captionFocused && tool == nil)
                    .disabled(tool != nil || captionFocused || showPrivacy || showOptions || showPostingIdentity)
                    .padding(.horizontal, 12).padding(.top, 8)
            }
            if let i = index, tool != nil { photoTools(i) }
            if !captionFocused { toolsBar }
            if drafts.count > 1 { selectionStrip }
            if let pickerPreview {
                Button("完成", action: pickerPreview.onClose)
                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityIdentifier("mediaPreviewDone")
            } else { footer }
        }
        .foregroundStyle(.white).background(.black)
        .disabled(busy)
        .overlay { if busy { Color.black.opacity(0.35).ignoresSafeArea().overlay { VStack(spacing: 12) { ProgressView().tint(.white); Text(processingDraft ? "正在处理本地草稿…" : (story ? "正在处理并提交…" : "正在准备媒体…")).font(.subheadline) }.padding(24).background(TelegramMediaStyle.panel, in: RoundedRectangle(cornerRadius: 16)) } } }
        .task(id: drafts.map(\.id)) { await inspectVideos() }
        .sheet(isPresented: $pickingSticker) {
            EditorStickerPickerSheet(store: editorStore ?? storyStore) { sticker in
                pickingSticker = false
                if let i = index {
                    drafts[i].photo.addSticker(fileID: sticker.id, emoji: sticker.emoji,
                                              imageData: stickerImageData(sticker))
                }
            }
        }
    }

    private var header: some View {
        HStack {
            icon("xmark", label: pickerPreview == nil ? "关闭编辑器" : "返回最近项目") {
                if let pickerPreview { pickerPreview.onClose() }
                else if dirty || (story && current != nil) { confirmDiscard = true }
                else { dismiss() }
            }
            Spacer()
            if let pickerPreview {
                Text(pickerPreview.title).font(.headline)
            } else {
            Button { captionFocused = false; if dirty { confirmReplace = true } else { choosing = true } } label: {
                HStack(spacing: 5) { Text(story ? "动态" : "照片和视频").font(.headline); Image(systemName: "chevron.down").font(.caption.weight(.semibold)) }
                    .frame(minHeight: 44)
            }.foregroundStyle(.white).accessibilityLabel("更换照片或视频")
            }
            Spacer()
            if spoilersAvailable, current != nil { spoilerMenu }
            if let pickerPreview {
                Button(action: pickerPreview.onToggle) {
                    ZStack {
                        Circle().fill(pickerPreview.selectedNumber == nil ? .clear : TelegramMediaStyle.accent)
                        Circle().strokeBorder(.white, lineWidth: 1.5)
                        if let number = pickerPreview.selectedNumber { Text("\(number)").font(.system(size: 14, weight: .semibold)) }
                    }.frame(width: 26, height: 26).frame(width: 44, height: 44)
                }
                .accessibilityLabel(pickerPreview.selectedNumber == nil ? "选中当前图片" : "取消选中当前图片")
                .accessibilityValue(pickerPreview.selectedNumber.map { "已选中，第 \($0) 项" } ?? "未选中")
                .accessibilityIdentifier("mediaPreviewSelection")
            } else if story {
                Button { captionFocused = false; showOptions = true } label: {
                    HStack(spacing: 4) { Image(systemName: "timer"); Text("\(options.activePeriod / 3600)h").monospacedDigit() }
                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 10).frame(minHeight: 44)
                }.foregroundStyle(.white).accessibilityLabel("发布设置，\(options.summary)").accessibilityIdentifier("storyPostOptions")
            } else if !spoilersAvailable { Color.clear.frame(width: 44, height: 44).accessibilityHidden(true) }
        }.padding(.horizontal, 6)
    }

    private var spoilerMenu: some View {
        Menu {
            if let i = index {
                Button(drafts[i].hasSpoiler ? "移除遮罩" : "添加遮罩（防剧透）",
                       systemImage: drafts[i].hasSpoiler ? "eye" : "eye.slash") {
                    captionFocused = false
                    drafts[i].hasSpoiler.toggle()
                }
                if drafts.count > 1 {
                    let add = drafts.contains { !$0.hasSpoiler }
                    Button(add ? "全部添加遮罩" : "全部移除遮罩", systemImage: "square.on.square") {
                        captionFocused = false
                        for position in drafts.indices { drafts[position].hasSpoiler = add }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 22)).frame(width: 44, height: 44)
        }
        .accessibilityLabel("媒体选项")
        .accessibilityValue(current?.hasSpoiler == true ? "已添加防剧透遮罩" : "未添加遮罩")
        .accessibilityIdentifier("mediaSpoilerOptions")
        .disabled(tool != nil)
    }

    /// 贴纸缩略图位图（编辑器预览与照片导出烘制共用）；webp/tgs 的缩略图是静态图。
    private func stickerImageData(_ sticker: StickerItem) -> Data? {
        for path in [sticker.thumbnailPath, sticker.path].compactMap({ $0 }) {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) { return data }
        }
        return nil
    }

    private var toolsBar: some View {
        HStack {
            if current?.isVideo == false {
                toolButton(.crop, symbol: "crop.rotate", label: "裁剪")
                Spacer()
                toolButton(.adjust, symbol: "slider.horizontal.3", label: "调节")
                Spacer()
                toolButton(.draw, symbol: "pencil.tip.crop.circle", label: "涂鸦")
                Spacer()
                toolButton(.text, symbol: "textformat", label: "文字")
                Spacer()
                toolButton(.sticker, symbol: "sticker", label: "贴纸")
            } else {
                Spacer()
                toolButton(.draw, symbol: "pencil.tip.crop.circle", label: "涂鸦")
                Spacer()
                toolButton(.text, symbol: "textformat", label: "文字")
                if story {
                    // 视频（story）贴纸经服务端叠加；聊天视频不支持贴纸。
                    Spacer()
                    toolButton(.sticker, symbol: "sticker", label: "贴纸")
                }
            }
        }.padding(.horizontal, 24).frame(minHeight: 48)
    }

    @ViewBuilder private func photoTools(_ i: Int) -> some View {
        VStack(spacing: 8) {
            HStack {
                if tool == .text {
                    if drafts[i].photo.textLayers.count > 1 {
                        Menu {
                            ForEach(Array(drafts[i].photo.textLayers.enumerated()), id: \.element.id) { position, layer in
                                Button {
                                    textFocused = false; drafts[i].photo.selectedTextID = layer.id
                                } label: {
                                    Label("\(position + 1). \(layer.text.isEmpty ? "空白文字" : String(layer.text.prefix(24)))",
                                        systemImage: drafts[i].photo.selectedText?.id == layer.id ? "checkmark" : "textformat")
                                }
                            }
                        } label: {
                            Text("文字 \((drafts[i].photo.textLayers.firstIndex { $0.id == drafts[i].photo.selectedText?.id } ?? 0) + 1) / \(drafts[i].photo.textLayers.count)")
                                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        }.accessibilityLabel("选择画面文字")
                    } else { Text("文字").font(.subheadline.weight(.semibold)) }
                } else if tool == .sticker {
                    Text("贴纸").font(.subheadline.weight(.semibold))
                } else {
                    Text(tool == .crop ? "裁剪和旋转" : tool == .adjust ? "调节" : "涂鸦").font(.subheadline.weight(.semibold))
                }
                Spacer()
                if tool == .sticker {
                    icon("plus", label: "选择贴纸") { textFocused = false; pickingSticker = true }
                    icon("trash", label: "删除当前贴纸") { drafts[i].photo.deleteSelectedSticker() }
                        .disabled(drafts[i].photo.stickerLayers.isEmpty)
                }
                if tool == .text {
                    icon("plus", label: "新增文字") { drafts[i].photo.addText(); textFocused = true }
                    icon("trash", label: "删除当前文字") { textFocused = false; drafts[i].photo.deleteSelectedText(); if drafts[i].photo.selectedText == nil { drafts[i].photo.addText() } }
                        .disabled(drafts[i].photo.textLayers.count == 1 && drafts[i].photo.text.isEmpty)
                }
                if tool == .draw {
                    icon("arrow.uturn.backward", label: "撤销笔画") { drafts[i].photo.undoStroke() }
                        .disabled(drafts[i].photo.strokes.isEmpty)
                    icon("arrow.uturn.forward", label: "重做笔画") { drafts[i].photo.redoStroke() }
                        .disabled(drafts[i].photo.undoneStrokes.isEmpty)
                }
                Button("完成") { tool = nil; captionFocused = false; textFocused = false }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            switch tool {
            case .crop:
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(MediaPhotoEdits.Crop.allCases, id: \.self) { crop in
                            Button(crop.title) { drafts[i].photo.selectCropPreset(crop) }
                                .font(.subheadline).padding(.horizontal, 12).frame(minHeight: 44)
                                .background(drafts[i].photo.crop == crop ? TelegramMediaStyle.accent : TelegramMediaStyle.field, in: Capsule())
                                .accessibilityAddTraits(drafts[i].photo.crop == crop ? .isSelected : [])
                        }
                        icon("rotate.left", label: "向左旋转 90 度") { drafts[i].photo.rotateLeft() }
                        icon("arrow.left.and.right.righttriangle.left.righttriangle.right", label: "水平翻转") { drafts[i].photo.toggleMirror() }
                    }
                }
                HStack {
                    Text("拖动框内移动 · 拖动边角调整大小").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("重置") { drafts[i].photo.resetCrop() }.font(.footnote).frame(minHeight: 44)
                }
            case .adjust:
                HStack { Text("亮度").font(.footnote).frame(width: 44); Slider(value: $drafts[i].photo.brightness, in: -0.4...0.4) { Text("亮度") }; Text(drafts[i].photo.brightness.formatted(.number.precision(.fractionLength(2)))).font(.caption.monospacedDigit()).frame(width: 38) }
                HStack { Text("饱和度").font(.footnote).frame(width: 44); Slider(value: $drafts[i].photo.saturation, in: 0...2) { Text("饱和度") }; Button("重置") { drafts[i].photo.brightness = 0; drafts[i].photo.saturation = 1 }.font(.footnote).frame(minHeight: 44) }
            case .text:
                TextField("输入文字", text: $drafts[i].photo.text, axis: .vertical).lineLimit(1...3)
                    .focused($textFocused)
                    .padding(10).background(TelegramMediaStyle.field, in: RoundedRectangle(cornerRadius: 10)).accessibilityLabel("画面文字")
                HStack(spacing: 12) {
                    Menu {
                        Picker("文字字体", selection: $drafts[i].photo.textFont) {
                            ForEach(MediaPhotoEdits.TextFont.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Text(drafts[i].photo.textFont.rawValue)
                            .font(Font(drafts[i].photo.textFont.font(size: 16)))
                            .frame(minWidth: 60, minHeight: 44)
                    }.accessibilityLabel("文字字体").accessibilityValue(drafts[i].photo.textFont.rawValue)
                    Menu {
                        Picker("文字样式", selection: $drafts[i].photo.textStyle) {
                            ForEach(MediaPhotoEdits.TextStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Text(drafts[i].photo.textStyle.rawValue).font(.subheadline.weight(.semibold))
                            .frame(minWidth: 80, minHeight: 44)
                    }.accessibilityLabel("文字样式").accessibilityValue(drafts[i].photo.textStyle.rawValue)
                    Spacer(minLength: 0)
                    Menu {
                        Picker("文字对齐", selection: $drafts[i].photo.textAlignment) {
                            ForEach(MediaPhotoEdits.TextAlignment.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Image(systemName: drafts[i].photo.textAlignment.symbol).font(.system(size: 21))
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel("文字对齐").accessibilityValue(drafts[i].photo.textAlignment.rawValue)
                }.foregroundStyle(.white)
                palette(selected: drafts[i].photo.textColor) { drafts[i].photo.textColor = $0 }
                HStack {
                    Text("拖动移动 · 双指缩放和旋转").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("重置位置") {
                        drafts[i].photo.textPosition = CGPoint(x: 0.5, y: 0.5)
                        drafts[i].photo.textScale = 1; drafts[i].photo.textRotation = 0
                    }.font(.footnote).frame(minHeight: 44)
                }
            case .draw:
                HStack(spacing: 0) {
                    ForEach(MediaPhotoEdits.Brush.available(isVideo: current?.isVideo == true), id: \.self) { value in
                        Button { brush = value } label: {
                            drawingTool(value)
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                        }.foregroundStyle(.white).accessibilityLabel(value.rawValue)
                            .accessibilityAddTraits(activeBrush == value ? .isSelected : [])
                            .accessibilityValue(String(format: "%.1f%% 画面宽度", (brushWidths[value] ?? value.defaultWidth) * 100))
                            .accessibilityHint(activeBrush == value ? "上下拖动调整大小" : "轻点选择工具")
                            .accessibilityAdjustableAction { direction in
                                brush = value
                                let width = brushWidths[value] ?? value.defaultWidth
                                brushWidths[value] = min(0.12, max(0.003, width + (direction == .increment ? 0.005 : -0.005)))
                            }
                            .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                                .updating($resizingBrush) { _, state, _ in state = true }
                                .onChanged { drag in
                                    // Official ToolsComponent maps 200 points to the full size range.
                                    let delta = drag.translation.height - brushResizeTranslation
                                    brushResizeTranslation = drag.translation.height
                                    brushWidths[value] = min(0.12, max(0.003, strokeWidth - delta / 200 * (0.12 - 0.003)))
                                }, including: activeBrush == value ? .all : .none)

                    }
                }
                if activeBrush.usesColor { palette(selected: color) { brushColors[activeBrush] = $0 } }
                else { Text(activeBrush == .blur ? "涂抹模糊照片，保留文字" : "擦除涂鸦，保留原图和文字").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading) }
            default: EmptyView()
            }
        }.padding(.horizontal, 16).padding(.bottom, 8).background(TelegramMediaStyle.panel)
    }
    private func drawingTool(_ value: MediaPhotoEdits.Brush) -> some View {
        let name: String
        switch value {
        case .pen: name = "Pen"
        case .arrow: name = "Arrow"
        case .marker: name = "Marker"
        case .neon: name = "Neon"
        case .blur: name = "Blur"
        case .eraser: name = "Eraser"
        }
        let tint = Color(uiColor: MediaPhotoEdits.colors[brushColors[value] ?? 0])
        let tipAbove = value == .pen || value == .arrow
        return ZStack(alignment: .top) {
            Image("TGDrawingTool\(name)Shadow").resizable().frame(width: 36, height: 132)
            ZStack(alignment: .top) {
                if value != .eraser && !tipAbove {
                    if value == .blur { Image("TGDrawingToolBlurTip").resizable() }
                    else { Image("TGDrawingTool\(name)Tip").renderingMode(.template).resizable().foregroundStyle(tint) }
                }
                Image("TGDrawingTool\(name)").resizable()
                if tipAbove {
                    Image("TGDrawingTool\(name)Tip").renderingMode(.template).resizable().foregroundStyle(tint)
                }
                if value.usesColor {
                    RoundedRectangle(cornerRadius: 1.5).fill(tint)
                        .frame(width: 25.5, height: 18).offset(y: 48)
                }
            }.frame(width: 30, height: 132)
        }.frame(width: 36, height: 132).offset(y: activeBrush == value ? 0 : 12)
            .frame(height: 76, alignment: .top).clipped()
            .accessibilityHidden(true)
    }
    private func palette(selected: Int, _ select: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<MediaPhotoEdits.colors.count, id: \.self) { value in
                Button { select(value) } label: {
                    Circle().fill(Color(uiColor: MediaPhotoEdits.colors[value])).frame(width: 24, height: 24)
                        .padding(3).overlay { Circle().strokeBorder(selected == value ? .white : .clear, lineWidth: 2) }.frame(maxWidth: .infinity, minHeight: 44)
                }.accessibilityLabel(["白色", "黑色", "红色", "黄色", "绿色", "蓝色", "紫色"][value]).accessibilityAddTraits(selected == value ? .isSelected : [])
            }
        }
    }
    private var selectionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(drafts.enumerated()), id: \.element.id) { position, item in
                    Button { captionFocused = false; textFocused = false; activeID = item.id; tool = nil } label: {
                        ZStack(alignment: .bottomTrailing) {
                            Group {
                                if item.isVideo { VideoThumbnail(path: item.url.path).scaledToFill() }
                                else { LocalPhotoThumbnail(url: item.url) }
                            }.mediaSpoiler(item.hasSpoiler)
                            Text("\(position + 1)").font(.caption2.weight(.bold)).padding(4).background(TelegramMediaStyle.accent, in: Circle())
                        }.frame(width: 52, height: 58).clipped().clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(item.id == activeID ? TelegramMediaStyle.accent : .clear, lineWidth: 2) }
                    }.accessibilityLabel("第 \(position + 1) 项，\(item.isVideo ? "视频" : "照片")")
                        .accessibilityValue(item.hasSpoiler ? "已添加防剧透遮罩" : "未添加遮罩")
                        .accessibilityIdentifier("mediaSelection.\(position)")
                        .accessibilityAddTraits(item.id == activeID ? .isSelected : [])
                        .contextMenu { Button("移除", role: .destructive) { remove(item.id) } }
                }
            }.padding(.horizontal, 12).padding(.vertical, 6)
        }
    }
    private var footer: some View {
        VStack(spacing: 10) {
            if story, current != nil {
                if let message = editorDraft.error {
                    Button { editorDraft.retry() } label: {
                        Text(message + " · 重试保存").font(.footnote).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.foregroundStyle(.orange).accessibilityLabel("草稿保存失败，重试保存。\(message)")
                } else if editorDraft.saving {
                    ProgressView("正在保存草稿…").font(.caption).tint(.white)
                } else {
                    Text(editorDraft.hasPendingChanges || editorDraft.savedDate == nil ? "等待保存草稿…" : "草稿已保存到本机")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.45)).frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("mediaEditorError") }
            if let captionFormattingReference, current?.caption != captionFormattingReference {
                Text("修改后的说明会以纯文本保存，原有文字格式会移除。")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .bottom, spacing: 10) {
                if let i = index {
                    MessageComposer(text: $drafts[i].caption, placeholder: "添加说明…", focus: $captionFocused, maxLines: 4, textColor: .white, allowsFormatting: !story && captionFormattingReference == nil).padding(.horizontal, 14).padding(.vertical, 12)
                        .background(TelegramMediaStyle.field, in: RoundedRectangle(cornerRadius: 22)).accessibilityLabel("媒体说明")
                }
                if !story {
                    Button { captionFocused = false; textFocused = false; Task { await submit() } } label: {
                        if let actionTitle {
                            Text(actionTitle).font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 48)
                                .background(TelegramMediaStyle.accent, in: Capsule())
                        } else { ZStack(alignment: .topTrailing) {
                            Image(systemName: "arrow.up").font(.system(size: 23, weight: .semibold)).frame(width: 48, height: 48).background(TelegramMediaStyle.accent, in: Circle())
                            if drafts.count > 1 { Text("\(drafts.count)").font(.caption2.bold()).padding(4).background(.white, in: Circle()).foregroundStyle(TelegramMediaStyle.accent).offset(x: 3, y: -3) }
                        } }
                    }.disabled(!canSend).opacity(canSend ? 1 : 0.4).accessibilityLabel(actionTitle ?? "发送\(drafts.count)项媒体").accessibilityIdentifier("mediaEditorSend")
                }
            }
            if story {
                Button {
                    captionFocused = false; textFocused = false; showPostingIdentity = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: personalStory ? "person.crop.circle" : "megaphone").accessibilityHidden(true)
                        Text("发布为：\(postingTitle)").multilineTextAlignment(.leading).lineLimit(2)
                        Spacer(minLength: 4)
                        Image(systemName: recoveredStory == nil ? "chevron.down" : "lock.fill").font(.caption).accessibilityHidden(true)
                    }
                    .font(.subheadline).frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 14)
                    .background(TelegramMediaStyle.field, in: RoundedRectangle(cornerRadius: 12))
                }
                .foregroundStyle(.white).disabled(busy || recoveredStory != nil)
                .accessibilityLabel("发布身份，\(postingTitle)")
                .accessibilityHint(recoveredStory == nil ? "选择个人账号、频道或群组" : "恢复草稿保留原发布身份，不能切换")
                HStack(spacing: 8) {
                    if personalStory {
                        Button { captionFocused = false; showPrivacy = true } label: {
                            HStack(spacing: 6) { Image(systemName: "person.2.fill"); Text(privacy.summary).lineLimit(2); Image(systemName: "chevron.down").font(.caption) }
                                .font(.subheadline.weight(.medium)).frame(minHeight: 44).padding(.horizontal, 14)
                                .background(TelegramMediaStyle.field, in: Capsule())
                        }.foregroundStyle(.white).accessibilityLabel("谁可以看，\(privacy.summary)")
                    } else {
                        Text("按频道或群组访问权限展示")
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button { captionFocused = false; textFocused = false; Task { await submit() } } label: {
                        HStack(spacing: 6) { Text("发布动态"); Image(systemName: "arrow.up") }.font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18).frame(minHeight: 44).background(TelegramMediaStyle.accent, in: Capsule())
                    }.disabled(!canSend).opacity(canSend ? 1 : 0.4).accessibilityIdentifier("mediaEditorSend")
                }
            }
        }.padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 10)
            .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成") { captionFocused = false; textFocused = false } } }
    }
    private func icon(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 21, weight: .regular)).frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel(label)
    }
    private func toolButton(_ value: Tool, symbol: String, label: String) -> some View {
        icon(symbol, label: label) {
            tool = tool == value ? nil : value; captionFocused = false; textFocused = false
            if tool == .text, let i = index, drafts[i].photo.selectedText == nil { drafts[i].photo.addText() }
        }
            .foregroundStyle(tool == value ? TelegramMediaStyle.accent : .white)
            .accessibilityAddTraits(tool == value ? .isSelected : [])
    }
    private func remove(_ id: UUID) {
        guard !busy else { return }
        drafts.removeAll { $0.id == id }
        if activeID == id { activeID = drafts.first?.id }
        if drafts.isEmpty { choosing = true }
    }
    private func inspectVideos() async {
        let pending = drafts.filter { $0.isVideo && infos[$0.id] == nil }
        inspecting = !pending.isEmpty
        for item in pending {
            do {
                let info = try await StoryVideoEncoder.inspect(item.url)
                try Task.checkCancellation()
                guard let i = drafts.firstIndex(where: { $0.id == item.id }) else { continue }
                infos[item.id] = info
                drafts[i].video = item.video.duration > 0
                    ? item.video.clamped(to: info.duration, maximum: story ? 60 : info.duration)
                    : MediaVideoRange(duration: min(info.duration, story ? 60 : info.duration))
            } catch {
                if Task.isCancelled { return }
                self.error = "无法读取视频：\(error.localizedDescription)"
            }
        }
        inspecting = false
    }
    @MainActor private func submit() async {
        guard canSend else { return }
        busy = true; error = nil
        defer { busy = false }
        var exports: [URL] = []
        do {
            if let store = storyStore, let item = drafts.first {
                let targetChatID = storyChatID, accountID = postingAccountID
                guard targetChatID != 0, accountID > 0, store.myUserID == accountID, store.stage == .ready else {
                    error = "登录状态已变化，请重新打开编辑器"; return
                }
                processingDraft = true
                let (savedID, saveError) = await editorDraft.flush(editorSnapshot)
                processingDraft = false
                guard saveError == nil, let savedID else { error = saveError ?? "无法保存最新草稿，请重试"; return }
                editorDraft.suspendForPublishing()
                let failure: String? = await withCheckedContinuation { continuation in
                    if item.isVideo {
                        Task { @MainActor in
                            do {
                                let annotated = item.photo.hasText || !item.photo.strokes.isEmpty
                                let url = annotated ? try await TelegramMediaRendering.exportVideo(item, directory: directory) : item.url
                                defer { if annotated { try? FileManager.default.removeItem(at: url) } }
                                let selection = StoryVideoSelection(start: annotated ? 0 : item.video.start, duration: item.video.duration)
                                let message: String? = await withCheckedContinuation { finished in
                                    guard store.myUserID == accountID, store.stage == .ready else {
                                        finished.resume(returning: "登录状态已变化，请重新打开编辑器"); return
                                    }
                                    store.postVideoStory(chatID: targetChatID, url: url,
                                        selection: selection, muted: item.muted,
                                        caption: item.caption, privacy: privacy, options: options, sourceDraft: item, replacingFailedStory: savedID) { finished.resume(returning: $0) }
                                }
                                continuation.resume(returning: message)
                            } catch { continuation.resume(returning: "无法导出视频：\(error.localizedDescription)") }
                        }
                    } else {
                        Task { @MainActor in
                            do {
                                let dir = directory
                                let url = try await Task.detached(priority: .userInitiated) { try TelegramMediaRendering.exportPhoto(item, directory: dir) }.value
                                guard store.myUserID == accountID, store.stage == .ready else {
                                    try? FileManager.default.removeItem(at: url)
                                    continuation.resume(returning: "登录状态已变化，请重新打开编辑器"); return
                                }
                                store.postPhotoStory(chatID: targetChatID, url: url, caption: item.caption, privacy: privacy, options: options, sourceDraft: item, replacingFailedStory: savedID) { message in
                                    try? FileManager.default.removeItem(at: url); continuation.resume(returning: message)
                                }
                            } catch { continuation.resume(returning: "无法导出照片：\(error.localizedDescription)") }
                        }
                    }
                }
                if let failure { error = failure; editorDraft.resumeAfterPublicationFailure() } else { dismiss() }
            } else if let onSend {
                let outputDirectory = editorStore?.outgoingDirectory ?? FileManager.default.temporaryDirectory.appendingPathComponent("WegramMediaExports", isDirectory: true)
                try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
                var outputs: [TelegramMediaOutput] = []
                for item in drafts {
                    let url: URL
                    if item.isVideo { url = try await TelegramMediaRendering.exportVideo(item, directory: outputDirectory) }
                    else { url = try await Task.detached(priority: .userInitiated) { try TelegramMediaRendering.exportPhoto(item, directory: outputDirectory) }.value }
                    exports.append(url); outputs.append(TelegramMediaOutput(url: url, isVideo: item.isVideo, caption: item.caption, hasSpoiler: spoilersAvailable && item.hasSpoiler))
                }
                if let message = await onSend(outputs) {
                    exports.forEach { try? FileManager.default.removeItem(at: $0) }; error = message
                } else { dismiss() }
            }
        } catch {
            exports.forEach { try? FileManager.default.removeItem(at: $0) }
            self.error = "无法准备媒体：\(error.localizedDescription)"
        }
    }

    private func saveDraftAndExit() {
        guard !busy else { return }
        busy = true; processingDraft = true; error = nil
        Task { @MainActor in
            let (_, message) = await editorDraft.flush(editorSnapshot)
            busy = false; processingDraft = false
            if let message { error = message } else { dismiss() }
        }
    }

    private func discardDraftAndExit() {
        guard !busy else { return }
        busy = true; processingDraft = true; error = nil
        editorDraft.discard { success in
            busy = false; processingDraft = false
            if success { dismiss() } else { error = editorDraft.error ?? "无法放弃草稿，请重试" }
        }
    }
}

private struct LocalPhotoThumbnail: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        ZStack { Color(white: 0.15); if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .task(id: url) { image = try? await Task.detached { try TelegramMediaRendering.image(at: url) }.value }
    }
}

struct TelegramMediaSheetHeader: View {
    let title: String
    var cancelEnabled = true
    var actionTitle = "完成"
    var actionEnabled = true
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        HStack {
            Button("取消") { dismiss() }.foregroundStyle(TelegramMediaStyle.accent.opacity(cancelEnabled ? 1 : 0.4)).disabled(!cancelEnabled).frame(minWidth: 54, minHeight: 44)
            Spacer(minLength: 4)
            Text(title).font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
            Spacer(minLength: 4)
            Button(actionTitle, action: action).font(.body.weight(.semibold)).foregroundStyle(TelegramMediaStyle.accent.opacity(actionEnabled ? 1 : 0.4)).disabled(!actionEnabled).frame(minWidth: 54, minHeight: 44)
        }.padding(.horizontal, 10).padding(.vertical, 5).tint(TelegramMediaStyle.accent).background(TelegramMediaStyle.panel)
    }
}

/// Telegram-specific publishing controls stay with the existing dark media editor.
private struct StoryPostingIdentitySheet: View {
    @Bindable var store: TelegramStore
    let selectedChatID: Int64
    let onSelect: (StoryPostingIdentity) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var identities: [StoryPostingIdentity] = []
    @State private var loading = false
    @State private var loaded = false
    @State private var loadError: String?
    @State private var postingError: String?
    @State private var checkingID: Int64?
    @State private var requestID = UUID()

    var body: some View {
        NavigationStack {
            List {
                if let postingError {
                    Section {
                        Text(postingError).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        Text("可选择其他身份，或稍后重新点击此身份检查权限。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.listRowBackground(TelegramMediaStyle.panel)
                }
                Section("个人账号") {
                    identityRow(StoryPostingIdentity(id: store.myUserID, title: "我的动态", isChannel: false))
                }.listRowBackground(TelegramMediaStyle.panel)
                Section {
                    if loading {
                        HStack(spacing: 12) { ProgressView(); Text("正在读取可发布身份…") }.frame(minHeight: 44)
                    } else if let loadError {
                        Text(loadError).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        Button("重新读取", action: load).frame(minHeight: 44).disabled(checkingID != nil)
                    } else if loaded, identities.isEmpty {
                        Text("暂无可发布动态的频道或群组").foregroundStyle(.secondary)
                    }
                    ForEach(identities) { identity in identityRow(identity) }
                } header: {
                    Text("频道与群组")
                } footer: {
                    Text("仅列出 Telegram 允许你管理动态的身份。发布还需满足助推等级和动态数量限制。动态遵循频道或群组的访问权限，不使用个人好友可见范围。")
                }.listRowBackground(TelegramMediaStyle.panel)
            }
            .listStyle(.insetGrouped).scrollContentBackground(.hidden)
            .background(TelegramMediaStyle.background)
            .navigationTitle("发布为").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
        .environment(\.colorScheme, .dark).tint(TelegramMediaStyle.accent)
        .task { load() }
        .onDisappear { requestID = UUID() }
    }

    private func identityRow(_ identity: StoryPostingIdentity) -> some View {
        Button {
            check(identity)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: identity.id == store.myUserID ? "person.crop.circle" : (identity.isChannel ? "megaphone" : "person.2"))
                    .frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(identity.title).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Text(identity.id == store.myUserID ? "个人账号" : (identity.isChannel ? "频道" : "群组"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if checkingID == identity.id { ProgressView().accessibilityLabel("正在检查发布权限") }
                else if selectedChatID == identity.id {
                    Image(systemName: "checkmark").foregroundStyle(TelegramMediaStyle.accent).accessibilityHidden(true)
                }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .disabled(loading || checkingID != nil || identity.id == 0)
        .accessibilityAddTraits(selectedChatID == identity.id ? .isSelected : [])
    }

    private func load() {
        guard !loading, checkingID == nil else { return }
        let token = UUID(), accountID = store.myUserID
        requestID = token; loading = true; loaded = false; loadError = nil
        store.loadStoryPostingIdentities { result, error in
            guard requestID == token, store.myUserID == accountID else { return }
            loading = false; loaded = error == nil; identities = result; loadError = error
        }
    }

    private func check(_ identity: StoryPostingIdentity) {
        guard !loading, checkingID == nil else { return }
        let token = requestID, accountID = store.myUserID
        checkingID = identity.id; postingError = nil
        store.checkStoryPosting(chatID: identity.id) { error in
            guard requestID == token, store.myUserID == accountID else { return }
            checkingID = nil
            if let error { postingError = "\(identity.title)：\(error)" }
            else { onSelect(identity); dismiss() }
        }
    }
}

/// 编辑器贴纸选择面板：最近使用与收藏的贴纸（微信表情面板式网格）。
/// 选择即加入图层；未下载的贴纸触发下载并回退 emoji 预览。
struct EditorStickerPickerSheet: View {
    var store: TelegramStore?
    var onPick: (StickerItem) -> Void
    @Environment(\.dismiss) private var dismiss

    private var stickers: [StickerItem] {
        var seen = Set<Int64>()
        return ((store?.recentStickers ?? []) + (store?.favoriteStickers ?? [])).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "选择贴纸", leadingTitle: "关闭") { dismiss() }
            if store == nil {
                EmptyState(text: "贴纸不可用，请从聊天中打开编辑器")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if stickers.isEmpty {
                VStack(spacing: 10) {
                    EmptyState(text: "还没有最近使用或收藏的贴纸\n在聊天中发送或收藏贴纸后可在此选择")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 14) {
                        ForEach(stickers, id: \.id) { sticker in
                            Button {
                                store?.requestInputMedia(sticker)
                                onPick(sticker)
                            } label: {
                                StickerMedia(path: store?.inputMediaPaths[sticker.id] ?? sticker.path,
                                             thumbnailPath: sticker.thumbnailFileID.flatMap { store?.inputMediaPaths[$0] } ?? sticker.thumbnailPath,
                                             format: sticker.format, fallback: sticker.emoji.isEmpty ? "🙂" : sticker.emoji,
                                             displaySize: 60, playback: .still)
                                    .frame(width: 60, height: 60)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(sticker.emoji.isEmpty ? "选择贴纸" : "选择贴纸 \(sticker.emoji)")
                        }
                    }
                    .padding(16)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            store?.loadRecentStickers()
            store?.loadFavoriteStickers()
        }
    }
}
