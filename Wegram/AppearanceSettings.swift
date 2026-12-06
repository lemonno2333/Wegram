import SwiftUI
import UIKit
import PhotosUI

// WeChat's 通用 → 聊天背景. WeChat ships a set of preset chat backgrounds plus a
// "从相册选择" option; the chosen background is applied to every chat.

enum ChatBackgroundStyle: String, CaseIterable, Identifiable {
    case weChatGray
    case light
    case dark
    case green
    case blue
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weChatGray: return "微信灰"
        case .light: return "浅色"
        case .dark: return "深色"
        case .green: return "绿色"
        case .blue: return "蓝色"
        case .custom: return "自定义"
        }
    }

    /// The fill colour of a preset background. `.custom` uses the stored image instead.
    var color: Color {
        switch self {
        case .weChatGray: return WeUIStyle.background
        case .light: return Color(white: 0.98)
        case .dark: return Color(red: 0.16, green: 0.17, blue: 0.19)
        case .green: return Color(red: 0.86, green: 0.93, blue: 0.86)
        case .blue: return Color(red: 0.85, green: 0.90, blue: 0.96)
        case .custom: return WeUIStyle.background
        }
    }

    var telegramRGBColor: Int32 {
        switch self {
        case .weChatGray: return 0xEEEEEE
        case .light: return 0xFAFAFA
        case .dark: return 0x292B30
        case .green: return 0xDBEDDB
        case .blue: return 0xD9E6F5
        case .custom: return 0xEEEEEE
        }
    }

    static func color(telegramRGB value: Int32) -> Color {
        let rgb = UInt32(bitPattern: value) & 0xFFFFFF
        return Color(red: Double((rgb >> 16) & 0xFF) / 255,
                     green: Double((rgb >> 8) & 0xFF) / 255,
                     blue: Double(rgb & 0xFF) / 255)
    }

    static func fill(telegramRGB colors: [Int32], angle: Int) -> AnyShapeStyle {
        // The synced default gray is a theme token, not a fixed custom fill.
        if colors == [ChatBackgroundStyle.weChatGray.telegramRGBColor] {
            return AnyShapeStyle(ChatBackgroundStyle.weChatGray.color)
        }
        let colors = colors.map { color(telegramRGB: $0) }
        guard colors.count > 1 else {
            return AnyShapeStyle(colors.first ?? ChatBackgroundStyle.weChatGray.color)
        }
        let radians = Double(angle) * .pi / 180
        let dx = cos(radians) * 0.5
        let dy = sin(radians) * 0.5
        return AnyShapeStyle(LinearGradient(
            colors: colors,
            startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
            endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)))
    }

    /// Dark backgrounds need light text for the WeChat time labels.
    var isDark: Bool { self == .dark }

    static var presets: [ChatBackgroundStyle] { [.weChatGray, .light, .dark, .green, .blue] }
}

struct ChatBackgroundOverride: Equatable {
    var style: ChatBackgroundStyle
    var imagePath: String? = nil
    var remoteColors: [Int32]? = nil
    var gradientAngle = 0
    var fileID: Int64? = nil
    var isDownloading = false
    var downloadFailed = false
}

/// Renders the chat background: a preset colour, or the user's chosen photo.
struct ChatBackgroundView: View {
    @Bindable var store: TelegramStore
    var chatID: Int64? = nil

    private var override: ChatBackgroundOverride? {
        chatID.flatMap { store.chatBackgroundOverrides[$0] }
    }

    private var style: ChatBackgroundStyle { override?.style ?? store.chatBackground }
    private var imagePath: String? { override == nil ? store.chatBackgroundImagePath : override?.imagePath }
    private var remoteColors: [Int32]? { override == nil ? store.chatBackgroundRemoteColors : override?.remoteColors }
    private var gradientAngle: Int { override == nil ? store.chatBackgroundGradientAngle : override?.gradientAngle ?? 0 }
    private var downloadTaskKey: String { "\(chatID ?? 0):\(override?.fileID ?? 0)" }

