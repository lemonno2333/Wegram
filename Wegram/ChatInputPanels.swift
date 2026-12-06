import SwiftUI
import UIKit
import AVKit
import ImageIO

// Adapted interaction model: Telegram-iOS EntityKeyboard/EmojiPagerContentSignals
// (saved/recent/installed item groups), EmojiPagerContentComponent (active group +
// item-at-point peek), and StickerPeekUI. Implemented here with SwiftUI/UIKit.
struct InputStickerPreview: Equatable {
    let sticker: StickerItem
    let title: String
}

private struct StickerPanelSection: Identifiable {
    let id: String
    let title: String
    let items: [StickerItem]
    var setID: Int64? = nil
    var expectedCount: Int = 0

    var gridHeight: CGFloat {
        let count = items.isEmpty ? expectedCount : items.count
        guard count > 0 else { return 100 }
        let rows = (count + 3) / 4
        return CGFloat(rows * 68 + (rows - 1) * 12)
    }
}

private struct StickerSectionFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct StickerCellFrame: Equatable {
    let frame: CGRect
    let item: InputStickerPreview
}

private struct StickerCellFrames: PreferenceKey {
    static var defaultValue: [String: StickerCellFrame] = [:]
    static func reduce(value: inout [String: StickerCellFrame], nextValue: () -> [String: StickerCellFrame]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct ChatEmojiPanel: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @Binding var draft: String
    @Binding var preview: InputStickerPreview?
    var canSendStickers = true
    var stickerOnly = false
    var onSelectSticker: ((StickerItem) -> Void)?
    @State private var mode = Mode.emoji
    @State private var activeSection = "recent"
    @State private var cellFrames: [String: StickerCellFrame] = [:]
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Mode: String, CaseIterable { case emoji = "Emoji", sticker = "Sticker", gif = "GIF" }
    private let emojis = Array("😀😃😄😁😆😅😂🤣🥲😊😍😘😎🤔😴😭😡👍👎🙏👏🎉❤️💔🔥✨💯🤝👋🙌💪🤩🙂🥰😇😉😌😋😜🤪🤨🧐🥳😏😒😞😔😟😕🙁☹️😣😖😫😩🥺😢😤🤯😳🥵🥶😱😨😰😥🤗🤭🫢🫣🤫🫡🤥😶🫠🙄😬😮😲🥱😪🤤😵🤐🤢🤮🤧😷🤒🤕🤑🤠😈👻💀👽🤖💩✊🤞👌✌️🤟🫶🤲🤷🤦💐🌹🎂🎁☕️🍻⚽️🏀☀️🌙⭐️🌈💋💖💕💔💤💢💦🎵").map(String.init)

    private var sections: [StickerPanelSection] {
        var result: [StickerPanelSection] = []
        if !store.favoriteStickers.isEmpty || store.loadingInputSections.contains("favorite") || store.inputSectionErrors["favorite"] != nil {
            result.append(StickerPanelSection(id: "favorite", title: "收藏", items: store.favoriteStickers))
        }
        result.append(StickerPanelSection(id: "recent", title: "最近使用", items: store.recentStickers))
        result += store.stickerSets.map { set in
            StickerPanelSection(id: "set:\(set.id)", title: set.title,
                                items: store.stickerSetContents[set.id] ?? [], setID: set.id, expectedCount: set.count)
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            if stickerOnly {
                stickerContent
            } else {
                switch mode {
                case .emoji: emojiContent
                case .sticker: stickerContent
                case .gif: gifContent
                }
            }
            if !stickerOnly { bottomBar }
        }
        .buttonStyle(.plain)
        .foregroundStyle(WeUIStyle.primaryText)
        .background(WeColors.canvas)
        .overlay(alignment: .top) { WeChatSeparator() }
        .onChange(of: mode) { _, mode in
            preview = nil
            if mode == .sticker { store.loadStickerLibrary() }
            if mode == .gif { store.loadSavedAnimations() }
        }
        .onAppear { if stickerOnly { store.loadStickerLibrary() } }
        .onDisappear { preview = nil }
    }

    private func selectSticker(_ sticker: StickerItem) {
        guard preview == nil, canSendStickers else { return }
        if let onSelectSticker { onSelectSticker(sticker) }
        else { store.sendSticker(sticker, to: chatID) }
    }

    private var bottomBar: some View {
        ZStack {
            HStack(spacing: 0) {
                ForEach(Mode.allCases, id: \.self) { category in
                    Button { mode = category } label: {
                        Text(category.rawValue)
                            .font(.system(size: 14, weight: mode == category ? .semibold : .regular))
                            .foregroundStyle(mode == category ? WeUIStyle.primaryText : WeUIStyle.secondaryText)
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(mode == category ? WeUIStyle.separator : .clear, in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(mode == category ? .isSelected : [])
                    .accessibilityIdentifier("input.\(category.rawValue)")
                }
            }
            .frame(maxWidth: .infinity)
            if mode == .emoji {
                HStack {
                    Spacer()
                    Button { if !draft.isEmpty { draft.removeLast() } } label: {
                        WeChatSymbol(name: "delete.left", size: 20)
                            .frame(width: 44, height: 48).contentShape(Rectangle())
                    }
                    .disabled(draft.isEmpty)
                    .accessibilityLabel("删除最后一个字符")
                }
            }
        }
        .frame(height: 48)
        .background(WeColors.bar)
        .overlay(alignment: .top) { WeChatSeparator() }
    }

    private var emojiContent: some View {
        GeometryReader { proxy in
            let columns = max(1, min(7, Int((proxy.size.width - 16) / 44)))
            let rows = max(1, min(3, Int(max(0, proxy.size.height - 24) / 44)))
            let pageSize = columns * rows
            let pageCount = (emojis.count + pageSize - 1) / pageSize
            let indicatorCount = min(7, pageCount)
            let firstIndicator = min(max(0, page - indicatorCount / 2), pageCount - indicatorCount)
            VStack(spacing: 0) {
                TabView(selection: $page) {
                    ForEach(0..<pageCount, id: \.self) { index in
                        GeometryReader { pageGeometry in
                            ScrollView(showsIndicators: false) {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: columns), spacing: 0) {
                                    ForEach(index * pageSize..<min((index + 1) * pageSize, emojis.count), id: \.self) { offset in
                                        Button { draft += emojis[offset] } label: {
                                            Text(emojis[offset]).font(.system(size: 29))
                                                .frame(maxWidth: .infinity, minHeight: 44)
                                                .contentShape(Rectangle())
                                        }
                                        .accessibilityLabel(emojis[offset])
                                        .accessibilityHint("插入消息草稿")
                                    }
                                }
                                .padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, minHeight: pageGeometry.size.height)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                HStack(spacing: 7) {
                    // A short pane can produce many pages; keep the dots within its width.
                    ForEach(firstIndicator..<(firstIndicator + indicatorCount), id: \.self) { index in
                        Circle().fill(WeUIStyle.primaryText.opacity(page == index ? 0.5 : 0.15))
                            .frame(width: 5, height: 5)
                    }
                }
                .padding(.bottom, 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("表情第 \(page + 1) 页，共 \(pageCount) 页")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: page = min(page + 1, pageCount - 1)
                    case .decrement: page = max(0, page - 1)
                    @unknown default: break
                    }
                }
            }
            .onChange(of: pageSize) { oldSize, newSize in
                // Preserve the first visible emoji when the pane changes its row/column count.
                page = min((emojis.count - 1) / newSize, page * oldSize / newSize)
            }
        }
    }

    private var stickerContent: some View {
        ScrollViewReader { reader in
            VStack(spacing: 0) {
                ScrollViewReader { tabs in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 2) {
                            if sections.contains(where: { $0.id == "favorite" }) {
                                sectionTab("favorite", title: "收藏", symbol: "star", reader: reader)
                            }
                            sectionTab("recent", title: "最近使用", symbol: "clock", reader: reader)
                            ForEach(store.stickerSets) { set in
                                Button { jump(to: "set:\(set.id)", reader: reader) } label: {
                                    Group {
                                        if let cover = set.cover {
                                            InputStickerImage(store: store, sticker: cover, size: 30, playback: .still)
                                        } else {
                                            ProgressView().controlSize(.mini)
                                        }
                                    }
                                    .frame(width: 32, height: 32)
                                    .frame(width: 44, height: 44)
                                    .background(activeSection == "set:\(set.id)" ? WeUIStyle.surface : .clear,
                                                in: RoundedRectangle(cornerRadius: 7))
                                }
                                .id("tab:set:\(set.id)")
                                .accessibilityLabel(set.title)
                                .accessibilityAddTraits(activeSection == "set:\(set.id)" ? .isSelected : [])
                                .onAppear { if set.cover == nil { store.loadStickerSet(set.id) } }
                                .contextMenu {
                                    Button("浏览贴纸包") { jump(to: "set:\(set.id)", reader: reader) }
                                } preview: {
                                    StickerPackPreview(store: store, set: set)
                                }
                            }
                        }.padding(.horizontal, 6)
                    }
                    .onChange(of: activeSection) { _, section in
                        // Following the vertical scroll must not animate its layout updates.
                        var transaction = Transaction(animation: nil)
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            tabs.scrollTo("tab:\(section)", anchor: .center)
                        }
                    }
                }
                GeometryReader { viewport in
                    ScrollView {
                        // Exact section heights avoid LazyVStack re-estimating the scroll
                        // offset as differently sized packs enter and leave the viewport.
                        VStack(alignment: .leading, spacing: 12) {
                            if store.inputSectionErrors["sets"] != nil {
                                retryRow("贴纸包加载失败", section: "sets", action: store.loadStickerSets)
                            }
                            ForEach(sections) { section in
                                stickerSection(section)
                                    .id(section.id)
                                    .background(GeometryReader { proxy in
                                        Color.clear.preference(key: StickerSectionFrames.self,
                                            value: [section.id: proxy.frame(in: .named("sticker-scroll"))])
                                    })
                            }
                        }.padding(.horizontal, 10).padding(.bottom, 12)
                    }
                    .coordinateSpace(name: "sticker-scroll")
                    .accessibilityIdentifier("input.sticker.library")
                    .onPreferenceChange(StickerSectionFrames.self) { frames in
                        // Fetch nearby pack metadata without changing the reserved grid height.
                        for section in sections {
                            if let id = section.setID, let frame = frames[section.id],
                               store.inputSectionErrors[section.id] == nil,
                               frame.maxY > -viewport.size.height, frame.minY < viewport.size.height * 2 {
                                store.loadStickerSet(id)
                            }
                        }
                        // Keep the current tab in a small dead band at a section boundary.
                        if let current = frames[activeSection], current.minY <= 20, current.maxY > 4 { return }
                        let visible = frames.filter { $0.value.maxY > 12 }
                        if let section = visible.min(by: { $0.value.minY < $1.value.minY }), activeSection != section.key {
                            activeSection = section.key
                        }
                    }
                    .onPreferenceChange(StickerCellFrames.self) { cellFrames = $0 }
                }
            }
        }
    }

