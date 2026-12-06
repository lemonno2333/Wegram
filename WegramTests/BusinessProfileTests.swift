import XCTest
@testable import Wegram

@MainActor
final class BusinessProfileTests: XCTestCase {
    private final class Requests {
        var items: [[String: Any]] = []

        func last(_ type: String) throws -> [String: Any] {
            try XCTUnwrap(items.last { $0.string("@type") == type }, "Missing request: \(type)")
        }

        func count(_ type: String) -> Int { items.filter { $0.string("@type") == type }.count }
    }

    private func makeStore(_ requests: Requests = Requests()) -> (TelegramStore, Requests) {
        let store = TelegramStore(requestSender: { requests.items.append($0) },
            sessionDefaults: UserDefaults(suiteName: "BusinessProfileTests.\(UUID().uuidString)")!)
        store.stage = .ready
        return (store, requests)
    }

    private func setAccount(_ store: TelegramStore, premium: Bool = true, id: Int64 = 9001) {
        store.handle(["@type": "user", "id": id, "first_name": "Me",
                      "is_premium": premium, "@extra": "me"])
    }

    private func answer(_ request: [String: Any], in store: TelegramStore) {
        store.handle(["@type": "ok", "@extra": request.string("@extra")])
    }

    private func answer(_ request: [String: Any], _ response: [String: Any], in store: TelegramStore) {
        var event = response
        event["@extra"] = request.string("@extra")
        store.handle(event)
    }

    private func setInstalledSticker(_ sticker: StickerItem, setID: Int64 = 77, in store: TelegramStore) {
        store.stickerSets = [StickerSetItem(id: setID, title: "问候贴纸", cover: sticker, count: 1)]
        store.stickerSetContents[setID] = [sticker]
    }

    func testBusinessInfoEventsOnlyUpdateTheCurrentAccountAndClearWhenRemoved() {
        let (store, _) = makeStore()
        setAccount(store)
        let recipients: [String: Any] = ["@type": "businessRecipients", "chat_ids": [Int64(41)],
            "excluded_chat_ids": [Int64(42)], "select_existing_chats": true,
            "select_new_chats": false, "select_contacts": true,
            "select_non_contacts": false, "exclude_selected": false]
        let greeting: [String: Any] = ["@type": "businessGreetingMessageSettings", "shortcut_id": 12,
            "recipients": recipients, "inactivity_days": 14]
        let away: [String: Any] = ["@type": "businessAwayMessageSettings", "shortcut_id": 13,
            "recipients": recipients,
            "schedule": ["@type": "businessAwayMessageScheduleCustom", "start_date": 1_800_000_000,
                         "end_date": 1_800_086_400], "offline_only": true]
        let schedule: [String: Any] = ["@type": "businessOpeningHours", "time_zone_id": "UTC",
            "opening_hours": [["@type": "businessOpeningHoursInterval", "start_minute": 540, "end_minute": 1020]]]
        let startPageSticker: [String: Any] = ["@type": "sticker", "set_id": 77, "emoji": "👋",
            "format": ["@type": "stickerFormatWebp"],
            "sticker": ["@type": "file", "id": 8801],
            "thumbnail": ["@type": "thumbnail", "file": ["@type": "file", "id": 8802]]]
        let startPage: [String: Any] = ["@type": "businessStartPage", "title": "Welcome",
            "message": "Hello there", "sticker": startPageSticker]
        let business: [String: Any] = ["@type": "businessInfo",
            "location": ["@type": "businessLocation", "address": "Taipei",
                         "location": ["@type": "location", "latitude": 25.03, "longitude": 121.56,
                                      "horizontal_accuracy": 0.0]],
            "opening_hours": schedule, "greeting_message_settings": greeting,
            "away_message_settings": away, "start_page": startPage]

        store.handle(["@type": "userFullInfo", "@extra": "profile:9001", "business_info": business])
        XCTAssertEqual(store.businessProfileInfo?.location?.address, "Taipei")
        XCTAssertEqual(store.businessProfileInfo?.location?.latitude, 25.03)
        XCTAssertEqual(store.businessProfileInfo?.openingHours?.days[0].intervals.first?.startMinute, 540)
        XCTAssertEqual(store.businessProfileInfo?.greetingMessageSettings?.shortcutID, 12)
        XCTAssertEqual(store.businessProfileInfo?.greetingMessageSettings?.inactivityDays, 14)
        XCTAssertEqual(store.businessProfileInfo?.awayMessageSettings?.shortcutID, 13)
        XCTAssertEqual(store.businessProfileInfo?.awayMessageSettings?.schedule,
                       .custom(startDate: 1_800_000_000, endDate: 1_800_086_400))
        XCTAssertTrue(store.businessProfileInfo?.awayMessageSettings?.offlineOnly == true)
        XCTAssertEqual(store.businessProfileInfo?.startPage?.title, "Welcome")
        XCTAssertEqual(store.businessProfileInfo?.startPage?.message, "Hello there")
        XCTAssertEqual(store.businessProfileInfo?.startPage?.sticker?.id, 8801)
        XCTAssertEqual(store.businessProfileInfo?.startPage?.sticker?.thumbnailFileID, 8802)

        store.handle(["@type": "updateUserFullInfo", "user_id": 44,
                      "user_full_info": ["business_info": ["@type": "businessInfo"]]])
        XCTAssertEqual(store.businessProfileInfo?.location?.address, "Taipei")

        store.handle(["@type": "updateUserFullInfo", "user_id": 9001,
                      "user_full_info": ["business_info": ["@type": "businessInfo",
                          "location": NSNull(), "opening_hours": NSNull(),
                          "greeting_message_settings": NSNull(), "away_message_settings": NSNull(),
                          "start_page": NSNull()] ]])
        XCTAssertNotNil(store.businessProfileInfo)
        XCTAssertNil(store.businessProfileInfo?.location)
        XCTAssertNil(store.businessProfileInfo?.openingHours)
        XCTAssertNil(store.businessProfileInfo?.greetingMessageSettings)
        XCTAssertNil(store.businessProfileInfo?.awayMessageSettings)
        XCTAssertNil(store.businessProfileInfo?.startPage)

        store.handle(["@type": "updateUserFullInfo", "user_id": 9001,
                      "user_full_info": ["business_info": NSNull()]])
        XCTAssertNil(store.businessProfileInfo)
    }

