import XCTest
import UIKit
import SwiftUI
@testable import Wegram

final class ChatFolderPagingTests: XCTestCase {
    func testRowPansBelongToTheirRowsInsteadOfTheSharedScrollView() {
        let host = UIHostingController(rootView: ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(0..<40) { id in
                    SwipeActionRow(id: Int64(id), openRow: .constant(nil),
                        actions: [SwipeAction(title: "删除", color: .red, width: 72, perform: {})], onTap: {}) {
                        Text("聊天 \(id)").frame(maxWidth: .infinity).frame(height: 72)
                    }
                }
            }
        })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 650))
        window.rootViewController = host
        host.view.frame = window.bounds
        window.makeKeyAndVisible()
        host.view.setNeedsLayout(); host.view.layoutIfNeeded()
        defer { window.isHidden = true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        func rows(in view: UIView) -> [SwipeRowGestureView.GestureView] {
            (view as? SwipeRowGestureView.GestureView).map { [$0] } ?? view.subviews.flatMap { rows(in: $0) }
        }
        let gestures = rows(in: host.view)
        XCTAssertGreaterThan(gestures.count, 1)
        for row in gestures {
            XCTAssertTrue(row.pan?.view === row, "Cached rows must not add their recognizers to the common scroll ancestor")
        }
    }

    func testFolderOrderRespectsMainPositionInsteadOfSortingIDs() {
        XCTAssertEqual(ChatFolderPaging.orderedIDs([7, 2, 19], mainPosition: 2), [7, 2, nil, 19])
        XCTAssertEqual(ChatFolderPaging.orderedIDs([7, 2], mainPosition: -1), [nil, 7, 2])
        XCTAssertEqual(ChatFolderPaging.orderedIDs([7, 2], mainPosition: 99), [7, 2, nil])
        XCTAssertEqual(ChatFolderPaging.orderedIDs([], mainPosition: 0), [nil])
    }

    func testCenterZoneReservesBothEdgesAndClampsTheirWidth() {
        XCTAssertFalse(ChatFolderPaging.acceptsStart(x: 64, width: 390))
        XCTAssertTrue(ChatFolderPaging.acceptsStart(x: 65, width: 390))
        XCTAssertTrue(ChatFolderPaging.acceptsStart(x: 325, width: 390))
        XCTAssertFalse(ChatFolderPaging.acceptsStart(x: 326, width: 390))
        XCTAssertFalse(ChatFolderPaging.acceptsStart(x: 21, width: 100))
        XCTAssertTrue(ChatFolderPaging.acceptsStart(x: 22, width: 100))
        XCTAssertTrue(ChatFolderPaging.acceptsStart(x: 80, width: 1000))
        XCTAssertFalse(ChatFolderPaging.acceptsStart(x: 921, width: 1000))
        XCTAssertFalse(ChatFolderPaging.acceptsStart(x: 0, width: 0))
    }

    func testIntentRejectsVerticalBeforeEitherHorizontalActionBegins() {
        XCTAssertEqual(ChatFolderPaging.intent(.zero), .undecided)
        XCTAssertEqual(ChatFolderPaging.intent(CGPoint(x: 2, y: 2)), .undecided)
        XCTAssertEqual(ChatFolderPaging.intent(CGPoint(x: 3, y: 1)), .horizontal)
        XCTAssertEqual(ChatFolderPaging.intent(CGPoint(x: -3, y: 1)), .horizontal)
        XCTAssertEqual(ChatFolderPaging.intent(CGPoint(x: 1, y: 3)), .vertical)
        XCTAssertEqual(ChatFolderPaging.intent(CGPoint(x: 1, y: -3)), .vertical)
        XCTAssertEqual(ChatFolderPaging.intent(CGPoint(x: 9, y: 8)), .horizontal)
        XCTAssertEqual(ChatFolderPaging.intent(CGPoint(x: 8, y: 9)), .vertical)
    }

    func testDragTracksOneToOneAndOnlyRubberBandsAtOuterBoundaries() {
        XCTAssertEqual(ChatFolderPaging.offset(-100, width: 390, index: 0, count: 3), -100)
        XCTAssertEqual(ChatFolderPaging.offset(100, width: 390, index: 1, count: 3), 100)
        XCTAssertEqual(ChatFolderPaging.offset(-900, width: 390, index: 1, count: 3), -390)
        let first = ChatFolderPaging.offset(100, width: 390, index: 0, count: 3)
        let last = ChatFolderPaging.offset(-100, width: 390, index: 2, count: 3)
        XCTAssertGreaterThan(first, 0)
        XCTAssertLessThan(first, 100)
        XCTAssertEqual(first, -last)
    }

    func testStationaryReleaseDoesNotReuseTheLastFlickVelocity() {
        XCTAssertEqual(ChatFolderPaging.releaseVelocity(-400, idleDuration: 0.02), -400)
        XCTAssertEqual(ChatFolderPaging.releaseVelocity(400, idleDuration: 0.02), 400)
        XCTAssertEqual(ChatFolderPaging.releaseVelocity(-400, idleDuration: 0.25), 0)
        XCTAssertEqual(target(-60, ChatFolderPaging.releaseVelocity(-400, idleDuration: 0.25)), 1)
        XCTAssertEqual(target(-240, ChatFolderPaging.releaseVelocity(-400, idleDuration: 0.25)), 2)
    }

    func testSlowReleaseUsesHalfWidthAndCorrectDirection() {
        XCTAssertEqual(target(-194, 0), 1)
        XCTAssertEqual(target(-196, 0), 2)
        XCTAssertEqual(target(196, 0), 0)
        XCTAssertEqual(target(194, 0), 1)
    }

    func testFlickChangesOnePageButReversalAndCancellationDoNot() {
        XCTAssertEqual(target(-35, -500), 2)
        XCTAssertEqual(target(35, 500), 0)
        XCTAssertEqual(target(-250, 100), 1)
        XCTAssertEqual(target(250, -100), 1)
        XCTAssertEqual(target(0, 500), 1)
        XCTAssertEqual(ChatFolderPaging.targetIndex(translation: -300, velocity: -500, width: 390,
                                                   index: 1, count: 3, cancelled: true), 1)
    }

    func testCannotWrapPastFirstLastOrOnlyPage() {
        XCTAssertEqual(ChatFolderPaging.targetIndex(translation: 300, velocity: 500, width: 390, index: 0, count: 3), 0)
        XCTAssertEqual(ChatFolderPaging.targetIndex(translation: -300, velocity: -500, width: 390, index: 2, count: 3), 2)
        XCTAssertEqual(ChatFolderPaging.targetIndex(translation: -300, velocity: -500, width: 390, index: 0, count: 1), 0)
    }

    @MainActor func testPagingHasPriorityOverRowAndScrollPans() {
        let installer = ChatFolderPagingGesture.Installer()
        XCTAssertTrue(installer.gestureRecognizer(installer.pan, shouldBeRequiredToFailBy: UIPanGestureRecognizer()))
        XCTAssertFalse(installer.gestureRecognizer(installer.pan, shouldBeRequiredToFailBy: ChatFolderPanGestureRecognizer()))
        XCTAssertFalse(installer.gestureRecognizer(installer.pan, shouldRecognizeSimultaneouslyWith: UIPanGestureRecognizer()))
    }

    @MainActor func testRowWaitsForPagingAndNeverRecognizesAlongsideIt() {
        let row = SwipeRowGestureView(isRevealed: false,
                                      onTap: { _ in }, onChanged: { _ in }, onEnded: { _, _ in }, onCancelled: {})
        let coordinator = row.makeCoordinator()
        let rowPan = UIPanGestureRecognizer()
        let folderPan = ChatFolderPanGestureRecognizer()
        XCTAssertTrue(coordinator.gestureRecognizer(rowPan, shouldRequireFailureOf: folderPan))
        XCTAssertFalse(coordinator.gestureRecognizer(rowPan, shouldRecognizeSimultaneouslyWith: folderPan))
        XCTAssertFalse(coordinator.gestureRecognizer(rowPan, shouldRequireFailureOf: UIPanGestureRecognizer()))
    }

    @MainActor func testInstallerUsesNearestScrollViewAndCleansUpWithoutDuplicates() {
        let outer = UIScrollView()
        let inner = UIScrollView()
        let content = UIView()
        let installer = ChatFolderPagingGesture.Installer()
        outer.addSubview(inner)
        inner.addSubview(content)
        content.addSubview(installer)
        installer.install()
        installer.install()
        XCTAssertTrue(installer.pan.view === inner)
        XCTAssertEqual(inner.gestureRecognizers?.filter { $0 === installer.pan }.count, 1)
        installer.removeFromSuperview()
        outer.addSubview(installer)
        XCTAssertTrue(installer.pan.view === outer)
        XCTAssertFalse(inner.gestureRecognizers?.contains(installer.pan) ?? false)
        installer.uninstall()
        XCTAssertNil(installer.pan.view)
    }

    private func target(_ translation: CGFloat, _ velocity: CGFloat) -> Int {
        ChatFolderPaging.targetIndex(translation: translation, velocity: velocity, width: 390, index: 1, count: 3)
    }
}