    private func sectionTab(_ id: String, title: String, symbol: String, reader: ScrollViewProxy) -> some View {
        Button { jump(to: id, reader: reader) } label: {
            WeChatSymbol(name: symbol, size: 22)
                .frame(width: 44, height: 44)
                .background(activeSection == id ? WeUIStyle.surface : .clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .id("tab:\(id)")
        .accessibilityLabel(title)
        .accessibilityAddTraits(activeSection == id ? .isSelected : [])
    }

    private func jump(to section: String, reader: ScrollViewProxy) {
        if section.hasPrefix("set:"), let id = Int64(section.dropFirst(4)) { store.loadStickerSet(id) }
        activeSection = section
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo(section, anchor: .top) }
    }

    private func stickerSection(_ section: StickerPanelSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.title).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(WeUIStyle.secondaryText).padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            Group {
                if !section.items.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
                        ForEach(section.items) { sticker in
                            let item = InputStickerPreview(sticker: sticker, title: section.title)
                            Button {
                                selectSticker(sticker)
                            } label: {
                                InputStickerImage(store: store, sticker: sticker, size: 64)
                                    .frame(maxWidth: .infinity).frame(height: 68)
                            }
                            .accessibilityLabel(sticker.emoji.isEmpty ? "发送贴纸" : "发送贴纸 \(sticker.emoji)")
                            .accessibilityAction(named: "放大预览") { preview = item }
                            .overlay {
                                StickerTouchTarget(onTap: { selectSticker(sticker) }, onPeek: { point in
                                    let hovered = cellFrames.values.first(where: { $0.frame.contains(point) })?.item ?? item
                                    if preview?.sticker.id != hovered.sticker.id {
                                        UISelectionFeedbackGenerator().selectionChanged()
                                    }
                                    preview = hovered
                                }, onEndPeek: { preview = nil })
                                .accessibilityHidden(true)
                            }
                            .background(GeometryReader { proxy in
                                Color.clear.preference(key: StickerCellFrames.self,
                                    value: ["\(section.id):\(sticker.id)": StickerCellFrame(frame: proxy.frame(in: .global), item: item)])
                            })
                            .disabled(!canSendStickers)
                            .opacity(canSendStickers ? 1 : 0.35)
                        }
                    }
                } else if store.inputSectionErrors[section.id] != nil {
                    retryRow("加载失败", section: section.id) { reload(section) }
                } else if store.loadingInputSections.contains(section.id) || (section.setID.map { store.stickerSetContents[$0] == nil } ?? false) {
                    ProgressView().frame(maxWidth: .infinity).frame(height: 100)
                } else {
                    Text(section.id == "recent" ? "发送的贴纸会出现在这里" : "暂无贴纸")
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity).frame(height: 60)
                }
            }
            .frame(height: section.gridHeight, alignment: .top)
        }
    }

    private func reload(_ section: StickerPanelSection) {
        if let id = section.setID { store.loadStickerSet(id) }
        else if section.id == "recent" { store.loadRecentStickers() }
        else { store.loadFavoriteStickers() }
    }

    private func retryRow(_ title: String, section: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("\(title)，点击重试", systemImage: "arrow.clockwise")
                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private var gifContent: some View {
        Group {
            if store.loadingInputSections.contains("gif") && store.savedAnimations.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.inputSectionErrors["gif"] != nil {
                retryRow("GIF 加载失败", section: "gif", action: store.loadSavedAnimations)
                    .frame(maxHeight: .infinity)
            } else if store.savedAnimations.isEmpty {
                Text("暂无已保存的 GIF").font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 2), spacing: 3) {
                        ForEach(store.savedAnimations) { animation in
                            Button {
                                guard canSendStickers else { return }
                                store.sendAnimation(animation, to: chatID)
                            } label: {
                                InputAnimationImage(store: store, animation: animation)
                                    .frame(height: 110).clipped()
                            }
                            .disabled(!canSendStickers)
                            .opacity(canSendStickers ? 1 : 0.35)
                            .accessibilityLabel("发送 GIF")
                        }
                    }.padding(4)
                }
            }
        }
        .accessibilityIdentifier("input.gif.library")
    }
}