    func testBusinessStartPageModelValidatesLengthsAndBuildsInputValue() throws {
        let sticker = StickerItem(id: 8801, emoji: "👋", format: .webp)
        let page = BusinessStartPage(title: "Welcome", message: "Hello", sticker: sticker)
        let value = page.tdLibValue
        XCTAssertEqual(value.string("@type"), "inputBusinessStartPage")
        XCTAssertEqual(value.string("title"), "Welcome")
        XCTAssertEqual(value.string("message"), "Hello")
        XCTAssertEqual(value.object("sticker").string("@type"), "inputFileId")
        XCTAssertEqual(value.object("sticker").int64("id"), 8801)
        XCTAssertNil(page.validationError)

        XCTAssertEqual(BusinessStartPage(title: String(repeating: "a", count: 33), message: "", sticker: nil)
            .validationError, "标题最多可输入 32 个字符")
        XCTAssertEqual(BusinessStartPage(title: "", message: String(repeating: "a", count: 71), sticker: nil)
            .validationError, "正文最多可输入 70 个字符")
        XCTAssertEqual(BusinessStartPage(title: "", message: "", sticker: nil)
            .validationError, "请填写开始页内容或选择问候贴纸")
        XCTAssertTrue(BusinessStartPage(title: "", message: "", sticker: nil).tdLibValue["sticker"] is NSNull)
    }

