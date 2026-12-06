import SwiftUI
import MapKit
import CoreLocation

private func businessInteger(_ value: Any?) -> Int? {
    if let value = value as? Int32 { return Int(value) }
    return value as? Int
}

struct BusinessProfileLocation: Hashable {
    var address: String
    var latitude: Double?
    var longitude: Double?

    var hasCoordinates: Bool { latitude != nil && longitude != nil }

    static func from(_ raw: [String: Any]) -> BusinessProfileLocation? {
        let point = raw["location"] as? [String: Any]
        let latitude = point?["latitude"] as? Double
        let longitude = point?["longitude"] as? Double
        let address = raw["address"] as? String ?? ""
        guard latitude != nil || longitude != nil || !address.isEmpty else { return nil }
        return BusinessProfileLocation(address: address, latitude: latitude, longitude: longitude)
    }

    var tdLibValue: [String: Any] {
        let point: Any
        if let latitude, let longitude {
            point = ["@type": "location", "latitude": latitude, "longitude": longitude,
                     "horizontal_accuracy": 0.0]
        } else {
            point = NSNull()
        }
        return ["@type": "businessLocation", "location": point, "address": address]
    }
}

struct BusinessHoursInterval: Hashable, Identifiable {
    var id = UUID()
    var startMinute: Int
    var endMinute: Int

    init(id: UUID = UUID(), startMinute: Int, endMinute: Int) {
        self.id = id
        self.startMinute = startMinute
        self.endMinute = endMinute
    }

    mutating func setEndTime(_ minute: Int) {
        guard (0..<BusinessHoursSchedule.minutesPerDay).contains(minute) else { return }
        endMinute = minute <= startMinute ? minute + BusinessHoursSchedule.minutesPerDay : minute
    }
}

struct BusinessHoursDay: Hashable, Identifiable {
    let id: Int
    var intervals: [BusinessHoursInterval]
}

struct BusinessHoursSchedule: Hashable {
    static let minutesPerDay = 24 * 60
    static let minutesPerWeek = 7 * minutesPerDay

    var timeZoneID: String
    var days: [BusinessHoursDay]

    static var empty: BusinessHoursSchedule {
        BusinessHoursSchedule(timeZoneID: TimeZone.current.identifier,
                              days: (0..<7).map { BusinessHoursDay(id: $0, intervals: []) })
    }

    static func from(_ raw: [String: Any]) -> BusinessHoursSchedule? {
        guard raw["@type"] as? String == "businessOpeningHours",
              let timeZoneID = raw["time_zone_id"] as? String,
              TimeZone(identifier: timeZoneID) != nil else { return nil }

        var days = (0..<7).map { BusinessHoursDay(id: $0, intervals: []) }
        let source = raw["opening_hours"] as? [[String: Any]] ?? []
        for item in source {
            guard let start = item["start_minute"] as? Int,
                  let end = item["end_minute"] as? Int,
                  start >= 0, start < minutesPerWeek,
                  end > start, end <= minutesPerWeek + minutesPerDay else { continue }
            let duration = end - start
            if duration <= minutesPerDay {
                let day = start / minutesPerDay
                let startOfDay = start % minutesPerDay
                days[day].intervals.append(BusinessHoursInterval(startMinute: startOfDay,
                                                                 endMinute: startOfDay + duration))
                continue
            }
            var cursor = start
            while cursor < end {
                let weekMinute = cursor % minutesPerWeek
                let day = weekMinute / minutesPerDay
                let startOfDay = weekMinute % minutesPerDay
                let endOfDay = min(end - cursor, minutesPerDay - startOfDay) + startOfDay
                days[day].intervals.append(BusinessHoursInterval(startMinute: startOfDay,
                                                                 endMinute: endOfDay))
                cursor += endOfDay - startOfDay
            }
        }
        for index in days.indices {
            days[index].intervals.sort { $0.startMinute < $1.startMinute }
        }
        return BusinessHoursSchedule(timeZoneID: timeZoneID, days: days)
    }

    var validationError: String? {
        guard TimeZone(identifier: timeZoneID) != nil else { return "请选择有效的时区" }
        guard days.count == 7, days.enumerated().allSatisfy({ $0.element.id == $0.offset }) else {
            return "营业时间数据无效"
        }
        let intervals = days.flatMap(\.intervals)
        guard intervals.count <= 28 else { return "营业时段最多可设置 28 个" }
        var occupiedMinutes: [Int: Int] = [:]
        for day in days {
            for interval in day.intervals {
                guard interval.startMinute >= 0, interval.startMinute < Self.minutesPerDay,
                      interval.endMinute > interval.startMinute,
                      interval.endMinute - interval.startMinute <= Self.minutesPerDay else {
                    return "请检查营业时间范围"
                }
                let absoluteStart = day.id * Self.minutesPerDay + interval.startMinute
                for minute in absoluteStart..<(absoluteStart + interval.endMinute - interval.startMinute) {
                    let weekMinute = minute % Self.minutesPerWeek
                    if let previousDay = occupiedMinutes[weekMinute] {
                        return previousDay == day.id ? "同一天的营业时段不能重叠" : "营业时段不能重叠"
                    }
                    occupiedMinutes[weekMinute] = day.id
                }
            }
        }
        return nil
    }

    var tdLibValue: [String: Any] {
        let ranges = days.flatMap { day in
            day.intervals.map { interval in
                (start: day.id * Self.minutesPerDay + interval.startMinute,
                 end: day.id * Self.minutesPerDay + interval.endMinute)
            }
        }.sorted { $0.start < $1.start }

        var merged: [(start: Int, end: Int)] = []
        for range in ranges {
            if let last = merged.last, last.end == range.start {
                merged[merged.count - 1].end = range.end
            } else {
                merged.append(range)
            }
        }
        if merged.count > 1, merged.first?.start == 0, merged.last?.end == Self.minutesPerWeek {
            let first = merged.removeFirst()
            let last = merged.removeLast()
            merged.append((start: last.start, end: Self.minutesPerWeek + first.end))
        }

        return ["@type": "businessOpeningHours", "time_zone_id": timeZoneID,
                "opening_hours": merged.map { [
                    "@type": "businessOpeningHoursInterval",
                    "start_minute": $0.start,
                    "end_minute": $0.end
                ] }]
    }
}

struct BusinessMessageRecipients: Hashable {
    var chatIDs: [Int64] = []
    var excludedChatIDs: [Int64] = []
    var selectExistingChats = false
    var selectNewChats = false
    var selectContacts = false
    var selectNonContacts = false
    var excludeSelected = true

    static let allPrivateChats = BusinessMessageRecipients()

    static func from(_ raw: [String: Any]) -> BusinessMessageRecipients? {
        guard raw["@type"] as? String == "businessRecipients" else { return nil }
        return BusinessMessageRecipients(
            chatIDs: (raw["chat_ids"] as? [NSNumber] ?? []).map(\.int64Value),
            excludedChatIDs: (raw["excluded_chat_ids"] as? [NSNumber] ?? []).map(\.int64Value),
            selectExistingChats: raw["select_existing_chats"] as? Bool ?? false,
            selectNewChats: raw["select_new_chats"] as? Bool ?? false,
            selectContacts: raw["select_contacts"] as? Bool ?? false,
            selectNonContacts: raw["select_non_contacts"] as? Bool ?? false,
            excludeSelected: raw["exclude_selected"] as? Bool ?? false
        )
    }

    var validationError: String? {
        let hasCategory = selectExistingChats || selectNewChats || selectContacts || selectNonContacts
        guard excludeSelected || !chatIDs.isEmpty || hasCategory else { return "请至少选择一种发送对象" }
        return nil
    }

    var tdLibValue: [String: Any] {
        ["@type": "businessRecipients", "chat_ids": chatIDs,
         "excluded_chat_ids": excludedChatIDs, "select_existing_chats": selectExistingChats,
         "select_new_chats": selectNewChats, "select_contacts": selectContacts,
         "select_non_contacts": selectNonContacts, "exclude_selected": excludeSelected]
    }
}

struct BusinessBotRecipients: Hashable {
    var chatIDs: [Int64] = []
    var excludedChatIDs: [Int64] = []
    var selectExistingChats = false
    var selectNewChats = false
    var selectContacts = false
    var selectNonContacts = false
    var excludeSelected = true

    static let allPrivateChats = BusinessBotRecipients()

    static func from(_ raw: [String: Any]) -> BusinessBotRecipients? {
        guard raw["@type"] as? String == "businessRecipients" else { return nil }
        return BusinessBotRecipients(
            chatIDs: (raw["chat_ids"] as? [NSNumber] ?? []).map(\.int64Value),
            excludedChatIDs: (raw["excluded_chat_ids"] as? [NSNumber] ?? []).map(\.int64Value),
            selectExistingChats: raw["select_existing_chats"] as? Bool ?? false,
            selectNewChats: raw["select_new_chats"] as? Bool ?? false,
            selectContacts: raw["select_contacts"] as? Bool ?? false,
            selectNonContacts: raw["select_non_contacts"] as? Bool ?? false,
            excludeSelected: raw["exclude_selected"] as? Bool ?? false
        )
    }