    var body: some View {
        Group {
            if style == .custom, let path = imagePath {
                GeometryReader { geo in
                    CachedLocalImage(path: path,
                                     maxPixel: max(UIScreen.main.bounds.width, UIScreen.main.bounds.height) * UIScreen.main.scale) {
                        style.color
                    }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            } else if let colors = remoteColors {
                Rectangle().fill(ChatBackgroundStyle.fill(
                    telegramRGB: colors, angle: gradientAngle))
            } else {
                style.color
            }
        }
        .ignoresSafeArea()
        .task(id: downloadTaskKey) {
            guard let chatID else { return }
            store.ensureChatBackgroundDownloaded(for: chatID)
        }
    }
}

/// WeChat-style background picker: preset swatches plus a photo-library option.
struct ChatBackgroundPickerView: View {
    @Bindable var store: TelegramStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: PhotosPickerItem?
    @State private var loadingImage = false
    @State private var showPicker = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "聊天背景")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("选择背景图")
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        .padding(.horizontal, 16).padding(.top, 8)
                    if store.chatBackgroundSyncing || store.chatBackgroundDownloading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(store.chatBackgroundSyncing ? "正在同步…" : "正在下载账户背景…")
                                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        }
                        .padding(.horizontal, 16)
                    }
                    if let error = store.chatBackgroundSyncError {
                        HStack(spacing: 12) {
                            Text(error)
                                .font(.system(size: 13)).foregroundStyle(.red)
                            Spacer(minLength: 8)
                            if store.canRetryChatBackgroundDownload {
                                Button("重试下载") { store.retryChatBackgroundDownload() }
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(WeColors.green)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    if let colors = store.chatBackgroundRemoteColors,
                       colors.count != 1 || !ChatBackgroundStyle.presets.contains(where: { $0.telegramRGBColor == colors.first }) {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(ChatBackgroundStyle.fill(
                                    telegramRGB: colors, angle: store.chatBackgroundGradientAngle))
                                .frame(width: 42, height: 42)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(WeUIStyle.separator, lineWidth: 0.5))
                            Text("当前账户背景")
                                .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                        }
                        .padding(.horizontal, 16)
                    }
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(ChatBackgroundStyle.presets) { style in
                            Button { store.setChatBackground(style) } label: {
                                swatch(style)
                            }
                            .buttonStyle(.plain)
                            .disabled(loadingImage || store.chatBackgroundSyncing)
                        }
                        Button { pickPhoto() } label: {
                            customSwatch
                        }
                        .buttonStyle(.plain)
                        .disabled(loadingImage || store.chatBackgroundSyncing)
                    }
                    .padding(.horizontal, 16)

                    if store.chatBackground == .custom, store.chatBackgroundImagePath != nil {
                        Button(role: .destructive) { store.setChatBackground(.weChatGray) } label: {
                            Text("移除自定义背景")
                                .font(.system(size: 16)).foregroundStyle(.red)
                                .frame(maxWidth: .infinity).frame(height: 52)
                                .background(WeUIStyle.surface)
                        }
                        .buttonStyle(.plain)
                        .disabled(store.chatBackgroundSyncing)
                        .padding(.top, 8)
                    }
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .photosPicker(isPresented: $showPicker, selection: $selection, matching: .images)
        .onChange(of: selection) { _, item in
            guard let item else { return }
            loadingImage = true
            Task {
                defer { loadingImage = false }
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    store.reportChatBackgroundError("无法读取所选图片")
                    return
                }
                store.setCustomChatBackground(data: data)
                selection = nil
            }
        }
    }

    private func pickPhoto() {
        selection = nil
        showPicker = true
    }

    private func swatch(_ style: ChatBackgroundStyle) -> some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(style.color)
                if store.chatBackground == style &&
                    (store.chatBackgroundRemoteColors?.count != 1 || store.chatBackgroundRemoteColors?.first == style.telegramRGBColor) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(WeColors.green)
                        .background(Circle().fill(.white).padding(2))
                }
            }
            .frame(height: 92)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(WeUIStyle.separator, lineWidth: 0.5))
            Text(style.title).font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
        }
    }

    private var customSwatch: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.94))
                if loadingImage || store.chatBackgroundDownloading {
                    ProgressView()
                } else if store.chatBackground == .custom, let path = store.chatBackgroundImagePath,
                          let image = UIImage(contentsOfFile: path) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(height: 92).clipShape(RoundedRectangle(cornerRadius: 8))
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22)).foregroundStyle(WeColors.green)
                        .background(Circle().fill(.white).padding(2))
                } else {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 24)).foregroundStyle(WeUIStyle.secondaryText)
                }
            }
            .frame(height: 92)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(WeUIStyle.separator, lineWidth: 0.5))
            Text("从相册选择").font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
        }
    }
}