    func testBusinessStartPageWritesUpdateOnlyAfterSuccessAndCanBeCleared() throws {
        let (store, requests) = makeStore()
        setAccount(store)
        let original = BusinessStartPage(title: "Old", message: "Existing", sticker: nil)
        store.handle(["@type": "updateUserFullInfo", "user_id": 9001,
                      "user_full_info": ["business_info": ["@type": "businessInfo",
                          "start_page": ["@type": "businessStartPage", "title": original.title,
                                         "message": original.message, "sticker": NSNull()]]]])

        let sticker = StickerItem(id: 8801, emoji: "👋", format: .webp)
        setInstalledSticker(sticker, in: store)
        let updated = BusinessStartPage(title: "Welcome", message: "Thanks for reaching out", sticker: sticker)
        var failure: String?
        store.saveBusinessStartPage(updated) { failure = $0 }
        let failedRequest = try requests.last("setBusinessStartPage")
        XCTAssertEqual(failedRequest.object("start_page").object("sticker").int64("id"), 8801)
        XCTAssertEqual(store.businessProfileInfo?.startPage, original)
        answer(failedRequest, ["@type": "error", "code": 400, "message": "write failed"], in: store)
        XCTAssertNotNil(failure)
        XCTAssertEqual(store.businessProfileInfo?.startPage, original)

        store.saveBusinessStartPage(updated)
        let successfulRequest = try requests.last("setBusinessStartPage")
        answer(successfulRequest, in: store)
        XCTAssertEqual(store.businessProfileInfo?.startPage, updated)

        store.saveBusinessStartPage(nil)
        let clearRequest = try requests.last("setBusinessStartPage")
        XCTAssertTrue(clearRequest["start_page"] is NSNull)
        XCTAssertEqual(store.businessProfileInfo?.startPage, updated)
        answer(clearRequest, in: store)
        XCTAssertNil(store.businessProfileInfo?.startPage)
    }

    func testBusinessStartPageWritesRequirePremiumAndAnInstalledRegularSticker() {
        let (store, requests) = makeStore()
        setAccount(store, premium: false)
        let page = BusinessStartPage(title: "Hello", message: "", sticker: nil)
        var premiumError: String?
        store.saveBusinessStartPage(page) { premiumError = $0 }
        XCTAssertEqual(premiumError, "此功能需要 Telegram Business 订阅")
        XCTAssertEqual(requests.count("setBusinessStartPage"), 0)

        setAccount(store, premium: true)
        let sticker = StickerItem(id: 8801, emoji: "👋", format: .webp)
        var stickerError: String?
        store.saveBusinessStartPage(BusinessStartPage(title: "", message: "", sticker: sticker)) {
            stickerError = $0
        }
        XCTAssertEqual(stickerError, "问候贴纸必须来自已安装的普通贴纸包")
        XCTAssertEqual(requests.count("setBusinessStartPage"), 0)
    }

    func testBusinessLocationAndHoursWritesRequirePremiumAndUpdateAfterSuccess() throws {
        let (store, requests) = makeStore()
        setAccount(store, premium: false)

        var locationError: String?
        store.saveBusinessLocation(BusinessProfileLocation(address: "Cafe", latitude: nil, longitude: nil)) {
            locationError = $0
        }
        XCTAssertEqual(locationError, "此功能需要 Telegram Business 订阅")
        XCTAssertEqual(requests.count("setBusinessLocation"), 0)

        setAccount(store, premium: true)
        var emptyAddressError: String?
        store.saveBusinessLocation(BusinessProfileLocation(address: "  ", latitude: 25, longitude: 121)) {
            emptyAddressError = $0
        }
        XCTAssertEqual(emptyAddressError, "请输入营业地址")
        XCTAssertEqual(requests.count("setBusinessLocation"), 0)

        store.saveBusinessLocation(BusinessProfileLocation(address: "Cafe", latitude: 25, longitude: 121))
        let locationRequest = try requests.last("setBusinessLocation")
        XCTAssertEqual(locationRequest.object("location").string("@type"), "businessLocation")
        XCTAssertEqual(locationRequest.object("location").string("address"), "Cafe")
        answer(locationRequest, in: store)
        XCTAssertEqual(store.businessProfileInfo?.location?.address, "Cafe")

        let allDay = BusinessHoursSchedule(timeZoneID: "UTC", days: (0..<7).map { day in
            BusinessHoursDay(id: day, intervals: day == 0
                ? [BusinessHoursInterval(startMinute: 0, endMinute: 1440)] : [])
        })
        store.saveBusinessOpeningHours(allDay)
        let hoursRequest = try requests.last("setBusinessOpeningHours")
        let hours = hoursRequest.object("opening_hours")
        XCTAssertEqual(hours.string("@type"), "businessOpeningHours")
        XCTAssertEqual(hours.array("opening_hours").count, 1)
        answer(hoursRequest, in: store)
        XCTAssertEqual(store.businessProfileInfo?.openingHours?.days[0].intervals.first?.endMinute, 1440)
    }

