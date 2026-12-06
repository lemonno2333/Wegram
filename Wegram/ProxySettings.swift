import SwiftUI

// Protocol fields follow the bundled TDLib schema. Layout follows WeUI cells and
// the supplied SwiftUI-WeChat / flutter_wechat grouped settings pages.
enum ProxyKind: String, CaseIterable, Identifiable {
    case socks5 = "SOCKS5", mtproto = "MTProto", http = "HTTP"
    var id: String { rawValue }
}

struct ProxyDraft: Identifiable, Equatable {
    var id = UUID()
    var proxyID: Int?
    var kind: ProxyKind = .socks5
    var server = ""
    var port = "1080"
    var username = ""
    var password = ""
    var secret = ""
    var httpOnly = false
    var comment = ""
    var enable = true

    init() {}
    init?(raw: [String: Any], proxyID: Int? = nil, comment: String = "", enabled: Bool = true) {
        let type = raw.object("type")
        switch type.string("@type") {
        case "proxyTypeSocks5": kind = .socks5
        case "proxyTypeMtproto": kind = .mtproto
        case "proxyTypeHttp": kind = .http
        default: return nil
        }
        self.proxyID = proxyID
        server = raw.string("server")
        port = String(raw.int("port"))
        username = type.string("username"); password = type.string("password")
        secret = type.string("secret"); httpOnly = type.bool("http_only")
        self.comment = comment; enable = enabled
    }

    var normalizedServer: String {
        let host = server.trimmingCharacters(in: .whitespacesAndNewlines)
        return host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
    }

    var validationError: String? {
        let host = normalizedServer
        guard !host.isEmpty, !host.contains(where: { $0.isWhitespace }),
              !host.contains(where: { "/?#@".contains($0) }) else { return "请输入服务器域名或 IP 地址，不包含协议和路径" }
        guard !port.isEmpty, port.allSatisfy({ $0.isASCII && $0.isNumber }),
              let number = Int(port), (1...65535).contains(number) else { return "端口必须是 1 至 65535 之间的整数" }
        if kind == .mtproto && secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请输入 MTProto 密钥"
        }
        return nil
    }

    var tdProxy: [String: Any] {
        let type: [String: Any]
        switch kind {
        case .socks5: type = ["@type": "proxyTypeSocks5", "username": username, "password": password]
        case .mtproto: type = ["@type": "proxyTypeMtproto", "secret": secret.trimmingCharacters(in: .whitespacesAndNewlines)]
        case .http: type = ["@type": "proxyTypeHttp", "username": username, "password": password, "http_only": httpOnly]
        }
        return ["@type": "proxy", "server": normalizedServer, "port": Int(port) ?? 0, "type": type]
    }
}

struct ProxyServerItem: Identifiable {
    let id: Int
    var draft: ProxyDraft
    let isEnabled: Bool
    init?(raw: [String: Any]) {
        let id = raw.int("id")
        guard id > 0, let draft = ProxyDraft(raw: raw.object("proxy"), proxyID: id,
            comment: raw.string("comment"), enabled: raw.bool("is_enabled")) else { return nil }
        self.id = id; self.draft = draft; isEnabled = raw.bool("is_enabled")
    }
    var title: String { draft.comment.isEmpty ? draft.server : draft.comment }
}

struct ProxySettingsView: View {
    @Bindable var store: TelegramStore
    @State private var editor: ProxyDraft?
    @State private var removing: ProxyServerItem?

    private var enabledProxy: ProxyServerItem? { store.proxies.first(where: \.isEnabled) }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "代理设置", trailingSymbol: "plus", trailingAction: { editor = ProxyDraft() })
            ScrollView {
                VStack(spacing: 0) {
                    WeChatSectionHeader(title: "连接")
                    Toggle("使用代理", isOn: Binding(
                        get: { enabledProxy != nil },
                        set: { on in
                            if on, let first = store.proxies.first { store.setProxyEnabled(first.id) }
                            else if !on { store.setProxyEnabled(nil) }
                        }))
                        .tint(WeUIStyle.brand)
                        .padding(16).frame(minHeight: 56).background(WeUIStyle.surface)
                        .disabled(store.proxyBusy || store.proxies.isEmpty)
                    Text(enabledProxy == nil ? "当前直接连接 Telegram" : "通过代理连接 Telegram · \(store.connectionState.title ?? "已连接")")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    WeChatSectionHeader(title: "代理服务器")
                    if store.proxiesLoading {
                        ProgressView().frame(maxWidth: .infinity).padding(24)
                    } else if let error = store.proxyError {
                        Text(error).foregroundStyle(WeUIStyle.warning).padding(16)
                        Button("重新加载") { store.loadProxies() }.frame(minHeight: 44)
                    } else if store.proxies.isEmpty {
                        EmptyState(text: "暂无代理，点按右上角 + 添加")
                    }
                    ForEach(store.proxies) { proxy in
                        HStack(spacing: 0) {
                            Button { store.setProxyEnabled(proxy.id) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: proxy.isEnabled ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(proxy.isEnabled ? WeUIStyle.brand : WeUIStyle.secondaryText)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(proxy.title).font(.body).foregroundStyle(WeUIStyle.primaryText)
                                        Text("\(proxy.draft.kind.rawValue) · \(proxy.draft.server):\(proxy.draft.port)")
                                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                                        Text(store.proxyPings[proxy.id] ?? "正在测试连接…")
                                            .font(.footnote).foregroundStyle(WeUIStyle.secondaryText)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(16).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .accessibilityValue(proxy.isEnabled ? "已启用" : "未启用")
                            .disabled(store.proxyBusy)
                            Button { editor = proxy.draft } label: {
                                Image(systemName: "info.circle").frame(width: 48, height: 56)
                            }
                            .foregroundStyle(WeUIStyle.link)
                            .accessibilityLabel("编辑代理 \(proxy.title)")
                        }
                        .background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                        .contextMenu {
                            Button("删除代理", systemImage: "trash", role: .destructive) { removing = proxy }
                        }
                    }
                    Text("支持 SOCKS5、MTProto 和 HTTP。也可打开 Telegram 代理链接，检查服务器信息后保存。下拉可重新测试连接。")
                        .font(.footnote).foregroundStyle(WeUIStyle.secondaryText).padding(16)
                }
                .padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
            .refreshable { store.loadProxies() }
        }
        .buttonStyle(WeUICellButtonStyle())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { store.loadProxies() }
        .sheet(item: $editor) { draft in ProxyEditorSheet(store: store, initial: draft) }
        .confirmationDialog("删除此代理？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("删除", role: .destructive) {
                if let proxy = removing { store.removeProxy(proxy.id) }
                removing = nil
            }
            Button("取消", role: .cancel) { removing = nil }
        }
    }
}

