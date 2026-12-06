// Secret chats and chat auto-delete / self-destruct timers.
//
// Telegram exposes a single per-chat timer (`setChatMessageAutoDeleteTime`): in
// secret chats it is the self-destruct timer that starts when content is viewed,
// in every other chat it is the auto-delete timer that starts at the send date.
// The picker below mirrors Telegram-iOS's "Auto-Delete" / "Self-Destruct" screens
// with the WeUI sheet vocabulary used across Wegram.

import SwiftUI

enum AutoDeleteOptions {
    /// Telegram's secret-chat self-destruct presets.
    static let secret: [Int] = [0, 1, 5, 30, 60, 3_600, 86_400]
    /// Telegram's regular-chat auto-delete presets.
    static let regular: [Int] = [0, 86_400, 7 * 86_400, 28 * 86_400]

    static func presets(isSecret: Bool) -> [Int] { isSecret ? secret : regular }

    /// "关闭" / "1 秒" / "5 分钟" / "1 天" / "7 天" …
    static func label(_ seconds: Int) -> String {
        guard seconds > 0 else { return "关闭" }
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3_600 { return "\(seconds / 60) 分钟" }
        if seconds < 86_400 { return "\(seconds / 3_600) 小时" }
        return "\(seconds / 86_400) 天"
    }
}

/// WeChat-styled picker for the chat auto-delete / self-destruct timer.
struct AutoDeleteTimerSheet: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    let isSecret: Bool
    @Environment(\.dismiss) private var dismiss

    private var current: Int { store.chats.first(where: { $0.id == chatID })?.autoDeleteTime ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: isSecret ? "自毁计时" : "自动删除消息", leadingTitle: "取消")
            ScrollView {
                VStack(spacing: 0) {
                    WeChatSectionHeader(title: isSecret ? "消息在查看后自动销毁" : "消息在发送后自动删除")
                    ForEach(AutoDeleteOptions.presets(isSecret: isSecret), id: \.self) { seconds in
                        Button {
                            store.setChatAutoDeleteTime(chatID, seconds: seconds)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Text(AutoDeleteOptions.label(seconds))
                                    .font(.system(size: 17))
                                    .foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                if seconds == current {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(WeUIStyle.brand)
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 54)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    Text(isSecret
                         ? "自毁计时从消息被查看后开始，到期后消息会在双方设备上消失。"
                         : "自动删除计时从消息发送后开始，到期后消息会在双方设备上消失。")
                        .font(.system(size: 13))
                        .foregroundStyle(WeUIStyle.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18).padding(.top, 14)
                }
                .padding(.top, 6)
            }
        }
        .background(WeUIStyle.background)
    }
}