    func testAutomaticBusinessMessageModelsRoundTripAndRejectInvalidValues() throws {
        let recipients = BusinessMessageRecipients(chatIDs: [41], excludedChatIDs: [42],
            selectExistingChats: true, selectContacts: true, excludeSelected: false)
        let greeting = BusinessGreetingMessageSettings(shortcutID: 12, recipients: recipients, inactivityDays: 14)
        let parsedGreeting = try XCTUnwrap(BusinessGreetingMessageSettings.from(greeting.tdLibValue))
        XCTAssertEqual(parsedGreeting, greeting)

        let away = BusinessAwayMessageSettings(shortcutID: 13, recipients: recipients,
            schedule: .custom(startDate: 1_800_000_000, endDate: 1_800_086_400), offlineOnly: true)
        let parsedAway = try XCTUnwrap(BusinessAwayMessageSettings.from(away.tdLibValue))
        XCTAssertEqual(parsedAway, away)
        XCTAssertEqual(away.tdLibValue.object("schedule").string("@type"), "businessAwayMessageScheduleCustom")

        XCTAssertNil(BusinessGreetingMessageSettings.from([
            "@type": "businessGreetingMessageSettings", "shortcut_id": 12,
            "recipients": recipients.tdLibValue, "inactivity_days": 10
        ]))
        XCTAssertNil(BusinessAwayMessageSettings.from([
            "@type": "businessAwayMessageSettings", "shortcut_id": 13,
            "recipients": recipients.tdLibValue,
            "schedule": ["@type": "businessAwayMessageScheduleCustom", "start_date": 20, "end_date": 10],
            "offline_only": false
        ]))

        let noRecipients = BusinessMessageRecipients(excludeSelected: false)
        XCTAssertEqual(noRecipients.validationError, "请至少选择一种发送对象")
        XCTAssertEqual(BusinessGreetingMessageSettings(shortcutID: 12, recipients: recipients,
            inactivityDays: 10).validationError, "问候间隔无效")
    }

    func testBusinessBotModelsRoundTripEveryRecipientAndRight() throws {
        let recipients = BusinessBotRecipients(chatIDs: [41], excludedChatIDs: [42],
            selectExistingChats: true, selectNewChats: true, selectContacts: false,
            selectNonContacts: true, excludeSelected: false)
        var rights = BusinessBotRights.recommended
        rights.canEditName = true
        rights.canEditBio = true
        rights.canEditProfilePhoto = true
        rights.canEditUsername = true
        rights.canViewGiftsAndStars = true
        rights.canSellGifts = true
        rights.canChangeGiftSettings = true
        rights.canTransferAndUpgradeGifts = true
        rights.canTransferStars = true
        rights.canManageStories = true
        let bot = BusinessConnectedBot(botUserID: 77, recipients: recipients, rights: rights)

        XCTAssertEqual(try XCTUnwrap(BusinessBotRecipients.from(recipients.tdLibValue)), recipients)
        XCTAssertEqual(try XCTUnwrap(BusinessBotRights.from(rights.tdLibValue)), rights)
        XCTAssertEqual(try XCTUnwrap(BusinessConnectedBot.from(bot.tdLibValue)), bot)
        XCTAssertEqual(recipients.validationError, nil)
        XCTAssertEqual(BusinessBotRecipients(excludeSelected: false).validationError,
                       "仅限所选模式至少需要一个接收对象")
    }

