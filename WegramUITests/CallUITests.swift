import XCTest

/// Synthetic TDLib sessions only. These tests never connect an account or call a real user.
final class CallUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
    }
    override func tearDown() {
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
    }
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func assertCallClosed() {
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                               object: app.staticTexts["call.status"])
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 6), .completed,
                       "The ended call must release its full-screen controller")
    }

    func testEndedCallReturnClosesTheScreen() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewCall", "ended"]
        app.launch()
        let back = app.buttons["call.return"]
        XCTAssertTrue(back.waitForExistence(timeout: 20))
        back.tap()
        assertCallClosed()
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].isHittable)
    }

    func testHangUpAutomaticallyClosesTheScreen() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewCall", "active"]
        app.launch()
        let hangUp = app.buttons["call.挂断"]
        XCTAssertTrue(hangUp.waitForExistence(timeout: 20))
        hangUp.tap()
        assertCallClosed()
        XCTAssertTrue(app.staticTexts["Wegram 测试群"].isHittable)
    }

    func testEndedCallReturnRestoresTheExistingSheet() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewCall", "ended", "-WegramPreviewCallOverSheet"]
        app.launch()
        let back = app.buttons["call.return"]
        XCTAssertTrue(back.waitForExistence(timeout: 20))
        back.tap()
        assertCallClosed()
        XCTAssertTrue(app.staticTexts["Telegram Stars"].isHittable,
                      "Closing a call must preserve the page that was already open")
    }
    func testAttachmentOffersOneCallEntryAndDialsVoice() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "private", "-WegramPreviewMore"]
        app.launch()
        let entry = app.buttons["视频通话"]
        XCTAssertTrue(entry.waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons.matching(identifier: "视频通话").count, 1)
        entry.tap()
        let voice = app.buttons["语音通话"]
        XCTAssertTrue(voice.waitForExistence(timeout: 5)); screenshot("call-choice")
        voice.tap()
        let hangUp = app.buttons["call.挂断"]
        XCTAssertTrue(hangUp.waitForExistence(timeout: 10)); screenshot("outgoing-voice")
        XCTAssertFalse(app.alerts["使用官方客户端"].exists)
        hangUp.tap()
        assertCallClosed()
    }
    func testIncomingAnswerAndHangUp() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewCall", "incoming"]
        app.launch()
        let answer = app.buttons["call.接听"]
        XCTAssertTrue(answer.waitForExistence(timeout: 15)); screenshot("incoming-voice")
        XCTAssertTrue(app.buttons["call.拒绝"].exists)
        answer.tap()
        let hangUp = app.buttons["call.挂断"]
        XCTAssertTrue(hangUp.waitForExistence(timeout: 5)); screenshot("active-voice")
        app.buttons["call.麦克风"].tap()
        XCTAssertEqual(app.buttons["call.麦克风"].value as? String, "已静音")
        app.buttons["call.扬声器"].tap()
        XCTAssertEqual(app.buttons["call.扬声器"].value as? String, "已开启")
        hangUp.tap()
        assertCallClosed()
    }
    func testIncomingCallAppearsAboveExistingSheet() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewCall", "incoming", "-WegramPreviewCallOverSheet"]
        app.launch()
        XCTAssertTrue(app.buttons["call.接听"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["call.接听"].isHittable)
        screenshot("incoming-over-stars-sheet")
        app.buttons["call.拒绝"].tap()
    }
    func testVideoControlsAtLargeTextAndDeviceRotation() {
        app.launchArguments = ["-WegramPreview", "-WegramPreviewCall", "active", "-WegramPreviewCallVideo",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["call.摄像头"].waitForExistence(timeout: 15))
        screenshot("video-large-text")
        app.buttons["call.摄像头"].tap()
        XCTAssertEqual(app.buttons["call.摄像头"].value as? String, "已关闭")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["call.挂断"].waitForExistence(timeout: 5))
        // The app delegate intentionally keeps ordinary app/call pages in portrait.
        XCTAssertLessThan(app.frame.width, app.frame.height)
        if !app.buttons["call.翻转"].isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(app.buttons["call.翻转"].isHittable)
        screenshot("video-after-rotation")
        app.buttons["call.挂断"].tap()
    }
}
