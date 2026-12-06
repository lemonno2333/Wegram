import SwiftUI
import UIKit

/// Telegram's selection-menu interaction, using the same client Markdown dialect
/// as TelegramFormattedText. Keep the draft as text so saving/editing/sending share it.
struct MessageComposer: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    // UIKit owns first-responder state; SwiftUI FocusState requires a native .focused view.
    var focus: Binding<Bool>? = nil
    var maxLines = 5
    var textStyle: UIFont.TextStyle = .body
    var textColor: UIColor = .label
    var allowsFormatting = true
    var inputContext: ComposerContext? = nil
    var sendsOnReturn = false
    var onSend: (() -> Void)? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeUIView(context: Context) -> ComposerTextView {
        let view = ComposerTextView()
        configure(view)
        return view
    }

    func updateUIView(_ view: ComposerTextView, context: Context) {
        configure(view)
        // An explicit draft reset must clear marked text too, or a later IME
        // commit can resurrect the sent draft. An unchanged empty binding is
        // not a reset. Also preserve any newer text the IME hasn't published yet.
        let clearsDraft = text.isEmpty && !view.lastDraftText.isEmpty && view.draftText == view.lastDraftText
        view.lastDraftText = text
        if view.draftText != text, view.markedTextRange == nil || clearsDraft {
            view.setDraftText(text)
            view.undoManager?.removeAllActions()
            view.refresh()
        }
        view.requestedFocus = focus?.wrappedValue
        DispatchQueue.main.async { [weak view] in
            guard let view else { return }
            view.syncFocus()
            view.inputContext?.update(view)
        }
    }

    private func configure(_ view: ComposerTextView) {
        view.inputContext = inputContext
        view.sendsOnReturn = sendsOnReturn
        view.onSend = onSend
        let returnKey: UIReturnKeyType = sendsOnReturn ? .send : .default
        if view.returnKeyType != returnKey {
            view.returnKeyType = returnKey
            if view.isFirstResponder { view.reloadInputViews() }
        }
        view.onChange = { if text != $0 { text = $0 } }
        view.onFocusChange = { if focus?.wrappedValue != $0 { focus?.wrappedValue = $0 } }
        view.placeholderLabel.text = placeholder
        view.accessibilityLabel = placeholder
        view.font = UIFont.preferredFont(forTextStyle: textStyle, compatibleWith: view.traitCollection)
        view.textColor = textColor
        view.tintColor = UIColor(WeColors.green)
        view.refreshMentionAppearance()
        view.maxLines = maxLines
        view.allowsFormatting = allowsFormatting
        view.isEditable = isEnabled
        view.isUserInteractionEnabled = isEnabled
        view.refresh()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposerTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        return uiView.composerSize(width: width)
    }
}

enum ComposerFormat: String, CaseIterable {
    case bold = "粗体", italic = "斜体", strikethrough = "删除线", spoiler = "剧透", code = "等宽", pre = "代码块"

    var entityType: String {
        switch self {
        case .bold: return "textEntityTypeBold"
        case .italic: return "textEntityTypeItalic"
        case .strikethrough: return "textEntityTypeStrikethrough"
        case .spoiler: return "textEntityTypeSpoiler"
        case .code: return "textEntityTypeCode"
        case .pre: return "textEntityTypePre"
        }
    }

    var delimiters: (String, String) {
        switch self {
        case .bold: return ("**", "**")
        case .italic: return ("__", "__")
        case .strikethrough: return ("~~", "~~")
        case .spoiler: return ("||", "||")
        case .code: return ("`", "`")
        case .pre: return ("```\n", "```")
        }
    }
}

struct ComposerEdit {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    static func validSelection(_ range: NSRange, in text: String) -> Bool {
        guard range.location != NSNotFound, range.location >= 0, range.length > 0,
              range.location <= text.utf16.count, range.length <= text.utf16.count - range.location else { return false }
        return Range(range, in: text) != nil && (text as NSString).rangeOfComposedCharacterSequences(for: range) == range
    }