    func testBusinessBotValidationRequiresAConnectableBot() throws {
        let (store, requests) = makeStore()
        setAccount(store)
        var candidate: BusinessBotCandidate?
        var error: String?
        store.validateBusinessBot(username: " @helper_bot ") { candidate = $0; error = $1 }
        let lookup = try requests.last("searchPublicChat")
        XCTAssertEqual(lookup.string("username"), "helper_bot")
        answer(lookup, ["@type": "chat", "title": "Helper", "type": [
            "@type": "chatTypePrivate", "user_id": Int64(81)
        ]], in: store)
        let userRequest = try requests.last("getUser")
        XCTAssertEqual(userRequest.int64("user_id"), 81)
        answer(userRequest, ["@type": "user", "id": Int64(81), "first_name": "Helper",
            "type": ["@type": "userTypeBot", "can_connect_to_business": true]], in: store)
        XCTAssertEqual(candidate, BusinessBotCandidate(botUserID: 81, username: "helper_bot", name: "Helper"))
        XCTAssertNil(error)

        store.validateBusinessBot(username: "helper_bot") { candidate = $0; error = $1 }
        let secondLookup = try requests.last("searchPublicChat")
        answer(secondLookup, ["@type": "chat", "title": "Helper", "type": [
            "@type": "chatTypePrivate", "user_id": Int64(82)
        ]], in: store)
        let secondUser = try requests.last("getUser")
        answer(secondUser, ["@type": "user", "id": Int64(82), "first_name": "Helper",
            "type": ["@type": "userTypeBot", "can_connect_to_business": false]], in: store)
        XCTAssertNil(candidate)
        XCTAssertEqual(error, "此机器人不支持连接到 Telegram Business")

        store.validateBusinessBot(username: "not a username") { candidate = $0; error = $1 }
        XCTAssertEqual(error, "请输入有效的机器人用户名")
        XCTAssertFalse(requests.items.contains { $0.string("username") == "not a username" })
    }

    func testBusinessBotSaveAndDisconnectOnlyCommitOnSuccess() throws {
        let (store, requests) = makeStore()
        setAccount(store)
        let current = BusinessConnectedBot(botUserID: 77, recipients: .allPrivateChats, rights: .recommended)
        store.connectedBusinessBot = current
        let updated = BusinessConnectedBot(botUserID: 88,
            recipients: BusinessBotRecipients(chatIDs: [41], excludeSelected: false),
            rights: BusinessBotRights.recommended)

        var saveError: String?
        store.saveBusinessConnectedBot(updated) { saveError = $0 }
        let save = try requests.last("setBusinessConnectedBot")
        XCTAssertEqual(BusinessConnectedBot.from(save.object("bot")), updated)
        XCTAssertEqual(store.connectedBusinessBot, current)
        XCTAssertTrue(store.businessBotBusy)
        answer(save, ["@type": "error", "message": "CONNECTION_REJECTED"], in: store)
        XCTAssertEqual(saveError, "保存商业机器人设置失败：CONNECTION_REJECTED")
        XCTAssertEqual(store.connectedBusinessBot, current)
        XCTAssertFalse(store.businessBotBusy)

        store.saveBusinessConnectedBot(updated) { saveError = $0 }
        let successfulSave = try requests.last("setBusinessConnectedBot")
        answer(successfulSave, ["@type": "ok"], in: store)
        XCTAssertNil(saveError)
        XCTAssertEqual(store.connectedBusinessBot, updated)

        var disconnectError: String?
        store.disconnectBusinessBot(updated.botUserID) { disconnectError = $0 }
        let disconnect = try requests.last("deleteBusinessConnectedBot")
        XCTAssertEqual(disconnect.int64("bot_user_id"), updated.botUserID)
        answer(disconnect, ["@type": "error", "message": "FAILED"], in: store)
        XCTAssertEqual(disconnectError, "断开商业机器人失败：FAILED")
        XCTAssertEqual(store.connectedBusinessBot, updated)

        store.disconnectBusinessBot(updated.botUserID) { disconnectError = $0 }
        answer(try requests.last("deleteBusinessConnectedBot"), ["@type": "ok"], in: store)
        XCTAssertNil(disconnectError)
        XCTAssertNil(store.connectedBusinessBot)
    }

    func testBusinessBotLoadIsIndependentAndPreservesStateOnFailure() throws {
        let (store, requests) = makeStore()
        setAccount(store)
        store.connectedBusinessBot = BusinessConnectedBot(botUserID: 77,
            recipients: .allPrivateChats, rights: .recommended)
        store.loadActiveSessions()
        XCTAssertFalse(requests.items.contains { $0.string("@type") == "getBusinessConnectedBot" })

        store.loadConnectedBusinessBot()
        let failedLoad = try requests.last("getBusinessConnectedBot")
        answer(failedLoad, ["@type": "error", "code": 500, "message": "TEMPORARY_FAILURE"], in: store)
        XCTAssertFalse(store.businessBotLoading)
        XCTAssertNotNil(store.businessBotError)
        XCTAssertEqual(store.connectedBusinessBot?.botUserID, 77)

        store.loadConnectedBusinessBot()
        let absentLoad = try requests.last("getBusinessConnectedBot")
        answer(absentLoad, ["@type": "businessConnectedBotInfo", "bot": NSNull()], in: store)
        XCTAssertNil(store.businessBotError)
        XCTAssertNil(store.connectedBusinessBot)
    }

