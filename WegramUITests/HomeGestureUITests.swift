import XCTest
import UIKit

/// Synthetic home sessions in the simulator's current folded/unfolded posture.
final class HomeLayoutUITests: XCTestCase {
    func testStoryEntryStaysInsetAndTappableAcrossRotation() {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        let app = XCUIApplication()
        defer {
            app.terminate()
            device.orientation = originalOrientation
        }
        device.orientation = .landscapeLeft
        app.launchArguments = ["-WegramPreview", "-WegramPreviewFolders"]
        app.launch()
        let story = app.buttons["动态"]
        XCTAssertTrue(story.waitForExistence(timeout: 20), app.debugDescription)
        for orientation: UIDeviceOrientation in [.landscapeLeft, .landscapeRight, .portrait] {
            device.orientation = orientation
            let visible = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND hittable == true"), object: story)
            XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 10), .completed, app.debugDescription)
            XCTAssertGreaterThanOrEqual(story.frame.width, 60, "The two-avatar preview needs 12pt of inset on each side.")
            XCTAssertGreaterThanOrEqual(story.frame.height, 44)
            XCTAssertTrue(app.frame.insetBy(dx: -0.5, dy: -0.5).contains(story.frame),
                          "The full Story entry must remain inside the viewport.")
            XCTAssertEqual(story.frame.midY, app.buttons["更多功能"].frame.midY, accuracy: 1)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "story-entry-\(orientation.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
            story.tap()
            let close = app.buttons.matching(NSPredicate(format: "label == '关闭' OR label == '关闭动态'")).firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
            close.tap()
            XCTAssertTrue(story.waitForExistence(timeout: 5), app.debugDescription)
        }
    }

    func testHomeRemainsVisibleAcrossPortraitAndLandscape() {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        let app = XCUIApplication()
        defer {
            app.terminate()
            device.orientation = originalOrientation
        }
        device.orientation = .portrait
        app.launchArguments = ["-WegramPreview", "-WegramPreviewLongChatList"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["微信"].isHittable, app.debugDescription)
        XCTAssertFalse(app.otherElements["main.detail.empty"].exists,
                       "Portrait home must not render the wide-layout logo placeholder.\n\(app.debugDescription)")
        XCTAssertGreaterThan(app.buttons["我"].frame.midX, app.frame.midX,
                             "Portrait tabs must fill the page, not a sidebar overlay.")
        app.buttons["我"].tap()
        XCTAssertTrue(app.buttons["我的二维码"].waitForExistence(timeout: 5), app.debugDescription)
        for orientation: UIDeviceOrientation in [.landscapeLeft, .portrait, .landscapeRight, .portraitUpsideDown] {
            device.orientation = orientation
            let homeVisible = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == true AND hittable == true"),
                object: app.buttons["我"])
            XCTAssertEqual(XCTWaiter.wait(for: [homeVisible], timeout: 10), .completed, app.debugDescription)
            XCTAssertTrue(app.buttons["我的二维码"].isHittable, app.debugDescription)
            if orientation == .portrait || orientation == .portraitUpsideDown {
                XCTAssertFalse(app.otherElements["main.detail.empty"].exists,
                               "Portrait must show home instead of an empty detail column.\n\(app.debugDescription)")
                XCTAssertGreaterThan(app.buttons["我"].frame.midX, app.frame.midX,
                                     "Portrait tabs must fill the page after rotation.")
            }
            app.buttons["通讯录"].tap()
            XCTAssertTrue(app.buttons["添加联系人"].waitForExistence(timeout: 5), app.debugDescription)
            app.buttons["我"].tap()
            XCTAssertTrue(app.buttons["我的二维码"].waitForExistence(timeout: 5), app.debugDescription)
        }
        app.buttons["微信"].tap()
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].isHittable, app.debugDescription)
        device.orientation = .portrait
        let search = app.buttons["搜索"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertGreaterThan(app.buttons["我"].frame.midX, app.frame.midX,
                             "The portrait keyboard must not turn home into a sidebar overlay.")
        XCTAssertTrue(app.buttons["取消搜索"].isHittable, app.debugDescription)
        app.buttons["取消搜索"].tap()
    }
}

/// Synthetic sessions only; no real account actions.
final class HomeGestureUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-WegramPreview", "-WegramPreviewLongChatList"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].waitForExistence(timeout: 20))
    }

    override func tearDown() { app.terminate() }

    private func dragRow(_ title: String, from: CGFloat, to: CGFloat, duration: TimeInterval = 1) {
        let row = app.staticTexts[title]
        let y = row.frame.midY
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: from, dy: y))
        let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: to, dy: y))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: duration)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "swipe-\(title)"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testHomeTabsSwitchPagesAndRemainTappableAfterNavigation() {
        for (title, marker) in [("通讯录", "添加联系人"), ("发现", ""), ("我", "我的二维码"), ("微信", ""), ("通讯录", "添加联系人")] {
            let tab = app.buttons[title]
            XCTAssertTrue(tab.waitForExistence(timeout: 5))
            XCTAssertTrue(tab.isHittable, "Home tab must accept taps: \(title)")
            tab.tap()
            if !marker.isEmpty {
                XCTAssertTrue(app.buttons[marker].waitForExistence(timeout: 5), "Home content did not switch: \(title)\n\(app.debugDescription)")
            }
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: tab)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed, "Home tab did not switch: \(title)")
        }
        app.buttons["微信"].tap()
        app.staticTexts["Wegram 测试群"].tap()
        XCTAssertTrue(app.buttons["返回"].waitForExistence(timeout: 5))
        app.buttons["返回"].tap()
        let me = app.buttons["我"]
        XCTAssertTrue(me.waitForExistence(timeout: 5))
        me.tap()
        XCTAssertTrue(app.buttons["我的二维码"].waitForExistence(timeout: 5), app.debugDescription)
    }

    func testAttachmentPanelUsesEightSlotsAndHorizontalPages() {
        app.terminate()
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "private", "-WegramPreviewMore"]
        app.launch()
        let panel = app.otherElements["chat.more.panel"]
        let photos = app.buttons["chat.more.action.photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 20))
        XCTAssertTrue(panel.exists)
        let firstPageIDs = ["photos", "camera", "call", "location", "saved", "gift", "contact", "poll"]
        func checkGrid() {
            let buttons = firstPageIDs.map { app.buttons["chat.more.action.\($0)"] }
            for button in buttons {
                XCTAssertTrue(button.exists)
                XCTAssertGreaterThanOrEqual(button.frame.height, 44)
                XCTAssertTrue(panel.frame.contains(CGPoint(x: button.frame.midX, y: button.frame.midY)))
            }
            for row in 0..<2 {
                for column in 1..<4 {
                    XCTAssertEqual(buttons[row * 4 + column].frame.minY, buttons[row * 4].frame.minY, accuracy: 2)
                    XCTAssertGreaterThan(buttons[row * 4 + column].frame.minX, buttons[row * 4 + column - 1].frame.minX)
                }
            }
            XCTAssertGreaterThan(buttons[4].frame.minY, buttons[0].frame.maxY)
        }
        checkGrid()
        let file = app.buttons["chat.more.action.file"]
        XCTAssertFalse(file.isHittable, "The ninth action belongs on page two")
        var screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "attachment-page-1-filled"; screenshot.lifetime = .keepAlways; add(screenshot)
        panel.swipeLeft()
        let fileVisible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: file)
        XCTAssertEqual(XCTWaiter.wait(for: [fileVisible], timeout: 5), .completed)
        XCTAssertFalse(photos.isHittable)
        screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "attachment-page-2-filled"; screenshot.lifetime = .keepAlways; add(screenshot)
        panel.swipeRight()
        let photosVisible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: photos)
        XCTAssertEqual(XCTWaiter.wait(for: [photosVisible], timeout: 5), .completed)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(photos.waitForExistence(timeout: 5))
        checkGrid()
    }

    func testVerticalDragsScrollBothWaysStartingOnChatRows() {
        let list = app.scrollViews.allElementsBoundByIndex.max { $0.frame.height < $1.frame.height }!
        let first = app.staticTexts["Wegram 测试群"]
        let originalY = first.frame.minY
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(!first.isHittable || first.frame.minY < originalY - 100)
        end.press(forDuration: 0.05, thenDragTo: start)
        XCTAssertTrue(first.isHittable)
        XCTAssertEqual(first.frame.minY, originalY, accuracy: 30)
    }

    func testSlowLeftSwipeStaysOpenAndActionIsTappable() {
        dragRow("Wegram 测试群", from: app.frame.width - 25, to: 55)
        let read = app.buttons["chat.swipe.-100123.标为已读"]
        XCTAssertTrue(read.waitForExistence(timeout: 3))
        XCTAssertTrue(read.isHittable)
        // A stationary release must keep the drawer open.
        XCTAssertTrue(app.buttons["chat.swipe.-100123.不显示"].isHittable)
        read.tap()
        XCTAssertFalse(app.buttons["chat.swipe.-100123.不显示"].isHittable)
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].isHittable)
    }

    func testRightSwipeClosesAndAnotherRowTakesOver() {
        dragRow("Wegram 测试群", from: app.frame.width - 25, to: 55)
        XCTAssertTrue(app.buttons["chat.swipe.-100123.不显示"].isHittable)
        dragRow("Wegram 论坛", from: app.frame.width - 25, to: 55)
        XCTAssertFalse(app.buttons["chat.swipe.-100123.不显示"].isHittable)
        XCTAssertTrue(app.buttons["chat.swipe.-100789.不显示"].isHittable)
        dragRow("Wegram 论坛", from: 70, to: app.frame.width - 25)
        XCTAssertFalse(app.buttons["chat.swipe.-100789.不显示"].isHittable)
        app.staticTexts["Wegram 测试群"].tap()
        XCTAssertTrue(app.buttons["返回"].waitForExistence(timeout: 5))
    }

    func testShortSwipeClosesAndLongPressStillOpensMenu() {
        dragRow("Wegram 测试群", from: 260, to: 225)
        XCTAssertFalse(app.buttons["chat.swipe.-100123.不显示"].isHittable)
        app.staticTexts["Wegram 测试群"].press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["置顶该聊天"].waitForExistence(timeout: 3))
    }
}

