import SwiftUI
import UIKit

/// Swipe geometry ported from Telegram-iOS `ChatMessageBubbleItemNode.swipeToReplyGesture`:
/// 1:1 tracking up to the reply threshold, then rubber banding, capped at 180 pt.
enum SwipeToReplyMetrics {
    static let rubberBandRange: CGFloat = 100
    static let rubberBandCoefficient: CGFloat = 0.4
    static let maximumOffset: CGFloat = 180

    /// `translation` is the raw horizontal drag translation, negative for left swipes.
    static func offset(translation: CGFloat, threshold: CGFloat) -> CGFloat {
        guard translation < 0, threshold > 0 else { return 0 }
        return -min(maximumOffset, bandedOffset(abs(translation), threshold: threshold))
    }

    /// Telegram commits on the raw translation, not the damped offset, so the
    /// finger has to travel the full threshold even while the bubble lags behind.
    static func isCommitted(translation: CGFloat, threshold: CGFloat) -> Bool {
        threshold > 0 && translation < -threshold
    }

    private static func bandedOffset(_ travel: CGFloat, threshold: CGFloat) -> CGFloat {
        guard travel > threshold else { return travel }
        let banded = travel - threshold
        return threshold + (1 - 1 / ((banded * rubberBandCoefficient / rubberBandRange) + 1)) * rubberBandRange
    }
}

extension View {
    /// The reply action for VoiceOver. The swipe itself is recognized by
    /// `ChatHistoryList` (Telegram's ChatSwipeToReplyRecognizer arbitration), which
    /// slides the row and reveals the reply icon in UIKit.
    func swipeToReplyAccessibility(enabled: Bool, onReply: @escaping () -> Void) -> some View {
        accessibilityActions {
            if enabled { Button("回复", action: onReply) }
        }
    }
}