    func testAutomaticBusinessMessageWritesOnlyUpdateAfterSuccessAndCanBeDisabled() throws {
        let (store, requests) = makeStore()
        setAccount(store)
        let recipients = BusinessMessageRecipients.allPrivateChats
        let greeting = BusinessGreetingMessageSettings(shortcutID: 12, recipients: recipients, inactivityDays: 7)
        store.saveBusinessGreetingMessageSettings(greeting)
        let greetingRequest = try requests.last("setBusinessGreetingMessageSettings")
        XCTAssertEqual(greetingRequest.object("greeting_message_settings").int("shortcut_id"), 12)
        XCTAssertNil(store.businessProfileInfo)
        answer(greetingRequest, in: store)
        XCTAssertEqual(store.businessProfileInfo?.greetingMessageSettings, greeting)

        let away = BusinessAwayMessageSettings(shortcutID: 13, recipients: recipients,
            schedule: .outsideBusinessHours, offlineOnly: true)
        store.saveBusinessAwayMessageSettings(away)
        let awayRequest = try requests.last("setBusinessAwayMessageSettings")
        XCTAssertEqual(awayRequest.object("away_message_settings").object("schedule").string("@type"),
                       "businessAwayMessageScheduleOutsideOfOpeningHours")
        answer(awayRequest, in: store)
        XCTAssertEqual(store.businessProfileInfo?.awayMessageSettings, away)

        let rejectedAway = BusinessAwayMessageSettings(shortcutID: 13, recipients: recipients,
            schedule: .always, offlineOnly: false)
        var saveError: String?
        store.saveBusinessAwayMessageSettings(rejectedAway) { saveError = $0 }
        let failedRequest = try requests.last("setBusinessAwayMessageSettings")
        answer(failedRequest, ["@type": "error", "message": "服务不可用"], in: store)
        XCTAssertEqual(saveError, "保存离开消息失败：服务不可用")
        XCTAssertEqual(store.businessProfileInfo?.awayMessageSettings, away)

        store.saveBusinessGreetingMessageSettings(nil)
        let disableRequest = try requests.last("setBusinessGreetingMessageSettings")
        XCTAssertTrue(disableRequest["greeting_message_settings"] is NSNull)
        answer(disableRequest, in: store)
        XCTAssertNil(store.businessProfileInfo?.greetingMessageSettings)
    }

    func testAutomaticBusinessMessageWritesRequirePremium() {
        let (store, requests) = makeStore()
        setAccount(store, premium: false)
        let greeting = BusinessGreetingMessageSettings(shortcutID: 1,
            recipients: .allPrivateChats, inactivityDays: 7)
        let away = BusinessAwayMessageSettings(shortcutID: 1,
            recipients: .allPrivateChats, schedule: .always, offlineOnly: true)
        var errors: [String] = []
        store.saveBusinessGreetingMessageSettings(greeting) { if let error = $0 { errors.append(error) } }
        store.saveBusinessAwayMessageSettings(away) { if let error = $0 { errors.append(error) } }
        XCTAssertEqual(errors, ["此功能需要 Telegram Business 订阅", "此功能需要 Telegram Business 订阅"])
        XCTAssertEqual(requests.count("setBusinessGreetingMessageSettings"), 0)
        XCTAssertEqual(requests.count("setBusinessAwayMessageSettings"), 0)
    }

