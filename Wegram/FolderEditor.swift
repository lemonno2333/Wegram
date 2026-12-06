// Chat folder management, adapted from Telegram-iOS's ChatFolderController /
// ChatFolderPreviewController: a reorderable folder list plus a rules editor
// (name, icon, included/excluded chats and the include/exclude rule switches).
// Wegram renders it with the WeUI cell vocabulary used across the app.

import SwiftUI

/// Telegram folder icon names → SF Symbols. The name set matches TDLib's chatFolderIcon
/// ("All", "Unread", … "Palette"); Wegram renders each with the closest SF Symbol.
enum FolderIcon {
    static let names = ["All", "Unread", "Unmuted", "Bots", "Channels", "Groups", "Private",
                        "Custom", "Setup", "Cat", "Crown", "Favorite", "Flower", "Game", "Home",
                        "Love", "Mask", "Party", "Sport", "Study", "Trade", "Travel", "Work",
                        "Airplane", "Book", "Light", "Like", "Money", "Note", "Palette"]

    static func symbol(_ name: String) -> String {
        switch name {
        case "All": return "tray.full"
        case "Unread": return "envelope.badge"
        case "Unmuted": return "bell"
        case "Bots": return "cpu"
        case "Channels": return "megaphone"
        case "Groups": return "person.2"
        case "Private": return "person"
        case "Custom": return "folder"
        case "Setup": return "gearshape"
        case "Cat": return "cat"
        case "Crown": return "crown"
        case "Favorite": return "star"
        case "Flower": return "camera.macro"
        case "Game": return "gamecontroller"
        case "Home": return "house"
        case "Love": return "heart"
        case "Mask": return "theatermasks"
        case "Party": return "party.popper"
        case "Sport": return "figure.run"
        case "Study": return "book.closed"
        case "Trade": return "chart.line.uptrend.xyaxis"
        case "Travel": return "airplane"
        case "Work": return "briefcase"
        case "Airplane": return "airplane"
        case "Book": return "book"
        case "Light": return "lightbulb"
        case "Like": return "hand.thumbsup"
        case "Money": return "dollarsign.circle"
        case "Note": return "note.text"
        case "Palette": return "paintpalette"
        default: return "folder"
        }
    }

    /// Chinese labels for the icon picker; falls back to the raw TDLib name.
    static func title(_ name: String) -> String {
        switch name {
        case "All": return "全部"
        case "Unread": return "未读"
        case "Unmuted": return "未静音"
        case "Bots": return "机器人"
        case "Channels": return "频道"
        case "Groups": return "群组"
        case "Private": return "个人"
        case "Custom": return "自定义"
        case "Setup": return "设置"
        case "Cat": return "猫"
        case "Crown": return "皇冠"
        case "Favorite": return "收藏"
        case "Flower": return "花"
        case "Game": return "游戏"
        case "Home": return "家庭"
        case "Love": return "爱心"
        case "Mask": return "面具"
        case "Party": return "派对"
        case "Sport": return "运动"
        case "Study": return "学习"
        case "Trade": return "交易"
        case "Travel": return "旅行"
        case "Work": return "工作"
        case "Airplane": return "飞机"
        case "Book": return "书"
        case "Light": return "灯泡"
        case "Like": return "点赞"
        case "Money": return "金钱"
        case "Note": return "笔记"
        case "Palette": return "调色板"
        default: return name
        }
    }
}

