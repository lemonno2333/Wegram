import SwiftUI
import UIKit

/// Keeps custom content inside one usable region without moving it between view branches.
/// System navigation containers handle their own divisions; use this for custom scaffolds.
struct WegramContentRegion<Content: View>: View {
    var avoidsDivisions = true
    private let content: () -> Content

    init(avoidsDivisions: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.avoidsDivisions = avoidsDivisions
        self.content = content
    }

    var body: some View {
        GeometryReader { geometry in
            let rect = geometry.wegramUsableRect(avoidingDivisions: avoidsDivisions)
            content()
                .frame(width: rect.width, height: rect.height)
                .clipped()
                .position(x: rect.midX, y: rect.midY)
        }
    }
}

extension GeometryProxy {
    /// Coordinates stay physical, matching `position`, including in right-to-left layouts.
    func wegramUsableRect(avoidingDivisions: Bool = true) -> CGRect {
        var rect = CGRect(origin: .zero, size: size)
        if #available(iOS 27.1, *) {
            var regions = reservedRegions(kind: .occlusion, layoutDirectionBehavior: .fixed)
            if avoidingDivisions {
                regions += reservedRegions(kind: .division, layoutDirectionBehavior: .fixed)
            }
            for region in regions where region.isActive {
                let frame = region.frame
                let margins = region.margins
                let reserved = CGRect(x: frame.minX - margins.leading, y: frame.minY - margins.top,
                                      width: frame.width + margins.leading + margins.trailing,
                                      height: frame.height + margins.top + margins.bottom)
                let blocked = rect.intersection(reserved)
                guard !blocked.isNull, !blocked.isEmpty else { continue }
                let candidates = [
                    CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: blocked.minY - rect.minY),
                    CGRect(x: rect.minX, y: blocked.maxY, width: rect.width, height: rect.maxY - blocked.maxY),
                    CGRect(x: rect.minX, y: rect.minY, width: blocked.minX - rect.minX, height: rect.height),
                    CGRect(x: blocked.maxX, y: rect.minY, width: rect.maxX - blocked.maxX, height: rect.height)
                ]
                // ponytail: one rectangular content region; use ArrangementView if a page
                // needs interactive content on both sides of an active fold.
                // Prefer the top/left region on ties to keep the chosen side stable.
                var best: CGRect?
                for candidate in candidates where candidate.width > 0 && candidate.height > 0 {
                    let bestArea = best.map { $0.width * $0.height } ?? 0
                    if candidate.width * candidate.height > bestArea { best = candidate }
                }
                rect = best ?? CGRect(origin: rect.origin, size: .zero)
            }
        }
        return rect
    }
}

/// Measures a docked keyboard in the owning window, never another scene's key window.
/// Its last useful height can be reused when switching to a custom input panel.
struct WegramKeyboardObserver: UIViewRepresentable {
    var enabled: Bool
    var onHeightChange: (CGFloat) -> Void

    func makeUIView(context: Context) -> MeasurementView {
        let view = MeasurementView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: MeasurementView, context: Context) {
        uiView.enabled = enabled
        uiView.onHeightChange = onHeightChange
        uiView.scheduleMeasurement()
    }

    static func dismantleUIView(_ uiView: MeasurementView, coordinator: ()) {
        uiView.stopObserving()
    }

    final class MeasurementView: UIView {
        var enabled = false
        var onHeightChange: ((CGFloat) -> Void)?
        private var keyboardFrame: CGRect?
        private var lastHeight: CGFloat?
        private var scheduled = false
        private var observing = true

        override init(frame: CGRect) {
            super.init(frame: frame)
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                                   name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardHidden(_:)),
                                                   name: UIResponder.keyboardDidHideNotification, object: nil)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        deinit { NotificationCenter.default.removeObserver(self) }

        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleMeasurement()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            scheduleMeasurement()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            keyboardFrame = nil
            lastHeight = nil
            scheduleMeasurement()
        }

        @objc private func keyboardChanged(_ notification: Notification) {
            // Focus can be published after this notification; cache locally and gate reporting below.
            guard window?.isKeyWindow == true,
                  notification.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool != false,
                  let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            keyboardFrame = frame
            scheduleMeasurement()
        }

        @objc private func keyboardHidden(_ notification: Notification) {
            guard window?.isKeyWindow == true else { return }
            keyboardFrame = nil
            scheduleMeasurement()
        }

        func stopObserving() {
            observing = false
            onHeightChange = nil
            NotificationCenter.default.removeObserver(self)
        }

        func scheduleMeasurement() {
            guard observing, !scheduled else { return }
            scheduled = true
            // Publish outside UIKit layout and SwiftUI's update pass.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard self.observing, self.enabled, let window = self.window,
                      window.isKeyWindow, window.windowScene?.activationState == .foregroundActive,
                      !self.bounds.isEmpty else { return }
                var height: CGFloat = 0
                if let screenFrame = self.keyboardFrame {
                    let frame = window.convert(screenFrame, from: window.screen.coordinateSpace)
                    let overlap = window.bounds.intersection(frame)
                    let pane = self.convert(self.bounds, to: window)
                    let coversWindowWidth = frame.minX <= window.bounds.minX + 1
                        && frame.maxX >= window.bounds.maxX - 1
                    let docked = frame.maxY >= window.bounds.maxY - 1 && coversWindowWidth
                    if docked, !overlap.isNull, overlap.height > 0,
                       frame.maxX > pane.minX, frame.minX < pane.maxX {
                        height = max(0, overlap.height - window.safeAreaInsets.bottom)
                    }
                }
                guard self.lastHeight != height else { return }
                self.lastHeight = height
                self.onHeightChange?(height)
            }
        }
    }
}
