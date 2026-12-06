import SwiftUI
import UIKit

// Telegram bot keyboards. TDLib delivers two reply-markup kinds that WeChat has no
// equivalent for: `replyMarkupInlineKeyboard` (buttons attached under a message) and
// `replyMarkupShowKeyboard` (a custom keyboard above the composer). Both follow
// Telegram's own layout (ChatMessageBubbleItemNode inline rows, ChatInputKeyboard).

enum KeyboardButtonStyle: Hashable {
    case normal, primary, danger, success, link

    init(tdlib raw: [String: Any]) {
        switch raw.string("@type") {
        case "buttonStylePrimary": self = .primary
        case "buttonStyleDanger": self = .danger
        case "buttonStyleSuccess": self = .success
        case "buttonStyleLink": self = .link
        default: self = .normal
        }
    }
}

/// One button of a `replyMarkupInlineKeyboard`.
struct InlineKeyboardButton: Identifiable, Hashable {
    /// TDLib's button_id: the flattened index inside the inline keyboard.
    let id: Int
    let text: String
    let style: KeyboardButtonStyle
    let type: InlineButtonType

    enum InlineButtonType: Hashable {
        case callback(Data)
        case callbackWithPassword(Data)
        case url(String)
        case webApp(String)
        case loginUrl(url: String, forwardText: String)
        case switchInline(query: String, sameChat: Bool)
        case copyText(String)
        case user(Int64)
        case buy
        case game
        case disabled
    }

    var isDisabled: Bool { type == .disabled }
}

/// One button of a `replyMarkupShowKeyboard`.
struct ReplyKeyboardButton: Identifiable, Hashable {
    let id: Int
    let text: String
    let style: KeyboardButtonStyle
    let type: ReplyButtonType

    enum ReplyButtonType: Hashable {
        case text
        case requestPhoneNumber
        case requestLocation
        case requestPoll(regular: Bool, quiz: Bool)
        case webApp(String)
        case requestUsers(buttonID: Int32, maxQuantity: Int, restrictIsBot: Bool, isBot: Bool,
                          restrictIsPremium: Bool, isPremium: Bool)
        case requestChat(buttonID: Int32, isChannel: Bool)
        case disabled
    }

    var isDisabled: Bool { type == .disabled }
}

/// A parsed TDLib ReplyMarkup.
enum ReplyMarkupModel: Hashable {
    case inline(rows: [[InlineKeyboardButton]], forceReply: Bool)
    case showKeyboard(rows: [[ReplyKeyboardButton]], isPersistent: Bool, resize: Bool,
                      oneTime: Bool, forceReply: Bool, placeholder: String)
    case removeKeyboard
    case forceReply(placeholder: String)

    var inlineRows: [[InlineKeyboardButton]] {
        if case let .inline(rows, _) = self { return rows }
        return []
    }

    var hasInlineKeyboard: Bool { !inlineRows.isEmpty }

    var replyRows: [[ReplyKeyboardButton]] {
        if case let .showKeyboard(rows, _, _, _, _, _) = self { return rows }
        return []
    }

    var hasReplyKeyboard: Bool { !replyRows.isEmpty }
}

extension ReplyMarkupModel {
    init?(tdlib raw: [String: Any]) {
        switch raw.string("@type") {
        case "replyMarkupInlineKeyboard":
            var index = 0
            let rows: [[InlineKeyboardButton]] = raw.array("rows").compactMap { row in
                let buttons: [InlineKeyboardButton] = (row as? [Any] ?? []).compactMap { value in
                    guard let dict = value as? [String: Any] else { return nil }
                    defer { index += 1 }
                    return InlineKeyboardButton(id: index, text: dict.string("text"),
                                                style: KeyboardButtonStyle(tdlib: dict.object("style")),
                                                type: InlineKeyboardButton.InlineButtonType(tdlib: dict.object("type")))
                }
                return buttons.isEmpty ? nil : buttons
            }
            guard !rows.isEmpty else { return nil }
            self = .inline(rows: rows, forceReply: raw.bool("force_reply"))
        case "replyMarkupShowKeyboard":
            var index = 0
            let rows: [[ReplyKeyboardButton]] = raw.array("rows").compactMap { row in
                let buttons: [ReplyKeyboardButton] = (row as? [Any] ?? []).compactMap { value in
                    guard let dict = value as? [String: Any] else { return nil }
                    defer { index += 1 }
                    return ReplyKeyboardButton(id: index, text: dict.string("text"),
                                               style: KeyboardButtonStyle(tdlib: dict.object("style")),
                                               type: ReplyKeyboardButton.ReplyButtonType(tdlib: dict.object("type")))
                }
                return buttons.isEmpty ? nil : buttons
            }
            guard !rows.isEmpty else { return nil }
            self = .showKeyboard(rows: rows, isPersistent: raw.bool("is_persistent"),
                                 resize: raw.bool("resize_keyboard"), oneTime: raw.bool("one_time"),
                                 forceReply: raw.bool("force_reply"),
                                 placeholder: raw.string("input_field_placeholder"))
        case "replyMarkupRemoveKeyboard":
            self = .removeKeyboard
        case "replyMarkupForceReply":
            self = .forceReply(placeholder: raw.string("input_field_placeholder"))
        default:
            return nil
        }
    }
}

