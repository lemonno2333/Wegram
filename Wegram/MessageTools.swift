import SwiftUI

struct MessageTranslationSheet: View {
    @Bindable var store: TelegramStore
    let message: MessageItem
    @State private var language = "zh"
    @State private var translated = ""
    @State private var loading = false
    @State private var error: String?
    @State private var requestID = UUID()
    private let languages = [("zh", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "English"), ("ja", "日本語"),
                             ("ko", "한국어"), ("fr", "Français"), ("de", "Deutsch"), ("es", "Español"), ("ru", "Русский")]

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "翻译", leadingTitle: "完成")
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    WeChatSectionHeader(title: "原文")
                    Text(message.text).font(.body).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16).background(WeUIStyle.surface)
                    WeChatSectionHeader(title: "翻译为")
                    Picker("目标语言", selection: $language) {
                        ForEach(languages, id: \.0) { code, name in Text(name).tag(code) }
                    }.pickerStyle(.menu).tint(WeUIStyle.link).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .padding(.horizontal, 16).background(WeUIStyle.surface)
                    if loading {
                        ProgressView("正在翻译…").frame(maxWidth: .infinity).padding(24)
                    } else if let error {
                        Text(error).font(.footnote).foregroundStyle(WeUIStyle.warning).padding(16)
                        Button("重新翻译", action: translate).frame(maxWidth: .infinity, minHeight: 44)
                    } else if !translated.isEmpty {
                        Text(translated).font(.body).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(16).background(WeUIStyle.surface)
                        Button("复制译文") {
                            UIPasteboard.general.string = translated
                            store.showToast("已复制译文")
                        }.frame(maxWidth: .infinity, minHeight: 56).foregroundStyle(WeUIStyle.brand)
                            .background(WeUIStyle.surface).padding(.top, 16)
                    }
                }.padding(.bottom, 24)
            }.background(WeUIStyle.background)
        }
        .task(id: language) { translate() }
        .onDisappear { requestID = UUID() }
    }

    private func translate() {
        let token = UUID(); requestID = token
        loading = true; error = nil; translated = ""
        store.translateMessage(message, language: language) { raw in
            guard requestID == token else { return }
            loading = false
            if raw.string("@type") == "formattedText" { translated = raw.string("text") }
            else { error = raw.string("message").isEmpty ? "暂时无法翻译，请稍后重试" : raw.string("message") }
        }
    }
}

struct ChatReportOption: Identifiable, Equatable {
    let id: String // TDLib bytes are base64 strings. Preserve the opaque value verbatim.
    let text: String
}

enum ChatReportStep: Equatable {
    case options(title: String, items: [ChatReportOption])
    case text(optionID: String, optional: Bool)
    case messages(optionID: String)
    case done

    init?(raw: [String: Any], optionID: String) {
        switch raw.string("@type") {
        case "reportChatResultOptionRequired":
            self = .options(title: raw.string("title"), items: raw.array("options").compactMap {
                guard let option = $0 as? [String: Any] else { return nil }
                return ChatReportOption(id: option.string("id"), text: option.string("text"))
            })
        case "reportChatResultTextRequired": self = .text(optionID: raw.string("option_id"), optional: raw.bool("is_optional"))
        case "reportChatResultMessagesRequired": self = .messages(optionID: optionID)
        case "reportChatResultOk": self = .done
        default: return nil
        }
    }
}

// Telegram supplies the reason hierarchy and any required text. No local list of
// invented reasons: each step resubmits its opaque option_id to reportChat.
struct MessageReportSheet: View {
    @Bindable var store: TelegramStore
    let message: MessageItem?
    let chatID: Int64

    init(store: TelegramStore, message: MessageItem) {
        self.store = store; self.message = message; self.chatID = message.chatID
    }

