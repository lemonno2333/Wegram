import SwiftUI

/// 系统分享扩展写入 App Group 的待转发内容；主应用回到前台时读取并在转发面板呈现。
struct PendingSharedItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case text, image, file
    }

    var kind: Kind
    var text: String?
    var fileName: String?

    var id: String { "\(kind)-\(fileName ?? text ?? "")" }
}

enum SharedInbox {
    static let appGroupID = Bundle.main.object(forInfoDictionaryKey: "WegramAppGroup") as? String ?? "group.org.example.wegram"

    /// 读取并清空待转发内容（一次性）。
    static func takePending() -> PendingSharedItem? {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let data = defaults.data(forKey: "wegram-pending-share") else { return nil }
        defaults.removeObject(forKey: "wegram-pending-share")
        return try? JSONDecoder().decode(PendingSharedItem.self, from: data)
    }

    /// 扩展写入的文件放在 App Group 容器根目录。
    static func fileURL(_ fileName: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appendingPathComponent(fileName)
    }
}

/// 把共享内容发送给所选会话的 WeChat 式转发面板：内容预览、会话搜索与列表、
/// 可附说明。发送复用 store 的会话发送 API（文字/图片/文件）。
struct SharedItemSendSheet: View {
    @Bindable var store: TelegramStore
    let item: PendingSharedItem
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var caption = ""
    @State private var sendingTo: ChatItem?
    @State private var error: String?

    private var chats: [ChatItem] {
        let clean = query.trimmingCharacters(in: .whitespaces)
        let base = store.chats.filter { $0.canSendMessages && !$0.isSavedMessages }
        guard !clean.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(clean) }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "发送到 Wegram 会话", leadingTitle: "取消")
            VStack(alignment: .leading, spacing: 8) {
                preview
                if item.kind != .text {
                    MessageComposer(text: $caption, placeholder: "添加说明（可选）", maxLines: 4, textStyle: .subheadline)
                        .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 42)
                        .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
                }
                if let error {
                    Text(error).font(.system(size: 13)).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16).padding(.top, 10)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14)).foregroundStyle(WeColors.secondary)
                TextField("搜索会话", text: $query)
                    .font(.system(size: 15))
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 16).padding(.vertical, 8)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(chats) { chat in
                        Button { sendingTo = chat } label: {
                            HStack(spacing: 12) {
                                Avatar(name: chat.title, group: chat.userID == nil, size: 40,
                                       photoPath: chat.avatarPath)
                                Text(chat.title).font(.system(size: 16))
                                    .foregroundStyle(WeUIStyle.primaryText)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottomTrailing) {
                                Rectangle().fill(WeUIStyle.separator).frame(height: 0.5).padding(.leading, 68)
                            }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if chats.isEmpty {
                        EmptyState(text: query.isEmpty ? "没有可发送的会话" : "没有匹配的会话")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .confirmationDialog("发送给 \(sendingTo?.title ?? "")？", isPresented: Binding(
            get: { sendingTo != nil },
            set: { if !$0 { sendingTo = nil } }), titleVisibility: .visible) {
            Button("发送") { if let chat = sendingTo { send(to: chat) } }
            Button("取消", role: .cancel) { sendingTo = nil }
        } message: {
            Text("内容将发送到所选会话。")
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch item.kind {
        case .text:
            Text(item.text ?? "")
                .font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        case .image:
            HStack(spacing: 10) {
                if let url = SharedInbox.fileURL(item.fileName ?? ""),
                   let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image)
                        .resizable().scaledToFill()
                        .frame(width: 72, height: 72).clipped()
                        .cornerRadius(8)
                } else {
                    Text("🖼").font(.system(size: 30))
                }
                Text("[图片]").font(.system(size: 15)).foregroundStyle(WeUIStyle.primaryText)
                Spacer(minLength: 0)
            }
            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        case .file:
            HStack(spacing: 10) {
                Image(systemName: "doc.fill").font(.system(size: 22)).foregroundStyle(WeColors.green)
                Text(item.fileName ?? "文件").font(.system(size: 15))
                    .foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func send(to chat: ChatItem) {
        sendingTo = nil
        error = nil
        switch item.kind {
        case .text:
            let text = item.text ?? ""
            store.sendText(text, to: chat.id) { success in
                if success {
                    store.showToast("已发送")
                    dismiss()
                } else {
                    error = "发送失败，请稍后重试"
                }
            }
        case .image, .file:
            guard let url = SharedInbox.fileURL(item.fileName ?? "") else {
                error = "共享文件已丢失"; return
            }
            let file: [String: Any] = ["@type": "inputFileLocal", "path": url.path]
            let formatted = TelegramFormattedText.parse(caption)
            store.sendRawContent(to: chat.id, content: item.kind == .image
                ? ["@type": "inputMessagePhoto", "photo": ["@type": "inputPhoto", "photo": file],
                   "caption": formatted, "show_caption_above_media": false]
                : ["@type": "inputMessageDocument",
                   "document": ["@type": "inputDocument", "document": file,
                                "thumbnail": NSNull(), "disable_content_type_detection": false],
                   "caption": formatted]) { failure in
                if let failure {
                    error = failure
                } else {
                    store.showToast("已发送")
                    dismiss()
                }
            }
        }
    }
}

/// 登录邮箱设置（建议动作「设置登录邮箱」）：输入邮箱 → `setLoginEmailAddress` →
/// 输入邮箱验证码 → `checkLoginEmailAddressCode`。可通过关闭按钮隐藏该建议。
struct LoginEmailSetupSheet: View {
    @Bindable var store: TelegramStore
    let action: SuggestedActionItem
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var code = ""
    @State private var waitingCode = false
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "设置登录邮箱", leadingTitle: "关闭") { dismiss() }
            ScrollView {
                VStack(spacing: 14) {
                    Text("绑定登录邮箱后，忘记密码或两步验证时可通过邮箱找回，账号更安全。")
                        .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let error {
                        Text(error).font(.system(size: 13)).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let info = store.loginEmailCodeInfo {
                        Text("验证码已发送至 \(info.pattern)")
                            .font(.system(size: 13)).foregroundStyle(WeColors.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        TextField("请输入邮箱验证码", text: $code)
                            .font(.system(size: 15))
                            .keyboardType(.numberPad)
                            .padding(.horizontal, 14).frame(height: 46)
                            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                        actionButton("验证") { store.submitLoginEmailCode(code) { finish($0) } }
                    } else {
                        TextField("请输入电子邮件地址", text: $email)
                            .font(.system(size: 15))
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 14).frame(height: 46)
                            .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                        actionButton("继续") { store.submitLoginEmailAddress(email) { result in
                            if result == nil { waitingCode = true }
                            finish(result)
                        } }
                    }
                    if working { ProgressView() }
                    Spacer(minLength: 0)
                }
                .padding(16)
            }
            .background(WeColors.canvas)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 46)
                .background(WeColors.green, in: RoundedRectangle(cornerRadius: 10))
        }
        .disabled(working)
    }

    private func finish(_ failure: String?) {
        error = failure
        if failure == nil && store.loginEmailCodeInfo == nil {
            store.showToast("登录邮箱已绑定")
            dismiss()
        }
    }
}