    var validationError: String? {
        guard (chatIDs + excludedChatIDs).allSatisfy({ $0 > 0 }) else { return "私聊对象无效" }
        if !excludeSelected && chatIDs.isEmpty && !selectExistingChats && !selectNewChats &&
            !selectContacts && !selectNonContacts {
            return "仅限所选模式至少需要一个接收对象"
        }
        return nil
    }

    var tdLibValue: [String: Any] {
        ["@type": "businessRecipients", "chat_ids": chatIDs,
         "excluded_chat_ids": excludedChatIDs, "select_existing_chats": selectExistingChats,
         "select_new_chats": selectNewChats, "select_contacts": selectContacts,
         "select_non_contacts": selectNonContacts, "exclude_selected": excludeSelected]
    }
}

struct BusinessBotRights: Hashable {
    var canReply = true
    var canReadMessages = true
    var canDeleteSentMessages = true
    var canDeleteAllMessages = true
    var canEditName = false
    var canEditBio = false
    var canEditProfilePhoto = false
    var canEditUsername = false
    var canViewGiftsAndStars = false
    var canSellGifts = false
    var canChangeGiftSettings = false
    var canTransferAndUpgradeGifts = false
    var canTransferStars = false
    var canManageStories = false

    static let recommended = BusinessBotRights()

    static func from(_ raw: [String: Any]) -> BusinessBotRights? {
        guard raw["@type"] as? String == "businessBotRights" else { return nil }
        return BusinessBotRights(
            canReply: raw["can_reply"] as? Bool ?? false,
            canReadMessages: raw["can_read_messages"] as? Bool ?? false,
            canDeleteSentMessages: raw["can_delete_sent_messages"] as? Bool ?? false,
            canDeleteAllMessages: raw["can_delete_all_messages"] as? Bool ?? false,
            canEditName: raw["can_edit_name"] as? Bool ?? false,
            canEditBio: raw["can_edit_bio"] as? Bool ?? false,
            canEditProfilePhoto: raw["can_edit_profile_photo"] as? Bool ?? false,
            canEditUsername: raw["can_edit_username"] as? Bool ?? false,
            canViewGiftsAndStars: raw["can_view_gifts_and_stars"] as? Bool ?? false,
            canSellGifts: raw["can_sell_gifts"] as? Bool ?? false,
            canChangeGiftSettings: raw["can_change_gift_settings"] as? Bool ?? false,
            canTransferAndUpgradeGifts: raw["can_transfer_and_upgrade_gifts"] as? Bool ?? false,
            canTransferStars: raw["can_transfer_stars"] as? Bool ?? false,
            canManageStories: raw["can_manage_stories"] as? Bool ?? false
        )
    }

    var tdLibValue: [String: Any] {
        ["@type": "businessBotRights", "can_reply": canReply, "can_read_messages": canReadMessages,
         "can_delete_sent_messages": canDeleteSentMessages, "can_delete_all_messages": canDeleteAllMessages,
         "can_edit_name": canEditName, "can_edit_bio": canEditBio,
         "can_edit_profile_photo": canEditProfilePhoto, "can_edit_username": canEditUsername,
         "can_view_gifts_and_stars": canViewGiftsAndStars, "can_sell_gifts": canSellGifts,
         "can_change_gift_settings": canChangeGiftSettings,
         "can_transfer_and_upgrade_gifts": canTransferAndUpgradeGifts,
         "can_transfer_stars": canTransferStars, "can_manage_stories": canManageStories]
    }
}

struct BusinessConnectedBot: Hashable {
    var botUserID: Int64
    var recipients: BusinessBotRecipients
    var rights: BusinessBotRights

    static func from(_ raw: [String: Any]) -> BusinessConnectedBot? {
        guard raw["@type"] as? String == "businessConnectedBot",
              let botUserID = (raw["bot_user_id"] as? NSNumber)?.int64Value,
              botUserID > 0,
              let recipients = (raw["recipients"] as? [String: Any]).flatMap(BusinessBotRecipients.from),
              let rights = (raw["rights"] as? [String: Any]).flatMap(BusinessBotRights.from) else { return nil }
        return BusinessConnectedBot(botUserID: botUserID, recipients: recipients, rights: rights)
    }

    var tdLibValue: [String: Any] {
        ["@type": "businessConnectedBot", "bot_user_id": botUserID,
         "recipients": recipients.tdLibValue, "rights": rights.tdLibValue]
    }
}

struct BusinessBotCandidate: Hashable {
    var botUserID: Int64
    var username: String
    var name: String
}

struct BusinessGreetingMessageSettings: Hashable {
    var shortcutID: Int32
    var recipients: BusinessMessageRecipients
    var inactivityDays: Int

    static func from(_ raw: [String: Any]) -> BusinessGreetingMessageSettings? {
        guard raw["@type"] as? String == "businessGreetingMessageSettings",
              let rawShortcutID = businessInteger(raw["shortcut_id"]),
              let shortcutID = Int32(exactly: rawShortcutID), shortcutID > 0,
              let recipients = (raw["recipients"] as? [String: Any]).flatMap(BusinessMessageRecipients.from) else {
            return nil
        }
        let inactivityDays = businessInteger(raw["inactivity_days"]) ?? 0
        guard [7, 14, 21, 28].contains(inactivityDays) else { return nil }
        return BusinessGreetingMessageSettings(shortcutID: shortcutID, recipients: recipients,
                                               inactivityDays: inactivityDays)
    }

    var validationError: String? {
        guard shortcutID > 0 else { return "请选择快捷回复" }
        guard [7, 14, 21, 28].contains(inactivityDays) else { return "问候间隔无效" }
        return recipients.validationError
    }

    var tdLibValue: [String: Any] {
        ["@type": "businessGreetingMessageSettings", "shortcut_id": shortcutID,
         "recipients": recipients.tdLibValue, "inactivity_days": inactivityDays]
    }
}

enum BusinessAwayMessageSchedule: Hashable {
    case always
    case outsideBusinessHours
    case custom(startDate: Int32, endDate: Int32)

    static func from(_ raw: [String: Any]) -> BusinessAwayMessageSchedule? {
        switch raw["@type"] as? String {
        case "businessAwayMessageScheduleAlways":
            return .always
        case "businessAwayMessageScheduleOutsideOfOpeningHours":
            return .outsideBusinessHours
        case "businessAwayMessageScheduleCustom":
            guard let rawStart = businessInteger(raw["start_date"]),
                  let rawEnd = businessInteger(raw["end_date"]),
                  let start = Int32(exactly: rawStart), let end = Int32(exactly: rawEnd), start < end else {
                return nil
            }
            return .custom(startDate: start, endDate: end)
        default:
            return nil
        }
    }

    var tdLibValue: [String: Any] {
        switch self {
        case .always:
            return ["@type": "businessAwayMessageScheduleAlways"]
        case .outsideBusinessHours:
            return ["@type": "businessAwayMessageScheduleOutsideOfOpeningHours"]
        case let .custom(startDate, endDate):
            return ["@type": "businessAwayMessageScheduleCustom", "start_date": startDate,
                    "end_date": endDate]
        }
    }
}

struct BusinessAwayMessageSettings: Hashable {
    var shortcutID: Int32
    var recipients: BusinessMessageRecipients
    var schedule: BusinessAwayMessageSchedule
    var offlineOnly: Bool

    static func from(_ raw: [String: Any]) -> BusinessAwayMessageSettings? {
        guard raw["@type"] as? String == "businessAwayMessageSettings",
              let rawShortcutID = businessInteger(raw["shortcut_id"]),
              let shortcutID = Int32(exactly: rawShortcutID), shortcutID > 0,
              let recipients = (raw["recipients"] as? [String: Any]).flatMap(BusinessMessageRecipients.from),
              let schedule = (raw["schedule"] as? [String: Any]).flatMap(BusinessAwayMessageSchedule.from) else {
            return nil
        }
        return BusinessAwayMessageSettings(shortcutID: shortcutID, recipients: recipients,
                                           schedule: schedule, offlineOnly: raw["offline_only"] as? Bool ?? false)
    }

    var validationError: String? {
        guard shortcutID > 0 else { return "请选择快捷回复" }
        if case let .custom(startDate, endDate) = schedule, startDate >= endDate {
            return "离开消息结束时间必须晚于开始时间"
        }
        return recipients.validationError
    }

    var tdLibValue: [String: Any] {
        ["@type": "businessAwayMessageSettings", "shortcut_id": shortcutID,
         "recipients": recipients.tdLibValue, "schedule": schedule.tdLibValue,
         "offline_only": offlineOnly]
    }
}

struct BusinessStartPage: Hashable {
    var title: String
    var message: String
    var sticker: StickerItem?

    static func from(_ raw: [String: Any]) -> BusinessStartPage? {
        guard raw["@type"] as? String == "businessStartPage" else { return nil }
        let value = raw["sticker"] as? [String: Any] ?? [:]
        let file = value["sticker"] as? [String: Any] ?? [:]
        let thumbnail = (value["thumbnail"] as? [String: Any])?["file"] as? [String: Any] ?? [:]
        let sticker: StickerItem?
        if file.int64("id") > 0 {
            sticker = StickerItem(
                id: file.int64("id"), emoji: value.string("emoji"),
                path: Self.completedPath(file),
                format: StickerFormat(tdlibType: value.object("format").string("@type")),
                thumbnailFileID: thumbnail.int64("id") > 0 ? thumbnail.int64("id") : nil,
                thumbnailPath: Self.completedPath(thumbnail)
            )
        } else {
            sticker = nil
        }
        return BusinessStartPage(title: raw.string("title"), message: raw.string("message"), sticker: sticker)
    }