    func testOvernightHoursRoundTripAcrossWeekBoundary() throws {
        let raw: [String: Any] = ["@type": "businessOpeningHours", "time_zone_id": "UTC",
            "opening_hours": [["@type": "businessOpeningHoursInterval",
                               "start_minute": 10_020, "end_minute": 10_200]]]
        let schedule = try XCTUnwrap(BusinessHoursSchedule.from(raw))
        XCTAssertEqual(schedule.days[6].intervals.map(\.startMinute), [1380])
        XCTAssertEqual(schedule.days[6].intervals.map(\.endMinute), [1560])
        XCTAssertTrue(schedule.days[0].intervals.isEmpty)

        let ranges = schedule.tdLibValue["opening_hours"] as? [[String: Any]]
        XCTAssertEqual(ranges?.count, 1)
        XCTAssertEqual(ranges?.first?["start_minute"] as? Int, 10_020)
        XCTAssertEqual(ranges?.first?["end_minute"] as? Int, 10_200)
    }

    func testEditingOvernightEndTimeKeepsTheSelectedDayAndAllDayBoundary() {
        var interval = BusinessHoursInterval(startMinute: 23 * 60, endMinute: 60)

        interval.setEndTime(23 * 60 + 30)
        XCTAssertEqual(interval.endMinute, 23 * 60 + 30)

        interval.setEndTime(22 * 60)
        XCTAssertEqual(interval.endMinute, 24 * 60 + 22 * 60)

        var allDay = BusinessHoursInterval(startMinute: 0, endMinute: 24 * 60)
        allDay.setEndTime(0)
        XCTAssertEqual(allDay.endMinute, 24 * 60)
    }

    func testScheduleValidationRejectsOverlapsAndMoreThanTwentyEightIntervals() {
        var overlapping = BusinessHoursSchedule.empty
        overlapping.days[0].intervals = [
            BusinessHoursInterval(startMinute: 540, endMinute: 720),
            BusinessHoursInterval(startMinute: 700, endMinute: 780)
        ]
        XCTAssertEqual(overlapping.validationError, "同一天的营业时段不能重叠")

        let tooMany = BusinessHoursSchedule(timeZoneID: "UTC", days: (0..<7).map { day in
            BusinessHoursDay(id: day, intervals: (0..<5).map { index in
                BusinessHoursInterval(startMinute: index * 30, endMinute: index * 30 + 15)
            })
        })
        XCTAssertEqual(tooMany.validationError, "营业时段最多可设置 28 个")

        var overnightOverlap = BusinessHoursSchedule.empty
        overnightOverlap.days[6].intervals = [BusinessHoursInterval(startMinute: 1380, endMinute: 1560)]
        overnightOverlap.days[0].intervals = [BusinessHoursInterval(startMinute: 60, endMinute: 180)]
        XCTAssertEqual(overnightOverlap.validationError, "营业时段不能重叠")

        var weekBoundaryOverlap = BusinessHoursSchedule.empty
        weekBoundaryOverlap.days[6].intervals = [BusinessHoursInterval(startMinute: 1380, endMinute: 1560)]
        weekBoundaryOverlap.days[0].intervals = [BusinessHoursInterval(startMinute: 0, endMinute: 120)]
        XCTAssertEqual(weekBoundaryOverlap.validationError, "营业时段不能重叠")
    }

    func testLogoutClearsBusinessProfileState() {
        let (store, _) = makeStore()
        setAccount(store)
        let settings: [String: Any] = ["@type": "businessGreetingMessageSettings", "shortcut_id": 1,
            "recipients": BusinessMessageRecipients.allPrivateChats.tdLibValue, "inactivity_days": 7]
        store.handle(["@type": "updateUserFullInfo", "user_id": 9001,
                      "user_full_info": ["business_info": ["@type": "businessInfo",
                          "greeting_message_settings": settings,
                          "start_page": ["@type": "businessStartPage", "title": "Hi",
                                         "message": "", "sticker": NSNull()]]]])
        XCTAssertNotNil(store.businessProfileInfo)
        XCTAssertNotNil(store.businessProfileInfo?.greetingMessageSettings)
        XCTAssertEqual(store.businessProfileInfo?.startPage?.title, "Hi")

        store.handle(["@type": "updateAuthorizationState",
                      "authorization_state": ["@type": "authorizationStateClosed"]])
        XCTAssertNil(store.businessProfileInfo)
        store.handle(["@type": "userFullInfo", "@extra": "profile:9001",
                      "business_info": ["@type": "businessInfo"]])
        XCTAssertNil(store.businessProfileInfo)
    }
}
