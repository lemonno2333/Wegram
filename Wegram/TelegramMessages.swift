import Foundation
import Network
import TDLibFramework

// Message model and TDLib parsing. Content coverage follows Telegram-iOS
// ChatMessageItem/StoreMessage_Telegram; display strings use WeChat wording.

enum MessageKind: Hashable {
    case text, voice, audio, document, sticker, photo, video, animation, videoNote
    case location, contact, call, poll, dice, game, gift, giveaway, checklist, paidMedia, groupCall, invoice
    case gramTransfer, service, other
}

struct MessageEntity: Hashable {
    let offset: Int
    let length: Int
    let type: String
    let value: String
    // Keep parameters we don't render (e.g. custom emoji IDs / code language) when editing.
    var typeData: Data? = nil

    var tdlib: [String: Any] {
        let entityType = typeData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            ?? (type == "textEntityTypeTextUrl" ? ["@type": type, "url": value] : ["@type": type])
        return ["@type": "textEntity", "offset": offset, "length": length, "type": entityType]
    }

    func range(in text: String) -> NSRange? {
        let count = text.utf16.count
        guard offset >= 0, length > 0, offset <= count, length <= count - offset else { return nil }
        let utf16 = text as NSString
        // NSRange -> Range alone can still accept an index inside a surrogate pair.
        for boundary in [offset, offset + length] where boundary < count {
            guard !(0xDC00...0xDFFF).contains(utf16.character(at: boundary)) else { return nil }
        }
        return NSRange(location: offset, length: length)
    }
}

/// TDLib's forgiving client Markdown dialect, not the stricter Bot API MarkdownV2.
/// Only composer input is parsed: received messages already carry authoritative entities.
enum TelegramFormattedText {
    static func plain(_ text: String) -> [String: Any] {
        ["@type": "formattedText", "text": text, "entities": []]
    }

    static func parse(_ text: String) -> [String: Any] {
        var input = ComposerMentionText.formatted(text)
        let original = input.string("text") as NSString
        let masked = NSMutableString(string: original)
        // Client Markdown allows styling inside mention-name entities. Nicknames
        // are literal: mask them with equal-length UTF-16 text while parsing the
        // surrounding draft, then restore them at TDLib's adjusted entity ranges.
        let mentions = input.array("entities").compactMap { $0 as? [String: Any] }
        for entity in mentions {
            let range = NSRange(location: entity.int("offset"), length: entity.int("length"))
            masked.replaceCharacters(in: range, with: String(repeating: "a", count: range.length))
        }
        input["text"] = masked as String
        guard var result = execute("parseMarkdown", text: input) else { return ComposerMentionText.formatted(text) }
        let restored = NSMutableString(string: result.string("text"))
        let parsedMentions = result.array("entities").compactMap { $0 as? [String: Any] }.filter {
            $0.object("type").string("@type") == "textEntityTypeMentionName"
        }
        for (before, after) in zip(mentions, parsedMentions) {
            let range = NSRange(location: after.int("offset"), length: after.int("length"))
            guard range.length == before.int("length"), NSMaxRange(range) <= restored.length else { continue }
            restored.replaceCharacters(in: range, with: original.substring(with: NSRange(location: before.int("offset"), length: before.int("length"))))
        }
        result["text"] = restored as String
        return result
    }

    static func markdown(_ formatted: [String: Any]) -> String {
        let result = execute("getMarkdownText", text: formatted) ?? formatted
        let text = NSMutableAttributedString(string: result.string("text"))
        for raw in result.array("entities") {
            guard let entity = raw as? [String: Any],
                  entity.object("type").string("@type") == "textEntityTypeMentionName" else { continue }
            let range = NSRange(location: entity.int("offset"), length: entity.int("length"))
            guard range.location >= 0, range.length > 0, NSMaxRange(range) <= text.length else { continue }
            text.addAttribute(ComposerMentionText.attribute,
                              value: ComposerMentionText.source(name: (text.string as NSString).substring(with: range),
                                                                userID: entity.object("type").int64("user_id")), range: range)
        }
        return ComposerMentionText.encode(text)
    }

    private static func execute(_ type: String, text: [String: Any]) -> [String: Any]? {
        guard let data = try? JSONSerialization.data(withJSONObject: ["@type": type, "text": text]),
              let request = String(data: data, encoding: .utf8),
              let pointer = td_execute(request) else { return nil }
        // Copy before another synchronous TDLib call can invalidate its buffer.
        let response = Data(String(cString: pointer).utf8)
        guard let result = try? JSONSerialization.jsonObject(with: response) as? [String: Any],
              result.string("@type") == "formattedText" else { return nil }
        return result
    }
}

/// Original author of a forwarded message (TDLib MessageOrigin).
enum MessageOrigin: Hashable {
    case user(Int64)
    case chat(Int64, signature: String)
    case channel(Int64, messageID: Int64, signature: String)
    case hidden(String)
}

extension MessageOrigin {
    /// The peer whose profile/chat Telegram opens when a forward header has no
    /// jumpable source message.
    var originPeerID: Int64? {
        switch self {
        case let .user(id): return id
        case let .chat(id, _), let .channel(id, _, _): return id
        case .hidden: return nil
        }
    }

    /// TDLib supplies an origin message id only for channel forwards.
    var originMessageID: Int64? {
        if case let .channel(_, messageID, _) = self { return messageID }
        return nil
    }

    /// messageOriginHiddenUser is Telegram's "account was hidden by the user" case.
    var isHidden: Bool {
        if case .hidden = self { return true }
        return false
    }
}

struct LinkPreviewItem: Hashable {
    var url: String
    var siteName: String
    var title: String
    var description: String
    var photoFileID: Int64?
    var photoPath: String?
}

struct LocationItem: Hashable {
    var latitude: Double
    var longitude: Double
    var title: String = ""
    var address: String = ""
    var isLive = false
    var livePeriod: Int = 0
    var expiresIn: Int = 0
    var heading: Int = 0

    static let permanentLivePeriod = Int(Int32.max)

    /// The share's end is anchored to the message date so the countdown stays
    /// correct even when an older live-location bubble is shown again.
    func liveExpiresAt(from date: Date) -> Date? {
        guard isLive else { return nil }
        if livePeriod == Self.permanentLivePeriod { return nil }
        if livePeriod > 0 { return date.addingTimeInterval(TimeInterval(livePeriod)) }
        if expiresIn > 0 { return date.addingTimeInterval(TimeInterval(expiresIn)) }
        return nil
    }
}

