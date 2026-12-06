import XCTest

/// Local synthetic chat only. Never sends to a Telegram account.
final class ComposerMenuUITests: XCTestCase {
    func testSelectionMenuFormatsAndEditsLinks() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-WegramPreview", "-WegramPreviewSeparateSendButton", "-WegramPreviewPage", "chatprompt"]
        app.launch()
        defer { app.terminate() }
        let composer = app.textViews["消息"]
        XCTAssertTrue(composer.waitForExistence(timeout: 20), app.debugDescription)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: composer)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 8), .completed, app.debugDescription)
        composer.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        composer.typeText("Hello")
        // Target the word's center, not the blank area past its last glyph.
        composer.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 16, dy: 10)).doubleTap()
        let format = app.menuItems["格式"]
        // A double-tap can first reveal the caret menu on the simulator. Select
        // the word through that native menu before testing the formatting action.
        if !format.waitForExistence(timeout: 2), app.menuItems["Select"].exists {
            app.menuItems["Select"].tap()
        }
        XCTAssertTrue(format.waitForExistence(timeout: 5), app.debugDescription)
        format.tap()
        let bold = app.buttons["粗体"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5), app.debugDescription)
        let menuShot = XCTAttachment(screenshot: app.screenshot())
        menuShot.name = "composer-native-format-menu"; menuShot.lifetime = .keepAlways; add(menuShot)
        bold.tap()
        XCTAssertEqual(composer.value as? String, "**Hello**")
        // The selection stays on the text inside its newly inserted delimiters.
        composer.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 10)).doubleTap()
        XCTAssertTrue(format.waitForExistence(timeout: 5), app.debugDescription)
        format.tap()
        app.buttons["链接…"].tap()
        let alert = app.alerts["添加链接"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), app.debugDescription)
        let url = alert.textFields["链接地址"]
        url.tap()
        url.typeText("https://telegram.org")
        XCTAssertTrue(alert.buttons["完成"].isEnabled)
        let linkShot = XCTAttachment(screenshot: app.screenshot())
        linkShot.name = "composer-link-dialog"; linkShot.lifetime = .keepAlways; add(linkShot)
        alert.buttons["完成"].tap()
        // Simulator keyboard handoff can move the alert during the first tap.
        if !alert.waitForNonExistence(timeout: 2) { alert.buttons["完成"].tap() }
        // The composer exists behind the alert too; wait for its action to finish.
        let linked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "**[Hello](https://telegram.org)**"), object: composer)
        XCTAssertEqual(XCTWaiter.wait(for: [linked], timeout: 5), .completed, app.debugDescription)
        XCTAssertEqual(composer.value as? String, "**[Hello](https://telegram.org)**")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        // Reopen on the label: cancellation must not change the draft.
        composer.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 10)).doubleTap()
        XCTAssertTrue(format.waitForExistence(timeout: 5), app.debugDescription)
        format.tap()
        app.buttons["链接…"].tap()
        let editAlert = app.alerts["编辑链接"]
        XCTAssertTrue(editAlert.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(editAlert.textFields["链接地址"].value as? String, "https://telegram.org")
        editAlert.buttons["取消"].tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: editAlert)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertEqual(composer.value as? String, "**[Hello](https://telegram.org)**")
        composer.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 10)).doubleTap()
        XCTAssertTrue(format.waitForExistence(timeout: 5), app.debugDescription)
        format.tap()
        app.buttons["链接…"].tap()
        XCTAssertTrue(editAlert.waitForExistence(timeout: 5))
        editAlert.buttons["移除链接"].tap()
        let unlinked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "**Hello**"), object: composer)
        XCTAssertEqual(XCTWaiter.wait(for: [unlinked], timeout: 5), .completed, app.debugDescription)
        XCTAssertEqual(composer.value as? String, "**Hello**")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        composer.typeText("World")
        XCTAssertEqual(composer.value as? String, "**World**")
        // Clearing works on the selected payload, without selecting the markers.
        composer.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 30, dy: 10)).doubleTap()
        if !format.waitForExistence(timeout: 2), app.menuItems["Select"].exists {
            app.menuItems["Select"].tap()
        }
        XCTAssertTrue(format.waitForExistence(timeout: 5), app.debugDescription)
        format.tap()
        let clear = app.buttons["清除格式"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(clear.isEnabled)
        clear.tap()
        XCTAssertEqual(composer.value as? String, "World")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        // Native cursor, scrolling and the SwiftUI send button remain available.
        XCTAssertTrue(app.buttons["chat.send"].isEnabled)
        let resultShot = XCTAttachment(screenshot: app.screenshot())
        resultShot.name = "composer-formatted-draft"; resultShot.lifetime = .keepAlways; add(resultShot)
    }
}

