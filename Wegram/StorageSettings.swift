import SwiftUI

// Data & storage settings (Telegram's StorageDataSettingsController and
// NetworkUsageController): cache usage, auto-download presets and network usage.

struct StorageStatItem: Identifiable, Hashable {
    let id: String
    let label: String
    let size: Int64
    let count: Int

    static func label(for fileType: String) -> String {
        switch fileType {
        case "fileTypePhoto", "fileTypeProfilePhoto", "fileTypePhotoStory": return "图片"
        case "fileTypeVideo", "fileTypeVideoStory", "fileTypeLivePhotoVideo": return "视频"
        case "fileTypeAudio", "fileTypeVoiceNote", "fileTypeNotificationSound": return "音频"
        case "fileTypeDocument": return "文件"
        case "fileTypeSticker": return "贴纸"
        case "fileTypeAnimation": return "动画"
        case "fileTypeVideoNote": return "视频消息"
        case "fileTypeWallpaper": return "壁纸"
        case "fileTypeThumbnail": return "缩略图"
        default: return "其他"
        }
    }
}

struct StorageChatStatItem: Identifiable, Hashable {
    let id: Int64
    let size: Int64
    let count: Int
    let byFileType: [StorageStatItem]
}

struct AutoDownloadPreset: Identifiable, Hashable {
    let id: String          // TDLib NetworkType (@type)
    let title: String
    var isEnabled: Bool
    var maxPhotoSize: Int
    var maxVideoSize: Int64
    var maxOtherSize: Int64
    var preloadLargeVideos: Bool
    var preloadNextAudio: Bool
    var preloadStories: Bool
    var useLessDataForCalls: Bool

    init(id: String, title: String, tdlib: [String: Any]) {
        self.id = id
        self.title = title
        self.isEnabled = tdlib.bool("is_auto_download_enabled")
        self.maxPhotoSize = tdlib.int("max_photo_file_size")
        self.maxVideoSize = tdlib.int64("max_video_file_size")
        self.maxOtherSize = tdlib.int64("max_other_file_size")
        self.preloadLargeVideos = tdlib.bool("preload_large_videos")
        self.preloadNextAudio = tdlib.bool("preload_next_audio")
        self.preloadStories = tdlib.bool("preload_stories")
        self.useLessDataForCalls = tdlib.bool("use_less_data_for_calls")
    }

    var tdlib: [String: Any] {
        ["@type": "autoDownloadSettings",
         "is_auto_download_enabled": isEnabled,
         "max_photo_file_size": maxPhotoSize,
         "max_video_file_size": maxVideoSize,
         "max_other_file_size": maxOtherSize,
         "video_upload_bitrate": 0,
         "preload_large_videos": preloadLargeVideos,
         "preload_next_audio": preloadNextAudio,
         "preload_stories": preloadStories,
         "use_less_data_for_calls": useLessDataForCalls]
    }

    static func networkType(for key: String) -> String {
        switch key {
        case "low": return "networkTypeMobileRoaming"
        case "medium": return "networkTypeMobile"
        default: return "networkTypeWiFi"
        }
    }

    static func title(for key: String) -> String {
        switch key {
        case "low": return "漫游时"
        case "medium": return "使用移动网络时"
        default: return "使用 Wi-Fi 时"
        }
    }

    /// Telegram's photo-size choices (in bytes) shown as a compact label.
    var photoSizeLabel: String {
        maxPhotoSize <= 0 ? "从不" : ByteCountFormatter.string(fromByteCount: Int64(maxPhotoSize), countStyle: .file)
    }
}

struct NetworkUsage: Hashable {
    var sentBytes: Int64
    var receivedBytes: Int64
    var since: Date?
}