struct ChatAppearanceView: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var loadingPhoto = false

    private let backgroundColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
    private let themeColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)

    private var override: ChatBackgroundOverride? { store.chatBackgroundOverrides[chatID] }
    private var isBusy: Bool { store.chatAppearanceBusy.contains(chatID) || loadingPhoto }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "聊天外观")
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if store.chatAppearanceBusy.contains(chatID) {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在同步聊天外观…")
                                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        }
                        .padding(.horizontal, 16)
                    }
                    if let error = store.chatAppearanceErrors[chatID] {
                        HStack(spacing: 12) {
                            Text(error)
                                .font(.system(size: 13)).foregroundStyle(WeUIStyle.warning)
                            Spacer(minLength: 8)
                            if override?.downloadFailed == true {
                                Button("重试下载") { store.retryChatBackgroundDownload(for: chatID) }
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(WeColors.green)
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        WeChatSectionHeader(title: "聊天背景")
                        LazyVGrid(columns: backgroundColumns, spacing: 14) {
                            ForEach(ChatBackgroundStyle.presets) { style in
                                backgroundSwatch(style)
                            }
                            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                                customSwatch
                            }
                            .buttonStyle(.plain)
                            .disabled(isBusy)
                        }
                        .padding(.horizontal, 16)

                        if override == nil {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(WeColors.green)
                                Text("当前跟随账户默认背景")
                                    .foregroundStyle(WeUIStyle.secondaryText)
                            }
                            .font(.system(size: 13))
                            .padding(.horizontal, 16)
                        } else {
                            Button {
                                store.resetChatBackground(for: chatID)
                            } label: {
                                HStack {
                                    Text("恢复账户默认背景")
                                        .foregroundStyle(WeUIStyle.primaryText)
                                    Spacer()
                                    WeUIAccessory()
                                }
                                .font(.system(size: 15))
                                .padding(.horizontal, 16)
                                .frame(minHeight: 48)
                                .background(WeUIStyle.surface)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            .disabled(isBusy)
                        }
                    }
                    .padding(.top, 8)

                    VStack(alignment: .leading, spacing: 12) {
                        WeChatSectionHeader(title: "聊天主题")
                        if store.availableChatThemeEmojis.isEmpty {
                            Text("暂无可用主题")
                                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                .padding(.horizontal, 16).padding(.vertical, 8)
                        } else {
                            LazyVGrid(columns: themeColumns, spacing: 10) {
                                ForEach(store.availableChatThemeEmojis, id: \.self) { emoji in
                                    themeButton(emoji)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        if store.chatThemeNames[chatID] != nil {
                            Button {
                                store.setChatTheme(nil, for: chatID)
                            } label: {
                                HStack {
                                    Text("恢复默认主题")
                                        .foregroundStyle(WeUIStyle.primaryText)
                                    Spacer()
                                    WeUIAccessory()
                                }
                                .font(.system(size: 15))
                                .padding(.horizontal, 16)
                                .frame(minHeight: 48)
                                .background(WeUIStyle.surface)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            .disabled(isBusy)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: "\(chatID):\(override?.fileID ?? 0)") {
            store.ensureChatBackgroundDownloaded(for: chatID)
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task { @MainActor in
                loadingPhoto = true
                defer { loadingPhoto = false; selectedPhoto = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        store.reportChatAppearanceError("无法读取所选图片", for: chatID)
                        return
                    }
                    store.setCustomChatBackground(data: data, for: chatID)
                } catch {
                    store.reportChatAppearanceError("无法读取所选图片", for: chatID)
                }
            }
        }
    }

    private func backgroundSwatch(_ style: ChatBackgroundStyle) -> some View {
        let selected = override?.style == style &&
            (override?.remoteColors?.count != 1 || override?.remoteColors?.first == style.telegramRGBColor)
        return Button {
            store.setChatBackground(style, for: chatID)
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(style.color)
                    .frame(height: 76)
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 22)).foregroundStyle(WeColors.green)
                                .background(Circle().fill(.white).padding(2))
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(WeUIStyle.separator, lineWidth: 0.5))
                Text(style.title).font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
    }

    private var customSwatch: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.94))
                if loadingPhoto || override?.isDownloading == true {
                    ProgressView()
                } else if override?.style == .custom, let path = override?.imagePath,
                          let image = UIImage(contentsOfFile: path) {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(height: 76).clipShape(RoundedRectangle(cornerRadius: 8))
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22)).foregroundStyle(WeColors.green)
                        .background(Circle().fill(.white).padding(2))
                } else {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 22)).foregroundStyle(WeUIStyle.secondaryText)
                }
            }
            .frame(height: 76)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(WeUIStyle.separator, lineWidth: 0.5))
            Text("从相册选择").font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
        }
    }

    private func themeButton(_ emoji: String) -> some View {
        let selected = store.chatThemeNames[chatID] == emoji
        return Button {
            store.setChatTheme(emoji, for: chatID)
        } label: {
            Text(emoji)
                .font(.system(size: 26))
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? WeColors.green : WeUIStyle.separator, lineWidth: selected ? 2 : 0.5))
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14)).foregroundStyle(WeColors.green)
                            .background(Circle().fill(.white).padding(1))
                            .offset(x: 3, y: -3)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityLabel("聊天主题 \(emoji)")
    }
}