/// A small square folder icon badge, matching Telegram's folder chip.
struct FolderIconBadge: View {
    let name: String
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: FolderIcon.symbol(name))
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(WeColors.green, in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

private enum FolderRoute: Hashable {
    case new
    case edit(Int32)
}

/// The sheet opened from the chat-list "…" button: reorder, edit, create and delete folders.
struct FolderManagerSheet: View {
    @Bindable var store: TelegramStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [FolderRoute] = []
    @State private var pendingDelete: ChatFolderItem?
    @State private var editMode: EditMode = .inactive

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                WeChatSheetHeader(title: "聊天文件夹", actionTitle: "完成") { dismiss() }
                List {
                    Section {
                        ForEach(store.chatFolders) { folder in
                            NavigationLink(value: FolderRoute.edit(folder.id)) {
                                FolderManagerRow(folder: folder, count: folderCount(folder))
                            }
                        }
                        .onMove { indices, newOffset in
                            var ids = store.chatFolders.map(\.id)
                            ids.move(fromOffsets: indices, toOffset: newOffset)
                            store.reorderFolders(ids, mainPosition: store.folderMainPosition)
                        }
                        .onDelete { offsets in
                            if let index = offsets.first { pendingDelete = store.chatFolders[index] }
                        }
                    } footer: {
                        Text("拖动可调整顺序，左滑可删除。")
                    }
                    Section {
                        Button {
                            path.append(.new)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "plus")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(WeColors.green)
                                    .frame(width: 30, height: 30)
                                Text("新建文件夹")
                                    .font(.system(size: 17))
                                    .foregroundStyle(WeUIStyle.primaryText)
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .environment(\.editMode, $editMode)
                .scrollContentBackground(.hidden)
                .background(WeUIStyle.background)
                .overlay(alignment: .topTrailing) {
                    if !store.chatFolders.isEmpty {
                        Button(editMode == .active ? "完成" : "排序") {
                            withAnimation { editMode = editMode == .active ? .inactive : .active }
                        }
                        .font(.system(size: 15))
                        .foregroundStyle(WeColors.green)
                        .padding(.trailing, 16)
                        .frame(height: 56)
                    }
                }
            }
            .background(WeUIStyle.background)
            .navigationDestination(for: FolderRoute.self) { route in
                switch route {
                case .new:
                    FolderEditorView(store: store, folderID: nil)
                case .edit(let id):
                    FolderEditorView(store: store, folderID: id)
                }
            }
        }
        .confirmationDialog(pendingDelete.map { "删除“\($0.title)”？" } ?? "",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            if let folder = pendingDelete {
                Button("删除文件夹", role: .destructive) {
                    store.deleteFolder(folder.id)
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            }
        } message: {
            Text("聊天不会被删除。")
        }
        .onAppear { store.loadChatFolders() }
    }

    private func folderCount(_ folder: ChatFolderItem) -> Int {
        store.folderChatCounts[folder.id] ?? store.folderChats(folder.id).count
    }
}

private struct FolderManagerRow: View {
    let folder: ChatFolderItem
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            FolderIconBadge(name: folder.iconName)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.title)
                    .font(.system(size: 17))
                    .foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                if count > 0 {
                    Text("\(count) 个聊天")
                        .font(.system(size: 13))
                        .foregroundStyle(WeUIStyle.secondaryText)
                }
            }
        }
        .frame(minHeight: 44)
    }
}

/// Folder rules editor: name, icon, included/excluded chats and the include/exclude switches.
struct FolderEditorView: View {
    @Bindable var store: TelegramStore
    let folderID: Int32?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ChatFolderItem
    @State private var showIconPicker = false
    @State private var chatPicker: ChatPickerTarget?

