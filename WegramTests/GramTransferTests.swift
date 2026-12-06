import XCTest
@testable import Wegram

@MainActor
final class GramTransferTests: XCTestCase {
    private func content(amount: Any = "1000000000000", comment: String = "", encrypted: Bool = false,
                         transactionID: String = "transaction-1") -> [String: Any] {
        ["@type": "messageTonWalletTransfer", "amount": amount, "comment": comment,
         "is_comment_encrypted": encrypted, "transaction_id": transactionID, "peer_address": "wallet-peer"]
    }

    private func message(_ content: [String: Any], outgoing: Bool = false) throws -> MessageItem {
        try XCTUnwrap(MessageItem.parse(["@type": "message", "id": 1, "chat_id": 44,
            "date": 1_793_505_600, "is_outgoing": outgoing,
            "sender_id": ["@type": "messageSenderUser", "user_id": 45], "content": content]))
    }

    func testIncomingTransferParsesAndPreviewsInsteadOfUnknownMessage() throws {
        let item = try message(content())
        let transfer = try XCTUnwrap(item.gramTransfer)
        XCTAssertEqual(item.kind, .gramTransfer)
        XCTAssertEqual(transfer.amountText, "1000.00")
        XCTAssertEqual(transfer.transactionID, "transaction-1")
        XCTAssertEqual(transfer.peerAddress, "wallet-peer")
        XCTAssertEqual(transfer.cardStatus, "已被接收")
        XCTAssertFalse(transfer.isOutgoing)
        XCTAssertNil(transfer.visibleComment)
        XCTAssertEqual(item.previewText, "[Gram 转账] 1000.00 Gram")
        XCTAssertEqual(MessageItem.contentPreview(content()), item.previewText)
    }

    func testAmountFormattingPreservesNanoGramsAndDoesNotOverflow() {
        let cases: [(Int64, String)] = [
            (0, "0.00"), (1, "0.000000001"), (10_000_000, "0.01"), (1_230_000_000, "1.23"),
            (12_345_678_901, "12.345678901"), (-1_000_000_000, "1.00"),
            (.max, "9223372036.854775807"), (.min, "9223372036.854775808")]
        for (amount, expected) in cases { XCTAssertEqual(GramTransferItem.formatAmount(amount), expected) }
    }

    func testNotesAreOptionalAndEncryptedNotesNeverExposeCiphertext() throws {
        let note = "GRAM 演示转账\n第二行说明"
        let item = try message(content(comment: note))
        XCTAssertEqual(item.gramTransfer?.visibleComment, note)
        XCTAssertEqual(item.text, note)
        XCTAssertNil(try message(content(comment: " \n ")).gramTransfer?.visibleComment)
        let encrypted = try message(content(comment: "secret-ciphertext", encrypted: true))
        XCTAssertEqual(encrypted.gramTransfer?.visibleComment, "加密备注")
        XCTAssertFalse(encrypted.text.contains("secret-ciphertext"))
        XCTAssertFalse(encrypted.previewText.contains("secret-ciphertext"))
    }

    func testTransferDirectionUsesSignedAmountEvenWhenForwarded() throws {
        let outgoing = try message(content(amount: -1_000_000_000), outgoing: false)
        XCTAssertEqual(outgoing.gramTransfer?.isOutgoing, true)
        let forwarded = try message(content(amount: 1_000_000_000), outgoing: true)
        XCTAssertEqual(forwarded.gramTransfer?.isOutgoing, false)
        let pending = try message(content(transactionID: ""))
        XCTAssertEqual(pending.gramTransfer?.cardStatus, "转账处理中")
    }

    func testReceiptRequiresMatchingTransactionAndUsesServerCompletionDate() {
        let raw: [String: Any] = ["@type": "tonWalletTransaction", "id": "tx", "date": 1_793_505_633,
            "fee_amount": 42, "state": ["@type": "tonWalletTransactionStateSucceeded"]]
        XCTAssertNil(GramTransferReceipt(raw, transactionID: "other"))
        XCTAssertEqual(GramTransferReceipt(raw, transactionID: "tx")?.date,
                       Date(timeIntervalSince1970: 1_793_505_633))
        XCTAssertEqual(GramTransferReceipt(raw, transactionID: "tx")?.fee, 42)
        XCTAssertNil(GramTransferReceipt(["@type": "error"], transactionID: "tx"))
        let failed = GramTransferReceipt(["@type": "tonWalletTransaction", "id": "tx",
            "state": ["@type": "tonWalletTransactionStateFailed"]], transactionID: "tx")
        XCTAssertEqual(failed?.failed, true)
        XCTAssertNil(failed?.date)
    }