struct ProxyEditorSheet: View {
    @Bindable var store: TelegramStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProxyDraft
    @State private var saving = false
    @State private var error: String?
    @State private var confirmDelete = false
    init(store: TelegramStore, initial: ProxyDraft) {
        self.store = store; _draft = State(initialValue: initial)
    }
    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: draft.proxyID == nil ? "添加代理" : "编辑代理", cancelEnabled: !saving,
                              actionTitle: saving ? "保存中…" : "保存", actionEnabled: !saving && draft.validationError == nil) {
                saving = true; error = nil
                store.saveProxy(draft) { message in
                    saving = false
                    if let message { error = message } else { dismiss() }
                }
            }
            ScrollView {
                VStack(spacing: 0) {
                    WeChatSectionHeader(title: "类型")
                    ForEach(ProxyKind.allCases) { kind in
                        Button { draft.kind = kind } label: {
                            HStack {
                                Text(kind.rawValue).foregroundStyle(WeUIStyle.primaryText)
                                Spacer()
                                if draft.kind == kind { Image(systemName: "checkmark").foregroundStyle(WeUIStyle.brand) }
                            }.padding(.horizontal, 16).frame(minHeight: 56).background(WeUIStyle.surface)
                        }.accessibilityAddTraits(draft.kind == kind ? .isSelected : [])
                    }
                    WeChatSectionHeader(title: "服务器")
                    WeChatFormField(title: "服务器", prompt: "域名或 IP 地址", text: $draft.server, identifier: true)
                    WeChatFormField(title: "端口", prompt: "1–65535", text: $draft.port, identifier: true)
                        .keyboardType(.numberPad)
                    WeChatFormField(title: "备注", prompt: "可选", text: $draft.comment)
                    WeChatSectionHeader(title: draft.kind == .mtproto ? "密钥" : "认证（可选）")
                    if draft.kind == .mtproto {
                        WeChatFormField(title: "密钥", prompt: "MTProto secret", text: $draft.secret, identifier: true)
                    } else {
                        WeChatFormField(title: "用户名", prompt: "可选", text: $draft.username, identifier: true)
                        HStack(spacing: 16) {
                            Text("密码").frame(width: 72, alignment: .leading)
                            SecureField("可选", text: $draft.password).textContentType(.password).accessibilityLabel("代理密码")
                        }.padding(16).frame(minHeight: 56).background(WeUIStyle.surface)
                        if draft.kind == .http {
                            Toggle("仅 HTTP 请求", isOn: $draft.httpOnly).padding(16).background(WeUIStyle.surface)
                        }
                    }
                    WeChatSectionHeader(title: "连接选项")
                    Toggle("保存后启用", isOn: $draft.enable).tint(WeUIStyle.brand)
                        .padding(16).background(WeUIStyle.surface)
                    if let message = error ?? draft.validationError {
                        Text(message).font(.footnote).foregroundStyle(WeUIStyle.warning)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    }
                    if draft.proxyID != nil {
                        Button("删除代理", role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity, minHeight: 56).background(WeUIStyle.surface).padding(.top, 16)
                    }
                }.padding(.bottom, 24).disabled(saving)
            }
            .scrollDismissesKeyboard(.interactively).background(WeUIStyle.background)
        }
        .buttonStyle(WeUICellButtonStyle()).interactiveDismissDisabled(saving)
        .confirmationDialog("删除此代理？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) {
                guard let id = draft.proxyID else { return }
                saving = true
                store.removeProxy(id) { message in
                    saving = false
                    if let message { error = message } else { dismiss() }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }
}
