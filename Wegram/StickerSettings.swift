import SwiftUI

/// 我 → 表情: WeChat-style sticker management. Installed packs (with 管理-mode reorder
/// and removal), recent stickers and favorite stickers. Sticker sending stays in the
/// chat surface — this page only manages the library.
struct StickerSettingsView: View {
    @Bindable var store: TelegramStore
    @State private var manageMode = false
    @State private var scopeIsEmoji = false
    @State private var removingSet: StickerSetItem?
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "表情",
                       trailingLabel: packs.isEmpty ? nil : (manageMode ? "完成" : "管理"),
                       trailingAction: { manageMode.toggle() })
            ScrollView {
                VStack(spacing: 10) {
                    if let message {
                        Text(message)
                            .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    packsSection
                    recentSection
                    favoriteSection
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.loadStickerLibrary()
            store.loadEmojiSets()
            store.loadArchivedStickerSets()
        }
        .refreshable {
            store.loadStickerLibrary()
            store.loadEmojiSets()
            store.loadArchivedStickerSets()
        }
        .confirmationDialog("移除贴纸包？", isPresented: Binding(
            get: { removingSet != nil },
            set: { if !$0 { removingSet = nil } }), titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                if let set = removingSet {
                    store.changeStickerSetInstalled(set.id, installed: false) { error in
                        message = error ?? "已移除“\(set.title)”"
                        removingSet = nil
                    }
                }
            }
            Button("取消", role: .cancel) { removingSet = nil }
        } message: {
            Text("\(scopeIsEmoji ? "emoji 包" : "贴纸包")会从表情面板移除，之后仍可重新安装。")
        }
    }

    // MARK: Installed packs

    private var packs: [StickerSetItem] { scopeIsEmoji ? store.emojiSets : store.stickerSets }

    @ViewBuilder
    private var packsSection: some View {
        VStack(spacing: 0) {
            scopeChips
            if let error = store.inputSectionErrors[scopeIsEmoji ? "emoji-sets" : "sets"] {
                Text(error)
                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            }
            if packs.isEmpty {
                EmptyState(text: scopeIsEmoji ? "还没有安装自定义 emoji 包\nPremium 用户可在消息回应与表情状态中使用"
                                              : "还没有安装贴纸包\n在聊天中点按贴纸可查看并安装所属贴纸包")
                    .padding(.vertical, 12)
            } else {
                ForEach(Array(packs.enumerated()), id: \.element.id) { index, set in
                    packRow(index: index, set: set)
                }
            }
            if !scopeIsEmoji {
                NavigationLink(destination: ArchivedStickerSetsView(store: store)) {
                    HStack(spacing: 12) {
                        Image(systemName: "archivebox")
                            .font(.system(size: 18)).foregroundStyle(WeColors.secondary)
                            .frame(width: 40)
                        Text("已归档贴纸包")
                            .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 0)
                        Text("\(store.archivedStickerSets.count)")
                            .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                        WeUIAccessory()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54)
                }
                .buttonStyle(WeUICellButtonStyle())
            }
        }
        .background(WeUIStyle.surface)
    }

    private var scopeChips: some View {
        HStack(spacing: 8) {
            scopeChip(title: "贴纸包", selected: !scopeIsEmoji) { scopeIsEmoji = false }
            scopeChip(title: "自定义 emoji", selected: scopeIsEmoji) { scopeIsEmoji = true }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func scopeChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? .white : WeUIStyle.primaryText)
                .padding(.horizontal, 12).frame(height: 30)
                .background(selected ? WeColors.green : WeColors.canvas, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func packRow(index: Int, set: StickerSetItem) -> some View {
        if manageMode {
            HStack(spacing: 12) {
                reorderControls(index: index, setID: set.id)
                packRowLabel(set)
                Button { removingSet = set } label: {
                    Text("移除")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(SwipeAction.orange, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16).frame(minHeight: 60)
            .background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
        } else {
            NavigationLink(destination: StickerPackDetailPage(store: store, setID: set.id, fallbackTitle: set.title)) {
                packRowLabel(set)
            }
            .buttonStyle(WeUICellButtonStyle())
        }
    }

    @ViewBuilder
    private func reorderControls(index: Int, setID: Int64) -> some View {
        VStack(spacing: 6) {
            Button {
                moveSet(index: index, offset: -1)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(index == 0 ? WeUIStyle.tertiaryText : WeColors.green)
            }
            .buttonStyle(.plain)
            .disabled(index == 0)
            Button {
                moveSet(index: index, offset: 1)
            } label: {
                Image(systemName: "arrow.down")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(index == packs.count - 1
                                     ? WeUIStyle.tertiaryText : WeColors.green)
            }
            .buttonStyle(.plain)
            .disabled(index == packs.count - 1)
        }
    }

    private func moveSet(index: Int, offset: Int) {
        var ids = packs.map(\.id)
        let target = index + offset
        guard ids.indices.contains(index), ids.indices.contains(target) else { return }
        ids.swapAt(index, target)
        store.reorderInstalledPackSets(ids, isEmoji: scopeIsEmoji) { error in
            message = error
        }
    }

    private func packRowLabel(_ set: StickerSetItem) -> some View {
        HStack(spacing: 12) {
            SetCoverView(store: store, cover: set.cover)
            VStack(alignment: .leading, spacing: 3) {
                Text(set.title.isEmpty ? "贴纸包" : set.title)
                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                Text("\(set.count) 个贴纸")
                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
            Spacer(minLength: 6)
            WeUIAccessory()
        }
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 64)
        }
    }

    // MARK: Recent / favorite stickers

    private func stickerGrid(_ stickers: [StickerItem], removeTitle: String,
                             remove: @escaping (StickerItem) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 12) {
            ForEach(stickers, id: \.id) { sticker in
                StickerCell(store: store, sticker: sticker)
                    .contextMenu {
                        Button(removeTitle, role: .destructive) { remove(sticker) }
                    }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var recentSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "最近使用")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 12)
            if store.recentStickers.isEmpty {
                Text("暂无最近使用的贴纸")
                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            } else {
                stickerGrid(store.recentStickers, removeTitle: "从最近使用中移除") { sticker in
                    store.removeRecentSticker(sticker) { error in
                        message = error
                    }
                }
            }
        }
        .background(WeUIStyle.surface)
    }

    @ViewBuilder
    private var favoriteSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "收藏的贴纸")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 12)
            if store.favoriteStickers.isEmpty {
                Text("在聊天中长按贴纸可收藏")
                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            } else {
                stickerGrid(store.favoriteStickers, removeTitle: "取消收藏") { sticker in
                    store.toggleFavoriteSticker(sticker)
                }
            }
        }
        .background(WeUIStyle.surface)
    }
}

