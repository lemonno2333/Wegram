import SwiftUI
import UIKit

/// 诊断日志 (Wegram设置): TDLib's file log stream, its size, export and clearing.
/// Off by default — enabled it raises verbosity to 3 and writes a bounded file in
/// Documents; disabled restores the default stream at verbosity 1.
struct DiagnosticsLogView: View {
    @Bindable var store: TelegramStore
    @State private var shareURL: URL?
    @State private var confirmClear = false
    @State private var message: String?
    @State private var fileSize: Int64 = 0

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "诊断日志")
            ScrollView {
                VStack(spacing: 10) {
                    if let message {
                        Text(message)
                            .font(.system(size: 13)).foregroundStyle(WeColors.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                    }
                    VStack(spacing: 0) {
                        Toggle(isOn: Binding(
                            get: { store.tdlibLogEnabled },
                            set: { store.setTDLibLogEnabled($0); refreshSize() }
                        )) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("开启诊断日志").font(.system(size: 17)).foregroundStyle(WeUIStyle.primaryText)
                                Text("记录 TDLib 网络与初始化日志，便于排查连接问题。日志最多占用 10 MB。")
                                    .font(.system(size: 13)).foregroundStyle(WeUIStyle.tertiaryText)
                            }
                        }
                        .tint(WeColors.green)
                        .padding(.horizontal, 16).frame(minHeight: 64)
                    }
                    .background(WeUIStyle.surface)

                    VStack(spacing: 0) {
                        HStack {
                            Text("日志文件").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                            Spacer(minLength: 0)
                            Text(fileSize > 0 ? ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file) : "暂无")
                                .font(.system(size: 15)).foregroundStyle(WeUIStyle.secondaryText)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 54)
                        WeChatSeparator(inset: 16)
                        if store.tdlibLogEnabled, let url = store.tdlibLogURL {
                            Button { shareURL = url } label: {
                                HStack {
                                    Text("导出日志").font(.system(size: 16)).foregroundStyle(WeColors.green)
                                    Spacer(minLength: 0)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16).frame(minHeight: 54)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            WeChatSeparator(inset: 16)
                        }
                        Button(role: .destructive) { confirmClear = true } label: {
                            HStack {
                                Text("清除日志").font(.system(size: 16)).foregroundStyle(.red)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    .background(WeUIStyle.surface)

                    Text("关闭诊断日志后，日志流恢复为系统默认（不写文件）。日志只保留在本机，导出由你手动完成。")
                        .font(.system(size: 12)).foregroundStyle(WeColors.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(.top, 10).padding(.bottom, 28)
            }
            .buttonStyle(WeUICellButtonStyle())
            .background(WeColors.canvas)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: refreshSize)
        .sheet(item: Binding(
            get: { shareURL.map(LogExportPayload.init) },
            set: { shareURL = $0?.url }
        )) { payload in
            LogExportSheet(url: payload.url)
        }
        .confirmationDialog("清除日志文件？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                store.clearTDLibLog { error in
                    message = error ?? "日志已清除"
                    refreshSize()
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func refreshSize() {
        guard let url = store.tdlibLogURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            fileSize = 0
            return
        }
        fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
    }
}

private struct LogExportPayload: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// File export for the diagnostics log (UIActivityViewController).
private struct LogExportSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