    static func format(_ format: ComposerFormat, text: String, range: NSRange) -> ComposerEdit? {
        guard validSelection(range, in: text) else { return nil }
        let source = text as NSString
        let selected = source.substring(with: range)
        let (opening, closing) = format.delimiters
        let left = opening.utf16.count, right = closing.utf16.count
        // Applying the same action again removes its surrounding markers.
        if range.location >= left, NSMaxRange(range) + right <= source.length,
           source.substring(with: NSRange(location: range.location - left, length: left)) == opening,
           source.substring(with: NSRange(location: NSMaxRange(range), length: right)) == closing {
            let start = range.location - left
            return ComposerEdit(range: NSRange(location: start, length: left + range.length + right),
                                replacement: selected, selection: NSRange(location: start, length: range.length))
        }
        let formattedSelection = TelegramFormattedText.parse(selected)
        let isFullyFormatted = formattedSelection.array("entities").compactMap { $0 as? [String: Any] }.contains {
            $0.object("type").string("@type") == format.entityType && $0.int("offset") == 0 &&
            $0.int("length") == formattedSelection.string("text").utf16.count
        }
        if selected.hasPrefix(opening), selected.hasSuffix(closing), range.length > left + right, isFullyFormatted {
            let content = (selected as NSString).substring(with: NSRange(location: left, length: range.length - left - right))
            return ComposerEdit(range: range, replacement: content,
                                selection: NSRange(location: range.location, length: content.utf16.count))
        }
        // Backticks cannot be escaped inside client-Markdown code spans.
        if format == .code, selected.contains("`") || selected.contains("\n") { return nil }
        if format == .pre, selected.contains("```") { return nil }
        guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let replacement = opening + selected + closing
        let parsed = TelegramFormattedText.parse(replacement)
        let expectedText = format == .code || format == .pre ? selected : formattedSelection.string("text")
        // Unmatched delimiters can close a span early. Disable that operation
        // instead of silently changing the visible text or formatting only part.
        guard parsed.string("text") == expectedText,
              parsed.array("entities").compactMap({ $0 as? [String: Any] }).contains(where: {
                  $0.object("type").string("@type") == format.entityType &&
                  $0.int("offset") == 0 && $0.int("length") == expectedText.utf16.count
              }) else { return nil }
        return ComposerEdit(range: range, replacement: replacement,
                            selection: NSRange(location: range.location + left, length: range.length))
    }

    static func clearFormatting(text: String, range: NSRange) -> ComposerEdit? {
        guard validSelection(range, in: text) else { return nil }
        let source = text as NSString
        var expanded = range
        // Selection handles normally surround the label, not its Markdown markers.
        // Include complete immediately enclosing spans, but never clear neighbours.
        while true {
            let selected = source.substring(with: expanded)
            if let removal = ComposerFormat.allCases.compactMap({ format($0, text: text, range: expanded) }).first(where: {
                $0.range != expanded && $0.replacement == selected
            }) {
                expanded = removal.range
                continue
            }
            if let link = existingLink(text: text, range: expanded) {
                let parsed = TelegramFormattedText.parse(source.substring(with: link.range))
                if parsed.array("entities").compactMap({ $0 as? [String: Any] }).contains(where: {
                    $0.object("type").string("@type") == "textEntityTypeTextUrl" &&
                    $0.int("offset") == 0 && $0.int("length") == parsed.string("text").utf16.count
                }) {
                    expanded = link.range
                    continue
                }
            }
            break
        }
        let parsed = TelegramFormattedText.parse(source.substring(with: expanded))
        let replacement = parsed.string("text")
        let plain = TelegramFormattedText.parse(replacement)
        // Literal Markdown inside code cannot always be represented without code
        // markers. Disable clearing in that case instead of altering the message.
        guard !parsed.array("entities").isEmpty, plain.array("entities").isEmpty,
              plain.string("text") == replacement,
              TelegramFormattedText.parse(source.replacingCharacters(in: expanded, with: replacement)).string("text") ==
                TelegramFormattedText.parse(text).string("text") else { return nil }
        return ComposerEdit(range: expanded, replacement: replacement,
                            selection: NSRange(location: expanded.location, length: replacement.utf16.count))
    }