/// One sticker pack row's cover, downloaded through the shared input-media map.
struct SetCoverView: View {
    @Bindable var store: TelegramStore
    let cover: StickerItem?

    var body: some View {
        Group {
            if let cover {
                StickerMedia(path: store.inputMediaPaths[cover.id] ?? cover.path,
                             thumbnailPath: cover.thumbnailFileID.flatMap { store.inputMediaPaths[$0] }
                                 ?? cover.thumbnailPath,
                             format: cover.format, fallback: "🖼",
                             displaySize: 40, playback: .still)
                    .frame(width: 40, height: 40)
                    .onAppear { store.requestInputMedia(cover) }
            } else {
                RoundedRectangle(cornerRadius: 8).fill(WeColors.canvas)
                    .frame(width: 40, height: 40)
                    .overlay { Text("🖼").font(.system(size: 18)) }
            }
        }
    }
}

/// A single sticker cell for the management grids.
struct StickerCell: View {
    @Bindable var store: TelegramStore
    let sticker: StickerItem

    var body: some View {
        StickerMedia(path: store.inputMediaPaths[sticker.id] ?? sticker.path,
                     thumbnailPath: sticker.thumbnailFileID.flatMap { store.inputMediaPaths[$0] }
                         ?? sticker.thumbnailPath,
                     format: sticker.format, fallback: "🙂",
                     displaySize: 56, playback: .still)
            .frame(width: 56, height: 56)
            .onAppear { store.requestInputMedia(sticker) }
    }
}

/// One installed sticker pack's contents on the 管理 page: install/remove toggle and
/// share link. Chat-context sending stays in the chat's own pack sheet.
struct StickerPackDetailPage: View {
    @Bindable var store: TelegramStore
    let setID: Int64
    let fallbackTitle: String

