import XCTest
@testable import Wegram

@MainActor
final class PollComposerTests: XCTestCase {
    private final class Requests {
        var items: [[String: Any]] = []
        func last(_ type: String) throws -> [String: Any] {
            try XCTUnwrap(items.last { $0["@type"] as? String == type }, "Missing request: \(type)")
        }
    }

    private func store(_ requests: Requests) -> TelegramStore {
        let defaults = UserDefaults(suiteName: "WegramPollTests.\(UUID().uuidString)")!
        let store = TelegramStore(requestSender: { requests.items.append($0) }, sessionDefaults: defaults)
        store.stage = .ready
        return store
    }

    private func chat(_ id: Int64, channel: Bool) -> [String: Any] {
        ["@type": "chat", "id": id, "title": "测试频道",
         "type": ["@type": "chatTypeSupergroup", "supergroup_id": 101, "is_channel": channel],
         "positions": [["@type": "chatPosition", "list": ["@type": "chatListMain"], "order": 100]],
         "permissions": ChatPermissions.all.tdPermissions]
    }

    private func draft() -> PollDraft {
        var draft = PollDraft()
        draft.question = "去哪里"
        draft.options = ["北京", "上海"]
        return draft
    }

    private func content(of request: [String: Any]) throws -> [String: Any] {
        try XCTUnwrap(request["input_message_content"] as? [String: Any])
    }

    func testChannelPollSendsAdvancedOptions() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(-100101, channel: true))
        var poll = draft()
        poll.isAnonymous = false
        poll.allowsRevoting = true
        poll.shuffleOptions = true
        poll.hideResultsUntilCloses = true
        poll.membersOnly = true
        poll.duration = .week

        store.sendPoll(poll, to: -100101)
        let content = try content(of: requests.last("sendMessage"))

        XCTAssertEqual(content["is_anonymous"] as? Bool, true)
        XCTAssertEqual(content["allows_multiple_answers"] as? Bool, false)
        XCTAssertEqual(content["allows_revoting"] as? Bool, true)
        XCTAssertEqual(content["members_only"] as? Bool, true)
        XCTAssertEqual(content["shuffle_options"] as? Bool, true)
        XCTAssertEqual(content["hide_results_until_closes"] as? Bool, true)
        XCTAssertEqual(content["open_period"] as? Int, 604_800)
        XCTAssertEqual(content["close_date"] as? Int, 0)
    }

    func testGroupPollDropsChannelOnlyAndUnscheduledOptions() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(-100101, channel: false))
        var poll = draft()
        poll.isAnonymous = false
        poll.isQuiz = true
        poll.allowsMultiple = true
        poll.allowsRevoting = false
        poll.hideResultsUntilCloses = true
        poll.membersOnly = true

        store.sendPoll(poll, to: -100101)
        let content = try content(of: requests.last("sendMessage"))

        // Quizzes are always anonymous single-answer polls.
        XCTAssertEqual(content["is_anonymous"] as? Bool, true)
        XCTAssertEqual(content["allows_multiple_answers"] as? Bool, false)
        XCTAssertEqual(content["allows_revoting"] as? Bool, false)
        // Members-only is channel-only, and hidden results need a closing time.
        XCTAssertEqual(content["members_only"] as? Bool, false)
        XCTAssertEqual(content["hide_results_until_closes"] as? Bool, false)
        XCTAssertEqual(content["open_period"] as? Int, 0)
        let type = try XCTUnwrap(content["type"] as? [String: Any])
        XCTAssertEqual(type["@type"] as? String, "inputPollTypeQuiz")
    }

    func testChannelPollSendsCountriesAndCustomCloseDate() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(-100101, channel: true))
        var poll = draft()
        poll.duration = .custom
        poll.customCloseDate = Date().addingTimeInterval(3 * 86_400)
        poll.countries = ["CN", "SG"]
        poll.hideResultsUntilCloses = true

        store.sendPoll(poll, to: -100101)
        let content = try content(of: requests.last("sendMessage"))
        let expected = Int(try XCTUnwrap(poll.customCloseDate).timeIntervalSince1970)

        XCTAssertEqual(content["country_codes"] as? [String], ["CN", "SG"])
        XCTAssertEqual(content["open_period"] as? Int, 0)
        XCTAssertEqual(content["close_date"] as? Int, expected)
        XCTAssertEqual(content["hide_results_until_closes"] as? Bool, true)
        XCTAssertTrue(store.errorMessage.isEmpty)
    }

    func testGroupPollDropsCountriesAndCapsCustomDate() throws {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(-100101, channel: false))
        var poll = draft()
        poll.duration = .custom
        poll.customCloseDate = Date().addingTimeInterval(600)
        poll.countries = ["CN", "SG"]

        store.sendPoll(poll, to: -100101)

        let content = try content(of: requests.last("sendMessage"))
        XCTAssertEqual(content["country_codes"] as? [String], [])
        XCTAssertEqual(content["open_period"] as? Int, 0)
        XCTAssertGreaterThan(content["close_date"] as? Int ?? 0, Int(Date().timeIntervalSince1970))
    }

    func testCustomCloseDateInPastBlocksSend() {
        let requests = Requests()
        let store = self.store(requests)
        store.handle(chat(-100101, channel: true))
        var poll = draft()
        poll.duration = .custom
        poll.customCloseDate = Date().addingTimeInterval(-60)

        store.sendPoll(poll, to: -100101)

        XCTAssertTrue(requests.items.isEmpty)
        XCTAssertEqual(store.errorMessage, "请选择未来的投票截止时间")
    }

    func testPollDurationSeconds() {
        XCTAssertEqual(PollDuration.never.seconds, 0)
        XCTAssertEqual(PollDuration.hour.seconds, 3_600)
        XCTAssertEqual(PollDuration.day.seconds, 86_400)
        XCTAssertEqual(PollDuration.threeDays.seconds, 259_200)
        XCTAssertEqual(PollDuration.week.seconds, 604_800)
        XCTAssertEqual(PollDuration.custom.seconds, 0)
    }
}