    var validationError: String? {
        guard !title.isEmpty || !message.isEmpty || sticker != nil else { return "请填写开始页内容或选择问候贴纸" }
        guard title.count <= 32 else { return "标题最多可输入 32 个字符" }
        guard message.count <= 70 else { return "正文最多可输入 70 个字符" }
        return nil
    }

    var tdLibValue: [String: Any] {
        ["@type": "inputBusinessStartPage", "title": title, "message": message,
         "sticker": sticker.map { ["@type": "inputFileId", "id": $0.id] as Any } ?? NSNull()]
    }

    private static func completedPath(_ file: [String: Any]) -> String? {
        let local = file.object("local")
        let path = local.string("path")
        return local.bool("is_downloading_completed") && !path.isEmpty ? path : nil
    }
}

struct BusinessProfileInfo: Hashable {
    var location: BusinessProfileLocation?
    var openingHours: BusinessHoursSchedule?
    var greetingMessageSettings: BusinessGreetingMessageSettings? = nil
    var awayMessageSettings: BusinessAwayMessageSettings? = nil
    var startPage: BusinessStartPage? = nil

    static func from(_ raw: [String: Any]) -> BusinessProfileInfo {
        let location = (raw["location"] as? [String: Any]).flatMap(BusinessProfileLocation.from)
        let hours = (raw["opening_hours"] as? [String: Any]).flatMap(BusinessHoursSchedule.from)
        let greeting = (raw["greeting_message_settings"] as? [String: Any])
            .flatMap(BusinessGreetingMessageSettings.from)
        let away = (raw["away_message_settings"] as? [String: Any]).flatMap(BusinessAwayMessageSettings.from)
        let startPage = (raw["start_page"] as? [String: Any]).flatMap(BusinessStartPage.from)
        return BusinessProfileInfo(location: location, openingHours: hours,
                                   greetingMessageSettings: greeting, awayMessageSettings: away,
                                   startPage: startPage)
    }
}

enum BusinessProfileShortcut: String, CaseIterable, Identifiable {
    case bot, greeting, away, startPage, location, hours

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bot: "商业机器人"
        case .greeting: "问候消息"
        case .away: "离开消息"
        case .startPage: "开始页"
        case .location: "营业地点"
        case .hours: "营业时间"
        }
    }

    var symbol: String {
        switch self {
        case .bot: "link"
        case .greeting: "hand.wave"
        case .away: "moon.zzz"
        case .startPage: "rectangle.portrait"
        case .location: "mappin.and.ellipse"
        case .hours: "clock"
        }
    }

    var tint: Color {
        switch self {
        case .bot: WeColors.green
        case .greeting: .orange
        case .away: .purple
        case .startPage: .blue
        case .location: WeColors.green
        case .hours: .orange
        }
    }
}

struct BusinessProfileView: View {
    @Bindable var store: TelegramStore
    var focusSection: BusinessProfileShortcut? = nil
    @State private var address = ""
    @State private var latitude: Double?
    @State private var longitude: Double?
    @State private var schedule = BusinessHoursSchedule.empty
    @State private var locationDirty = false
    @State private var hoursDirty = false
    @State private var showingMap = false
    @State private var showingTimeZones = false
    @State private var editingDay: Int?
    @State private var savingLocation = false
    @State private var savingHours = false
    @State private var errorMessage: String?

    private let dayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
    private var location: BusinessProfileLocation? {
        BusinessProfileLocation(address: address.trimmingCharacters(in: .whitespacesAndNewlines),
                                latitude: latitude, longitude: longitude)
    }
    private var locationValid: Bool {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? latitude == nil && longitude == nil : value.count <= 96
    }
    private var canSaveHours: Bool { schedule.validationError == nil }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Business 资料")
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 10) {
                        if !store.isPremium {
                            NavigationLink(destination: PremiumView(store: store)) {
                                HStack(spacing: 12) {
                                    Image(systemName: "briefcase.fill").foregroundStyle(.orange).frame(width: 24)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Telegram Business").foregroundStyle(WeUIStyle.primaryText)
                                        Text("地点、营业时间、自动消息与开始页需要 Business 订阅")
                                            .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                    }
                                    Spacer(minLength: 0)
                                    WeUIAccessory()
                                }
                                .font(.system(size: 16)).padding(16).background(WeUIStyle.surface)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                        }

                        VStack(spacing: 0) {
                            WeChatSectionHeader(title: "连接机器人")
                            NavigationLink(destination: BusinessBotSettingsView(store: store)) {
                                HStack(spacing: 12) {
                                    Image(systemName: "link")
                                        .foregroundStyle(WeColors.green).frame(width: 24)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("商业机器人").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                        Text(store.connectedBusinessBotID.map { store.userNames[$0] ?? "已连接机器人" }
                                             ?? (store.businessBotLoading ? "正在读取连接状态" : "设置可访问的私聊和操作权限"))
                                            .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Text(store.connectedBusinessBotID == nil ? "未连接" : "已连接")
                                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16).frame(minHeight: 58).background(WeUIStyle.surface)
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            .id(BusinessProfileShortcut.bot)
                        }

                        VStack(spacing: 0) {
                            WeChatSectionHeader(title: "自动消息")
                            NavigationLink(destination: BusinessAutomaticMessageSettingsView(store: store, kind: .greeting)) {
                                businessMessageRow(
                                    title: "问候消息",
                                    detail: "首次联系或长时间未联系时自动回复",
                                    enabled: store.businessProfileInfo?.greetingMessageSettings != nil
                                )
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            .id(BusinessProfileShortcut.greeting)
                            NavigationLink(destination: BusinessAutomaticMessageSettingsView(store: store, kind: .away)) {
                                businessMessageRow(
                                    title: "离开消息",
                                    detail: "按排期自动发送快捷回复",
                                    enabled: store.businessProfileInfo?.awayMessageSettings != nil
                                )
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            .id(BusinessProfileShortcut.away)
                        }

                        VStack(spacing: 0) {
                            WeChatSectionHeader(title: "开始页")
                            NavigationLink(destination: BusinessStartPageEditor(store: store)) {
                                HStack(spacing: 12) {
                                    Image(systemName: "rectangle.portrait")
                                        .foregroundStyle(WeColors.green).frame(width: 24)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("开始页").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                        Text(store.businessProfileInfo?.startPage?.title ?? "首次打开商业聊天时显示")
                                            .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Text(store.businessProfileInfo?.startPage == nil ? "未设置" : "已设置")
                                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16).frame(minHeight: 58).background(WeUIStyle.surface)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(WeUICellButtonStyle())
                            .id(BusinessProfileShortcut.startPage)
                        }

                        VStack(spacing: 0) {
                            WeChatSectionHeader(title: "营业地点")
                            HStack(spacing: 12) {
                                Image(systemName: "mappin.and.ellipse")
                                    .foregroundStyle(WeColors.green).frame(width: 24)
                                TextField("输入营业地址", text: $address, axis: .vertical)
                                    .font(.system(size: 16)).lineLimit(1...3)
                                    .onChange(of: address) { _, _ in locationDirty = true }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 52) }

                            Button { showingMap = true } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "map").foregroundStyle(WeColors.green).frame(width: 24)
                                    Text("地图位置").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                    Spacer(minLength: 0)
                                    Text(coordinateSummary).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                        .lineLimit(1)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                            }
                            .buttonStyle(WeUICellButtonStyle())

                            Button(action: saveLocation) {
                                saveButtonLabel("保存地点", busy: savingLocation)
                            }
                            .buttonStyle(WeUIPrimaryButtonStyle())
                            .padding(16).background(WeUIStyle.surface)
                            .disabled(!store.isPremium || !locationValid || !locationDirty || savingLocation)
                        }
                        .id(BusinessProfileShortcut.location)

                        VStack(spacing: 0) {
                            WeChatSectionHeader(title: "营业时间")
                            Button { showingTimeZones = true } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "clock").foregroundStyle(WeColors.green).frame(width: 24)
                                    Text("时区").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                    Spacer(minLength: 0)
                                    Text(schedule.timeZoneID).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                        .lineLimit(1)
                                    WeUIAccessory()
                                }
                                .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                            }
                            .buttonStyle(WeUICellButtonStyle())

                            ForEach(0..<7, id: \.self) { index in
                                Button { editingDay = index } label: {
                                    HStack(spacing: 12) {
                                        Text(dayNames[index]).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                            .frame(width: 42, alignment: .leading)
                                        Text(summary(schedule.days[index]))
                                            .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                                            .lineLimit(2).multilineTextAlignment(.trailing)
                                        Spacer(minLength: 0)
                                        WeUIAccessory()
                                    }
                                    .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                                    .overlay(alignment: .bottom) { WeChatSeparator(inset: 70) }
                                }
                                .buttonStyle(WeUICellButtonStyle())
                            }

                            if let validation = schedule.validationError {
                                Text(validation).font(.system(size: 13)).foregroundStyle(WeUIStyle.warning)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 10)
                            }
                            Button(action: saveHours) {
                                saveButtonLabel("保存营业时间", busy: savingHours)
                            }
                            .buttonStyle(WeUIPrimaryButtonStyle())
                            .padding(16).background(WeUIStyle.surface)
                            .disabled(!store.isPremium || !canSaveHours || !hoursDirty || savingHours)
                        }
                        .id(BusinessProfileShortcut.hours)
                    }
                    .padding(.top, 10)
                }
                .background(WeColors.canvas)
                .onAppear {
                    guard let focusSection else { return }
                    DispatchQueue.main.async { proxy.scrollTo(focusSection, anchor: .top) }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            apply(store.businessProfileInfo)
            if store.myUserID > 0 { store.requestUserProfile(store.myUserID) }
            store.loadConnectedBusinessBot()
        }
        .onChange(of: store.businessProfileInfo) { _, value in apply(value) }
        .sheet(isPresented: $showingMap) {
            BusinessLocationMapPicker(latitude: latitude, longitude: longitude) { latitude, longitude in
                self.latitude = latitude
                self.longitude = longitude
                locationDirty = true
            }
        }
        .sheet(isPresented: $showingTimeZones) {
            BusinessTimeZonePicker(selected: schedule.timeZoneID) { identifier in
                schedule.timeZoneID = identifier
                hoursDirty = true
            }
        }
        .sheet(isPresented: Binding(get: { editingDay != nil }, set: { if !$0 { editingDay = nil } })) {
            if let editingDay {
                BusinessHoursDayEditor(day: schedule.days[editingDay], title: dayNames[editingDay]) { day in
                    schedule.days[editingDay] = day
                    hoursDirty = true
                    self.editingDay = nil
                }
            }
        }
        .alert("操作未完成", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("知道了", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var coordinateSummary: String {
        guard let latitude, let longitude else { return "未设置" }
        return String(format: "%.4f, %.4f", latitude, longitude)
    }

    private func businessMessageRow(title: String, detail: String, enabled: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: title == "问候消息" ? "hand.wave" : "moon.zzz")
                .foregroundStyle(WeColors.green).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                Text(detail).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Text(enabled ? "已开启" : "未开启")
                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .frame(minHeight: 58).background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 52) }
        .contentShape(Rectangle())
    }

    private func saveButtonLabel(_ title: String, busy: Bool) -> some View {
        Group {
            if busy { ProgressView().tint(.white) }
            else { Text(title) }
        }
    }

    private func summary(_ day: BusinessHoursDay) -> String {
        guard !day.intervals.isEmpty else { return "休息" }
        return day.intervals.sorted { $0.startMinute < $1.startMinute }.map { interval in
            if interval.startMinute == 0 && interval.endMinute == BusinessHoursSchedule.minutesPerDay {
                return "全天营业"
            }
            return "\(timeText(interval.startMinute)) - \(timeText(interval.endMinute))"
        }.joined(separator: "、")
    }

    private func timeText(_ minute: Int) -> String {
        if minute == BusinessHoursSchedule.minutesPerDay { return "24:00" }
        let normalized = minute % BusinessHoursSchedule.minutesPerDay
        let time = String(format: "%02d:%02d", normalized / 60, normalized % 60)
        return minute > BusinessHoursSchedule.minutesPerDay ? "次日 \(time)" : time
    }

    private func apply(_ info: BusinessProfileInfo?) {
        let info = info ?? BusinessProfileInfo(location: nil, openingHours: nil)
        if !locationDirty {
            address = info.location?.address ?? ""
            latitude = info.location?.latitude
            longitude = info.location?.longitude
        }
        if !hoursDirty { schedule = info.openingHours ?? .empty }
    }

    private func saveLocation() {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard locationValid else {
            errorMessage = trimmed.isEmpty ? "请输入营业地址" : "地址最多可输入 96 个字符"
            return
        }
        let value = trimmed.isEmpty && latitude == nil && longitude == nil
            ? nil
            : BusinessProfileLocation(address: trimmed, latitude: latitude, longitude: longitude)
        savingLocation = true
        store.saveBusinessLocation(value) { error in
            savingLocation = false
            if let error { errorMessage = error }
            else { locationDirty = false }
        }
    }

    private func saveHours() {
        guard canSaveHours else { return }
        let value = schedule.days.allSatisfy { $0.intervals.isEmpty } ? nil : schedule
        savingHours = true
        store.saveBusinessOpeningHours(value) { error in
            savingHours = false
            if let error { errorMessage = error }
            else { hoursDirty = false }
        }
    }
}