struct StorageSettingsView: View {
    @Bindable var store: TelegramStore
    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "数据和存储")
            UIKitScrollView {
                VStack(spacing: 10) {
                    usageSection
                    chatCacheSection
                    autoDownloadSection
                    networkSection
                    storagePathSection
                    NavigationLink(destination: ProxySettingsView(store: store)) {
                        DiscoverRow(symbol: "network", title: "代理设置", tint: .gray)
                    }
                    .background(WeUIStyle.surface)
                    NavigationLink(destination: DownloadManagerView(store: store)) {
                        DiscoverRow(symbol: "arrow.down.circle", title: "下载管理", tint: WeColors.green,
                                    detail: "下载进度和本机记录")
                    }
                    .background(WeUIStyle.surface)
                    NavigationLink(destination: MediaArchiveView(store: store)) {
                        DiscoverRow(symbol: "photo.stack", title: "已加载的媒体", tint: .blue,
                                    detail: "查看聊天中的图片和文件")
                    }
                    .background(WeUIStyle.surface)
                }
                .padding(.top, 10).padding(.bottom, 24)
            }
            .onAppear { store.loadStoragePathInfo() }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.loadStorageStatistics()
            store.loadAutoDownloadSettings()
            store.loadNetworkStatistics()
        }
        .confirmationDialog("清除缓存？", isPresented: $confirmClear) {
            Button("清除缓存", role: .destructive) { store.clearCache() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("将删除超过 3 天未使用的缓存文件，不会影响聊天记录。")
        }
    }

    private var usageSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "存储空间")
            VStack(spacing: 0) {
                HStack {
                    Text("总占用").font(.system(size: WeUIStyle.cellTitleFont)).foregroundStyle(WeUIStyle.primaryText)
                    Spacer()
                    if store.storageLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(ByteCountFormatter.string(fromByteCount: store.storageTotalSize, countStyle: .file))
                            .font(.system(size: WeUIStyle.cellDescriptionFont)).foregroundStyle(WeUIStyle.tertiaryText)
                    }
                }
                .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                .frame(minHeight: 50)
                .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }

                ForEach(store.storageStats) { stat in
                    HStack {
                        Text(stat.label).font(.system(size: WeUIStyle.cellTitleFont)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer()
                        Text("\(stat.count) 个 · \(ByteCountFormatter.string(fromByteCount: stat.size, countStyle: .file))")
                            .font(.system(size: WeUIStyle.cellDescriptionFont)).foregroundStyle(WeUIStyle.tertiaryText)
                    }
                    .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                    .frame(minHeight: 46)
                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
                }

                Button { confirmClear = true } label: {
                    HStack {
                        Text("清除缓存").font(.system(size: WeUIStyle.cellTitleFont)).foregroundStyle(WeColors.green)
                        Spacer()
                        if store.clearingStorage { ProgressView().controlSize(.small) }
                    }
                    .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                    .frame(minHeight: 50)
                }
                .disabled(store.isOptimizingStorage)
            }
            .background(WeUIStyle.surface)
        }
    }

    private var chatCacheSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "聊天缓存")
            NavigationLink(destination: StorageChatListView(store: store)) {
                HStack(spacing: 12) {
                    Text("按聊天查看")
                        .font(.system(size: WeUIStyle.cellTitleFont))
                        .foregroundStyle(WeUIStyle.primaryText)
                    Spacer(minLength: 8)
                    Text("\(store.storageChatStats.count) 个聊天")
                        .font(.system(size: WeUIStyle.cellDescriptionFont))
                        .foregroundStyle(WeUIStyle.tertiaryText)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WeUIStyle.tertiaryText)
                }
                .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                .frame(minHeight: 50)
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeUIStyle.surface)
        }
    }

    private var autoDownloadSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "自动下载媒体")
            VStack(spacing: 0) {
                ForEach(store.autoDownloadPresets) { preset in
                    AutoDownloadPresetRow(store: store, preset: preset)
                }
                if store.autoDownloadPresets.isEmpty {
                    Text("正在读取自动下载设置…")
                        .font(.system(size: WeUIStyle.cellDescriptionFont))
                        .foregroundStyle(WeUIStyle.tertiaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                        .frame(minHeight: 50)
                }
            }
            .background(WeUIStyle.surface)
        }
    }

    /// 存储位置：数据库与文件目录的路径和占用（TDLib 按账号分目录）。
    private var storagePathSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "存储位置")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
            if let info = store.storagePathInfo {
                VStack(spacing: 0) {
                    HStack {
                        Text("数据库").font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                        Spacer(minLength: 12)
                        Text(ByteCountFormatter.string(fromByteCount: info.databaseSize, countStyle: .file))
                            .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    Text(info.databasePath)
                        .font(.system(size: 11)).foregroundStyle(WeUIStyle.tertiaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.bottom, 10)
                    WeChatSeparator(inset: 16)
                    HStack {
                        Text("媒体文件").font(.system(size: 15)).foregroundStyle(WeColors.secondary)
                        Spacer(minLength: 12)
                        Text(ByteCountFormatter.string(fromByteCount: info.filesSize, countStyle: .file))
                            .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    Text(info.filesPath)
                        .font(.system(size: 11)).foregroundStyle(WeUIStyle.tertiaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.bottom, 10)
                }
                .background(WeUIStyle.surface)
            } else {
                Text("正在统计存储占用…")
                    .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).background(WeUIStyle.surface)
            }
        }
    }

    private var networkSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "网络用量")
            VStack(spacing: 0) {
                usageRow(title: "已发送", value: store.networkUsage.map { ByteCountFormatter.string(fromByteCount: $0.sentBytes, countStyle: .file) } ?? "—")
                usageRow(title: "已接收", value: store.networkUsage.map { ByteCountFormatter.string(fromByteCount: $0.receivedBytes, countStyle: .file) } ?? "—", last: true)
            }
            .background(WeUIStyle.surface)
        }
    }

    private func usageRow(title: String, value: String, last: Bool = false) -> some View {
        HStack {
            Text(title).font(.system(size: WeUIStyle.cellTitleFont)).foregroundStyle(WeUIStyle.primaryText)
            Spacer()
            Text(value).font(.system(size: WeUIStyle.cellDescriptionFont)).foregroundStyle(WeUIStyle.tertiaryText)
        }
        .padding(.horizontal, WeUIStyle.cellHorizontalInset)
        .frame(minHeight: 46)
        .overlay(alignment: .bottom) { if !last { WeChatSeparator(inset: 0) } }
    }
}

