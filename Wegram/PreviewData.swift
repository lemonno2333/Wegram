#if DEBUG
import UIKit
import UserNotifications
import AVFoundation
import OpusBinding

/// Debug-only synthetic TDLib session. Launch with `-WegramPreview` (and optionally
/// `-WegramPreviewChat group|private`, `-WegramPreviewGallery`) to check layouts without an account.
/// The events go through TelegramStore.handle, so parsing and view code are the real ones.
@MainActor
enum PreviewData {
    nonisolated static let me: Int64 = 1000, alice: Int64 = 1001, bob: Int64 = 1002
    /// Applicants shown on the 入群申请 preview page.
    static let carol: Int64 = 1004, dave: Int64 = 1005
    /// An inline-capable bot used by the `-WegramPreviewInline` flow.
    static let gifBot: Int64 = 2001
    static let privateChat: Int64 = 1001, groupChat: Int64 = -100_123, channelChat: Int64 = -100_456
    /// A public supergroup the preview user hasn't joined; `-WegramPreviewChat join` opens it.
    static let joinChat: Int64 = -100_999
    /// The Saved Messages (收藏) chat; its id is the current user's id.
    static let savedChat: Int64 = me
    nonisolated static let forumChat: Int64 = -100_789
    static let directChat: Int64 = -100_790
    static let directTopicID: Int64 = 5_000_000_001
    /// The pinned channel post used by the thread / message-statistics previews.
    static let channelPostID: Int64 = 1_048_577
    static let secretChat: Int64 = 1_003
    /// Telegram's official service account; used to check 伪装模式 avatar/title replacement.
    static let officialChat: Int64 = 777_000
    static var forumTopicID: Int32 = 7
    static var galleryMessageID: Int64?
    static var threadMessageID: Int64?
    /// One-shot guards: every ChatView runs the preview hooks, but the staged forward
    /// must be prepared (and its preview opened) exactly once per launch.
    static var forwardStaged = false
    static var forwardPreviewOpened = false
    private static var richGiftID: Int64?
    private static var richGiveawayID: Int64?
    private static var richChecklistID: Int64?
    private static var richFactCheckID: Int64?
    /// A settings page to present directly (e.g. "-WegramPreviewPage storage").
    static var previewPage: String?
    static var storyPhotoURL: URL?
    static var composerPhotos: [URL] = []
    /// Member tags for the preview group; setChatMemberTag mutates them so the editor round-trips.
    private static var previewTags: [Int64: String] = [alice: "技术组", bob: "摸鱼达人"]
    /// Synthetic effects served by getMessageEffect when `-WegramPreviewEffects` is set.
    private static let effectFixtures: [(id: Int64, emoji: String, premium: Bool)] = [
        (701, "🎉", false), (702, "❤️", false), (703, "🔥", false), (704, "⭐", true),
        (705, "🎂", false), (706, "🚀", false), (707, "🍀", false), (708, "🎊", false)]

    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-WegramPreview") }

