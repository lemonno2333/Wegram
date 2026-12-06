import SwiftUI

/// TDLib's persistent file-download list keeps the message that supplied each file,
/// matching Telegram's downloading / recently downloaded sections.
enum DownloadListFilter: String, CaseIterable, Identifiable {
    case all = "全部", active = "下载中", completed = "已完成"
    var id: Self { self }
    func includes(_ item: FileDownloadItem) -> Bool {
        self == .all || (self == .completed ? item.isComplete : !item.isComplete)
    }
}

struct FileDownloadItem: Identifiable, Hashable {
    let id: Int64
    let message: MessageItem
    let addDate: Int
    var completeDate: Int
    var isPaused: Bool
    var isComplete: Bool { completeDate > 0 }
    var title: String {
        if let name = message.fileName, !name.isEmpty { return name }
        switch message.kind {
        case .photo: return "图片"
        case .video: return "视频"
        case .animation: return "动画"
        case .voice: return "语音消息"
        case .videoNote: return "视频消息"
        case .audio: return "音频"
        default: return "文件"
        }
    }
    var symbol: String {
        switch message.kind {
        case .photo: return "photo"
        case .video, .animation, .videoNote: return "video"
        case .audio, .voice: return "waveform"
        default: return "doc"
        }
    }
}

struct FileDownloadCounts: Equatable {
    var active = 0
    var paused = 0
    var completed = 0
    init(_ raw: [String: Any] = [:]) {
        active = raw.int("active_count"); paused = raw.int("paused_count"); completed = raw.int("completed_count")
    }
    var allPaused: Bool { active > 0 && paused >= active }
}

