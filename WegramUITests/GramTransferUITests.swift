import XCTest

/// Synthetic TDLib fixtures only; no account, payment or real transfer is used.
final class GramTransferUITests: XCTestCase {
    func testCardsOpenReceiptWithOptionalNoteAndReturnToChat() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-WegramPreview", "-WegramPreviewChat", "private", "-WegramPreviewGramTransfer"]
        app.launch()
        defer { app.terminate() }
        let cards = app.buttons.matching(identifier: "gram-transfer-card")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertEqual(cards.count, 2)
        snapshot(app, "gram-transfer-cards")
        cards.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["你已收款，资金已存入 Gram 钱包"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["1000.00 Gram"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["gram-transfer-row-转账说明"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["gram-transfer-row-转账时间"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["gram-transfer-row-收款时间"].exists)
        snapshot(app, "gram-transfer-receipt")
        app.buttons["账单详情"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["gram-transfer-row-交易编号"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        app.buttons["返回"].tap()
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 8))
        cards.element(boundBy: 1).tap()
        XCTAssertTrue(app.descendants(matching: .any)["gram-transfer-row-转账说明"].waitForExistence(timeout: 8))
        let note = app.descendants(matching: .any)["gram-transfer-row-转账说明"]
        XCTAssertTrue(note.exists)
        XCTAssertTrue(note.label.contains("GRAM 演示转账"), note.label)
        XCTAssertLessThan(note.frame.minY, app.descendants(matching: .any)["gram-transfer-row-转账时间"].frame.minY)
        snapshot(app, "gram-transfer-receipt-note")
    }

    private func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// Synthetic wallet only; never signs in, opens payment checkout or starts transfers.
final class GramWalletUITests: XCTestCase {
    private func launch(_ page: String, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-WegramPreview", "-WegramPreviewPage", page] + extra
        app.launch()
        return app
    }

    func testServicesWalletAndBothBalancePages() {
        let app = launch("services"); defer { app.terminate() }
        let wallet = app.buttons["services.wallet"]
        XCTAssertTrue(wallet.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(wallet.label.contains("$0.23"), wallet.label)
        XCTAssertTrue(app.buttons["services.receive"].exists)
        XCTAssertTrue(app.buttons["services.premium"].exists)
        snapshot(app, "services-wallet")
        wallet.tap()
        XCTAssertTrue(app.buttons["wallet.gram"].waitForExistence(timeout: 8), app.debugDescription)
        snapshot(app, "wallet-home")
        app.buttons["wallet.gram"].tap()
        XCTAssertTrue(app.staticTexts["wallet.balance"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["wallet.balance"].label, "1.23 GRAM")
        XCTAssertEqual(app.staticTexts["wallet.usd"].label, "$0.23")
        snapshot(app, "wallet-gram-balance")
        app.buttons["返回"].tap()
        app.buttons["wallet.stars"].tap()
        XCTAssertTrue(app.staticTexts["wallet.balance"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["wallet.balance"].label, "1,250 Stars")
        XCTAssertFalse(app.staticTexts["wallet.usd"].exists)
        snapshot(app, "wallet-stars-balance")
    }

    func testReceiveQRAndHistoryUseWalletData() {
        let app = launch("services"); defer { app.terminate() }
        XCTAssertTrue(app.buttons["services.receive"].waitForExistence(timeout: 25))
        app.buttons["services.receive"].tap()
        XCTAssertTrue(app.images["wallet.receive-qr"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(app.staticTexts["wallet.address"].label, "PREVIEW_ONLY_DO_NOT_TRANSFER")
        XCTAssertTrue(app.staticTexts["演示数据 · 不可用于转账"].exists)
        snapshot(app, "wallet-receive")
        app.buttons["返回"].tap()
        app.buttons["services.wallet"].tap()
        app.buttons["账单"].tap()
        XCTAssertTrue(app.staticTexts["+1.23 GRAM"].waitForExistence(timeout: 8), app.debugDescription)
    }

    func testUnsupportedAndMissingAddressNeverShowReceiveQR() {
        for (flag, message) in [("-WegramPreviewWalletUnsupported", "当前账号暂不支持 Telegram GRAM 钱包"),
                                ("-WegramPreviewWalletNoAddress", "暂无收款地址，请先在 Telegram 官方客户端开通钱包"),
                                ("-WegramPreviewWalletFailure", "钱包刷新失败，请稍后重试")] {
            let app = launch("gramreceive", extra: [flag])
            XCTAssertTrue(app.staticTexts[message].waitForExistence(timeout: 25), app.debugDescription)
            XCTAssertFalse(app.images["wallet.receive-qr"].exists)
            snapshot(app, flag)
            app.terminate()
        }
    }

    func testMissingExchangeRateAndStarsFailureDoNotShowInventedBalances() {
        var app = launch("grambalance", extra: ["-WegramPreviewWalletNoRate"])
        XCTAssertTrue(app.staticTexts["美元估值暂不可用"].waitForExistence(timeout: 25))
        XCTAssertEqual(app.staticTexts["wallet.balance"].label, "1.23 GRAM")
        app.terminate()
        app = launch("starbalance", extra: ["-WegramPreviewStarsFailure"])
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Stars 余额和账单加载失败，请重试"].waitForExistence(timeout: 25))
        XCTAssertEqual(app.staticTexts["wallet.balance"].label, "未加载")
        XCTAssertFalse(app.staticTexts["wallet.usd"].exists)
    }

    private func snapshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
