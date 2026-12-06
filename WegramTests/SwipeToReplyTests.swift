import XCTest
@testable import Wegram

final class SwipeToReplyTests: XCTestCase {
    func testTracksFingerOneToOneBelowThreshold() {
        // Telegram-iOS uses 45 pt for incoming and 60 pt for outgoing messages.
        XCTAssertEqual(SwipeToReplyMetrics.offset(translation: -20, threshold: 45), -20)
        XCTAssertEqual(SwipeToReplyMetrics.offset(translation: -45, threshold: 45), -45)
        XCTAssertEqual(SwipeToReplyMetrics.offset(translation: -60, threshold: 60), -60)
    }

    func testRubberBandsBeyondThreshold() {
        let inThreshold = SwipeToReplyMetrics.offset(translation: -45, threshold: 45)
        let past = SwipeToReplyMetrics.offset(translation: -145, threshold: 45)
        XCTAssertLessThan(past, inThreshold)
        XCTAssertGreaterThan(past, -145, "travel beyond the threshold must be damped")
        XCTAssertGreaterThan(past, -SwipeToReplyMetrics.maximumOffset)
    }

    func testOffsetIsMonotonicAndCapped() {
        var previous: CGFloat = 0
        for travel in stride(from: 1, through: 4000, by: 7) {
            let offset = SwipeToReplyMetrics.offset(translation: -CGFloat(travel), threshold: 45)
            XCTAssertLessThanOrEqual(offset, 0)
            XCTAssertGreaterThanOrEqual(offset, -SwipeToReplyMetrics.maximumOffset)
            XCTAssertLessThanOrEqual(offset, previous)
            previous = offset
        }
    }

    func testRightSwipesDoNotMoveTheBubble() {
        XCTAssertEqual(SwipeToReplyMetrics.offset(translation: 30, threshold: 45), 0)
        XCTAssertEqual(SwipeToReplyMetrics.offset(translation: 0, threshold: 45), 0)
    }

    func testCommitUsesRawTranslationAtBothThresholds() {
        XCTAssertTrue(SwipeToReplyMetrics.isCommitted(translation: -46, threshold: 45))
        XCTAssertFalse(SwipeToReplyMetrics.isCommitted(translation: -45, threshold: 45))
        XCTAssertTrue(SwipeToReplyMetrics.isCommitted(translation: -61, threshold: 60))
        XCTAssertFalse(SwipeToReplyMetrics.isCommitted(translation: -46, threshold: 60))
        XCTAssertFalse(SwipeToReplyMetrics.isCommitted(translation: 80, threshold: 45))
    }
}
