import SwiftUI
import UIKit

/// SwiftUI's `ScrollView` does not consume the scroll events synthesized by the
/// new DeviceHub mouse mode. WeChat's home list needs mouse-wheel scrolling in
/// the simulator, so use the UIKit scroll view that already understands those
/// events and keep the SwiftUI content inside a child hosting controller.
struct UIKitScrollView<Content: View>: UIViewControllerRepresentable {
    var showsIndicators: Bool = true
    var alwaysBounceVertical: Bool = true
    @ViewBuilder let content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController {
        let scrollView = UIScrollView()
        scrollView.backgroundColor = .clear
        scrollView.showsVerticalScrollIndicator = showsIndicators
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = alwaysBounceVertical
        scrollView.panGestureRecognizer.allowedScrollTypesMask = .all
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.keyboardDismissMode = .interactive

        let hosting = UIHostingController(rootView: HostedContent(content: content))
        hosting.view.backgroundColor = .clear
        hosting.view.isOpaque = false
        if #available(iOS 16.0, *) {
            hosting.sizingOptions = [.intrinsicContentSize]
        }
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            hosting.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])

        let container = UIViewController()
        container.view = scrollView
        container.addChild(hosting)
        hosting.didMove(toParent: container)
        context.coordinator.hostingController = hosting
        return container
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        guard let scrollView = uiViewController.view as? UIScrollView else { return }
        scrollView.showsVerticalScrollIndicator = showsIndicators
        scrollView.alwaysBounceVertical = alwaysBounceVertical
        guard let hosting = context.coordinator.hostingController else { return }
        hosting.rootView = HostedContent(content: content)
        // UIHostingController does not always invalidate its measured intrinsic size when
        // SwiftUI state shrinks the root view. Without this pass, the UIKit scroll view can
        // keep a stale content height and show a large blank area after a search transition.
        hosting.view.invalidateIntrinsicContentSize()
        hosting.view.setNeedsLayout()
        hosting.view.layoutIfNeeded()
    }
}

extension UIKitScrollView {
    final class Coordinator {
        var hostingController: UIHostingController<HostedContent>?
    }

    /// Builds the content inside a view body, so store values it reads are tracked by
    /// Observation and refresh the hosted page without another `updateUIViewController`.
    struct HostedContent: View {
        let content: () -> Content
        var body: some View { content() }
    }
}