private struct InputStickerImage: View {
    @Bindable var store: TelegramStore
    let sticker: StickerItem
    let size: CGFloat
    var playback: StickerPlayback = .loop

    var body: some View {
        StickerMedia(path: store.inputMediaPaths[sticker.id] ?? sticker.path,
                     thumbnailPath: sticker.thumbnailFileID.flatMap { store.inputMediaPaths[$0] } ?? sticker.thumbnailPath,
                     format: sticker.format, fallback: sticker.emoji, displaySize: size, playback: playback)
            .frame(width: size, height: size)
            .onAppear { store.requestInputMedia(sticker) }
    }
}

struct ChatStickerPreview: View {
    @Bindable var store: TelegramStore
    let preview: InputStickerPreview
    let dismiss: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 12) {
                Text(preview.sticker.emoji).font(.system(size: 38))
                InputStickerImage(store: store, sticker: preview.sticker, size: 220)
                    .id(preview.sticker.id)
                Text(preview.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
                if voiceOver { Button("关闭预览", action: dismiss).frame(minHeight: 44) }
            }
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
            .padding(20)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .allowsHitTesting(voiceOver)
        .accessibilityIdentifier("input.sticker.preview")
    }
}

private struct StickerPackPreview: View {
    @Bindable var store: TelegramStore
    let set: StickerSetItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(set.title).font(.headline).padding(.horizontal, 16).padding(.top, 16)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                    ForEach(store.stickerSetContents[set.id] ?? []) { sticker in
                        InputStickerImage(store: store, sticker: sticker, size: 58)
                    }
                }.padding(12)
                if store.loadingInputSections.contains("set:\(set.id)") { ProgressView().padding() }
                if store.inputSectionErrors["set:\(set.id)"] != nil {
                    Button("加载失败，重试") { store.loadStickerSet(set.id) }.padding()
                }
            }
        }
        .frame(width: 300, height: 320)
        .background(WeUIStyle.surface)
        .task { store.loadStickerSet(set.id) }
    }
}