    static func load(into store: TelegramStore) {
        store.usesSeparateSendButton = ProcessInfo.processInfo.arguments.contains("-WegramPreviewSeparateSendButton")
        let photoA = writeImage(color: .systemTeal, size: CGSize(width: 1280, height: 960), label: "A")
        storyPhotoURL = URL(fileURLWithPath: photoA)
        let photoB = writeImage(color: .systemOrange, size: CGSize(width: 960, height: 1280), label: "B")
        composerPhotos = [URL(fileURLWithPath: photoA), URL(fileURLWithPath: photoB)]
        let photoC = writeImage(color: .systemPurple, size: CGSize(width: 1280, height: 720), label: "C")
        let animatedAvatar = writeAnimatedAvatar()
        let voice = writeVoice()
        let now = Int(Date().timeIntervalSince1970)
        // "-WegramPreviewEmojiStatus" makes the preview account Premium with a status set, so
        // the Me-page badge and the picker grid can be checked without an account.
        let emojiStatusPreview = ProcessInfo.processInfo.arguments.contains("-WegramPreviewEmojiStatus")
        var events: [[String: Any]] = [
            ["@type": "user", "@extra": "me", "id": me, "first_name": "我", "last_name": "", "phone_number": "8613800000000",
             "is_premium": emojiStatusPreview,
             "emoji_status": emojiStatusPreview ? emojiStatus(9001) : NSNull()],
            user(alice, "Alice", status: ["@type": "userStatusOnline", "expires": now + 3_600]),
            user(bob, "Bob", status: ["@type": "userStatusOffline", "was_online": now - 7_200]),
            user(officialChat, "Telegram"),
            user(carol, "Carol", status: ["@type": "userStatusRecently"]),
            user(dave, "Dave", status: ["@type": "userStatusLastWeek"]),
            ["@type": "user", "@extra": "bot", "id": gifBot, "first_name": "GIF Bot", "last_name": "",
             "usernames": ["active_usernames": ["gifbot"]],
             "phone_number": "", "is_contact": false,
             "type": ["@type": "userTypeBot", "can_be_edited": false, "can_join_groups": true,
                      "can_read_all_group_messages": false, "has_main_web_app": false,
                      "has_topics": false, "allows_users_to_create_topics": false, "can_manage_bots": false,
                      "is_inline": true, "inline_query_placeholder": "搜索 GIF", "supports_guest_queries": false,
                      "is_guard": false, "need_location": false, "can_connect_to_business": false,
                      "can_be_added_to_attachment_menu": true, "active_user_count": 0]],
            ["@type": "updateSupergroup", "supergroup": ["id": 123, "member_count": 28]],
            ["@type": "updateNewChat", "chat": chat(privateChat, "Alice", type: ["@type": "chatTypePrivate", "user_id": alice],
                                                     order: 9_000, unread: 0, scheduled: true)],
            ["@type": "updateNewChat", "chat": chat(groupChat, "Wegram 测试群", type: ["@type": "chatTypeSupergroup", "supergroup_id": 123, "is_channel": false],
                                                     order: 9_500, unread: 3, mentions: 1, pendingJoinRequests: 2,
                                                     reactions: 1, pollVotes: 1,
                                                     status: ["@type": "chatMemberStatusCreator", "is_anonymous": false, "is_member": true])],
            ["@type": "updateSupergroup", "supergroup": ["id": 999, "member_count": 3_421,
                                                         "usernames": ["active_usernames": ["wegram_public"]],
                                                         "join_by_request": false, "is_channel": false,
                                                         "has_linked_chat": false,
                                                         "status": ["@type": "chatMemberStatusLeft"]]],
            ["@type": "updateNewChat", "chat": chat(joinChat, "Wegram 公开群", type: ["@type": "chatTypeSupergroup", "supergroup_id": 999, "is_channel": false],
                                                     order: 0, unread: 0,
                                                     status: ["@type": "chatMemberStatusLeft"])],
            ["@type": "updateNewChat", "chat": chat(channelChat, "Wegram 频道", type: ["@type": "chatTypeSupergroup", "supergroup_id": 456, "is_channel": true],
                                                     order: 9_200, unread: 0)],
            ["@type": "updateNewChat", "chat": forumChat(forumChat, "Wegram 论坛", supergroup: 789, order: 9_300)],
            ["@type": "updateNewChat", "chat": chat(secretChat, "Alice", type: ["@type": "chatTypeSecret", "secret_chat_id": 42, "user_id": alice],
                                                     order: 9_400, unread: 0, autoDelete: 3_600)],
            ["@type": "updateNewChat", "chat": chat(savedChat, "我的收藏", type: ["@type": "chatTypePrivate", "user_id": me],
                                                     order: 8_900, unread: 0)],
            ["@type": "updateNewChat", "chat": chat(officialChat, "Telegram", type: ["@type": "chatTypePrivate", "user_id": officialChat],
                                                     order: 8_800, unread: 0)],
            ["@type": "updateChatActiveStories", "active_stories": ["@type": "chatActiveStories",
                "chat_id": bob, "list": ["@type": "storyListMain"], "order": 9_900, "can_be_archived": true,
                "max_read_story_id": 0,
                "stories": [["@type": "storyInfo", "story_id": 1, "date": now - 5_400,
                             "is_for_close_friends": false, "is_live": false],
                            ["@type": "storyInfo", "story_id": 2, "date": now - 1_800,
                             "is_for_close_friends": false, "is_live": false]]]],
            ["@type": "updateChatActiveStories", "active_stories": ["@type": "chatActiveStories",
                "chat_id": me, "list": ["@type": "storyListMain"], "order": 9_800, "can_be_archived": false,
                "max_read_story_id": 5,
                "stories": [["@type": "storyInfo", "story_id": 5, "date": now - 7_200,
                             "is_for_close_friends": false, "is_live": false]]]],
            ["@type": "updateUnreadMessageCount", "chat_list": ["@type": "chatListMain"], "unread_count": 3, "unread_unmuted_count": 3],
            ["@type": "updateChatFolders",
             "chat_folders": [["@type": "chatFolderInfo", "id": 1,
                               "name": ["text": ["text": "工作"]],
                               "icon": ["name": "Work"], "color_id": 0,
                               "is_shareable": false, "has_my_invite_links": false]],
             "main_chat_list_position": 0, "are_tags_enabled": false],
            ["@type": "updateUnreadChatCount", "chat_list": ["@type": "chatListFolder", "chat_folder_id": 1],
             "unread_count": 3, "unread_unmuted_count": 3],
        ]
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewContactIndex") {
            for (index, letter) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated() {
                for number in 1...3 {
                    events.append(user(Int64(90_000 + index * 10 + number), "\(letter) 联系人 \(number)"))
                }
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewLongChatList") {
            let count = ProcessInfo.processInfo.arguments.contains("-WegramPreviewStress") ? 1500 : 30
            for index in 1...count {
                let chatID = Int64(80_000 + index)
                events.append(["@type": "updateNewChat", "chat": chat(
                    chatID, "滚动测试会话 \(index)",
                    type: ["@type": "chatTypePrivate", "user_id": chatID],
                    order: Int64(8_000 - index), unread: 0)])
            }
        }
        let previewFolders: [(Int32, String)] = ProcessInfo.processInfo.arguments.contains("-WegramPreviewNoFolders") ? [] : ProcessInfo.processInfo.arguments.contains("-WegramPreviewFolders")
            ? [(7, "工作"), (2, "家人"), (19, "朋友"), (4, "频道"), (11, "兴趣")]
            : [(1, "工作")]
        events.removeAll { $0.string("@type") == "updateChatFolders" }
        events.append(["@type": "updateChatFolders", "main_chat_list_position": ProcessInfo.processInfo.arguments.contains("-WegramPreviewFolderMainMiddle") ? 2 : 0,
                       "chat_folders": previewFolders.map { id, title in
                           ["@type": "chatFolderInfo", "id": id, "name": ["text": ["text": title]]]
                       }])
        var id: Int64 = 1 << 20
        func next() -> Int64 { id += 1 << 20; return id }
        var last: [Int64: [String: Any]] = [:]
        func add(_ chatID: Int64, _ sender: Int64, _ date: Int, _ content: [String: Any], extra: [String: Any] = [:]) {
            var message = self.message(next(), chatID: chatID, sender: sender, date: date, content: content)
            message.merge(extra) { _, new in new }
            events.append(["@type": "updateNewMessage", "message": message])
            last[chatID] = message
        }
        if UserDefaults.standard.string(forKey: "WegramPreviewChat") == "bot" {
            events.append(["@type": "updateNewChat", "chat": chat(gifBot, "GIF Bot",
                           type: ["@type": "chatTypePrivate", "user_id": gifBot], order: 9_000, unread: 0)])
            add(gifBot, gifBot, now, text("你好，我是 GIF 机器人。"))
        }
        let day = now - 3_600 * 26
        add(groupChat, alice, day, ["@type": "messageChatAddMembers", "member_user_ids": [bob]])
        add(groupChat, bob, day + 60, text("大家好，这是 Telegram 群组，界面按微信布局显示。"))
        let greetingID = id
        add(groupChat, bob, day + 70, text("第二条：同一个人连续发送"))
        add(groupChat, bob, day + 80, text("第三条"))
        add(groupChat, me, day + 120, text("收到 👍"))
        add(joinChat, alice, now - 600, text("欢迎来到 Wegram 公开群，加入后即可参与讨论。"))
        add(joinChat, bob, now - 300, text("这里也会显示未加入时的历史消息。"))
        add(groupChat, alice, now - 3_000, photo(photoA, width: 1280, height: 960, caption: ""), extra: ["media_album_id": 77])
        add(groupChat, alice, now - 2_999, photo(photoB, width: 960, height: 1280, caption: ""), extra: ["media_album_id": 77])
        add(groupChat, alice, now - 2_998, photo(photoC, width: 1280, height: 720, caption: "周末的照片，左右滑动查看"), extra: ["media_album_id": 77])
        let photoID = id
        add(groupChat, bob, now - 2_000, voiceNote(voice, duration: 4, listened: false))
        add(groupChat, bob, now - 1_990, ["@type": "messageVenue", "venue": ["title": "上海虹桥站", "address": "上海市闵行区申贵路 1500 号",
                                                                          "location": ["latitude": 31.194, "longitude": 121.320]]])
        add(groupChat, alice, now - 1_500, text("https://telegram.org 有新版本说明"),
            extra: ["content": ["@type": "messageText", "text": ["text": "https://telegram.org 有新版本说明",
                                                                   "entities": [["offset": 0, "length": 20, "type": ["@type": "textEntityTypeUrl"]]]],
                                "link_preview": ["url": "https://telegram.org", "site_name": "Telegram", "title": "Telegram Messenger",
                                                 "description": ["text": "A new era of messaging."], "type": ["@type": "linkPreviewTypeArticle"]]]])
        add(groupChat, me, now - 1_200, text("这条是引用回复"),
            extra: ["reply_to": ["@type": "messageReplyToMessage", "chat_id": groupChat, "message_id": greetingID,
                                 "quote": ["text": ["text": "大家好"]]],
                    "unread_reactions": [["@type": "unreadReaction", "type": ["@type": "reactionTypeEmoji", "emoji": "❤️"],
                                          "sender_id": ["@type": "messageSenderUser", "user_id": alice], "is_big": false],
                                         ["@type": "unreadReaction", "type": ["@type": "reactionTypeEmoji", "emoji": "👍"],
                                          "sender_id": ["@type": "messageSenderUser", "user_id": bob], "is_big": false]]])
        add(groupChat, bob, now - 900, ["@type": "messagePoll", "poll": [
            "question": ["text": "下次聚会去哪里？"], "total_voter_count": 5, "is_anonymous": true, "allows_multiple_answers": false,
            "type": ["@type": "pollTypeRegular"], "is_closed": false,
            "options": [option("火锅", 3, 60), option("烧烤", 2, 40)]]])
        add(groupChat, bob, now - 180, ["@type": "messageGift",
            "gift": ["@type": "gift", "id": 801, "publisher_chat_id": 0, "star_count": 50,
                     "sticker": sticker(photoA, emoji: "🎁")],
            "sender_id": ["@type": "messageSenderUser", "user_id": bob],
            "receiver_id": ["@type": "messageSenderUser", "user_id": me],
            "text": ["text": "生日快乐！"], "unique_gift_number": 1234])
        Self.richGiftID = id
        add(groupChat, alice, now - 190, ["@type": "messageUpgradedGift",
            "gift": ["@type": "upgradedGift", "id": 802, "title": "星光玫瑰", "name": "星光玫瑰", "number": 88,
                     "model": ["@type": "upgradedGiftModel", "name": "星光玫瑰", "sticker": sticker(photoB, emoji: "🌹")],
                     "symbol": ["@type": "upgradedGiftSymbol", "name": "星", "sticker": sticker(photoC, emoji: "✨")]],
            "sender_id": ["@type": "messageSenderUser", "user_id": alice],
            "receiver_id": ["@type": "messageSenderUser", "user_id": me],
            "text": ["text": "收藏级礼物"]])
        add(groupChat, bob, now - 200, ["@type": "messageGiftedStars",
            "gifter_user_id": bob, "receiver_user_id": me, "currency": "USD", "amount": 0,
            "cryptocurrency": "", "cryptocurrency_amount": 0, "star_count": 150,
            "transaction_id": "", "sticker": sticker(photoA, emoji: "⭐")])
        add(groupChat, alice, now - 210, ["@type": "messageGiveaway",
            "parameters": ["@type": "giveawayParameters", "boosted_chat_id": groupChat, "additional_chat_ids": [],
                           "winners_selection_date": now + 86_400, "only_new_members": true,
                           "has_public_winners": true, "country_codes": [], "prize_description": "三个月 Premium"],
            "winner_count": 3, "prize": ["@type": "giveawayPrizePremium", "month_count": 3],
            "sticker": sticker(photoB, emoji: "🎉")])
        Self.richGiveawayID = id
        add(groupChat, bob, now - 220, ["@type": "messageGiveawayWinners",
            "boosted_chat_id": groupChat, "giveaway_message_id": 42, "additional_chat_count": 2,
            "actual_winners_selection_date": now - 600, "only_new_members": false, "was_refunded": false,
            "prize": ["@type": "giveawayPrizeStars", "star_count": 500], "prize_description": "",
            "winner_count": 3, "winner_user_ids": [alice, bob, carol], "unclaimed_prize_count": 1,
            "sticker": sticker(photoC, emoji: "🎁")])
        add(groupChat, alice, now - 230, ["@type": "messageGiveawayCompleted",
            "giveaway_message_id": 42, "winner_count": 3, "is_star_giveaway": true, "unclaimed_prize_count": 0])
        add(groupChat, me, now - 240, ["@type": "messageGiveawayPrizeStars", "star_count": 500,
            "transaction_id": "", "boosted_chat_id": groupChat, "giveaway_message_id": 42,
            "is_unclaimed": false, "sticker": sticker(photoA, emoji: "⭐")])
        add(groupChat, alice, now - 250, ["@type": "messageChecklist", "list": ["@type": "checklist",
            "title": ["text": "周末露营准备"],
            "tasks": [["@type": "checklistTask", "id": 1, "text": ["text": "预订营地"],
                       "completed_by": ["@type": "messageSenderUser", "user_id": bob], "completion_date": now - 800],
                      ["@type": "checklistTask", "id": 2, "text": ["text": "采购食材"],
                       "completed_by": ["@type": "messageSenderUser", "user_id": 0], "completion_date": 0],
                      ["@type": "checklistTask", "id": 3, "text": ["text": "检查帐篷和睡袋"],
                       "completed_by": ["@type": "messageSenderUser", "user_id": 0], "completion_date": 0]],
            "others_can_add_tasks": false, "can_add_tasks": true,
            "others_can_mark_tasks_as_done": true, "can_mark_tasks_as_done": true]])
        Self.richChecklistID = id
        add(groupChat, bob, now - 260, ["@type": "messagePaidMedia", "star_count": 25,
            "show_caption_above_media": false, "caption": ["text": "解锁查看后台花絮"],
            "media": [["@type": "paidMediaPhoto", "video": NSNull(),
                       "photo": ["sizes": [["type": "y", "width": 1280, "height": 960,
                                            "photo": file(path: photoA, size: 300_000)]]]]]])
        add(groupChat, alice, now - 270, ["@type": "messagePaidMedia", "star_count": 100,
            "show_caption_above_media": false, "caption": ["text": "完整版视频"],
            "media": [["@type": "paidMediaPreview", "width": 1280, "height": 720, "duration": 95,
                       "minithumbnail": NSNull()]]])
        add(groupChat, bob, now - 280, ["@type": "messageGroupCall", "unique_id": 9_001,
            "is_active": true, "was_missed": false, "is_video": true, "duration": 0,
            "other_participant_ids": [["@type": "messageSenderUser", "user_id": alice],
                                      ["@type": "messageSenderUser", "user_id": bob]]])
        add(groupChat, alice, now - 290, text("这条消息附有事实核查。"),
            extra: ["fact_check": ["text": ["text": "该说法已被多家事实核查机构确认为不实信息，请以官方信息为准。"],
                                   "country_code": "CN"]])
        Self.richFactCheckID = id
        add(groupChat, alice, now - 295, text("@我 记得带相机"), extra: ["contains_unread_mention": true])
        add(groupChat, alice, now - 300, text("转发一条频道消息"),
            extra: ["forward_info": ["origin": ["@type": "messageOriginHiddenUser", "sender_name": "Telegram News"], "date": now - 9_000]])

        add(secretChat, alice, now - 7_300, text("这是端到端加密的秘密聊天。"))
        add(secretChat, me, now - 7_250, text("收到，只有我们两个人能看到。"))
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewSafety") {
            add(secretChat, alice, now - 35, text("这条消息会在倒计时结束后自动消失。"),
                extra: ["self_destruct_type": ["@type": "messageSelfDestructTypeTimer",
                                               "self_destruct_time": 60],
                        "self_destruct_in": 55.0])
            add(secretChat, me, now - 20, text("这条消息阅后即焚。"),
                extra: ["self_destruct_type": ["@type": "messageSelfDestructTypeImmediately"]])
            add(secretChat, alice, now - 5, text("这条消息附有版权限制说明。"),
                extra: ["restriction_info": ["@type": "restrictionInfo",
                                             "restriction_reason": "该内容因版权方要求受到限制，无法显示完整媒体。",
                                             "has_sensitive_content": false]])
        }
        add(officialChat, officialChat, now - 7_260, text("欢迎使用 Telegram。"))
        add(privateChat, alice, now - 7_200, text("在吗？"))
        add(privateChat, me, now - 7_100, text("在的，什么事？"))
        add(privateChat, alice, now - 7_000, ["@type": "messageContact", "contact": ["first_name": "Bob", "last_name": "", "phone_number": "+86 138 0000 0002", "user_id": bob]])
        add(privateChat, me, now - 6_000, ["@type": "messageCall", "is_video": false, "duration": 125, "discard_reason": ["@type": "callDiscardReasonHungUp"]])
        add(privateChat, alice, now - 5_900, ["@type": "messageCall", "is_video": true, "duration": 0, "discard_reason": ["@type": "callDiscardReasonMissed"]])
        add(privateChat, alice, now - 100, voiceNote(voice, duration: 4, listened: true, speech: "这是一条转文字的语音"))
        add(privateChat, me, now - 60, ["@type": "messageDocument", "document": ["file_name": "季度报告.pdf", "mime_type": "application/pdf",
                                                                               "document": file(id: 9_001, path: nil, size: 2_450_000)]],
            extra: ["sending_state": ["@type": "messageSendingStateFailed", "can_retry": true]])
        let inlineButton: (String, [String: Any]) -> [String: Any] = { text, type in
            ["text": text, "icon_custom_emoji_id": 0, "style": ["@type": "buttonStyleDefault"], "type": type]
        }
        add(privateChat, alice, now - 40, ["@type": "messageGame", "game": [
            "id": 7, "short_name": "wegame", "title": "Wegram 小游戏",
            "text": ["text": "来玩一局"], "description": "测试游戏",
            "photo": ["@type": "photo", "has_sticker": false,
                      "small": file(id: 9_100, path: nil, size: 0),
                      "big": file(id: 9_100, path: nil, size: 0)],
            "animation": ["@type": "animation", "duration": 0, "width": 0, "height": 0, "file_name": "",
                          "mime_type": "image/gif", "has_sticker": false,
                          "animation": file(id: 9_101, path: nil, size: 0),
                          "thumbnail": ["@type": "thumbnail", "format": ["@type": "thumbnailFormatJpeg"],
                                        "width": 0, "height": 0, "file": file(id: 9_102, path: nil, size: 0)]]]],
            extra: ["reply_markup": ["@type": "replyMarkupInlineKeyboard", "force_reply": false, "rows": [
                [inlineButton("开始游戏", ["@type": "inlineKeyboardButtonTypeCallbackGame"])],
            ]]])
        add(privateChat, alice, now - 30, text("请选择操作："),
            extra: ["reply_markup": ["@type": "replyMarkupInlineKeyboard", "force_reply": false, "rows": [
                [inlineButton("确认", ["@type": "inlineKeyboardButtonTypeCallback",
                                      "data": Data("ok".utf8).base64EncodedString()]),
                 inlineButton("打开网站", ["@type": "inlineKeyboardButtonTypeUrl", "url": "https://telegram.org"])],
                [inlineButton("复制邀请码", ["@type": "inlineKeyboardButtonTypeCopyText", "text": "WEGRAM-2026"])],
            ]]])
        add(privateChat, alice, now - 25, text("这是我为频道准备的付费投稿，请审阅。"),
            extra: ["suggested_post_info": ["@type": "suggestedPostInfo",
                "price": ["@type": "suggestedPostPriceStar", "star_count": 50],
                "send_date": now + 3_600, "state": ["@type": "suggestedPostStatePending"],
                "can_be_approved": true, "can_be_declined": true]])
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewEphemeral") {
            add(privateChat, alice, now - 22, text("这条消息的常规内容不应显示。"),
                extra: ["ephemeral_content": ["@type": "ephemeralMessageContent",
                                              "can_be_saved": false, "has_timestamped_media": false,
                                              "content": text("这是一条仅你可见的临时内容。"),
                                              "reply_markup": ["@type": "replyMarkupNone"]]])
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewEffects") {
            events.append(["@type": "updateAvailableMessageEffects",
                           "reaction_effect_ids": Array(effectFixtures.prefix(4).map(\.id)),
                           "sticker_effect_ids": Array(effectFixtures.dropFirst(4).map(\.id))])
            add(privateChat, alice, now - 8, text("今天项目上线，谢谢你！🎉"), extra: ["effect_id": 701])
        }

        var replyKeyboardMessage = message(next(), chatID: privateChat, sender: alice, date: now - 20,
                                           content: text("选择下面的按钮"))
        replyKeyboardMessage["reply_markup"] = ["@type": "replyMarkupShowKeyboard", "is_persistent": true,
            "resize_keyboard": true, "one_time": false, "is_personal": true, "force_reply": false,
            "input_field_placeholder": "输入消息或选择按钮",
            "rows": [[["text": "发送我的号码", "icon_custom_emoji_id": 0, "style": ["@type": "buttonStyleDefault"],
                       "type": ["@type": "keyboardButtonTypeRequestPhoneNumber"]],
                      ["text": "分享位置", "icon_custom_emoji_id": 0, "style": ["@type": "buttonStyleDefault"],
                       "type": ["@type": "keyboardButtonTypeRequestLocation"]]],
                     [["text": "帮助", "icon_custom_emoji_id": 0, "style": ["@type": "buttonStyleDefault"],
                       "type": ["@type": "keyboardButtonTypeText"]]]]]
        events.append(["@type": "updateChatReplyMarkup", "chat_id": privateChat,
                       "reply_markup_message": replyKeyboardMessage])

        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewLive") {
            add(groupChat, alice, now - 12, ["@type": "messageLiveLocation",
                "location": ["@type": "liveLocation",
                             "location": ["@type": "location", "latitude": 31.2304, "longitude": 121.4737,
                                          "horizontal_accuracy": 0],
                             "live_period": 900, "heading": 45, "proximity_alert_radius": 0],
                "expires_in": 780])
            add(privateChat, me, now - 5, ["@type": "messageLiveLocation",
                "location": ["@type": "liveLocation",
                             "location": ["@type": "location", "latitude": 31.2310, "longitude": 121.4740,
                                          "horizontal_accuracy": 0],
                             "live_period": 3600, "heading": 0, "proximity_alert_radius": 0],
                "expires_in": 3480])
            if let live = last[privateChat] {
                events.append(["@type": "updateActiveLiveLocationMessages", "messages": [live]])
            }
        }

        var channelPost = message(Self.channelPostID, chatID: channelChat, sender: me, date: now - 500,
                                  content: text("频道置顶：本周更新说明，欢迎在下方评论。"))
        channelPost.merge([
            "is_channel_post": true,
            "interaction_info": ["view_count": 128, "forward_count": 2,
                                 "reply_info": ["reply_count": 3, "recent_replier_ids": [],
                                                "last_read_inbox_message_id": 0, "last_read_outbox_message_id": 0,
                                                "last_message_id": 0],
                                 "reactions": ["reactions": []]]]) { _, new in new }
        events.append(["@type": "updateNewMessage", "message": channelPost])
        last[channelChat] = channelPost
        let channelPostID = Self.channelPostID
        var threadReplies: [[String: Any]] = []
        func addThreadReply(_ sender: Int64, _ date: Int, _ value: String) {
            var reply = message(next(), chatID: channelChat, sender: sender, date: date, content: text(value))
            reply["topic_id"] = ["@type": "messageTopicThread", "message_thread_id": channelPostID]
            reply["reply_to"] = ["@type": "messageReplyToMessage", "chat_id": channelChat,
                                 "message_id": channelPostID, "content": text("频道置顶：本周更新说明，欢迎在下方评论。")]
            events.append(["@type": "updateNewMessage", "message": reply])
            threadReplies.append(reply)
        }
        addThreadReply(alice, now - 400, "这个功能很好用")
        addThreadReply(bob, now - 300, "期待更多更新")
        addThreadReply(alice, now - 100, "支持！")

        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewReactionLayout") {
            let reactions: [[String: Any]] = ["❤️", "💩", "😁", "😱", "🤡", "🤬", "🔥", "👍", "👻", "🎉", "🤔", "👏"].enumerated().map { index, emoji in
                ["type": ["@type": "reactionTypeEmoji", "emoji": emoji],
                 "total_count": 12345 + index, "is_chosen": index == 0]
            }
            for sender in [alice, me] {
                add(groupChat, sender, now, text("多种回应与长数字应完整显示并自动换行。"),
                    extra: ["interaction_info": ["reactions": ["reactions": reactions]],
                            "forward_info": ["origin": ["@type": "messageOriginUser", "sender_user_id": bob]]])
            }
            events.append(["@type": "updateChatReadInbox", "chat_id": groupChat,
                           "last_read_inbox_message_id": id, "unread_count": 0])
        }
        let readerArguments = ProcessInfo.processInfo.arguments
        let readerMode = readerArguments.firstIndex(of: "-WegramPreviewReaders").flatMap {
            readerArguments.indices.contains($0 + 1) ? readerArguments[$0 + 1] : nil
        }
        let reactionMode = readerArguments.firstIndex(of: "-WegramPreviewReactions").flatMap {
            readerArguments.indices.contains($0 + 1) ? readerArguments[$0 + 1] : nil
        }
        var readerUsers: [Int64: [String: Any]] = [:]
        if readerMode != nil || reactionMode != nil {
            for index in 0..<13 {
                let userID = Int64(8_001 + index)
                let name = index == 0 ? "小林" : (index == 1 ? "小陈" : "成员 \(index + 1)")
                let path = writeImage(color: UIColor(hue: CGFloat(index) / 13, saturation: 0.6, brightness: 0.8, alpha: 1),
                                      size: CGSize(width: 96, height: 96), label: String(index + 1))
                var raw = user(userID, name)
                raw["profile_photo"] = profilePhotoInfo(photoPath: path, animationPath: nil)
                readerUsers[userID] = raw
                events.append(raw)
            }
            if readerMode != nil {
                add(groupChat, readerMode == "incoming" ? alice : me, now, text("查看这条消息的已读成员"))
            }
            events.append(["@type": "updateChatReadInbox", "chat_id": groupChat,
                           "last_read_inbox_message_id": id, "unread_count": 0])
        }
        if let reactionMode {
            func reaction(_ emoji: String, count: Int, ids: [Int64]) -> [String: Any] {
                ["type": ["@type": "reactionTypeEmoji", "emoji": emoji], "total_count": count,
                 "recent_sender_ids": ids.map { ["@type": "messageSenderUser", "user_id": $0] }]
            }
            let reactions: [[String: Any]]
            switch reactionMode {
            case "three": reactions = [reaction("👍", count: 3, ids: [8001, 8002, 8003])]
            case "four": reactions = [reaction("👍", count: 4, ids: [8001, 8002, 8003])]
            case "kinds": reactions = ["👍", "❤️", "🔥", "😁"].enumerated().map {
                reaction($0.element, count: 1, ids: [Int64(8001 + $0.offset % 3)])
            }
            case "shared": reactions = [reaction("👍", count: 3, ids: [8001, 8002, 8003]), reaction("❤️", count: 3, ids: [8001, 8002, 8003])]
            case "split": reactions = [reaction("👍", count: 1, ids: [8001]), reaction("❤️", count: 2, ids: [8002, 8003])]
            case "unknown": reactions = [reaction("👍", count: 3, ids: [8001, 8002])]
            default: reactions = [reaction("👍", count: 13, ids: [8001, 8002, 8003])]
            }
            add(groupChat, reactionMode == "incoming" ? alice : me, now, text("查看这条消息的回应成员"),
                extra: ["interaction_info": ["reactions": ["reactions": reactions,
                         "can_get_added_reactions": reactionMode != "denied"]]])
            events.append(["@type": "updateChatReadInbox", "chat_id": groupChat,
                           "last_read_inbox_message_id": id, "unread_count": 0])
        }
        var reactorRequestCount = 0
        var readerRequestCount = 0
        let scrollProbe = ProcessInfo.processInfo.arguments.contains("-WegramPreviewScrollProbe")
        let historyStress = ProcessInfo.processInfo.arguments.contains("-WegramPreviewHistoryStress")
        var historyStressFiles: [Int64: [String: Any]] = [:]
        if scrollProbe {
            for number in 1...250 {
                let content: [String: Any]
                if historyStress, number % 7 == 0 {
                    let pending = file(path: nil, size: 200_000)
                    historyStressFiles[pending.int64("id")] = file(id: pending.int64("id"), path: photoA, size: 200_000)
                    content = ["@type": "messagePhoto", "caption": ["text": "延迟加载图片 \(number)"],
                               "photo": ["sizes": [["type": "y", "width": 1280, "height": 960, "photo": pending]]]]
                } else if historyStress, number % 5 == 0 {
                    content = document(photoB, name: "历史附件 \(number).pdf", size: 12_400)
                } else {
                    content = text("历史滚动测试 \(number)\n" + String(repeating: "用于验证分页时的连续滚动。", count: number % 5 + 1))
                }
                add(groupChat, alice, now - 251 + number, content)
            }
            events.append(["@type": "updateChatReadInbox", "chat_id": groupChat,
                           "last_read_inbox_message_id": id, "unread_count": 0])
        }
        let fileStatesPreview = ProcessInfo.processInfo.arguments.contains("-WegramPreviewFileStates")
        if fileStatesPreview {
            events.removeAll { $0.string("@type") == "updateNewMessage" && $0.object("message").int64("chat_id") == privateChat }
            for (index, label) in ["待下载", "下载中", "下载完成"].enumerated() {
                let path = index == 2 ? photoA : nil
                add(privateChat, alice, now - 3 + index,
                    ["@type": "messageDocument", "document": ["file_name": "\(label) · 项目计划书.pdf", "mime_type": "application/pdf",
                     "document": file(id: Int64(98_001 + index), path: path, size: 2_450_000)]])
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewMediaSpoiler") {
            add(groupChat, alice, now, photo(photoA, width: 1280, height: 960, caption: "已下载的防剧透图片", hasSpoiler: true))
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewGramTransfer") {
            events.removeAll { $0.string("@type") == "updateNewMessage" && $0.object("message").int64("chat_id") == privateChat }
            add(privateChat, alice, now - 120, ["@type": "messageTonWalletTransfer",
                "amount": 1_000_000_000_000 as Int64, "transaction_id": "preview-gram-plain",
                "peer_address": "preview-wallet-address", "comment": "", "is_comment_encrypted": false])
            add(privateChat, alice, now - 60, ["@type": "messageTonWalletTransfer",
                "amount": 12_345_678_901 as Int64, "transaction_id": "preview-gram-note",
                "peer_address": "preview-wallet-address", "comment": "GRAM 演示转账",
                "is_comment_encrypted": false])
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewBubbleGeometry") {
            events.removeAll {
                ($0.string("@type") == "updateNewMessage" && $0.object("message").int64("chat_id") == privateChat)
                    || (["updateChatReplyMarkup", "updateChatActionBar", "updateChatHasScheduledMessages"].contains($0.string("@type"))
                        && $0.int64("chat_id") == privateChat)
            }
            if let index = events.firstIndex(where: { $0.string("@type") == "updateNewChat" && $0.object("chat").int64("id") == privateChat }) {
                var value = events[index].object("chat")
                value["title"] = "气泡对照"; value["has_scheduled_messages"] = false
                events[index]["chat"] = value
            }
            add(privateChat, me, now - 700, text("你又没说"))
            let quotedID = id
            add(privateChat, alice, now - 690, text("木升小"))
            add(privateChat, alice, now - 680, text("我也不知道"), extra: [
                "reply_to": ["@type": "messageReplyToMessage", "chat_id": privateChat, "message_id": quotedID]])
            add(privateChat, me, now - 670, text("你去下个钉钉"))
            add(privateChat, alice, now - 660, text("我明天要去找木匠理论"))
            add(privateChat, alice, now - 200, text("是我们两个在群里面被发出来了\n🤔"))
            add(privateChat, me, now - 190, text("那不然呢"))
            add(privateChat, alice, now - 180, text("👍👍👍"))
            add(privateChat, alice, now - 170, text("一个组都被张木匠给毁了"))
            add(privateChat, alice, now - 160, text("我现在联系不了"))
            add(privateChat, alice, now - 150, text("明天早上去"))
            add(privateChat, me, now - 140, text("这是多行回复\n第二行仍然保持尖角和头像顶部对齐"), extra: [
                "reply_to": ["@type": "messageReplyToMessage", "chat_id": privateChat, "message_id": quotedID]])
        }
        let pagedHistory = events.compactMap { $0.string("@type") == "updateNewMessage" ? $0.object("message") : nil }
            .filter { $0.int64("chat_id") == groupChat }.sorted { $0.int64("id") > $1.int64("id") }
        if historyStress {
            events.removeAll { $0.string("@type") == "updateNewMessage" && $0.object("message").int64("chat_id") == groupChat }
        }
        for (chatID, message) in last {
            events.append(["@type": "updateChatLastMessage", "chat_id": chatID, "last_message": message,
                           "positions": [["list": ["@type": "chatListMain"], "order": chatID == groupChat ? 9_500 : 9_000, "is_pinned": false]]])
        }
        events.append(["@type": "updateChatAction", "chat_id": privateChat, "sender_id": ["@type": "messageSenderUser", "user_id": alice],
                       "action": ["@type": "chatActionTyping"]])
        events.append(["@type": "updateChatAction", "chat_id": groupChat, "sender_id": ["@type": "messageSenderUser", "user_id": bob],
                       "action": ["@type": "chatActionRecordingVoiceNote"]])
        // Saved Messages topics (loadSavedMessagesTopics / updateSavedMessagesTopic).
        let topicNow = Int(Date().timeIntervalSince1970)
        events.append(["@type": "updateSavedMessagesTopic",
                       "topic": savedTopic(1, type: ["@type": "savedMessagesTopicTypeMyNotes"],
                                           pinned: true, order: 300,
                                           last: message(next(), chatID: savedChat, sender: me,
                                                         date: topicNow - 900,
                                                         content: text("读书笔记：原子习惯第三章")))])
        events.append(["@type": "updateSavedMessagesTopic",
                       "topic": savedTopic(2, type: ["@type": "savedMessagesTopicTypeSavedFromChat", "chat_id": groupChat],
                                           pinned: false, order: 200,
                                           last: message(next(), chatID: savedChat, sender: me,
                                                         date: topicNow - 3_600,
                                                         content: text("会议纪要：本周产品评审要点")))])
        events.append(["@type": "updateSavedMessagesTopic",
                       "topic": savedTopic(3, type: ["@type": "savedMessagesTopicTypeAuthorHidden"],
                                           pinned: false, order: 100,
                                           last: message(next(), chatID: savedChat, sender: me,
                                                         date: topicNow - 7_200,
                                                         content: text("稍后要看的文章：https://telegram.org/blog")))])

        // Animated-avatar fixtures go through the real user/chatPhoto parsers.
        events[0]["profile_photo"] = profilePhotoInfo(photoPath: photoA, animationPath: animatedAvatar)
        events[1]["profile_photo"] = profilePhotoInfo(photoPath: photoA, animationPath: animatedAvatar)

        galleryMessageID = photoID - (1 << 20)
        // joinChat flips this so the follow-up getSupergroup doesn't report "left" again.
        var publicChatJoined = false
        var previewContactNames: [Int64: String] = [:]
        var previewContactIDs: [Int64] = [alice, bob, carol, dave]
        var previewBlockedUserIDs: Set<Int64> = []
        var previewBannedIDs: [Int64] = [bob, carol]
        var previewSlowMode = 30
        var previewChannelUsername = ""
        var previewPermissions = ChatPermissions.all.tdPermissions
        let isChannelOwnerPreview = ["channelaccess", "newchannel", "discussion", "discussionlinked", "discussionempty", "discussionerror", "newdiscussion", "channelmanage", "discussiongroup", "directsettings", "directmanage"].contains(UserDefaults.standard.string(forKey: "WegramPreviewPage") ?? "")
        let discussionPage = UserDefaults.standard.string(forKey: "WegramPreviewPage") ?? ""
        var previewStoryPrivacy = StoryPrivacy(.contacts, userIDs: [bob])
        var previewPrivacyAttempts = 0
        var previewInteractionAttempts: [String: Int] = [:]
        var previewPostAttempts = 0
        var previewDeleteAttempts = 0
        var previewLibraryPostedIDs: Set<Int32> = [11, 9, 7, 5]
        var previewLibraryDeletedIDs: Set<Int32> = []
        var previewLibraryPins: [Int32] = discussionPage == "storylibrarypins" ? [5, 9] : [5]
        var previewPinAttempts = 0
        var previewLibraryAttempts: [String: Int] = [:]
        var previewProfileAttempts = 0
        var previewFriendLoadAttempts = 0
        var previewFriendSaveAttempts = 0
        let mainChatsPaging = ProcessInfo.processInfo.arguments.contains("-WegramPreviewMainChatsPaging")
        var mainChatsPageRequests = 0
        var previewCloseFriends: [Int64] = [alice, bob]
        func storyFixture(posterID: Int64 = me, storyID: Int32 = 5) -> [String: Any] {
            var fixture: [String: Any] = ["@type": "story", "id": storyID, "poster_chat_id": posterID,
             "date": now - Int(12 - storyID) * 86400, "can_set_privacy_settings": posterID == me,
             "can_get_interactions": posterID == me, "can_get_statistics": true,
             "can_be_deleted": posterID == me,
             "can_toggle_is_posted_to_chat_page": posterID == me,
             "is_posted_to_chat_page": previewLibraryPostedIDs.contains(storyID),
             "can_be_forwarded": !discussionPage.hasPrefix("storyprotected"), "can_be_replied": posterID != me,
             "has_expired_viewers": discussionPage == "storyexpired",
             "privacy_settings": previewStoryPrivacy.tdlib,
             "interaction_info": ["view_count": 12],
             "caption": ["text": "周末的一点记录", "entities": []],
             "content": ["@type": "storyContentPhoto", "photo": ["sizes": [["width": 1280, "height": 960,
                        "photo": file(path: storyID.isMultiple(of: 2) ? photoB : photoA, size: 200_000)]]]]]
            if discussionPage == "storyprotectedvideo", let url = Bundle.main.url(forResource: "story-video", withExtension: "mp4") {
                fixture["content"] = ["@type": "storyContentVideo", "video": ["video": file(path: url.path, size: 200_000), "width": 640, "height": 360, "duration": 4.0]]
            }
            return fixture
        }
        func storyInteraction(_ actorID: Int64, kind: String = "view", age: Int = 0) -> [String: Any] {
            var type: [String: Any] = ["@type": "storyInteractionTypeView"]
            if kind == "reaction" { type["chosen_reaction_type"] = ["@type": "reactionTypeEmoji", "emoji": "❤"] }
            if kind == "forward" { type = ["@type": "storyInteractionTypeForward", "message": ["chat_id": alice, "id": 901]] }
            if kind == "repost" { type = ["@type": "storyInteractionTypeRepost", "story": ["poster_chat_id": actorID, "id": 7]] }
            return ["actor_id": ["@type": "messageSenderUser", "user_id": actorID], "interaction_date": now - age, "type": type]
        }
        let isDirectPreview = discussionPage.hasPrefix("direct")
        var previewPhotoIDs: [Int64] = [9_001, 9_002, 9_003]
        var previewCurrentPhotoID: Int64 = 9_001
        var previewUploadedPhotoPath: String?
        let directAdmin = !["directsubscriber", "directfree"].contains(discussionPage)
        var directEnabled = true
        var directStars: Int64 = discussionPage == "directfree" ? 0 : 5
        var directTopicsLoaded = false
        func directMessages() -> [[String: Any]] {
            if discussionPage == "directempty" { return [] }
            let contents = ["你好，想咨询下周摄影活动的报名方式。", "你好，报名表会在周五发布到频道，欢迎参加。", "谢谢！活动是否可以带朋友一起来？"]
            return contents.enumerated().map { index, text in
                let outgoing = directAdmin ? index == 1 : index != 1
                var raw = Self.message(Int64(index + 1) << 20, chatID: directChat, sender: outgoing ? me : alice,
                    date: now - 600 + index * 120, content: Self.text(text))
                if directAdmin {
                    raw["topic_id"] = ["@type": "messageTopicDirectMessages", "direct_messages_chat_topic_id": directTopicID]
                }
                if directAdmin ? outgoing : !outgoing {
                    raw["sender_id"] = ["@type": "messageSenderChat", "chat_id": channelChat]
                }
                return raw
            }
        }
        func directTopic(_ id: Int64) -> [String: Any] {
            ["@type": "directMessagesChatTopic", "chat_id": directChat, "id": id,
             "sender_id": ["@type": "messageSenderUser", "user_id": id == directTopicID ? alice : bob],
             "order": id == directTopicID ? 200 : 100, "unread_count": id == directTopicID ? 2 : 0,
             "can_send_unpaid_messages": false, "last_message": directMessages().last ?? [:]]
        }
        let hasDiscussionLink = ["discussionlinked", "discussiongroup"].contains(discussionPage)
        var previewDiscussionLinks: [Int64: Int64] = hasDiscussionLink ? [channelChat: groupChat, groupChat: channelChat] : [:]
        var previewDiscussionHistory: [Int64: Bool] = [:]
        var previewDiscussionChats: [Int64: [String: Any]] = [
            groupChat: Self.chat(groupChat, "Wegram 摄影交流群", type: ["@type": "chatTypeSupergroup", "supergroup_id": 123, "is_channel": false], order: 9_500, unread: 0),
            -55: Self.chat(-55, "周末拍照小组", type: ["@type": "chatTypeBasicGroup", "basic_group_id": 55], order: 0, unread: 0)]
        var previewProxies: [[String: Any]] = [["@type": "addedProxy", "id": 1, "is_enabled": true,
            "comment": "家庭网络", "proxy": ["@type": "proxy", "server": "proxy.example.com", "port": 1080,
                "type": ["@type": "proxyTypeSocks5", "username": "", "password": ""]]],
            ["@type": "addedProxy", "id": 2, "is_enabled": false, "comment": "备用代理",
             "proxy": ["@type": "proxy", "server": "backup.example.com", "port": 443,
                "type": ["@type": "proxyTypeMtproto", "secret": String(repeating: "a", count: 32)]]]]
        var previewSessions: [[String: Any]] = [
            ["id": Int64(1), "application_name": "Wegram", "device_model": "iPhone 18 Pro", "platform": "iOS",
             "application_version": "1.0", "system_version": "27.0", "is_current": true, "is_unconfirmed": false,
             "location": "Taipei, Taiwan", "ip_address": "192.0.2.10", "last_active_date": now, "log_in_date": now - 86400],
            ["id": Int64(2), "application_name": "Telegram Desktop", "device_model": "MacBook Pro", "platform": "macOS",
             "application_version": "6.0", "system_version": "27.0", "is_current": false, "is_unconfirmed": true,
             "location": "Taipei, Taiwan", "ip_address": "192.0.2.11", "last_active_date": now - 600, "log_in_date": now - 3600]]
        var previewSessionTTL = 180
        let downloadTextPath = FileManager.default.temporaryDirectory.appendingPathComponent("wegram-download-readme.txt").path
        try? "Wegram 项目说明\n这里是下载管理的本机预览文件。".write(toFile: downloadTextPath, atomically: true, encoding: .utf8)
        func downloadFixture(_ id: Int64, name: String, size: Int64, received: Int64, paused: Bool = false, completed: Bool = false) -> [String: Any] {
            let resource: [String: Any] = ["@type": "file", "id": id, "size": size,
                "local": ["path": completed ? (name.hasSuffix(".txt") ? downloadTextPath : photoA) : "", "is_downloading_completed": completed,
                          "is_downloading_active": !completed && !paused, "downloaded_size": received]]
            return ["@type": "fileDownload", "file_id": id, "add_date": now - Int(id),
                    "complete_date": completed ? now - 300 : 0, "is_paused": paused,
                    "message": message(id << 20, chatID: groupChat, sender: alice, date: now - 3600,
                        content: ["@type": "messageDocument", "document": ["file_name": name,
                                  "mime_type": completed ? "image/jpeg" : "application/octet-stream", "document": resource]])]
        }
        var previewDownloads = [
            downloadFixture(9101, name: "Wegram 交互演示.mp4", size: 86_400_000, received: 35_000_000),
            downloadFixture(9102, name: "微信界面参考素材.zip", size: 240_000_000, received: 68_000_000, paused: true),
            downloadFixture(9103, name: "界面截图.jpg", size: 200_000, received: 200_000, completed: true),
            downloadFixture(9104, name: "项目说明.txt", size: 6400, received: 6400, completed: true)]
        func downloadCounts() -> [String: Any] {
            ["active_count": previewDownloads.filter { $0.int("complete_date") == 0 }.count,
             "paused_count": previewDownloads.filter { $0.int("complete_date") == 0 && $0.bool("is_paused") }.count,
             "completed_count": previewDownloads.filter { $0.int("complete_date") > 0 }.count]
        }
        var historyStressLiveSent = false
        store.previewResponder = { [weak store] request in
            switch request.string("@type") {
            case "downloadFile" where historyStress:
                guard let file = historyStressFiles[request.int64("file_id")] else { return nil }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    ScrollTrace.log("stressFileComplete")
                    store?.handle(["@type": "updateFile", "file": file])
                }
                return nil
            case "canSendMessageToUser":
                // The synthetic private chat must complete the same permission check as a real send.
                return ["@type": "canSendMessageToUserResultOk"]
            case "sendMessage", "sendMessageAlbum":
                let chatID = request.int64("chat_id")
                let album = request.string("@type") == "sendMessageAlbum"
                let contents = album ? request.array("input_message_contents").compactMap { $0 as? [String: Any] }
                    : [request.object("input_message_content")]
                var pending: [[String: Any]] = []
                for input in contents {
                    let content: [String: Any]
                    if input.string("@type") == "inputMessagePhoto" {
                        content = photo(input.object("photo").object("photo").string("path"), width: 1280, height: 960,
                                        caption: input.object("caption").string("text"), hasSpoiler: input.bool("has_spoiler"))
                    } else if input.string("@type") == "inputMessageDocument" {
                        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewFileFailure") {
                            return ["@type": "error", "code": 400, "message": "预览文件发送失败"]
                        }
                        let path = input.object("document").object("document").string("path")
                        let url = URL(fileURLWithPath: path)
                        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                        content = document(path, name: url.lastPathComponent, size: Int64(size),
                                           mime: "text/plain", caption: input.object("caption").string("text"))
                    } else {
                        content = text(input.object("text").string("text"))
                    }
                    var raw = message(next(), chatID: chatID, sender: me, date: now, content: content)
                    raw["sending_state"] = ["@type": "messageSendingStatePending"]
                    if album { raw["media_album_id"] = Int64(-777) }
                    pending.append(raw)
                    var sent = raw; sent["id"] = next(); sent["sending_state"] = NSNull()
                    if album { sent["media_album_id"] = Int64(777) }
                    let completed = sent, pendingID = raw.int64("id")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        store?.handle(["@type": "updateMessageSendSucceeded", "old_message_id": pendingID, "message": completed])
                    }
                }
                return album ? ["@type": "messages", "messages": pending] : pending.first
            case "createCall":
                store?.handle(["@type": "updateCall", "call": ["id": 9001, "user_id": request.int64("user_id"),
                    "is_outgoing": true, "is_video": request.bool("is_video"),
                    "state": ["@type": "callStatePending", "is_created": true, "is_received": true]]])
                return ["@type": "callId", "id": 9001]
            case "acceptCall":
                store?.callManager.preview(phase: .active(connectedAt: Date()), video: false)
                return ["@type": "ok"]
            case "discardCall", "sendCallSignalingData": return ["@type": "ok"]
            case "getMessageEffect":
                let id = request.int64("effect_id")
                guard let fixture = effectFixtures.first(where: { $0.id == id }) else {
                    return ["@type": "error", "code": 404, "message": "Message effect not found"]
                }
                return ["@type": "messageEffect", "id": id, "emoji": fixture.emoji,
                        "is_premium": fixture.premium, "static_icon": NSNull(),
                        "type": ["@type": "messageEffectTypeEmojiReaction",
                                 "select_animation": NSNull(), "effect_animation": NSNull()]]
            case "getOption" where request.string("name") == "can_use_ton_wallet":
                return ["@type": "optionValueBoolean", "value": !ProcessInfo.processInfo.arguments.contains("-WegramPreviewWalletUnsupported")]
            case "getOption" where request.string("name") == "million_gram_to_usd_rate":
                if ProcessInfo.processInfo.arguments.contains("-WegramPreviewWalletNoRate") {
                    return ["@type": "error", "code": 500, "message": "Synthetic rate unavailable"]
                }
                return ["@type": "optionValueInteger", "value": 187_000]
            case "loadTonWalletState":
                if ProcessInfo.processInfo.arguments.contains("-WegramPreviewWalletFailure") {
                    return ["@type": "error", "code": 500, "message": "Synthetic wallet failure"]
                }
                store?.handle(["@type": "updateTonWalletState", "state": ["@type": "tonWalletState",
                    "address": ProcessInfo.processInfo.arguments.contains("-WegramPreviewWalletNoAddress") ? "" : "PREVIEW_ONLY_DO_NOT_TRANSFER",
                    "gram_amount": 1_230_000_000, "is_being_created": false]])
                return ["@type": "ok"]
            case "getTonWalletTransactions":
                return ["@type": "tonWalletTransactions", "next_offset": "", "transactions": [
                    ["@type": "tonWalletTransaction", "id": "preview-wallet-receive", "date": now - 3600,
                     "type": ["@type": "tonWalletTransactionTypeTransfer", "amount": 1_230_000_000],
                     "state": ["@type": "tonWalletTransactionStateSucceeded"]]]]
            case "getOption" where request.string("name") == "paid_message_star_count_max":
                return ["@type": "optionValueInteger", "value": 1000]
            case "setChatDirectMessagesGroup":
                directEnabled = request.bool("is_enabled"); directStars = request.int64("paid_message_star_count")
                return ["@type": "ok"]
            case "getChat" where request.int64("chat_id") == directChat:
                return Self.chat(directChat, "Wegram 频道私信", type: ["@type": "chatTypeSupergroup", "supergroup_id": 790, "is_channel": false], order: 0, unread: 2)
            case "loadDirectMessagesChatTopics":
                if discussionPage == "directerror" { return ["@type": "error", "code": 500, "message": "网络暂时不可用，请重试。"] }
                if directTopicsLoaded || discussionPage == "directempty" { return ["@type": "error", "code": 404, "message": "没有更多私信"] }
                directTopicsLoaded = true
                DispatchQueue.main.async { [weak store] in
                    for id in [directTopicID, directTopicID + 1] {
                        store?.handle(["@type": "updateDirectMessagesChatTopic", "topic": directTopic(id)])
                    }
                }
                return ["@type": "ok"]
            case "getDirectMessagesChatTopic":
                return directTopic(request.int64("topic_id"))
            case "getDirectMessagesChatTopicHistory":
                return ["@type": "messages", "messages": request.int64("from_message_id") > 0 ? [] : directMessages()]
            case "getChatHistory" where request.int64("chat_id") == directChat:
                return ["@type": "messages", "messages": request.int64("from_message_id") > 0 ? [] : directMessages()]
            case "viewMessages" where request.int64("chat_id") == directChat:
                return ["@type": "ok"]
            case "viewMessages":
                // TDLib clears the @mention / reactions of exactly the viewed messages.
                let chatID = request.int64("chat_id")
                let viewed = Set(request.array("message_ids").compactMap { ($0 as? Int64) ?? ($0 as? NSNumber)?.int64Value })
                DispatchQueue.main.async {
                    guard let store else { return }
                    var mentions = store.chat(by: chatID)?.unreadMentionCount ?? 0
                    var reactions = store.chat(by: chatID)?.unreadReactionCount ?? 0
                    for message in store.messages[chatID] ?? [] where viewed.contains(message.id) {
                        if message.containsUnreadMention {
                            mentions = max(0, mentions - 1)
                            store.handle(["@type": "updateMessageMentionRead", "chat_id": chatID,
                                          "message_id": message.id, "unread_mention_count": mentions])
                        }
                        if message.unreadReactionCount > 0 {
                            reactions = max(0, reactions - 1)
                            store.handle(["@type": "updateMessageUnreadReactions", "chat_id": chatID,
                                          "message_id": message.id, "unread_reactions": [],
                                          "unread_reaction_count": reactions])
                        }
                    }
                }
                return ["@type": "ok"]
            case "readAllChatMentions", "readAllChatReactions":
                let chatID = request.int64("chat_id")
                let mentions = request.string("@type") == "readAllChatMentions"
                DispatchQueue.main.async {
                    store?.handle(["@type": mentions ? "updateChatUnreadMentionCount" : "updateChatUnreadReactionCount",
                                   "chat_id": chatID, mentions ? "unread_mention_count" : "unread_reaction_count": 0])
                }
                return ["@type": "ok"]
            case "getChatEventLog":
                if ProcessInfo.processInfo.arguments.contains("-WegramPreviewAdminFailure") {
                    return ["@type": "error", "message": "网络暂时不可用，请重试。"]
                }
                let query = request.string("query")
                let from = request.int64("from_event_id")
                let users = request["user_ids"] as? [Int64] ?? []
                let events = adminLogPreviewEvents().filter { raw in
                    guard let event = AdminLogEvent(raw) else { return false }
                    let text = event.title + event.details(name: { actor in store?.adminLogActorName(actor) ?? "操作人" }).map(\.value).joined()
                    let userID = raw.object("member_id").int64("user_id")
                    let category: String
                    switch event.type {
                    case "chatEventTitleChanged": category = "info_changes"
                    case "chatEventMessageEdited": category = "message_edits"
                    case "chatEventMessageDeleted": category = "message_deletions"
                    case "chatEventMemberRestricted": category = "member_restrictions"
                    case "chatEventForumTopicEdited": category = "forum_changes"
                    case "chatEventAutomaticTranslationToggled": category = "setting_changes"
                    default: category = "invite_link_changes"
                    }
                    return (from == 0 || event.id < from) && (query.isEmpty || text.localizedCaseInsensitiveContains(query)) &&
                        (users.isEmpty || users.contains(userID)) && request.object("filters").bool(category)
                }
                return ["@type": "chatEvents", "events": events]
            case "searchFileDownloads":
                if ProcessInfo.processInfo.arguments.contains("-WegramPreviewDownloadsFailure") {
                    return ["@type": "error", "message": "暂时无法读取下载记录，请重试。"]
                }
                let query = request.string("query")
                let matches = previewDownloads.filter {
                    let name = $0.object("message").object("content").object("document").string("file_name")
                    return (query.isEmpty || name.localizedCaseInsensitiveContains(query)) &&
                        (!request.bool("only_active") || $0.int("complete_date") == 0) &&
                        (!request.bool("only_completed") || $0.int("complete_date") > 0)
                }
                let counts: [String: Any] = ["active_count": matches.filter { $0.int("complete_date") == 0 }.count,
                    "paused_count": matches.filter { $0.bool("is_paused") && $0.int("complete_date") == 0 }.count,
                    "completed_count": matches.filter { $0.int("complete_date") > 0 }.count]
                return ["@type": "foundFileDownloads", "files": matches, "total_counts": counts, "next_offset": ""]
            case "toggleDownloadIsPaused", "toggleAllDownloadsArePaused":
                let all = request.string("@type") == "toggleAllDownloadsArePaused"
                for index in previewDownloads.indices where previewDownloads[index].int("complete_date") == 0 &&
                    (all || previewDownloads[index].int64("file_id") == request.int64("file_id")) {
                    previewDownloads[index]["is_paused"] = request.bool(all ? "are_paused" : "is_paused")
                    let entry = previewDownloads[index]
                    store?.handle(["@type": "updateFileDownload", "file_id": entry.int64("file_id"),
                                   "complete_date": 0, "is_paused": entry.bool("is_paused"), "counts": downloadCounts()])
                }
                return ["@type": "ok"]
            case "removeFileFromDownloads", "removeAllFilesFromDownloads":
                let removed = previewDownloads.filter {
                    request.string("@type") == "removeFileFromDownloads"
                        ? $0.int64("file_id") == request.int64("file_id") : $0.int("complete_date") > 0
                }
                previewDownloads.removeAll { entry in removed.contains { $0.int64("file_id") == entry.int64("file_id") } }
                for entry in removed {
                    store?.handle(["@type": "updateFileRemovedFromDownloads", "file_id": entry.int64("file_id"), "counts": downloadCounts()])
                }
                return ["@type": "ok"]
            case "getProxies": return ["@type": "addedProxies", "proxies": previewProxies]
            case "pingProxy": return ["@type": "seconds", "seconds": 0.128]
            case "addProxy", "editProxy":
                if request.bool("enable") { for i in previewProxies.indices { previewProxies[i]["is_enabled"] = false } }
                let id = request.string("@type") == "editProxy" ? request.int("proxy_id") : (previewProxies.map { $0.int("id") }.max() ?? 0) + 1
                let value: [String: Any] = ["@type": "addedProxy", "id": id, "proxy": request.object("proxy"),
                    "comment": request.string("comment"), "is_enabled": request.bool("enable")]
                previewProxies.removeAll { $0.int("id") == id }; previewProxies.append(value)
                return value
            case "enableProxy", "disableProxy":
                for i in previewProxies.indices { previewProxies[i]["is_enabled"] = previewProxies[i].int("id") == request.int("proxy_id") }
                return ["@type": "ok"]
            case "removeProxy":
                previewProxies.removeAll { $0.int("id") == request.int("proxy_id") }; return ["@type": "ok"]
            case "getActiveSessions": return ["@type": "sessions", "sessions": previewSessions, "inactive_session_ttl_days": previewSessionTTL]
            case "getBusinessConnectedBot": return ["@type": "error", "code": 404, "message": "Not Found"]
            case "terminateSession":
                previewSessions.removeAll { $0.int64("id") == request.int64("session_id") }; return ["@type": "ok"]
            case "terminateAllOtherSessions":
                previewSessions.removeAll { !$0.bool("is_current") }; return ["@type": "ok"]
            case "confirmSession":
                if let i = previewSessions.firstIndex(where: { $0.int64("id") == request.int64("session_id") }) { previewSessions[i]["is_unconfirmed"] = false }
                return ["@type": "ok"]
            case "setInactiveSessionTtl": previewSessionTTL = request.int("inactive_session_ttl_days"); return ["@type": "ok"]
            case "translateMessageText": return ["@type": "formattedText", "text": "你好，我们明天见。", "entities": []]
            case "reportChat":
                if request.string("option_id").isEmpty {
                    return ["@type": "reportChatResultOptionRequired", "title": "举报原因", "options": [
                        ["id": "c3BhbQ==", "text": "垃圾消息"], ["id": "b3RoZXI=", "text": "其他"]]]
                }
                if request.string("text").isEmpty { return ["@type": "reportChatResultTextRequired", "option_id": request.string("option_id"), "is_optional": false] }
                return ["@type": "reportChatResultOk"]
            case "getSuitableDiscussionChats":
                return ["@type": "chats", "chat_ids": discussionPage == "discussionempty" ? [] : Array(previewDiscussionChats.keys).sorted()]
            case "getChat" where previewDiscussionChats[request.int64("chat_id")] != nil:
                return previewDiscussionChats[request.int64("chat_id")]
            case "getChat" where request.int64("chat_id") == channelChat:
                return Self.chat(channelChat, "Wegram 频道", type: ["@type": "chatTypeSupergroup", "supergroup_id": 456, "is_channel": true], order: 9_000, unread: 0)
            case "upgradeBasicGroupChatToSupergroupChat":
                let upgraded: Int64 = -100555
                let raw = Self.chat(upgraded, "周末拍照小组", type: ["@type": "chatTypeSupergroup", "supergroup_id": 555, "is_channel": false], order: 0, unread: 0)
                previewDiscussionChats.removeValue(forKey: request.int64("chat_id")); previewDiscussionChats[upgraded] = raw
                return raw
            case "toggleSupergroupIsAllHistoryAvailable":
                previewDiscussionHistory[request.int64("supergroup_id")] = request.bool("is_all_history_available")
                return ["@type": "ok"]
            case "setChatDiscussionGroup":
                let source = request.int64("chat_id"), target = request.int64("discussion_chat_id")
                if source != 0 && target != 0 { previewDiscussionLinks[source] = target; previewDiscussionLinks[target] = source }
                else {
                    let id = source == 0 ? target : source
                    if let peer = previewDiscussionLinks.removeValue(forKey: id) { previewDiscussionLinks.removeValue(forKey: peer) }
                }
                return ["@type": "ok"]
            case "createNewSupergroupChat" where !request.bool("is_channel"):
                let id: Int64 = -100556
                let raw = Self.chat(id, request.string("title"), type: ["@type": "chatTypeSupergroup", "supergroup_id": 556, "is_channel": false], order: 0, unread: 0)
                previewDiscussionChats[id] = raw
                return raw
            case "createNewSupergroupChat":
                DispatchQueue.main.async { [weak store] in
                    store?.handle(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 456,
                        "is_channel": true, "status": Self.creatorStatus]])
                }
                return Self.chat(channelChat, request.string("title"), type: ["@type": "chatTypeSupergroup",
                    "supergroup_id": 456, "is_channel": true], order: 9_000, unread: 0)
            case "createNewBasicGroupChat": return ["@type": "createdBasicGroupChat", "chat_id": groupChat]
            case "checkChatUsername":
                return ["@type": request.string("username") == "occupied" ? "checkChatUsernameResultUsernameOccupied" : "checkChatUsernameResultOk"]
            case "setSupergroupUsername":
                previewChannelUsername = request.string("username")
                return ["@type": "ok"]
            case "setChatPermissions":
                previewPermissions = request.object("permissions")
                DispatchQueue.main.async { [weak store] in
                    store?.handle(["@type": "updateChatPermissions", "chat_id": request.int64("chat_id"),
                                   "permissions": previewPermissions])
                }
                return ["@type": "ok"]
            case "setChatSlowModeDelay":
                previewSlowMode = request.int("slow_mode_delay")
                return ["@type": "ok"]
            case "importContacts":
                let count = request.array("contacts").count
                return ["@type": "importedContacts", "user_ids": (0..<count).map { $0 == 0 ? alice : 0 },
                        "importer_count": Array(repeating: 0, count: count)]
            case "getInternalLinkType":
                let link = request.string("link")
                if link.contains("addlist") {
                    return ["@type": "internalLinkTypeChatFolderInvite", "invite_link": link]
                }
                if link.contains("+") {
                    return ["@type": "internalLinkTypeChatInvite", "invite_link": link]
                }
                return ["@type": "internalLinkTypePublicChat", "chat_username": "alice", "draft_text": "", "open_profile": false]
            case "getUserFullInfo":
                return ["@type": "userFullInfo", "user_id": request.int64("user_id"),
                        "bio": ["text": "Wegram 预览用户简介"],
                        "block_list": previewBlockedUserIDs.contains(request.int64("user_id")) ? ["@type": "blockListMain"] : NSNull(), "group_in_common_count": 2,
                        "can_be_called": true, "supports_video_calls": true,
                        "has_private_calls": false, "has_private_forwards": false,
                        "has_restricted_voice_and_video_note_messages": false,
                        "has_posted_to_profile_stories": false, "has_sponsored_messages_enabled": false,
                        "need_phone_number_privacy_exception": false, "set_chat_background": false,
                        "uses_unofficial_app": false, "personal_chat_id": 0, "gift_count": 0,
                        "incoming_paid_message_star_count": 0, "outgoing_paid_message_star_count": 0,
                        "bot_info": [:]]
            case "getUser":
                let userID = request.int64("user_id")
                if let raw = readerUsers[userID] { return raw }
                guard userID == me || userID == alice else { return nil }
                var raw = Self.user(userID, userID == me ? "我" : "Alice",
                    status: userID == alice ? ["@type": "userStatusOnline", "expires": now + 3_600] : ["@type": "userStatusEmpty"])
                if let name = previewContactNames[userID] { raw["first_name"] = name; raw["last_name"] = "" }
                raw["is_contact"] = previewContactIDs.contains(userID)
                let arguments = ProcessInfo.processInfo.arguments
                if userID == alice, let index = arguments.firstIndex(of: "-WegramPreviewProfileUsername"),
                   arguments.indices.contains(index + 1) {
                    raw["usernames"] = ["active_usernames": [arguments[index + 1]]]
                }
                if userID == me {
                    raw["phone_number"] = "8613800000000"
                    raw["is_premium"] = emojiStatusPreview
                    raw["emoji_status"] = emojiStatusPreview ? emojiStatus(9001) : NSNull()
                }
                let currentID: Int64 = userID == me ? previewCurrentPhotoID : 9_001
                if currentID != 0 {
                    var info = profilePhotoInfo(photoPath: currentID == 9_002 ? photoB : (currentID == 9_003 ? photoC : previewUploadedPhotoPath ?? photoA), animationPath: nil)
                    info["id"] = currentID
                    raw["profile_photo"] = info
                }
                return raw
            case "getUserProfilePhotos":
                let userID = request.int64("user_id")
                guard userID == me || userID == alice else {
                    return ["@type": "chatPhotos", "total_count": 0, "photos": []]
                }
                if discussionPage == "photoerror" || (discussionPage == "photopageerror" && request.int("offset") > 0) {
                    return ["@type": "error", "message": "网络暂时不可用，请稍后重试"]
                }
                if discussionPage == "photoempty" { return ["@type": "chatPhotos", "total_count": 0, "photos": []] }
                let ids: [Int64] = userID == me ? previewPhotoIDs : [9_001, 9_002, 9_003]
                let photos = ids.map { id in
                    profilePhoto(id, date: now - (id == 9_001 ? 300 : (id == 9_002 ? 86_400 * 7 : 86_400 * 21)),
                                 photoPath: id == 9_002 ? photoB : (id == 9_003 ? photoC : previewUploadedPhotoPath ?? photoA),
                                 animationPath: id == 9_001 ? animatedAvatar : nil)
                }
                let offset = max(0, request.int("offset"))
                return ["@type": "chatPhotos", "total_count": discussionPage == "photopageerror" ? 6 : photos.count,
                        "photos": Array(photos.dropFirst(offset).prefix(request.int("limit")))]
            case "setProfilePhoto":
                if discussionPage == "photoactionerror" { return ["@type": "error", "message": "头像更新失败，请稍后重试"] }
                let previousID = request.object("photo").int64("chat_photo_id")
                let id: Int64 = previousID != 0 ? previousID : 9_004
                previewPhotoIDs.removeAll { $0 == id }
                previewPhotoIDs.insert(id, at: 0)
                previewCurrentPhotoID = id
                if previousID == 0 {
                    previewUploadedPhotoPath = request.object("photo").object("photo").string("path")
                }
                return ["@type": "ok"]
            case "deleteProfilePhoto":
                if discussionPage == "photoactionerror" { return ["@type": "error", "message": "头像删除失败，请稍后重试"] }
                let id = request.int64("profile_photo_id")
                previewPhotoIDs.removeAll { $0 == id }
                if id == previewCurrentPhotoID { previewCurrentPhotoID = previewPhotoIDs.first ?? 0 }
                return ["@type": "ok"]
            case "getGroupsInCommon":
                return ["@type": "chats", "total_count": 2, "chat_ids": [groupChat, channelChat]]
            case "setMessageSenderBlockList":
                let userID = request.object("sender_id").int64("user_id")
                if request.object("block_list").string("@type") == "blockListMain" { previewBlockedUserIDs.insert(userID) }
                else { previewBlockedUserIDs.remove(userID) }
                return ["@type": "ok"]
            case "getMessageAddedReactions":
                reactorRequestCount += 1
                if reactionMode == "error", reactorRequestCount == 1 {
                    return ["@type": "error", "code": 500, "message": "Preview reaction report failure"]
                }
                let indices = request.string("offset").isEmpty ? Array(0..<10) : Array(9..<13)
                let entries: [[String: Any]] = indices.map { index in
                    ["@type": "addedReaction", "type": ["@type": "reactionTypeEmoji", "emoji": index.isMultiple(of: 2) ? "👍" : "❤️"],
                     "sender_id": index == 12 ? ["@type": "messageSenderChat", "chat_id": channelChat] : ["@type": "messageSenderUser", "user_id": Int64(8001 + index)],
                     "is_outgoing": false, "date": now - index]
                }
                return ["@type": "addedReactions", "total_count": 13, "reactions": entries,
                        "next_offset": request.string("offset").isEmpty ? "next" : ""]
            case "getMessageViewers":
                readerRequestCount += 1
                if readerMode == "error", readerRequestCount == 1 {
                    return ["@type": "error", "code": 500, "message": "Preview read report failure"]
                }
                let count = readerMode == "none" ? 0 : (readerMode == "one" ? 1 : 13)
                let viewers = (0..<count).reversed().map { index in
                    ["@type": "messageViewer", "user_id": Int64(8_001 + index), "view_date": now - 120 + index * 5] as [String: Any]
                }
                return ["@type": "messageViewers", "viewers": viewers]
            case "getMessageProperties":
                let canGetViewers = readerMode != nil && readerMode != "denied"
                    && request.int64("chat_id") == groupChat
                    && store?.message(request.int64("message_id"), in: groupChat)?.outgoing == true
                return ["@type": "messageProperties", "can_get_viewers": canGetViewers, "can_report_chat": true, "can_be_copied": true, "can_be_forwarded": true, "can_be_replied": true,
                        "can_be_edited": true, "can_be_pinned": true, "can_be_deleted_only_for_self": true,
                        "can_be_deleted_for_all_users": true, "can_recognize_speech": true,
                        "can_get_statistics": true, "can_get_poll_vote_statistics": true]
            case "getMessageAvailableReactions":
                let options = ["👍", "❤️", "🔥", "🥰", "🤔", "😁"].map {
                    ["@type": "availableReaction", "type": ["@type": "reactionTypeEmoji", "emoji": $0], "needs_premium": false] as [String: Any]
                }
                return ["@type": "availableReactions", "top_reactions": Array(options.prefix(6)),
                        "recent_reactions": [], "popular_reactions": options, "allow_custom_emoji": true]
            case "getEmojiReaction":
                let reaction = MessageReaction.emoji(request.string("emoji"))
                guard let appear = BundledReactionAnimation.path(for: reaction, kind: "appear"),
                      let select = BundledReactionAnimation.path(for: reaction, kind: "select") else {
                    return ["@type": "error", "code": 404, "message": "No artwork in preview"]
                }
                let names = ["👍", "❤️", "🔥", "🥰", "🤔", "😁"]
                let id = 980_000 + (names.firstIndex(of: request.string("emoji")) ?? 0) * 10
                func sticker(_ path: String, _ fileID: Int) -> [String: Any] {
                    ["id": fileID, "emoji": request.string("emoji"), "format": ["@type": "stickerFormatTgs"],
                     "sticker": ["id": fileID, "local": ["path": path, "is_downloading_completed": true]]]
                }
                return ["@type": "emojiReaction", "static_icon": sticker(select, id),
                        "appear_animation": sticker(appear, id + 1), "select_animation": sticker(select, id + 2),
                        "center_animation": sticker(select, id + 3), "activate_animation": sticker(select, id + 4)]
            case "addMessageReaction", "removeMessageReaction":
                guard let store, let reaction = MessageReaction(tdlib: request.object("reaction_type")),
                      let message = store.message(request.int64("message_id"), in: request.int64("chat_id")) else {
                    return ["@type": "error", "code": 404, "message": "Message not found"]
                }
                var reactions = message.reactions.filter { $0.reaction != reaction }
                if request.string("@type") == "addMessageReaction" {
                    reactions.append(ReactionItem(reaction: reaction, count: 1, chosen: true, recentSenders: [.user(me)]))
                }
                let info: [String: Any] = ["reactions": ["can_get_added_reactions": message.canGetAddedReactions, "reactions": reactions.map {
                    ["type": $0.reaction.tdlib, "total_count": $0.count, "is_chosen": $0.chosen,
                     "recent_sender_ids": $0.recentSenders.map(\.tdlib)] as [String: Any]
                }]]
                DispatchQueue.main.async {
                    store.handle(["@type": "updateMessageInteractionInfo", "chat_id": message.chatID,
                                  "message_id": message.id, "interaction_info": info])
                }
                return ["@type": "ok"]
            case "getChatMessageCount": return ["@type": "count", "count": 3]
            case "getSupergroupMembers":
                if request.object("filter").string("@type") == "supergroupMembersFilterBanned" {
                    return ["@type": "chatMembers", "total_count": previewBannedIDs.count,
                            "members": request.int("offset") == 0 ? previewBannedIDs.map {
                                Self.member($0, ["@type": "chatMemberStatusBanned", "banned_until_date": 0])
                            } : []]
                }
                return ["@type": "chatMembers", "total_count": 4,
                        "members": [Self.member(me, Self.creatorStatus),
                                    Self.member(alice, Self.adminStatus),
                                    Self.member(bob, Self.memberStatus),
                                    Self.member(1_003, Self.memberStatus)]]
            case "getChatAdministrators":
                return ["@type": "chatAdministrators",
                        "administrators": [["@type": "chatAdministrator", "user_id": me, "custom_title": "", "is_owner": true],
                                           ["@type": "chatAdministrator", "user_id": alice, "custom_title": "", "is_owner": false]]]
            case "getChatMember":
                let uid = request.object("member_id").int64("user_id")
                let status: [String: Any]
                switch uid {
                case me: status = Self.creatorStatus
                case alice: status = Self.adminStatus
                default: status = Self.memberStatus
                }
                return Self.member(uid, status)
            case "setChatMemberStatus":
                if request.object("status").string("@type") == "chatMemberStatusLeft" {
                    previewBannedIDs.removeAll { $0 == request.object("member_id").int64("user_id") }
                }
                return ["@type": "ok"]
            case "setChatMemberTag":
                previewTags[request.int64("user_id")] = request.string("tag")
                return ["@type": "ok"]
            case "getChatInviteLinks":
                return ["@type": "chatInviteLinks", "total_count": 1,
                        "invite_links": [["@type": "chatInviteLink", "invite_link": "https://t.me/+wegramdemo",
                                          "name": "", "creator_user_id": me,
                                          "date": Int(Date().timeIntervalSince1970) - 86_400, "edit_date": 0,
                                          "expiration_date": 0, "member_limit": 0, "member_count": 3,
                                          "pending_join_request_count": 0, "creates_join_request": false,
                                          "is_primary": true, "is_revoked": false]]]
            case "searchChatMembers":
                let query = request.string("query").lowercased()
                let ids = [alice, bob, carol, dave, gifBot].filter { id in
                    query.isEmpty || (store?.userNames[id] ?? "").lowercased().hasPrefix(query) ||
                        (store?.userProfiles[id]?.username ?? "").lowercased().hasPrefix(query)
                }
                return ["@type": "chatMembers", "total_count": ids.count,
                        "members": ids.map { ["@type": "chatMember", "member_id": ["@type": "messageSenderUser", "user_id": $0],
                                              "status": ["@type": "chatMemberStatusMember"]] }]
            case "getSupergroupFullInfo":
                if discussionPage == "discussionerror" { return ["@type": "error", "message": "网络暂时不可用，请重试。"] }
                let groupID = request.int64("supergroup_id")
                let id = groupID == 456 ? channelChat : groupID == 123 ? groupChat : -100_000 - groupID
                return ["@type": "supergroupFullInfo", "description": "Wegram 预览群组简介",
                        "bot_commands": [["@type": "botCommands", "bot_user_id": gifBot,
                                          "commands": [["command": "help", "description": "查看机器人使用说明"],
                                                       ["command": "search", "description": "搜索 GIF"],
                                                       ["command": "settings", "description": "设置搜索偏好"],
                                                       ["command": "start", "description": "开始使用机器人"]]]],
                        "direct_messages_chat_id": isDirectPreview && groupID == 456 && directEnabled ? directChat : 0,
                        "outgoing_paid_message_star_count": groupID == 790 ? directStars : 0,
                        "can_enable_paid_messages": isDirectPreview,
                        "member_count": 4, "administrator_count": 2, "restricted_count": 0, "banned_count": previewBannedIDs.count,
                        "slow_mode_delay": previewSlowMode,
                        "linked_chat_id": previewDiscussionLinks[id] ?? 0,
                        "is_all_history_available": previewDiscussionHistory[groupID] ?? false,
                        "can_get_statistics": true, "can_get_members": true, "has_hidden_members": false,
                        "invite_link": ["@type": "chatInviteLink", "invite_link": "https://t.me/+wegramdemo",
                                        "name": "", "creator_user_id": me, "date": 0, "edit_date": 0,
                                        "expiration_date": 0, "member_limit": 0, "member_count": 3,
                                        "pending_join_request_count": 0, "creates_join_request": false,
                                        "is_primary": true, "is_revoked": false]]
            case "getSupergroup":
                let supergroupID = request.int64("supergroup_id")
                let status: [String: Any]
                switch supergroupID {
                case 123: status = Self.creatorStatus
                case 456: status = isChannelOwnerPreview ? Self.creatorStatus : Self.memberStatus
                case 999: status = publicChatJoined ? Self.memberStatus : ["@type": "chatMemberStatusLeft"]
                default: status = Self.memberStatus
                }
                return ["@type": "supergroup", "id": supergroupID,
                        "usernames": ["active_usernames": supergroupID == 999 ? ["wegram_public"] :
                                        (supergroupID == 456 && !previewChannelUsername.isEmpty ? [previewChannelUsername] : []),
                                      "disabled_usernames": [], "editable_username": supergroupID == 456 ? previewChannelUsername : ""],
                        "is_channel": supergroupID == 456, "is_megagroup": supergroupID != 456,
                        "has_direct_messages_group": isDirectPreview && supergroupID == 456 && directEnabled,
                        "is_direct_messages_group": supergroupID == 790,
                        "is_administered_direct_messages_group": supergroupID == 790 && directAdmin,
                        "paid_message_star_count": isDirectPreview ? directStars : 0,
                        "join_by_request": false, "has_linked_chat": previewDiscussionLinks[supergroupID == 456 ? channelChat : groupChat] != nil,
                        "member_count": supergroupID == 999 ? 3_421 : 28, "status": status]
            case "getBasicGroup":
                return ["@type": "basicGroup", "id": request.int64("basic_group_id"), "member_count": 4,
                        "status": Self.memberStatus, "is_active": true, "upgraded_to_supergroup_id": 0]
            case "getChatJoinRequests":
                guard request.int64("chat_id") == Self.groupChat else {
                    return ["@type": "chatJoinRequests", "total_count": 0, "requests": []]
                }
                let joinedAt = Int(Date().timeIntervalSince1970)
                return ["@type": "chatJoinRequests", "total_count": 2,
                        "requests": [["@type": "chatJoinRequest", "user_id": Self.carol,
                                      "date": joinedAt - 900, "bio": "喜欢摄影和旅行，希望加入交流。"],
                                     ["@type": "chatJoinRequest", "user_id": Self.dave,
                                      "date": joinedAt - 3_600, "bio": ""]]]
            case "joinChat":
                if request.int64("chat_id") == Self.joinChat { publicChatJoined = true }
                return ["@type": "chatJoinResultSuccess", "chat_id": request.int64("chat_id")]
            case "processChatJoinRequest":
                return ["@type": "ok"]
            case "getChatMessagePosition": return ["@type": "count", "count": 2]
            case "searchMessages":
                let searchNow = Int(Date().timeIntervalSince1970)
                let page1 = [Self.message(next(), chatID: Self.groupChat, sender: Self.alice,
                                          date: searchNow - 600,
                                          content: Self.text("会议纪要：本周产品评审要点")),
                             Self.message(next(), chatID: Self.privateChat, sender: Self.bob,
                                          date: searchNow - 1_200,
                                          content: Self.text("明天开会讨论会议议程"))]
                let page2 = [Self.message(next(), chatID: Self.groupChat, sender: Self.bob,
                                          date: searchNow - 2_400,
                                          content: Self.text("会议改到下午三点"))]
                if request.string("offset").isEmpty {
                    return ["@type": "foundMessages", "total_count": 3,
                            "messages": page1, "next_offset": "preview-page-2"]
                }
                return ["@type": "foundMessages", "total_count": 3,
                        "messages": page2, "next_offset": ""]
            case "searchChats":
                return ["@type": "chats", "total_count": 0, "chats": []]
            case "searchPublicChats":
                return ["@type": "chats", "total_count": 0, "chats": []]
            case "getPublicPostSearchLimits":
                return ["@type": "publicPostSearchLimits", "daily_free_query_count": 10,
                        "remaining_free_query_count": 0, "next_free_query_in": 3_600,
                        "star_count": 5, "is_current_query_free": false]
            case "searchChatMessages" where ["searchMessagesFilterUnreadMention", "searchMessagesFilterUnreadReaction"]
                .contains((request["filter"] as? [String: Any])?["@type"] as? String ?? ""):
                let mentions = request.object("filter").string("@type") == "searchMessagesFilterUnreadMention"
                let ids = (store?.messages[request.int64("chat_id")] ?? [])
                    .filter { mentions ? $0.containsUnreadMention : $0.unreadReactionCount > 0 }
                    .map(\.id).sorted(by: >)
                return ["@type": "foundChatMessages", "total_count": ids.count,
                        "messages": ids.map { ["@type": "message", "id": $0, "chat_id": request.int64("chat_id")] },
                        "next_from_message_id": 0]
            case "searchChatMessages":
                let filter = (request["filter"] as? [String: Any])?["@type"] as? String
                if filter == "searchMessagesFilterPinned" {
                    let now2 = Int(Date().timeIntervalSince1970)
                    let pinnedA = Self.message(next(), chatID: request.int64("chat_id"), sender: bob, date: now2 - 900,
                                               content: Self.text("下次聚会去哪里？"))
                    let pinnedB = Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now2 - 1_500,
                                               content: Self.text("https://telegram.org 有新版本说明"))
                    return ["@type": "foundChatMessages", "total_count": 2, "messages": [pinnedA, pinnedB],
                            "next_from_message_id": 0]
                }
                let now3 = Int(Date().timeIntervalSince1970)
                let fixtures: [[String: Any]]
                switch filter {
                case "searchMessagesFilterPhotoAndVideo":
                    fixtures = [Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now3 - 300,
                                             content: Self.photo(photoA, width: 1280, height: 960, caption: "")),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: bob, date: now3 - 900,
                                             content: Self.video(photoC, width: 1280, height: 720, duration: 42,
                                                                 size: 4_200_000, name: "海边.mp4", caption: "假期视频")),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now3 - 1_500,
                                             content: Self.photo(photoB, width: 960, height: 1280, caption: "合影")),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: bob, date: now3 - 2_400,
                                             content: Self.photo(photoC, width: 1280, height: 720, caption: ""))]
                case "searchMessagesFilterDocument":
                    fixtures = [Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now3 - 600,
                                             content: Self.document(photoA, name: "项目计划书.pdf", size: 1_240_000)),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: bob, date: now3 - 1_800,
                                             content: Self.document(photoB, name: "预算表.xlsx", size: 86_000,
                                                                    mime: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now3 - 35 * 86_400,
                                             content: Self.document(photoC, name: "会议纪要.docx", size: 45_000,
                                                                    mime: "application/vnd.openxmlformats-officedocument.wordprocessingml.document"))]
                case "searchMessagesFilterUrl":
                    fixtures = [Self.message(next(), chatID: request.int64("chat_id"), sender: bob, date: now3 - 480,
                                             content: Self.linkMessage("https://telegram.org/blog", title: "Telegram 官方博客",
                                                                       site: "telegram.org", description: "最新版本功能说明")),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now3 - 2_100,
                                             content: Self.linkMessage("https://weui.io", title: "WeUI 组件库",
                                                                       site: "weui.io", description: "微信官方基础样式库"))]
                case "searchMessagesFilterVoiceNote":
                    fixtures = [Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now3 - 240,
                                             content: Self.voiceNote(voice, duration: 12, listened: false)),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: bob, date: now3 - 1_200,
                                             content: Self.voiceNote(voice, duration: 34, listened: true, speech: "这是一段语音转文字"))]
                case "searchMessagesFilterAudio":
                    fixtures = [Self.message(next(), chatID: request.int64("chat_id"), sender: bob, date: now3 - 360,
                                             content: Self.audio(voice, title: "夜曲", performer: "周杰伦", duration: 227, size: 5_600_000)),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now3 - 2_700,
                                             content: Self.audio(voice, title: "起风了", performer: "买辣椒也用券", duration: 325, size: 7_800_000))]
                case "searchMessagesFilterAnimation":
                    fixtures = [Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now3 - 420,
                                             content: Self.animation(photoB, width: 320, height: 320, duration: 3, size: 900_000, caption: "开心")),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: bob, date: now3 - 1_600,
                                             content: Self.animation(photoC, width: 480, height: 270, duration: 5, size: 1_400_000))]
                default:
                    let query = request.string("query")
                    fixtures = [Self.message(next(), chatID: request.int64("chat_id"), sender: alice, date: now3 - 300,
                                             content: Self.text("\(query.isEmpty ? "会议" : query)纪要：本周产品评审要点")),
                                Self.message(next(), chatID: request.int64("chat_id"), sender: bob, date: now3 - 1_800,
                                             content: Self.text("明天开会讨论\(query.isEmpty ? "会议" : query)议程"))]
                }
                let query = request.string("query")
                let matching = fixtures.filter { raw in
                    guard !query.isEmpty else { return true }
                    let content = raw.object("content")
                    return [content.object("text").string("text"), content.object("caption").string("text"),
                            content.object("document").string("file_name"), content.object("audio").string("title"),
                            content.object("audio").string("performer")]
                        .contains { $0.localizedCaseInsensitiveContains(query) }
                }
                return ["@type": "foundChatMessages", "total_count": matching.count,
                        "messages": matching, "next_from_message_id": 0]
            case "searchPublicChat":
                let username = request.string("username")
                if username.caseInsensitiveCompare("gifbot") == .orderedSame {
                    return ["@type": "chat", "id": Self.gifBot, "title": "GIF Bot",
                            "type": ["@type": "chatTypePrivate", "user_id": Self.gifBot],
                            "unread_count": 0, "unread_mention_count": 0,
                            "positions": [], "notification_settings": ["mute_for": 0],
                            "can_be_deleted_for_all_users": false]
                }
                return ["@type": "error", "code": 400, "message": "USERNAME_NOT_OCCUPIED"]
            case "getInlineQueryResults":
                let query = request.string("query")
                if !request.string("offset").isEmpty {
                    return ["@type": "inlineQueryResults", "inline_query_id": 7,
                            "button": NSNull(), "results": [], "next_offset": ""]
                }
                let thumb: (String, Int64) -> [String: Any] = { path, size in
                    ["@type": "thumbnail", "format": ["@type": "thumbnailFormatJpeg"],
                     "width": 120, "height": 120, "file": Self.file(path: path, size: size)]
                }
                var results: [[String: Any]] = [
                    ["@type": "inlineQueryResultPhoto", "id": "r-photo", "title": "猫咪照片",
                     "description": "\(query.isEmpty ? "热门" : query) · 1280×960",
                     "photo": ["@type": "photo", "has_sticker": false,
                               "sizes": [["type": "m", "width": 320, "height": 240,
                                          "photo": Self.file(path: photoA, size: 40_000)],
                                         ["type": "y", "width": 1280, "height": 960,
                                          "photo": Self.file(path: photoA, size: 200_000)]]]],
                    ["@type": "inlineQueryResultAnimation", "id": "r-gif", "title": "开心 GIF",
                     "animation": ["@type": "animation", "duration": 3, "width": 320, "height": 240,
                                   "file_name": "happy.gif", "mime_type": "image/gif", "has_sticker": false,
                                   "animation": Self.file(path: photoC, size: 90_000),
                                   "thumbnail": thumb(photoC, 20_000)]],
                    ["@type": "inlineQueryResultArticle", "id": "r-article", "url": "https://telegram.org/blog",
                     "title": "Telegram 官方博客", "description": "https://telegram.org/blog",
                     "thumbnail": thumb(photoB, 20_000)],
                    ["@type": "inlineQueryResultVideo", "id": "r-video", "title": "演示视频",
                     "description": "0:42 · 12.4 MB",
                     "video": ["@type": "video", "width": 1280, "height": 720, "duration": 42,
                               "file_name": "demo.mp4", "mime_type": "video/mp4",
                               "video": Self.file(path: photoC, size: 400_000),
                               "thumbnail": thumb(photoC, 20_000)]],
                    ["@type": "inlineQueryResultSticker", "id": "r-sticker",
                     "sticker": ["@type": "sticker", "width": 200, "height": 200, "emoji": "😀",
                                 "is_animated": false, "is_video": false, "is_premium": false,
                                 "format": ["@type": "stickerFormatWebp"],
                                 "thumbnail": thumb(photoA, 20_000),
                                 "sticker": Self.file(path: photoA, size: 20_000)]],
                    ["@type": "inlineQueryResultVoiceNote", "id": "r-voice", "title": "语音备忘",
                     "voice_note": ["@type": "voiceNote", "duration": 12, "mime_type": "audio/ogg",
                                    "voice": Self.file(path: voice, size: 8_000)]],
                    ["@type": "inlineQueryResultDocument", "id": "r-doc", "title": "会议纪要.pdf",
                     "description": "application/pdf",
                     "document": ["@type": "document", "file_name": "会议纪要.pdf", "mime_type": "application/pdf",
                                  "document": Self.file(path: photoB, size: 60_000),
                                  "thumbnail": thumb(photoB, 20_000)]],
                    ["@type": "inlineQueryResultLocation", "id": "r-loc", "title": "上海人民广场",
                     "location": ["@type": "location", "latitude": 31.2304, "longitude": 121.4737,
                                  "horizontal_accuracy": 0],
                     "thumbnail": thumb(photoA, 20_000)],
                    ["@type": "inlineQueryResultContact", "id": "r-contact",
                     "contact": ["@type": "contact", "phone_number": "+8613800000000", "first_name": "Alice",
                                 "last_name": "", "vcard": "", "user_id": alice],
                     "thumbnail": thumb(photoB, 20_000)],
                ]
                if !query.isEmpty { results = Array(results.prefix(6)) }
                return ["@type": "inlineQueryResults", "inline_query_id": 7,
                        "button": ["@type": "inlineQueryResultsButton", "text": "在 GIF Bot 中搜索",
                                   "type": ["@type": "inlineQueryResultsButtonTypeStartBot", "parameter": "start"]],
                        "results": results, "next_offset": query.isEmpty ? "page2" : ""]
            case "sendInlineQueryResultMessage":
                return ["@type": "message", "id": next(), "chat_id": request.int64("chat_id"),
                        "date": Int(Date().timeIntervalSince1970), "is_outgoing": true,
                        "sender_id": ["@type": "messageSenderUser", "user_id": me],
                        "content": Self.text("（内联结果）")]
            case "getForumTopics":
                let now2 = Int(Date().timeIntervalSince1970)
                return ["@type": "forumTopics", "total_count": 3,
                        "topics": [
                            forumTopic(1, "General", color: 0x6FB9F0, unread: 0,
                                       lastText: "欢迎来到本论坛，请遵守版规。", date: now2 - 600, pinned: true, general: true),
                            forumTopic(7, "产品建议", color: 0x8EEE98, unread: 2,
                                       lastText: "希望增加深色模式下的气泡样式", date: now2 - 120),
                            forumTopic(9, "闲聊灌水", color: 0xFFD67E, unread: 0,
                                       lastText: "今天天气不错", date: now2 - 3_600),
                        ],
                        "next_offset_date": 0, "next_offset_message_id": 0, "next_offset_forum_topic_id": 0]
            case "getForumTopicHistory":
                let now2 = Int(Date().timeIntervalSince1970)
                let topicID = Int32(request.int("forum_topic_id"))
                func topicMessage(_ n: Int, _ sender: Int64, _ value: String, _ ago: Int) -> [String: Any] {
                    ["@type": "message", "id": Int64(topicID) << 20 + Int64(n), "chat_id": forumChat,
                     "date": now2 - ago, "is_outgoing": sender == me,
                     "sender_id": ["@type": "messageSenderUser", "user_id": sender],
                     "content": ["@type": "messageText", "text": ["text": value, "entities": []]],
                     "topic_id": ["@type": "messageTopicForum", "forum_topic_id": topicID]]
                }
                let msgs = [topicMessage(1, alice, "这个话题的第一条消息", 900),
                            topicMessage(2, bob, "同意，另外建议支持表情回应", 600),
                            topicMessage(3, me, "已经记录下来了，感谢反馈！", 300)]
                return ["@type": "messages", "total_count": msgs.count, "messages": msgs]
            case "getCloseFriends":
                previewFriendLoadAttempts += 1
                if discussionPage == "closefriendsloaderror", previewFriendLoadAttempts == 1 {
                    return ["@type": "error", "message": "读取失败，请检查网络后重试"]
                }
                return ["@type": "users", "user_ids": previewCloseFriends, "total_count": previewCloseFriends.count]
            case "getContacts":
                return ["@type": "users", "user_ids": previewContactIDs, "total_count": previewContactIDs.count]
            case "addContact":
                let userID = request.int64("user_id")
                previewContactNames[userID] = request.object("contact").string("first_name")
                if !previewContactIDs.contains(userID) { previewContactIDs.append(userID) }
                return ["@type": "ok"]
            case "removeContacts":
                let removed = Set(request.array("user_ids").compactMap { ($0 as? NSNumber)?.int64Value })
                previewContactIDs.removeAll { removed.contains($0) }
                return ["@type": "ok"]
            case "setCloseFriends":
                previewFriendSaveAttempts += 1
                if discussionPage == "closefriendserror", previewFriendSaveAttempts == 1 {
                    return ["@type": "error", "message": "保存失败，请检查网络后重试"]
                }
                previewCloseFriends = request.array("user_ids").compactMap { ($0 as? NSNumber)?.int64Value }
                return ["@type": "ok"]
            case "getChatPostedToChatPageStories", "getChatArchivedStories":
                let archive = request.string("@type") == "getChatArchivedStories"
                let from = Int32(request.int("from_story_id")), attemptKey = "\(archive):\(from)"
                previewLibraryAttempts[attemptKey, default: 0] += 1
                if (discussionPage == "storylibraryerror" && from == 0 || discussionPage == "storylibrarypageerror" && from != 0), previewLibraryAttempts[attemptKey] == 1 {
                    return ["@type": "error", "message": "网络暂时不可用，请重新读取"]
                }
                if discussionPage == "storylibraryempty" { return ["@type": "stories", "total_count": 0, "stories": [], "pinned_story_ids": []] }
                let poster = request.int64("chat_id")
                let all = (1...11).reversed().map(Int32.init).filter { !previewLibraryDeletedIDs.contains($0) && (archive || previewLibraryPostedIDs.contains($0)) }
                let pins = archive ? [] : previewLibraryPins.filter { all.contains($0) }
                let ordered = pins + all.filter { !pins.contains($0) }
                let start = from == 0 ? 0 : (ordered.firstIndex(of: from).map { $0 + 1 } ?? ordered.count)
                let ids = Array(ordered.dropFirst(start).prefix(min(3, max(1, request.int("limit")))))
                return ["@type": "stories", "total_count": all.count, "stories": ids.map { storyFixture(posterID: poster, storyID: $0) }, "pinned_story_ids": from == 0 ? pins : []]
            case "getOption" where request.string("name") == "pinned_story_count_max":
                return ["@type": "optionValueInteger", "value": 3]
            case "setChatPinnedStories":
                previewPinAttempts += 1
                if discussionPage == "storylibrarypinerror", previewPinAttempts == 1 { return ["@type": "error", "message": "保存置顶失败，请重试"] }
                previewLibraryPins = request.array("story_ids").compactMap { ($0 as? NSNumber)?.int32Value }
                return ["@type": "ok"]
            case "toggleStoryIsPostedToChatPage":
                previewProfileAttempts += 1
                if discussionPage == "storylibrarytoggleerror", previewProfileAttempts == 1 { return ["@type": "error", "message": "保存失败，请重试"] }
                let id = Int32(request.int("story_id"))
                if request.bool("is_posted_to_chat_page") { previewLibraryPostedIDs.insert(id) }
                else { previewLibraryPostedIDs.remove(id); previewLibraryPins.removeAll { $0 == id } }
                return ["@type": "ok"]
            case "deleteStory":
                previewDeleteAttempts += 1
                if discussionPage == "storydeleteerror", previewDeleteAttempts == 1 {
                    return ["@type": "error", "message": "删除失败，请检查网络后重试"]
                }
                previewLibraryDeletedIDs.insert(Int32(request.int("story_id")))
                return ["@type": "ok"]
            case "getStory":
                return storyFixture(posterID: request.int64("story_poster_chat_id"), storyID: Int32(request.int("story_id")))
            case "setStoryPrivacySettings":
                previewPrivacyAttempts += 1
                if discussionPage == "storyprivacyerror", previewPrivacyAttempts == 1 {
                    return ["@type": "error", "message": "保存失败，请检查网络后重试"]
                }
                if let privacy = StoryPrivacy.parse(request.object("privacy_settings")) { previewStoryPrivacy = privacy }
                return ["@type": "ok"]
            case "getStoryInteractions":
                let offset = request.string("offset")
                previewInteractionAttempts[offset, default: 0] += 1
                if (discussionPage == "storyinteractionerror" && offset.isEmpty || discussionPage == "storypageerror" && !offset.isEmpty),
                   previewInteractionAttempts[offset] == 1 {
                    return ["@type": "error", "message": "网络暂时不可用，请重试"]
                }
                if discussionPage == "storyempty" { return ["@type": "storyInteractions", "total_count": 0, "interactions": [], "next_offset": ""] }
                var items = offset.isEmpty
                    ? [storyInteraction(alice, kind: "reaction", age: 60), storyInteraction(bob, age: 180), storyInteraction(alice, kind: "forward", age: 300)]
                    : [storyInteraction(carol, kind: "repost", age: 600), storyInteraction(dave, age: 900)]
                if request.bool("only_contacts") { items = items.filter { [alice, bob].contains($0.object("actor_id").int64("user_id")) } }
                let query = request.string("query")
                if !query.isEmpty {
                    items = items.filter { (store?.userNames[$0.object("actor_id").int64("user_id")] ?? "").localizedCaseInsensitiveContains(query) }
                }
                if request.bool("prefer_forwards") { items.sort { $0.object("type").string("@type") > $1.object("type").string("@type") } }
                return ["@type": "storyInteractions", "total_count": 5, "total_reaction_count": 1, "total_forward_count": 2,
                        "interactions": items, "next_offset": offset.isEmpty && query.isEmpty && !request.bool("only_contacts") ? "story-next" : ""]
            case "postStory":
                previewPostAttempts += 1
                if ["storyposterror", "storyvideoerror"].contains(discussionPage), previewPostAttempts == 1 {
                    return ["@type": "error", "message": "提交失败，请检查网络后重试"]
                }
                previewStoryPrivacy = StoryPrivacy.parse(request.object("privacy_settings")) ?? StoryPrivacy(.contacts)
                @MainActor func postedStory(_ id: Int32) -> [String: Any] {
                    var story = storyFixture(storyID: id)
                    story["caption"] = request["caption"]
                    story["is_posted_to_chat_page"] = request.bool("is_posted_to_chat_page")
                    story["can_be_forwarded"] = !request.bool("protect_content")
                    story["date"] = now
                    story["is_being_posted"] = id < 0
                    if request.object("content").string("@type") == "inputStoryContentVideo" {
                        let content = request.object("content")
                        story["content"] = ["@type": "storyContentVideo", "video": ["duration": content["duration"] ?? 0,
                            "width": 720, "height": 1280, "is_animation": content["is_animation"] ?? false,
                            "video": ["id": 997, "local": ["path": content.object("video").string("path"), "is_downloading_completed": true]]]]
                    }
                    return story
                }
                let posted = postedStory(6)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak store] in
                    store?.handle(["@type": "updateStoryPostSucceeded", "story": posted, "old_story_id": -20])
                }
                return postedStory(-20)
            case "getStoryAvailableReactions":
                return ["@type": "availableReactions",
                        "top_reactions": [["@type": "availableReaction", "type": ["@type": "reactionTypeEmoji", "emoji": "❤"], "needs_premium": false],
                                          ["@type": "availableReaction", "type": ["@type": "reactionTypeEmoji", "emoji": "👍"], "needs_premium": false],
                                          ["@type": "availableReaction", "type": ["@type": "reactionTypeEmoji", "emoji": "🔥"], "needs_premium": false]],
                        "recent_reactions": [], "popular_reactions": [],
                        "allow_custom_emoji": false, "are_tags": false, "unavailability_reason": []]
            case "getChatFolder":
                guard let folder = previewFolders.first(where: { $0.0 == Int32(request.int("chat_folder_id")) }) else {
                    return ["@type": "error", "code": 400, "message": "Invalid chat folder identifier specified"]
                }
                return ["@type": "chatFolder",
                        "name": ["text": ["text": folder.1]], "icon": ["name": "Work"], "color_id": 0,
                        "is_shareable": false, "pinned_chat_ids": [], "included_chat_ids": [groupChat],
                        "excluded_chat_ids": [], "exclude_muted": false, "exclude_read": false,
                        "exclude_archived": false, "include_contacts": false, "include_non_contacts": false,
                        "include_bots": false, "include_groups": false, "include_channels": false]
            case "getChats":
                if request.object("chat_list").string("@type") == "chatListFolder" {
                    let folderID = request.object("chat_list").int("chat_folder_id")
                    let ids: [Int64] = folderID == 2 ? [alice, bob] : folderID == 11 ? [] : [groupChat]
                    return ["@type": "chats", "total_count": ids.count, "chat_ids": ids]
                }
                return nil
            case "loadChats":
                guard mainChatsPaging, request.object("chat_list").string("@type") == "chatListMain" else { return nil }
                mainChatsPageRequests += 1
                switch mainChatsPageRequests {
                case 1:
                    return ["@type": "error", "code": 500, "message": "PREVIEW_CHAT_PAGE_FAILURE"]
                case 2:
                    // TDLib can publish new chats before completing loadChats. Leave a
                    // frame between the update and ok to exercise the footer's retry key.
                    store?.handleEvents([["@type": "updateNewChat", "chat": chat(
                        81_001, "分页成功会话", type: ["@type": "chatTypePrivate", "user_id": 81_001],
                        order: 7_950, unread: 0)]])
                    let extra = request.string("@extra")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak store] in
                        store?.handle(["@type": "ok", "@extra": extra])
                    }
                    return nil
                default:
                    return ["@type": "error", "code": 404, "message": "Not Found"]
                }
            case "getChatFolderChatCount": return ["@type": "count", "count": 1]
            case "getChatFolderDefaultIconName": return ["@type": "chatFolderIcon", "name": "Custom"]
            case "getSavedNotificationSounds": return ["@type": "notificationSounds", "notification_sounds": []]
            case "getSavedMessagesTags":
                return ["@type": "savedMessagesTags",
                        "tags": [["@type": "savedMessagesTag", "tag": ["@type": "reactionTypeEmoji", "emoji": "👍"],
                                  "label": "👍", "count": 5],
                                 ["@type": "savedMessagesTag", "tag": ["@type": "reactionTypeEmoji", "emoji": "❤️"],
                                  "label": "❤️", "count": 3],
                                 ["@type": "savedMessagesTag", "tag": ["@type": "reactionTypeEmoji", "emoji": "🔥"],
                                  "label": "🔥", "count": 2],
                                 ["@type": "savedMessagesTag", "tag": ["@type": "reactionTypeCustomEmoji", "custom_emoji_id": 9001],
                                  "label": "", "count": 1]]]
            case "getCustomEmojiStickers":
                return ["@type": "stickers",
                        "stickers": request.array("custom_emoji_ids").compactMap { value -> [String: Any]? in
                            guard let id = (value as? NSNumber)?.int64Value else { return nil }
                            let image = [photoA, photoB, photoC][Int(abs(id) % 3)]
                            // Pack sticker file IDs are custom_emoji_id + 10000 in the preview.
                            let fileID = id >= 9201 && id <= 9209 ? id + 10000 : id
                            let fullType: [String: Any] = id >= 9201 && id <= 9209
                                ? ["@type": "stickerFullTypeCustomEmoji", "custom_emoji_id": id]
                                : ["@type": "stickerFullTypeRegular", "premium_animation": NSNull()]
                            return ["@type": "sticker", "id": fileID, "set_id": 0, "width": 512, "height": 512,
                                    "emoji": "⭐", "format": ["@type": "stickerFormatWebp"],
                                    "full_type": fullType,
                                    "is_premium": false, "is_animated": false, "is_masked": false,
                                    "is_marker": false, "thumbnail": ["@type": "thumbnail", "format": ["@type": "thumbnailFormatWebp"],
                                                                      "width": 128, "height": 128,
                                                                      "file": file(path: image, size: 4_000)],
                                    "sticker": file(path: image, size: 12_000),
                                    "outline": []]
                        }]
            case "getInstalledStickerSets":
                // Two synthetic custom-emoji packs for the status picker preview.
                return ["@type": "stickerSets",
                        "sets": [["@type": "stickerSet", "id": 9101, "title": "表情包 A", "size": 5,
                                  "is_installed": true, "is_archived": false, "is_official": true,
                                  "is_animated": false, "is_masks": false, "is_viewed": true,
                                  "sticker_type": ["@type": "stickerTypeCustomEmoji"]],
                                 ["@type": "stickerSet", "id": 9102, "title": "表情包 B", "size": 4,
                                  "is_installed": true, "is_archived": false, "is_official": true,
                                  "is_animated": false, "is_masks": false, "is_viewed": true,
                                  "sticker_type": ["@type": "stickerTypeCustomEmoji"]]]]
            case "getStickerSet":
                let setID = request.int64("set_id")
                let emojiIDs: [Int64] = setID == 9101 ? [9201, 9202, 9203, 9204, 9205] : [9206, 9207, 9208, 9209]
                return ["@type": "stickerSet",
                        "id": setID, "title": setID == 9101 ? "表情包 A" : "表情包 B",
                        "stickers": emojiIDs.map { id in
                            let image = [photoA, photoB, photoC][Int(abs(id) % 3)]
                            return ["@type": "sticker", "id": id + 10000, "set_id": setID,
                                    "width": 512, "height": 512, "emoji": "⭐",
                                    "format": ["@type": "stickerFormatWebp"],
                                    "full_type": ["@type": "stickerFullTypeCustomEmoji",
                                                  "custom_emoji_id": id],
                                    "is_premium": false, "is_animated": false, "is_masked": false,
                                    "is_marker": false,
                                    "thumbnail": ["@type": "thumbnail", "format": ["@type": "thumbnailFormatWebp"],
                                                  "width": 128, "height": 128,
                                                  "file": file(path: image, size: 4_000)],
                                    "sticker": file(path: image, size: 12_000), "outline": []]
                        }]
            case "getRecentEmojiStatuses":
                return ["@type": "emojiStatuses",
                        "emoji_statuses": [emojiStatus(9001), emojiStatus(9002)]]
            case "getDefaultEmojiStatuses":
                return ["@type": "emojiStatusCustomEmojis",
                        "custom_emoji_ids": [9001, 9002, 9003, 9004, 9005, 9006, 9007, 9008]]
            case "getThemedEmojiStatuses":
                return ["@type": "emojiStatusCustomEmojis",
                        "custom_emoji_ids": [9009, 9010]]
            case "setEmojiStatus":
                return ["@type": "ok"]
            case "searchSavedMessages":
                let now3 = Int(Date().timeIntervalSince1970)
                let texts = ["稍后要看的文章：https://telegram.org/blog", "会议纪要：本周产品评审要点",
                             "旅行清单：护照、充电器、转换插头", "读书笔记：原子习惯第三章"]
                let items = texts.enumerated().map { index, value in
                    message(next(), chatID: savedChat, sender: me, date: now3 - 600 * (index + 1),
                            content: text(value))
                }
                return ["@type": "foundChatMessages", "total_count": items.count,
                        "messages": items, "next_from_message_id": 0]
            case "loadSavedMessagesTopics":
                // TDLib answers 404 once every topic has been delivered through updateSavedMessagesTopic.
                return ["@type": "error", "code": 404, "message": "Not Found"]
            case "getSavedMessagesTopicHistory":
                let topicID = request.int64("saved_messages_topic_id")
                let now4 = Int(Date().timeIntervalSince1970)
                let texts: [String]
                switch topicID {
                case 1: texts = ["读书笔记：原子习惯第三章", "读书笔记：原子习惯第二章"]
                case 2: texts = ["会议纪要：本周产品评审要点", "会议纪要：上周迭代回顾"]
                default: texts = ["稍后要看的文章：https://telegram.org/blog"]
                }
                let items = texts.enumerated().map { index, value in
                    message(next(), chatID: savedChat, sender: me, date: now4 - 600 * (index + 1),
                            content: text(value))
                }
                return ["@type": "messages", "total_count": items.count, "messages": items]
            case "toggleSavedMessagesTopicIsPinned":
                return ["@type": "ok"]
            case "getStarPaymentOptions":
                return ["@type": "starPaymentOptions", "options": [
                    ["@type": "starPaymentOption", "currency": "USD", "amount": 199, "star_count": 100,
                     "store_product_id": "org.telegram.stars.100", "is_additional": false],
                    ["@type": "starPaymentOption", "currency": "USD", "amount": 499, "star_count": 250,
                     "store_product_id": "org.telegram.stars.250", "is_additional": false],
                    ["@type": "starPaymentOption", "currency": "USD", "amount": 999, "star_count": 500,
                     "store_product_id": "org.telegram.stars.500", "is_additional": false],
                    ["@type": "starPaymentOption", "currency": "USD", "amount": 1999, "star_count": 1000,
                     "store_product_id": "org.telegram.stars.1000", "is_additional": true]
                ]]
            case "getStarTransactions":
                if ProcessInfo.processInfo.arguments.contains("-WegramPreviewStarsFailure") {
                    return ["@type": "error", "code": 500, "message": "Synthetic Stars failure"]
                }
                let starNow = Int(Date().timeIntervalSince1970)
                func starTxn(_ id: String, _ count: Int64, _ type: String, _ age: Int, refund: Bool = false) -> [String: Any] {
                    ["@type": "starTransaction", "id": id,
                     "star_amount": ["@type": "starAmount", "star_count": count, "nanostar_count": 0],
                     "is_refund": refund, "date": starNow - age, "type": ["@type": type]]
                }
                return ["@type": "starTransactions",
                        "star_amount": ["@type": "starAmount", "star_count": 1_250, "nanostar_count": 0],
                        "transactions": [
                            starTxn("txn-1", 250, "starTransactionTypeAppStoreDeposit", 3_600),
                            starTxn("txn-2", -50, "starTransactionTypeBotInvoicePurchase", 7_200),
                            starTxn("txn-3", 100, "starTransactionTypeUserDeposit", 86_400),
                            starTxn("txn-4", -25, "starTransactionTypeChannelPaidReactionSend", 172_800, refund: true),
                            starTxn("txn-5", -100, "starTransactionTypeGiftPurchase", 259_200),
                            starTxn("txn-6", 15, "starTransactionTypeAffiliateProgramCommission", 345_600)
                        ],
                        "next_offset": "preview-page-2"]
            case "getAvailableGifts":
                @MainActor func previewGift(_ id: Int64, _ title: String, _ stars: Int64, resale: Int, minResale: Int64) -> [String: Any] {
                    ["@type": "availableGift", "resale_count": resale, "min_resale_star_count": minResale,
                     "title": title,
                     "gift": ["@type": "gift", "id": id, "publisher_chat_id": 0, "star_count": stars,
                              "default_sell_star_count": stars, "upgrade_star_count": 0,
                              "upgrade_variant_count": 0, "has_colors": false, "is_for_birthday": false,
                              "is_premium": false, "next_send_date": 0, "first_send_date": 0, "last_send_date": 0,
                              "sticker": ["@type": "sticker", "id": id * 10, "set_id": 0, "width": 512, "height": 512,
                                          "emoji": "🎁", "format": ["@type": "stickerFormatWebp"],
                                          "full_type": ["@type": "stickerFullTypeRegular", "premium_animation": NSNull()],
                                          "is_premium": false, "is_animated": false, "is_masked": false,
                                          "is_marker": false,
                                          "thumbnail": ["@type": "thumbnail", "format": ["@type": "thumbnailFormatWebp"],
                                                        "width": 128, "height": 128,
                                                        "file": file(path: photoC, size: 4_000)],
                                          "sticker": file(path: photoC, size: 12_000), "outline": []]]]
                }
                return ["@type": "availableGifts", "gifts": [
                    previewGift(5_170_000_000_000_001, "星星", 50, resale: 1_024, minResale: 60),
                    previewGift(5_170_000_000_000_002, "爱心", 100, resale: 0, minResale: 0),
                    previewGift(5_170_000_000_000_003, "生日蛋糕", 500, resale: 512, minResale: 650)
                ]]
            case "getChatStatistics":
                return request.int64("chat_id") == Self.channelChat
                    ? Self.previewChannelStatistics() : Self.previewSupergroupStatistics()
            case "getStatisticalGraph":
                return Self.previewStatisticsGraph(token: request.string("token"))
            case "getMessageStatistics":
                return Self.previewMessageStatistics()
            case "getMessagePublicForwards":
                return Self.previewMessagePublicForwards(offset: request.string("offset"))
            case "getStoryStatistics":
                return Self.previewStoryStatistics()
            case "getPollVoteStatistics":
                return Self.previewPollVoteStatistics()
            case "getScopeNotificationSettings":
                return ["@type": "scopeNotificationSettings", "mute_for": 0, "sound_id": -1, "show_preview": true,
                        "use_default_mute_stories": true, "mute_stories": false, "story_sound_id": -1,
                        "show_story_poster": true, "disable_pinned_message_notifications": false,
                        "disable_mention_notifications": false]
            case "setChatNotificationSettings", "setScopeNotificationSettings": return ["@type": "ok"]
            case "getUserPrivacySettingRules":
                return ["@type": "userPrivacySettingRules", "rules": [["@type": "userPrivacySettingRuleAllowContacts"]]]
            case "getPasswordState":
                return ["@type": "passwordState", "has_password": false, "password_hint": "",
                        "has_recovery_email_address": false, "has_passport_data": false,
                        "login_email_address_pattern": "", "pending_reset_date": 0]
            case "getPremiumState":
                return ["@type": "premiumState",
                        "state": ["text": "你尚未订阅 Telegram Premium。", "entities": []],
                        "payment_options": [
                            ["@type": "premiumStatePaymentOption", "is_current": false, "is_upgrade": false,
                             "last_transaction_id": "",
                             "payment_option": ["@type": "premiumPaymentOption", "currency": "USD", "amount": 499,
                                                "discount_percentage": 0, "month_count": 1, "store_product_id": "",
                                                "payment_link": ["@type": "internalLinkTypePremiumFeaturesPage", "referrer": "settings"]]],
                            ["@type": "premiumStatePaymentOption", "is_current": false, "is_upgrade": false,
                             "last_transaction_id": "",
                             "payment_option": ["@type": "premiumPaymentOption", "currency": "USD", "amount": 3999,
                                                "discount_percentage": 33, "month_count": 12, "store_product_id": "",
                                                "payment_link": ["@type": "internalLinkTypePremiumFeaturesPage", "referrer": "settings"]]]],
                        "animations": [], "business_animations": []]
            case "getPremiumFeatures":
                let featureTypes = ["premiumFeatureIncreasedLimits", "premiumFeatureIncreasedUploadFileSize",
                                    "premiumFeatureVoiceRecognition", "premiumFeatureDisabledAds",
                                    "premiumFeatureProfileBadge", "premiumFeatureSavedMessagesTags"]
                let limits: [[String: Any]] = [
                    ["@type": "premiumLimit", "type": ["@type": "premiumLimitTypeSupergroupCount"], "default_value": 500, "premium_value": 1000],
                    ["@type": "premiumLimit", "type": ["@type": "premiumLimitTypePinnedChatCount"], "default_value": 5, "premium_value": 10],
                    ["@type": "premiumLimit", "type": ["@type": "premiumLimitTypeFavoriteStickerCount"], "default_value": 5, "premium_value": 10],
                    ["@type": "premiumLimit", "type": ["@type": "premiumLimitTypeChatFolderCount"], "default_value": 10, "premium_value": 20],
                    ["@type": "premiumLimit", "type": ["@type": "premiumLimitTypeMessageTextLength"], "default_value": 4096, "premium_value": 4096]]
                return ["@type": "premiumFeatures",
                        "features": featureTypes.map { ["@type": $0] },
                        "limits": limits,
                        "payment_link": ["@type": "internalLinkTypePremiumFeaturesPage", "referrer": "settings"]]
            case "getBlockedMessageSenders":
                return ["@type": "messageSenders", "total_count": 0, "senders": []]
            case "getCallbackQueryAnswer":
                return ["@type": "callbackQueryAnswer", "text": "已确认", "show_alert": false, "url": ""]
            case "getLoginUrlInfo":
                return ["@type": "loginUrlInfoOpen", "url": "https://telegram.org", "skip_confirmation": true]
            case "getLoginUrl":
                return ["@type": "httpUrl", "url": "https://telegram.org"]
            case "sharePhoneNumber":
                return ["@type": "ok"]
            case "getMessageThread":
                return ["@type": "messageThreadInfo", "chat_id": channelChat, "message_thread_id": channelPostID,
                        "reply_info": ["reply_count": threadReplies.count, "recent_replier_ids": [],
                                       "last_read_inbox_message_id": 0, "last_read_outbox_message_id": 0,
                                       "last_message_id": 0],
                        "unread_message_count": 0,
                        "messages": [last[channelChat] ?? [:]] + threadReplies]
            case "getMessageThreadHistory":
                if request.int64("from_message_id") == 0 {
                    return ["@type": "messages", "total_count": threadReplies.count, "messages": threadReplies]
                }
                return ["@type": "messages", "total_count": threadReplies.count, "messages": []]
            case "getStorageStatistics":
                return ["@type": "storageStatistics", "size": 268_435_456, "count": 187,
                        "by_chat": [
                            ["chat_id": groupChat, "size": 134_217_728, "count": 128, "by_file_type": [
                                ["file_type": ["@type": "fileTypePhoto"], "size": 67_108_864, "count": 64],
                                ["file_type": ["@type": "fileTypeVideo"], "size": 50_331_648, "count": 24],
                                ["file_type": ["@type": "fileTypeDocument"], "size": 8_388_608, "count": 8],
                                ["file_type": ["@type": "fileTypeVoiceNote"], "size": 8_388_608, "count": 32]]],
                            ["chat_id": privateChat, "size": 67_108_864, "count": 35, "by_file_type": [
                                ["file_type": ["@type": "fileTypePhoto"], "size": 41_943_040, "count": 20],
                                ["file_type": ["@type": "fileTypeVideo"], "size": 12_582_912, "count": 4],
                                ["file_type": ["@type": "fileTypeDocument"], "size": 8_388_608, "count": 3],
                                ["file_type": ["@type": "fileTypeVoiceNote"], "size": 4_194_304, "count": 8]]],
                            ["chat_id": channelChat, "size": 58_720_256, "count": 20, "by_file_type": [
                                ["file_type": ["@type": "fileTypeVideo"], "size": 33_554_432, "count": 8],
                                ["file_type": ["@type": "fileTypePhoto"], "size": 16_777_216, "count": 8],
                                ["file_type": ["@type": "fileTypeDocument"], "size": 8_388_608, "count": 4]]],
                            ["chat_id": 0, "size": 8_388_608, "count": 4, "by_file_type": [
                                ["file_type": ["@type": "fileTypePhoto"], "size": 4_194_304, "count": 2],
                                ["file_type": ["@type": "fileTypeVoiceNote"], "size": 4_194_304, "count": 2]]]]]
            case "getAutoDownloadSettingsPresets":
                func preset(_ enabled: Bool, _ photo: Int, _ video: Int64, _ other: Int64) -> [String: Any] {
                    ["@type": "autoDownloadSettings", "is_auto_download_enabled": enabled,
                     "max_photo_file_size": photo, "max_video_file_size": video, "max_other_file_size": other,
                     "video_upload_bitrate": 0, "preload_large_videos": enabled, "preload_next_audio": true,
                     "preload_stories": false, "use_less_data_for_calls": false]
                }
                return ["@type": "autoDownloadSettingsPresets",
                        "low": preset(false, 0, 0, 0),
                        "medium": preset(true, 1_048_576, 10_485_760, 1_048_576),
                        "high": preset(true, 10_485_760, 104_857_600, 10_485_760)]
            case "getNetworkStatistics":
                return ["@type": "networkStatistics", "since_date": now - 86_400,
                        "entries": [["@type": "networkStatisticsEntryFile",
                                     "file_type": ["@type": "fileTypePhoto"], "network_type": ["@type": "networkTypeWiFi"],
                                     "sent_bytes": 1_048_576, "received_bytes": 52_428_800],
                                    ["@type": "networkStatisticsEntryFile",
                                     "file_type": ["@type": "fileTypeVideo"], "network_type": ["@type": "networkTypeMobile"],
                                     "sent_bytes": 0, "received_bytes": 209_715_200]]]
            case "optimizeStorage":
                return ["@type": "storageStatistics", "size": 0, "count": 0, "by_chat": []]
            case "getMessageLinkInfo":
                return ["@type": "messageLinkInfo", "is_public": true, "chat_id": channelChat,
                        "topic_id": ["@type": "messageTopicForum", "forum_topic_id": 0],
                        "message": last[channelChat] ?? [:], "media_timestamp": 0,
                        "checklist_task_id": 0, "poll_option_id": "", "for_album": false]
            case "checkChatInviteLink":
                return ["@type": "chatInviteLinkInfo", "chat_id": groupChat, "accessible_for": 0,
                        "type": ["@type": "inviteLinkChatTypeSupergroup"],
                        "title": "Wegram 测试群",
                        "photo": ["@type": "chatPhotoInfo", "small": ["@type": "file", "id": 0],
                                  "big": ["@type": "file", "id": 0], "has_animation": false, "is_personal": false],
                        "accent_color_id": 0, "description": "这是一个用于预览的群组", "member_count": 28,
                        "member_user_ids": [], "creates_join_request": false, "is_public": false]
            case "checkChatFolderInviteLink":
                return ["@type": "chatFolderInviteLinkInfo",
                        "chat_folder_info": ["@type": "chatFolderInfo", "id": 0,
                            "name": ["@type": "chatFolderName",
                                     "text": ["@type": "formattedText", "text": "Wegram 精选", "entities": []],
                                     "animate_custom_emoji": false],
                            "icon": ["@type": "chatFolderIcon", "name": "Favorite"],
                            "color_id": -1, "is_shareable": true, "has_my_invite_links": false],
                        "missing_chat_ids": [groupChat, channelChat, forumChat],
                        "added_chat_ids": [privateChat]]
            case "addChatFolderByInviteLink":
                return ["@type": "ok"]
            case "joinChatByInviteLink":
                return ["@type": "chatJoinResultSuccess", "chat_id": groupChat]
            case "getMessageLink":
                return ["@type": "messageLink", "link": "https://t.me/wegram_preview/1", "is_public": true]
            case "createPrivateChat":
                let userID = discussionPage.hasPrefix("storylibrary") ? request.int64("user_id") : alice
                return chat(userID, userID == me ? "我的收藏" : "Alice", type: ["@type": "chatTypePrivate", "user_id": userID],
                            order: 9_000, unread: 0)
            case "markChecklistTasksAsDone", "approveSuggestedPost", "declineSuggestedPost": return ["@type": "ok"]
            case "addChatMember": return ["@type": "failedToAddMembers", "failed_to_add_members": []]
            case "removeChatActionBar", "closeWebApp", "sendWebAppData": return ["@type": "ok"]
            case "openWebApp":
                return ["@type": "webAppInfo", "launch_id": 42,
                        "url": ["@type": "webAppUrl", "url": browserPageURL().absoluteString,
                                "require_same_origin": false]]
            case "getWebAppUrl":
                return ["@type": "webAppUrl", "url": browserPageURL().absoluteString,
                        "require_same_origin": false]
            case "getTonWalletTransaction" where ProcessInfo.processInfo.arguments.contains("-WegramPreviewGramTransfer"):
                return ["@type": "tonWalletTransaction", "id": request.string("transaction_id"),
                          "date": now - (request.string("transaction_id") == "preview-gram-plain" ? 119 : 59),
                          "fee_amount": 0, "state": ["@type": "tonWalletTransactionStateSucceeded", "tx_hash": "preview-hash"]]
            case "getChatHistory":
                if scrollProbe, request.int64("chat_id") == groupChat {
                    let anchor = request.int64("from_message_id")
                    let index = anchor == 0 ? 0 : (pagedHistory.firstIndex { $0.int64("id") <= anchor } ?? pagedHistory.count)
                    let start = max(0, index + request.int("offset"))
                    let page = Array(pagedHistory.dropFirst(start).prefix(historyStress ? 10 : 20))
                    if historyStress, anchor != 0 {
                        let response: [String: Any] = ["@type": "messages", "messages": page, "@extra": request["@extra"] ?? ""]
                        if !historyStressLiveSent {
                            historyStressLiveSent = true
                            let live = message(next(), chatID: groupChat, sender: bob, date: now + 1,
                                               content: text("分页期间收到的实时消息"))
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                ScrollTrace.log("stressLiveMessage")
                                store?.handle(["@type": "updateNewMessage", "message": live])
                            }
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            store?.handle(response)
                            for message in page {
                                let sizes = message.object("content").object("photo").array("sizes")
                                guard let size = sizes.first as? [String: Any],
                                      let file = historyStressFiles[size.object("photo").int64("id")] else { continue }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                    ScrollTrace.log("stressFileComplete")
                                    store?.handle(["@type": "updateFile", "file": file])
                                }
                            }
                        }
                        return nil
                    }
                    return ["@type": "messages", "messages": page]
                }
                if request.string("@extra") == "saved-picker" {
                    let now2 = Int(Date().timeIntervalSince1970)
                    let savedA = Self.message(next(), chatID: privateChat, sender: me, date: now2 - 300,
                                              content: Self.text("稍后要看的文章：https://telegram.org/blog"))
                    let savedB = Self.message(next(), chatID: privateChat, sender: me, date: now2 - 7_200,
                                              content: Self.text("会议纪要：本周产品评审要点"))
                    return ["@type": "messages", "total_count": 2, "messages": [savedA, savedB]]
                }
                return nil
            case "getChatScheduledMessages":
                let sentAt = now + 3_600
                var scheduled = message(next(), chatID: privateChat, sender: me, date: 0, content: text("这条消息将在稍后自动发送"))
                scheduled["scheduling_state"] = ["@type": "messageSchedulingStateSendAtDate",
                                                 "send_date": sentAt, "repeat_period": 0]
                return ["@type": "messages", "total_count": 1, "messages": [scheduled]]
            default: return nil
            }
        }
        // "-WegramPreviewNoStories" drops the active-story events so the empty story
        // entry (no top-bar button) can be checked.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewNoStories") {
            events = events.filter { $0["@type"] as? String != "updateChatActiveStories" }
        }
        // "-WegramPreviewForumTyping" shows topic-scoped typing activity in the forum header.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewForumTyping") {
            events.append(["@type": "updateChatAction", "chat_id": forumChat,
                           "topic_id": ["@type": "messageTopicForum", "forum_topic_id": 7],
                           "sender_id": ["@type": "messageSenderUser", "user_id": alice],
                           "action": ["@type": "chatActionTyping"]])
        }
        // "-WegramPreviewUserOffline" exercises updateUserStatus after the initial user object.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewUserOffline") {
            events.append(["@type": "updateUserStatus", "user_id": alice,
                           "status": ["@type": "userStatusOffline", "was_online": now - 900]])
        }
        // "-WegramPreviewScopeMute" mutes group chats through updateScopeNotificationSettings.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewScopeMute") {
            events.append(["@type": "updateScopeNotificationSettings",
                           "scope": ["@type": "notificationSettingsScopeGroupChats"],
                           "notification_settings": ["@type": "scopeNotificationSettings",
                                                     "mute_for": Int(Int32.max), "sound_id": -1, "show_preview": true,
                                                     "use_default_mute_stories": true, "mute_stories": false,
                                                     "story_sound_id": -1, "show_story_poster": true,
                                                     "disable_pinned_message_notifications": false,
                                                     "disable_mention_notifications": false]])
        }
        // Present the requested page before the preview store emits its initial updates, so the
        // static previewPage value is picked up by RootView's next body evaluation.
        // A previous simulator launch may leave a stored page; only present a page
        // explicitly requested by this launch, otherwise it can cover chat previews.
        previewPage = ProcessInfo.processInfo.arguments.contains("-WegramPreviewPage")
            ? UserDefaults.standard.string(forKey: "WegramPreviewPage") : nil
        if ["storyfailed", "storyrecovered", "storylibraryfailed"].contains(previewPage ?? "") {
            var media = TelegramMediaDraft(url: URL(fileURLWithPath: photoA), isVideo: false)
            media.caption = "继续编辑这条未发布的动态"; media.photo.crop = .story; media.photo.brightness = 0.1
            let source = StoryUploadDraft(media: media, privacy: StoryPrivacy(.selectedUsers, userIDs: [bob]),
                options: .init(protectContent: true, keepOnProfile: true))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("preview-story-recovery", isDirectory: true)
            try? FileManager.default.removeItem(at: directory)
            if let retained = try? source.retained(in: directory) {
                store.failedStoryDrafts = [FailedStoryDraft(id: StoryFullID(posterChatID: me, storyID: -90), draft: retained,
                    message: "动态上传失败：网络连接中断", date: Date())]
            }
        }
        let promptType: String? = ["chatprompt": "chatActionBarReportAddBlock", "archivedchatprompt": "chatActionBarReportAddBlock",
                                   "addcontactprompt": "chatActionBarAddContact", "reportprompt": "chatActionBarReportSpam",
                                   "sharephone": "chatActionBarSharePhoneNumber", "joincontext": "chatActionBarJoinRequest"][previewPage ?? ""]
        if promptType != nil {
            // These previews represent a regular user; the bot keyboard is exercised separately.
            events.removeAll { $0.string("@type") == "updateChatReplyMarkup" && $0.int64("chat_id") == privateChat }
            if ["chatprompt", "archivedchatprompt", "addcontactprompt"].contains(previewPage ?? ""), let index = events.firstIndex(where: {
                $0.string("@type") == "user" && $0.int64("id") == alice
            }) { events[index]["is_contact"] = false }
        }
        if isChannelOwnerPreview {
            events.append(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 456,
                "is_channel": true, "status": Self.creatorStatus]])
        }
        if isDirectPreview {
            events.append(Self.chat(directChat, "Wegram 频道私信", type: ["@type": "chatTypeSupergroup", "supergroup_id": 790, "is_channel": false], order: 0, unread: 2))
            events.append(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 790,
                "is_direct_messages_group": true, "is_administered_direct_messages_group": directAdmin,
                "status": Self.memberStatus]])
            events.append(["@type": "updateSupergroup", "supergroup": ["@type": "supergroup", "id": 456,
                "is_channel": true, "has_direct_messages_group": true, "paid_message_star_count": directStars,
                "status": isChannelOwnerPreview ? Self.creatorStatus : Self.memberStatus]])
        }
        store.loadPreview(events)
        if fileStatesPreview {
            store.downloadFile(98_002)
            var resource = file(id: 98_002, path: nil, size: 2_450_000)
            var local = resource.object("local")
            local["is_downloading_active"] = true
            local["downloaded_size"] = 980_000
            resource["local"] = local
            store.handle(["@type": "updateFile", "file": resource])
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewCallOverSheet") { store.openStars() }
        if let phase = UserDefaults.standard.string(forKey: "WegramPreviewCall") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let state: CallPhase = phase == "incoming" ? .incoming
                    : phase == "ended" ? .ended(reason: "已挂断")
                    : phase == "active" ? .active(connectedAt: Date().addingTimeInterval(-65))
                    : phase == "reconnecting" ? .reconnecting : .dialing
                store.callManager.preview(phase: state, video: ProcessInfo.processInfo.arguments.contains("-WegramPreviewCallVideo"))
            }
        }
        if discussionPage.hasPrefix("story") {
            store.handle(["@type": "updateStory", "story": storyFixture()])
            if discussionPage.hasPrefix("storydelete"),
               let index = store.storyPosters.firstIndex(where: { $0.chatID == me }) {
                store.storyPosters[index].stories.append(StoryInfoItem(id: 6, date: Date(timeIntervalSince1970: TimeInterval(now - 1200)), isForCloseFriends: false, isLive: false))
                store.handle(["@type": "updateStory", "story": storyFixture(storyID: 6)])
            }
        }
        if let promptType {
            store.handle(["@type": "updateChatActionBar", "chat_id": privateChat,
                          "action_bar": ["@type": promptType, "title": "Wegram 产品交流群", "is_channel": false,
                                         "can_unarchive": previewPage == "archivedchatprompt",
                                         "request_date": Int(Date().timeIntervalSince1970) - 3600,
                                         "account_info": ["registration_year": 2023, "registration_month": 8, "phone_number_country_code": "TW"]]])
        }
        let chatArgument = UserDefaults.standard.string(forKey: "WegramPreviewChat")
        let target = chatArgument == "bot" ? gifBot : (chatArgument == "private" || fileStatesPreview) ? privateChat
            : (chatArgument == "official" ? officialChat
               : (chatArgument == "group" ? groupChat
                  : (chatArgument == "channel" ? channelChat
                     : (chatArgument == "forum" ? forumChat
                        : (chatArgument == "secret" ? secretChat
                           : (chatArgument == "saved" ? savedChat
                              : (chatArgument == "join" ? joinChat : nil)))))))
        if let target {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { store.requestedChatID = target }
        }
        if let target, ProcessInfo.processInfo.arguments.contains("-WegramPreviewScrollLatest") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { store.navigateHistory(in: target, to: .latest) }
        }
        if let target, ProcessInfo.processInfo.arguments.contains("-WegramPreviewJumpGift"),
           let id = Self.richGiftID {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                store.navigateHistory(in: target, to: .message(id, offset: nil, highlight: false))
            }
        }
        if let target, ProcessInfo.processInfo.arguments.contains("-WegramPreviewJumpGiveaway"),
           let id = Self.richGiveawayID {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                store.navigateHistory(in: target, to: .message(id, offset: nil, highlight: false))
            }
        }
        if let target, ProcessInfo.processInfo.arguments.contains("-WegramPreviewJumpFactCheck"),
           let id = Self.richFactCheckID {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                store.navigateHistory(in: target, to: .message(id, offset: nil, highlight: false))
            }
        }
        if let target, ProcessInfo.processInfo.arguments.contains("-WegramPreviewJumpChecklist"),
           let id = Self.richChecklistID {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                store.navigateHistory(in: target, to: .message(id, offset: nil, highlight: false))
            }
        }
        if !ProcessInfo.processInfo.arguments.contains("-WegramPreviewGallery") { galleryMessageID = nil }
        threadMessageID = ProcessInfo.processInfo.arguments.contains("-WegramPreviewThread") ? channelPostID : nil
        // "-WegramPreviewQrLogin" forces the QR-code login screen (no account needed).
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewQrLogin") {
            store.stage = .qrCode
            store.qrCodeLink = "tg://login?token=WegramPreviewToken0000000000000000000000"
        }
        // Login-state previews for the password / recovery / registration / premium gates.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewLoginPassword") {
            store.stage = .password
            store.passwordHint = "常用密码"
            store.hasPasswordRecoveryEmail = true
            store.passwordRecoveryPattern = "l***@gmail.com"
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewLoginRecovery") {
            store.stage = .passwordRecoveryCode
            store.passwordRecoveryPattern = "l***@gmail.com"
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewLoginRegistration") {
            store.stage = .registration
            store.registrationMinUserAge = 13
            store.registrationTermsText = "欢迎使用 Telegram。注册即表示你同意 Telegram 服务条款与隐私政策，并确认已年满 13 岁。"
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewLoginPremium") {
            store.stage = .premiumRequired
            store.premiumLoginDays = 30
            store.premiumLoginSupportEmail = "premium@telegram.org"
            store.premiumLoginSupportSubject = "Premium 登录问题"
        }
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewTermsUpdate") {
            store.termsUpdate = TermsOfServicePrompt(
                id: "preview",
                text: "Telegram 服务条款已更新。继续使用 Wegram 即表示你接受更新后的服务条款、隐私政策以及社区准则。",
                minUserAge: 13)
        }
        // "-WegramPreviewDeepLink tg://join?invite=…" exercises the real deep-link path.
        if let link = UserDefaults.standard.string(forKey: "WegramPreviewDeepLink"),
           let url = URL(string: link) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { store.handleDeepLink(url) }
        }
        // "-WegramPreviewBrowser" opens the in-app browser on a local page.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewBrowser") {
            let page = browserPageURL()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                store.browserRequest = BrowserRequest(url: page, title: "Wegram 网页")
            }
        }
        // "-WegramPreviewMiniApp" exercises the TDLib openWebApp -> webAppInfo path.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewMiniApp") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                store.openWebApp(url: "https://example.com/app", chatID: privateChat,
                                 botUserID: alice, buttonText: "打开小程序")
            }
        }
        // "-WegramPreviewStars" opens the Telegram Stars screen (getStarPaymentOptions / getStarTransactions / getAvailableGifts).
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewStars") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                store.openStars()
            }
        }
        // "-WegramPreviewStatistics" opens the channel / supergroup statistics page.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewStatistics") {
            previewPage = "stats"
        }
        // "-WegramPreviewMessageStatistics" opens a channel post's message statistics page.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewMessageStatistics") {
            previewPage = "messagestats"
        }
        // "-WegramPreviewStoryStatistics" opens a story's statistics page.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewStoryStatistics") {
            previewPage = "storystats"
        }
        // "-WegramPreviewPollStatistics" opens a poll's vote statistics page.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewPollStatistics") {
            previewPage = "pollstats"
        }
        // "-WegramPreviewAutoJoin" runs the public-chat join action so the result state can be checked.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewAutoJoin") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { store.joinChat(joinChat) }
        }
        // "-WegramPreviewFolderInvite" resolves a folder invite link through the real deep-link flow.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewFolderInvite") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                store.handleDeepLink(URL(string: "https://t.me/addlist/wegram_preview")!)
            }
        }
        // "-WegramPreviewApproveJoinRequest" approves the first applicant on the 入群申请 page.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewApproveJoinRequest") {
            func approveFirstRequest(attempt: Int) {
                guard attempt < 20 else { return }
                if store.joinRequests[groupChat]?.isEmpty == false {
                    store.processJoinRequest(in: groupChat, userID: carol, approve: true)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { approveFirstRequest(attempt: attempt + 1) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { approveFirstRequest(attempt: 0) }
        }
        // "-WegramPreviewSystemNotification" asks for notification permission and posts the
        // background-style system notification for the group chat with a generated avatar.
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewSystemNotification") {
            let avatar = writeImage(color: .systemGreen, size: CGSize(width: 160, height: 160), label: "群")
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard granted else { return }
                // UI automation may need longer than a manual check to launch/background the app.
                let delay = max(5, UserDefaults.standard.double(forKey: "WegramPreviewSystemNotificationDelay"))
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    store.previewSystemNotification(chatID: groupChat, avatarPath: avatar, preview: "Alice: 晚上一起吃饭吗？")
                }
            }
        }
        // "-WegramPreviewServiceNotification" injects a Telegram service notification (updateServiceNotification).
        if ProcessInfo.processInfo.arguments.contains("-WegramPreviewServiceNotification") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                store.handle(["@type": "updateServiceNotification", "type": "update",
                              "content": ["@type": "messageText",
                                          "text": ["text": "新版本 Wegram 1.2 已发布，包含性能改进与错误修复。",
                                                   "entities": []]]])
            }
        }
    }

    /// A local HTML page so the in-app browser can be checked without network access.
    private static func browserPageURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wegram-preview-page.html")
        let html = """
        <!doctype html><html lang="zh"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Wegram 网页</title>
        <style>body{font-family:-apple-system;margin:0;padding:24px;color:#111}
        h1{font-size:22px}p{font-size:15px;color:#555;line-height:1.6}</style></head>
        <body><h1>Wegram 内置浏览器</h1>
        <p>这是用于预览本地页面的占位内容。真实链接会在同一个 WKWebView 中加载。</p>
        <p><a href="https://t.me/wegram_preview">打开 Telegram 链接</a></p>
        <script>
        if (window.TelegramWebviewProxy) {
          document.title = 'Wegram 小程序';
          document.querySelector('h1').textContent = '小程序交互预览';
          document.querySelector('p').textContent = '页面已接入主题、主按钮和原生弹窗。点击底部按钮可确认操作。';
          TelegramWebviewProxy.postEvent('web_app_ready', '{}');
          TelegramWebviewProxy.postEvent('web_app_setup_main_button', JSON.stringify({is_visible:true,text:'确认操作'}));
          window.TelegramGameProxy_receiveEvent = function(name, data) {
            if(name === 'main_button_pressed') TelegramWebviewProxy.postEvent('web_app_open_popup',
              JSON.stringify({message:'确定继续此操作？',buttons:[{id:'cancel',type:'cancel'},{id:'ok',type:'ok'}]}));
          };
        }
        </script></body></html>
        """
        try? html.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: Statistics preview

    /// Builds a statisticalGraphData payload from columns / types / names / colors.
    private static func statsGraph(_ columns: [[Any]], types: [String: String],
                                   names: [String: String] = [:],
                                   colors: [String: String] = [:]) -> [String: Any] {
        let object: [String: Any] = ["columns": columns, "types": types, "names": names, "colors": colors]
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return ["@type": "statisticalGraphData",
                "json_data": String(data: data, encoding: .utf8) ?? "{}", "zoom_token": ""]
    }

    /// Deterministic pseudo-random series so previews look plausible without a network.
    private static func statsSeries(_ base: Double, _ spread: Double, count: Int, seed: Int) -> [Double] {
        var value = base
        var out: [Double] = []
        var state = UInt64(seed &* 2_654_435_761 &+ 12_345)
        for _ in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let r = Double((state >> 33) % 1000) / 1000.0
            value = max(0, value + (r - 0.45) * spread)
            out.append((value * 10).rounded() / 10)
        }
        return out
    }

    private static func statsLabels(_ count: Int) -> [String] {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return (0..<count).reversed().map { offset in
            formatter.string(from: calendar.date(byAdding: .day, value: -offset, to: Date()) ?? Date())
        }
    }

    private static func statsValue(_ value: Double, _ previous: Double, _ growth: Double) -> [String: Any] {
        ["@type": "statisticalValue", "value": value, "previous_value": previous,
         "growth_rate_percentage": growth]
    }

    private static func statsUser(_ id: Int64) -> [String: Any] {
        ["@type": "messageSenderUser", "user_id": id]
    }

    private static func previewPollVoteStatistics() -> [String: Any] {
        let options = ["火锅", "烧烤", "日料", "其他"]
        let votes = [42.0, 28.0, 18.0, 12.0]
        return [
            "@type": "pollVoteStatistics",
            "vote_graph": statsGraph([options, votes.map { $0 as Any }],
                                     types: ["x": "string", "y0": "bar"],
                                     names: ["y0": "票数"], colors: ["y0": "#3B82F6"])
        ]
    }

    private static func previewStoryStatistics() -> [String: Any] {
        let labels = statsLabels(10)
        let views = statsSeries(1_200, 220, count: 10, seed: 31)
        let shares = statsSeries(320, 90, count: 10, seed: 32)
        let reactions = statsSeries(140, 50, count: 10, seed: 33)
        return [
            "@type": "storyStatistics",
            "story_interaction_graph": statsGraph(
                [labels, views.map { $0 as Any }, shares.map { $0 as Any }],
                types: ["x": "date", "y0": "line", "y1": "line"],
                names: ["y0": "浏览", "y1": "分享"], colors: ["y0": "#3B82F6", "y1": "#F97316"]),
            "story_reaction_graph": statsGraph([labels, reactions.map { $0 as Any }],
                                               types: ["x": "date", "y0": "line"],
                                               names: ["y0": "回应"], colors: ["y0": "#EF4444"])
        ]
    }

    private static func previewMessageStatistics() -> [String: Any] {
        let labels = statsLabels(10)
        let views = statsSeries(2_400, 320, count: 10, seed: 21)
        let shares = statsSeries(680, 160, count: 10, seed: 22)
        let reactions = statsSeries(180, 60, count: 10, seed: 23)
        return [
            "@type": "messageStatistics",
            "message_interaction_graph": statsGraph(
                [labels, views.map { $0 as Any }, shares.map { $0 as Any }],
                types: ["x": "date", "y0": "line", "y1": "line"],
                names: ["y0": "浏览", "y1": "分享"], colors: ["y0": "#3B82F6", "y1": "#F97316"]),
            "message_reaction_graph": statsGraph([labels, reactions.map { $0 as Any }],
                                                 types: ["x": "date", "y0": "line"],
                                                 names: ["y0": "回应"], colors: ["y0": "#EF4444"])
        ]
    }

    private static func previewMessagePublicForwards(offset: String) -> [String: Any] {
        let channels: [(Int64, String)] = [(channelChat, "Wegram 频道"), (groupChat, "Wegram 测试群")]
        let forwards: [[String: Any]] = channels.enumerated().map { index, entry in
            let (chatID, title) = entry
            var message = Self.message(1_048_600 + Int64(index), chatID: chatID, sender: me,
                                       date: Int(Date().timeIntervalSince1970) - index * 3_600,
                                       content: text("转发了频道置顶：本周更新说明，欢迎在下方评论。"))
            message["interaction_info"] = ["view_count": 1_240 - index * 320, "forward_count": 8,
                                           "reply_info": ["reply_count": 0, "recent_replier_ids": [],
                                                          "last_read_inbox_message_id": 0,
                                                          "last_read_outbox_message_id": 0,
                                                          "last_message_id": 0],
                                           "reactions": ["reactions": []]]
            _ = title
            return ["@type": "publicForwardMessage", "message": message]
        }
        var story: [String: Any] = ["@type": "story", "id": 5, "poster_chat_id": channelChat,
                                    "poster_id": ["@type": "messageSenderChat", "chat_id": channelChat],
                                    "date": Int(Date().timeIntervalSince1970) - 7_200,
                                    "caption": ["text": "本周频道更新小故事", "entities": []],
                                    "interaction_info": ["view_count": 860, "forward_count": 4, "reaction_count": 32,
                                                         "recent_viewer_user_ids": []]]
        story["content"] = ["@type": "storyContentPhoto", "photo": ["@type": "photo",
            "has_sticker": false, "has_spoiler": false, "sizes": []]]
        let all = forwards + [["@type": "publicForwardStory", "story": story]]
        if offset.isEmpty {
            return ["@type": "publicForwards", "total_count": all.count, "forwards": all, "next_offset": ""]
        }
        return ["@type": "publicForwards", "total_count": all.count, "forwards": [], "next_offset": ""]
    }

    private static func previewStatisticsGraph(token: String) -> [String: Any] {
        let labels = statsLabels(14)
        let members = statsSeries(8_200, 90, count: 14, seed: 7)
        return statsGraph([labels, members.map { $0 as Any }],
                          types: ["x": "date", "y0": "line"],
                          names: ["y0": "订阅者"], colors: ["y0": "#3B82F6"])
    }

    private static func previewSupergroupStatistics() -> [String: Any] {
        let now = Int(Date().timeIntervalSince1970)
        let labels = statsLabels(14)
        let members = statsSeries(1_180, 20, count: 14, seed: 1)
        let joined = statsSeries(12, 8, count: 14, seed: 2)
        let left = statsSeries(6, 5, count: 14, seed: 3).map { -$0 }
        let sources = ["邀请链接", "搜索", "转发", "其他"]
        let sourceValues = [420.0, 260.0, 150.0, 80.0]
        let languages = ["中文", "英语", "俄语", "西班牙语", "其他"]
        let languageValues = [620.0, 210.0, 120.0, 60.0, 40.0]
        let contents = ["文本", "图片", "视频", "语音", "文件"]
        let contentValues = [1_820.0, 640.0, 320.0, 210.0, 120.0]
        let actions = ["删除消息", "封禁用户", "限制用户", "置顶消息"]
        let actionValues = [42.0, 8.0, 15.0, 26.0]
        let hours = (0..<24).map { String(format: "%02d:00", $0) }
        let hourValues = statsSeries(60, 40, count: 24, seed: 4)
        let weeks = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        let weekValues = [820.0, 910.0, 880.0, 960.0, 1_120.0, 1_340.0, 1_260.0]
        return [
            "@type": "chatStatisticsSupergroup",
            "period": ["@type": "dateRange", "start_date": now - 30 * 86_400, "end_date": now],
            "member_count": statsValue(1_250, 1_180, 5.9),
            "message_count": statsValue(3_420, 3_100, 10.3),
            "viewer_count": statsValue(890, 950, -6.3),
            "sender_count": statsValue(45, 40, 12.5),
            "member_count_graph": statsGraph([labels, members.map { $0 as Any }],
                                             types: ["x": "date", "y0": "line"],
                                             names: ["y0": "成员"], colors: ["y0": "#3B82F6"]),
            "join_graph": statsGraph([labels, joined.map { $0 as Any }, left.map { $0 as Any }],
                                     types: ["x": "date", "y0": "line", "y1": "line"],
                                     names: ["y0": "加入", "y1": "退出"],
                                     colors: ["y0": "#10B981", "y1": "#EF4444"]),
            "join_by_source_graph": statsGraph([sources, sourceValues.map { $0 as Any }],
                                               types: ["x": "string", "y0": "bar"],
                                               names: ["y0": "加入"], colors: ["y0": "#3B82F6"]),
            "language_graph": statsGraph([languages, languageValues.map { $0 as Any }],
                                         types: ["x": "string", "y0": "bar"],
                                         names: ["y0": "用户"], colors: ["y0": "#8B5CF6"]),
            "message_content_graph": statsGraph([contents, contentValues.map { $0 as Any }],
                                                types: ["x": "string", "y0": "bar"],
                                                names: ["y0": "消息"], colors: ["y0": "#F97316"]),
            "action_graph": statsGraph([actions, actionValues.map { $0 as Any }],
                                       types: ["x": "string", "y0": "bar"],
                                       names: ["y0": "次数"], colors: ["y0": "#EF4444"]),
            "day_graph": statsGraph([hours, hourValues.map { $0 as Any }],
                                    types: ["x": "string", "y0": "bar"],
                                    names: ["y0": "浏览"], colors: ["y0": "#0EA5E9"]),
            "week_graph": statsGraph([weeks, weekValues.map { $0 as Any }],
                                     types: ["x": "string", "y0": "bar"],
                                     names: ["y0": "浏览"], colors: ["y0": "#10B981"]),
            "top_senders": [
                ["@type": "chatStatisticsMessageSenderInfo", "user_id": statsUser(alice),
                 "sent_message_count": 128, "average_character_count": 42],
                ["@type": "chatStatisticsMessageSenderInfo", "user_id": statsUser(bob),
                 "sent_message_count": 96, "average_character_count": 28],
                ["@type": "chatStatisticsMessageSenderInfo", "user_id": statsUser(me),
                 "sent_message_count": 54, "average_character_count": 60]
            ],
            "top_administrators": [
                ["@type": "chatStatisticsAdministratorActionsInfo", "user_id": statsUser(me),
                 "deleted_message_count": 24, "banned_user_count": 3, "restricted_user_count": 6],
                ["@type": "chatStatisticsAdministratorActionsInfo", "user_id": statsUser(alice),
                 "deleted_message_count": 8, "banned_user_count": 1, "restricted_user_count": 2]
            ],
            "top_inviters": [
                ["@type": "chatStatisticsInviterInfo", "user_id": statsUser(alice), "added_member_count": 32],
                ["@type": "chatStatisticsInviterInfo", "user_id": statsUser(bob), "added_member_count": 12]
            ]
        ]
    }

    private static func previewChannelStatistics() -> [String: Any] {
        let now = Int(Date().timeIntervalSince1970)
        let labels = statsLabels(14)
        let joined = statsSeries(60, 30, count: 14, seed: 8)
        let left = statsSeries(20, 12, count: 14, seed: 9).map { -$0 }
        let muted = statsSeries(18, 10, count: 14, seed: 10)
        let unmuted = statsSeries(9, 6, count: 14, seed: 11).map { -$0 }
        let hours = (0..<24).map { String(format: "%02d:00", $0) }
        let hourValues = statsSeries(320, 180, count: 24, seed: 12)
        let sources = ["频道", "转发", "搜索", "其他"]
        let sourceValues = [4_200.0, 1_600.0, 900.0, 400.0]
        let languages = ["中文", "英语", "俄语", "其他"]
        let languageValues = [5_200.0, 1_800.0, 900.0, 700.0]
        let interactionLabels = statsLabels(10)
        let views = statsSeries(3_000, 400, count: 10, seed: 13)
        let shares = statsSeries(120, 60, count: 10, seed: 14)
        let reactions = statsSeries(260, 90, count: 10, seed: 15)
        return [
            "@type": "chatStatisticsChannel",
            "period": ["@type": "dateRange", "start_date": now - 30 * 86_400, "end_date": now],
            "member_count": statsValue(8_600, 8_200, 4.9),
            "mean_message_view_count": statsValue(3_200, 3_000, 6.7),
            "mean_message_share_count": statsValue(45, 38, 18.4),
            "mean_message_reaction_count": statsValue(120, 110, 9.1),
            "mean_story_view_count": statsValue(5_100, 4_800, 6.3),
            "mean_story_share_count": statsValue(30, 26, 15.4),
            "mean_story_reaction_count": statsValue(210, 180, 16.7),
            "enabled_notifications_percentage": 62.5,
            // Deliberately async so the preview exercises the getStatisticalGraph round-trip.
            "member_count_graph": ["@type": "statisticalGraphAsync", "token": "preview-stats-token"],
            "join_graph": statsGraph([labels, joined.map { $0 as Any }, left.map { $0 as Any }],
                                     types: ["x": "date", "y0": "bar", "y1": "bar"],
                                     names: ["y0": "加入", "y1": "退出"],
                                     colors: ["y0": "#10B981", "y1": "#EF4444"]),
            "mute_graph": statsGraph([labels, muted.map { $0 as Any }, unmuted.map { $0 as Any }],
                                     types: ["x": "date", "y0": "line", "y1": "line"],
                                     names: ["y0": "静音", "y1": "取消静音"],
                                     colors: ["y0": "#F97316", "y1": "#0EA5E9"]),
            "view_count_by_hour_graph": statsGraph([hours, hourValues.map { $0 as Any }],
                                                   types: ["x": "string", "y0": "bar"],
                                                   names: ["y0": "浏览"], colors: ["y0": "#3B82F6"]),
            "view_count_by_source_graph": statsGraph([sources, sourceValues.map { $0 as Any }],
                                                     types: ["x": "string", "y0": "bar"],
                                                     names: ["y0": "浏览"], colors: ["y0": "#8B5CF6"]),
            "join_by_source_graph": statsGraph([sources, sourceValues.map { $0 as Any }],
                                               types: ["x": "string", "y0": "bar"],
                                               names: ["y0": "加入"], colors: ["y0": "#10B981"]),
            "language_graph": statsGraph([languages, languageValues.map { $0 as Any }],
                                         types: ["x": "string", "y0": "bar"],
                                         names: ["y0": "用户"], colors: ["y0": "#0EA5E9"]),
            "message_interaction_graph": statsGraph(
                [interactionLabels, views.map { $0 as Any }, shares.map { $0 as Any }],
                types: ["x": "date", "y0": "line", "y1": "line"],
                names: ["y0": "浏览", "y1": "分享"], colors: ["y0": "#3B82F6", "y1": "#F97316"]),
            "message_reaction_graph": statsGraph([interactionLabels, reactions.map { $0 as Any }],
                                                 types: ["x": "date", "y0": "line"],
                                                 names: ["y0": "回应"], colors: ["y0": "#EF4444"]),
            "story_interaction_graph": statsGraph([], types: [:], names: [:], colors: [:]),
            "story_reaction_graph": statsGraph([], types: [:], names: [:], colors: [:]),
            "instant_view_interaction_graph": statsGraph([], types: [:], names: [:], colors: [:]),
            "recent_interactions": [
                ["@type": "chatStatisticsInteractionInfo",
                 "object_type": ["@type": "chatStatisticsObjectTypeMessage", "message_id": 1_048_577],
                 "view_count": 12_400, "forward_count": 320, "reaction_count": 860],
                ["@type": "chatStatisticsInteractionInfo",
                 "object_type": ["@type": "chatStatisticsObjectTypeMessage", "message_id": 1_048_578],
                 "view_count": 9_800, "forward_count": 210, "reaction_count": 540],
                ["@type": "chatStatisticsInteractionInfo",
                 "object_type": ["@type": "chatStatisticsObjectTypeStory", "story_id": 5],
                 "view_count": 15_200, "forward_count": 180, "reaction_count": 1_020]
            ]
        ]
    }

    /// One synthetic TDLib emojiStatus (emojiStatusTypeCustomEmoji) for the status picker.
    private static func emojiStatus(_ customEmojiID: Int64) -> [String: Any] {
        ["@type": "emojiStatus",
         "type": ["@type": "emojiStatusTypeCustomEmoji", "custom_emoji_id": customEmojiID],
         "expiration_date": 0]
    }

    private static func user(_ id: Int64, _ name: String,
                             status: [String: Any] = ["@type": "userStatusEmpty"]) -> [String: Any] {
        ["@type": "user", "id": id, "first_name": name, "last_name": "", "phone_number": "",
         "usernames": ["active_usernames": id == alice && ProcessInfo.processInfo.arguments.contains("-WegramPreviewSuggestions") ? ["alice"] : []],
         "type": ["@type": "userTypeRegular"], "is_contact": true, "status": status]
    }

    static func adminLogPreviewEvents() -> [[String: Any]] {
        let now = Int64(Date().timeIntervalSince1970)
        func message(_ text: String) -> [String: Any] {
            ["@type": "message", "id": Int64(1024), "chat_id": groupChat, "date": now - 3600,
             "sender_id": ["@type": "messageSenderUser", "user_id": alice],
             "content": ["@type": "messageText", "text": ["@type": "formattedText", "text": text, "entities": []]]]
        }
        let actions: [[String: Any]] = [
            ["@type": "chatEventTitleChanged", "old_title": "周末摄影小组", "new_title": "Wegram 摄影交流"],
            ["@type": "chatEventMessageEdited", "old_message": message("周六上午十点，公园东门集合。"),
             "new_message": message("时间调整为周六上午九点半，公园东门集合。记得带相机。")],
            ["@type": "chatEventMessageDeleted", "message": message("已过期的集合地点，请以新通知为准。")],
            ["@type": "chatEventMemberRestricted", "member_id": ["@type": "messageSenderUser", "user_id": bob],
             "old_status": ["@type": "chatMemberStatusMember"],
             "new_status": ["@type": "chatMemberStatusRestricted", "is_member": true, "restricted_until_date": now + 86400,
                            "permissions": ["can_send_basic_messages": true, "can_send_photos": false, "can_send_videos": false, "can_send_polls": false]]],
            ["@type": "chatEventForumTopicEdited", "old_topic_info": ["forum_topic_id": 7, "name": "本周活动"],
             "new_topic_info": ["forum_topic_id": 7, "name": "周末摄影计划", "is_closed": false]],
            ["@type": "chatEventAutomaticTranslationToggled", "has_automatic_translation": true],
            ["@type": "chatEventInviteLinkEdited", "old_invite_link": ["name": "摄影活动", "invite_link": "https://t.me/+preview-old"],
             "new_invite_link": ["name": "摄影活动", "invite_link": "https://t.me/+preview-new", "creates_join_request": true]]
        ]
        return actions.enumerated().map { index, action in
            ["@type": "chatEvent", "id": Int64(900 - index), "date": now - Int64(index * 600),
             "member_id": index == 5 ? ["@type": "messageSenderChat", "chat_id": groupChat] : ["@type": "messageSenderUser", "user_id": index % 2 == 0 ? alice : me],
             "action": action]
        }
    }

    private static func chat(_ id: Int64, _ title: String, type: [String: Any], order: Int64, unread: Int, mentions: Int = 0,
                             scheduled: Bool = false, autoDelete: Int = 0, pendingJoinRequests: Int = 0,
                             reactions: Int = 0, pollVotes: Int = 0,
                             status: [String: Any] = ["@type": "chatMemberStatusMember", "member_until_date": 0]) -> [String: Any] {
        ["@type": "chat", "id": id, "title": title, "type": type, "unread_count": unread, "unread_mention_count": mentions,
         "unread_reaction_count": reactions, "unread_poll_vote_count": pollVotes,
         "positions": [["list": ["@type": "chatListMain"], "order": order, "is_pinned": false]],
         "notification_settings": ["mute_for": 0], "can_be_deleted_for_all_users": true,
         "has_scheduled_messages": scheduled, "message_auto_delete_time": autoDelete,
         "pending_join_requests": pendingJoinRequests > 0
            ? ["@type": "chatJoinRequestsInfo", "total_count": pendingJoinRequests,
               "user_ids": [carol, dave].prefix(pendingJoinRequests).map { $0 }]
            : NSNull(),
         "status": status]
    }

    /// One synthetic Saved Messages topic (savedMessagesTopic) for the topic list preview.
    private static func savedTopic(_ id: Int64, type: [String: Any], pinned: Bool, order: Int64,
                                   last: [String: Any]) -> [String: Any] {
        ["@type": "savedMessagesTopic", "id": id, "type": type, "is_pinned": pinned, "order": order,
         "last_message": last, "draft_message": NSNull()]
    }

    private static func forumChat(_ id: Int64, _ title: String, supergroup: Int64, order: Int64) -> [String: Any] {
        ["id": id, "title": title,
         "type": ["@type": "chatTypeSupergroup", "supergroup_id": supergroup, "is_channel": false],
         "unread_count": 0, "unread_mention_count": 0,
         "positions": [["list": ["@type": "chatListMain"], "order": order, "is_pinned": false]],
         "notification_settings": ["mute_for": 0], "can_be_deleted_for_all_users": true,
         "view_as_topics": true]
    }

    /// One synthetic forum topic (forumTopic) so the topic list renders without an account.
    private static func forumTopic(_ id: Int32, _ name: String, color: Int, unread: Int,
                                   lastText: String, date: Int, pinned: Bool = false,
                                   general: Bool = false, closed: Bool = false) -> [String: Any] {
        ["@type": "forumTopic",
         "info": ["@type": "forumTopicInfo", "chat_id": forumChat, "forum_topic_id": id, "name": name,
                  "icon": ["@type": "forumTopicIcon", "color": color, "custom_emoji_id": 0],
                  "creation_date": date, "creator_id": ["@type": "messageSenderUser", "user_id": me],
                  "is_general": general, "is_outgoing": false, "is_closed": closed,
                  "is_hidden": false, "is_name_implicit": false],
         "last_message": ["@type": "message", "id": Int64(id) << 20, "chat_id": forumChat, "date": date,
                          "is_outgoing": false,
                          "sender_id": ["@type": "messageSenderUser", "user_id": alice],
                          "content": ["@type": "messageText", "text": ["text": lastText, "entities": []]]],
         "order": Int64(date), "is_pinned": pinned, "unread_count": unread,
         "last_read_inbox_message_id": 0, "last_read_outbox_message_id": 0,
         "unread_mention_count": 0, "unread_reaction_count": 0, "unread_poll_vote_count": 0,
         "notification_settings": ["mute_for": 0]]
    }

    private static func message(_ id: Int64, chatID: Int64, sender: Int64, date: Int, content: [String: Any]) -> [String: Any] {
        ["@type": "message", "id": id, "chat_id": chatID, "date": date, "is_outgoing": sender == me,
         "sender_id": ["@type": "messageSenderUser", "user_id": sender], "content": content]
    }

    private static func text(_ value: String) -> [String: Any] {
        ["@type": "messageText", "text": ["text": value, "entities": []]]
    }

    private static func option(_ text: String, _ voters: Int, _ percent: Int) -> [String: Any] {
        ["text": ["text": text], "voter_count": voters, "vote_percentage": percent, "is_chosen": false]
    }

    private static var nextFileID: Int64 = 5_000
    private static func file(id: Int64? = nil, path: String?, size: Int64) -> [String: Any] {
        nextFileID += 1
        return ["id": id ?? nextFileID, "size": size,
                "local": ["path": path ?? "", "is_downloading_completed": path != nil]]
    }

    private static func photo(_ path: String, width: Int, height: Int, caption: String, hasSpoiler: Bool = false) -> [String: Any] {
        ["@type": "messagePhoto", "has_spoiler": hasSpoiler, "caption": ["text": caption, "entities": []],
         "photo": ["sizes": [["type": "y", "width": width, "height": height, "photo": file(path: path, size: 200_000)]]]]
    }

    private static func voiceNote(_ path: String, duration: Int, listened: Bool, speech: String? = nil) -> [String: Any] {
        var note: [String: Any] = ["duration": duration, "mime_type": "audio/ogg", "voice": file(path: path, size: 8_000)]
        if let speech { note["speech_recognition_result"] = ["@type": "speechRecognitionResultText", "text": speech] }
        return ["@type": "messageVoiceNote", "is_listened": listened, "voice_note": note]
    }

    private static func sticker(_ path: String, emoji: String = "🎁") -> [String: Any] {
        ["@type": "sticker", "id": 9_500, "set_id": 0, "width": 512, "height": 512,
         "emoji": emoji, "is_animated": false, "is_video": false, "is_premium": false,
         "format": ["@type": "stickerFormatWebp"],
         "full_type": ["@type": "stickerFullTypeRegular", "premium_animation": NSNull()],
         "thumbnail": ["@type": "thumbnail", "format": ["@type": "thumbnailFormatJpeg"],
                       "width": 128, "height": 128, "file": file(path: path, size: 12_000)],
         "sticker": file(path: path, size: 60_000)]
    }

    private static func video(_ path: String, width: Int, height: Int, duration: Int, size: Int64, name: String, caption: String = "") -> [String: Any] {
        let thumb: [String: Any] = ["format": ["@type": "thumbnailFormatJpeg"],
                                    "width": width, "height": height,
                                    "file": file(path: path, size: size / 10)]
        return ["@type": "messageVideo", "caption": ["text": caption, "entities": []],
                "video": ["width": width, "height": height, "duration": duration,
                          "file_name": name, "mime_type": "video/mp4",
                          "video": file(path: path, size: size), "thumbnail": thumb]]
    }

    private static func animation(_ path: String, width: Int, height: Int, duration: Int, size: Int64, caption: String = "") -> [String: Any] {
        let thumb: [String: Any] = ["format": ["@type": "thumbnailFormatJpeg"],
                                    "width": width, "height": height,
                                    "file": file(path: path, size: size / 10)]
        return ["@type": "messageAnimation", "caption": ["text": caption, "entities": []],
                "animation": ["width": width, "height": height, "duration": duration,
                              "mime_type": "video/mp4",
                              "animation": file(path: path, size: size), "thumbnail": thumb]]
    }

    private static func document(_ path: String, name: String, size: Int64, mime: String = "application/pdf", caption: String = "") -> [String: Any] {
        ["@type": "messageDocument", "caption": ["text": caption, "entities": []],
         "document": ["file_name": name, "mime_type": mime,
                      "document": file(path: path, size: size)]]
    }

    private static func audio(_ path: String, title: String, performer: String, duration: Int, size: Int64, caption: String = "") -> [String: Any] {
        ["@type": "messageAudio", "caption": ["text": caption, "entities": []],
         "audio": ["title": title, "performer": performer, "duration": duration,
                   "file_name": title + ".mp3", "mime_type": "audio/mpeg",
                   "audio": file(path: path, size: size)]]
    }

    private static func linkMessage(_ url: String, title: String, site: String, description: String) -> [String: Any] {
        ["@type": "messageText",
         "text": ["text": url, "entities": []],
         "link_preview": ["url": url, "site_name": site, "title": title,
                          "description": ["text": description, "entities": []],
                          "type": ["@type": "linkPreviewTypeArticle"]]]
    }

    static let creatorStatus: [String: Any] = ["@type": "chatMemberStatusCreator", "is_anonymous": false, "is_member": true]
    static let memberStatus: [String: Any] = ["@type": "chatMemberStatusMember", "member_until_date": 0]
    static let adminStatus: [String: Any] = ["@type": "chatMemberStatusAdministrator", "can_be_edited": true,
        "rights": ["@type": "chatAdministratorRights", "can_manage_chat": true, "can_change_info": true,
                   "can_post_messages": false, "can_edit_messages": false, "can_delete_messages": true,
                   "can_invite_users": true, "can_restrict_members": true, "can_pin_messages": true,
                   "can_manage_topics": true, "can_promote_members": false, "can_manage_video_chats": true,
                   "can_post_stories": false, "can_edit_stories": false, "can_delete_stories": false,
                   "can_manage_direct_messages": false, "can_manage_tags": true,
                   "can_send_welcome_messages": false, "is_anonymous": false]]

    private static func member(_ userID: Int64, _ status: [String: Any]) -> [String: Any] {
        ["@type": "chatMember", "member_id": ["@type": "messageSenderUser", "user_id": userID],
         "tag": previewTags[userID] ?? "", "inviter_user_id": me,
         "joined_chat_date": Int(Date().timeIntervalSince1970) - 86_400, "status": status]
    }

    /// A compact profilePhoto for user events; its id identifies the actual current avatar.
    private static func profilePhotoInfo(photoPath: String?, animationPath: String?) -> [String: Any] {
        ["@type": "profilePhoto", "id": Int64(9_001), "has_animation": animationPath != nil, "is_personal": false,
         "small": file(path: photoPath, size: 12_000), "big": file(path: photoPath, size: 48_000)]
    }

    /// A full chatPhoto for getUserProfilePhotos, including animatedChatPhoto files.
    private static func profilePhoto(_ id: Int64, date: Int, photoPath: String?, animationPath: String? = nil) -> [String: Any] {
        var photo: [String: Any] = ["@type": "chatPhoto", "id": id, "added_date": date,
                                    "sizes": [["@type": "photoSize", "type": "x", "width": 512, "height": 512,
                                               "photo": file(id: id * 10, path: photoPath, size: 48_000)]]]
        if let animationPath {
            photo["animation"] = ["@type": "animatedChatPhoto", "length": 1,
                                  "file": file(id: id * 10 + 1, path: animationPath, size: 96_000),
                                  "main_frame_timestamp": 0.0]
            photo["small_animation"] = ["@type": "animatedChatPhoto", "length": 1,
                                        "file": file(id: id * 10 + 2, path: animationPath, size: 28_000),
                                        "main_frame_timestamp": 0.0]
        }
        return photo
    }

    /// Writes a tiny H.264 MP4 so preview avatars exercise AVPlayerLooper like real TDLib files.
    private static func writeAnimatedAvatar() -> String? {
        // The simulator’s H.264 encoder can abort inside AVAssetWriter during parallel
        // preview launches. Animated avatars are a debug nicety, so use the static
        // photo path there instead of risking app startup.
#if targetEnvironment(simulator)
        return nil
#else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wegram-preview-avatar.mp4")
        try? FileManager.default.removeItem(at: url)
        let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4)
        guard let writer else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 512,
            AVVideoHeightKey: 512
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 512,
            kCVPixelBufferHeightKey as String: 512
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<24 {
            guard writer.status == .writing else { break }
            for _ in 0..<100 where !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            guard writer.status == .writing, input.isReadyForMoreMediaData,
                  let sampleBuffer = avatarPixelBuffer(frame: frame) else { continue }
            let time = CMTime(value: CMTimeValue(frame), timescale: 24)
            guard adaptor.append(sampleBuffer, withPresentationTime: time) else { break }
        }
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url.path
#endif
    }

    private static func avatarPixelBuffer(frame: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, 512, 512, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer), let context = CGContext(
            data: base, width: 512, height: 512, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) {
            context.setFillColor(UIColor(red: 0.07, green: 0.76, blue: 0.38, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
            let phase = CGFloat(frame) / 24
            let x = 96 + phase * 256
            context.setFillColor(UIColor.white.cgColor)
            context.fillEllipse(in: CGRect(x: x, y: 196, width: 120, height: 120))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private static func writeImage(color: UIColor, size: CGSize, label: String) -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wegram-preview-\(label).jpg")
        let image = UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: size.height / 3),
                                                             .foregroundColor: UIColor.white]
            let text = label as NSString
            let textSize = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2), withAttributes: attributes)
        }
        try? image.jpegData(compressionQuality: 0.8)?.write(to: url)
        return url.path
    }

    /// A 4 s tone encoded with Telegram's own writer, so playback exercises OggOpusReader.
    private static func writeVoice() -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wegram-preview-voice.ogg")
        let item = TGDataItem()
        let writer = TGOggOpusWriter()
        guard writer.begin(with: item) else { return url.path }
        var frame = [Int16](repeating: 0, count: 960)
        for f in 0 ..< 200 {
            for i in 0 ..< 960 { frame[i] = Int16(sin(2 * .pi * 330 * Double(f * 960 + i) / 48_000) * 8_000) }
            frame.withUnsafeMutableBytes { _ = writer.writeFrame($0.bindMemory(to: UInt8.self).baseAddress, frameByteCount: 1920) }
        }
        _ = writer.writeFrame(nil, frameByteCount: 0)
        try? item.data().write(to: url)
        return url.path
    }
}
#endif
