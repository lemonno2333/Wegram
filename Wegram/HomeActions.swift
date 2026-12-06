// The chat list's ⊕ popover and 扫一扫. The popover follows WeChat's dark rounded menu with a
// top-right arrow (Assets.car `Popover_BG`, flutter_wechat-master's mainframe popup menu);
// its items are Telegram's "new" actions. 扫一扫 reuses the Mini App camera surface and
// handles what Telegram's own scanner does: tg://login codes (AuthTransfer's
// confirmQrCodeAuthentication) and Telegram links, plus WeChat-style web/text results.

import SwiftUI

enum HomeAction: CaseIterable, Identifiable {
    case newGroup, newChannel, addContact, scan

    var id: Self { self }
    var title: String {
        switch self {
        case .newGroup: "发起群聊"
        case .newChannel: "创建频道"
        case .addContact: "添加朋友"
        case .scan: "扫一扫"
        }
    }
    var symbol: String {
        switch self {
        case .newGroup: "home.menu.chats.fill"
        case .newChannel: "megaphone.fill"
        case .addContact: "home.menu.add-friends.fill"
        case .scan: ""
        }
    }

    /// Menu artwork has different built-in whitespace, so tune each glyph to the
    /// same visible footprint instead of giving every source the same point size.
    var iconSize: CGFloat {
        switch self {
        case .newChannel: 24
        case .newGroup: 26
        case .addContact: 24
        case .scan: 28
        }
    }
}

/// WeChat's ⊕ menu: a dark rounded panel hanging from the button, tap outside to close.
struct HomeActionPopover: View {
    let onSelect: (HomeAction) -> Void
    let onDismiss: () -> Void
    private static let background = Color(red: 0.298, green: 0.298, blue: 0.298)

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.001).ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)
            VStack(alignment: .trailing, spacing: 0) {
                Triangle().fill(Self.background).frame(width: 14, height: 7).padding(.trailing, 21)
                VStack(spacing: 0) {
                    ForEach(Array(HomeAction.allCases.enumerated()), id: \.element) { index, action in
                        Button { onSelect(action) } label: {
                            HStack(spacing: 14) {
                                Group {
                                    if action == .scan {
                                        Image("WeChatScanAction").renderingMode(.template).resizable().scaledToFit()
                                    } else {
                                        WeChatSymbol(name: action.symbol, size: action.iconSize)
                                    }
                                }
                                .frame(width: 28, height: 28).accessibilityHidden(true)
                                Text(action.title).font(.system(size: 16))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18).frame(height: 54)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                if index < HomeAction.allCases.count - 1 {
                                    Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5).padding(.leading, 54)
                                }
                            }
                        }
                        .buttonStyle(PopoverRowStyle())
                    }
                }
                .frame(width: 168)
                .background(Self.background, in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(.top, 38).padding(.trailing, 8)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .accessibilityAction(.escape, onDismiss)
    }

    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }

    private struct PopoverRowStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.background(configuration.isPressed ? Color.white.opacity(0.1) : .clear)
        }
    }
}

/// 扫一扫. One scan per presentation: the result is confirmed or opened, then the page closes.
struct ScanCodeView: View {
    @Bindable var store: TelegramStore
    @Environment(\.dismiss) private var dismiss
    @State private var hasTorch = false
    @State private var torchOn = false
    @State private var ready = false
    @State private var result: TelegramStore.ScannedCode?
    @State private var failure: String?
    @State private var confirming = false
    @State private var askLoginConfirmation = false
    @State private var loginError: String?
    @State private var textResult: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if failure == nil {
                MiniAppCameraPreview(torchOn: torchOn, onReady: { available in
                    hasTorch = available; ready = true
                }, onTorchChanged: { torchOn = $0 }, onScan: handle, onFailure: { failure = $0 })
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
            if let failure {
                Text(failure).font(.body).multilineTextAlignment(.center).padding(32)
            } else if !ready {
                ProgressView().tint(.white).accessibilityLabel("正在打开相机")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 20, weight: .medium)).frame(width: 48, height: 48)
                }
                .accessibilityLabel("返回")
                Spacer()
                Text("扫一扫").font(.headline)
                Spacer()
                Color.clear.frame(width: 48, height: 48)
            }
            .padding(.horizontal, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 18) {
                Text("扫描 Telegram 登录二维码、链接或其他二维码").font(.subheadline).foregroundStyle(.white.opacity(0.85))
                if hasTorch {
                    Button { torchOn.toggle() } label: {
                        VStack(spacing: 6) {
                            Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill").font(.system(size: 22))
                            Text(torchOn ? "轻触关闭" : "轻触照亮").font(.caption)
                        }
                        .frame(minWidth: 64, minHeight: 56)
                    }
                    .accessibilityLabel(torchOn ? "关闭手电筒" : "打开手电筒")
                }
            }
            .multilineTextAlignment(.center)
            .padding(.vertical, 28).frame(maxWidth: .infinity)
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .toolbar(.hidden, for: .navigationBar)
        .alert("确认登录 Telegram？", isPresented: $askLoginConfirmation) {
            Button("取消", role: .cancel) { dismiss() }
            Button("确认登录") { confirmLogin() }
        } message: {
            Text("此二维码会让另一台设备登录你的 Telegram 账号。只有在你自己的设备上发起登录时才确认，不要扫描他人提供的登录码。")
        }
        .alert("无法登录", isPresented: Binding(get: { loginError != nil }, set: { if !$0 { dismiss() } })) {
            Button("知道了", role: .cancel) { dismiss() }
        } message: { Text(loginError ?? "") }
        .sheet(item: Binding(get: { textResult.map(ScannedText.init) }, set: { if $0 == nil { dismiss() } })) { item in
            ScannedTextSheet(text: item.text)
        }
        .overlay { if confirming { ProgressView("正在确认…").padding(20).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12)) } }
    }

    private func handle(_ value: String) {
        guard result == nil else { return }
        let code = TelegramStore.ScannedCode(value)
        result = code
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        SoundEffects.playScanSuccess()
        switch code {
        case .login: askLoginConfirmation = true
        case .telegramLink(let url):
            dismiss(); store.handleDeepLink(url)
        case .webLink(let url):
            dismiss(); store.openLink(url)
        case .text(let text):
            textResult = text
        }
    }

    private func confirmLogin() {
        guard case .login(let link) = result else { return }
        confirming = true
        store.confirmQrCodeAuthentication(link) { error in
            confirming = false
            if let error { loginError = error } else { store.showToast("已确认登录"); dismiss() }
        }
    }

    private struct ScannedText: Identifiable {
        let text: String
        var id: String { text }
    }
}

/// Plain-text scan results, as WeChat shows them: selectable text with a copy action.
private struct ScannedTextSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "扫描结果", leadingTitle: "完成")
            ScrollView {
                Text(text).font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            Button("复制") { UIPasteboard.general.string = text; dismiss() }
                .buttonStyle(WeUIPrimaryButtonStyle())
                .padding(20)
        }
        .background(WeUIStyle.surface)
        .presentationDetents([.medium, .large])
    }
}