// A single UIKit long press wins over the enclosing scroll view only after the
// hold threshold. It keeps receiving the finger position outside the source cell,
// matching Telegram's itemAtPoint peek, and never sends on release after a peek.
private struct StickerTouchTarget: UIViewRepresentable {
    let onTap: () -> Void
    let onPeek: (CGPoint) -> Void
    let onEndPeek: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold(_:)))
        hold.minimumPressDuration = 0.3
        hold.allowableMovement = 10
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
        tap.require(toFail: hold)
        view.addGestureRecognizer(hold)
        view.addGestureRecognizer(tap)
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.parent = self }
    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        if coordinator.peeking { coordinator.parent.onEndPeek() }
    }
    final class Coordinator: NSObject {
        var parent: StickerTouchTarget
        var peeking = false
        init(_ parent: StickerTouchTarget) { self.parent = parent }
        @objc func tap() { parent.onTap() }
        @objc func hold(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began, .changed:
                peeking = true
                parent.onPeek(gesture.location(in: gesture.view?.window))
            case .ended, .cancelled, .failed:
                if peeking { peeking = false; parent.onEndPeek() }
            default: break
            }
        }
    }
}

private struct InputAnimationImage: View {
    @Bindable var store: TelegramStore
    let animation: SavedAnimationItem
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    private var path: String? { store.inputMediaPaths[animation.id] ?? animation.path }
    private var thumbnail: String? { animation.thumbnailFileID.flatMap { store.inputMediaPaths[$0] } ?? animation.thumbnailPath }