final class ComposerSuggestionsUITests: XCTestCase {
    private func launch(extraArguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-WegramPreview", "-WegramPreviewSeparateSendButton", "-WegramPreviewChat", "group", "-WegramPreviewSuggestions"] + extraArguments
        app.launch()
        let composer = app.textViews["消息"]
        XCTAssertTrue(composer.waitForExistence(timeout: 20), app.debugDescription)
        composer.tap()
        return app
    }

    private func capture(_ name: String) {
        // Application screenshots may crop with stale portrait bounds after rotation.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    func testMemberSuggestionsInsertUsernameAndNameWithoutDismissingKeyboard() {
        let app = launch(); defer { app.terminate() }
        let composer = app.textViews["消息"]
        composer.typeText("@")
        let alice = app.buttons["composer.mention.1001"]
        XCTAssertTrue(alice.waitForExistence(timeout: 10), app.debugDescription)
        capture("mention-list-light")
        composer.typeText("al")
        XCTAssertTrue(alice.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["composer.mention.1002"].exists)
        alice.tap()
        XCTAssertEqual(composer.value as? String, "@alice ")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        composer.typeText("@bo")
        let bob = app.buttons["composer.mention.1002"]
        XCTAssertTrue(bob.waitForExistence(timeout: 5), app.debugDescription)
        bob.tap()
        XCTAssertEqual(composer.value as? String, "@alice Bob ", "Display a mention token, not its backing Markdown link")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        capture("mention-inserted")
    }

    func testGroupCommandsFilterInsertArgumentsAndSend() {
        let app = launch(); defer { app.terminate() }
        let composer = app.textViews["消息"]
        composer.typeText("/")
        let help = app.buttons["composer.command.2001:help"]
        XCTAssertTrue(help.waitForExistence(timeout: 10), app.debugDescription)
        capture("command-list-light")
        composer.typeText("he")
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["composer.command.2001:settings"].exists)
        app.buttons["composer.command.insert.2001:help"].tap()
        XCTAssertEqual(composer.value as? String, "/help@gifbot ")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        composer.typeText("argument")
        XCTAssertFalse(help.exists)
        composer.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "/help@gifbot argument".count))
        composer.typeText("/he")
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        help.tap()
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '' OR value == '发消息…'"), object: composer)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 8), .completed, app.debugDescription)
        capture("command-sent")
    }

    func testLargeTypeSuggestionsRemainUsableAfterRotation() {
        let app = launch(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        defer { XCUIDevice.shared.orientation = .portrait; app.terminate() }
        let composer = app.textViews["消息"]
        composer.typeText("/")
        let insert = app.buttons["composer.command.insert.2001:help"]
        XCTAssertTrue(insert.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(insert.isHittable)
        XCTAssertGreaterThanOrEqual(insert.frame.height, 44)
        capture("commands-largest-text")
        XCUIDevice.shared.orientation = .landscapeLeft
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: insert)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
        capture("commands-largest-text-rotated")
        insert.tap()
        XCTAssertEqual(composer.value as? String, "/help@gifbot ")
        composer.typeText("@bo")
        let bob = app.buttons["composer.mention.1002"]
        XCTAssertTrue(bob.waitForExistence(timeout: 5))
        XCTAssertTrue(bob.isHittable)
        capture("mentions-largest-text-after-rotation")
        bob.tap()
        XCTAssertEqual(composer.value as? String, "/help@gifbot Bob ")
    }

}