/// WeUI cells, spacing and colors; download controls follow Telegram where WeChat
/// doesn't have a matching persistent queue.
struct DownloadManagerView: View {
    @Bindable var store: TelegramStore
    @State private var query = ""
    @State private var filter = DownloadListFilter.all
    @State private var showActions = false
    @State private var removeItem: FileDownloadItem?
    @State private var clearCompleted = false
    @State private var previewURL: URL?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "下载管理", trailingSymbol: "ellipsis") { showActions = true }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(WeUIStyle.tertiaryText)
                TextField("搜索下载的文件", text: $query).submitLabel(.search)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .foregroundStyle(WeUIStyle.tertiaryText).accessibilityLabel("清空搜索")
                }
            }.padding(.horizontal, 12).frame(minHeight: 40)
                .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 6))
                .padding(.horizontal, 16).padding(.vertical, 10)
            Picker("下载状态", selection: $filter) {
                ForEach(DownloadListFilter.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 12)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let error = store.fileDownloadsError {
                        Text(error).font(.system(size: 14)).foregroundStyle(WeUIStyle.warning).padding(16)
                        if store.fileDownloads.isEmpty {
                            Button("重试") { store.loadFileDownloads() }.padding(12)
                        }
                    }
                    ForEach(store.fileDownloads) { item in downloadRow(item) }
                    if store.fileDownloadsLoading {
                        ProgressView().padding(28).frame(maxWidth: .infinity)
                    } else if store.fileDownloads.isEmpty, store.fileDownloadsError == nil {
                        EmptyState(text: query.isEmpty ? (filter == .completed ? "暂无已完成的下载" : "暂无下载记录") : "没有找到文件")
                            .padding(.top, 44)
                    } else if store.fileDownloadsHasMore {
                        Button("加载更多") { store.loadFileDownloads(more: true) }
                            .foregroundStyle(WeUIStyle.link).frame(maxWidth: .infinity, minHeight: 52)
                    }
                }
                Text("下载记录保存在本机。移除记录会停止该下载，并保留已缓存的文件。")
                    .font(.system(size: 12)).foregroundStyle(WeUIStyle.tertiaryText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.scrollDismissesKeyboard(.interactively)
                .refreshable { store.loadFileDownloads() }
        }.background(WeUIStyle.background)
            .toolbar(.hidden, for: .navigationBar)
            .buttonStyle(.plain)
            .onAppear {
                store.fileDownloadsVisible = true
                #if DEBUG
                if store.isPreview {
                    let status = UserDefaults.standard.string(forKey: "WegramPreviewDownloadsFilter")
                    if status == "active" { filter = .active }
                    if status == "completed" { filter = .completed }
                    query = UserDefaults.standard.string(forKey: "WegramPreviewDownloadsQuery") ?? ""
                }
                #endif
            }
            .onDisappear { store.fileDownloadsVisible = false }
            .task(id: "\(query)|\(filter.rawValue)") {
                do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
                guard !Task.isCancelled else { return }
                store.loadFileDownloads(query: query, filter: filter)
            }
            .confirmationDialog("下载管理", isPresented: $showActions, titleVisibility: .hidden) {
                if store.fileDownloadCounts.active > 0 {
                    Button(store.fileDownloadCounts.allPaused ? "全部继续" : "全部暂停") {
                        store.setAllDownloadsPaused(!store.fileDownloadCounts.allPaused)
                    }.disabled(store.fileDownloadsBulkBusy || !store.fileDownloadOperations.isEmpty)
                }
                if store.fileDownloadCounts.completed > 0 {
                    Button("清空已完成的记录", role: .destructive) { clearCompleted = true }
                        .disabled(store.fileDownloadsBulkBusy || !store.fileDownloadOperations.isEmpty)
                }
                Button("取消", role: .cancel) { }
            }
            .confirmationDialog("清空已完成的下载记录？", isPresented: $clearCompleted, titleVisibility: .visible) {
                Button("清空记录", role: .destructive) { store.clearCompletedDownloads() }
                Button("取消", role: .cancel) { }
            } message: { Text("已缓存的文件会保留，聊天消息不会被删除。") }
            .confirmationDialog("移除这条下载记录？", isPresented: Binding(get: { removeItem != nil }, set: { if !$0 { removeItem = nil } }), titleVisibility: .visible) {
                if let item = removeItem {
                    Button(item.isComplete ? "移除记录" : "停止下载并移除记录", role: .destructive) {
                        store.removeFileDownload(item.id); removeItem = nil
                    }
                }
                Button("取消", role: .cancel) { removeItem = nil }
            } message: { Text("已缓存的文件会保留，聊天消息不会被删除。") }
            .sheet(isPresented: Binding(get: { previewURL != nil }, set: { if !$0 { previewURL = nil } })) {
                if let previewURL { DocumentPreviewSheet(url: previewURL) }
            }
    }

    private func downloadRow(_ item: FileDownloadItem) -> some View {
        let progress = store.fileProgress[item.id]
        let busy = store.fileDownloadOperations.contains(item.id) || store.fileDownloadsBulkBusy
        return HStack(spacing: 12) {
            Image(systemName: item.symbol).font(.system(size: 25)).foregroundStyle(WeColors.green)
                .frame(width: 48, height: 54).background(WeColors.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).font(.system(size: 16)).lineLimit(2).foregroundStyle(WeUIStyle.primaryText)
                Text(store.chat(by: item.message.chatID)?.title ?? store.senderName(for: item.message.senderID, fallback: "聊天消息"))
                    .font(.system(size: 12)).foregroundStyle(WeUIStyle.tertiaryText).lineLimit(1)
                Text(status(item, progress: progress)).font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
                if !item.isComplete {
                    ProgressView(value: progress?.fraction ?? 0).tint(WeColors.green)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if busy { ProgressView().frame(width: 44, height: 44) }
            else {
                Button {
                    if item.isComplete { open(item) }
                    else { store.setFileDownloadPaused(item.id, paused: !item.isPaused) }
                } label: {
                    Image(systemName: item.isComplete ? "doc.viewfinder" : (item.isPaused ? "play.circle" : "pause.circle"))
                        .font(.system(size: 23)).foregroundStyle(WeUIStyle.link).frame(width: 44, height: 44)
                }.accessibilityLabel(item.isComplete ? "打开文件" : (item.isPaused ? "继续下载" : "暂停下载"))
            }
            Menu {
                Button("在聊天中查看") { store.showFileDownloadMessage(item) }
                Button("移除记录", role: .destructive) { removeItem = item }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(WeUIStyle.secondaryText).frame(width: 44, height: 44)
            }.disabled(busy).accessibilityLabel("文件操作")
        }.padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 14)
            .background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 76) }
    }

    private func status(_ item: FileDownloadItem, progress: FileProgress?) -> String {
        let total = max(progress?.total ?? 0, item.message.fileSize)
        let size = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        if item.isComplete { return "已完成 · \(size)" }
        let received = ByteCountFormatter.string(fromByteCount: progress?.downloaded ?? 0, countStyle: .file)
        return "\(item.isPaused ? "已暂停" : "下载中") · \(received) / \(size)"
    }

    private func open(_ item: FileDownloadItem) {
        guard item.message.canBeSaved, item.message.autoDeleteIn == 0,
              store.chat(by: item.message.chatID)?.hasProtectedContent != true,
              store.chat(by: item.message.chatID)?.isSecret != true else {
            store.showToast("此文件受保护，请在聊天中查看"); return
        }
        guard let path = store.localPath(for: item.id, fallback: item.message.filePath), FileManager.default.fileExists(atPath: path) else {
            store.showToast("缓存已清理，请在聊天中重新下载"); return
        }
        previewURL = DocumentPreviewSheet.previewURL(path: path, name: item.message.fileName)
    }
}