private struct BusinessStartPageEditor: View {
    @Bindable var store: TelegramStore
    @State private var draft = BusinessStartPage(title: "", message: "", sticker: nil)
    @State private var original: BusinessStartPage?
    @State private var isSaving = false
    @State private var showingStickerPicker = false
    @State private var errorMessage: String?

    private var valueToSave: BusinessStartPage? {
        draft.title.isEmpty && draft.message.isEmpty && draft.sticker == nil ? nil : draft
    }
    private var isDirty: Bool { valueToSave != original }
    private var validationError: String? { valueToSave?.validationError }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "开始页")
            ScrollView {
                VStack(spacing: 10) {
                    if !store.isPremium {
                        NavigationLink(destination: PremiumView(store: store)) {
                            HStack(spacing: 12) {
                                Image(systemName: "briefcase.fill").foregroundStyle(.orange).frame(width: 24)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Telegram Business").foregroundStyle(WeUIStyle.primaryText)
                                    Text("开始页需要 Business 订阅")
                                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                }
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .font(.system(size: 16)).padding(16).background(WeUIStyle.surface)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "欢迎内容")
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("标题", text: $draft.title, axis: .vertical)
                                .font(.system(size: 16)).lineLimit(1...2)
                                .onChange(of: draft.title) { _, value in
                                    if value.count > 32 { draft.title = String(value.prefix(32)) }
                                }
                            HStack {
                                Spacer()
                                Text("\(draft.title.count)/32").font(.system(size: 12))
                                    .foregroundStyle(WeUIStyle.tertiaryText)
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12).background(WeUIStyle.surface)
                        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }

                        VStack(alignment: .leading, spacing: 8) {
                            TextField("欢迎消息", text: $draft.message, axis: .vertical)
                                .font(.system(size: 16)).lineLimit(3...6)
                                .onChange(of: draft.message) { _, value in
                                    if value.count > 70 { draft.message = String(value.prefix(70)) }
                                }
                            HStack {
                                Spacer()
                                Text("\(draft.message.count)/70").font(.system(size: 12))
                                    .foregroundStyle(WeUIStyle.tertiaryText)
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12).background(WeUIStyle.surface)
                    }

                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "问候贴纸")
                        Button { showingStickerPicker = true } label: {
                            HStack(spacing: 12) {
                                if let sticker = draft.sticker {
                                    BusinessStartPageStickerImage(store: store, sticker: sticker, size: 42)
                                } else {
                                    Image(systemName: "face.smiling")
                                        .font(.system(size: 21)).foregroundStyle(WeColors.green).frame(width: 42, height: 42)
                                }
                                Text(draft.sticker == nil ? "选择贴纸" : "更换贴纸")
                                    .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .padding(.horizontal, 16).frame(minHeight: 62).background(WeUIStyle.surface)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    if let validationError {
                        Text(validationError).font(.system(size: 13)).foregroundStyle(WeUIStyle.warning)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 2)
                    }

                    Button(action: save) {
                        Group {
                            if isSaving { ProgressView().tint(.white) }
                            else { Text(valueToSave == nil && original != nil ? "清除开始页" : "保存设置") }
                        }
                    }
                    .buttonStyle(WeUIPrimaryButtonStyle())
                    .padding(16).background(WeUIStyle.surface)
                    .disabled(!store.isPremium || !isDirty || isSaving || validationError != nil)
                }
                .padding(.top, 10).padding(.bottom, 24)
            }
            .background(WeColors.canvas)
        }
        .background(WeUIStyle.background)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            apply(store.businessProfileInfo)
            store.loadStickerSets()
            if store.myUserID > 0 { store.requestUserProfile(store.myUserID) }
        }
        .onChange(of: store.businessProfileInfo) { _, info in
            if !isDirty { apply(info) }
        }
        .sheet(isPresented: $showingStickerPicker) {
            BusinessStartPageStickerPicker(store: store, selectedID: draft.sticker?.id) { sticker in
                draft.sticker = sticker
            }
        }
        .alert("操作未完成", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("知道了", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func apply(_ info: BusinessProfileInfo?) {
        original = info?.startPage
        draft = info?.startPage ?? BusinessStartPage(title: "", message: "", sticker: nil)
    }

    private func save() {
        guard validationError == nil else { return }
        isSaving = true
        store.saveBusinessStartPage(valueToSave) { error in
            isSaving = false
            if let error { errorMessage = error }
            else { apply(store.businessProfileInfo) }
        }
    }
}

private struct BusinessStartPageStickerPicker: View {
    @Bindable var store: TelegramStore
    let selectedID: Int64?
    let selection: (StickerItem?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if store.stickerSets.isEmpty {
                    if store.inputSectionErrors["sets"] != nil {
                        ContentUnavailableView {
                            Label("贴纸包加载失败", systemImage: "exclamationmark.circle")
                        } actions: {
                            Button("重试") { store.loadStickerSets() }
                        }
                    } else {
                        ProgressView("正在加载贴纸包")
                    }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            ForEach(store.stickerSets) { set in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(set.title).font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(WeUIStyle.primaryText)
                                    if let stickers = store.stickerSetContents[set.id], !stickers.isEmpty {
                                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 10) {
                                            ForEach(stickers) { sticker in
                                                Button {
                                                    selection(sticker)
                                                    dismiss()
                                                } label: {
                                                    BusinessStartPageStickerImage(store: store, sticker: sticker, size: 50)
                                                        .frame(maxWidth: .infinity).frame(height: 58)
                                                        .overlay(alignment: .topTrailing) {
                                                            if selectedID == sticker.id {
                                                                Image(systemName: "checkmark.circle.fill")
                                                                    .font(.system(size: 16)).foregroundStyle(WeColors.green)
                                                            }
                                                        }
                                                }
                                                .buttonStyle(.plain)
                                                .accessibilityLabel(sticker.emoji.isEmpty ? "选择贴纸" : "选择贴纸 \(sticker.emoji)")
                                            }
                                        }
                                    } else if store.inputSectionErrors["set:\(set.id)"] != nil {
                                        Button("加载失败，重试") { store.loadStickerSet(set.id) }
                                            .font(.system(size: 14)).foregroundStyle(WeUIStyle.link)
                                    } else {
                                        ProgressView().frame(maxWidth: .infinity).frame(height: 54)
                                            .onAppear { store.loadStickerSet(set.id) }
                                    }
                                }
                                .padding(.horizontal, 16)
                                .onAppear { store.loadStickerSet(set.id) }
                            }
                        }
                        .padding(.vertical, 16)
                    }
                }
            }
            .background(WeColors.canvas)
            .navigationTitle("选择贴纸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                if selectedID != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("移除") {
                            selection(nil)
                            dismiss()
                        }
                    }
                }
            }
            .task { store.loadStickerSets() }
        }
    }
}

