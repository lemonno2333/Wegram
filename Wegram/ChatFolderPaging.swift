// Gesture arbitration and paging metrics adapted from Telegram-iOS:
// ChatListControllerNode.swift and InteractiveTransitionGestureRecognizer.swift.
// Copyright Telegram Messenger. GPL-3.0; see LICENSE.
import SwiftUI
import UIKit

/// Keep the start zone, direction lock and release decision independently testable.
enum ChatFolderPaging {
    enum Intent { case undecided, horizontal, vertical }

    static func orderedIDs(_ folders: [Int32], mainPosition: Int) -> [Int32?] {
        var result = folders.map(Optional.some)
        result.insert(nil, at: max(0, min(mainPosition, result.count)))
        return result
    }

    static func acceptsStart(x: CGFloat, width: CGFloat) -> Bool {
        let edge = max(22, min(width / 6, 80))
        return width > 0 && x >= edge && x <= width - edge
    }

    static func intent(_ delta: CGPoint) -> Intent {
        let x = abs(delta.x), y = abs(delta.y)
        if hypot(x, y) > 10 { return x >= y ? .horizontal : .vertical }
        if y > 2 && y > x * 2 { return .vertical }
        if x > 2 && x > y * 2 { return .horizontal }
        return .undecided
    }

    static func offset(_ translation: CGFloat, width: CGFloat, index: Int, count: Int) -> CGFloat {
        let atEdge = (index == 0 && translation > 0) || (index == count - 1 && translation < 0)
        if atEdge {
            let distance = (1 - 1 / (abs(translation) * 0.4 / 600 + 1)) * 600
            return translation < 0 ? -distance : distance
        }
        return max(-width, min(width, translation))
    }

    static func releaseVelocity(_ velocity: CGFloat, idleDuration: TimeInterval) -> CGFloat {
        // UIPan can retain its last nonzero velocity after the finger stops.
        // A stationary release uses Telegram's distance rule, not a stale flick.
        idleDuration > 0.1 ? 0 : velocity
    }

    static func targetIndex(translation: CGFloat, velocity: CGFloat, width: CGFloat,
                            index: Int, count: Int, cancelled: Bool = false) -> Int {
        guard !cancelled, width > 0, count > 1 else { return index }
        let step: Int
        if abs(velocity) > 10 {
            // Reversing the finger before release cancels the page change.
            guard translation * velocity > 0 else { return index }
            step = velocity < 0 ? 1 : -1
        } else {
            guard abs(translation) > width / 2 else { return index }
            step = translation < 0 ? 1 : -1
        }
        return max(0, min(count - 1, index + step))
    }
}

/// Only center-origin horizontal touches can win. The row reveal and vertical
/// scrolling pans wait for this recognizer's early edge/direction rejection.
final class ChatFolderPanGestureRecognizer: UIPanGestureRecognizer {
    private var start = CGPoint.zero
    private var validated = false
    private var lastLocation = CGPoint.zero
    private var lastMovementTimestamp: TimeInterval = 0
    private(set) var releaseVelocity: CGFloat?

    override func reset() {
        super.reset()
        validated = false
        releaseVelocity = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard let touch = touches.first, let view,
              ChatFolderPaging.acceptsStart(x: touch.location(in: view).x - view.bounds.minX,
                                             width: view.bounds.width) else {
            state = .failed
            return
        }
        // The list itself moves during paging. Window coordinates remain stable.
        start = touch.location(in: nil)
        lastLocation = start
        lastMovementTimestamp = touch.timestamp
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state != .failed, state != .cancelled, let touch = touches.first else { return }
        let point = touch.location(in: nil)
        if point != lastLocation {
            lastLocation = point
            lastMovementTimestamp = touch.timestamp
        }
        if !validated {
            switch ChatFolderPaging.intent(CGPoint(x: point.x - start.x, y: point.y - start.y)) {
            case .undecided: return
            case .vertical:
                state = .failed
                return
            case .horizontal: validated = true
            }
        }
        super.touchesMoved(touches, with: event)
        if state == .possible { state = .began }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        releaseVelocity = ChatFolderPaging.releaseVelocity(velocity(in: nil).x,
            idleDuration: event.timestamp - lastMovementTimestamp)
        super.touchesEnded(touches, with: event)
    }
}

/// Place inside the vertical ScrollView's content. Installs on that UIScrollView,
/// not on a transparent overlay or the window, so taps and row actions stay native.
struct ChatFolderPagingGesture: UIViewRepresentable {
    var enabled: Bool
    var onChanged: (CGFloat, CGFloat) -> Void
    var onEnded: (CGFloat, CGFloat, CGFloat, Bool) -> Void

    func makeUIView(context: Context) -> Installer { Installer() }

    func updateUIView(_ view: Installer, context: Context) {
        view.onChanged = onChanged
        view.onEnded = onEnded
        view.pan.isEnabled = enabled
        view.install()
    }

    static func dismantleUIView(_ view: Installer, coordinator: ()) { view.uninstall() }

    final class Installer: UIView, UIGestureRecognizerDelegate {
        var onChanged: ((CGFloat, CGFloat) -> Void)?
        var onEnded: ((CGFloat, CGFloat, CGFloat, Bool) -> Void)?
        private weak var scrollView: UIScrollView?
        lazy var pan: ChatFolderPanGestureRecognizer = {
            let pan = ChatFolderPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delaysTouchesBegan = false
            pan.cancelsTouchesInView = true
            pan.delegate = self
            return pan
        }()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func didMoveToWindow() { super.didMoveToWindow(); install() }
        override func didMoveToSuperview() { super.didMoveToSuperview(); install() }

        func install() {
            var parent = superview
            while let view = parent {
                if let scroll = view as? UIScrollView {
                    if scroll !== scrollView {
                        uninstall()
                        scrollView = scroll
                        scroll.addGestureRecognizer(pan)
                    }
                    return
                }
                parent = view.superview
            }
        }

        func uninstall() {
            scrollView?.removeGestureRecognizer(pan)
            scrollView = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let scrollView else { return false }
            // A revealed row owns its full original bounds, including action buttons.
            if containsRevealedRow(scrollView, touch: touch) { return false }
            var target = touch.view
            while let view = target, view !== scrollView {
                if view is UIControl || view is UITextView { return false }
                if let scroll = view as? UIScrollView,
                   scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                target = view.superview
            }
            return scrollView.contentOffset.y >= -scrollView.adjustedContentInset.top - 1
        }

        private func containsRevealedRow(_ view: UIView, touch: UITouch) -> Bool {
            if let row = view as? SwipeRowGestureView.GestureView, row.isRevealed,
               row.bounds.contains(touch.location(in: row)) { return true }
            return view.subviews.contains { containsRevealedRow($0, touch: touch) }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other is ChatFolderPanGestureRecognizer)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }

        @objc private func handlePan(_ recognizer: ChatFolderPanGestureRecognizer) {
            guard let scrollView else { return }
            let translation = recognizer.translation(in: nil).x
            let width = scrollView.bounds.width
            switch recognizer.state {
            case .began, .changed: onChanged?(translation, width)
            case .ended, .cancelled:
                onEnded?(translation, recognizer.releaseVelocity ?? recognizer.velocity(in: nil).x, width, recognizer.state == .cancelled)
            default: break
            }
        }
    }
}