    var body: some View {
        ZStack {
            CachedLocalImage(path: thumbnail) { WeUIStyle.separator }
            if let path {
                if animation.mimeType == "image/gif" {
                    InlineGIFPlayback(path: path, playing: !reduceMotion && scenePhase == .active)
                } else {
                    LoopingVideoView(path: path, mimeType: animation.mimeType)
                }
            } else { ProgressView() }
        }
        .onAppear { store.requestInputMedia(animation) }
    }
}

/// Compressed source + one decoded frame in flight. All GIFs share a serial decoder queue.
final class InlineGIFDecoder: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "Wegram.InlineGIFFrames", qos: .userInitiated)
    private let url: URL
    private var source: CGImageSource?
    private var index = 0
    init(path: String) { url = URL(fileURLWithPath: path) }
    func nextFrame() async -> (UIImage, TimeInterval)? {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                if self.source == nil {
                    self.source = CGImageSourceCreateWithURL(self.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
                }
                guard let source = self.source, CGImageSourceGetCount(source) > 0 else {
                    continuation.resume(returning: nil); return
                }
                let index = self.index
                self.index = (index + 1) % CGImageSourceGetCount(source)
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 320, kCGImageSourceShouldCacheImmediately: true]
                guard let frame = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
                    continuation.resume(returning: nil); return
                }
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let delay = max(0.02, (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                    ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1)
                continuation.resume(returning: (UIImage(cgImage: frame), delay))
            }
        }
    }
}