private struct BusinessStartPageStickerImage: View {
    @Bindable var store: TelegramStore
    let sticker: StickerItem
    let size: CGFloat

    var body: some View {
        StickerMedia(path: store.inputMediaPaths[sticker.id] ?? sticker.path,
                     thumbnailPath: sticker.thumbnailFileID.flatMap { store.inputMediaPaths[$0] } ?? sticker.thumbnailPath,
                     format: sticker.format, fallback: sticker.emoji, displaySize: size)
            .frame(width: size, height: size)
            .onAppear { store.requestInputMedia(sticker) }
    }
}

private enum BusinessAutomaticMessageKind: Equatable {
    case greeting
    case away

    var title: String { self == .greeting ? "问候消息" : "离开消息" }
    var toggleTitle: String { self == .greeting ? "启用问候消息" : "启用离开消息" }
}

private enum BusinessAwayScheduleChoice: String, CaseIterable, Hashable {
    case always
    case outsideBusinessHours
    case custom

    var title: String {
        switch self {
        case .always: "始终发送"
        case .outsideBusinessHours: "非营业时间发送"
        case .custom: "自定义日期范围"
        }
    }
}

private struct BusinessAutomaticMessageDraft: Hashable {
    var isEnabled = false
    var shortcutID: Int32?
    var recipients = BusinessMessageRecipients.allPrivateChats
    var inactivityDays = 7
    var scheduleChoice: BusinessAwayScheduleChoice = .always
    var customStartDate = Date().addingTimeInterval(60 * 60)
    var customEndDate = Date().addingTimeInterval(24 * 60 * 60)
    var offlineOnly = true
}

private struct BusinessAutomaticMessageSettingsView: View {
    @Bindable var store: TelegramStore
    let kind: BusinessAutomaticMessageKind
    @State private var draft = BusinessAutomaticMessageDraft()
    @State private var isDirty = false
    @State private var isSaving = false
    @State private var showingRecipientChats = false
    @State private var errorMessage: String?

    private var selectedShortcut: QuickReplyShortcutItem? {
        guard let id = draft.shortcutID else { return nil }
        return store.quickReplyShortcuts.first { $0.id == id }
    }