    static func existingLink(text: String, range: NSRange) -> (range: NSRange, url: String)? {
        guard validSelection(range, in: text), range.location > 0 else { return nil }
        let source = text as NSString
        guard source.substring(with: NSRange(location: range.location - 1, length: 1)) == "[",
              source.substring(from: NSMaxRange(range)).hasPrefix("](") else { return nil }
        let start = NSMaxRange(range) + 2
        var depth = 1, end = start
        while end < source.length {
            let char = source.character(at: end)
            if char == 40 { depth += 1 }
            if char == 41 { depth -= 1 }
            if depth == 0 {
                return (NSRange(location: range.location - 1, length: end - range.location + 2),
                        source.substring(with: NSRange(location: start, length: end - start)))
            }
            end += 1
        }
        return nil
    }

    static func link(text: String, range: NSRange, url: String) -> ComposerEdit? {
        guard validSelection(range, in: text),
              let target = RichMessageText.linkURL(url)?.absoluteString else { return nil }
        // Parentheses terminate the Markdown URL; preserve them as URL-encoded data.
        let encoded = target.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        let label = (text as NSString).substring(with: range)
        let replacement = "[\(label)](\(encoded))"
        let parsed = TelegramFormattedText.parse(replacement)
        let labelText = TelegramFormattedText.parse(label).string("text")
        // Refuse ambiguous Markdown (e.g. a label containing `](`) rather than
        // silently send a broken link or lose a portion of the selected text.
        guard parsed.string("text") == labelText,
              parsed.array("entities").compactMap({ $0 as? [String: Any] }).contains(where: {
                  $0.object("type").string("@type") == "textEntityTypeTextUrl" &&
                  $0.int("offset") == 0 && $0.int("length") == labelText.utf16.count
              }) else { return nil }
        let replacedRange = existingLink(text: text, range: range)?.range ?? range
        return ComposerEdit(range: replacedRange, replacement: replacement,
                            selection: NSRange(location: replacedRange.location + 1, length: range.length))
    }
}

final class ComposerTextView: UITextView, UITextViewDelegate {
    let placeholderLabel = UILabel()
    var onChange: ((String) -> Void)?
    var sendsOnReturn = false
    var onSend: (() -> Void)?
    weak var inputContext: ComposerContext?
    var lastDraftText = ""
    var onFocusChange: ((Bool) -> Void)?
    var maxLines = 5
    var requestedFocus: Bool?
    var allowsFormatting = true
    private(set) var isShowingLinkEditor = false