    func testStoreReceiptLookupIsReadOnlyAndPendingTransferDoesNotRequest() throws {
        var requests: [[String: Any]] = []
        let defaults = UserDefaults(suiteName: "GramTransferTests.\(UUID().uuidString)")!
        let store = TelegramStore(requestSender: { requests.append($0) }, sessionDefaults: defaults)
        store.stage = .ready
        store.loadGramTransferReceipt("") { XCTAssertNil($0) }
        XCTAssertTrue(requests.isEmpty)
        var received: GramTransferReceipt?
        store.loadGramTransferReceipt("tx") { received = $0 }
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.string("@type"), "getTonWalletTransaction")
        XCTAssertEqual(request.string("transaction_id"), "tx")
        store.handle(["@type": "tonWalletTransaction", "id": "tx", "date": 1_793_505_633,
                      "state": ["@type": "tonWalletTransactionStateSucceeded"], "@extra": request["@extra"]!])
        XCTAssertNotNil(received)
        XCTAssertEqual(requests.count, 1)
    }
}

@MainActor
final class GramWalletTests: XCTestCase {
    private let state: [String: Any] = ["@type": "tonWalletState", "gram_amount": "1230000000",
                                       "address": "PREVIEW_ONLY", "is_being_created": false]

    func testBalanceAndUSDKeepNanoGramPrecision() throws {
        let wallet = try XCTUnwrap(GramWalletState(state))
        XCTAssertEqual(wallet.amountText, "1.23 GRAM")
        XCTAssertEqual(wallet.receiveLink, "ton://transfer/PREVIEW_ONLY")
        XCTAssertEqual(GramWalletState.usdText(amount: wallet.amount, millionGramRate: 187_000), "$0.23")
        XCTAssertEqual(GramWalletState.usdText(amount: 0, millionGramRate: 187_000), "$0.00")
        XCTAssertEqual(GramWalletState.usdText(amount: 1_000_000_000, millionGramRate: 3_000_000), "$3.00")
        XCTAssertNotNil(GramWalletState.usdText(amount: .max, millionGramRate: .max))
        XCTAssertNil(GramWalletState.usdText(amount: 1, millionGramRate: 0))
        XCTAssertNil(GramWalletState.usdText(amount: -1, millionGramRate: 1))
    }

    func testMalformedBalancesAndUncreatedWalletNeverProduceFakeFundsOrReceiveCode() throws {
        for value: Any in ["bad", NSNull(), true, -1, 1.5, "9223372036854775808"] {
            var raw = state; raw["gram_amount"] = value
            XCTAssertNil(GramWalletState(raw), "\(value)")
        }
        var raw = state; raw.removeValue(forKey: "gram_amount")
        XCTAssertNil(GramWalletState(raw))
        raw = state; raw["address"] = ""
        XCTAssertNil(try XCTUnwrap(GramWalletState(raw)).receiveLink)
        raw = state; raw["is_being_created"] = true
        XCTAssertNil(try XCTUnwrap(GramWalletState(raw)).receiveLink)
    }

