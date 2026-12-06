import SwiftUI
import Photos
import AVFoundation

/// Telegram's attachment flow: album title, three-column grid, separate selection circles.
@MainActor final class TelegramPhotoLibrary: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var assets: [PHAsset] = []
    @Published var albums: [PHAssetCollection] = []
    @Published var albumID: String?
    let images = PHCachingImageManager()
    override init() { super.init(); PHPhotoLibrary.shared().register(self) }
    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
    func authorize() async {
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        reload()
    }
    func reload() {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { assets = []; return }
        var collections: [PHAssetCollection] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { album, _, _ in collections.append(album) }
        PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil).enumerateObjects { album, _, _ in
            if album.assetCollectionSubtype != .smartAlbumUserLibrary { collections.append(album) }
        }
        albums = collections.filter { PHAsset.fetchAssets(in: $0, options: nil).count > 0 }
        let options = PHFetchOptions(); options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let result: PHFetchResult<PHAsset>
        if let albumID, let album = albums.first(where: { $0.localIdentifier == albumID }) { result = PHAsset.fetchAssets(in: album, options: options) }
        else { albumID = nil; result = PHAsset.fetchAssets(with: options) }
        var items: [PHAsset] = []; result.enumerateObjects { asset, _, _ in items.append(asset) }; assets = items
    }
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) { Task { @MainActor [weak self] in self?.reload() } }

    func importAsset(_ asset: PHAsset, directory: URL) async throws -> TelegramMediaDraft {
        if asset.mediaType == .video {
            let options = PHVideoRequestOptions(); options.isNetworkAccessAllowed = true; options.deliveryMode = .highQualityFormat
            let session: AVAssetExportSession = try await withCheckedThrowingContinuation { continuation in
                images.requestExportSession(forVideo: asset, options: options, exportPreset: AVAssetExportPresetPassthrough) { session, info in
                    if let session { continuation.resume(returning: session) }
                    else { continuation.resume(throwing: info?[PHImageErrorKey] as? Error ?? CocoaError(.fileReadUnknown)) }
                }
            }
            let type: AVFileType = session.supportedFileTypes.contains(.mov) ? .mov : .mp4
            let url = directory.appendingPathComponent(UUID().uuidString + (type == .mov ? ".mov" : ".mp4"))
            session.outputURL = url; session.outputFileType = type
            await session.export()
            guard session.status == .completed else { try? FileManager.default.removeItem(at: url); throw session.error ?? CocoaError(.fileReadUnknown) }
            if Task.isCancelled { try? FileManager.default.removeItem(at: url); throw CancellationError() }
            return TelegramMediaDraft(url: url, isVideo: true)
        }
        let options = PHImageRequestOptions(); options.isNetworkAccessAllowed = true; options.version = .current; options.deliveryMode = .highQualityFormat
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            images.requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: info?[PHImageErrorKey] as? Error ?? CocoaError(.fileReadUnknown)) }
            }
        }
        try Task.checkCancellation()
        let url = directory.appendingPathComponent(UUID().uuidString + ".image")
        try data.write(to: url, options: .atomic)
        return TelegramMediaDraft(url: url, isVideo: false)
    }
}