    init() {
        super.init(frame: .zero, textContainer: nil)
        delegate = self
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        contentInset = .zero
        adjustsFontForContentSizeCategory = true
        allowsEditingTextAttributes = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.isAccessibilityElement = false
        placeholderLabel.isUserInteractionEnabled = false
        addSubview(placeholderLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholderLabel.frame = CGRect(x: 0, y: 0, width: bounds.width, height: ceil(font?.lineHeight ?? 21))
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { syncFocus() }
    }

    func syncFocus() {
        guard window != nil, !isShowingLinkEditor, let requestedFocus else { return }
        if requestedFocus && isEditable && !isFirstResponder { becomeFirstResponder() }
        else if !requestedFocus && isFirstResponder { resignFirstResponder() }
    }

    func refresh() {
        placeholderLabel.font = font
        placeholderLabel.isHidden = !text.isEmpty
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func composerSize(width: CGFloat) -> CGSize {
        let lineHeight = ceil(font?.lineHeight ?? 21)
        let naturalHeight = super.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let height = max(lineHeight, min(naturalHeight, lineHeight * CGFloat(maxLines)))
        isScrollEnabled = naturalHeight > height + 0.5
        return CGSize(width: width, height: ceil(height))
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        // Return while composing Chinese/Japanese accepts the candidate, not the message.
        // Multi-line paste is text, not a send action; caption composers opt out entirely.
        guard sendsOnReturn, text == "\n", markedTextRange == nil, let onSend else { return true }
        guard isEditable, !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        textViewDidChange(self)
        onSend()
        return false
    }

    func textViewDidChange(_ textView: UITextView) {
        lastDraftText = draftText
        refresh()
        onChange?(lastDraftText)
        inputContext?.update(self)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        // UIKit can notify during updateUIView; publish only the latest cursor.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.inputContext?.update(self)
        }
    }

    var draftText: String { ComposerMentionText.encode(attributedText ?? NSAttributedString(string: "")) }

    func setDraftText(_ source: String) {
        let decoded = ComposerMentionText.decode(source)
        decoded.addAttributes([.font: font ?? UIFont.preferredFont(forTextStyle: .body),
                               .foregroundColor: textColor ?? UIColor.label], range: NSRange(location: 0, length: decoded.length))
        decoded.enumerateAttribute(ComposerMentionText.attribute, in: NSRange(location: 0, length: decoded.length)) { value, range, _ in
            if value != nil { decoded.addAttribute(.foregroundColor, value: tintColor ?? UIColor.systemGreen, range: range) }
        }
        attributedText = decoded
        typingAttributes = [.font: font ?? UIFont.preferredFont(forTextStyle: .body), .foregroundColor: textColor ?? UIColor.label]
    }

    func refreshMentionAppearance() {
        textStorage.enumerateAttribute(ComposerMentionText.attribute, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let source = value as? String,
                  ComposerMentionText.decode(source).string == (textStorage.string as NSString).substring(with: range) else { return }
            textStorage.addAttribute(.foregroundColor, value: tintColor ?? UIColor.systemGreen, range: range)
        }
    }

    func applySuggestion(query: ComposerQuery, text replacement: String, mentionUserID: Int64?) {
        guard markedTextRange == nil, isEditable else { return }
        let edit = ComposerEdit(range: query.range, replacement: replacement + " ",
                                selection: NSRange(location: query.range.location + replacement.utf16.count + 1, length: 0))
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        apply(edit)
        if let mentionUserID {
            setMentionSource(ComposerMentionText.source(name: replacement, userID: mentionUserID),
                             range: NSRange(location: query.range.location, length: replacement.utf16.count))
        }
        typingAttributes = [.font: font ?? UIFont.preferredFont(forTextStyle: .body), .foregroundColor: textColor ?? UIColor.label]
        textViewDidChange(self)
    }

    private func setMentionSource(_ source: String?, range: NSRange) {
        guard range.length > 0, NSMaxRange(range) <= textStorage.length else { return }
        let previous = textStorage.attribute(ComposerMentionText.attribute, at: range.location, effectiveRange: nil) as? String
        // Native replace() owns the text undo; keep the entity in that same group.
        // Redo first restores the text, then this registered attribute operation.
        undoManager?.registerUndo(withTarget: self) { $0.setMentionSource(previous, range: range) }
        if let source {
            textStorage.addAttribute(ComposerMentionText.attribute, value: source, range: range)
        } else {
            textStorage.removeAttribute(ComposerMentionText.attribute, range: range)
        }
        textStorage.addAttribute(.foregroundColor, value: source == nil ? (textColor ?? .label) : (tintColor ?? .systemGreen), range: range)
        textViewDidChange(self)
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        if requestedFocus != nil { requestedFocus = true }
        onFocusChange?(true)
    }
    func textViewDidEndEditing(_ textView: UITextView) {
        if !isShowingLinkEditor {
            if requestedFocus != nil { requestedFocus = false }
            onFocusChange?(false)
        }
    }

    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                  suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard allowsFormatting, isEditable, markedTextRange == nil, ComposerEdit.validSelection(range, in: text) else {
            return UIMenu(children: suggestedActions)
        }
        let original = text ?? ""
        var children: [UIMenuElement] = ComposerFormat.allCases.map { format in
            let edit = ComposerEdit.format(format, text: original, range: range)
            return UIAction(title: format.rawValue, attributes: edit == nil ? .disabled : []) { [weak self] _ in
                guard let self, self.text == original, let edit else { return }
                self.apply(edit)
            }
        }
        children.insert(UIAction(title: "链接…") { [weak self] _ in
            guard let self, self.text == original else { return }
            self.editLink(range: range)
        }, at: 4)
        let clear = ComposerEdit.clearFormatting(text: original, range: range)
        children.append(UIAction(title: "清除格式", attributes: clear == nil ? .disabled : []) { [weak self] _ in
            guard let self, self.text == original, let clear else { return }
            self.apply(clear)
        })
        var actions = suggestedActions
        actions.insert(UIMenu(title: "格式", children: children), at: min(1, actions.count))
        return UIMenu(children: actions)
    }