struct StorageChatListView: View {
    @Bindable var store: TelegramStore

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "聊天缓存")
            UIKitScrollView {
                VStack(spacing: 10) {
                    VStack(spacing: 0) {
                        if store.storageChatStats.isEmpty {
                            HStack {
                                if store.storageLoading { ProgressView().controlSize(.small) }
                                Text(store.storageLoading ? "正在读取缓存…" : "暂无聊天缓存")
                                    .font(.system(size: WeUIStyle.cellDescriptionFont))
                                    .foregroundStyle(WeUIStyle.tertiaryText)
                                Spacer()
                            }
                            .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                            .frame(minHeight: 50)
                        } else {
                            ForEach(store.storageChatStats) { item in
                                NavigationLink(destination: StorageChatDetailsView(store: store, chatID: item.id)) {
                                    chatRow(item)
                                }
                                .buttonStyle(WeUICellButtonStyle())
                            }
                        }
                    }
                    .background(WeUIStyle.surface)

                    Text("仅显示占用最多的 100 个聊天；其余聊天仍计入总占用。")
                        .font(.system(size: WeUIStyle.cellDescriptionFont))
                        .foregroundStyle(WeUIStyle.tertiaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                }
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func chatRow(_ item: StorageChatStatItem) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(store.chat(by: item.id)?.title ?? "聊天 \(item.id)")
                    .font(.system(size: WeUIStyle.cellTitleFont))
                    .foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                Text("\(item.count) 个文件")
                    .font(.system(size: WeUIStyle.cellDescriptionFont))
                    .foregroundStyle(WeUIStyle.tertiaryText)
            }
            Spacer(minLength: 8)
            Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                .font(.system(size: WeUIStyle.cellDescriptionFont))
                .foregroundStyle(WeUIStyle.secondaryText)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(WeUIStyle.tertiaryText)
        }
        .padding(.horizontal, WeUIStyle.cellHorizontalInset)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
    }
}

