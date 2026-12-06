import SwiftUI
import UIKit

/// Port of Telegram-iOS ChatContextQuery's cursor-local @ / recognition. Ranges
/// are UTF-16 (UITextInput/TDLib), include the trigger, and never cover a selection.
struct ComposerQuery: Equatable {
    enum Kind { case mention, command }
    let kind: Kind
    let range: NSRange
    let text: String

    static func detect(in text: String, selection: NSRange, marked: Bool = false) -> Self? {
        let source = text as NSString
        guard !marked, selection.length == 0, selection.location > 0,
              selection.location <= source.length,
              Range(selection, in: text) != nil else { return nil }
        if selection.location < source.length, (0xDC00...0xDFFF).contains(source.character(at: selection.location)) { return nil }
        var index = selection.location
        while index > 0 {
            index -= 1
            let character = source.character(at: index)
            if character == 32 || character == 10 || character == 9 { return nil }
            if character == 64 || character == 47 {
                // /command@bot is a command query, not an @member query.
                if character == 64, index > 0 {
                    var start = index
                    while start > 0, source.character(at: start - 1) != 32,
                          source.character(at: start - 1) != 10 { start -= 1 }
                    if source.character(at: start) == 47 { index = start }
                }
                if index > 0, ![32, 10, 9, 46, 44].contains(source.character(at: index - 1)) { return nil }
                let range = NSRange(location: index, length: selection.location - index)
                return Self(kind: source.character(at: index) == 64 ? .mention : .command,
                            range: range, text: source.substring(with: NSRange(location: index + 1, length: range.length - 1)))
            }
        }
        return nil
    }
}

/// Only mention-name entities are rendered as rich text. The rest of Wegram's
/// client-Markdown draft stays unchanged, including the native formatting menu.
/// Escaping labels here also preserves names containing brackets or backslashes.
enum ComposerMentionText {
    static let attribute = NSAttributedString.Key("WegramTextMention")
    private static let expression = try! NSRegularExpression(pattern: #"\[((?:\\[\s\S]|[^\]\\])*)\]\(tg://user\?id=([1-9][0-9]*)\)"#)

    private static let codeExpression = try! NSRegularExpression(pattern: #"```[\s\S]*?```|`[^`\n]+`"#)

    static func source(name: String, userID: Int64) -> String {
        var label = name.replacingOccurrences(of: "\\", with: "\\\\")
        label = label.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        return "[\(label)](tg://user?id=\(userID))"
    }

    static func decode(_ source: String) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(string: source)
        let ns = source as NSString
        let codeRanges = codeExpression.matches(in: source, range: NSRange(location: 0, length: ns.length)).map(\.range)
        for match in expression.matches(in: source, range: NSRange(location: 0, length: ns.length)).reversed() {
            // A user writing a literal tg:// link in code did not insert a mention.
            guard !codeRanges.contains(where: { $0.location <= match.range.location && NSMaxRange($0) >= NSMaxRange(match.range) }) else { continue }
            guard let id = Int64(ns.substring(with: match.range(at: 2))), id > 0 else { continue }
            let escaped = ns.substring(with: match.range(at: 1))
            var name = "", escaping = false
            for character in escaped {
                if escaping { name.append(character); escaping = false }
                else if character == "\\" { escaping = true }
                else { name.append(character) }
            }
            guard !name.isEmpty else { continue }
            result.replaceCharacters(in: match.range, with: NSAttributedString(string: name, attributes: [
                attribute: self.source(name: name, userID: id)
            ]))
        }
        return result
    }

    static func encode(_ text: NSAttributedString) -> String {
        let result = NSMutableString(string: text.string)
        text.enumerateAttribute(attribute, in: NSRange(location: 0, length: text.length), options: .reverse) { value, range, _ in
            guard let source = value as? String, decode(source).string == (text.string as NSString).substring(with: range) else { return }
            result.replaceCharacters(in: range, with: source)
        }
        return result as String
    }

    static func formatted(_ source: String) -> [String: Any] {
        let text = decode(source)
        var entities: [[String: Any]] = []
        text.enumerateAttribute(attribute, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let source = value as? String,
                  let match = expression.firstMatch(in: source, range: NSRange(location: 0, length: source.utf16.count)),
                  let id = Int64((source as NSString).substring(with: match.range(at: 2))) else { return }
            entities.append(["@type": "textEntity", "offset": range.location, "length": range.length,
                             "type": ["@type": "textEntityTypeMentionName", "user_id": id]])
        }
        return ["@type": "formattedText", "text": text.string, "entities": entities]
    }
}

@MainActor @Observable
final class ComposerContext {
    private(set) var query: ComposerQuery?
    @ObservationIgnored weak var textView: ComposerTextView?

    func update(_ view: ComposerTextView) {
        textView = view
        query = ComposerQuery.detect(in: view.text, selection: view.selectedRange, marked: view.markedTextRange != nil)
    }