    @State private var pack: StickerPackDetail?
    @State private var message: String?

    private var pageTitle: String {
        let title = pack?.title ?? ""
        return title.isEmpty ? fallbackTitle : title
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: pageTitle)
            ScrollView {
                VStack(spacing: 12) {
                    if let pack {
                        if let error = pack.error {
                            EmptyState(text: error)
                            Button("重试", action: load)
                                .font(.system(size: 15)).foregroundStyle(WeColors.green)
                        } else {
                            headerCard(pack)
                            if let message {
                                Text(message)
                                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5),
                                      spacing: 12) {
                                ForEach(pack.stickers, id: \.id) { sticker in
                                    StickerCell(store: store, sticker: sticker)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity)
                            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                        }
                    } else {
                        ProgressView().padding(.top, 80)
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: load)
    }

    private func headerCard(_ pack: StickerPackDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(pack.title.isEmpty ? fallbackTitle : pack.title)
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(WeUIStyle.primaryText)
                    Text("\(pack.count) 个贴纸 · \(pack.name.isEmpty ? "未知" : pack.name)")
                        .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    store.changeStickerSetInstalled(pack.id, installed: !pack.isInstalled) { error in
                        if let error {
                            message = error
                        } else {
                            self.pack?.isInstalled.toggle()
                            message = self.pack?.isInstalled == true ? "已安装贴纸包" : "已移除贴纸包"
                        }
                    }
                } label: {
                    Text(pack.isInstalled ? "移除" : "安装")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 18).frame(height: 34)
                        .background(pack.isInstalled ? SwipeAction.orange : WeColors.green,
                                    in: Capsule())
                }
                .buttonStyle(.plain)
            }
            if !pack.name.isEmpty {
                Button {
                    store.shareStickerPack(pack)
                } label: {
                    Label("分享贴纸包链接", systemImage: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(WeColors.green)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    private func load() {
        store.fetchStickerPack(id: setID) { detail in
            if let detail {
                pack = detail
            } else {
                pack = StickerPackDetail(id: setID, title: fallbackTitle, name: "", count: 0,
                                         isInstalled: false, stickers: [],
                                         isLoading: false, error: "贴纸包加载失败")
            }
        }
    }
}

/// Archived regular sticker packs, with one-tap restore back into the 表情 panel.
struct ArchivedStickerSetsView: View {
    @Bindable var store: TelegramStore
    @State private var message: String?
    @State private var restoringIDs: Set<Int64> = []

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "已归档贴纸包")
            ScrollView {
                VStack(spacing: 10) {
                    if let message {
                        Text(message)
                            .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if store.archivedStickerSets.isEmpty {
                        EmptyState(text: "暂无已归档的贴纸包")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(store.archivedStickerSets) { set in
                                archivedRow(set)
                            }
                            if !store.archivedStickerSetsReachedEnd {
                                Button { store.loadArchivedStickerSets(reset: false) } label: {
                                    Text("加载更多")
                                        .font(.system(size: 14)).foregroundStyle(WeColors.green)
                                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                                }
                            } else {
                                Text("没有更多了")
                                    .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                            }
                        }
                        .background(WeUIStyle.surface)
                    }
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadArchivedStickerSets() }
        .refreshable { store.loadArchivedStickerSets() }
    }

    private func archivedRow(_ set: StickerSetItem) -> some View {
        HStack(spacing: 12) {
            SetCoverView(store: store, cover: set.cover)
            VStack(alignment: .leading, spacing: 3) {
                Text(set.title.isEmpty ? "贴纸包" : set.title)
                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                Text("\(set.count) 个贴纸")
                    .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
            }
            Spacer(minLength: 6)
            if restoringIDs.contains(set.id) {
                ProgressView().controlSize(.small)
            } else {
                Button {
                    restoringIDs.insert(set.id)
                    store.changeStickerSetInstalled(set.id, installed: true) { error in
                        restoringIDs.remove(set.id)
                        if let error {
                            message = error
                        } else {
                            message = "已恢复“\(set.title)”"
                            store.loadArchivedStickerSets()
                        }
                    }
                } label: {
                    Text("恢复")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(WeColors.green)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .overlay(alignment: .bottomTrailing) {
            Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 68)
        }
    }
}