private struct InlineGIFPlayback: UIViewRepresentable {
    let path: String
    let playing: Bool
    func makeUIView(context: Context) -> InlineGIFView { InlineGIFView(frame: .zero) }
    func updateUIView(_ view: InlineGIFView, context: Context) { view.configure(path: path, playing: playing) }
    static func dismantleUIView(_ view: InlineGIFView, coordinator: ()) { view.stop() }
}

private final class InlineGIFView: UIImageView, InlinePlaybackTarget {
    private var path: String?
    private var decoder: InlineGIFDecoder?
    private var task: Task<Void, Never>?
    private var playing = false
    private var failed = false
    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleAspectFill; clipsToBounds = true
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .vertical)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(path: String, playing: Bool) {
        if self.path != path {
            stop(); self.path = path; decoder = InlineGIFDecoder(path: path); image = nil; failed = false
        }
        if self.playing != playing { task?.cancel(); task = nil }
        self.playing = playing
        syncVisibilityObserver()
        updatePlayback()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncVisibilityObserver()
        updatePlayback()
    }
    private func syncVisibilityObserver() {
        if window != nil, decoder != nil, !failed, playing || image == nil { InlinePlaybackObserver.shared.add(self) }
        else { InlinePlaybackObserver.shared.remove(self) }
    }
    func updatePlayback() {
        guard InlinePlaybackObserver.isVisible(self) else { task?.cancel(); task = nil; image = nil; return }
        guard !failed, task == nil, (playing || image == nil), let decoder else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                let next = await decoder.nextFrame()
                guard !Task.isCancelled else { return }
                guard let (image, delay) = next else {
                    self?.failed = true; self?.task = nil; self?.syncVisibilityObserver()
                    return
                }
                guard let self else { return }
                self.image = image
                if !self.playing { self.task = nil; self.syncVisibilityObserver(); return }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }
    func stop() {
        task?.cancel(); task = nil; decoder = nil; path = nil
        InlinePlaybackObserver.shared.remove(self)
    }
}

// MARK: - Inline bot results (Telegram's inline bot panel)

/// The panel a bot's inline query results are shown in, sitting above the composer.
/// Telegram's layout is reused; the chrome (grey header, white rows, 48pt thumbnails)
/// follows WeChat's list style.
struct InlineResultsPanel: View {
    @Bindable var store: TelegramStore
    let session: InlineQuerySession
    let onSend: (InlineQueryResultItem, Bool) -> Void
    let onClose: () -> Void
    @State private var hideViaBot = false

    var body: some View {
        VStack(spacing: 0) {
            header
            WeChatSeparator()
            content
            hideViaBotBar
        }
        .background(WeUIStyle.surface)
        .overlay(alignment: .top) { WeChatSeparator() }
    }