    init(store: TelegramStore, folderID: Int32?) {
        self.store = store
        self.folderID = folderID
        if let folderID, let existing = store.chatFolders.first(where: { $0.id == folderID }) {
            _draft = State(initialValue: existing)
        } else {
            _draft = State(initialValue: ChatFolderItem(id: 0, title: ""))
        }
    }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: folderID == nil ? "新建文件夹" : "编辑文件夹",
                              actionTitle: "完成",
                              actionEnabled: canSave) {
                save()
                dismiss()
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    WeChatFormField(title: "名称", prompt: "文件夹名称", text: $draft.title)
                    Button { showIconPicker = true } label: {
                        HStack(spacing: 12) {
                            FolderIconBadge(name: draft.iconName, size: 30)
                            Text("图标")
                                .font(.system(size: 17))
                                .foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            Text(FolderIcon.title(draft.iconName))
                                .font(.system(size: 15))
                                .foregroundStyle(WeUIStyle.secondaryText)
                            WeUIAccessory()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 56)
                        .background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                    }
                    .buttonStyle(WeUICellButtonStyle())

                    WeChatSectionHeader(title: "包含的聊天")
                    chatListSection(ids: $draft.includedChatIDs, target: .included)
                    WeChatSectionHeader(title: "排除的聊天")
                    chatListSection(ids: $draft.excludedChatIDs, target: .excluded)

                    WeChatSectionHeader(title: "包含的聊天类型")
                    ruleToggle("联系人", isOn: $draft.includeContacts)
                    ruleToggle("非联系人", isOn: $draft.includeNonContacts)
                    ruleToggle("机器人", isOn: $draft.includeBots)
                    ruleToggle("群组", isOn: $draft.includeGroups)
                    ruleToggle("频道", isOn: $draft.includeChannels)

                    WeChatSectionHeader(title: "排除规则")
                    ruleToggle("已静音的聊天", isOn: $draft.excludeMuted)
                    ruleToggle("已读的聊天", isOn: $draft.excludeRead)
                    ruleToggle("已归档的聊天", isOn: $draft.excludeArchived)

                    if folderID != nil {
                        Button(role: .destructive) {
                            if let folderID {
                                store.deleteFolder(folderID)
                                dismiss()
                            }
                        } label: {
                            Text("删除文件夹")
                                .font(.system(size: 17))
                                .foregroundStyle(WeUIStyle.warning)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 56)
                                .background(WeUIStyle.surface)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showIconPicker) {
            FolderIconPicker(selected: $draft.iconName)
        }
        .sheet(item: $chatPicker) { target in
            FolderChatPicker(store: store,
                             ids: target == .included ? $draft.includedChatIDs : $draft.excludedChatIDs,
                             title: target == .included ? "包含的聊天" : "排除的聊天",
                             unavailable: Set(target == .included ? draft.excludedChatIDs : draft.includedChatIDs))
        }
    }

    private func save() {
        if folderID != nil {
            store.editFolder(draft)
        } else {
            store.createFolder(draft)
        }
    }

    @ViewBuilder
    private func chatListSection(ids: Binding<[Int64]>, target: ChatPickerTarget) -> some View {
        ForEach(ids.wrappedValue, id: \.self) { id in
            HStack(spacing: 12) {
                Text(store.title(for: id))
                    .font(.system(size: 17))
                    .foregroundStyle(WeUIStyle.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    ids.wrappedValue.removeAll { $0 == id }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(WeUIStyle.warning)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("移除\(store.title(for: id))")
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
        }
        Button {
            chatPicker = target
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(WeColors.green)
                Text("添加聊天")
                    .font(.system(size: 17))
                    .foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .background(WeUIStyle.surface)
            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
        }
        .buttonStyle(WeUICellButtonStyle())
    }

    private func ruleToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(WeUIStyle.primaryText)
        }
        .tint(WeColors.green)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }
}

private enum ChatPickerTarget: String, Identifiable {
    case included, excluded
    var id: String { rawValue }
}

/// Icon chooser for a folder, mirroring Telegram's grid of chatFolderIcon names.
private struct FolderIconPicker: View {
    @Binding var selected: String
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 68), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "选择图标", actionTitle: "完成") { dismiss() }
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(FolderIcon.names, id: \.self) { name in
                        Button {
                            selected = name
                        } label: {
                            VStack(spacing: 6) {
                                FolderIconBadge(name: name, size: 40)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 11)
                                            .stroke(selected == name ? WeColors.green : .clear, lineWidth: 2.5)
                                    }
                                Text(FolderIcon.title(name))
                                    .font(.system(size: 11))
                                    .foregroundStyle(WeUIStyle.secondaryText)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(FolderIcon.title(name))
                        .accessibilityAddTraits(selected == name ? .isSelected : [])
                    }
                }
                .padding(16)
            }
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
    }
}

/// Multi-select chat list feeding a folder's included/excluded chat ids.
private struct FolderChatPicker: View {
    @Bindable var store: TelegramStore
    @Binding var ids: [Int64]
    let title: String
    let unavailable: Set<Int64>
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var allChats: [ChatItem] {
        var seen = Set<Int64>()
        return (store.chats + store.archivedChats).filter { chat in
            guard !seen.contains(chat.id) else { return false }
            seen.insert(chat.id)
            return query.isEmpty || chat.title.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: title, actionTitle: "完成") { dismiss() }
            SearchBox(text: $query, prompt: "搜索聊天")
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(allChats) { chat in
                        let disabled = unavailable.contains(chat.id)
                        Button {
                            if ids.contains(chat.id) {
                                ids.removeAll { $0 == chat.id }
                            } else {
                                ids.append(chat.id)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: ids.contains(chat.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 23, weight: .light))
                                    .foregroundStyle(ids.contains(chat.id) ? WeColors.green : WeUIStyle.tertiaryText)
                                    .frame(width: 28)
                                Avatar(name: chat.title, group: chat.isGroup, size: 40,
                                       photoPath: chat.avatarPath, assetName: chat.avatarAssetName)
                                Text(chat.title)
                                    .font(.system(size: 17))
                                    .foregroundStyle(WeUIStyle.primaryText)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 60)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 96) }
                            .opacity(disabled ? 0.4 : 1)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        .disabled(disabled)
                    }
                    if allChats.isEmpty { EmptyState(text: "没有找到聊天") }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
    }
}