    init(store: TelegramStore, chatID: Int64) {
        self.store = store; self.message = nil; self.chatID = chatID
    }
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMessageIDs: Set<Int64> = []
    @State private var step: ChatReportStep?
    @State private var history: [ChatReportStep] = []
    @State private var details = ""
    @State private var busy = false
    @State private var error: String?
    @State private var lastOption = ""
    @State private var lastText = ""
    @State private var generation = UUID()

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "举报", cancelEnabled: !busy)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let step {
                        content(step)
                    }
                    if busy { ProgressView("正在处理…").frame(maxWidth: .infinity).padding(24) }
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(WeUIStyle.warning).padding(16)
                        if step == nil {
                            Button("重试") { submit(option: lastOption, text: lastText) }.frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    if !history.isEmpty {
                        Button("上一步") { step = history.removeLast(); error = nil }
                            .frame(maxWidth: .infinity, minHeight: 48).disabled(busy)
                    }
                }.padding(.bottom, 24)
            }.background(WeUIStyle.background)
        }
        .buttonStyle(WeUICellButtonStyle()).interactiveDismissDisabled(busy)
        .onAppear { if step == nil { submit(option: "", text: "") } }
        .onDisappear { generation = UUID() }
    }

    @ViewBuilder private func content(_ current: ChatReportStep) -> some View {
        switch current {
        case let .options(title, items):
            WeChatSectionHeader(title: title.isEmpty ? "举报原因" : title)
            ForEach(items) { option in
                Button { submit(option: option.id, text: "") } label: {
                    HStack {
                        Text(option.text).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 8); WeUIAccessory()
                    }.padding(16).frame(minHeight: 56).background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                }.disabled(busy)
            }
        case let .text(optionID, optional):
            WeChatSectionHeader(title: optional ? "补充说明（可选）" : "补充说明")
            TextField("请说明举报原因", text: $details, axis: .vertical)
                .lineLimit(4...10).padding(16).background(WeUIStyle.surface)
                .onChange(of: details) { _, value in if value.count > 1024 { details = String(value.prefix(1024)) } }
            Text("\(details.count)/1024").font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
            Button("提交举报") { submit(option: optionID, text: details) }
                .frame(maxWidth: .infinity, minHeight: 56).foregroundStyle(WeUIStyle.warning).background(WeUIStyle.surface)
                .disabled(busy || (!optional && details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        case let .messages(optionID):
            WeChatSectionHeader(title: "确认举报的消息")
            if let message {
                Text(message.text.isEmpty ? message.previewText : message.text)
                    .font(.body).padding(16).frame(maxWidth: .infinity, alignment: .leading).background(WeUIStyle.surface)
            } else {
                let messages = store.historyMessages(in: chatID).filter { $0.id > 0 && !$0.outgoing && $0.kind != .service }
                ForEach(messages) { item in
                    Toggle(isOn: Binding(get: { selectedMessageIDs.contains(item.id) }, set: { selected in
                        if selected { if selectedMessageIDs.count < 100 { selectedMessageIDs.insert(item.id) } }
                        else { selectedMessageIDs.remove(item.id) }
                    })) {
                        Text(item.text.isEmpty ? item.previewText : item.text).lineLimit(3).font(.system(size: 15))
                    }.tint(WeColors.green).padding(16).background(WeUIStyle.surface).disabled(busy)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                }
                if messages.isEmpty {
                    Text("暂无可选择的消息，请返回聊天加载消息后重试。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                }
            }
            Button(message == nil ? "举报所选消息" : "举报此消息") { submit(option: optionID, text: lastText) }
                .frame(maxWidth: .infinity, minHeight: 56).foregroundStyle(WeUIStyle.warning)
                .disabled(busy || (message == nil && selectedMessageIDs.isEmpty))
        case .done:
            Text("举报已提交").font(.title3).frame(maxWidth: .infinity).padding(24)
        }
    }

    private func submit(option: String, text: String) {
        guard !busy else { return }
        let token = UUID(); generation = token
        lastOption = option; lastText = text; busy = true; error = nil
        store.reportChat(chatID, messageIDs: message.map { [$0.id] } ?? selectedMessageIDs.sorted(), optionID: option, text: text) { raw in
            guard generation == token else { return }
            busy = false
            guard let next = ChatReportStep(raw: raw, optionID: option) else {
                error = raw.string("message").isEmpty ? "举报失败，请稍后重试" : raw.string("message"); return
            }
            if next == .done { store.showToast("举报已提交"); dismiss(); return }
            if let current = step, current != next { history.append(current) }
            if case .messages = next, case .messages? = step {
                error = "Telegram 未接受所选消息，请返回聊天重新选择"; return
            }
            step = next
        }
    }
}