    func testWalletRequestsReadOnlyDataAndProcessesUpdates() throws {
        var requests: [[String: Any]] = []
        let store = TelegramStore(requestSender: { requests.append($0) }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready
        store.loadGramWallet(); store.loadGramWallet()
        XCTAssertEqual(requests.count, 2, "Concurrent views share one load")
        let rate = try XCTUnwrap(requests.first { $0.string("name") == "million_gram_to_usd_rate" })
        answer(rate, ["@type": "optionValueInteger", "value": 187_000], store)
        let capability = try XCTUnwrap(requests.first { $0.string("name") == "can_use_ton_wallet" })
        answer(capability, ["@type": "optionValueBoolean", "value": true], store)
        let load = try XCTUnwrap(requests.last)
        XCTAssertEqual(load.string("@type"), "loadTonWalletState")
        store.handle(["@type": "updateTonWalletState", "state": state])
        answer(load, ["@type": "ok"], store)
        XCTAssertEqual(store.gramWalletUSDText, "$0.23")
        XCTAssertFalse(store.gramWalletLoading)
        XCTAssertNil(store.gramWalletError)
        store.loadGramWalletTransactions(offset: "page-2") { _ in }
        XCTAssertEqual(requests.last?.string("@type"), "getTonWalletTransactions")
        XCTAssertEqual(requests.last?.string("offset"), "page-2")
        XCTAssertTrue(requests.allSatisfy { ["getOption", "loadTonWalletState", "getTonWalletTransactions"].contains($0.string("@type")) })
    }

    func testUnsupportedWalletDoesNotLoadOrInventZeroBalance() throws {
        var requests: [[String: Any]] = []
        let store = TelegramStore(requestSender: { requests.append($0) }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready; store.loadGramWallet()
        let capability = try XCTUnwrap(requests.first { $0.string("name") == "can_use_ton_wallet" })
        answer(capability, ["@type": "optionValueBoolean", "value": false], store)
        XCTAssertNil(store.gramWallet)
        XCTAssertFalse(store.gramWalletLoading)
        XCTAssertNotNil(store.gramWalletError)
        XCTAssertFalse(requests.contains { $0.string("@type") == "loadTonWalletState" })
    }

    func testFailedReloadKeepsLastBalanceButDropsOldUSDQuote() throws {
        var requests: [[String: Any]] = []
        let store = TelegramStore(requestSender: { requests.append($0) }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready
        store.handle(["@type": "updateTonWalletState", "state": state])
        store.handle(["@type": "updateOption", "name": "million_gram_to_usd_rate", "value": ["@type": "optionValueInteger", "value": 187_000]])
        XCTAssertEqual(store.gramWalletUSDText, "$0.23")
        store.loadGramWallet()
        let capability = try XCTUnwrap(requests.first { $0.string("name") == "can_use_ton_wallet" })
        answer(capability, ["@type": "error", "code": 500, "message": "offline"], store)
        XCTAssertEqual(store.gramWallet?.amount, 1_230_000_000)
        XCTAssertNil(store.gramWalletUSDText)
        XCTAssertNotNil(store.gramWalletError)
        XCTAssertFalse(store.gramWalletLoading)
    }

    func testDisconnectedStoreAndSeparateAccountsDoNotLeakWalletState() {
        var requests: [[String: Any]] = []
        let first = TelegramStore(requestSender: { requests.append($0) }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        first.loadGramWallet()
        XCTAssertTrue(requests.isEmpty)
        XCTAssertNotNil(first.gramWalletError)
        first.stage = .ready
        first.handle(["@type": "updateTonWalletState", "state": state])
        let second = TelegramStore(requestSender: { _ in }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        XCTAssertNotNil(first.gramWallet)
        XCTAssertNil(second.gramWallet)
        XCTAssertNil(second.gramWalletUSDText)
    }

    func testStarsLoadFailureCanRetryWithoutShowingZero() throws {
        var requests: [[String: Any]] = []
        let store = TelegramStore(requestSender: { requests.append($0) }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        store.stage = .ready; store.loadStars()
        let failed = try XCTUnwrap(requests.first { $0.string("@type") == "getStarTransactions" })
        answer(failed, ["@type": "error", "code": 500, "message": "offline"], store)
        XCTAssertFalse(store.starBalanceLoaded)
        XCTAssertNotNil(store.starBalanceError)
        store.loadStars(force: true)
        let retry = try XCTUnwrap(requests.last)
        answer(retry, ["@type": "starTransactions", "star_amount": ["star_count": 1250], "transactions": [], "next_offset": ""], store)
        XCTAssertEqual(store.starBalance, 1250)
        XCTAssertTrue(store.starBalanceLoaded)
        XCTAssertNil(store.starBalanceError)
    }

    private func answer(_ request: [String: Any], _ response: [String: Any], _ store: TelegramStore) {
        var response = response; response["@extra"] = request["@extra"]; store.handle(response)
    }
}