    private var validationError: String? {
        guard draft.isEnabled else { return nil }
        guard let shortcutID = draft.shortcutID,
              store.quickReplyShortcuts.contains(where: { $0.id == shortcutID }) else {
            return "请选择一个现有快捷回复"
        }
        if let error = draft.recipients.validationError { return error }
        switch kind {
        case .greeting:
            guard [7, 14, 21, 28].contains(draft.inactivityDays) else { return "问候间隔无效" }
        case .away:
            if draft.scheduleChoice == .outsideBusinessHours,
               store.businessProfileInfo?.openingHours == nil {
                return "请先设置营业时间"
            }
            if draft.scheduleChoice == .custom {
                guard let start = timestamp(draft.customStartDate),
                      let end = timestamp(draft.customEndDate), start < end else {
                    return "自定义结束时间必须晚于开始时间，且需位于 2038 年以前"
                }
            }
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: kind.title)
            ScrollView {
                VStack(spacing: 10) {
                    if !store.isPremium {
                        NavigationLink(destination: PremiumView(store: store)) {
                            HStack(spacing: 12) {
                                Image(systemName: "briefcase.fill").foregroundStyle(.orange).frame(width: 24)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Telegram Business").foregroundStyle(WeUIStyle.primaryText)
                                    Text("自动消息需要 Business 订阅")
                                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                }
                                Spacer(minLength: 0)
                                WeUIAccessory()
                            }
                            .font(.system(size: 16)).padding(16).background(WeUIStyle.surface)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "自动发送")
                        Toggle(kind.toggleTitle, isOn: binding(\.isEnabled))
                            .font(.system(size: 16)).tint(WeColors.green)
                            .padding(.horizontal, 16).frame(minHeight: 56)
                            .background(WeUIStyle.surface)
                            .disabled(!store.isPremium)
                    }

                    if draft.isEnabled {
                        shortcutSection
                        recipientSection
                        if kind == .greeting {
                            greetingSection
                        } else {
                            awaySection
                        }
                    }

                    if let validationError {
                        Text(validationError).font(.system(size: 13)).foregroundStyle(WeUIStyle.warning)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16).padding(.top, 2)
                    }

                    Button(action: save) {
                        Group {
                            if isSaving { ProgressView().tint(.white) }
                            else { Text(draft.isEnabled ? "保存设置" : "关闭消息") }
                        }
                    }
                    .buttonStyle(WeUIPrimaryButtonStyle())
                    .padding(16).background(WeUIStyle.surface)
                    .disabled(!store.isPremium || !isDirty || isSaving || validationError != nil)
                }
                .padding(.top, 10).padding(.bottom, 24)
            }
            .background(WeColors.canvas)
        }
        .background(WeUIStyle.background)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            apply(store.businessProfileInfo)
            if store.myUserID > 0 { store.requestUserProfile(store.myUserID) }
        }
        .onChange(of: store.businessProfileInfo) { _, info in
            if !isDirty { apply(info) }
        }
        .task { store.loadQuickReplyShortcuts() }
        .sheet(isPresented: $showingRecipientChats) {
            BusinessRecipientChatPicker(store: store, selectedIDs: draft.recipients.chatIDs) { ids in
                draft.recipients.chatIDs = ids
                isDirty = true
            }
        }
        .alert("操作未完成", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("知道了", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var shortcutSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "自动回复内容")
            if store.quickReplyShortcuts.isEmpty {
                NavigationLink(destination: QuickReplyShortcutsView(store: store)) {
                    HStack(spacing: 12) {
                        Image(systemName: "text.bubble").foregroundStyle(WeColors.green).frame(width: 24)
                        Text("选择快捷回复").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                        Spacer(minLength: 0)
                        Text("暂无快捷回复").font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                        WeUIAccessory()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                }
                .buttonStyle(WeUICellButtonStyle())
                .disabled(!store.isPremium)
            } else {
                Menu {
                    ForEach(store.quickReplyShortcuts) { shortcut in
                        Button {
                            draft.shortcutID = shortcut.id
                            isDirty = true
                        } label: {
                            if draft.shortcutID == shortcut.id {
                                Label("/\(shortcut.name)", systemImage: "checkmark")
                            } else {
                                Text("/\(shortcut.name)")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "text.bubble").foregroundStyle(WeColors.green).frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("快捷回复").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                            Text(selectedShortcut.map { "/\($0.name) · \($0.preview)" } ?? "选择已有快捷回复")
                                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        WeUIAccessory()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 58).background(WeUIStyle.surface)
                    .contentShape(Rectangle())
                }
                .buttonStyle(WeUICellButtonStyle())
                .disabled(!store.isPremium)
            }
        }
    }

    private var recipientSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "发送对象")
            Picker("发送范围", selection: recipientModeBinding) {
                Text("全部私聊").tag(true)
                Text("指定对象").tag(false)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(WeUIStyle.surface)
            recipientToggle("现有对话", keyPath: \.selectExistingChats)
            recipientToggle("新对话", keyPath: \.selectNewChats)
            recipientToggle("联系人", keyPath: \.selectContacts)
            recipientToggle("非联系人", keyPath: \.selectNonContacts)
            Button { showingRecipientChats = true } label: {
                HStack(spacing: 12) {
                    Text(draft.recipients.excludeSelected ? "对话例外" : "指定对话")
                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                    Spacer(minLength: 0)
                    Text(draft.recipients.chatIDs.isEmpty ? "未选择" : "\(draft.recipients.chatIDs.count) 个")
                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                    WeUIAccessory()
                }
                .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
            }
            .buttonStyle(WeUICellButtonStyle())
            .disabled(!store.isPremium)
        }
        .disabled(!store.isPremium)
    }

    private var greetingSection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "问候条件")
            Picker("无互动时间", selection: binding(\.inactivityDays)) {
                ForEach([7, 14, 21, 28], id: \.self) { days in
                    Text("\(days) 天").tag(days)
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
        }
        .disabled(!store.isPremium)
    }

    private var awaySection: some View {
        VStack(spacing: 0) {
            WeChatSectionHeader(title: "发送排期")
            Menu {
                ForEach(BusinessAwayScheduleChoice.allCases, id: \.self) { choice in
                    Button(choice.title) {
                        draft.scheduleChoice = choice
                        isDirty = true
                    }
                    .disabled(choice == .outsideBusinessHours && store.businessProfileInfo?.openingHours == nil)
                }
            } label: {
                HStack(spacing: 12) {
                    Text("发送时机").font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                    Spacer(minLength: 0)
                    Text(draft.scheduleChoice.title).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                    WeUIAccessory()
                }
                .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
            }
            .buttonStyle(WeUICellButtonStyle())
            .disabled(!store.isPremium)

            if draft.scheduleChoice == .custom {
                dateRow("开始时间", keyPath: \.customStartDate)
                dateRow("结束时间", keyPath: \.customEndDate)
            }
            if draft.scheduleChoice == .outsideBusinessHours,
               store.businessProfileInfo?.openingHours == nil {
                Text("请先在 Business 资料中设置营业时间")
                    .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 10).background(WeUIStyle.surface)
            }
            Toggle("仅在我离线时发送", isOn: binding(\.offlineOnly))
                .font(.system(size: 16)).tint(WeColors.green)
                .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
        }
        .disabled(!store.isPremium)
    }

    private var recipientModeBinding: Binding<Bool> {
        Binding(get: { draft.recipients.excludeSelected }, set: { value in
            guard value != draft.recipients.excludeSelected else { return }
            draft.recipients = BusinessMessageRecipients(
                excludedChatIDs: draft.recipients.excludedChatIDs,
                excludeSelected: value
            )
            isDirty = true
        })
    }

    private func recipientBinding(_ keyPath: WritableKeyPath<BusinessMessageRecipients, Bool>) -> Binding<Bool> {
        Binding(get: { draft.recipients[keyPath: keyPath] }, set: { value in
            draft.recipients[keyPath: keyPath] = value
            isDirty = true
        })
    }

    private func recipientToggle(_ title: String,
                                 keyPath: WritableKeyPath<BusinessMessageRecipients, Bool>) -> some View {
        Toggle("\(draft.recipients.excludeSelected ? "排除" : "包括")\(title)",
               isOn: recipientBinding(keyPath))
            .font(.system(size: 16)).tint(WeColors.green)
            .padding(.horizontal, 16).frame(minHeight: 52).background(WeUIStyle.surface)
    }

    private func dateRow(_ title: String, keyPath: WritableKeyPath<BusinessAutomaticMessageDraft, Date>) -> some View {
        HStack {
            Text(title).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 8)
            DatePicker(title, selection: binding(keyPath), in: dateRange,
                       displayedComponents: [.date, .hourAndMinute])
                .labelsHidden().tint(WeColors.green)
        }
        .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    private var dateRange: ClosedRange<Date> {
        Date(timeIntervalSince1970: 0)...Date(timeIntervalSince1970: Double(Int32.max))
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<BusinessAutomaticMessageDraft, Value>) -> Binding<Value> {
        Binding(get: { draft[keyPath: keyPath] }, set: { value in
            draft[keyPath: keyPath] = value
            isDirty = true
        })
    }

    private func timestamp(_ date: Date) -> Int32? {
        let value = date.timeIntervalSince1970
        guard value.isFinite, value >= 0, value <= Double(Int32.max) else { return nil }
        return Int32(value)
    }

    private func apply(_ info: BusinessProfileInfo?) {
        var value = BusinessAutomaticMessageDraft()
        switch kind {
        case .greeting:
            if let settings = info?.greetingMessageSettings {
                value.isEnabled = true
                value.shortcutID = settings.shortcutID
                value.recipients = settings.recipients
                value.inactivityDays = settings.inactivityDays
            }
        case .away:
            if let settings = info?.awayMessageSettings {
                value.isEnabled = true
                value.shortcutID = settings.shortcutID
                value.recipients = settings.recipients
                value.offlineOnly = settings.offlineOnly
                switch settings.schedule {
                case .always:
                    value.scheduleChoice = .always
                case .outsideBusinessHours:
                    value.scheduleChoice = .outsideBusinessHours
                case let .custom(startDate, endDate):
                    value.scheduleChoice = .custom
                    value.customStartDate = Date(timeIntervalSince1970: Double(startDate))
                    value.customEndDate = Date(timeIntervalSince1970: Double(endDate))
                }
            }
        }
        draft = value
        isDirty = false
    }

    private func save() {
        if let validationError { errorMessage = validationError; return }
        let completion: (String?) -> Void = { error in
            isSaving = false
            if let error {
                errorMessage = error
            } else {
                isDirty = false
            }
        }
        isSaving = true
        switch kind {
        case .greeting:
            let settings: BusinessGreetingMessageSettings? = draft.isEnabled
                ? BusinessGreetingMessageSettings(shortcutID: draft.shortcutID ?? 0,
                    recipients: draft.recipients, inactivityDays: draft.inactivityDays)
                : nil
            store.saveBusinessGreetingMessageSettings(settings, completion: completion)
        case .away:
            let schedule: BusinessAwayMessageSchedule
            switch draft.scheduleChoice {
            case .always:
                schedule = .always
            case .outsideBusinessHours:
                schedule = .outsideBusinessHours
            case .custom:
                guard let start = timestamp(draft.customStartDate), let end = timestamp(draft.customEndDate) else {
                    isSaving = false
                    errorMessage = "自定义时间需位于 2038 年以前"
                    return
                }
                schedule = .custom(startDate: start, endDate: end)
            }
            let settings: BusinessAwayMessageSettings? = draft.isEnabled
                ? BusinessAwayMessageSettings(shortcutID: draft.shortcutID ?? 0,
                    recipients: draft.recipients, schedule: schedule, offlineOnly: draft.offlineOnly)
                : nil
            store.saveBusinessAwayMessageSettings(settings, completion: completion)
        }
    }
}

private struct BusinessRecipientChatPicker: View {
    @Bindable var store: TelegramStore
    let selectedIDs: [Int64]
    let onSave: ([Int64]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int64>
    @State private var query = ""
    @State private var selectionError: String?

    init(store: TelegramStore, selectedIDs: [Int64], onSave: @escaping ([Int64]) -> Void) {
        self.store = store
        self.selectedIDs = selectedIDs
        self.onSave = onSave
        _selected = State(initialValue: Set(selectedIDs))
    }

    private var chats: [ChatItem] {
        var seen = Set<Int64>()
        return (store.chats + store.archivedChats).filter { chat in
            guard chat.userID != nil, !chat.isBot, !chat.isSecret, !chat.isSavedMessages,
                  seen.insert(chat.id).inserted else { return false }
            return query.isEmpty || chat.title.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "选择私聊", actionTitle: "完成") {
                onSave(selected.sorted())
                dismiss()
            }
            SearchBox(text: $query, prompt: "搜索私聊")
            if !selected.isEmpty {
                Text("已选择 \(selected.count) 个私聊")
                    .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8).background(WeUIStyle.surface)
            }
            if let selectionError {
                Text(selectionError).font(.system(size: 13)).foregroundStyle(WeUIStyle.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 6)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(chats) { chat in
                        Button {
                            if selected.contains(chat.id) {
                                selected.remove(chat.id)
                                selectionError = nil
                            } else if selected.count >= 100 {
                                selectionError = "最多可选择 100 个私聊"
                            } else {
                                selected.insert(chat.id)
                                selectionError = nil
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected.contains(chat.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 23, weight: .light))
                                    .foregroundStyle(selected.contains(chat.id) ? WeColors.green : WeUIStyle.tertiaryText)
                                    .frame(width: 28)
                                Avatar(name: chat.title, group: false, size: 40,
                                       photoPath: chat.avatarPath, assetName: chat.avatarAssetName)
                                Text(chat.title).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 60).background(WeUIStyle.surface)
                            .overlay(alignment: .bottom) { WeChatSeparator(inset: 96) }
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }
                    if chats.isEmpty { EmptyState(text: "没有找到私聊") }
                    if !store.allChatsLoaded {
                        Button("加载更多对话") { store.loadMoreChats() }
                            .font(.system(size: 14)).foregroundStyle(WeColors.green)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(WeUIStyle.background)
        }
        .background(WeUIStyle.background)
    }
}

private struct BusinessLocationMapPicker: View {
    let onSelect: (Double?, Double?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var center: CLLocationCoordinate2D
    @State private var camera: MapCameraPosition
    @State private var hasCoordinate: Bool
    private let initialCenter: CLLocationCoordinate2D

    init(latitude: Double?, longitude: Double?, onSelect: @escaping (Double?, Double?) -> Void) {
        let hasCoordinate = latitude != nil && longitude != nil
        let coordinate = CLLocationCoordinate2D(latitude: latitude ?? 37.7749,
                                                longitude: longitude ?? -122.4194)
        self.onSelect = onSelect
        initialCenter = coordinate
        _center = State(initialValue: coordinate)
        _camera = State(initialValue: .region(MKCoordinateRegion(center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02))))
        _hasCoordinate = State(initialValue: hasCoordinate)
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "选择地图位置", actionTitle: "使用") {
                onSelect(hasCoordinate ? center.latitude : nil, hasCoordinate ? center.longitude : nil)
                dismiss()
            }
            Map(position: $camera) {
                if hasCoordinate { Marker("营业地点", coordinate: center).tint(WeColors.green) }
            }
            .mapControls { MapCompass(); MapScaleView() }
            .onMapCameraChange(frequency: .onEnd) { context in
                center = context.region.center
                if abs(context.region.center.latitude - initialCenter.latitude) > 0.000001 ||
                    abs(context.region.center.longitude - initialCenter.longitude) > 0.000001 {
                    hasCoordinate = true
                }
            }
            HStack(spacing: 12) {
                Image(systemName: "mappin.and.ellipse").foregroundStyle(WeColors.green)
                Text(hasCoordinate ? String(format: "%.5f, %.5f", center.latitude, center.longitude) : "未设置地图坐标")
                    .font(.system(size: 14)).foregroundStyle(WeUIStyle.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("移除坐标") { hasCoordinate = false }
                    .font(.system(size: 14)).disabled(!hasCoordinate)
            }
            .padding(16).background(WeUIStyle.surface)
        }
        .presentationDetents([.large])
    }
}

