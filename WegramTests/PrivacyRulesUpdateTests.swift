import XCTest
@testable import Wegram

@MainActor
final class PrivacyRulesUpdateTests: XCTestCase {
    private func store() -> TelegramStore {
        let defaults = UserDefaults(suiteName: "WegramPrivacyTests.\(UUID().uuidString)")!
        let store = TelegramStore(requestSender: { _ in }, sessionDefaults: defaults)
        store.stage = .ready
        return store
    }

    private func rules(_ types: [String]) -> [String: Any] {
        ["@type": "userPrivacySettingRules",
         "rules": types.map { ["@type": $0] }]
    }

    func testPrivacyUpdateReplacesOnlyThatSetting() {
        let store = store()
        store.privacyRules["userPrivacySettingShowStatus"] = [["@type": "userPrivacySettingRuleAllowAll"]]

        store.handle(["@type": "updateUserPrivacySettingRules",
                      "setting": ["@type": "userPrivacySettingShowPhoneNumber"],
                      "rules": rules(["userPrivacySettingRuleAllowContacts",
                                      "userPrivacySettingRuleRestrictUsers"])])

        XCTAssertEqual(store.privacyRules["userPrivacySettingShowPhoneNumber"]?.compactMap { $0.string("@type") },
                       ["userPrivacySettingRuleAllowContacts", "userPrivacySettingRuleRestrictUsers"])
        XCTAssertEqual(store.privacyRules["userPrivacySettingShowStatus"]?.compactMap { $0.string("@type") },
                       ["userPrivacySettingRuleAllowAll"])
    }

    func testPrivacyUpdateAppliesUserExceptions() {
        let store = store()
        let rules: [String: Any] = ["@type": "userPrivacySettingRules",
                                    "rules": [["@type": "userPrivacySettingRuleAllowContacts"],
                                              ["@type": "userPrivacySettingRuleAllowUsers", "user_ids": [11, 22]]]]
        store.handle(["@type": "updateUserPrivacySettingRules",
                      "setting": ["@type": "userPrivacySettingAllowCalls"], "rules": rules])

        let stored = store.privacyRules["userPrivacySettingAllowCalls"] ?? []
        XCTAssertEqual(stored.count, 2)
        let ids = (stored.last?["user_ids"] as? [Any])?.compactMap { ($0 as? NSNumber)?.int64Value }
        XCTAssertEqual(ids, [11, 22])
    }

    func testPrivacyUpdateWithEmptyRulesClearsSetting() {
        let store = store()
        store.privacyRules["userPrivacySettingShowBio"] = [["@type": "userPrivacySettingRuleAllowAll"]]

        store.handle(["@type": "updateUserPrivacySettingRules",
                      "setting": ["@type": "userPrivacySettingShowBio"],
                      "rules": ["@type": "userPrivacySettingRules", "rules": []]])

        XCTAssertEqual(store.privacyRules["userPrivacySettingShowBio"]?.count, 0)
    }

    func testPrivacyUpdateWithoutSettingIsIgnored() {
        let store = store()
        store.handle(["@type": "updateUserPrivacySettingRules",
                      "setting": ["@type": ""],
                      "rules": rules(["userPrivacySettingRuleAllowAll"])])

        XCTAssertTrue(store.privacyRules.isEmpty)
    }
}