    private var header: some View {
        ZStack {
            Text(session.botName.isEmpty ? session.viaLabel : session.botName)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(WeUIStyle.primaryText)
                .lineLimit(1)
                .padding(.horizontal, 60)
            HStack {
                Spacer()
                Button("关闭", action: onClose)
                    .font(.system(size: 15))
                    .foregroundStyle(WeUIStyle.secondaryText)
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 40)
        .background(WeColors.bar)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(session.botName) 的搜索结果")
    }

    @ViewBuilder
    private var content: some View {
        if session.loading && session.results.isEmpty {
            ProgressView("正在查询…")
                .font(.system(size: 13))
                .foregroundStyle(WeColors.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if session.results.isEmpty {
            Text("没有找到结果")
                .font(.system(size: 14))
                .foregroundStyle(WeColors.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if !session.buttonText.isEmpty { buttonRow }
                    ForEach(session.results) { item in
                        resultRow(item)
                        WeChatSeparator(inset: 74)
                    }
                    footer
                }
            }
        }
    }

    private var buttonRow: some View {
        Button { store.tapInlineResultsButton() } label: {
            HStack(spacing: 12) {
                Image(systemName: session.buttonIsWebApp ? "safari" : "paperplane")
                    .font(.system(size: 18))
                    .foregroundStyle(WeColors.green)
                    .frame(width: 48, height: 48)
                Text(session.buttonText)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(WeColors.green)
                Spacer(minLength: 0)
                WeUIAccessory()
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func resultRow(_ item: InlineQueryResultItem) -> some View {
        Button { onSend(item, hideViaBot) } label: {
            HStack(spacing: 12) {
                InlineResultThumbnail(store: store, item: item)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 15))
                        .foregroundStyle(WeUIStyle.primaryText)
                        .lineLimit(1)
                    if !item.description.isEmpty {
                        Text(item.description)
                            .font(.system(size: 13))
                            .foregroundStyle(WeUIStyle.secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if !item.kindLabel.isEmpty {
                    Text(item.kindLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(WeUIStyle.secondaryText)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(WeUIStyle.background, in: Capsule())
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([item.title, item.description, item.kindLabel]
            .filter { !$0.isEmpty }.joined(separator: "，"))
    }

    @ViewBuilder
    private var footer: some View {
        if session.loading {
            ProgressView().padding(.vertical, 14).frame(maxWidth: .infinity)
        } else if session.reachedEnd {
            Text("没有更多了")
                .font(.system(size: 12))
                .foregroundStyle(WeColors.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
        } else {
            ProgressView().padding(.vertical, 14).frame(maxWidth: .infinity)
                .onAppear { store.loadMoreInlineResults() }
        }
    }

    private var hideViaBotBar: some View {
        HStack(spacing: 8) {
            Text("隐藏「via \(session.viaLabel)」")
                .font(.system(size: 13))
                .foregroundStyle(WeUIStyle.secondaryText)
            Spacer(minLength: 0)
            Toggle("", isOn: $hideViaBot)
                .labelsHidden()
                .tint(WeColors.green)
                .scaleEffect(0.85)
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(WeColors.bar)
        .overlay(alignment: .top) { WeChatSeparator() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("隐藏来源标记")
    }
}

/// A 48pt rounded thumbnail for an inline result, loading lazily via ThumbnailCache.
private struct InlineResultThumbnail: View {
    @Bindable var store: TelegramStore
    let item: InlineQueryResultItem
    @State private var image: UIImage?

    private var path: String? {
        store.localPath(for: item.thumbnailFileID > 0 ? item.thumbnailFileID : nil, fallback: item.thumbnailPath)
    }

    private var symbol: String {
        switch item.kindLabel {
        case "照片": return "photo"
        case "视频": return "video"
        case "GIF": return "sparkles.tv"
        case "贴纸": return "face.smiling"
        case "音频", "语音": return "waveform"
        case "文件": return "doc"
        case "位置", "地点": return "mappin.and.ellipse"
        case "名片": return "person.crop.circle"
        case "游戏": return "gamecontroller"
        default: return "link"
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(WeUIStyle.background)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(WeUIStyle.tertiaryText)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: path) {
            guard let path else { image = nil; return }
            image = await ThumbnailCache.image(path: path, maxPixel: 120)
        }
    }
}