    @discardableResult
    func insert(_ text: String, mentionUserID: Int64? = nil) -> Bool {
        guard let view = textView, let query,
              query == ComposerQuery.detect(in: view.text, selection: view.selectedRange, marked: view.markedTextRange != nil) else { return false }
        view.applySuggestion(query: query, text: text, mentionUserID: mentionUserID)
        return true
    }
}

struct ChatInputCommand: Identifiable, Equatable {
    let botUserID: Int64
    let command: String
    let description: String
    let botUsername: String
    var id: String { "\(botUserID):\(command)" }
    func text(inGroup: Bool) -> String {
        "/" + command + (inGroup && !botUsername.isEmpty ? "@" + botUsername : "")
    }
    func matches(_ query: String) -> Bool {
        let parts = query.lowercased().split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        guard command.lowercased().hasPrefix(String(parts.first ?? "")) else { return false }
        return parts.count == 1 || (!botUsername.isEmpty && botUsername.lowercased().hasPrefix(String(parts[1])))
    }
}

/// Telegram's Mention/CommandChatInputContextPanel interaction: avatar rows above
/// the composer, ~3.5 visible rows, scroll without dismissing the keyboard; tap a
/// command to send, use its trailing arrow to insert it and enter arguments.
struct ChatInputSuggestions: View {
    @Bindable var store: TelegramStore
    let chatID: Int64
    var topicID: Int32? = nil
    var messageThreadID: Int64? = nil
    @Bindable var context: ComposerContext
    var enabled = true
    var maxHeight: CGFloat = 180
    let onSendCommand: (String) -> Void
    @State private var memberIDs: [Int64] = []
    @State private var resultQuery: ComposerQuery?
    @State private var error: String?
    @State private var retry = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var scaledRowHeight: CGFloat = 46
    private var rowHeight: CGFloat { max(44, scaledRowHeight) }

    private var query: ComposerQuery? { enabled ? context.query : nil }
    private var commands: [ChatInputCommand] {
        guard let query, query.kind == .command else { return [] }
        return store.inputCommands(in: chatID).filter { $0.matches(query.text) }
    }
    private var members: [Int64] { query == resultQuery ? memberIDs : [] }
    private var count: Int { query?.kind == .mention ? members.count : commands.count }

    var body: some View {
        // Keep an actual zero-height container mounted while results are empty;
        // a Group with no children never starts its .task member search.
        VStack(spacing: 0) {
            if let query, count > 0 {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if query.kind == .mention {
                            ForEach(members, id: \.self) { memberRow($0) }
                        } else {
                            ForEach(commands) { commandRow($0) }
                        }
                    }
                }
                .scrollDismissesKeyboard(.never)
                .frame(height: min(maxHeight, rowHeight * min(3.5, CGFloat(count))))
                .background(WeUIStyle.surface)
                .overlay(alignment: .top) { WeChatSeparator() }
                .accessibilityIdentifier(query.kind == .mention ? "composer.mentions" : "composer.commands")
            } else if query?.kind == .mention, resultQuery == query, let error {
                Button { retry += 1 } label: {
                    Label("成员加载失败，轻点重试", systemImage: "arrow.clockwise")
                        .font(.callout).frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityHint(error)
                .background(WeUIStyle.surface)
            }
        }
        .task(id: query) { await loadMembers() }
        .task(id: retry) { if retry > 0 { await loadMembers() } }
        .onAppear { store.requestBotCommands(for: chatID) }
    }

    private func avatar(_ id: Int64) -> some View {
        Avatar(name: store.userNames[id] ?? "用户", group: false, size: 32,
               photoPath: store.userAvatarPaths[id], isCircular: true)
            .accessibilityHidden(true)
    }

    private func memberRow(_ id: Int64) -> some View {
        let name = store.userNames[id] ?? "用户 \(id)"
        let username = store.userProfiles[id]?.username ?? ""
        return Button {
            context.insert(username.isEmpty ? name : "@" + username, mentionUserID: username.isEmpty ? id : nil)
        } label: {
            HStack(spacing: 10) {
                avatar(id)
                Text(name).font(.body).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                if !username.isEmpty {
                    Text("@" + username).font(.subheadline).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(height: rowHeight).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("提及 \(name)" + (username.isEmpty ? "" : "，@\(username)"))
        .accessibilityIdentifier("composer.mention.\(id)")
    }

    private func commandRow(_ item: ChatInputCommand) -> some View {
        let command = item.text(inGroup: store.chat(by: chatID)?.isGroup == true)
        return HStack(spacing: 0) {
            Button {
                guard context.query == query else { return }
                onSendCommand(command)
            } label: {
                HStack(spacing: 10) {
                    avatar(item.botUserID)
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(command).font(.body).foregroundStyle(WeUIStyle.primaryText).lineLimit(1)
                            Text(item.description).font(.caption).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
                        }
                    } else {
                        Text(command).font(.body).foregroundStyle(WeUIStyle.primaryText).lineLimit(1).layoutPriority(1)
                        Text(item.description).font(.subheadline).foregroundStyle(WeUIStyle.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.padding(.leading, 12).frame(height: rowHeight).contentShape(Rectangle())
            }
            .accessibilityLabel("发送 \(command)，\(item.description)")
            .accessibilityIdentifier("composer.command.\(item.id)")
            Button { context.insert(command) } label: {
                Image(systemName: "arrow.up.left").font(.body)
                    .foregroundStyle(WeUIStyle.secondaryText).frame(width: 44, height: rowHeight)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("填入 \(command)")
            .accessibilityHint("保留键盘以输入命令参数")
            .accessibilityIdentifier("composer.command.insert.\(item.id)")
        }
        .buttonStyle(.plain)
    }

    @MainActor private func loadMembers() async {
        let requestQuery = query
        memberIDs = []; resultQuery = nil; error = nil
        guard let requestQuery else { return }
        if requestQuery.kind == .command { store.requestBotCommands(for: chatID); return }
        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        let result = await withCheckedContinuation { continuation in
            store.searchInputMembers(in: chatID, topicID: topicID, messageThreadID: messageThreadID, query: requestQuery.text) { ids, error in
                continuation.resume(returning: (ids, error))
            }
        }
        guard !Task.isCancelled, query == requestQuery else { return }
        memberIDs = result.0; error = result.1; resultQuery = requestQuery
    }
}