struct StorageChatDetailsView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var confirmClear = false

    private var item: StorageChatStatItem? {
        store.storageChatStats.first { $0.id == chatID }
    }

    private var title: String {
        store.chat(by: chatID)?.title ?? "聊天 \(chatID)"
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: title)
            UIKitScrollView {
                VStack(spacing: 10) {
                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "缓存占用")
                        if let item {
                            HStack {
                                Text("总占用")
                                    .font(.system(size: WeUIStyle.cellTitleFont))
                                    .foregroundStyle(WeUIStyle.primaryText)
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                                    .font(.system(size: WeUIStyle.cellDescriptionFont))
                                    .foregroundStyle(WeUIStyle.tertiaryText)
                            }
                            .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                            .frame(minHeight: 50)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }

                            ForEach(item.byFileType) { stat in
                                HStack {
                                    Text(stat.label)
                                        .font(.system(size: WeUIStyle.cellTitleFont))
                                        .foregroundStyle(WeUIStyle.primaryText)
                                    Spacer()
                                    Text("\(stat.count) 个 · \(ByteCountFormatter.string(fromByteCount: stat.size, countStyle: .file))")
                                        .font(.system(size: WeUIStyle.cellDescriptionFont))
                                        .foregroundStyle(WeUIStyle.tertiaryText)
                                }
                                .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                                .frame(minHeight: 46)
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
                            }
                        } else {
                            Text(store.storageLoading ? "正在读取缓存…" : "暂无可清理的缓存")
                                .font(.system(size: WeUIStyle.cellDescriptionFont))
                                .foregroundStyle(WeUIStyle.tertiaryText)
                                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                                .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                        }
                    }
                    .background(WeUIStyle.surface)

                    if item != nil {
                        VStack(spacing: 0) {
                            Button { confirmClear = true } label: {
                                HStack {
                                    Text("清除该聊天缓存")
                                        .font(.system(size: WeUIStyle.cellTitleFont))
                                        .foregroundStyle(WeColors.green)
                                    Spacer()
                                    if store.clearingStorageChatID == chatID {
                                        ProgressView().controlSize(.small)
                                    }
                                }
                                .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                                .frame(minHeight: 50)
                                .contentShape(Rectangle())
                            }
                            .disabled(store.isOptimizingStorage)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }
                        }
                        .background(WeUIStyle.surface)
                    }

                    Text("只清除该聊天的本机媒体缓存，不会删除消息或聊天记录。")
                        .font(.system(size: WeUIStyle.cellDescriptionFont))
                        .foregroundStyle(WeUIStyle.tertiaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, WeUIStyle.cellHorizontalInset)
                }
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("清除该聊天缓存？", isPresented: $confirmClear) {
            Button("清除缓存", role: .destructive) { store.clearChatCache(chatID) }
            Button("取消", role: .cancel) { }
        } message: {
            Text("只会清除本机缓存文件，不会影响聊天记录。")
        }
    }
}

private struct AutoDownloadPresetRow: View {
    @Bindable var store: TelegramStore
    @State var preset: AutoDownloadPreset
    @State private var expanded = false

    init(store: TelegramStore, preset: AutoDownloadPreset) {
        self.store = store
        _preset = State(initialValue: preset)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(preset.title).font(.system(size: WeUIStyle.cellTitleFont)).foregroundStyle(WeUIStyle.primaryText)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { preset.isEnabled },
                    set: { preset.isEnabled = $0; store.updateAutoDownloadPreset(preset) }
                ))
                .labelsHidden()
                .tint(WeColors.green)
            }
            .padding(.horizontal, WeUIStyle.cellHorizontalInset)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } }
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 0) }

            if expanded && preset.isEnabled {
                VStack(spacing: 0) {
                    detailRow("图片", preset.photoSizeLabel)
                    detailRow("视频", ByteCountFormatter.string(fromByteCount: preset.maxVideoSize, countStyle: .file))
                    detailRow("文件", ByteCountFormatter.string(fromByteCount: preset.maxOtherSize, countStyle: .file))
                    toggleRow("预加载大视频", Binding(
                        get: { preset.preloadLargeVideos },
                        set: { preset.preloadLargeVideos = $0; store.updateAutoDownloadPreset(preset) }))
                    toggleRow("预加载下一条音频", Binding(
                        get: { preset.preloadNextAudio },
                        set: { preset.preloadNextAudio = $0; store.updateAutoDownloadPreset(preset) }))
                    toggleRow("预加载动态", Binding(
                        get: { preset.preloadStories },
                        set: { preset.preloadStories = $0; store.updateAutoDownloadPreset(preset) }))
                    toggleRow("通话时减少流量", Binding(
                        get: { preset.useLessDataForCalls },
                        set: { preset.useLessDataForCalls = $0; store.updateAutoDownloadPreset(preset) }), last: true)
                }
                .background(WeColors.canvas.opacity(0.4))
                .transition(.opacity)
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: WeUIStyle.cellDescriptionFont)).foregroundStyle(WeUIStyle.secondaryText)
            Spacer()
            Text(value).font(.system(size: WeUIStyle.cellDescriptionFont)).foregroundStyle(WeUIStyle.tertiaryText)
        }
        .padding(.horizontal, WeUIStyle.cellHorizontalInset)
        .frame(minHeight: 40)
    }

    private func toggleRow(_ title: String, _ binding: Binding<Bool>, last: Bool = false) -> some View {
        HStack {
            Text(title).font(.system(size: WeUIStyle.cellDescriptionFont)).foregroundStyle(WeUIStyle.secondaryText)
            Spacer()
            Toggle("", isOn: binding).labelsHidden().tint(WeColors.green)
        }
        .padding(.horizontal, WeUIStyle.cellHorizontalInset)
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { if !last { WeChatSeparator(inset: 0) } }
    }
}