/// Preview fixtures only; none of these tests contacts Telegram or a real account.
final class ChatPolishUITests: XCTestCase {
    private func launch(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-WegramPreview"] + arguments
        app.launch()
        return app
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    func testFileDraftFloatsAboveComposerAndCanBeRemoved() {
        let app = launch(["-WegramPreviewChat", "private", "-WegramPreviewPendingFile"])
        defer { app.terminate() }
        let remove = app.buttons["chat.pendingFile.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 25), app.debugDescription)
        let composer = app.textViews["消息"]
        XCTAssertTrue(composer.exists)
        XCTAssertLessThan(remove.frame.maxY, composer.frame.minY)
        XCTAssertTrue(app.buttons["chat.send"].isEnabled, "A file must be sendable without a caption")
        XCTAssertFalse(app.staticTexts["发送文件"].exists)
        capture("pending-file-above-composer")
        remove.tap()
        XCTAssertFalse(remove.exists)
        XCTAssertTrue(app.buttons["更多功能"].exists)
    }

    func testFileSendClearsDraftOnlyAfterSuccess() {
        let app = launch(["-WegramPreviewChat", "group", "-WegramPreviewPendingFile"])
        defer { app.terminate() }
        let remove = app.buttons["chat.pendingFile.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 25), app.debugDescription)
        app.textViews["消息"].tap()
        app.textViews["消息"].typeText("file caption")
        app.buttons["chat.send"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: remove)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed, app.debugDescription)
        XCTAssertEqual(app.textViews["消息"].value as? String, "")
        XCTAssertTrue(app.staticTexts["文件发送测试.txt"].firstMatch.waitForExistence(timeout: 5))
        capture("file-sent-from-composer")
    }

    func testFailedFileSendKeepsFileAndCaption() {
        let app = launch(["-WegramPreviewChat", "group", "-WegramPreviewPendingFile", "-WegramPreviewFileFailure"])
        defer { app.terminate() }
        let remove = app.buttons["chat.pendingFile.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 25), app.debugDescription)
        app.textViews["消息"].tap()
        app.textViews["消息"].typeText("keep this caption")
        app.buttons["chat.send"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        capture("file-send-error-keeps-draft")
        app.alerts.firstMatch.buttons.firstMatch.tap()
        XCTAssertTrue(remove.exists)
        XCTAssertTrue(remove.isEnabled)
        XCTAssertEqual(app.textViews["消息"].value as? String, "keep this caption")
        XCTAssertTrue(app.buttons["chat.send"].isEnabled)
    }

    func testContactsSearchMatchesHomeAndKeepsFiltering() {
        let app = launch([])
        defer { app.terminate() }
        let search = app.textFields["搜索"]
        XCTAssertTrue(search.waitForExistence(timeout: 25), app.debugDescription)
        let homeSearchFrame = search.frame
        app.buttons["通讯录"].tap()
        XCTAssertTrue(app.buttons["添加联系人"].waitForExistence(timeout: 5))
        XCTAssertTrue(search.exists)
        XCTAssertEqual(search.frame.minX, homeSearchFrame.minX, accuracy: 1)
        XCTAssertEqual(search.frame.width, homeSearchFrame.width, accuracy: 1)
        XCTAssertEqual(search.frame.height, homeSearchFrame.height, accuracy: 1)
        capture("contacts-search-compact")

        app.buttons["搜索"].firstMatch.tap()
        search.typeText("Alice")
        XCTAssertTrue(app.staticTexts["Alice"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Bob"].exists)
        XCTAssertTrue(app.buttons["取消搜索"].exists)
        capture("contacts-search-filtered")

        app.buttons["清除搜索"].tap()
        XCTAssertTrue(app.staticTexts["Bob"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["取消搜索"].exists)
        search.typeText("NoMatchingContact")
        XCTAssertTrue(app.staticTexts["没有找到联系人"].waitForExistence(timeout: 5))
        app.buttons["取消搜索"].tap()
        XCTAssertFalse(app.buttons["取消搜索"].exists)
        XCTAssertTrue(app.staticTexts["Bob"].waitForExistence(timeout: 5))
        capture("contacts-search-cancelled")
    }

    func testMorePanelAndHomeSearch() {
        let app = launch(["-WegramPreviewChat", "private", "-WegramPreviewMore"])
        defer { app.terminate() }
        XCTAssertTrue(app.otherElements["chat.more.panel"].waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(app.buttons["chat.info"].exists)
        capture("more-panel-unified-background")
        app.buttons["返回"].firstMatch.tap()
        let search = app.textFields["搜索"]
        XCTAssertTrue(search.waitForExistence(timeout: 10), app.debugDescription)
        capture("home-search-compact")
        app.buttons["搜索"].firstMatch.tap()
        search.typeText("Alice")
        XCTAssertTrue(app.buttons["取消搜索"].exists)
        capture("home-search-focused")
        app.buttons["取消搜索"].tap()
        XCTAssertFalse(app.buttons["取消搜索"].exists)
    }
}


extension ChatPolishUITests {
    func testPrivateDetailsOpensBeforeProfileAndSearchIsFullPage() {
        let app = launch(["-WegramPreviewChat", "private"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["chat.info"].waitForExistence(timeout: 25))
        XCTAssertEqual(app.buttons["chat.info"].label, "聊天详情")
        app.buttons["chat.info"].tap()
        XCTAssertTrue(app.staticTexts["聊天详情"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.switches["置顶聊天"].exists)
        XCTAssertTrue(app.switches["消息免打扰"].exists)
        capture("private-chat-details")
        app.buttons["chat.details.peer"].tap()
        XCTAssertTrue(app.buttons["发消息"].waitForExistence(timeout: 5), app.debugDescription)
        capture("peer-profile-after-avatar")
        app.buttons["返回"].firstMatch.tap()
        app.buttons["chat.details.search"].tap()
        XCTAssertTrue(app.staticTexts["快速搜索聊天内容"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.sheets.firstMatch.exists)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        capture("chat-search-landing")
        let search = app.textFields["chat.search.query"]
        search.tap(); search.typeText("meeting")
        XCTAssertTrue(app.staticTexts["meeting纪要：本周产品评审要点"].waitForExistence(timeout: 5), app.debugDescription)
        search.typeText("\n")
        capture("chat-search-keyword-results")
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.search.result.'")).firstMatch
        XCTAssertTrue(result.exists)
        result.tap()
        XCTAssertTrue(app.buttons["chat.info"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.textViews["消息"].exists)
    }

    func testFileSearchCategoryAndCancelNavigation() {
        let app = launch(["-WegramPreviewChat", "private"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["chat.info"].waitForExistence(timeout: 25))
        app.buttons["chat.info"].tap()
        app.buttons["chat.details.search"].tap()
        XCTAssertTrue(app.buttons["文件"].waitForExistence(timeout: 5))
        app.buttons["文件"].tap()
        XCTAssertTrue(app.staticTexts["项目计划书.pdf"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["本周"].exists)
        capture("chat-search-files-by-month")
        let search = app.textFields["chat.search.query"]
        search.tap(); search.typeText("budget")
        XCTAssertTrue(app.staticTexts["文件"].exists)
        app.buttons["清除搜索"].tap()
        XCTAssertEqual(search.value as? String, "")
        app.buttons["返回搜索分类"].tap()
        XCTAssertTrue(app.staticTexts["快速搜索聊天内容"].waitForExistence(timeout: 5))
        app.buttons["chat.search.cancel"].tap()
        XCTAssertTrue(app.staticTexts["聊天详情"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["快速搜索聊天内容"].exists)
    }
}

extension ChatPolishUITests {
    func testDetailsPreselectsPeerAndClearHistoryCanBeCancelled() {
        let app = launch(["-WegramPreviewChat", "private"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["chat.info"].waitForExistence(timeout: 25))
        app.buttons["chat.info"].tap()
        app.buttons["发起群聊"].tap()
        XCTAssertTrue(app.staticTexts["创建群聊"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["移除Alice"].exists)
        XCTAssertTrue(app.buttons["创建(1)"].exists)
        XCTAssertFalse(app.buttons["创建(1)"].isEnabled)
        app.buttons["取消"].firstMatch.tap()
        app.buttons["清空聊天记录"].tap()
        XCTAssertTrue(app.buttons["清空我的聊天记录"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["仅清空你这边的记录，不删除会话，也不会删除对方的记录。此操作不可撤销。"].exists)
        if app.buttons["取消"].exists { app.buttons["取消"].firstMatch.tap() }
        else {
            let dismissRegion = app.otherElements["PopoverDismissRegion"]
            XCTAssertTrue(dismissRegion.exists, app.debugDescription)
            dismissRegion.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.2)).tap()
        }
        XCTAssertFalse(app.buttons["清空我的聊天记录"].exists)
        XCTAssertTrue(app.buttons["chat.details.search"].exists)
    }

    func testGroupSearchRetainsMemberFilters() {
        let app = launch(["-WegramPreviewChat", "group"])
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["chat.info"].waitForExistence(timeout: 25))
        XCTAssertEqual(app.buttons["chat.info"].label, "群聊信息")
        app.buttons["chat.info"].tap()
        XCTAssertTrue(app.staticTexts["群聊信息"].waitForExistence(timeout: 5))
        let searchEntry = app.buttons["查找聊天内容"]
        if !searchEntry.isHittable { app.swipeUp() }
        searchEntry.tap()
        XCTAssertTrue(app.buttons["文件"].waitForExistence(timeout: 5))
        app.buttons["文件"].tap()
        XCTAssertTrue(app.staticTexts["项目计划书.pdf"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["所有人"].exists, app.debugDescription)
        capture("group-chat-search-files")
    }
}

final class ComposerSendSettingsUITests: XCTestCase {
    private func launch(_ args: [String]) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-WegramPreview"] + args
        app.launch()
        return app
    }

    func testDefaultReturnSendsWithoutIndependentButton() {
        let app = launch(["-WegramPreviewChat", "private"]); defer { app.terminate() }
        let composer = app.textViews["消息"]
        XCTAssertTrue(composer.waitForExistence(timeout: 25))
        composer.tap(); composer.typeText("Send with Return")
        XCTAssertFalse(app.buttons["chat.send"].exists)
        composer.typeText("\n")
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '' OR value == '消息'"), object: composer)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 8), .completed, app.debugDescription)
        snapshot(app, "composer-return-send")
    }

    func testIndependentButtonKeepsReturnAsNewline() {
        let app = launch(["-WegramPreviewChat", "private", "-WegramPreviewSeparateSendButton"])
        defer { app.terminate() }
        let composer = app.textViews["消息"]
        XCTAssertTrue(composer.waitForExistence(timeout: 25))
        composer.tap(); composer.typeText("Line one\nLine two")
        XCTAssertEqual(composer.value as? String, "Line one\nLine two")
        XCTAssertTrue(app.buttons["chat.send"].exists)
        snapshot(app, "composer-separate-send")
        app.buttons["chat.send"].tap()
        let cleared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '' OR value == '消息'"), object: composer)
        XCTAssertEqual(XCTWaiter.wait(for: [cleared], timeout: 8), .completed)
    }

    func testSettingsSearchAndChatToggle() {
        let app = launch(["-WegramPreviewPage", "settings"]); defer { app.terminate() }
        let search = app.textFields["settings.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(app.staticTexts["账号"].exists)
        XCTAssertTrue(app.buttons["个人资料"].exists)
        snapshot(app, "settings-groups")
        search.tap(); search.typeText("聊天")
        XCTAssertTrue(app.buttons["聊天"].exists)
        XCTAssertFalse(app.buttons["个人资料"].exists)
        app.buttons["聊天"].tap()
        let toggle = app.switches["settings.separate-send"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        snapshot(app, "settings-separate-send")
    }

    private func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}

/// Synthetic comparison cases for the supplied WeChat bubble screenshot.
final class WeChatBubbleUITests: XCTestCase {
    func testBubbleGeometryAndHistoryUnderTranslucentHeader() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "private", "-WegramPreviewBubbleGeometry"]
        app.launch()
        defer { app.terminate() }
        let table = app.tables["chat.history"]
        XCTAssertTrue(table.waitForExistence(timeout: 25), app.debugDescription)
        let info = app.buttons["chat.info"]
        XCTAssertTrue(info.exists)
        XCTAssertLessThan(table.frame.minY, info.frame.minY,
                          "History must extend behind the header instead of stopping below it")
        XCTAssertTrue(app.staticTexts["这是多行回复\n第二行仍然保持尖角和头像顶部对齐"].exists)
        capture(app, "bubbles-multiline-reply")
        for _ in 0..<3 { table.swipeDown() }
        XCTAssertTrue(app.staticTexts["木升小"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["我也不知道"].exists)
        capture(app, "bubbles-single-line-reply")
        table.swipeUp()
        capture(app, "bubbles-scrolling-under-header")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