final class ChatFlowRegressionUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = false; app = XCUIApplication() }
    override func tearDown() { app.terminate() }

    func testMessageMenuGridCopyAndReactionExpansion() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewReactionLayout"]
        app.launch()
        let message = app.staticTexts["多种回应与长数字应完整显示并自动换行。"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        message.press(forDuration: 0.6)
        let copy = app.buttons["message.action.复制"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        for title in ["转发", "删除", "多选", "引用"] {
            let button = app.buttons["message.action.\(title)"]
            XCTAssertTrue(button.isHittable)
            XCTAssertEqual(button.frame.minY, copy.frame.minY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(button.frame.width, 56)
        }
        let translate = app.buttons["message.action.翻译"]
        XCTAssertGreaterThan(translate.frame.minY, copy.frame.maxY)
        let pages = app.scrollViews["message.actionPages"]
        let report = app.buttons["message.action.举报"]
        XCTAssertFalse(report.isHittable, "The eleventh action belongs to the second page")
        let firstPageHeight = pages.frame.height
        XCTAssertLessThanOrEqual(firstPageHeight, 180, "The menu must never grow a third row")
        pages.swipeLeft()
        XCTAssertTrue(report.waitForExistence(timeout: 3))
        XCTAssertTrue(report.isHittable)
        XCTAssertFalse(copy.isHittable)
        XCTAssertEqual(report.frame.minY, pages.frame.minY + 8, accuracy: 2)
        pages.swipeRight()
        XCTAssertTrue(copy.isHittable)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "wechat-message-menu"; attachment.lifetime = .keepAlways; add(attachment)
        copy.tap()
        XCTAssertFalse(copy.exists)

        message.press(forDuration: 0.6)
        let more = app.buttons["更多表情回应"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let collapse = app.buttons["收起表情回应"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 3))
        XCTAssertFalse(copy.isHittable)
        let expandedAttachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expandedAttachment.name = "expanded-reactions-eight-columns"; expandedAttachment.lifetime = .keepAlways; add(expandedAttachment)
        collapse.tap()
        XCTAssertTrue(copy.waitForExistence(timeout: 3))
        app.buttons["message.reactionOption.👍"].tap()
        XCTAssertTrue(app.tables["chat.history"].waitForExistence(timeout: 5))
        let closed = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: closed, evaluatedWith: copy)], timeout: 5), .completed)
    }

    private func openReaderMenu(_ mode: String) -> XCUIElement {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewReaders", mode]
        app.launch()
        let message = app.staticTexts["查看这条消息的已读成员"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        message.press(forDuration: 0.6)
        XCTAssertTrue(app.buttons["message.action.复制"].waitForExistence(timeout: 5))
        return app.buttons["message.readersSummary"]
    }

    private func readerScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    func testMessageReadersAvatarsPagesAndReturn() {
        let summary = openReaderMenu("many")
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(summary.label, "13人已读")
        XCTAssertEqual(summary.value as? String, "小林、小陈", "Earliest readers must appear first, independent of response order")
        let frame = app.scrollViews["message.actionPages"].frame
        readerScreenshot("readers-summary-two-avatars")
        summary.tap()
        let back = app.buttons["message.readersBack.0"]
        XCTAssertTrue(back.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["message.action.复制"].exists)
        let first = app.staticTexts["message.reader.8001"]
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        XCTAssertTrue(first.label.contains("小林，已读时间："))
        XCTAssertTrue(app.staticTexts["message.reader.8009"].isHittable)
        XCTAssertFalse(app.staticTexts["message.reader.8010"].isHittable)
        let pages = app.scrollViews["message.actionPages"]
        XCTAssertEqual(pages.frame, frame, "Changing mode must preserve the menu position")
        readerScreenshot("readers-page-one")
        pages.swipeLeft()
        let pageTwoBack = app.buttons["message.readersBack.1"]
        XCTAssertTrue(pageTwoBack.isHittable)
        XCTAssertTrue(app.staticTexts["message.reader.8010"].isHittable)
        XCTAssertTrue(app.staticTexts["message.reader.8013"].isHittable)
        XCTAssertFalse(first.isHittable)
        readerScreenshot("readers-page-two")
        pageTwoBack.tap()
        let copy = app.buttons["message.action.复制"]
        XCTAssertTrue(copy.waitForExistence(timeout: 3))
        XCTAssertTrue(summary.waitForExistence(timeout: 3))
        XCTAssertEqual(summary.label, "13人已读")
        copy.tap()
        XCTAssertFalse(summary.exists)
    }

    func testMessageReadersZeroAndSingleReader() {
        let none = openReaderMenu("none")
        XCTAssertTrue(none.waitForExistence(timeout: 5))
        XCTAssertEqual(none.label, "0人已读")
        XCTAssertEqual(none.value as? String, "暂无已读成员")
        readerScreenshot("readers-zero-icon")
        none.tap()
        let status = app.staticTexts["message.readersStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 3))
        XCTAssertEqual(status.label, "暂时无人已读")
        XCTAssertTrue(app.buttons["message.readersBack.0"].exists)
        app.terminate()
        let one = openReaderMenu("one")
        XCTAssertTrue(one.waitForExistence(timeout: 5))
        XCTAssertEqual(one.label, "1人已读")
        XCTAssertEqual(one.value as? String, "小林")
        readerScreenshot("readers-single-avatar")
        one.tap()
        XCTAssertTrue(app.staticTexts["message.reader.8001"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["message.readersStatus"].exists)
    }

    func testMessageReadersErrorRetryAndEligibility() {
        let summary = openReaderMenu("error")
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(summary.label, "已读成员", "An API failure must not be presented as zero readers")
        summary.tap()
        let retry = app.buttons["message.readersRetry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 3))
        readerScreenshot("readers-load-error")
        retry.tap()
        XCTAssertTrue(app.staticTexts["message.reader.8001"].waitForExistence(timeout: 5))
        XCTAssertFalse(retry.exists)
        for mode in ["denied", "incoming"] {
            app.terminate()
            XCTAssertFalse(openReaderMenu(mode).exists)
        }
    }

    private func openReactorMenu(_ mode: String) -> XCUIElement {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewReactions", mode]
        app.launch()
        let message = app.staticTexts["查看这条消息的回应成员"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        message.press(forDuration: 0.6)
        XCTAssertTrue(app.buttons["message.action.复制"].waitForExistence(timeout: 5))
        return app.buttons["message.reactorsSummary"]
    }

    func testMessageReactorsUseReaderStyleGridWithPaginationAndReturn() {
        let summary = openReactorMenu("many")
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(summary.label, "查看回应，13个回应")
        XCTAssertEqual(summary.value as? String, "小林、小陈")
        let pages = app.scrollViews["message.actionPages"]
        let frame = pages.frame
        readerScreenshot("reactors-summary")
        summary.tap()
        let first = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message.reactor.user.8001.")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "小林，回应：👍")
        XCTAssertTrue(app.buttons["message.reactorsBack.0"].isHittable)
        XCTAssertEqual(pages.frame, frame)
        readerScreenshot("reactors-page-one")
        pages.swipeLeft()
        let more = app.buttons["message.reactorsMore"]
        XCTAssertTrue(more.isHittable)
        more.tap()
        let channel = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message.reactor.chat.")).firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 5))
        XCTAssertTrue(channel.isHittable, "Loading another page must preserve the current page")
        XCTAssertTrue(channel.label.contains("回应：👍"))
        XCTAssertFalse(more.exists)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message.reactor.")).count, 4,
                       "Only this page's four distinct entries should be accessible")
        readerScreenshot("reactors-page-two-channel")
        app.buttons["message.reactorsBack.1"].tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 3))
        app.buttons["message.action.复制"].tap()
        XCTAssertFalse(summary.exists)
    }

    func testMessageReactorsErrorRetryAndIncomingEligibility() {
        let summary = openReactorMenu("error")
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        summary.tap()
        let retry = app.buttons["message.reactorsRetry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["message.reactorsStatus"].label.contains("重试"))
        readerScreenshot("reactors-error")
        retry.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message.reactor.user.8001.")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(retry.exists)
        app.terminate()
        XCTAssertFalse(openReactorMenu("denied").exists)
        app.terminate()
        let incoming = openReactorMenu("incoming")
        XCTAssertTrue(incoming.waitForExistence(timeout: 5))
        incoming.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message.reactor.user.8001.")).firstMatch.waitForExistence(timeout: 5))
    }

    func testReactionChipsUseSmallCompleteAvatarsAndLargeCounts() {
        for (mode, avatarMode, expectedCount) in [("three", true, 1), ("split", true, 2), ("shared", true, 2), ("four", false, 1), ("kinds", false, 4), ("unknown", false, 1)] {
            app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewReactions", mode]
            app.launch()
            let message = app.staticTexts["查看这条消息的回应成员"].firstMatch
            XCTAssertTrue(message.waitForExistence(timeout: 20))
            let row = app.tables["chat.history"].cells.containing(.staticText, identifier: "查看这条消息的回应成员").firstMatch
            let chips = row.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message.reaction."))
            XCTAssertTrue(chips.firstMatch.waitForExistence(timeout: 5))
            XCTAssertEqual(chips.count, expectedCount)
            for chip in chips.allElementsBoundByIndex {
                XCTAssertTrue((chip.value as? String)?.hasPrefix(avatarMode ? "头像：" : "数量：") == true, mode)
                XCTAssertGreaterThanOrEqual(chip.frame.width, 40)
                XCTAssertLessThan(chip.frame.height, 40)
            }
            readerScreenshot("reaction-chips-" + mode)
            app.terminate()
        }
    }

    func testUnreadMentionAndReactionPillsJumpAndClearChatRowMarks() {
        app.launchArguments = ["-WegramPreview"]
        app.launch()
        let row = app.buttons["chat.row.-100123"]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertTrue(row.label.contains("[有人@我]"))
        row.tap()
        let mentions = app.buttons["chat.unreadMentions"], reactions = app.buttons["chat.unreadReactions"]
        XCTAssertTrue(mentions.waitForExistence(timeout: 10))
        XCTAssertEqual(mentions.label, "跳到@我的消息，共1条")
        XCTAssertTrue(reactions.exists)
        // Removal animations can leave an untappable accessibility node behind briefly.
        func waitUntilGone(_ pill: XCUIElement) -> Bool {
            let gone = NSPredicate(format: "exists == false OR hittable == false")
            return XCTWaiter().wait(for: [expectation(for: gone, evaluatedWith: pill)], timeout: 8) == .completed
        }
        // Each jump brings the message on screen, and seeing it is what clears it.
        mentions.tap()
        XCTAssertTrue(app.staticTexts["@我 记得带相机"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntilGone(mentions))
        reactions.tap()
        XCTAssertTrue(app.staticTexts["这条是引用回复"].waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntilGone(reactions))
        app.buttons["返回"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.label.contains("[有人@我]"), row.label)
    }

    func testMultipleFolderTabsKeepTheirOwnIDs() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewFolders"]
        app.launch()
        XCTAssertTrue(app.buttons["工作"].waitForExistence(timeout: 20))
        app.buttons["家人"].tap()
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let tabs = app.scrollViews["chat.folders"]
        tabs.swipeLeft()
        XCTAssertTrue(app.buttons["兴趣"].isHittable)
        app.buttons["兴趣"].tap()
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testChatAndNestedSettingsSupportEdgeBack() {
        app.launchArguments = ["-WegramPreview"]
        app.launch()
        let group = app.buttons["chat.row.-100123"]
        XCTAssertTrue(group.waitForExistence(timeout: 20)); group.tap()
        XCTAssertTrue(app.tables["chat.history"].waitForExistence(timeout: 10))
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        left.press(forDuration: 0.05, thenDragTo: right)
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertFalse(app.tables["chat.history"].exists)
        app.buttons["我"].tap()
        app.staticTexts["设置"].tap()
        XCTAssertTrue(app.buttons["返回"].waitForExistence(timeout: 5))
        left.press(forDuration: 0.05, thenDragTo: right)
        XCTAssertTrue(app.staticTexts["设置"].isHittable)
        XCTAssertFalse(app.buttons["返回"].exists)
    }

    func testHomePlusPopoverListsActionsOnceAndClosesOnOutsideTap() {
        app.launchArguments = ["-WegramPreview"]
        app.launch()
        let plus = app.buttons["更多功能"]
        XCTAssertTrue(plus.waitForExistence(timeout: 20)); plus.tap()
        for title in ["发起聊天", "发起群聊", "创建频道", "添加朋友", "扫一扫"] {
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", title)).count, 1, title)
        }
        XCTAssertFalse(app.buttons["刷新会话"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8)).tap()
        XCTAssertFalse(app.buttons["扫一扫"].waitForExistence(timeout: 1))
    }

    func testMainChatPaginationRetriesThenFinishesAfterEarlyChatUpdate() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewMainChatsPaging"]
        app.launch()
        let list = app.scrollViews["chat.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        let retry = app.buttons["加载失败，点击重试"]
        for _ in 0..<3 where !retry.exists { list.swipeUp() }
        XCTAssertTrue(retry.waitForExistence(timeout: 5), "The first loadChats error should offer a retry")
        XCTAssertFalse(app.alerts.firstMatch.exists, "Page failures should stay in the footer")

        retry.tap()
        let footerProgress = list.progressIndicators.firstMatch
        XCTAssertTrue(app.buttons["chat.row.81001"].waitForExistence(timeout: 5),
                      "The retry should publish the new chat before loadChats replies")
        let completed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                                  object: footerProgress)
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 6), .completed,
                       "A visible footer should request again after ok and stop on 404")
        XCTAssertFalse(retry.exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testSystemNotificationDisplaysChatAvatar() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewSystemNotification", "-WegramPreviewSystemNotificationDelay", "15"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label == 'Allow' OR label == '允许'")).firstMatch
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        XCUIDevice.shared.press(.home)
        let notification = springboard.staticTexts.matching(NSPredicate(format: "label CONTAINS '晚上一起吃饭吗'")).firstMatch
        XCTAssertTrue(notification.waitForExistence(timeout: 30), springboard.debugDescription)
        // Inspect the persistent notification, not a banner that can expire while
        // XCTest takes snapshots. A text-only existence check does not verify avatars.
        // Start outside the Dynamic Island so the gesture opens Notification Center.
        let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.001))
        top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.7)))
        XCTAssertTrue(notification.waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: springboard.screenshot())
        screenshot.name = "system-notification-chat-avatar"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        // Keep the banner's accessibility tree alongside the screenshot for visual QA.
        let hierarchy = XCTAttachment(string: springboard.debugDescription)
        hierarchy.name = "system-notification-chat-avatar-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }

    func testSystemNotificationChatClearsComposerAfterEachSend() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewSystemNotification", "-WegramPreviewSystemNotificationDelay", "30"]
        app.launch()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.alerts.buttons.matching(NSPredicate(format: "label == 'Allow' OR label == '允许'")).firstMatch
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        XCUIDevice.shared.press(.home)
        let notification = springboard.staticTexts.matching(NSPredicate(format: "label CONTAINS '晚上一起吃饭吗'")).firstMatch
        XCTAssertTrue(notification.waitForExistence(timeout: 45), springboard.debugDescription)
        notification.tap()
        let composer = app.textViews["消息"]
        XCTAssertTrue(composer.waitForExistence(timeout: 15), app.debugDescription)
        for text in ["通知打开后发送中文", "第二条消息"] {
            composer.tap()
            composer.typeText(text)
            composer.typeText("\n")
            let empty = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == ''"), object: composer)
            XCTAssertEqual(XCTWaiter.wait(for: [empty], timeout: 5), .completed,
                           "Sent text must leave the native composer, not just the SwiftUI draft")
            XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["chat.send"].exists)
        }
        app.buttons["返回"].firstMatch.tap()
        let row = app.staticTexts["Wegram 测试群"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        XCTAssertEqual(composer.value as? String, "", "Returning to the chat must not restore already-sent text")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "notification-chat-composer-cleared"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testTextSendFromOlderHistoryScrollsToNewMessage() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group"]
        app.launch()
        let table = app.tables["chat.history"]
        XCTAssertTrue(table.waitForExistence(timeout: 20))
        table.swipeDown()
        let composer = app.textViews["消息"]
        composer.tap(); composer.typeText("发送后自动滚到底部")
        composer.typeText("\n")
        let sent = app.staticTexts["发送后自动滚到底部"]
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = sent.frame
            return !frame.isEmpty && frame.minY >= table.frame.minY && frame.maxY <= composer.frame.minY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 8), .completed, app.debugDescription)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "send-from-older-history"; screenshot.lifetime = .keepAlways; add(screenshot)
        XCTAssertTrue(sent.isHittable)
        XCTAssertFalse(app.buttons["回到最新消息"].exists)
        XCTAssertEqual(composer.value as? String, "")
    }

    func testTwoPhotosExportSendAndFinishWithoutSpinners() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewAlbumCompose"]
        app.launch()
        let send = app.buttons["mediaEditorSend"]
        XCTAssertTrue(send.waitForExistence(timeout: 20))
        XCTAssertEqual(send.label, "发送2项媒体")
        send.tap()
        XCTAssertTrue(app.scrollViews["chat.pendingMedia"].waitForExistence(timeout: 15))
        app.buttons["chat.send"].tap()
        let caption = app.staticTexts["双图发送测试"]
        XCTAssertTrue(caption.waitForExistence(timeout: 15)); XCTAssertTrue(caption.isHittable)
        XCTAssertFalse(app.buttons["mediaEditorSend"].exists)
        XCTAssertTrue(app.activityIndicators.matching(NSPredicate(format: "label == %@", "正在发送")).firstMatch.waitForNonExistence(timeout: 5))
    }

    func testLargeChatListCreatesOnlyVisibleRowsAndTypingStillWorks() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewLongChatList", "-WegramPreviewStress"]
        app.launch()
        let group = app.buttons["chat.row.-100123"]
        XCTAssertTrue(group.waitForExistence(timeout: 30))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "chat.row."))
        XCTAssertLessThan(rows.count, 150, "The full 1500-chat list must not be hosted eagerly")
        // The navigation container's identifier is inherited by its scroll views.
        // Pick the visible vertical list; adjacent folder pages are off-screen.
        let list = app.scrollViews.allElementsBoundByIndex.first {
            $0.frame.height > 100 && $0.frame.midX > app.frame.minX && $0.frame.midX < app.frame.maxX
        }
        guard let list else { XCTFail("Missing visible chat list"); return }
        list.swipeUp()
        list.swipeDown()
        group.tap()
        let field = app.textViews["消息"]
        XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap()
        field.typeText("连续输入测试1234567890")
        XCTAssertEqual(field.value as? String, "连续输入测试1234567890")
    }

    func testContentBackSwipeCanStartNearMiddleAndCancel() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group"]
        app.launch()
        let table = app.tables["chat.history"]
        XCTAssertTrue(table.waitForExistence(timeout: 20))
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.50))
        let short = app.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.50))
        start.press(forDuration: 0.05, thenDragTo: short, withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(table.exists, "A short center swipe should cancel")
        // UIKit decides a lifted pop from velocity statistics it derives from touch
        // timestamps, which jitter for synthesized drags (the same 61% flick completed
        // or cancelled at random). Resting before lifting makes the decision depend on
        // position only, like a user who drags past halfway and lets go.
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.50))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["chat.row.-100123"].waitForExistence(timeout: 5))
        XCTAssertFalse(table.exists)
    }

    func testSendThenDismissKeyboardStillShowsNewestMessage() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group"]
        app.launch()
        let table = app.tables["chat.history"]
        XCTAssertTrue(table.waitForExistence(timeout: 20))
        table.swipeDown()
        let composer = app.textViews["消息"]
        composer.tap(); composer.typeText("键盘收起后仍在最底部")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        composer.typeText("\n")
        let sent = app.staticTexts["键盘收起后仍在最底部"]
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: sent)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
        // The dismiss tap also reaches whatever control is under it; a fixed point landed
        // on the fact-check note and opened its sheet. Use the blank leading side of the
        // outgoing row just sent.
        let point = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 24, dy: sent.frame.midY))
        point.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let stillVisible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: sent)
        XCTAssertEqual(XCTWaiter.wait(for: [stillVisible], timeout: 5), .completed)
        XCTAssertFalse(app.buttons["回到最新消息"].exists)
    }

    func testContactIndexPressAndContinuousScrubJumpToLetters() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewContactIndex"]
        app.launch()
        app.buttons["通讯录"].tap()
        let middle = app.buttons["contacts.index.M"]
        XCTAssertTrue(middle.waitForExistence(timeout: 20))
        middle.press(forDuration: 0.8)
        let snapshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        snapshot.name = "contacts-index-press"; snapshot.lifetime = .keepAlways; add(snapshot)
        XCTAssertEqual(app.otherElements["contacts.index"].value as? String, "M")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "M 联系人 1")).firstMatch.isHittable)
        let target = app.buttons["contacts.index.T"]
        middle.press(forDuration: 0.1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.5)
        let contact = app.buttons.matching(NSPredicate(format: "label == %@", "T 联系人 1")).firstMatch
        XCTAssertTrue(contact.isHittable)
        XCTAssertLessThan(contact.frame.minY, app.frame.height / 3)
        XCTAssertFalse(app.staticTexts["contacts.index.callout"].exists)
    }

    func testHistoryFlickRetainsInertiaInBothDirections() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewScrollProbe"]
        app.launch()
        let table = app.tables["chat.history"]
        XCTAssertTrue(table.waitForExistence(timeout: 20))
        func probe(_ key: String) -> Int {
            let field = ((table.value as? String) ?? "").split(separator: ";").first { $0.hasPrefix(key + ":") }
            return field.flatMap { Int($0.split(separator: ":").last ?? "") } ?? 0
        }
        table.swipeDown(velocity: .fast)
        let initialRows = probe("rows")
        XCTAssertGreaterThan(initialRows, 0)
        for direction in [true, true, true, true, true, true, false] {
            let drags = probe("drags")
            if direction { table.swipeDown(velocity: .fast) }
            else { table.swipeUp(velocity: .fast) }
            // Flicks start on message bubbles; each one must reach the table's pan.
            XCTAssertEqual(probe("drags"), drags + 1, "Every flick must scroll the history: \(table.value ?? "")")
            XCTAssertGreaterThan(probe("inertia"), 30, "Release must preserve native momentum: \(table.value ?? "")")
        }
        XCTAssertGreaterThan(probe("rows"), initialRows, "The flicks must cross an older-history page boundary")
        XCTAssertEqual(probe("jumps"), 0, "Pagination must preserve content under the moving finger")
    }

    func testDelayedMixedHistoryStaysUnderTheMovingFinger() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group",
                               "-WegramPreviewScrollProbe", "-WegramPreviewHistoryStress"]
        app.launch()
        let table = app.tables["chat.history"]
        XCTAssertTrue(table.waitForExistence(timeout: 20))
        func probe(_ key: String) -> Int {
            let field = ((table.value as? String) ?? "").split(separator: ";").first { $0.hasPrefix(key + ":") }
            return field.flatMap { Int($0.split(separator: ":").last ?? "") } ?? 0
        }
        let initial = probe("rows")
        for _ in 0..<4 {
            table.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
                .press(forDuration: 0.05,
                       thenDragTo: table.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)),
                       withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        for older in [true, true, true, true, true, true, false, true, false] {
            if older { table.swipeDown(velocity: .fast) } else { table.swipeUp(velocity: .fast) }
        }
        XCTAssertGreaterThan(probe("rows"), initial + 20, "The test must cross several delayed pages")
        XCTAssertEqual(probe("jumps"), 0, "Delayed pages, media and live arrivals must not rewind a drag")
        let latest = app.buttons["回到最新消息"]
        XCTAssertTrue(latest.waitForExistence(timeout: 5))
        latest.tap()
        XCTAssertTrue(latest.waitForNonExistence(timeout: 5))
        let arrival = app.staticTexts["分页期间收到的实时消息"]
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: arrival)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed,
                       "The latest button must reach the actual newest message after mixed-height pagination")
    }

    func testManyReactionsWrapWithoutClippingTheirCounts() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewReactionLayout"]
        app.launch()
        let table = app.tables["chat.history"]
        XCTAssertTrue(table.waitForExistence(timeout: 20))
        let reactions = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "message.reaction."))
        XCTAssertTrue(reactions.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(reactions.count, 24)
        var lines = Set<Int>()
        for reaction in reactions.allElementsBoundByIndex {
            let frame = reaction.frame
            XCTAssertGreaterThanOrEqual(frame.minX, table.frame.minX)
            XCTAssertLessThanOrEqual(frame.maxX, table.frame.maxX)
            XCTAssertLessThan(frame.height, 40, "A count must not wrap inside its button")
            XCTAssertGreaterThan(frame.width, 55, "The five-digit count needs its natural width")
            lines.insert(Int(frame.minY.rounded()))
        }
        XCTAssertGreaterThan(lines.count, 2, "Both messages must wrap their reaction buttons across lines")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "wrapped-reactions"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testLeftSwipeOnBubbleStartsReplyAndVerticalFlickStillScrolls() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewScrollProbe"]
        app.launch()
        let table = app.tables["chat.history"]
        XCTAssertTrue(table.waitForExistence(timeout: 20))
        // The newest bubbles fill the lower half; start on one, well clear of the edge.
        let start = table.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.7))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -150, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.buttons["取消引用"].waitForExistence(timeout: 3), "A left swipe on a bubble starts a reply")
        app.buttons["取消引用"].tap()
        let value = (table.value as? String) ?? ""
        table.swipeDown(velocity: .fast)
        XCTAssertNotEqual((table.value as? String) ?? "", value, "A vertical flick on the same bubbles still scrolls")
    }

    func testLibraryPreviewSelectionPagingCloseAndStageBeforeSending() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewAlbumPicker"]
        app.launch()
        let photos = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "mediaPickerPreview."))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 20))
        photos.firstMatch.tap()
        let check = app.buttons["mediaPreviewSelection"]
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        XCTAssertEqual(check.value as? String, "未选中")
        check.tap()
        XCTAssertEqual(check.value as? String, "已选中，第 1 项")
        app.buttons["裁剪"].tap()
        app.buttons["1:1"].tap()
        app.buttons["裁剪"].tap()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.4))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        XCTAssertEqual(check.value as? String, "未选中")
        check.tap()
        XCTAssertEqual(check.value as? String, "已选中，第 2 项")
        end.press(forDuration: 0.05, thenDragTo: start)
        XCTAssertEqual(check.value as? String, "已选中，第 1 项")
        app.buttons["返回最近项目"].tap()
        XCTAssertTrue(app.buttons["mediaPickerNext"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["已编辑"].exists)
        app.buttons["mediaPickerNext"].tap()
        let pending = app.scrollViews["chat.pendingMedia"]
        XCTAssertTrue(pending.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["chat.pendingMedia.remove.1"].exists)
        XCTAssertFalse(app.buttons["mediaEditorSend"].exists)
        XCTAssertFalse(app.staticTexts["暂无消息"].exists, "Returning from the picker must keep the existing chat history")
        let staged = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        staged.name = "photos-staged-above-composer"; staged.lifetime = .keepAlways; add(staged)
        let field = app.textFields["消息"]
        field.tap(); field.typeText("相册选好后输入说明")
        app.buttons["chat.send"].tap()
        XCTAssertTrue(app.staticTexts["相册选好后输入说明"].waitForExistence(timeout: 10))
        XCTAssertFalse(pending.exists)
    }

    func testForumPhotosStageBeforeSendingAndCanBeRemoved() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "forum"]
        app.launch()
        let topic = app.staticTexts["产品建议"]
        XCTAssertTrue(topic.waitForExistence(timeout: 20)); topic.tap()
        app.buttons["添加附件"].tap()
        app.buttons["图片或视频"].tap()
        let selection = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "mediaPickerSelect."))
        XCTAssertTrue(selection.firstMatch.waitForExistence(timeout: 15)); selection.firstMatch.tap()
        app.buttons["mediaPickerNext"].tap()
        let pending = app.scrollViews["chat.pendingMedia"]
        XCTAssertTrue(pending.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["mediaEditorSend"].exists)
        app.buttons["chat.pendingMedia.remove.0"].tap()
        XCTAssertFalse(pending.exists)
        XCTAssertFalse(app.buttons["发送"].isEnabled)
    }

    func testMediaSpoilerCanTogglePerItemAndWholeAlbumWithoutAffectingEditing() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewPage", "mediaeditor"]
        app.launch()
        let menu = app.buttons["mediaSpoilerOptions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 20))
        XCTAssertEqual(menu.value as? String, "未添加遮罩")
        menu.tap(); app.buttons["添加遮罩（防剧透）"].tap()
        XCTAssertEqual(menu.value as? String, "已添加防剧透遮罩")
        let cover = app.descendants(matching: .any).matching(identifier: "mediaSpoilerCover").firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        let hidden = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        hidden.name = "media-spoiler-photo-preview"; hidden.lifetime = .keepAlways; add(hidden)
        app.buttons["裁剪"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "mediaCropFrame").firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(cover.exists, "Editing temporarily reveals the original, without removing the send flag")
        app.buttons["完成"].tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        let second = app.buttons["mediaSelection.1"]
        second.tap()
        XCTAssertEqual(menu.value as? String, "未添加遮罩", "Spoilers are per item")
        menu.tap(); app.buttons["全部添加遮罩"].tap()
        XCTAssertEqual(menu.value as? String, "已添加防剧透遮罩")
        XCTAssertTrue(cover.waitForExistence(timeout: 5))
        let album = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        album.name = "media-spoiler-album-video-preview"; album.lifetime = .keepAlways; add(album)
        app.buttons["mediaSelection.0"].tap()
        XCTAssertEqual(menu.value as? String, "已添加防剧透遮罩")
        menu.tap(); app.buttons["移除遮罩"].tap()
        XCTAssertEqual(menu.value as? String, "未添加遮罩")
        XCTAssertFalse(cover.exists)
        second.tap(); XCTAssertEqual(menu.value as? String, "已添加防剧透遮罩")
        menu.tap(); app.buttons["全部添加遮罩"].tap()
        menu.tap(); app.buttons["全部移除遮罩"].tap()
        XCTAssertEqual(menu.value as? String, "未添加遮罩")
        app.buttons["mediaSelection.0"].tap()
        XCTAssertEqual(menu.value as? String, "未添加遮罩")
    }

    func testDownloadedMediaSpoilerNeedsExplicitRevealBeforeOpening() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "group", "-WegramPreviewMediaSpoiler"]
        app.launch()
        let reveal = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "mediaSpoilerReveal.")).firstMatch
        XCTAssertTrue(reveal.waitForExistence(timeout: 20))
        XCTAssertEqual(reveal.value as? String, "防剧透媒体，点击揭开遮罩")
        let latest = app.buttons["回到最新消息"]
        if latest.exists { latest.tap() }
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: reveal)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed, "Capture and reveal the visible, downloaded spoiler")
        let id = reveal.identifier.replacingOccurrences(of: "mediaSpoilerReveal.", with: "mediaOpen.")
        let hidden = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        hidden.name = "downloaded-spoiler-concealed"; hidden.lifetime = .keepAlways; add(hidden)
        reveal.tap()
        let open = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertEqual(open.value as? String, "点击查看媒体")
        XCTAssertFalse(reveal.exists)
        let shown = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shown.name = "downloaded-spoiler-revealed"; shown.lifetime = .keepAlways; add(shown)
    }

    func testPhotoCropFrameCanBeResizedFreely() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewPage", "mediaeditor"]
        app.launch()
        let crop = app.buttons["裁剪"]
        XCTAssertTrue(crop.waitForExistence(timeout: 20)); crop.tap()
        let freedom = app.buttons["自由"]
        XCTAssertTrue(freedom.waitForExistence(timeout: 5))
        XCTAssertTrue(freedom.isSelected)
        let frame = app.descendants(matching: .any).matching(identifier: "mediaCropFrame").firstMatch
        XCTAssertTrue(frame.waitForExistence(timeout: 10))
        XCTAssertEqual(frame.value as? String, "宽度 100%，高度 100%")
        let originalFrame = frame.frame
        let before = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        before.name = "free-crop-initial"; before.lifetime = .keepAlways; add(before)
        let start = frame.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.99))
        let end = frame.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        let firstValue = frame.value as? String
        XCTAssertNotEqual(firstValue, "宽度 100%，高度 100%")
        // Wait past the official-style 1s countdown and the fitting animation.
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(frame.value as? String, firstValue, "Auto-fitting must not alter the saved crop")
        XCTAssertGreaterThan(frame.frame.width, originalFrame.width * 0.92)
        XCTAssertEqual(frame.frame.midX, originalFrame.midX, accuracy: 2)
        XCTAssertEqual(frame.frame.midY, originalFrame.midY, accuracy: 2)
        let after = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        after.name = "free-crop-auto-fitted"; after.lifetime = .keepAlways; add(after)

        // The enlarged handles must still edit normalized original-image coordinates.
        let right = frame.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5))
        let inward = frame.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        right.press(forDuration: 0.05, thenDragTo: inward, withVelocity: .slow, thenHoldForDuration: 0.1)
        let secondValue = frame.value as? String
        XCTAssertNotEqual(secondValue, firstValue)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(frame.value as? String, secondValue)
        XCTAssertGreaterThan(frame.frame.width, originalFrame.width * 0.92)
        XCTAssertEqual(frame.frame.midX, originalFrame.midX, accuracy: 2)
        XCTAssertEqual(frame.frame.midY, originalFrame.midY, accuracy: 2)
        let second = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        second.name = "free-crop-second-adjustment"; second.lifetime = .keepAlways; add(second)

        app.buttons["重置"].tap()
        XCTAssertEqual(frame.value as? String, "宽度 100%，高度 100%")
        XCTAssertEqual(frame.frame.width, originalFrame.width, accuracy: 2)
        XCTAssertEqual(frame.frame.height, originalFrame.height, accuracy: 2)
        XCTAssertEqual(frame.frame.midX, originalFrame.midX, accuracy: 2)
        XCTAssertEqual(frame.frame.midY, originalFrame.midY, accuracy: 2)
    }

    func testPhotoCropAutoFitKeepsLockedRatioAndResetsOnPresetOrRotation() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewPage", "mediaeditor"]
        app.launch()
        XCTAssertTrue(app.buttons["裁剪"].waitForExistence(timeout: 20))
        app.buttons["裁剪"].tap()
        let frame = app.descendants(matching: .any).matching(identifier: "mediaCropFrame").firstMatch
        XCTAssertTrue(frame.waitForExistence(timeout: 10))
        let fullWidth = frame.frame.width
        app.buttons["1:1"].tap()
        XCTAssertEqual(frame.frame.width, frame.frame.height, accuracy: 2)
        let squareWidth = frame.frame.width
        let corner = frame.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.99))
        let inward = frame.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7))
        corner.press(forDuration: 0.05, thenDragTo: inward, withVelocity: .slow, thenHoldForDuration: 0.1)
        let value = frame.value as? String
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(frame.value as? String, value)
        XCTAssertEqual(frame.frame.width, frame.frame.height, accuracy: 2)
        XCTAssertGreaterThan(frame.frame.width, squareWidth * 0.92)
        let fitted = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        fitted.name = "square-crop-auto-fitted"; fitted.lifetime = .keepAlways; add(fitted)

        app.buttons["自由"].tap()
        XCTAssertEqual(frame.value as? String, "宽度 100%，高度 100%")
        XCTAssertEqual(frame.frame.width, fullWidth, accuracy: 2)
        app.buttons["向左旋转 90 度"].tap()
        XCTAssertEqual(frame.value as? String, "宽度 100%，高度 100%")
        let rotated = expectation(for: NSPredicate { _, _ in frame.frame.height > frame.frame.width }, evaluatedWith: frame)
        wait(for: [rotated], timeout: 5)
    }
}