    func apply(_ edit: ComposerEdit) {
        guard isEditable, markedTextRange == nil, ComposerEdit.validSelection(edit.range, in: text),
              let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length),
              let range = textRange(from: start, to: end) else { return }
        // UITextInput replacement participates in native undo/redo and keeps text
        // input services intact; assigning .text here would destroy both.
        replace(range, withText: edit.replacement)
        selectedRange = edit.selection
        textViewDidChange(self)
        scrollRangeToVisible(edit.selection)
    }

    private func editLink(range: NSRange) {
        guard markedTextRange == nil, ComposerEdit.validSelection(range, in: text) else { return }
        var responder: UIResponder? = self
        while responder != nil, !(responder is UIViewController) { responder = responder?.next }
        guard let controller = responder as? UIViewController, controller.presentedViewController == nil else { return }
        let original = text ?? ""
        let hadFocus = isFirstResponder
        let existing = ComposerEdit.existingLink(text: original, range: range)
        let alert = UIAlertController(title: existing == nil ? "添加链接" : "编辑链接",
                                      message: "为选中的文字设置网址", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "https://example.com"
            field.text = existing?.url
            field.keyboardType = .URL
            field.textContentType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.accessibilityLabel = "链接地址"
        }
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            self.isShowingLinkEditor = false
            // Let the alert finish dismissal before reclaiming the keyboard.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.isEditable,
                      hadFocus, self.requestedFocus != false else { return }
                self.becomeFirstResponder()
            }
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in finish() })
        if let existing {
            alert.addAction(UIAlertAction(title: "移除链接", style: .destructive) { [weak self] _ in
                if let self, self.text == original {
                    let label = (original as NSString).substring(with: range)
                    self.apply(ComposerEdit(range: existing.range, replacement: label,
                                           selection: NSRange(location: existing.range.location, length: range.length)))
                }
                finish()
            })
        }
        // Retain the field, not the alert: UIKit can release a dismissed alert
        // before it invokes its action, and a weak alert then loses the URL.
        guard let urlField = alert.textFields?.first else { return }
        let save = UIAlertAction(title: "完成", style: .default) { [weak self] _ in
            if let self, self.text == original,
               let edit = ComposerEdit.link(text: original, range: range, url: urlField.text ?? "") {
                self.apply(edit)
            }
            finish()
        }
        alert.addAction(save)
        let validate = UIAction { [weak alert, weak save] _ in
            guard let alert else { return }
            save?.isEnabled = ComposerEdit.link(text: original, range: range, url: alert.textFields?.first?.text ?? "") != nil
        }
        alert.textFields?.first?.addAction(validate, for: .editingChanged)
        save.isEnabled = ComposerEdit.link(text: original, range: range, url: existing?.url ?? "") != nil
        isShowingLinkEditor = true
        controller.present(alert, animated: true)
    }
}