struct ContactCardItem: Hashable {
    var firstName: String
    var lastName: String
    var phone: String
    var userID: Int64
    var name: String { [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ") }
}

struct CallItem: Hashable {
    var isVideo: Bool
    var duration: Int
    var discardReason: String
}

struct PollOptionItem: Hashable {
    var text: String
    var voterCount: Int
    var percentage: Int
    var isChosen: Bool
    var isBeingChosen: Bool
}

/// TDLib messageInteractionInfo.reply_info — channel discussion threads and
/// discussion-group comments (Telegram's MessageInteractionInfo.replyInfo).
struct MessageReplyInfo: Hashable {
    var replyCount: Int = 0
    var lastMessageID: Int64 = 0
    var lastReadInboxMessageID: Int64 = 0
    var lastReadOutboxMessageID: Int64 = 0
}

/// Identifies a message thread: a channel post's discussion thread or a forum topic.
struct MessageThreadKey: Hashable {
    let chatID: Int64
    let messageID: Int64
}

/// The chat that actually stores a thread's replies (a linked discussion group for
/// channel comments) plus its message_thread_id.
struct MessageThreadLocation: Hashable {
    let chatID: Int64
    let threadID: Int64
}

/// A bot game card (messageGame.game).
struct GameItem: Hashable {
    var title: String
    var description: String
    var photoFileID: Int64?
}

struct PollItem: Hashable {
    var question: String
    var options: [PollOptionItem]
    var totalVoters: Int
    var isAnonymous: Bool
    var allowsMultiple: Bool
    var isQuiz: Bool
    var correctOptions: [Int]
    var isClosed: Bool
    var hasVoted: Bool { options.contains(where: \.isChosen) }
}

/// A Telegram gift, upgraded collectible, or gifted Stars (messageGift,
/// messageUpgradedGift, messageGiftedStars). The sticker is downloaded through
/// the same message file pipeline as ordinary stickers.
struct GiftItem: Hashable {
    var title = ""
    /// Price or amount line shown under the title; empty when the card can derive it.
    var subtitle = ""
    var sticker: StickerItem? = nil
    var starCount: Int64 = 0
    var uniqueNumber = 0
    var note = ""
    var isUpgraded = false
    var isGiftedStars = false
    var senderUserID: Int64? = nil
    var senderChatID: Int64? = nil
    var receiverUserID: Int64? = nil
    var receiverChatID: Int64? = nil
    /// TDLib messageGift/messageUpgradedGift received_gift_id; non-empty only for gifts
    /// the current user received, and the key the gift manager acts on.
    var receivedGiftID = ""
}

/// A giveaway or its result/prize notification (messageGiveaway*).
struct GiveawayItem: Hashable {
    enum Style: Hashable { case created, active, winners, completed, prize }
    var style: Style = .active
    var starCount: Int64 = 0
    var premiumMonths = 0
    var winnerCount = 0
    var prizeDescription = ""
    var sticker: StickerItem? = nil
    var selectionDate: Date? = nil
    var onlyNewMembers = false
    var winnerUserIDs: [Int64] = []
    var additionalChatCount = 0
    var wasRefunded = false
    var unclaimedCount = 0
    var isStarGiveaway = false
}

struct ChecklistTaskItem: Identifiable, Hashable {
    let id: Int
    var text: String
    var isCompleted: Bool
    var completedByUserID: Int64? = nil
    var completedByChatID: Int64? = nil
    var completionDate: Date? = nil
}

struct ChecklistItem: Hashable {
    var title = ""
    var tasks: [ChecklistTaskItem] = []
    var canMarkTasks = false
    var canAddTasks = false
    var completedCount: Int { tasks.filter(\.isCompleted).count }
}

/// A paid-media thumbnail or public preview (messagePaidMedia).
struct PaidMediaThumbnail: Hashable {
    var fileID: Int64? = nil
    var path: String? = nil
    var mediaFileID: Int64? = nil
    var mediaPath: String? = nil
    var miniThumbnail: Data? = nil
    var width = 0
    var height = 0
    var duration = 0
    var isVideo = false
    var isPreview = false
}

struct PaidMediaContent: Hashable {
    var starCount: Int64 = 0
    var caption = ""
    var thumbnails: [PaidMediaThumbnail] = []

    var isLocked: Bool { thumbnails.contains(where: \.isPreview) }
}

struct GroupCallMessageItem: Hashable {
    var isActive = false
    var wasMissed = false
    var isVideo = false
    var duration = 0
    var participantUserIDs: [Int64] = []
    var participantChatIDs: [Int64] = []
    var participantCount: Int { participantUserIDs.count + participantChatIDs.count }
}

struct FactCheckItem: Hashable {
    var text = ""
    var countryCode = ""
}

enum SuggestedPostPrice: Hashable {
    case stars(Int64)
    case gram(Int64)
}

enum SuggestedPostState: Hashable {
    case pending, approved, declined
}

struct SuggestedPostItem: Hashable {
    var price: SuggestedPostPrice? = nil
    var sendDate: Date? = nil
    var state: SuggestedPostState = .pending
    var canApprove = false
    var canDecline = false
}

/// Service actions keep raw identifiers; TelegramStore.serviceText resolves names,
/// as ServiceMessageStrings does with message.peers.
enum ServiceAction: Hashable {
    case addMembers([Int64])
    case joinByLink, joinByRequest
    case deleteMember(Int64)
    case changeTitle(String)
    case changePhoto, deletePhoto
    case basicGroupCreate(String), supergroupCreate(String)
    case pin(Int64)
    case screenshot
    case autoDelete(Int)
    case custom(String)
    case contactRegistered
    case videoChatStarted, videoChatEnded(Int), videoChatScheduled
    case topicCreated(String)
    case migrated
    /// Action performed by the author ("更换了聊天主题").
    case other(String)
    /// Standalone notice without an actor.
    case notice(String)
}

/// TDLib messageSelfDestructType — secret-chat timer or view-once media.
enum MessageSelfDestruct: Hashable {
    case timer(seconds: Int)
    case immediately
}

/// TDLib message.restriction_info — server-side content restriction.
struct MessageRestrictionInfo: Hashable {
    let reason: String
    let hasSensitiveContent: Bool

    var label: String {
        if !reason.isEmpty { return reason }
        return hasSensitiveContent ? "该消息包含敏感内容" : "该消息受到限制"
    }
}

struct MessageItem: Identifiable, Hashable {
    let id: Int64
    let chatID: Int64
    /// TDLib message IDs are unique within a chat, not across global search results.
    var chatScopedID: String { "\(chatID):\(id)" }
    let senderID: Int64?
    var text: String
    let date: Date
    /// var so the forward preview can restyle a source message as the user's own
    /// outgoing bubble in the destination chat.
    var outgoing: Bool
    var kind: MessageKind = .text
    var entities: [MessageEntity] = []
    var formattedText: [String: Any] {
        ["@type": "formattedText", "text": text, "entities": entities.map(\.tdlib)]
    }
    var editableText: String { TelegramFormattedText.markdown(formattedText) }
    /// Main file: the full photo, video, voice note, document or sticker.
    var fileID: Int64? = nil
    var filePath: String? = nil
    /// Preview file: a bubble-sized photo representation or a video/document thumbnail.
    var thumbnailFileID: Int64? = nil
    var thumbnailPath: String? = nil
    var miniThumbnail: Data? = nil
    var stickerFormat: StickerFormat = .unknown
    /// The source pack from messageSticker.sticker.set_id.
    var stickerSetID: Int64? = nil
    var fileName: String? = nil
    var fileSize: Int64 = 0
    var mimeType: String = ""
    var duration: Int = 0
    var width: Int = 0
    var height: Int = 0
    var waveform: Data? = nil
    var isListened = true
    var audioTitle: String = ""
    var audioPerformer: String = ""
    var pinnedMessageID: Int64? = nil
    var sendFailed = false
    var isSending = false
    var canRetry = false
    var requiredPaidMessageStarCount: Int64 = 0
    var replySnippet: String? = nil
    var replyToMessageID: Int64? = nil
    var replyQuote: String? = nil
    var forwardOrigin: MessageOrigin? = nil
    var reactions: [ReactionItem] = []
    var canGetAddedReactions = false
    /// Official group avatars require the complete recent-sender set, not a sample.
    var showsReactionAvatars: Bool {
        !reactions.isEmpty && reactions.count < 4 && Set(reactions.flatMap(\.recentSenders)).count <= 3
            && reactions.allSatisfy { $0.count > 0 && Set($0.recentSenders).count == $0.count }
    }
    var isPinned = false
    var mediaAlbumID: Int64? = nil
    var senderChatID: Int64? = nil
    var authorSignature: String = ""
    var isEdited = false
    var isChannelPost = false
    /// Channel discussion / comment thread information (messageInteractionInfo.reply_info).
    var replyInfo: MessageReplyInfo? = nil
    /// Message topic id when the message belongs to a forum topic or a discussion thread.
    var threadID: Int64? = nil
    var viewCount = 0
    var hasSpoiler = false
    var containsUnreadMention = false
    var linkPreview: LinkPreviewItem? = nil
    var location: LocationItem? = nil
    var contact: ContactCardItem? = nil
    var call: CallItem? = nil
    var poll: PollItem? = nil
    var game: GameItem? = nil
    /// messageGame.game.short_name — the identifier the game button posts back to the bot.
    var gameShortName: String? = nil
    var gramTransfer: GramTransferItem? = nil
    var gift: GiftItem? = nil
    /// messageInvoice 账单（气泡卡片与支付表单）。
    var invoice: InvoiceItem? = nil
    var giveaway: GiveawayItem? = nil
    var checklist: ChecklistItem? = nil
    var paidMedia: PaidMediaContent? = nil
    var groupCall: GroupCallMessageItem? = nil
    /// message.fact_check — Telegram's fact-checking note.
    var factCheck: FactCheckItem? = nil
    /// message.suggested_post_info — paid submissions awaiting approval in channel direct messages.
    var suggestedPost: SuggestedPostItem? = nil
    var service: ServiceAction? = nil
    /// Bot reply markup: an inline keyboard under the bubble or a custom reply keyboard.
    var replyMarkup: ReplyMarkupModel? = nil
    /// Telegram speech recognition (转文字) result for voice/video notes; pending shows partial text.
    var speechText: String? = nil
    var speechPending = false
    /// Non-nil for scheduled messages (messageSchedulingStateSendAtDate); the planned send time.
    var scheduledDate: Date? = nil
    /// True when the message is scheduled to be sent when the other user comes online.
    var schedulingWhenOnline = false
    /// TDLib message.can_be_saved — false for protected content and secret chats.
    var canBeSaved = true
    /// TDLib message.contains_unread_poll_votes / unread_reactions.
    var containsUnreadPollVotes = false
    var unreadReactionCount = 0
    /// TDLib message.auto_delete_in — seconds until this message disappears.
    var autoDeleteIn: Double = 0
    /// TDLib message.effect_id — the emoji effect chosen when the message was sent.
    var effectID: Int64 = 0
    /// TDLib message.self_destruct_type/self_destruct_in — secret-chat expiry.
    var selfDestruct: MessageSelfDestruct? = nil
    var selfDestructIn: Double = 0
    /// Local observation time for self_destruct_in, used to tick the countdown.
    var selfDestructDeadline: Date? = nil
    /// TDLib message.restriction_info — why the server limited this content.
    var restriction: MessageRestrictionInfo? = nil
    /// TDLib message.ephemeral_content — transient content shown in place of the regular content.
    var hasEphemeralContent = false

    var isForwarded: Bool { forwardOrigin != nil }

    /// Files Telegram opens in the media gallery (GalleryController .peerMessagesAtId).
    var opensInGallery: Bool { kind == .photo || kind == .video || kind == .animation }

    var previewText: String { MessageItem.previewLabel(kind: kind, text: text, fileName: fileName,
                                                       location: location, contact: contact, poll: poll, call: call,
                                                       game: game, gift: gift, giveaway: giveaway,
                                                       checklist: checklist, paidMedia: paidMedia,
                                                       groupCall: groupCall, gramTransfer: gramTransfer) }

    static func previewLabel(kind: MessageKind, text: String, fileName: String?, location: LocationItem?,
                             contact: ContactCardItem?, poll: PollItem?, call: CallItem?,
                             game: GameItem? = nil, gift: GiftItem? = nil, giveaway: GiveawayItem? = nil,
                             checklist: ChecklistItem? = nil, paidMedia: PaidMediaContent? = nil,
                             groupCall: GroupCallMessageItem? = nil, gramTransfer: GramTransferItem? = nil) -> String {
        func caption(_ label: String) -> String { text.isEmpty ? label : "\(label) \(text)" }
        switch kind {
        case .photo: return caption("[图片]")
        case .video: return caption("[视频]")
        case .animation: return caption("[动画表情]")
        case .sticker: return text.isEmpty ? "[动画表情]" : "[\(text)]"
        case .voice: return "[语音]"
        case .audio: return "[音乐] " + (text.isEmpty ? (fileName ?? "") : text)
        case .document: return "[文件] " + (fileName ?? "")
        case .videoNote: return "[视频消息]"
        case .location: return "[位置] " + (location?.title.isEmpty == false ? location!.title : (location?.address ?? ""))
        case .contact: return "[名片] " + (contact?.name ?? "")
        case .call: return call?.isVideo == true ? "[视频通话]" : "[语音通话]"
        case .poll: return "[投票] " + (poll?.question ?? "")
        case .game: return "[游戏] " + (game?.title ?? "")
        case .gramTransfer: return "[Gram 转账]" + (gramTransfer.map { " \($0.amountText) Gram" } ?? "")
        case .gift:
            if gift?.isGiftedStars == true { return "[Stars] \(gift?.starCount ?? 0)" }
            return "[礼物] " + (gift?.title ?? "")
        case .giveaway:
            if let giveaway {
                if giveaway.starCount > 0 { return "[抽奖] \(giveaway.starCount) Stars" }
                if giveaway.premiumMonths > 0 { return "[抽奖] \(giveaway.premiumMonths) 个月 Premium" }
                return "[抽奖] " + (giveaway.prizeDescription.isEmpty ? "礼物抽奖" : giveaway.prizeDescription)
            }
            return "[抽奖]"
        case .checklist: return "[清单] " + (checklist?.title ?? "")
        case .paidMedia:
            let price = paidMedia?.starCount ?? 0
            let label = price > 0 ? "[付费媒体] \(price) Stars" : "[付费媒体]"
            return paidMedia?.caption.isEmpty == false ? label + " " + (paidMedia?.caption ?? "") : label
        case .groupCall: return groupCall?.isVideo == true ? "[视频聊天]" : "[语音聊天]"
        case .dice: return text
        default: return text
        }
    }
}

extension MessageItem {
    /// Parses a TDLib `message` object. Returns nil for objects without identity.
    static func parse(_ raw: [String: Any]) -> MessageItem? {
        let id = raw.int64("id"), chatID = raw.int64("chat_id")
        guard id != 0, chatID != 0 else { return nil }
        let content = raw.object("content")
        let sender = raw.object("sender_id")
        let senderID = sender.string("@type") == "messageSenderUser" ? sender.int64("user_id") : nil
        let senderChatID = sender.string("@type") == "messageSenderChat" ? sender.int64("chat_id") : nil
        var item = MessageItem(id: id, chatID: chatID, senderID: senderID, text: "",
                               date: Date(timeIntervalSince1970: TimeInterval(max(0, raw.int64("date")))),
                               outgoing: raw.bool("is_outgoing"))
        item.senderChatID = senderChatID
        item.fill(from: content)
        let sendingState = raw.object("sending_state").string("@type")
        item.sendFailed = sendingState == "messageSendingStateFailed"
        item.isSending = sendingState == "messageSendingStatePending"
        item.canRetry = raw.object("sending_state").bool("can_retry")
        item.requiredPaidMessageStarCount = raw.object("sending_state").int64("required_paid_message_star_count")
        item.isPinned = raw.bool("is_pinned")
        item.canBeSaved = (raw["can_be_saved"] as? Bool) ?? true
        item.isEdited = raw.int64("edit_date") > 0
        item.isChannelPost = raw.bool("is_channel_post")
        item.authorSignature = raw.string("author_signature")
        item.containsUnreadMention = raw.bool("contains_unread_mention")
        item.containsUnreadPollVotes = raw.bool("contains_unread_poll_votes")
        item.unreadReactionCount = raw.array("unread_reactions").count
        item.autoDeleteIn = (raw["auto_delete_in"] as? NSNumber)?.doubleValue ?? 0
        item.effectID = raw.int64("effect_id")
        let destruct = raw.object("self_destruct_type")
        switch destruct.string("@type") {
        case "messageSelfDestructTypeTimer":
            item.selfDestruct = .timer(seconds: destruct.int("self_destruct_time"))
        case "messageSelfDestructTypeImmediately":
            item.selfDestruct = .immediately
        default:
            break
        }
        item.selfDestructIn = raw.double("self_destruct_in")
        if item.selfDestructIn > 0 {
            item.selfDestructDeadline = Date().addingTimeInterval(item.selfDestructIn)
        }
        let restriction = raw.object("restriction_info")
        if !restriction.isEmpty {
            let info = MessageRestrictionInfo(reason: restriction.string("restriction_reason"),
                                              hasSensitiveContent: restriction.bool("has_sensitive_content"))
            if !info.reason.isEmpty || info.hasSensitiveContent { item.restriction = info }
        }
        // TDLib uses negative group ids while an outgoing album is uploading.
        item.mediaAlbumID = raw.int64("media_album_id") != 0 ? raw.int64("media_album_id") : nil
        let interaction = raw.object("interaction_info")
        item.viewCount = interaction.int("view_count")
        item.canGetAddedReactions = interaction.object("reactions").bool("can_get_added_reactions")
        item.reactions = interaction.object("reactions").array("reactions").compactMap { value in
            guard let reaction = value as? [String: Any],
                  let type = MessageReaction(tdlib: reaction.object("type")) else { return nil }
            var seen = Set<MessageReactionSender>()
            let senders = reaction.array("recent_sender_ids").compactMap { value -> MessageReactionSender? in
                guard let raw = value as? [String: Any], let sender = MessageReactionSender(tdlib: raw),
                      seen.insert(sender).inserted else { return nil }
                return sender
            }
            return ReactionItem(reaction: type, count: max(0, reaction.int("total_count")),
                                chosen: reaction.bool("is_chosen"), recentSenders: senders)
        }
        if let replyInfoRaw = interaction.object("reply_info") as [String: Any]?, !replyInfoRaw.isEmpty {
            item.replyInfo = MessageReplyInfo(replyCount: replyInfoRaw.int("reply_count"),
                                              lastMessageID: replyInfoRaw.int64("last_message_id"),
                                              lastReadInboxMessageID: replyInfoRaw.int64("last_read_inbox_message_id"),
                                              lastReadOutboxMessageID: replyInfoRaw.int64("last_read_outbox_message_id"))
        }
        let topic = raw.object("topic_id")
        if topic.string("@type") == "messageTopicThread" { item.threadID = topic.int64("message_thread_id") }
        let scheduling = raw.object("scheduling_state")
        switch scheduling.string("@type") {
        case "messageSchedulingStateSendAtDate":
            item.scheduledDate = Date(timeIntervalSince1970: TimeInterval(scheduling.int("send_date")))
        case "messageSchedulingStateSendWhenOnline":
            item.schedulingWhenOnline = true
        default: break
        }
        item.forwardOrigin = Self.origin(raw.object("forward_info").object("origin"))
        item.replyMarkup = ReplyMarkupModel(tdlib: raw.object("reply_markup"))
        let ephemeral = raw.object("ephemeral_content")
        if !ephemeral.isEmpty {
            let ephemeralContent = ephemeral.object("content")
            if !ephemeralContent.isEmpty {
                item.resetContent()
                item.fill(from: ephemeralContent)
                item.hasEphemeralContent = true
                // Ephemeral content controls its own save permission; missing flag fails closed.
                item.canBeSaved = ephemeral.bool("can_be_saved")
                item.replyMarkup = ReplyMarkupModel(tdlib: ephemeral.object("reply_markup"))
            }
        }
        let reply = raw.object("reply_to")
        if reply.string("@type") == "messageReplyToMessage" {
            // A reply into another chat has no local message id here; its content is embedded instead.
            if reply.int64("chat_id") == chatID || reply.int64("chat_id") == 0 {
                item.replyToMessageID = reply.int64("message_id") > 0 ? reply.int64("message_id") : nil
            }
            let quote = reply.object("quote").object("text").string("text")
            item.replyQuote = quote.isEmpty ? nil : quote
            let embedded = reply.object("content")
            item.replySnippet = embedded.isEmpty ? nil : Self.contentPreview(embedded)
        }
        let factCheck = raw.object("fact_check")
        if !factCheck.isEmpty {
            item.factCheck = FactCheckItem(text: factCheck.object("text").string("text"),
                                           countryCode: factCheck.string("country_code"))
        }
        let suggested = raw.object("suggested_post_info")
        if !suggested.isEmpty {
            let priceRaw = suggested.object("price")
            let price: SuggestedPostPrice?
            switch priceRaw.string("@type") {
            case "suggestedPostPriceStar": price = .stars(priceRaw.int64("star_count"))
            case "suggestedPostPriceGram": price = .gram(priceRaw.int64("gram_cent_count"))
            default: price = nil
            }
            let state: SuggestedPostState
            switch suggested.object("state").string("@type") {
            case "suggestedPostStateApproved": state = .approved
            case "suggestedPostStateDeclined": state = .declined
            default: state = .pending
            }
            item.suggestedPost = SuggestedPostItem(
                price: price,
                sendDate: Self.date(suggested.int("send_date")),
                state: state,
                canApprove: suggested.bool("can_be_approved"),
                canDecline: suggested.bool("can_be_declined"))
        }
        return item
    }

    private static func date(_ timestamp: Int) -> Date? {
        timestamp > 0 ? Date(timeIntervalSince1970: TimeInterval(timestamp)) : nil
    }

    static func origin(_ origin: [String: Any]) -> MessageOrigin? {
        switch origin.string("@type") {
        case "messageOriginUser": return .user(origin.int64("sender_user_id"))
        case "messageOriginChat": return .chat(origin.int64("sender_chat_id"), signature: origin.string("author_signature"))
        case "messageOriginChannel":
            return .channel(origin.int64("chat_id"), messageID: origin.int64("message_id"), signature: origin.string("author_signature"))
        case "messageOriginHiddenUser": return .hidden(origin.string("sender_name"))
        default: return nil
        }
    }

    /// Preview of a bare MessageContent (reply headers, pinned banners, chat list).
    static func contentPreview(_ content: [String: Any]) -> String {
        var probe = MessageItem(id: 1, chatID: 1, senderID: nil, text: "", date: Date(), outgoing: false)
        probe.fill(from: content)
        return probe.kind == .service ? "[系统消息]" : probe.previewText
    }

    private mutating func resetContent() {
        kind = .text
        text = ""
        entities = []
        fileID = nil; filePath = nil
        thumbnailFileID = nil; thumbnailPath = nil
        miniThumbnail = nil
        stickerFormat = .unknown; stickerSetID = nil
        fileName = nil; fileSize = 0; mimeType = ""
        duration = 0; width = 0; height = 0
        waveform = nil; isListened = true
        audioTitle = ""; audioPerformer = ""
        pinnedMessageID = nil
        hasSpoiler = false
        linkPreview = nil; location = nil; contact = nil; call = nil
        poll = nil; game = nil; gameShortName = nil
        gramTransfer = nil
        gift = nil; giveaway = nil; checklist = nil; paidMedia = nil
        groupCall = nil; service = nil
        speechText = nil; speechPending = false
    }

    private mutating func fill(from content: [String: Any]) {
        var formatted: [String: Any] = [:]
        var file: [String: Any] = [:]
        var preview: [String: Any] = [:]
        func party(_ raw: [String: Any]) -> (user: Int64?, chat: Int64?) {
            (raw.string("@type") == "messageSenderUser" ? raw.int64("user_id") : nil,
             raw.string("@type") == "messageSenderChat" ? raw.int64("chat_id") : nil)
        }
        switch content.string("@type") {
        case "messageText":
            kind = .text
            formatted = content.object("text")
            let link = content.object("link_preview")
            if !link.isEmpty {
                let photo = Self.photoFiles(Self.linkPreviewPhoto(link.object("type")))
                linkPreview = LinkPreviewItem(url: link.string("url"), siteName: link.string("site_name"),
                                              title: link.string("title"),
                                              description: link.object("description").string("text"),
                                              photoFileID: photo.preview.flatMap(Self.fileID),
                                              photoPath: photo.preview.flatMap(Self.completedPath))
            }
        case "messagePhoto":
            kind = .photo
            let photo = content.object("photo")
            let files = Self.photoFiles(photo)
            file = files.full ?? [:]
            preview = files.preview ?? [:]
            width = files.width; height = files.height
            miniThumbnail = Self.bytes(photo.object("minithumbnail").string("data"))
            formatted = content.object("caption")
            hasSpoiler = content.bool("has_spoiler")
        case "messageVideo":
            kind = .video
            let video = content.object("video")
            file = video.object("video")
            fillVisual(video)
            mimeType = video.string("mime_type")
            fileName = video.string("file_name")
            formatted = content.object("caption")
            hasSpoiler = content.bool("has_spoiler")
            preview = Self.rasterThumbnail(video.object("thumbnail"))
        case "messageAnimation":
            kind = .animation
            let animation = content.object("animation")
            file = animation.object("animation")
            fillVisual(animation)
            mimeType = animation.string("mime_type")
            formatted = content.object("caption")
            hasSpoiler = content.bool("has_spoiler")
            preview = Self.rasterThumbnail(animation.object("thumbnail"))
        case "messageVideoNote":
            kind = .videoNote
            let note = content.object("video_note")
            file = note.object("video")
            duration = note.int("duration")
            width = note.int("length"); height = width
            miniThumbnail = Self.bytes(note.object("minithumbnail").string("data"))
            preview = Self.rasterThumbnail(note.object("thumbnail"))
            isListened = content.bool("is_viewed")
            fillSpeech(note.object("speech_recognition_result"))
        case "messageVoiceNote":
            kind = .voice
            let voice = content.object("voice_note")
            file = voice.object("voice")
            duration = voice.int("duration")
            mimeType = voice.string("mime_type")
            waveform = Self.bytes(voice.string("waveform"))
            isListened = content.bool("is_listened")
            fillSpeech(voice.object("speech_recognition_result"))
            formatted = content.object("caption")
        case "messageAudio":
            kind = .audio
            let audio = content.object("audio")
            file = audio.object("audio")
            duration = audio.int("duration")
            audioTitle = audio.string("title")
            audioPerformer = audio.string("performer")
            fileName = audio.string("file_name")
            mimeType = audio.string("mime_type")
            preview = Self.rasterThumbnail(audio.object("album_cover_thumbnail"))
            formatted = content.object("caption")
        case "messageDocument":
            kind = .document
            let document = content.object("document")
            file = document.object("document")
            fileName = document.string("file_name")
            mimeType = document.string("mime_type")
            preview = Self.rasterThumbnail(document.object("thumbnail"))
            formatted = content.object("caption")
        case "messageSticker":
            kind = .sticker
            let sticker = content.object("sticker")
            stickerFormat = StickerFormat(tdlibType: sticker.object("format").string("@type"))
            stickerSetID = sticker.int64("set_id") > 0 ? sticker.int64("set_id") : nil
            file = sticker.object("sticker")
            preview = sticker.object("thumbnail").object("file")
            width = sticker.int("width"); height = sticker.int("height")
            formatted = ["text": sticker.string("emoji")]
        case "messageAnimatedEmoji":
            kind = .dice
            formatted = ["text": content.string("emoji")]
        case "messageDice":
            kind = .dice
            formatted = ["text": content.string("emoji") + (content.int("value") > 0 ? " \(content.int("value"))" : "")]
        case "messageLocation":
            kind = .location
            let point = content.object("location")
            location = LocationItem(latitude: point.double("latitude"), longitude: point.double("longitude"))
        case "messageLiveLocation":
            kind = .location
            let live = content.object("location")
            let point = live.object("location")
            location = LocationItem(latitude: point.double("latitude"), longitude: point.double("longitude"),
                                    title: "实时位置", isLive: true,
                                    livePeriod: live.int("live_period"),
                                    expiresIn: content.int("expires_in"),
                                    heading: live.int("heading"))
        case "messageVenue":
            kind = .location
            let venue = content.object("venue")
            let point = venue.object("location")
            location = LocationItem(latitude: point.double("latitude"), longitude: point.double("longitude"),
                                    title: venue.string("title"), address: venue.string("address"))
        case "messageContact":
            kind = .contact
            let card = content.object("contact")
            contact = ContactCardItem(firstName: card.string("first_name"), lastName: card.string("last_name"),
                                      phone: card.string("phone_number"), userID: card.int64("user_id"))
        case "messageCall":
            kind = .call
            call = CallItem(isVideo: content.bool("is_video"), duration: content.int("duration"),
                            discardReason: content.object("discard_reason").string("@type"))
        case "messagePoll":
            kind = .poll
            let raw = content.object("poll")
            let type = raw.object("type")
            poll = PollItem(question: raw.object("question").string("text"),
                            options: raw.array("options").compactMap { value in
                                guard let option = value as? [String: Any] else { return nil }
                                return PollOptionItem(text: option.object("text").string("text"),
                                                      voterCount: option.int("voter_count"),
                                                      percentage: option.int("vote_percentage"),
                                                      isChosen: option.bool("is_chosen"),
                                                      isBeingChosen: option.bool("is_being_chosen"))
                            },
                            totalVoters: raw.int("total_voter_count"), isAnonymous: raw.bool("is_anonymous"),
                            allowsMultiple: raw.bool("allows_multiple_answers"),
                            isQuiz: type.string("@type") == "pollTypeQuiz",
                            correctOptions: type.array("correct_option_ids").compactMap { ($0 as? NSNumber)?.intValue },
                            isClosed: raw.bool("is_closed"))
        case "messageGame":
            kind = .game
            let rawGame = content.object("game")
            gameShortName = rawGame.string("short_name")
            game = GameItem(title: rawGame.string("title"), description: rawGame.string("description"),
                            photoFileID: Self.fileID(rawGame.object("photo").object("small")))
            formatted = ["text": rawGame.string("title")]
        case "messageGift":
            kind = .gift
            let rawGift = content.object("gift")
            let sender = party(content.object("sender_id"))
            let receiver = party(content.object("receiver_id"))
            let note = content.object("text").string("text")
            gift = GiftItem(title: rawGift.bool("is_premium") ? "Premium 礼物" : "礼物",
                            sticker: Self.stickerItem(rawGift),
                            starCount: rawGift.int64("star_count"),
                            uniqueNumber: content.int("unique_gift_number"),
                            note: note, isUpgraded: false, isGiftedStars: false,
                            senderUserID: sender.user, senderChatID: sender.chat,
                            receiverUserID: receiver.user, receiverChatID: receiver.chat,
                            receivedGiftID: content.string("received_gift_id"))
            formatted = ["text": note]
        case "messageUpgradedGift":
            kind = .gift
            let rawGift = content.object("gift")
            let sender = party(content.object("sender_id"))
            let receiver = party(content.object("receiver_id"))
            let note = content.object("text").string("text")
            let model = rawGift.object("model").object("sticker")
            let symbol = rawGift.object("symbol").object("sticker")
            let title = rawGift.string("title").isEmpty ? rawGift.string("name") : rawGift.string("title")
            gift = GiftItem(title: title.isEmpty ? "升级礼物" : title,
                            sticker: Self.stickerItem(model.isEmpty ? symbol : model),
                            uniqueNumber: rawGift.int("number"), note: note,
                            isUpgraded: true, isGiftedStars: false,
                            senderUserID: sender.user, senderChatID: sender.chat,
                            receiverUserID: receiver.user, receiverChatID: receiver.chat,
                            receivedGiftID: content.string("received_gift_id"))
            formatted = ["text": note]
        case "messageGiftedStars":
            kind = .gift
            let count = content.int64("star_count")
            gift = GiftItem(title: "Stars", subtitle: "\(count) Stars",
                            sticker: Self.stickerItem(content.object("sticker")),
                            starCount: count, isGiftedStars: true,
                            senderUserID: content.int64("gifter_user_id"),
                            receiverUserID: content.int64("receiver_user_id"))
            formatted = ["text": ""]
        case "messageTonWalletTransfer":
            kind = .gramTransfer
            let transfer = GramTransferItem(content)
            gramTransfer = transfer
            formatted = ["text": transfer.visibleComment ?? ""]
        case "messageGiftedGrams":
            kind = .gift
            let amount = content.int64("gram_amount")
            let label = String(format: "%.2f Gram", Double(amount) / 100)
            gift = GiftItem(title: "Gram", subtitle: label,
                            sticker: Self.stickerItem(content.object("sticker")),
                            isGiftedStars: false,
                            senderUserID: content.int64("gifter_user_id"),
                            receiverUserID: content.int64("receiver_user_id"))
            formatted = ["text": ""]
        case "messageGiveaway", "messageGiveawayWinners":
            kind = .giveaway
            let isWinners = content.string("@type") == "messageGiveawayWinners"
            let parameters = content.object("parameters")
            let prize = content.object("prize")
            var item = GiveawayItem()
            item.style = isWinners ? .winners : .active
            item.winnerCount = content.int("winner_count")
            item.prizeDescription = isWinners ? content.string("prize_description") : parameters.string("prize_description")
            item.onlyNewMembers = isWinners ? content.bool("only_new_members") : parameters.bool("only_new_members")
            item.selectionDate = Self.date(isWinners ? content.int("actual_winners_selection_date")
                                                     : parameters.int("winners_selection_date"))
            item.sticker = Self.stickerItem(content.object("sticker"))
            item.winnerUserIDs = content.array("winner_user_ids").compactMap { ($0 as? NSNumber)?.int64Value }
            item.additionalChatCount = content.int("additional_chat_count")
            item.wasRefunded = content.bool("was_refunded")
            item.unclaimedCount = content.int("unclaimed_prize_count")
            if prize.string("@type") == "giveawayPrizeStars" { item.starCount = prize.int64("star_count") }
            if prize.string("@type") == "giveawayPrizePremium" { item.premiumMonths = prize.int("month_count") }
            giveaway = item
            formatted = ["text": ""]
        case "messageGiveawayCompleted":
            kind = .giveaway
            var item = GiveawayItem(style: .completed)
            item.winnerCount = content.int("winner_count")
            item.unclaimedCount = content.int("unclaimed_prize_count")
            item.isStarGiveaway = content.bool("is_star_giveaway")
            giveaway = item
            formatted = ["text": ""]
        case "messageGiveawayCreated":
            kind = .giveaway
            giveaway = GiveawayItem(style: .created, starCount: content.int64("star_count"))
            formatted = ["text": ""]
        case "messageGiveawayPrizeStars":
            kind = .giveaway
            var item = GiveawayItem(style: .prize)
            item.starCount = content.int64("star_count")
            item.sticker = Self.stickerItem(content.object("sticker"))
            item.unclaimedCount = content.bool("is_unclaimed") ? 1 : 0
            item.isStarGiveaway = true
            giveaway = item
            formatted = ["text": ""]
        case "messageChecklist":
            kind = .checklist
            let list = content.object("list")
            let tasks = list.array("tasks").compactMap { value -> ChecklistTaskItem? in
                guard let task = value as? [String: Any] else { return nil }
                let completedBy = task.object("completed_by")
                let completed = party(completedBy)
                let completionDate = task.int("completion_date")
                return ChecklistTaskItem(id: task.int("id"),
                                         text: task.object("text").string("text"),
                                         isCompleted: completionDate > 0,
                                         completedByUserID: completed.user,
                                         completedByChatID: completed.chat,
                                         completionDate: Self.date(completionDate))
            }
            checklist = ChecklistItem(title: list.object("title").string("text"), tasks: tasks,
                                      canMarkTasks: list.bool("can_mark_tasks_as_done"),
                                      canAddTasks: list.bool("can_add_tasks"))
            formatted = ["text": checklist?.title ?? ""]
        case "messagePaidMedia":
            kind = .paidMedia
            var thumbnails: [PaidMediaThumbnail] = []
            for value in content.array("media") {
                guard let media = value as? [String: Any] else { continue }
                switch media.string("@type") {
                case "paidMediaPhoto":
                    let files = Self.photoFiles(media.object("photo"))
                    let selected = files.preview ?? files.full
                    thumbnails.append(PaidMediaThumbnail(fileID: selected.flatMap(Self.fileID),
                                                         path: selected.flatMap(Self.completedPath),
                                                         mediaFileID: files.full.flatMap(Self.fileID),
                                                         mediaPath: files.full.flatMap(Self.completedPath),
                                                         width: files.width, height: files.height))
                case "paidMediaVideo":
                    let files = Self.photoFiles(media.object("cover"))
                    let selected = files.preview ?? files.full
                    let video = media.object("video")
                    thumbnails.append(PaidMediaThumbnail(fileID: selected.flatMap(Self.fileID),
                                                         path: selected.flatMap(Self.completedPath),
                                                         mediaFileID: Self.fileID(video.object("video")),
                                                         mediaPath: Self.completedPath(video.object("video")),
                                                         width: video.int("width"), height: video.int("height"),
                                                         duration: video.int("duration"), isVideo: true))
                case "paidMediaPreview":
                    let duration = media.int("duration")
                    thumbnails.append(PaidMediaThumbnail(
                        miniThumbnail: Self.bytes(media.object("minithumbnail").string("data")),
                        width: media.int("width"), height: media.int("height"),
                        duration: duration, isVideo: duration > 0, isPreview: true))
                default:
                    break
                }
            }
            paidMedia = PaidMediaContent(starCount: content.int64("star_count"),
                                         caption: content.object("caption").string("text"),
                                         thumbnails: thumbnails)
            formatted = content.object("caption")
        case "messageGroupCall":
            kind = .groupCall
            let senders = content.array("other_participant_ids").compactMap { $0 as? [String: Any] }
            groupCall = GroupCallMessageItem(
                isActive: content.bool("is_active"), wasMissed: content.bool("was_missed"),
                isVideo: content.bool("is_video"), duration: content.int("duration"),
                participantUserIDs: senders.filter { $0.string("@type") == "messageSenderUser" }
                    .map { $0.int64("user_id") },
                participantChatIDs: senders.filter { $0.string("@type") == "messageSenderChat" }
                    .map { $0.int64("chat_id") })
            formatted = ["text": ""]
        case "messageInvoice":
            kind = .other
            formatted = ["text": "[账单] " + content.object("product_info").string("title")]
        case "messageStory":
            kind = .other
            formatted = ["text": "[动态]"]
        case "messageExpiredPhoto": kind = .other; formatted = ["text": "[图片已过期]"]
        case "messageExpiredVideo": kind = .other; formatted = ["text": "[视频已过期]"]
        case "messageExpiredVoiceNote": kind = .other; formatted = ["text": "[语音已过期]"]
        case "messageExpiredVideoNote": kind = .other; formatted = ["text": "[视频消息已过期]"]
        case "messageUnsupported": kind = .other; formatted = ["text": "当前版本暂不支持查看此消息"]
        case "messageUnpaidMessagesAllowedByLink":
            // 对方通过其免付费链接发起了会话；serviceText 回退到 message.text 展示。
            kind = .service
            formatted = ["text": "对方通过链接允许你免费发送消息"]
        default:
            if let action = Self.serviceAction(content) {
                kind = .service
                service = action
            } else {
                kind = .other
                formatted = ["text": "[消息]"]
            }
        }
        text = formatted.string("text")
        entities = formatted.array("entities").compactMap { value in
            guard let entity = value as? [String: Any] else { return nil }
            let type = entity.object("type")
            return MessageEntity(offset: entity.int("offset"), length: entity.int("length"),
                                 type: type.string("@type"), value: type.string("url"),
                                 typeData: try? JSONSerialization.data(withJSONObject: type, options: .sortedKeys))
        }
        fileID = Self.fileID(file)
        filePath = Self.completedPath(file)
        fileSize = max(file.int64("size"), file.int64("expected_size"))
        thumbnailFileID = Self.fileID(preview)
        thumbnailPath = Self.completedPath(preview)
    }

    private mutating func fillSpeech(_ result: [String: Any]) {
        switch result.string("@type") {
        case "speechRecognitionResultText": speechText = result.string("text")
        case "speechRecognitionResultPending": speechText = result.string("partial_text"); speechPending = true
        case "speechRecognitionResultError": speechText = "无法识别"
        default: break
        }
    }

    private mutating func fillVisual(_ media: [String: Any]) {
        duration = media.int("duration")
        width = media.int("width"); height = media.int("height")
        miniThumbnail = Self.bytes(media.object("minithumbnail").string("data"))
    }

    private static func serviceAction(_ content: [String: Any]) -> ServiceAction? {
        switch content.string("@type") {
        case "messageChatAddMembers":
            return .addMembers(content.array("member_user_ids").compactMap { ($0 as? NSNumber)?.int64Value })
        case "messageChatJoinByLink": return .joinByLink
        case "messageChatJoinByRequest": return .joinByRequest
        case "messageChatDeleteMember": return .deleteMember(content.int64("user_id"))
        case "messageChatChangeTitle": return .changeTitle(content.string("title"))
        case "messageChatChangePhoto": return .changePhoto
        case "messageChatDeletePhoto": return .deletePhoto
        case "messageBasicGroupChatCreate": return .basicGroupCreate(content.string("title"))
        case "messageSupergroupChatCreate": return .supergroupCreate(content.string("title"))
        case "messagePinMessage": return .pin(content.int64("message_id"))
        case "messageScreenshotTaken": return .screenshot
        case "messageChatSetMessageAutoDeleteTime": return .autoDelete(content.int("message_auto_delete_time"))
        case "messageCustomServiceAction": return .custom(content.string("text"))
        case "messageContactRegistered": return .contactRegistered
        case "messageVideoChatStarted": return .videoChatStarted
        case "messageVideoChatEnded": return .videoChatEnded(content.int("duration"))
        case "messageVideoChatScheduled": return .videoChatScheduled
        case "messageForumTopicCreated": return .topicCreated(content.string("name"))
        case "messageChatUpgradeTo", "messageChatUpgradeFrom": return .migrated
        case "messageChatSetTheme": return .other("更换了聊天主题")
        case "messageChatSetBackground": return .other("更换了聊天背景")
        case "messageChatBoost": return .other("助力了该群组")
        case "messageGiftedPremium": return .notice("收到 Premium 礼物")
        case "messagePremiumGiftCode": return .notice("收到 Premium 礼物码")
        case "messageChecklistTasksDone": return .notice("清单任务已更新")
        case "messageChecklistTasksAdded": return .notice("清单添加了新任务")
        case "messageSuggestedPostApproved": return .notice("付费投稿已同意")
        case "messageSuggestedPostDeclined": return .notice("付费投稿已拒绝")
        case "messageSuggestedPostApprovalFailed": return .notice("付费投稿未能发布")
        case "messageSuggestedPostPaid": return .notice("付费投稿已付款")
        case "messageSuggestedPostRefunded": return .notice("付费投稿已退款")
        case "messageUpgradedGiftPurchaseOffer", "messageUpgradedGiftPurchaseOfferRejected":
            return .notice("收到礼物报价")
        case "messagePaymentSuccessful": return .notice("付款成功")
        case "messageBotWriteAccessAllowed": return .notice("你允许了该机器人向你发送消息")
        case "messageProximityAlertTriggered": return .notice("[位置提醒]")
        case "messageGameScore": return .notice("[游戏得分] \(content.int("score"))")
        default: return nil
        }
    }

    /// Lottie/WebM/WebP sticker attached to gifts and giveaways (TDLib `sticker`).
    static func stickerItem(_ raw: [String: Any]) -> StickerItem? {
        let file = raw.object("sticker")
        guard let id = fileID(file) else { return nil }
        let thumbnail = raw.object("thumbnail").object("file")
        return StickerItem(id: id, emoji: raw.string("emoji"), path: completedPath(file),
                           format: StickerFormat(tdlibType: raw.object("format").string("@type")),
                           thumbnailFileID: fileID(thumbnail), thumbnailPath: completedPath(thumbnail))
    }

    /// Photo representations: Telegram shows a bubble-fitting size first and the largest in the gallery.
    static func photoFiles(_ photo: [String: Any]) -> (preview: [String: Any]?, full: [String: Any]?, width: Int, height: Int) {
        let sizes = photo.array("sizes").compactMap { $0 as? [String: Any] }
            .sorted { $0.int("width") * $0.int("height") < $1.int("width") * $1.int("height") }
        guard let largest = sizes.last else { return (nil, nil, 0, 0) }
        let bubble = sizes.first { max($0.int("width"), $0.int("height")) >= 640 } ?? largest
        let previewFile = bubble.object("photo")
        let fullFile = largest.object("photo")
        return (fileID(previewFile) == fileID(fullFile) ? nil : previewFile, fullFile,
                largest.int("width"), largest.int("height"))
    }

    private static func linkPreviewPhoto(_ type: [String: Any]) -> [String: Any] {
        if !type.object("photo").isEmpty { return type.object("photo") }
        if !type.object("thumbnail").isEmpty { return type.object("thumbnail") }
        if !type.object("cover").isEmpty { return type.object("cover") }
        return [:]
    }

    /// Only raster thumbnails can be shown with UIImage; mpeg4/tgs/webm previews fall back to the minithumbnail.
    private static func rasterThumbnail(_ thumbnail: [String: Any]) -> [String: Any] {
        switch thumbnail.object("format").string("@type") {
        case "thumbnailFormatJpeg", "thumbnailFormatPng", "thumbnailFormatWebp", "thumbnailFormatGif":
            return thumbnail.object("file")
        default: return [:]
        }
    }

    static func fileID(_ file: [String: Any]) -> Int64? {
        let id = file.int64("id")
        return id > 0 ? id : nil
    }

    static func completedPath(_ file: [String: Any]) -> String? {
        let local = file.object("local")
        let path = local.string("path")
        return local.bool("is_downloading_completed") && !path.isEmpty ? path : nil
    }

    static func bytes(_ base64: String) -> Data? {
        base64.isEmpty ? nil : Data(base64Encoded: base64)
    }
}

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String { self[key] as? String ?? "" }
    func int(_ key: String) -> Int { (self[key] as? NSNumber)?.intValue ?? 0 }
    func int64(_ key: String) -> Int64 {
        if let number = self[key] as? NSNumber { return number.int64Value }
        if let string = self[key] as? String { return Int64(string) ?? 0 }
        return 0
    }
    func double(_ key: String) -> Double { (self[key] as? NSNumber)?.doubleValue ?? 0 }
    func bool(_ key: String) -> Bool { self[key] as? Bool ?? false }
    func object(_ key: String) -> [String: Any] { self[key] as? [String: Any] ?? [:] }
    func array(_ key: String) -> [Any] { self[key] as? [Any] ?? [] }
}


/// Telegram's default media auto-download presets (TelegramUIPreferences MediaAutoDownloadSettings.defaultSettings):
/// cellular uses "medium" (video 2.5 MB, file 1 MB), Wi-Fi uses "high" (video 10 MB, file 3 MB). Photos always download.
final class AutoDownloadPolicy {
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var expensive = true

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.lock()
            self.expensive = path.isExpensive || path.usesInterfaceType(.cellular)
            self.lock.unlock()
        }
        monitor.start(queue: DispatchQueue(label: "wegram.autodownload"))
    }

    deinit { monitor.cancel() }

    func allows(_ message: MessageItem) -> Bool {
        lock.lock(); let cellular = expensive; lock.unlock()
        let mb: Int64 = 1024 * 1024
        let size = message.fileSize
        switch message.kind {
        case .sticker, .voice:
            return true
        case .photo:
            // The bubble shows the preview representation; the full size waits for the gallery
            // unless the photo has only one representation.
            return message.thumbnailFileID == nil
        case .video, .animation, .videoNote:
            return size > 0 && size <= (cellular ? Int64(2.5 * Double(mb)) : 10 * mb)
        case .audio, .document:
            return size > 0 && size <= (cellular ? 1 * mb : 3 * mb)
        default:
            return false
        }
    }
}