/// Synthetic previews only; assert the rendered safe area, not a view's color property.
final class MeAppearanceUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }
    override func tearDown() { app.terminate() }

    private func launch(_ arguments: [String] = [], disguised: Bool = false) {
        app.launchArguments = ["-WegramPreview", "-wegram-disguise-mode", disguised ? "YES" : "NO"] + arguments
        app.launch()
        // iOS may confirm a real alternate-icon change on first launch in either mode.
        if app.alerts.firstMatch.waitForExistence(timeout: 2) {
            let ok = app.alerts.firstMatch.buttons.firstMatch
            if ok.exists { ok.tap() }
        }
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    private func assertWhiteStatusBar() throws {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / app.frame.width
        for point in [CGPoint(x: 8, y: 20), CGPoint(x: 8, y: 40), CGPoint(x: app.frame.width - 8, y: 20)] {
            let sample = try XCTUnwrap(image.cropping(to: CGRect(x: point.x * scale, y: point.y * scale, width: 1, height: 1)))
            var pixel = [UInt8](repeating: 0, count: 4)
            try pixel.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            for channel in pixel.prefix(3) {
                XCTAssertGreaterThanOrEqual(channel, 250, "Status bar must be white at \(point), got \(pixel)")
            }
        }
    }

    func testMeStatusBarStaysWhiteAfterScrollingSwitchingAndReturning() throws {
        launch()
        XCTAssertTrue(app.buttons["我"].waitForExistence(timeout: 20))
        app.buttons["我"].tap()
        XCTAssertTrue(app.buttons["我的二维码"].waitForExistence(timeout: 5))
        screenshot("me-status-initial")
        try assertWhiteStatusBar()
        app.scrollViews.firstMatch.swipeUp()
        try assertWhiteStatusBar()
        app.buttons["通讯录"].tap()
        XCTAssertTrue(app.buttons["添加联系人"].waitForExistence(timeout: 5))
        app.buttons["我"].tap()
        XCTAssertTrue(app.buttons["我的二维码"].waitForExistence(timeout: 5))
        try assertWhiteStatusBar()
        app.buttons["设置"].tap()
        XCTAssertTrue(app.buttons["通用"].waitForExistence(timeout: 5))
        app.buttons["返回"].firstMatch.tap()
        XCTAssertTrue(app.buttons["我的二维码"].waitForExistence(timeout: 5))
        try assertWhiteStatusBar()
        screenshot("me-status-returned")
    }

    func testDisguisedContactWithoutUsernameDoesNotPresentNumericIDAsWeChatHandle() {
        launch(["-WegramPreviewPage", "profile"], disguised: true)
        XCTAssertTrue(app.buttons["contact.profile.information"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["未设置微信号"].exists)
        // The preview sheet leaves the underlying chat list in the accessibility tree.
        XCTAssertFalse(app.staticTexts["Telegram ID：1001"].exists)
        screenshot("disguised-contact-without-username")
        app.buttons["contact.profile.information"].tap()
        XCTAssertTrue(app.staticTexts["微信号"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["未设置"].exists)
        XCTAssertTrue(app.staticTexts["用户 ID"].exists)
        XCTAssertTrue(app.staticTexts["1001"].exists)
        XCTAssertTrue(app.staticTexts["签名"].exists)
        XCTAssertFalse(app.staticTexts["Telegram ID"].exists)
        screenshot("disguised-friend-information-without-username")
    }

    func testDisguisedContactUsesPublicUsernameWithoutAtSign() {
        launch(["-WegramPreviewPage", "profile", "-WegramPreviewProfileUsername", "alice_preview"], disguised: true)
        XCTAssertTrue(app.buttons["contact.profile.information"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["微信号：alice_preview"].waitForExistence(timeout: 5))
        screenshot("disguised-contact-with-username")
        app.buttons["contact.profile.information"].tap()
        XCTAssertTrue(app.staticTexts["微信号"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["alice_preview"].exists)
        XCTAssertFalse(app.staticTexts["@alice_preview"].exists)
        XCTAssertFalse(app.staticTexts["Telegram ID"].exists)
        screenshot("disguised-friend-information-with-username")
    }

    func testNormalContactRetainsTelegramIDAndUsername() {
        launch(["-WegramPreviewPage", "profile", "-WegramPreviewProfileUsername", "alice_preview"])
        XCTAssertTrue(app.buttons["contact.profile.information"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Telegram：@alice_preview"].waitForExistence(timeout: 5))
        screenshot("normal-contact-with-username")
        app.buttons["contact.profile.information"].tap()
        XCTAssertTrue(app.staticTexts["Telegram ID"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["用户名"].exists)
        XCTAssertTrue(app.staticTexts["@alice_preview"].exists)
        XCTAssertTrue(app.staticTexts["简介"].exists)
        XCTAssertFalse(app.staticTexts["微信号"].exists)
        screenshot("normal-friend-information-with-username")
    }
}

/// Profile navigation uses synthetic users only; destructive actions are cancelled.
final class SelfProfileUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() { continueAfterFailure = false; app = XCUIApplication() }
    override func tearDown() { app.terminate() }

    private func openOwnAvatar(in chat: String) {
        app.launchArguments = ["-WegramPreview", "-wegram-disguise-mode", "NO", "-WegramPreviewChat", chat]
        app.launch()
        XCTAssertTrue(app.tables["chat.history"].waitForExistence(timeout: 20))
        let avatars = app.buttons.matching(identifier: "查看我资料")
        XCTAssertTrue(avatars.firstMatch.waitForExistence(timeout: 10))
        // Latest private-chat fixtures can all be incoming; scroll to a real own message.
        var ownAvatar = avatars.allElementsBoundByIndex.first(where: { $0.isHittable })
        for _ in 0..<5 where ownAvatar == nil {
            app.tables["chat.history"].swipeDown()
            ownAvatar = avatars.allElementsBoundByIndex.first(where: { $0.isHittable })
        }
        guard let ownAvatar else {
            XCTFail("Own avatar is not visible. \(app.debugDescription)"); return
        }
        ownAvatar.tap()
        XCTAssertTrue(app.buttons["contact.profile.information"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["contact.profile.stories"].isHittable)
        XCTAssertTrue(app.buttons["contact.profile.message"].isHittable)
        for title in ["contact.profile.settings", "contact.profile.call", "添加到联系人", "共同群组",
                      "编辑资料", "发起秘密聊天", "投诉", "删除联系人"] {
            XCTAssertFalse(app.buttons[title].exists, title)
        }
        XCTAssertFalse(app.switches["contact.settings.block"].exists)
        XCTAssertFalse(app.staticTexts["共同群组"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "self-profile-\(chat)"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testOwnAvatarInPrivateChatOpensProfileAndSavedMessages() {
        openOwnAvatar(in: "private")
        app.buttons["contact.profile.message"].tap()
        XCTAssertTrue(app.staticTexts["我的收藏"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["contact.profile.information"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "self-profile-saved-messages"; attachment.lifetime = .keepAlways; add(attachment)
        app.buttons["返回"].firstMatch.tap()
        // A requested chat uses the main navigation path, returning to the source chat.
        XCTAssertTrue(app.tables["chat.history"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Alice"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["我的收藏"].exists)
    }

    func testOwnAvatarInGroupOpensOwnInformationAndStories() {
        openOwnAvatar(in: "group")
        app.buttons["contact.profile.information"].tap()
        XCTAssertTrue(app.staticTexts["Telegram ID"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1000"].exists)
        XCTAssertFalse(app.staticTexts["1001"].exists)
        app.buttons["返回"].firstMatch.tap()
        app.buttons["contact.profile.stories"].tap()
        XCTAssertTrue(app.staticTexts["我的动态"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["发布动态"].exists)
        XCTAssertTrue(app.buttons["归档"].exists)
        app.buttons["返回"].firstMatch.tap()
        XCTAssertTrue(app.buttons["contact.profile.message"].waitForExistence(timeout: 5))
    }

    func testMePageAccountProfileStillOffersEditing() {
        app.launchArguments = ["-WegramPreview", "-wegram-disguise-mode", "NO", "-WegramPreviewPage", "accountprofile"]
        app.launch()
        XCTAssertTrue(app.staticTexts["个人资料"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["编辑资料"].exists)
        XCTAssertFalse(app.buttons["contact.profile.message"].exists)
    }
}

final class ContactProfileUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-WegramPreview", "-wegram-disguise-mode", "NO", "-WegramPreviewPage", "profile"]
        app.launch()
        XCTAssertTrue(app.buttons["contact.profile.settings"].waitForExistence(timeout: 20))
    }
    override func tearDown() { app.terminate() }
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func cancelConfirmation() {
        if app.buttons["取消"].exists { app.buttons["取消"].tap() }
        else {
            // iOS 27 presents compact confirmation popovers with outside-tap dismissal.
            let outside = app.otherElements["PopoverDismissRegion"]
            XCTAssertTrue(outside.waitForExistence(timeout: 5))
            outside.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
        }
    }

    func testProfileInformationSettingsAndRemarkRoundTrip() {
        XCTAssertTrue(app.buttons["contact.profile.message"].isHittable)
        XCTAssertTrue(app.buttons["contact.profile.call"].isHittable)
        XCTAssertFalse(app.buttons["删除联系人"].exists)
        screenshot("contact-profile")
        app.buttons["contact.profile.information"].tap()
        XCTAssertTrue(app.staticTexts["Telegram ID"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Wegram 预览用户简介"].exists)
        app.buttons["返回"].tap()
        app.buttons["contact.profile.settings"].tap()
        XCTAssertTrue(app.switches["contact.settings.block"].waitForExistence(timeout: 5))
        screenshot("contact-settings")
        app.buttons["contact.settings.rename"].tap()
        let field = app.textFields["contact.remark.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String ?? "").count))
        field.typeText("测试备注")
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["contact.settings.rename"].waitForExistence(timeout: 5))
        app.buttons["返回"].tap()
        XCTAssertTrue(app.staticTexts["测试备注"].waitForExistence(timeout: 5))
        screenshot("contact-remark-updated")
    }

    func testCallChoicesBlockStateAndDeleteCancellation() {
        app.buttons["contact.profile.call"].tap()
        XCTAssertTrue(app.buttons["语音通话"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["视频通话"].exists)
        cancelConfirmation()
        app.buttons["contact.profile.settings"].tap()
        let block = app.switches["contact.settings.block"]
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        block.tap()
        XCTAssertEqual(block.value as? String, "1")
        app.buttons["contact.settings.remove"].tap()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 5))
        cancelConfirmation()
        XCTAssertTrue(app.buttons["contact.settings.remove"].exists)
        app.buttons["返回"].tap()
        XCTAssertTrue(app.staticTexts["已加入黑名单"].waitForExistence(timeout: 5))
        app.buttons["contact.profile.settings"].tap()
        XCTAssertEqual(app.switches["contact.settings.block"].value as? String, "1")
        app.buttons["contact.settings.recommend"].tap()
        XCTAssertTrue(app.staticTexts["推荐给朋友"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.containing(.staticText, identifier: "Wegram 测试群").firstMatch.exists)
        screenshot("contact-recommendation")
        app.buttons["取消"].tap()
    }
}

/// Synthetic chat-prompt fixtures; no real account operations.
final class ChatActionBarUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        app?.terminate()
    }

    private func launch(_ page: String, extraArguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-WegramPreview", "-WegramPreviewPage", page] + extraArguments
        app.launch()
        if !app.staticTexts["chat.prompt.notice"].waitForExistence(timeout: 20) {
            XCTFail("Chat prompt notice was not exposed. \(app.debugDescription)")
        }
    }

    private func action(_ title: String) -> XCUIElement { app.buttons["chat.prompt.action.\(title)"] }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    private func assertInline(_ title: String) {
        let button = action(title)
        let notice = app.staticTexts["chat.prompt.notice"]
        XCTAssertTrue(button.isHittable, "Inline action was not hittable. \(app.debugDescription)")
        XCTAssertGreaterThanOrEqual(button.frame.minX, notice.frame.maxX - 1)
        XCTAssertGreaterThanOrEqual(button.frame.height, 44)
        XCTAssertGreaterThanOrEqual(button.frame.width, 44)
        XCTAssertLessThan(button.frame.minY, notice.frame.maxY)
        XCTAssertGreaterThan(button.frame.maxY, notice.frame.minY)
        XCTAssertGreaterThan(app.buttons["chat.prompt.dismiss"].frame.minX, button.frame.minX)
    }

    func testSingleContactActionIsInlineAndAddsContact() {
        launch("addcontactprompt")
        assertInline("添加到联系人")
        XCTAssertFalse(action("举报").exists)
        screenshot("chat-prompt-single-contact")
        action("添加到联系人").tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: action("添加到联系人"))
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
    }

    func testSingleReportActionIsInline() {
        launch("reportprompt")
        assertInline("举报")
        screenshot("chat-prompt-single-report")
        action("举报").tap()
        XCTAssertTrue(app.buttons["取消"].waitForExistence(timeout: 5))
    }

    func testMultipleActionsAreOnOneRowBelowNotice() {
        launch("chatprompt")
        let notice = app.staticTexts["chat.prompt.notice"]
        let buttons = ["添加到联系人", "举报", "加入黑名单"].map(action)
        for button in buttons {
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThan(button.frame.minY, notice.frame.maxY)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertEqual(button.frame.midY, buttons[0].frame.midY, accuracy: 1)
        }
        XCTAssertGreaterThan(buttons[1].frame.minX, buttons[0].frame.maxX)
        XCTAssertGreaterThan(buttons[2].frame.minX, buttons[1].frame.maxX)
        screenshot("chat-prompt-multiple-actions")
        buttons[2].tap()
        XCTAssertTrue(app.staticTexts["加入黑名单？"].waitForExistence(timeout: 5))
    }

    func testArchivedPromptKeepsAllActionsInHorizontalRow() {
        launch("archivedchatprompt")
        let row = app.scrollViews["chat.prompt.actions"]
        XCTAssertTrue(row.exists)
        row.swipeLeft()
        let restore = action("移回聊天列表")
        XCTAssertTrue(restore.isHittable)
        XCTAssertEqual(restore.frame.midY, action("举报").frame.midY, accuracy: 1)
        screenshot("chat-prompt-archived-actions")
    }

    func testLandscapeMaintainsBottomActionRow() {
        launch("chatprompt")
        XCUIDevice.shared.orientation = .landscapeLeft
        let below = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in
            action("添加到联系人").frame.minY > app.staticTexts["chat.prompt.notice"].frame.maxY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [below], timeout: 5), .completed)
        for title in ["添加到联系人", "举报", "加入黑名单"] { XCTAssertTrue(action(title).isHittable) }
        screenshot("chat-prompt-landscape")
    }

    func testLargeTextKeepsNoticeAndActionsAccessible() {
        launch("chatprompt", extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let row = app.scrollViews["chat.prompt.actions"]
        XCTAssertTrue(action("添加到联系人").isHittable)
        XCTAssertGreaterThan(action("添加到联系人").frame.minY, app.staticTexts["chat.prompt.notice"].frame.maxY)
        row.swipeLeft()
        XCTAssertTrue(action("加入黑名单").isHittable)
        XCTAssertTrue(app.buttons["chat.prompt.dismiss"].isHittable)
        screenshot("chat-prompt-large-text")
    }

    func testContextWithoutActionKeepsDismissControl() {
        launch("joincontext")
        XCTAssertTrue(app.buttons["chat.prompt.dismiss"].isHittable)
        XCTAssertFalse(action("添加到联系人").exists)
        XCTAssertFalse(action("举报").exists)
        screenshot("chat-prompt-context-only")
        app.buttons["chat.prompt.dismiss"].tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.staticTexts["chat.prompt.notice"])
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
    }
}

/// Uses an unauthenticated simulator; never submits credentials or a phone number.
final class LoginLayoutUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-wegram-has-entered-authentication", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["手机号登录"].waitForExistence(timeout: 20))
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
    }

    private func assertCentered(_ name: String) {
        let action = app.buttons["获取验证码"]
        let form = app.staticTexts["手机号登录"].frame.union(action.frame)
        let viewport = app.scrollViews["login.viewport"].frame
        XCTAssertGreaterThan(form.height, 0)
        XCTAssertEqual(form.midX, viewport.midX, accuracy: 2)
        if form.height + 48 <= viewport.height {
            XCTAssertEqual(form.midY, viewport.midY, accuracy: 2)
        } else {
            XCTAssertEqual(form.minY, viewport.minY + 24, accuracy: 2)
            app.scrollViews["login.viewport"].swipeUp()
            XCTAssertTrue(action.isHittable)
        }
        XCTAssertGreaterThanOrEqual(form.minX, viewport.minX + 31)
        XCTAssertLessThanOrEqual(form.maxX, viewport.maxX - 31)
        XCTAssertTrue(app.buttons["代理设置"].isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testFormCentersWhenItFitsAndScrollsAfterRotation() {
        assertCentered("login-centered")
        XCUIDevice.shared.orientation = .landscapeLeft
        assertCentered("login-centered-rotated")
    }

    func testPhoneInputSurvivesKeyboardAndRotation() {
        let phone = app.textFields["手机号"]
        XCTAssertTrue(phone.waitForExistence(timeout: 20))
        phone.tap()
        phone.typeText("12345")
        XCTAssertEqual(phone.value as? String, "12345")
        XCTAssertTrue(phone.isHittable)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(phone.value as? String, "12345")
        XCTAssertTrue(phone.isHittable)
        app.scrollViews["login.viewport"].swipeUp()
        XCTAssertTrue(app.buttons["获取验证码"].isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "login-keyboard-scroll"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// Folder paging/reveal arbitration on synthetic TDLib data only.
final class ChatFolderPagingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    override func tearDown() {
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ extra: [String] = []) {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewFolders", "-WegramPreviewLongChatList"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].waitForExistence(timeout: 20), app.debugDescription)
    }

    private func selected(_ id: String) {
        let tab = app.buttons["chat.folder.\(id)"]
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: tab)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, app.debugDescription)
    }

    private func drag(from: CGFloat, to: CGFloat, title: String = "Wegram 测试群", hold: TimeInterval = 0.25) {
        let row = app.staticTexts[title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        let y = row.frame.midY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: app.frame.width * from, dy: y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: app.frame.width * to, dy: y)),
                   withVelocity: .slow, thenHoldForDuration: hold)
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCenterSwipesChangeFoldersAndNeverRevealRowActions() {
        launch()
        selected("all")
        drag(from: 0.65, to: 0.05)
        selected("7")
        XCTAssertFalse(app.buttons["chat.swipe.-100123.不显示"].isHittable)
        XCTAssertFalse(app.staticTexts["Wegram 论坛"].isHittable, "Destination must show its own folder data")
        screenshot("folder-center-next")
        drag(from: 0.30, to: 0.95)
        selected("all")
        XCTAssertTrue(app.staticTexts["Wegram 论坛"].isHittable)
    }

    func testRightEdgeRevealsAndOpenRowCanCloseFromCenterWithoutPaging() {
        launch()
        // Start on a non-first folder: an incorrectly recognized right swipe would change tabs.
        app.buttons["chat.folder.7"].tap()
        selected("7")
        drag(from: 0.94, to: 0.10)
        selected("7")
        let archive = app.buttons["chat.swipe.-100123.不显示"]
        XCTAssertTrue(archive.isHittable)
        screenshot("folder-right-edge-menu")
        drag(from: 0.28, to: 0.94)
        selected("7")
        XCTAssertFalse(archive.isHittable)
        app.staticTexts["Wegram 测试群"].tap()
        XCTAssertTrue(app.buttons["返回"].waitForExistence(timeout: 5))
    }

    func testRevealedActionAreaCanDragClosedWithoutPagingOrFiringTheButton() {
        launch()
        app.buttons["chat.folder.7"].tap()
        selected("7")
        drag(from: 0.94, to: 0.10)
        let unread = app.buttons["chat.swipe.-100123.标为已读"]
        XCTAssertTrue(unread.isHittable)
        // This starts on a drawer button in the center zone, not the remaining content.
        drag(from: 0.46, to: 0.96)
        selected("7")
        XCTAssertFalse(unread.isHittable)
        drag(from: 0.94, to: 0.10)
        XCTAssertTrue(unread.isHittable, "Dragging must not activate the unread button")
        unread.tap()
        XCTAssertFalse(unread.isHittable, "Normal drawer taps must still work")
    }

    func testShortFlickPagesButLeftEdgeNeverDoes() {
        launch()
        drag(from: 0.55, to: 0.38, hold: 0)
        selected("7")
        drag(from: 0.06, to: 0.95)
        selected("7")
        XCTAssertFalse(app.buttons["chat.swipe.-100123.不显示"].isHittable)
    }

    func testOtherRowCanPageWhileOneRowIsOpen() {
        launch()
        drag(from: 0.94, to: 0.10)
        XCTAssertTrue(app.buttons["chat.swipe.-100123.不显示"].isHittable)
        drag(from: 0.65, to: 0.05, title: "Wegram 论坛")
        selected("7")
        XCTAssertFalse(app.buttons["chat.swipe.-100123.不显示"].isHittable)
    }

    func testShortCenterDragAndOuterBoundarySpringBack() {
        launch()
        drag(from: 0.55, to: 0.38)
        selected("all")
        XCTAssertFalse(app.buttons["chat.swipe.-100123.不显示"].isHittable)
        drag(from: 0.30, to: 0.95)
        selected("all")
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].isHittable)
        drag(from: 0.65, to: 0.05)
        selected("7")
    }

    func testVerticalScrollDoesNotPageOrOpenChatAndRestoresFolderPosition() {
        launch()
        let row = app.staticTexts["Wegram 测试群"]
        let originalY = row.frame.minY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = app.frame.midX
        origin.withOffset(CGVector(dx: x, dy: app.frame.height * 0.75))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x + 3, dy: app.frame.height * 0.35)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        selected("all")
        XCTAssertFalse(app.buttons["返回"].exists)
        XCTAssertTrue(!row.isHittable || row.frame.minY < originalY - 30)
        let visible = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'chat.row.800'")).allElementsBoundByIndex.first { $0.isHittable }!
        let identifier = visible.identifier, oldY = visible.frame.minY
        app.buttons["chat.folder.7"].tap()
        selected("7")
        app.buttons["chat.folder.all"].tap()
        selected("all")
        let restored = app.buttons[identifier]
        screenshot("folder-scroll-restored")
        XCTAssertTrue(restored.isHittable, app.debugDescription)
        XCTAssertEqual(restored.frame.minY, oldY, accuracy: 90)
    }

    func testMainFolderPositionIsHonoredInBothDirections() {
        launch(["-WegramPreviewFolderMainMiddle"])
        selected("all")
        drag(from: 0.65, to: 0.05)
        selected("19")
        drag(from: 0.30, to: 0.95)
        selected("all")
        drag(from: 0.30, to: 0.95)
        selected("2")
        XCTAssertTrue(app.buttons["chat.row.1001"].isHittable, app.debugDescription)
        XCTAssertFalse(app.staticTexts["Wegram 测试群"].isHittable)
    }

    func testEmptyLastFolderBouncesAndCanSwipeBack() {
        launch()
        // SwiftUI does not expose this compact horizontal strip as an AX ScrollView.
        let y = app.buttons["chat.folder.all"].frame.midY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: app.frame.width * 0.85, dy: y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: app.frame.width * 0.15, dy: y)))
        selected("all")
        app.buttons["chat.folder.11"].tap()
        selected("11")
        XCTAssertTrue(app.staticTexts["暂无会话"].waitForExistence(timeout: 5))
        drag(from: 0.65, to: 0.05, title: "暂无会话")
        selected("11")
        screenshot("folder-empty-boundary")
        drag(from: 0.30, to: 0.95, title: "暂无会话")
        selected("4")
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].isHittable)
    }

    func testSearchDisablesPagingButKeepsRowActions() {
        launch()
        app.buttons["chat.folder.7"].tap()
        selected("7")
        app.buttons["搜索"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("Wegram")
        drag(from: 0.65, to: 0.05)
        selected("7")
        XCTAssertTrue(app.buttons["chat.swipe.-100123.不显示"].isHittable)
    }

    func testRotationKeepsSelectionAndUpdatesGestureWidth() {
        launch()
        drag(from: 0.65, to: 0.05)
        selected("7")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].waitForExistence(timeout: 5))
        selected("7")
        XCUIDevice.shared.orientation = .portrait
        drag(from: 0.30, to: 0.95)
        selected("all")
        screenshot("folder-rotation-restored")
    }

    func testWithoutFoldersCenterSwipeStillOpensRowMenu() {
        launch(["-WegramPreviewNoFolders"])
        XCTAssertFalse(app.buttons["chat.folder.all"].exists)
        drag(from: 0.65, to: 0.05)
        XCTAssertTrue(app.buttons["chat.swipe.-100123.不显示"].isHittable)
        app.buttons["chat.swipe.-100123.标为已读"].tap()
        XCTAssertFalse(app.buttons["chat.swipe.-100123.不显示"].isHittable)
    }
}
