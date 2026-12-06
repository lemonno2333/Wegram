import SwiftUI
import UIKit
import XCTest
@testable import Wegram

/// Regression tests for the chat history list: older messages arriving while the
/// reader scrolls must never move the content that is currently on screen.
final class ChatHistoryAnchorTests: XCTestCase {
    private func makeRow(_ id: Int64) -> ChatHistoryRow {
        let message = MessageItem(id: id, chatID: 7, senderID: 1, text: "message \(id)",
                                  date: Date(timeIntervalSince1970: TimeInterval(id)), outgoing: false)
        return ChatHistoryRow(id: "message:\(id)", messages: [message])
    }

    private func makeList(_ rows: [ChatHistoryRow]) -> ChatHistoryList {
        ChatHistoryList(rows: rows, reachedNewest: true, appearanceRevision: 0, ready: true,
                        scrollRequest: nil,
                        content: { row in AnyView(Text(row.messages.first?.text ?? "").frame(height: 60)) },
                        onViewport: { _ in })
    }

    private func makeTable(_ rows: [ChatHistoryRow]) -> (UIWindow, UITableView, ChatHistoryList.Coordinator) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let list = makeList(rows)
        let coordinator = list.makeCoordinator()
        let table = coordinator.makeTableView()
        table.frame = window.bounds
        window.addSubview(table)
        window.isHidden = false
        coordinator.update(list)
        pump(0.2)
        table.layoutIfNeeded()
        return (window, table, coordinator)
    }

    private func screenY(of messageID: Int64, in table: UITableView, rows: [ChatHistoryRow]) -> CGFloat? {
        guard let index = rows.firstIndex(where: { $0.messages.contains { $0.id == messageID } }) else { return nil }
        return table.rectForRow(at: IndexPath(row: index, section: 0)).minY - table.contentOffset.y
    }

    private func pump(_ interval: TimeInterval = 0.2) {
        RunLoop.current.run(until: Date().addingTimeInterval(interval))
    }

    func testTranslucentHeaderExcludesCoveredRowsFromReadReports() throws {
        let rows = (100...140).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }
        var reports: [ChatHistoryViewport] = []
        let list = ChatHistoryList(rows: rows, reachedNewest: true, topObstruction: 110,
                                   appearanceRevision: 0, ready: true, scrollRequest: nil,
                                   content: { row in AnyView(Text(row.messages.first?.text ?? "").frame(height: 60)) },
                                   onViewport: { reports.append($0) })
        coordinator.update(list)
        table.setContentOffset(CGPoint(x: 0, y: 600), animated: false)
        pump(0.25)
        let report = try XCTUnwrap(reports.last)
        XCTAssertEqual(table.contentInset.top, 120)
        XCTAssertEqual(table.verticalScrollIndicatorInsets.top, 110)
        let covered = (table.indexPathsForVisibleRows ?? []).filter {
            table.rectForRow(at: $0).maxY <= table.contentOffset.y + table.contentInset.top
        }
        XCTAssertFalse(covered.isEmpty, "Rows must actually render underneath the header")
        for path in covered {
            XCTAssertFalse(report.visibleMessageIDs.contains(rows[path.row].messages[0].id),
                           "A message hidden by the header cannot be marked read")
        }
        XCTAssertFalse(report.visibleMessageIDs.isEmpty)
        let anchorIndex = try XCTUnwrap(rows.firstIndex { $0.messages[0].id == report.position.messageID })
        let visibleOffset = table.rectForRow(at: IndexPath(row: anchorIndex, section: 0)).minY
            - table.contentOffset.y - 110
        XCTAssertEqual(report.position.offset, visibleOffset, accuracy: 1,
                       "Saved reading positions must remain relative to the visible viewport")
        let navigation = ChatHistoryList(rows: rows, reachedNewest: true, topObstruction: 110,
            appearanceRevision: 0, ready: true,
            scrollRequest: ChatHistoryScrollRequest(messageID: report.position.messageID,
                offset: report.position.offset, animated: false, highlight: false),
            content: list.content, onViewport: { _ in })
        table.contentOffset.y += 300
        coordinator.update(navigation)
        pump(0.1)
        XCTAssertEqual(table.rectForRow(at: IndexPath(row: anchorIndex, section: 0)).minY
                       - table.contentOffset.y - 110, visibleOffset, accuracy: 1)
    }

    /// The reader sits in the middle of the history; older messages arrive from
    /// the server. The correction has to be in place by the time `update` returns,
    /// because SwiftUI may commit the next frame right after that.
    func testPrependingOlderMessagesKeepsTheAnchorInPlace() throws {
        let rows = (100...140).map(makeRow)
        let older = (60...99).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }

        table.setContentOffset(CGPoint(x: 0, y: 600), animated: false)
        pump(0.05)

        let watched: Int64 = 110
        let before = try XCTUnwrap(screenY(of: watched, in: table, rows: rows))

        coordinator.update(makeList(older + rows))

        let immediately = try XCTUnwrap(screenY(of: watched, in: table, rows: older + rows))
        XCTAssertEqual(immediately, before, accuracy: 1.0,
                       "prepended history shifted the visible content before the next frame")

        pump(0.3)
        XCTAssertEqual(table.numberOfRows(inSection: 0), older.count + rows.count)
        let settled = try XCTUnwrap(screenY(of: watched, in: table, rows: older + rows))
        XCTAssertEqual(settled, before, accuracy: 1.0,
                       "prepended history shifted the visible content after settling")
    }

    /// New messages arriving at the bottom must not move a reader who is
    /// scrolled up in the history.
    func testAppendingNewerMessagesKeepsTheReaderInPlace() throws {
        let rows = (100...140).map(makeRow)
        let newer = (141...160).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }

        table.setContentOffset(CGPoint(x: 0, y: 600), animated: false)
        pump(0.05)

        let watched: Int64 = 110
        let before = try XCTUnwrap(screenY(of: watched, in: table, rows: rows))

        coordinator.update(makeList(rows + newer))
        pump(0.3)

        let after = try XCTUnwrap(screenY(of: watched, in: table, rows: rows + newer))
        XCTAssertEqual(after, before, accuracy: 1.0,
                       "appended messages moved a reader who was not at the bottom")
    }

    /// Media below the reading anchor may finish loading without changing the
    /// row model. Its height must not drag the first visible message upward.
    func testLateVisibleRowResizePreservesTheTopReadingAnchor() throws {
        let rows = (100...140).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }
        table.contentOffset.y = 600; pump(0.05)
        let path = try XCTUnwrap(table.indexPathsForVisibleRows?.sorted().first)
        let watched = rows[path.row].messages[0].id
        let before = try XCTUnwrap(screenY(of: watched, in: table, rows: rows))
        // A media view can invalidate its intrinsic height between store
        // snapshots. Replace the hosted media's placeholder with its loaded
        // height, without sending a new list model through the coordinator.
        let mediaPath = IndexPath(row: path.row + 2, section: 0)
        let cell = try XCTUnwrap(table.cellForRow(at: mediaPath))
        cell.contentConfiguration = UIHostingConfiguration {
            Text("loaded media").frame(height: 220)
        }.margins(.all, 0)
        UIView.performWithoutAnimation {
            table.beginUpdates(); table.endUpdates(); table.layoutIfNeeded()
        }
        pump(0.1)
        XCTAssertGreaterThan(table.rectForRow(at: mediaPath).height, 200,
                             "The test must exercise an actual late row measurement")
        XCTAssertEqual(try XCTUnwrap(screenY(of: watched, in: table, rows: rows)), before, accuracy: 1)
        withExtendedLifetime(coordinator) {}
    }

    /// A request starts, the reader moves, then the page lands. Neither the
    /// snapshot completion nor a second page may restore the request-time offset.
    func testDelayedPagesKeepThePositionReachedWhileWaiting() throws {
        let rows = (100...180).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }
        table.contentOffset.y = 900; pump(0.05)
        table.contentOffset.y -= 160; pump(0.05)
        let watched: Int64 = 111
        let before = try XCTUnwrap(screenY(of: watched, in: table, rows: rows))
        let firstPage = (60...99).map(makeRow) + rows
        coordinator.update(makeList(firstPage))
        // Move before the asynchronous diffable completion has run.
        table.contentOffset.y -= 35
        pump(0.1)
        XCTAssertEqual(try XCTUnwrap(screenY(of: watched, in: table, rows: firstPage)), before + 35, accuracy: 1)
        let secondPage = (20...59).map(makeRow) + firstPage
        coordinator.update(makeList(secondPage))
        pump(0.1)
        XCTAssertEqual(try XCTUnwrap(screenY(of: watched, in: table, rows: secondPage)), before + 35, accuracy: 1)
    }

    func testRapidPagingWithMixedHeightsKeepsCurrentVisibleMessage() throws {
        func list(_ rows: [ChatHistoryRow]) -> ChatHistoryList {
            ChatHistoryList(rows: rows, reachedNewest: true, appearanceRevision: 0, ready: true,
                            scrollRequest: nil,
                            content: { row in
                                let id = row.messages[0].id
                                return AnyView(Text(row.messages[0].text)
                                    .frame(height: CGFloat([35, 240, 85, 420, 60][Int(id % 5)])))
                            }, onViewport: { _ in })
        }
        var rows = (300...380).map(makeRow)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = list(rows).makeCoordinator()
        let table = coordinator.makeTableView()
        table.frame = window.bounds
        window.addSubview(table); window.isHidden = false
        defer { window.isHidden = true }
        coordinator.update(list(rows)); pump(0.2)
        table.contentOffset.y = 1800; pump(0.05)

        for page in 0..<5 {
            // Continue scrolling while a response is pending, then deliver a
            // page and a live append in the same turn, before completion runs.
            table.contentOffset.y -= 180; pump(0.02)
            let path = try XCTUnwrap(table.indexPathsForVisibleRows?.sorted().first)
            let watched = rows[path.row].messages[0].id
            let before = try XCTUnwrap(screenY(of: watched, in: table, rows: rows))
            let first = rows[0].messages[0].id
            rows = ((first - 20)..<first).map(makeRow) + rows
            coordinator.update(list(rows))
            table.contentOffset.y -= 95
            rows.append(makeRow(381 + Int64(page)))
            coordinator.update(list(rows))
            pump(0.1)
            XCTAssertEqual(try XCTUnwrap(screenY(of: watched, in: table, rows: rows)),
                           before + 95, accuracy: 1, "page \(page) rewound the reader")
        }
    }

    /// Scrolling into freshly prepended history keeps tracking the drag:
    /// UIKit measures rows that scroll into view and corrects their estimated
    /// height, which used to swallow part of the scroll distance.
    func testScrollingIntoLoadedHistoryDoesNotDrift() throws {
        let rows = (100...140).map(makeRow)
        let older = (60...99).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }

        table.setContentOffset(CGPoint(x: 0, y: 600), animated: false)
        pump(0.05)
        coordinator.update(makeList(older + rows))
        pump(0.3)

        let watched: Int64 = 110
        let before = try XCTUnwrap(screenY(of: watched, in: table, rows: older + rows))

        // Simulate dragging towards older history in 30pt steps.
        for step in 1...5 {
            table.setContentOffset(CGPoint(x: 0, y: table.contentOffset.y - 30), animated: false)
            pump(0.05)
            let y = try XCTUnwrap(screenY(of: watched, in: table, rows: older + rows))
            XCTAssertEqual(y, before + 30 * CGFloat(step), accuracy: 1.0,
                           "row measurement swallowed part of the scroll at step \(step)")
        }
    }

    /// Same drag, but with message rows whose real height differs from the
    /// 90pt estimate used for rows that have never been on screen.
    func testScrollingIntoLoadedHistoryWithEstimatedHeightsDoesNotDrift() throws {
        func height(_ id: Int64) -> CGFloat { 40 + CGFloat(id % 4) * 30 }
        func row(_ id: Int64) -> ChatHistoryRow { makeRow(id) }
        func list(_ rows: [ChatHistoryRow]) -> ChatHistoryList {
            ChatHistoryList(rows: rows, reachedNewest: true, appearanceRevision: 0, ready: true,
                            scrollRequest: nil,
                            content: { row in
                                AnyView(Text(row.messages.first?.text ?? "")
                                    .frame(height: selfHeight(row)))
                            },
                            onViewport: { _ in })
        }
        func selfHeight(_ row: ChatHistoryRow) -> CGFloat {
            height(row.messages.first?.id ?? 0)
        }

        let rows = (100...140).map(row)
        let older = (60...99).map(row)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = list(rows).makeCoordinator()
        let table = coordinator.makeTableView()
        table.frame = window.bounds
        window.addSubview(table)
        window.isHidden = false
        coordinator.update(list(rows))
        pump(0.2)
        table.layoutIfNeeded()
        defer { window.isHidden = true }

        table.setContentOffset(CGPoint(x: 0, y: 900), animated: false)
        pump(0.1)
        coordinator.update(list(older + rows))
        pump(0.3)

        let watched: Int64 = 110
        let all = older + rows
        let before = try XCTUnwrap(screenY(of: watched, in: table, rows: all))
        for step in 1...12 {
            table.setContentOffset(CGPoint(x: 0, y: table.contentOffset.y - 20), animated: false)
            pump(0.05)
            let y = try XCTUnwrap(screenY(of: watched, in: table, rows: all))
            XCTAssertEqual(y, before + 20 * CGFloat(step), accuracy: 1.0,
                           "estimated-height correction moved the content at step \(step)")
        }
    }

    /// A real page boundary is rarely a pure prepend: the date row above the
    /// former first message disappears when the new oldest message is close
    /// enough, and that message switches to "continues sender" (no avatar).
    func testPrependingAcrossADateBoundaryKeepsTheAnchor() throws {
        func message(_ id: Int64) -> MessageItem {
            MessageItem(id: id, chatID: 7, senderID: 1, text: "message \(id)",
                        date: Date(timeIntervalSince1970: TimeInterval(id) * 60), outgoing: false)
        }
        func row(_ id: Int64, continues: Bool) -> ChatHistoryRow {
            ChatHistoryRow(id: "message:\(id)", messages: [message(id)], continuesSender: continues)
        }
        func dateRow(_ id: Int64) -> ChatHistoryRow {
            ChatHistoryRow(id: "date:\(id)", messages: [], heading: "date \(id)")
        }
        func height(_ row: ChatHistoryRow) -> CGFloat {
            if row.heading != nil { return 26 }
            let base = 40 + CGFloat((row.messages.first?.id ?? 0) % 4) * 30
            return row.continuesSender ? base - 24 : base
        }
        func list(_ rows: [ChatHistoryRow]) -> ChatHistoryList {
            ChatHistoryList(rows: rows, reachedNewest: true, appearanceRevision: 0, ready: true,
                            scrollRequest: nil,
                            content: { AnyView(Text($0.messages.first?.text ?? $0.heading ?? "")
                                .frame(height: height($0))) },
                            onViewport: { _ in })
        }

        let oldRows = [dateRow(100)] + (100...140).map { row($0, continues: $0 > 100) }
        let older = (60...99).map { row($0, continues: $0 > 60) }
        let newRows = [dateRow(60)] + older + (100...140).map { row($0, continues: $0 >= 100) }

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = list(oldRows).makeCoordinator()
        let table = coordinator.makeTableView()
        table.frame = window.bounds
        window.addSubview(table)
        window.isHidden = false
        coordinator.update(list(oldRows))
        pump(0.2)
        table.layoutIfNeeded()
        defer { window.isHidden = true }

        table.setContentOffset(CGPoint(x: 0, y: 0), animated: false)
        pump(0.1)

        let watched: Int64 = 101
        let before = try XCTUnwrap(screenY(of: watched, in: table, rows: oldRows))

        coordinator.update(list(newRows))
        let immediately = try XCTUnwrap(screenY(of: watched, in: table, rows: newRows))
        XCTAssertEqual(immediately, before, accuracy: 1.0,
                       "the date-row removal and sender-group change shifted the viewport")

        pump(0.3)
        let settled = try XCTUnwrap(screenY(of: watched, in: table, rows: newRows))
        XCTAssertEqual(settled, before, accuracy: 1.0)

        for step in 1...8 {
            table.setContentOffset(CGPoint(x: 0, y: table.contentOffset.y - 25), animated: false)
            pump(0.05)
            let y = try XCTUnwrap(screenY(of: watched, in: table, rows: newRows))
            XCTAssertEqual(y, before + 25 * CGFloat(step), accuracy: 1.0,
                           "scrolling into the reloaded boundary drifted at step \(step)")
        }
    }

    /// A reader parked at the newest message keeps following it when new
    /// messages arrive.
    func testFollowingLatestStaysPinnedToTheBottom() throws {
        let rows = (100...140).map(makeRow)
        let newer = (141...160).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }

        let bottom = table.contentSize.height - table.bounds.height + table.contentInset.bottom
        table.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        pump(0.1)

        coordinator.update(makeList(rows + newer))
        pump(0.3)

        let distanceToBottom = table.contentSize.height + table.contentInset.bottom
            - table.contentOffset.y - table.bounds.height
        XCTAssertEqual(distanceToBottom, 0, accuracy: 1.0,
                       "the list stopped following the newest message")
    }

    func testOutgoingAppendDuringAnimatedLatestJumpStillReachesBottom() {
        let rows = (100...180).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }
        table.setContentOffset(CGPoint(x: 0, y: 600), animated: false)
        pump(0.05)
        let request = ChatHistoryScrollRequest(messageID: nil, offset: nil, animated: true, highlight: false)
        func list(_ rows: [ChatHistoryRow]) -> ChatHistoryList {
            ChatHistoryList(rows: rows, reachedNewest: true, appearanceRevision: 0, ready: true,
                            scrollRequest: request,
                            content: { AnyView(Text($0.messages.first?.text ?? "").frame(height: 60)) },
                            onViewport: { _ in })
        }
        coordinator.update(list(rows))
        pump(0.05)
        coordinator.update(list(rows + [makeRow(181)]))
        pump(0.6)
        XCTAssertEqual(table.contentSize.height + table.contentInset.bottom - table.contentOffset.y - table.bounds.height,
                       0, accuracy: 1)
    }

    func testKeyboardResizeAfterSendKeepsNewestEdgePinned() {
        let rows = (100...180).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }
        table.setContentOffset(CGPoint(x: 0, y: table.contentSize.height - table.bounds.height + 3), animated: false)
        pump(0.05)
        for height in [540.0, 600, 700, 844, 540, 844] {
            table.frame.size.height = height
            table.setNeedsLayout(); table.layoutIfNeeded()
            pump(0.03)
            XCTAssertEqual(table.contentSize.height + table.contentInset.bottom - table.contentOffset.y - table.bounds.height,
                           0, accuracy: 1, "keyboard resize lost bottom at height \(height)")
        }
        withExtendedLifetime(coordinator) {}
    }

    func testKeyboardResizeWhileReadingOldMessagesKeepsAnchor() throws {
        let rows = (100...180).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }
        table.contentOffset.y = 700; pump(0.05)
        let before = try XCTUnwrap(screenY(of: 110, in: table, rows: rows))
        for height in [540.0, 844] {
            table.frame.size.height = height
            table.setNeedsLayout(); table.layoutIfNeeded(); pump(0.05)
            XCTAssertEqual(try XCTUnwrap(screenY(of: 110, in: table, rows: rows)), before, accuracy: 1)
        }
        withExtendedLifetime(coordinator) {}
    }

    func testNewOutgoingRowHasPresentationTransitionButHistoryDoesNot() throws {
        let rows = (100...110).map(makeRow)
        let (window, table, coordinator) = makeTable(rows)
        defer { window.isHidden = true }
        XCTAssertTrue((table.visibleCells).allSatisfy { $0.contentView.layer.animation(forKey: "history.outgoing") == nil })
        var outgoing = MessageItem(id: 111, chatID: 7, senderID: 1, text: "new outgoing",
                                   date: Date(), outgoing: true)
        outgoing.isSending = true
        let inserted = ChatHistoryRow(id: "message:111", messages: [outgoing])
        coordinator.update(makeList(rows + [inserted]))
        table.scrollToRow(at: IndexPath(row: 11, section: 0), at: .bottom, animated: false)
        table.layoutIfNeeded()
        let cell = try XCTUnwrap(table.cellForRow(at: IndexPath(row: 11, section: 0)))
        XCTAssertNotNil(cell.contentView.layer.animation(forKey: "history.outgoing"))
        pump(0.35)
        XCTAssertNil(cell.contentView.layer.animation(forKey: "history.outgoing"))
    }

    func testMessageNavigationTakesOverLatestFollowingWithVariableHeights() throws {
        let rows = (1...250).map(makeRow)
        func list(_ request: ChatHistoryScrollRequest) -> ChatHistoryList {
            ChatHistoryList(rows: rows, reachedNewest: true, appearanceRevision: 0, ready: true,
                scrollRequest: request,
                content: { row in
                    let id = row.messages[0].id
                    return AnyView(Text(row.messages[0].text)
                        .frame(height: id % 3 == 0 ? 320 : (id % 2 == 0 ? 48 : 110)))
                }, onViewport: { _ in })
        }
        let latest = list(ChatHistoryScrollRequest(messageID: nil, offset: nil, animated: false, highlight: false))
        let coordinator = latest.makeCoordinator()
        let table = coordinator.makeTableView()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 650))
        table.frame = window.bounds; window.addSubview(table); window.isHidden = false
        defer { window.isHidden = true }
        coordinator.update(latest); pump(0.2)

        let target = list(ChatHistoryScrollRequest(messageID: 150, offset: nil, animated: true, highlight: true))
        coordinator.update(target); pump(0.4)
        let rect = table.rectForRow(at: IndexPath(row: 149, section: 0))
        XCTAssertEqual(rect.midY - table.contentOffset.y, table.bounds.height / 2, accuracy: 12,
                       "Explicit navigation must outrank bottom following and old geometry compensation")
        XCTAssertNotNil(table.cellForRow(at: IndexPath(row: 149, section: 0)))
        coordinator.update(target); pump(0.05)
        XCTAssertEqual(table.rectForRow(at: IndexPath(row: 149, section: 0)).midY - table.contentOffset.y,
                       table.bounds.height / 2, accuracy: 12, "An unchanged update must not replay or undo navigation")
    }

    func testLatestNavigationSettlesDestinationBeforeAnimatingPresentation() {
        let rows = (1...250).map(makeRow)
        func list(_ request: ChatHistoryScrollRequest?) -> ChatHistoryList {
            ChatHistoryList(rows: rows, reachedNewest: true, appearanceRevision: 0, ready: true,
                scrollRequest: request,
                content: { row in AnyView(Text(row.messages[0].text)
                    .frame(height: row.messages[0].id % 3 == 0 ? 320 : 70)) }, onViewport: { _ in })
        }
        let initial = list(nil)
        let coordinator = initial.makeCoordinator()
        let table = coordinator.makeTableView()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 650))
        table.frame = window.bounds; window.addSubview(table); window.isHidden = false
        defer { window.isHidden = true }
        coordinator.update(initial); pump(0.2)
        table.setContentOffset(CGPoint(x: 0, y: 500), animated: false); pump(0.05)
        coordinator.update(list(ChatHistoryScrollRequest(messageID: nil, offset: nil, animated: true, highlight: false)))
        XCTAssertEqual(table.contentSize.height + table.contentInset.bottom - table.contentOffset.y - table.bounds.height,
                       0, accuracy: 1, "The model must reach measured latest geometry before the presentation animation")
        XCTAssertNotNil(table.cellForRow(at: IndexPath(row: 249, section: 0)))

        coordinator.update(list(ChatHistoryScrollRequest(messageID: 130, offset: 24, animated: false, highlight: false)))
        pump(0.4)
        XCTAssertEqual(table.rectForRow(at: IndexPath(row: 129, section: 0)).minY - table.contentOffset.y,
                       24, accuracy: 1, "A new target must cancel the previous presentation without a late re-pin")
    }
}