struct TelegramMediaPicker: View {
    let story: Bool
    var editorStore: TelegramStore? = nil
    var allowPhotos = true
    var allowVideos = true
    var allowsSpoilers = true
    var selectionLimit = 10
    let directory: URL
    let onCancel: () -> Void
    let onSelect: ([TelegramMediaDraft]) -> Void
    @StateObject private var library = TelegramPhotoLibrary()
    @State private var selected: [PHAsset] = []
    @State private var importing = false
    @State private var failure: String?
    @State private var importTask: Task<Void, Never>?
    @State private var spoilerIDs: Set<String> = []
    @State private var edited: [String: TelegramMediaDraft] = [:]
    @State private var previewID: String?
    @State private var showingPreview = false
    private var available: [PHAsset] { library.assets.filter { $0.mediaType == .video ? allowVideos : allowPhotos } }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("取消", action: onCancel).frame(minWidth: 54, minHeight: 44).disabled(importing)
                Spacer(minLength: 0)
                Menu {
                    Button("最近项目") { library.albumID = nil; library.reload() }
                    ForEach(library.albums, id: \.localIdentifier) { album in
                        Button(album.localizedTitle ?? "相册") { library.albumID = album.localIdentifier; library.reload() }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(library.albums.first(where: { $0.localIdentifier == library.albumID })?.localizedTitle ?? "最近项目").font(.headline).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }.foregroundStyle(.white).frame(minHeight: 44)
                }.disabled(importing)
                Spacer(minLength: 0)
                if allowsSpoilers && !story {
                    Menu {
                        let add = selected.contains { !spoilerIDs.contains($0.localIdentifier) }
                        Button(add ? "为所选媒体添加遮罩" : "移除所选媒体遮罩", systemImage: "eye.slash") {
                            for asset in selected {
                                let id = asset.localIdentifier
                                if add { spoilerIDs.insert(id) } else { spoilerIDs.remove(id) }
                                if edited[id] != nil { edited[id]?.hasSpoiler = add }
                            }
                        }.disabled(selected.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.system(size: 22)).frame(width: 44, height: 44)
                    }.disabled(importing).accessibilityLabel("媒体选项").accessibilityIdentifier("mediaPickerSpoilerOptions")
                } else {
                    Text(story ? "动态" : "媒体").font(.subheadline).foregroundStyle(.white.opacity(0.65)).frame(minWidth: 54)
                }
            }.padding(.horizontal, 12).background(TelegramMediaStyle.panel)
            if library.status == .denied || library.status == .restricted {
                Spacer()
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 48)).padding()
                Text("允许访问照片和视频").font(.title3.weight(.semibold))
                Text("在系统设置中允许 Wegram 访问相册，以选择要发送的媒体。")
                    .font(.body).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).padding()
                Button("打开设置") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }.padding(12)
                Spacer()
            } else if library.status == .notDetermined { Spacer(); ProgressView().tint(.white); Spacer() }
            else {
                if library.status == .limited {
                    HStack {
                        Text("仅显示允许访问的照片").font(.footnote)
                        Spacer()
                        Button("管理") { presentLimitedAccess() }.font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    }.padding(.horizontal, 12).background(TelegramMediaStyle.panel)
                }
                GeometryReader { geometry in
                    let side = max(1, (geometry.size.width - 2) / 3)
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 3), spacing: 1) {
                            ForEach(available, id: \.localIdentifier) { asset in
                                ZStack(alignment: .topTrailing) {
                                    Button { open(asset) } label: {
                                        TelegramAssetThumbnail(asset: asset, manager: library.images)
                                            .frame(width: side, height: side).clipped()
                                            .mediaSpoiler(spoilerIDs.contains(asset.localIdentifier))
                                            .overlay(alignment: .bottomTrailing) {
                                                if asset.mediaType == .video {
                                                    HStack(spacing: 4) { Image(systemName: "video.fill"); Text(Self.duration(asset.duration)).monospacedDigit() }
                                                        .font(.caption.weight(.semibold)).padding(5)
                                                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 5)).padding(4)
                                                }
                                            }
                                            .overlay(alignment: .bottomLeading) {
                                                if edited[asset.localIdentifier]?.photo.hasChanges == true {
                                                    Label("已编辑", systemImage: "pencil").font(.caption2)
                                                        .padding(5).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4)).padding(4)
                                                }
                                            }
                                    }.accessibilityLabel(asset.mediaType == .video ? "预览视频，\(Self.duration(asset.duration))" : "预览照片")
                                    .accessibilityIdentifier("mediaPickerPreview.\(asset.localIdentifier)")
                                    if !story {
                                        Button { toggle(asset) } label: {
                                            let index = selected.firstIndex(where: { $0.localIdentifier == asset.localIdentifier })
                                            ZStack {
                                                Circle().fill(index == nil ? Color.black.opacity(0.22) : TelegramMediaStyle.accent)
                                                Circle().strokeBorder(.white, lineWidth: 1.5)
                                                if let index { Text("\(index + 1)").font(.system(size: 14, weight: .semibold)) }
                                            }.frame(width: 25, height: 25).frame(width: 44, height: 44)
                                        }.accessibilityLabel(selected.contains(where: { $0.localIdentifier == asset.localIdentifier }) ? "取消选择" : "选择媒体")
                                        .accessibilityIdentifier("mediaPickerSelect.\(asset.localIdentifier)")
                                    }
                                }.disabled(importing)
                            }
                        }
                        if available.isEmpty { ContentUnavailableView("没有照片或视频", systemImage: "photo", description: Text("拍摄媒体或选择其他相册后重试。")).padding(.top, 80) }
                    }
                }
            }
            if let failure { Text(failure).font(.footnote).foregroundStyle(.red).padding(10).accessibilityLabel("读取失败：\(failure)") }
            if importing {
                HStack { ProgressView().tint(.white); Text("正在从相册读取…") }.font(.subheadline).padding(18)
            } else if !story {
                HStack {
                    Text(selected.isEmpty ? "选择照片或视频" : "已选择 \(selected.count) 项").font(.subheadline).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Button { load(selected) } label: {
                        HStack { Text("下一步"); if !selected.isEmpty { Text("\(selected.count)").padding(.horizontal, 7).background(.white.opacity(0.2), in: Capsule()) }; Image(systemName: "chevron.right") }
                            .font(.body.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 44)
                            .background(TelegramMediaStyle.accent, in: Capsule())
                    }.disabled(selected.isEmpty).opacity(selected.isEmpty ? 0.4 : 1).accessibilityIdentifier("mediaPickerNext")
                }.padding(12).background(TelegramMediaStyle.panel)
            }
        }
        .foregroundStyle(.white).tint(TelegramMediaStyle.accent).background(TelegramMediaStyle.background)
        .environment(\.colorScheme, .dark)
        .task { await library.authorize() }
        .accessibilityHidden(showingPreview)
        .overlay {
            if showingPreview { AnyView(preview).background(.black) }
        }
        .onDisappear { importTask?.cancel() }
    }

    private var preview: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let previewID, let position = available.firstIndex(where: { $0.localIdentifier == previewID }) {
                if let item = edited[previewID] {
                    TelegramMediaComposer(editorStore: editorStore, initial: [item], allowsSpoilers: allowsSpoilers && !story,
                        pickerPreview: MediaPickerPreviewContext(
                            title: "\(position + 1) / \(available.count)",
                            selectedNumber: selected.firstIndex(where: { $0.localIdentifier == previewID }).map { $0 + 1 },
                            onToggle: { toggle(available[position]) },
                            onChange: {
                                edited[previewID] = $0
                                if $0.hasSpoiler { spoilerIDs.insert(previewID) } else { spoilerIDs.remove(previewID) }
                            },
                            onClose: { showingPreview = false },
                            onMove: { direction in
                                let next = position + direction
                                guard available.indices.contains(next) else { return }
                                self.previewID = available[next].localIdentifier
                            }))
                        .id(previewID)
                } else {
                    ProgressView("正在读取媒体…").tint(.white).foregroundStyle(.white)
                    VStack { HStack { Button("返回最近项目") { showingPreview = false }; Spacer() }; Spacer() }.padding()
                }
            }
        }
        .overlay(alignment: .top) {
            if let failure { Text(failure).font(.footnote).foregroundStyle(.red).padding().padding(.top, 48) }
        }
        .task(id: previewID) {
            guard let previewID, edited[previewID] == nil,
                  let asset = available.first(where: { $0.localIdentifier == previewID }) else { return }
            do {
                var item = try await library.importAsset(asset, directory: directory)
                item.hasSpoiler = spoilerIDs.contains(previewID)
                if Task.isCancelled { try? FileManager.default.removeItem(at: item.url); return }
                edited[previewID] = item
            } catch {
                if !Task.isCancelled { failure = "无法读取媒体：\(error.localizedDescription)" }
            }
        }
        .environment(\.colorScheme, .dark)
    }
    private func toggle(_ asset: PHAsset) {
        if let index = selected.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) { selected.remove(at: index) }
        else if selected.count < selectionLimit { selected.append(asset); failure = nil }
        else { failure = "每次最多选择 \(selectionLimit) 项媒体" }
    }
    private func open(_ asset: PHAsset) {
        if story { load([asset]) }
        else {
            failure = nil; previewID = asset.localIdentifier; showingPreview = true
        }
    }
    private func load(_ assets: [PHAsset]) {
        guard !importing, !assets.isEmpty else { return }
        importing = true; failure = nil
        importTask = Task { @MainActor in
            var drafts: [TelegramMediaDraft] = []
            do {
                for asset in assets {
                    var draft: TelegramMediaDraft
                    if let cached = edited[asset.localIdentifier] { draft = cached }
                    else { draft = try await library.importAsset(asset, directory: directory) }
                    draft.hasSpoiler = allowsSpoilers && !story && spoilerIDs.contains(asset.localIdentifier)
                    edited[asset.localIdentifier] = draft; drafts.append(draft)
                }
                try Task.checkCancellation()
                importing = false; onSelect(drafts)
            } catch {
                importing = false
                if !Task.isCancelled { failure = "无法读取媒体：\(error.localizedDescription)" }
            }
        }
    }
    private static func duration(_ value: Double) -> String { String(format: "%d:%02d", Int(value) / 60, Int(value) % 60) }
    private func presentLimitedAccess() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              var controller = scene.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        while let presented = controller.presentedViewController { controller = presented }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
    }
}

private struct TelegramAssetThumbnail: View {
    let asset: PHAsset
    let manager: PHCachingImageManager
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?
    var body: some View {
        ZStack { Color(white: 0.14); if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .task(id: asset.localIdentifier) {
                if let request { manager.cancelImageRequest(request) }
                let options = PHImageRequestOptions(); options.deliveryMode = .opportunistic; options.resizeMode = .fast
                request = manager.requestImage(for: asset, targetSize: CGSize(width: 400, height: 400), contentMode: .aspectFill, options: options) { value, _ in
                    if let value { DispatchQueue.main.async { image = value } }
                }
            }.onDisappear { if let request { manager.cancelImageRequest(request) } }
    }
}