private struct BusinessTimeZonePicker: View {
    let selected: String
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var identifiers: [String] {
        TimeZone.knownTimeZoneIdentifiers.filter {
            query.isEmpty || $0.localizedCaseInsensitiveContains(query) ||
                (TimeZone(identifier: $0)?.localizedName(for: .standard, locale: .current)?.localizedCaseInsensitiveContains(query) ?? false)
        }.sorted()
    }

    var body: some View {
        NavigationStack {
            List(identifiers, id: \.self) { identifier in
                Button {
                    onSelect(identifier)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(identifier).foregroundStyle(WeUIStyle.primaryText)
                            if let name = TimeZone(identifier: identifier)?.localizedName(for: .standard, locale: .current) {
                                Text(name).font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                            }
                        }
                        Spacer(minLength: 0)
                        if identifier == selected { Image(systemName: "checkmark").foregroundStyle(WeColors.green) }
                    }
                }
                .listRowBackground(WeUIStyle.surface)
            }
            .scrollContentBackground(.hidden)
            .background(WeColors.canvas)
            .navigationTitle("选择时区")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } } }
            .searchable(text: $query, prompt: "搜索时区")
        }
    }
}

private struct BusinessHoursDayEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var day: BusinessHoursDay
    let title: String
    let onSave: (BusinessHoursDay) -> Void

    init(day: BusinessHoursDay, title: String, onSave: @escaping (BusinessHoursDay) -> Void) {
        _day = State(initialValue: day)
        self.title = title
        self.onSave = onSave
    }

    private var hasOverlap: Bool {
        let ranges = day.intervals.sorted { $0.startMinute < $1.startMinute }
        return zip(ranges, ranges.dropFirst()).contains { $0.endMinute > $1.startMinute }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeChatSheetHeader(title: "\(title)营业时间", actionTitle: "完成", actionEnabled: !hasOverlap) {
                onSave(day)
            }
            ScrollView {
                VStack(spacing: 10) {
                    Toggle("营业", isOn: Binding(get: { !day.intervals.isEmpty }, set: { isOpen in
                        day.intervals = isOpen ? [BusinessHoursInterval(startMinute: 9 * 60, endMinute: 18 * 60)] : []
                    }))
                    .font(.system(size: 16)).padding(16).background(WeUIStyle.surface)

                    if !day.intervals.isEmpty {
                        Button("设为全天营业") {
                            day.intervals = [BusinessHoursInterval(startMinute: 0,
                                                                   endMinute: BusinessHoursSchedule.minutesPerDay)]
                        }
                        .font(.system(size: 15)).frame(maxWidth: .infinity, minHeight: 48)
                        .background(WeUIStyle.surface)

                        ForEach(day.intervals.sorted { $0.startMinute < $1.startMinute }) { interval in
                            intervalRow(interval)
                        }

                        Button {
                            if let candidate = nextInterval() { day.intervals.append(candidate) }
                        } label: {
                            Label("添加时段", systemImage: "plus")
                                .font(.system(size: 15)).frame(maxWidth: .infinity, minHeight: 48)
                                .background(WeUIStyle.surface)
                        }
                        .disabled(day.intervals.count >= 28 || nextInterval() == nil)
                    }
                    if hasOverlap {
                        Text("同一天的营业时段不能重叠").font(.system(size: 13)).foregroundStyle(WeUIStyle.warning)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    }
                }
                .padding(16)
            }
            .background(WeColors.canvas)
        }
        .presentationDetents([.medium, .large])
    }

    private func intervalRow(_ interval: BusinessHoursInterval) -> some View {
        HStack(spacing: 5) {
            Text("开始").font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
            DatePicker("", selection: timeBinding(interval.id, isStart: true), displayedComponents: .hourAndMinute)
                .labelsHidden().fixedSize().accessibilityLabel("开始时间")
            Text("结束").font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
            DatePicker("", selection: timeBinding(interval.id, isStart: false), displayedComponents: .hourAndMinute)
                .labelsHidden().fixedSize()
                .accessibilityLabel("结束时间")
                .accessibilityHint(interval.endMinute >= BusinessHoursSchedule.minutesPerDay ? "次日结束" : "当天结束")
            if interval.endMinute >= BusinessHoursSchedule.minutesPerDay {
                Text("次日").font(.system(size: 12)).foregroundStyle(WeUIStyle.secondaryText)
            }
            Spacer(minLength: 0)
            Button(role: .destructive) { day.intervals.removeAll { $0.id == interval.id } } label: {
                Image(systemName: "trash").frame(width: 40, height: 44)
            }
            .accessibilityLabel("删除时段")
        }
        .padding(.leading, 12).background(WeUIStyle.surface)
    }

    private func timeBinding(_ id: UUID, isStart: Bool) -> Binding<Date> {
        Binding(get: {
            let minute = day.intervals.first(where: { $0.id == id }).map { isStart ? $0.startMinute : $0.endMinute } ?? 0
            var components = DateComponents()
            components.year = 2001; components.month = 1; components.day = 1
            let normalized = minute % BusinessHoursSchedule.minutesPerDay
            components.hour = normalized / 60; components.minute = normalized % 60
            return Calendar.current.date(from: components) ?? .now
        }, set: { date in
            let components = Calendar.current.dateComponents([.hour, .minute], from: date)
            let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            guard let index = day.intervals.firstIndex(where: { $0.id == id }) else { return }
            if isStart {
                let previousEnd = day.intervals[index].endMinute
                let endOfDay = previousEnd % BusinessHoursSchedule.minutesPerDay
                day.intervals[index].startMinute = minute
                if previousEnd == BusinessHoursSchedule.minutesPerDay {
                    day.intervals[index].endMinute = BusinessHoursSchedule.minutesPerDay
                } else if previousEnd > BusinessHoursSchedule.minutesPerDay || endOfDay < minute {
                    day.intervals[index].endMinute = endOfDay + BusinessHoursSchedule.minutesPerDay
                } else {
                    day.intervals[index].endMinute = endOfDay
                }
            } else {
                day.intervals[index].setEndTime(minute)
            }
        })
    }

    private func nextInterval() -> BusinessHoursInterval? {
        let candidates = [(9 * 60, 17 * 60), (18 * 60, 22 * 60), (6 * 60, 8 * 60), (12 * 60, 14 * 60)]
        for (start, end) in candidates {
            if !day.intervals.contains(where: { start < $0.endMinute && $0.startMinute < end }) {
                return BusinessHoursInterval(startMinute: start, endMinute: end)
            }
        }
        return nil
    }
}

private enum BusinessBotRecipientList: String, Identifiable {
    case selected
    case alwaysExcluded
    var id: String { rawValue }
}

struct BusinessBotSettingsView: View {
    @Bindable var store: TelegramStore
    @State private var username = ""
    @State private var candidate: BusinessBotCandidate?
    @State private var recipients = BusinessBotRecipients.allPrivateChats
    @State private var rights = BusinessBotRights.recommended
    @State private var draftDirty = false
    @State private var verifying = false
    @State private var recipientList: BusinessBotRecipientList?
    @State private var confirmDisconnect = false
    @State private var errorMessage: String?

