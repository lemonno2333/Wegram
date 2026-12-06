import SwiftUI
import WebKit

/// Measurements are window-relative, not UIScreen.main or another scene's key window.
struct MiniAppGeometry: Equatable {
    var size: CGSize
    var frame: CGRect
    var windowBounds: CGRect
    var windowInsets: UIEdgeInsets
    var safeInsets: UIEdgeInsets
}

/// Preserve this WebView across chrome/fullscreen changes; never migrate its JS session.
@MainActor
final class MiniAppWebView: WKWebView {
    var geometryChanged: ((MiniAppGeometry) -> Void)?
    private var geometryScheduled = false

    override func layoutSubviews() {
        super.layoutSubviews()
        scheduleGeometry()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        scheduleGeometry()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        scheduleGeometry()
    }

    private func scheduleGeometry() {
        guard !geometryScheduled else { return }
        geometryScheduled = true
        // Publish outside UIView layout/SwiftUI update; merge multiple layout notifications.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.geometryScheduled = false
            guard let window = self.window, self.bounds.width > 0, self.bounds.height > 0 else { return }
            let frame = self.convert(self.bounds, to: window)
            let safe = window.bounds.inset(by: window.safeAreaInsets)
            let insets = UIEdgeInsets(
                top: min(frame.height, max(0, safe.minY - frame.minY)),
                left: min(frame.width, max(0, safe.minX - frame.minX)),
                bottom: min(frame.height, max(0, frame.maxY - safe.maxY)),
                right: min(frame.width, max(0, frame.maxX - safe.maxX)))
            self.geometryChanged?(MiniAppGeometry(size: self.bounds.size, frame: frame,
                windowBounds: window.bounds, windowInsets: window.safeAreaInsets, safeInsets: insets))
        }
    }
}

/// The app rotates freely unless the visible Mini App explicitly locks its own window.
/// A lock uses UIWindowScene.interfaceOrientation, never UIDevice's face-up/down state.
@MainActor
final class MiniAppOrientation {
    static let shared = MiniAppOrientation()
    private weak var model: BrowserModel?
    private weak var window: UIWindow?
    private var documentID: UUID?
    private var generation = UUID()

    func supportedOrientations(for window: UIWindow?) -> UIInterfaceOrientationMask {
        let defaultOrientations: UIInterfaceOrientationMask =
            window?.traitCollection.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
        guard let model, model.browserVisible, model.documentID == documentID,
              let ownedWindow = self.window, window === ownedWindow else { return defaultOrientations }
        return model.orientationLock ?? defaultOrientations
    }

    func activate(_ model: BrowserModel) {
        guard model.isMiniApp, model.browserVisible, let window = model.webView?.window else { return }
        guard self.model !== model || documentID != model.documentID || self.window !== window else { return }
        self.model = model
        self.documentID = model.documentID
        self.window = window
        apply(reportFailure: model.orientationLock != nil)
    }

    func deactivate(documentID: UUID) {
        guard self.documentID == documentID else { return }
        model = nil
        self.documentID = nil
        apply() // Release the lock in the departing scene without forcing portrait.
        window = nil
    }

    func setLocked(_ locked: Bool, model: BrowserModel) {
        guard model.browserVisible, let scene = model.webView?.window?.windowScene else { return }
        activate(model)
        guard self.model === model, documentID == model.documentID else { return }
        if locked {
            switch scene.interfaceOrientation {
            case .portrait: model.orientationLock = .portrait
            case .portraitUpsideDown: model.orientationLock = .portraitUpsideDown
            case .landscapeLeft: model.orientationLock = .landscapeLeft
            case .landscapeRight: model.orientationLock = .landscapeRight
            default:
                model.orientationLock = nil
                apply()
                model.reportOrientationFailure()
                return
            }
        } else {
            model.orientationLock = nil
        }
        apply(reportFailure: locked)
    }

    private func apply(reportFailure: Bool = false) {
        generation = UUID()
        let generation = self.generation
        guard let window, let scene = window.windowScene else { return }
        var controller = window.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        let mask = supportedOrientations(for: window)
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == generation, let model = self.model,
                      model.documentID == self.documentID, reportFailure else { return }
                // Broadening the supported mask does not request a particular orientation.
                // Only a rejected lock needs an error; opening a Mini App must not show one.
                // There is no Telegram orientation-result event. Do not invent an ack.
                model.orientationLock = nil
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
                model.reportOrientationFailure()
            }
        }
    }
}