extension InlineKeyboardButton.InlineButtonType {
    init(tdlib raw: [String: Any]) {
        switch raw.string("@type") {
        case "inlineKeyboardButtonTypeCallback":
            self = .callback(Data(base64Encoded: raw.string("data")) ?? Data())
        case "inlineKeyboardButtonTypeCallbackWithPassword":
            self = .callbackWithPassword(Data(base64Encoded: raw.string("data")) ?? Data())
        case "inlineKeyboardButtonTypeUrl":
            self = .url(raw.string("url"))
        case "inlineKeyboardButtonTypeWebApp":
            self = .webApp(raw.string("url"))
        case "inlineKeyboardButtonTypeLoginUrl":
            self = .loginUrl(url: raw.string("url"), forwardText: raw.string("forward_text"))
        case "inlineKeyboardButtonTypeSwitchInline":
            self = .switchInline(query: raw.string("query"),
                                 sameChat: raw.object("target_chat").string("@type") == "targetChatCurrent")
        case "inlineKeyboardButtonTypeCopyText":
            self = .copyText(raw.string("text"))
        case "inlineKeyboardButtonTypeUser":
            self = .user(raw.int64("user_id"))
        case "inlineKeyboardButtonTypeBuy":
            self = .buy
        case "inlineKeyboardButtonTypeCallbackGame":
            self = .game
        default:
            self = .disabled
        }
    }
}

extension ReplyKeyboardButton.ReplyButtonType {
    init(tdlib raw: [String: Any]) {
        switch raw.string("@type") {
        case "keyboardButtonTypeText": self = .text
        case "keyboardButtonTypeRequestPhoneNumber": self = .requestPhoneNumber
        case "keyboardButtonTypeRequestLocation": self = .requestLocation
        case "keyboardButtonTypeRequestPoll":
            self = .requestPoll(regular: raw.bool("force_regular"), quiz: raw.bool("force_quiz"))
        case "keyboardButtonTypeWebApp": self = .webApp(raw.string("url"))
        case "keyboardButtonTypeRequestUsers":
            self = .requestUsers(buttonID: Int32(raw.int("id")), maxQuantity: raw.int("max_quantity"),
                                 restrictIsBot: raw.bool("restrict_user_is_bot"), isBot: raw.bool("user_is_bot"),
                                 restrictIsPremium: raw.bool("restrict_user_is_premium"),
                                 isPremium: raw.bool("user_is_premium"))
        case "keyboardButtonTypeRequestChat":
            self = .requestChat(buttonID: Int32(raw.int("id")), isChannel: raw.bool("chat_is_channel"))
        default: self = .disabled
        }
    }
}

// MARK: - Views

/// Inline keyboard attached under a message bubble (Telegram's ChatMessageBubbleItemNode).
struct InlineKeyboardView: View {
    let rows: [[InlineKeyboardButton]]
    let onTap: (InlineKeyboardButton) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                HStack(spacing: 0) {
                    ForEach(row) { button in
                        Button { onTap(button) } label: {
                            Text(button.text.isEmpty ? " " : button.text)
                                .font(.system(size: 15, weight: button.style == .primary ? .semibold : .regular))
                                .foregroundStyle(color(for: button))
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(button.isDisabled)
                        .accessibilityLabel(button.text)
                        if button.id != row.last?.id {
                            Rectangle().fill(WeUIStyle.separator).frame(width: 0.5)
                        }
                    }
                }
                if rowIndex < rows.count - 1 {
                    Rectangle().fill(WeUIStyle.separator).frame(height: 0.5)
                }
            }
        }
        .background(WeUIStyle.surface)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(WeUIStyle.separator, lineWidth: 0.5))
    }

    private func color(for button: InlineKeyboardButton) -> Color {
        if button.isDisabled { return WeColors.secondary }
        switch button.style {
        case .danger: return .red
        case .success: return WeColors.green
        default: return .blue
        }
    }
}

/// Custom reply keyboard shown above the composer (Telegram's ChatInputKeyboard).
struct ReplyKeyboardPanel: View {
    let rows: [[ReplyKeyboardButton]]
    let onTap: (ReplyKeyboardButton) -> Void

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(row) { button in
                        Button { onTap(button) } label: {
                            Text(button.text)
                                .font(.callout)
                                .foregroundStyle(color(for: button))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(WeUIStyle.surface, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .disabled(button.isDisabled)
                        .accessibilityLabel(button.text)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(WeColors.bar)
        .overlay(alignment: .top) { Rectangle().fill(WeUIStyle.subtleFill(0.08)).frame(height: 0.5) }
    }

    private func color(for button: ReplyKeyboardButton) -> Color {
        if button.isDisabled { return WeColors.secondary }
        switch button.style {
        case .primary: return WeColors.green
        case .danger: return .red
        case .success: return WeColors.green
        default: return WeUIStyle.primaryText
        }
    }
}

// MARK: - Store-facing request models

/// A `switchInline` button asked to insert an inline query into the composer.
struct InlineQueryInsertion: Equatable {
    let id = UUID()
    let chatID: Int64
    let query: String
}

/// A `callbackWithPassword` button is waiting for the user's 2-step verification password.
struct PendingPasswordCallback: Equatable {
    let id = UUID()
    let chatID: Int64
    let messageID: Int64
    let data: Data
}

/// A `loginUrl` button needs the user to confirm opening the bot's authorization page.
struct PendingLoginConfirm: Equatable {
    let id = UUID()
    let chatID: Int64
    let messageID: Int64
    let buttonID: Int
    let domain: String
    let botUserID: Int64
    let requestWriteAccess: Bool
}