    private var connectedBot: BusinessConnectedBot? { store.connectedBusinessBot }
    private var targetBotID: Int64? { candidate?.botUserID ?? connectedBot?.botUserID }
    private var hasChanges: Bool {
        guard let connectedBot else { return candidate != nil }
        return candidate.map { $0.botUserID != connectedBot.botUserID } == true ||
            recipients != connectedBot.recipients || rights != connectedBot.rights
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "商业机器人")
            ScrollView {
                VStack(spacing: 10) {
                    if store.businessBotLoading && connectedBot == nil {
                        ProgressView("正在读取连接状态…").frame(maxWidth: .infinity).padding(20)
                    }
                    if let error = store.businessBotError {
                        HStack(spacing: 12) {
                            Text(error).font(.footnote).foregroundStyle(WeUIStyle.warning)
                            Spacer()
                            Button("重试") { store.loadConnectedBusinessBot() }
                                .font(.footnote).foregroundStyle(WeUIStyle.brand)
                        }.padding(16).background(WeUIStyle.surface)
                    }

                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "机器人")
                        if let connectedBot {
                            HStack(spacing: 12) {
                                Image(systemName: "cpu").foregroundStyle(WeColors.green).frame(width: 24)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(store.userNames[connectedBot.botUserID] ?? "已连接机器人")
                                        .font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
                                    Text("用户 ID：\(connectedBot.botUserID)")
                                        .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                }
                                Spacer(minLength: 0)
                                Text("已连接").font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                            }.padding(16).frame(minHeight: 62).background(WeUIStyle.surface)
                                .overlay(alignment: .bottom) { WeChatSeparator(inset: 52) }
                        }
                        HStack(spacing: 10) {
                            TextField("输入支持 Business 的机器人用户名", text: $username)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .font(.system(size: 16))
                                .onChange(of: username) { _, _ in candidate = nil }
                            Button {
                                verifyBot()
                            } label: {
                                if verifying { ProgressView() } else { Text("验证") }
                            }
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(WeUIStyle.brand)
                            .disabled(verifying || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 54).background(WeUIStyle.surface)
                        if let candidate {
                            Text("已验证：\(candidate.name) · @\(candidate.username)")
                                .font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16).padding(.vertical, 10).background(WeUIStyle.surface)
                        }
                    }

                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "接收范围")
                        Picker("访问方式", selection: accessModeBinding) {
                            Text("所有私聊").tag(true)
                            Text("仅限所选").tag(false)
                        }
                        .pickerStyle(.segmented).padding(12).background(WeUIStyle.surface)

                        businessBotToggle("现有私聊", keyPath: \.selectExistingChats)
                        businessBotToggle("新私聊", keyPath: \.selectNewChats)
                        businessBotToggle("联系人", keyPath: \.selectContacts)
                        businessBotToggle("非联系人", keyPath: \.selectNonContacts)

                        Button { recipientList = .selected } label: {
                            recipientListRow(recipients.excludeSelected ? "排除指定私聊" : "允许指定私聊",
                                             count: recipients.chatIDs.count)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                        Button { recipientList = .alwaysExcluded } label: {
                            recipientListRow("始终排除的私聊", count: recipients.excludedChatIDs.count)
                        }
                        .buttonStyle(WeUICellButtonStyle())
                    }

                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "消息权限")
                        businessBotToggle("回复消息", keyPath: \.canReply, rights: true)
                        businessBotToggle("标记消息为已读", keyPath: \.canReadMessages, rights: true)
                        businessBotToggle("删除机器人发送的消息", keyPath: \.canDeleteSentMessages, rights: true)
                        businessBotToggle("删除所有消息", keyPath: \.canDeleteAllMessages, rights: true)
                    }
                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "资料权限")
                        businessBotToggle("修改姓名", keyPath: \.canEditName, rights: true)
                        businessBotToggle("修改简介", keyPath: \.canEditBio, rights: true)
                        businessBotToggle("修改头像", keyPath: \.canEditProfilePhoto, rights: true)
                        businessBotToggle("修改用户名", keyPath: \.canEditUsername, rights: true)
                    }
                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "礼物与 Stars 权限")
                        businessBotToggle("查看礼物和 Stars", keyPath: \.canViewGiftsAndStars, rights: true)
                        businessBotToggle("出售礼物", keyPath: \.canSellGifts, rights: true)
                        businessBotToggle("更改礼物设置", keyPath: \.canChangeGiftSettings, rights: true)
                        businessBotToggle("转让或升级礼物", keyPath: \.canTransferAndUpgradeGifts, rights: true)
                        businessBotToggle("转让 Stars", keyPath: \.canTransferStars, rights: true)
                    }
                    VStack(spacing: 0) {
                        WeChatSectionHeader(title: "动态权限")
                        businessBotToggle("发布、编辑和删除动态", keyPath: \.canManageStories, rights: true)
                    }

                    if connectedBot != nil {
                        Button("断开机器人授权", role: .destructive) { confirmDisconnect = true }
                            .frame(maxWidth: .infinity, minHeight: 54).background(WeUIStyle.surface)
                            .disabled(store.businessBotBusy)
                    }
                    Button {
                        save()
                    } label: {
                        if store.businessBotBusy { ProgressView().tint(.white) }
                        else { Text(connectedBot == nil ? "连接机器人" : "保存设置") }
                    }
                    .buttonStyle(WeUIPrimaryButtonStyle()).padding(16).background(WeUIStyle.surface)
                    .disabled(store.businessBotBusy || !hasChanges || targetBotID == nil)
                }
                .padding(.top, 10).padding(.bottom, 24)
            }
            .background(WeUIStyle.background)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            store.loadConnectedBusinessBot()
            if let connectedBot { apply(connectedBot) }
        }
        .onChange(of: store.connectedBusinessBot) { _, value in
            guard !draftDirty else { return }
            if let value { apply(value) }
            else {
                candidate = nil
                username = ""
                recipients = .allPrivateChats
                rights = .recommended
            }
        }
        .sheet(item: $recipientList) { list in
            BusinessRecipientChatPicker(
                store: store,
                selectedIDs: list == .selected ? recipients.chatIDs : recipients.excludedChatIDs
            ) { ids in
                if list == .selected { recipients.chatIDs = ids }
                else { recipients.excludedChatIDs = ids }
                draftDirty = true
            }
        }
        .confirmationDialog("断开商业机器人的授权？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("断开授权", role: .destructive) {
                guard let connectedBot else { return }
                store.disconnectBusinessBot(connectedBot.botUserID) { error in
                    if let error { errorMessage = error }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("操作未完成", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("知道了", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var accessModeBinding: Binding<Bool> {
        Binding(get: { recipients.excludeSelected }, set: { value in
            guard recipients.excludeSelected != value else { return }
            recipients.excludeSelected = value
            recipients.chatIDs = []
            recipients.selectExistingChats = false
            recipients.selectNewChats = false
            recipients.selectContacts = false
            recipients.selectNonContacts = false
            draftDirty = true
        })
    }

    private func businessBotToggle(_ title: String, keyPath: WritableKeyPath<BusinessBotRecipients, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { recipients[keyPath: keyPath] }, set: {
            recipients[keyPath: keyPath] = $0
            draftDirty = true
        }))
        .font(.system(size: 16)).tint(WeColors.green).padding(.horizontal, 16).frame(minHeight: 52)
        .background(WeUIStyle.surface).overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    private func businessBotToggle(_ title: String, keyPath: WritableKeyPath<BusinessBotRights, Bool>, rights _: Bool) -> some View {
        Toggle(title, isOn: Binding(get: { rights[keyPath: keyPath] }, set: {
            rights[keyPath: keyPath] = $0
            draftDirty = true
        }))
        .font(.system(size: 16)).tint(WeColors.green).padding(.horizontal, 16).frame(minHeight: 52)
        .background(WeUIStyle.surface).overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    private func recipientListRow(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.system(size: 16)).foregroundStyle(WeUIStyle.primaryText)
            Spacer(minLength: 8)
            Text("\(count) 个").font(.system(size: 13)).foregroundStyle(WeUIStyle.secondaryText)
            WeUIAccessory()
        }
        .padding(.horizontal, 16).frame(minHeight: 52).background(WeUIStyle.surface)
        .overlay(alignment: .bottom) { WeChatSeparator(inset: 16) }
    }

    private func apply(_ bot: BusinessConnectedBot) {
        recipients = bot.recipients
        rights = bot.rights
        candidate = nil
        username = ""
        draftDirty = false
        store.requestUserProfile(bot.botUserID)
    }

    private func verifyBot() {
        verifying = true
        errorMessage = nil
        store.validateBusinessBot(username: username) { value, error in
            verifying = false
            if let error { errorMessage = error; return }
            guard let value else { errorMessage = "机器人验证失败"; return }
            candidate = value
            username = value.username
        }
    }

    private func save() {
        guard let botUserID = targetBotID else { return }
        let value = BusinessConnectedBot(botUserID: botUserID, recipients: recipients, rights: rights)
        store.saveBusinessConnectedBot(value) { error in
            if let error { errorMessage = error }
            else {
                candidate = nil
                username = ""
                draftDirty = false
            }
        }
    }
}
